package app.rp.relink;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.math.BigInteger;
import java.nio.file.DirectoryStream;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Locale;
import java.util.Properties;

final class DshRuntimeInstaller {
    interface Assets {
        InputStream open(String name) throws IOException;
    }

    interface Extractor {
        void extract(File archive, File destination, long unpackedBytes) throws IOException;
    }

    // Both startup and history run under LocalDshHost.runtimeLock. On a version
    // hit neither should scan files, read archives or load JNI (DshRuntimeInstallerCheck).
    static File install(File cache, String revision, Assets assets, Extractor extractor) throws IOException {
        return install(cache, revision, assets, extractor, false);
    }

    static File install(File cache, String revision, Assets assets, Extractor extractor, boolean repair) throws IOException {
        if (!revision.matches("[a-f0-9]{20}")) throw new IOException("Invalid DSH runtime version");
        Path installed = cache.toPath().resolve(revision);
        if (!repair && Files.isDirectory(installed, LinkOption.NOFOLLOW_LINKS)) return installed.toFile();

        Properties metadata = new Properties();
        try (InputStream input = assets.open("dsh/archives.properties")) {
            metadata.load(input);
        }
        Path root = Files.createDirectories(cache.toPath());
        try (DirectoryStream<Path> leftovers = Files.newDirectoryStream(root, "staging-*")) {
            for (Path path : leftovers) removeStaging(path);
        }
        Path staging = Files.createTempDirectory(root, "staging-");
        try {
            byte[] buffer = new byte[128 * 1024];
            for (String name : new String[]{"rootfs", "node", "git", "host"}) {
                Path archive = staging.resolve(name + ".archive");
                Path target = Files.createDirectories(staging.resolve(name.equals("host") ? "app" : "rootfs"));
                try {
                    verifyAndCopy(assets, name, archive, metadata, buffer);
                    extractor.extract(archive.toFile(), target.toFile(), size(metadata, name + ".unpackedBytes"));
                } catch (IOException e) {
                    throw new IOException("DSH " + name + ": " + e.getMessage(), e);
                }
                Files.delete(archive);
            }
            for (String entry : new String[]{"rootfs/usr/bin/node", "app/android-node-bootstrap.cjs",
                    "app/android-local-host.mjs", "app/android-credentials.mjs",
                    "app/local-host.mjs", "app/local-history.mjs"}) {
                if (!Files.isRegularFile(staging.resolve(entry))) throw new IOException("Missing DSH " + entry);
            }
            Path old = null;
            if (repair && Files.exists(installed, LinkOption.NOFOLLOW_LINKS)) {
                old = staging.resolveSibling(staging.getFileName() + "-old");
                Files.move(installed, old, StandardCopyOption.ATOMIC_MOVE);
            }
            try {
                Files.move(staging, installed, StandardCopyOption.ATOMIC_MOVE);
            } catch (IOException failure) {
                if (old != null) Files.move(old, installed, StandardCopyOption.ATOMIC_MOVE);
                throw failure;
            }
            if (old != null) {
                try { removeStaging(old); } catch (IOException ignored) { /* next install cleans staging */ }
            }
            return installed.toFile();
        } catch (IOException | RuntimeException | Error failure) {
            try {
                removeStaging(staging);
            } catch (IOException cleanup) {
                failure.addSuppressed(cleanup);
            }
            throw failure;
        }
    }

    private static long size(Properties metadata, String key) throws IOException {
        try {
            long value = Long.parseLong(metadata.getProperty(key));
            if (value > 0) return value;
        } catch (NumberFormatException error) {
            throw new IOException("Invalid DSH " + key, error);
        }
        throw new IOException("Invalid DSH " + key);
    }

    private static void verifyAndCopy(Assets assets, String name, Path archive, Properties metadata,
                                      byte[] buffer) throws IOException {
        MessageDigest digest;
        try {
            digest = MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException error) {
            throw new AssertionError(error);
        }
        long remaining = size(metadata, name + ".bytes");
        try (InputStream input = assets.open("dsh/" + name + ".archive");
             var output = Files.newOutputStream(archive)) {
            int count;
            while ((count = input.read(buffer)) != -1) {
                remaining -= count;
                if (remaining < 0) throw new IOException("Archive too large");
                digest.update(buffer, 0, count);
                output.write(buffer, 0, count);
            }
        }
        String hash = String.format(Locale.ROOT, "%064x", new BigInteger(1, digest.digest()));
        if (remaining != 0 || !hash.equals(metadata.getProperty(name + ".sha256"))) {
            throw new IOException("Archive verification failed");
        }
    }

    private static void removeStaging(Path root) throws IOException {
        // The rootfs contains symlinks. Never recurse into their targets.
        Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
            @Override public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) throws IOException {
                Files.delete(file);
                return FileVisitResult.CONTINUE;
            }

            @Override public FileVisitResult postVisitDirectory(Path directory, IOException error) throws IOException {
                if (error != null) throw error;
                Files.delete(directory);
                return FileVisitResult.CONTINUE;
            }
        });
    }
}
