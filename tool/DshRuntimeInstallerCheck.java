package app.rp.relink;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.List;

public final class DshRuntimeInstallerCheck {
    private static final String FIRST = "11111111111111111111";
    private static final String SECOND = "22222222222222222222";

    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    private static void expectFailure(Path root, DshRuntimeInstaller.Assets assets,
                                      DshRuntimeInstaller.Extractor extract, String message) throws IOException {
        try {
            DshRuntimeInstaller.install(root.toFile(), SECOND, assets, extract);
            throw new AssertionError("Unexpected install");
        } catch (IOException expected) {
            check(expected.getMessage().contains(message));
        }
        try (var files = Files.list(root)) {
            check(files.toList().equals(List.of(root.resolve(FIRST))));
        }
        check(Files.isRegularFile(root.resolve(FIRST + "/app/local-host.mjs")));
    }

    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("dsh-install-check");
        try {
            run(root);
        } finally {
            try (var files = Files.walk(root)) {
                for (Path path : files.sorted(java.util.Comparator.reverseOrder()).toList()) Files.delete(path);
            }
        }
    }

    private static void run(Path root) throws Exception {
        var files = new HashMap<String, byte[]>();
        var meta = new StringBuilder();
        for (String name : List.of("rootfs", "node", "git", "host")) {
            byte[] payload = name.getBytes();
            files.put("dsh/" + name + ".archive", payload);
            String hash = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(payload));
            meta.append(name + ".bytes=" + payload.length + "\n" + name + ".sha256=" + hash
                    + "\n" + name + ".unpackedBytes=4096\n");
        }
        files.put("dsh/archives.properties", meta.toString().getBytes());
        var reads = new ArrayList<String>();
        var unpacks = new ArrayList<String>();
        DshRuntimeInstaller.Assets assets = name -> {
            reads.add(name);
            return new ByteArrayInputStream(files.get(name));
        };
        DshRuntimeInstaller.Extractor extract = (archive, target, bytes) -> {
            String name = Files.readString(archive.toPath());
            unpacks.add(name);
            check(bytes == 4096 && target.getName().equals(name.equals("host") ? "app" : "rootfs"));
            if (name.equals("node")) Files.createFile(Files.createDirectories(target.toPath().resolve("usr/bin")).resolve("node"));
            if (name.equals("host")) {
                for (String file : List.of("local-host.mjs", "local-history.mjs", "android-node-bootstrap.cjs",
                        "android-local-host.mjs", "android-credentials.mjs")) {
                    Files.createFile(target.toPath().resolve(file));
                }
            }
        };
        Path abandoned = Files.createDirectory(root.resolve("staging-abandoned"));
        Files.createFile(abandoned.resolve("node.archive"));
        for (int i = 0; i <= 100; i++) {
            File installed = DshRuntimeInstaller.install(root.toFile(), FIRST, assets, extract);
            check(installed.toPath().equals(root.resolve(FIRST)));
        }
        check(!Files.exists(abandoned) && reads.size() == 5);
        check(unpacks.equals(List.of("rootfs", "node", "git", "host")));
        byte[] original = files.get("dsh/node.archive");
        for (String bad : List.of("nod", "fake", "nodes")) {
            files.put("dsh/node.archive", bad.getBytes());
            unpacks.clear();
            expectFailure(root, assets, extract, "DSH node");
            check(unpacks.equals(List.of("rootfs")));
        }
        files.put("dsh/node.archive", original);
        expectFailure(root, assets, (a, d, n) -> { throw new IOException("interrupted"); }, "interrupted");
        expectFailure(root, assets, (a, d, n) -> {}, "Missing DSH");
        unpacks.clear();
        DshRuntimeInstaller.install(root.toFile(), SECOND, assets, extract);
        check(unpacks.size() == 4 && Files.isDirectory(root.resolve(FIRST)));
        Path data = Files.writeString(root.resolve("chat.txt"), "keep");
        Path host = root.resolve(FIRST + "/app/local-host.mjs");
        Files.writeString(host, "damaged");
        try {
            DshRuntimeInstaller.install(root.toFile(), FIRST, assets, (a, d, n) -> { throw new IOException("full"); }, true);
            throw new AssertionError();
        } catch (IOException expected) {
            check(Files.readString(host).equals("damaged"));
        }
        unpacks.clear();
        DshRuntimeInstaller.install(root.toFile(), FIRST, assets, extract, true);
        check(unpacks.size() == 4 && Files.size(host) == 0 && Files.readString(data).equals("keep"));
        System.out.println("PASS: 4 initial extractions, 0 for 100 repeats, failed updates cleaned, retry succeeded");
    }
}
