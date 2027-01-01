package app.rp.relink;

import java.nio.file.Files;

public final class DshJournalCheck {
    public static void main(String[] args) throws Exception {
        var dir = Files.createTempDirectory("dsh-journal");
        try {
            var log = new DshJournal(dir.toFile());
            if (!DshJournal.classify("dlopen failed: wrong ELF class").equals("abi")
                    || !DshJournal.classify("Cannot run program, error=28,").equals("storage")
                    || !DshJournal.classify("ERR_MODULE_NOT_FOUND").equals("module")
                    || !DshJournal.classify("Archive verification failed").equals("checksum")) throw new AssertionError();
            for (int i = 0; i < 1000; i++) log.sample("task=request", "task=request", false, i);
            if (Files.readAllLines(dir.resolve("events.log")).size() != 1 ||
                    !log.report().contains("repeats=999")) throw new AssertionError();
            log.sample("task=failed", "task=failed", true, 1200);
            log.sample("task=request", "task=request", false, 60000);
            if (!log.report().contains("priorRepeats=999") ||
                    Files.readAllLines(dir.resolve("events.log")).size() != 3) throw new AssertionError();
            log.record("stage=unpack", false);
            log.record("reason=" + DshJournal.classify("ENOSPC token=hidden http://localhost/?key=hidden"), true);
            for (int i=0;i<2400;i++) log.record("connected " + i + "x".repeat(130), false);
            String report = new DshJournal(dir.toFile()).report();
            if (!report.contains("unpack") || !report.contains("reason=storage") || report.contains("hidden")
                    || !report.contains("connected 2399") || report.contains("connected 0x")) throw new AssertionError();
            try (var files = Files.list(dir)) {
                var all = files.toList();
                if (all.size() != 3) throw new AssertionError();
                for (var f : all) if (Files.size(f) > (f.endsWith("failure.log") ? 8192 : 98304)) throw new AssertionError();
            }
            var blocked = new DshJournal(dir.resolve("events.log").toFile());
            blocked.record("fault", true);
            if (!blocked.report().contains("fault")) throw new AssertionError();
            System.out.println("PASS: 1000 repeats -> 1 write, 2400 events, 200 KiB cap, last failure survived rotation, I/O fallback");
        } finally {
            try (var files = Files.list(dir)) { for (var f : files.toList()) Files.delete(f); }
            Files.delete(dir);
        }
    }
}
