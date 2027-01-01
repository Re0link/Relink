package app.rp.relink;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayDeque;
import java.util.Locale;
import java.util.LinkedHashMap;

final class DshJournal {
    static final int LIMIT = 96 * 1024;
    static final int FAILURE_LIMIT = 8 * 1024;
    private final File current, previous, failure;
    private final ArrayDeque<String> memory = new ArrayDeque<>();
    private String recentFailure;
    private boolean missed;
    private final LinkedHashMap<String, Sample> samples = new LinkedHashMap<>();

    private static final class Sample {
        final long start;
        int suppressed;
        Sample(long start) { this.start = start; }
    }

    synchronized void sample(String key, String event, boolean failed, long now) {
        Sample last = samples.get(key);
        if (last != null && now - last.start < 60000) {
            last.suppressed++;
            return;
        }
        if (last == null && samples.size() == 64) samples.remove(samples.keySet().iterator().next());
        samples.put(key, new Sample(now));
        String suffix = last != null && last.suppressed > 0 ? " priorRepeats=" + last.suppressed : "";
        record(event + suffix, failed);
    }

    DshJournal(File root) {
        current = new File(root, "events.log");
        previous = new File(root, "previous.log");
        failure = new File(root, "failure.log");
    }

    static String classify(String text) {
        String line = text.toLowerCase(Locale.ROOT);
        if (line.contains("enospc") || line.contains("no space left") || line.contains("edquot")) return "storage";
        if (line.contains("wrong elf class") || line.contains("exec format error") || line.contains("unexpected e_machine")) return "abi";
        if (line.contains("err_module_not_found") || line.contains("cannot find module")) return "module";
        if (line.contains("permission denied") || line.contains("eacces")) return "permission";
        if (line.contains("out of memory") || line.contains("enomem")) return "memory";
        if (line.contains("enoent") || line.contains("no such file")) return "missing";
        if (line.contains("error=28,")) return "storage";
        if (line.contains("error=13,")) return "permission";
        if (line.contains("error=8,")) return "abi";
        if (line.contains("error=2,")) return "missing";
        if (line.contains("emfile")) return "file_limit";
        if (line.contains("erofs")) return "read_only";
        if (line.contains("sigsegv")) return "segfault";
        if (line.contains("syntaxerror")) return "syntax";
        if (line.contains("typeerror")) return "type";
        if (line.contains("eaddrinuse")) return "port";
        if (line.contains("verification failed")) return "checksum";
        if (line.contains("dlopen failed") || line.contains("cannot link executable")) return "loader";
        return "unknown";
    }

    synchronized void record(String event, boolean failed) {
        String line = System.currentTimeMillis() + " " + event + "\n";
        byte[] bytes = line.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > 512) return;
        if (memory.size() == 80) memory.removeFirst();
        memory.addLast(line);
        if (failed) {
            StringBuilder context = new StringBuilder();
            int remaining = FAILURE_LIMIT;
            for (var it = memory.descendingIterator(); it.hasNext();) {
                String entry = it.next();
                remaining -= entry.getBytes(StandardCharsets.UTF_8).length;
                if (remaining < 0) break;
                context.insert(0, entry);
            }
            recentFailure = context.toString();
        }
        try {
            Files.createDirectories(current.getParentFile().toPath());
            if (current.length() + bytes.length > LIMIT) {
                Files.move(current.toPath(), previous.toPath(), StandardCopyOption.REPLACE_EXISTING);
            }
            Files.write(current.toPath(), bytes, StandardOpenOption.CREATE, StandardOpenOption.APPEND);
            if (failed) Files.write(failure.toPath(), recentFailure.getBytes(StandardCharsets.UTF_8));
        } catch (IOException | SecurityException ignored) {
            missed = true;
        }
    }

    private String tail(File file, int limit) {
        if (!file.isFile()) return "";
        try (var input = new RandomAccessFile(file, "r")) {
            int length = (int)Math.min(limit, input.length());
            byte[] data = new byte[length];
            input.seek(input.length() - length);
            input.readFully(data);
            return new String(data, StandardCharsets.UTF_8);
        } catch (IOException | SecurityException ignored) {
            return "unreadable\n";
        }
    }

    synchronized String report() {
        StringBuilder counts = new StringBuilder();
        samples.forEach((key, sample) -> {
            if (sample.suppressed > 0) counts.append(key).append(" repeats=").append(sample.suppressed).append('\n');
        });
        return (counts.length() == 0 ? "" : "\n[recent repeats]\n" + counts)
                + "\n[last failure]\n" + (recentFailure != null ? recentFailure : tail(failure, FAILURE_LIMIT))
                + "\n[events / unix ms]\n" + tail(previous, missed ? LIMIT / 2 : LIMIT) + tail(current, LIMIT)
                + (missed ? "\n[incomplete disk log / memory]\n" + String.join("", memory) : "");
    }
}
