package app.rp.relink;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.security.SecureRandom;
import java.util.Arrays;

final class PrivateCredentialKeys {
    private static final int SIZE = 32;

    static synchronized byte[] load(Path root, String name, boolean create) throws IOException {
        Path dir = root.resolve(".relink-keys");
        if (Files.isSymbolicLink(dir)) throw new IOException("Invalid key directory");
        Path key = dir.resolve(name);
        if (Files.isSymbolicLink(key)) throw new IOException("Invalid key file");
        try {
            if (Files.size(key) != SIZE) throw new IOException("Invalid key size");
            byte[] bytes = Files.readAllBytes(key);
            if (bytes.length != SIZE) throw new IOException("Incomplete key");
            return bytes;
        } catch (NoSuchFileException missing) {
            if (!create || Files.exists(key, LinkOption.NOFOLLOW_LINKS)) throw missing;
        }
        Files.createDirectories(dir);
        Path tmp = Files.createTempFile(dir, name, ".tmp");
        byte[] bytes = new byte[SIZE];
        try {
            new SecureRandom().nextBytes(bytes);
            Files.write(tmp, bytes, StandardOpenOption.WRITE, StandardOpenOption.SYNC);
            Files.move(tmp, key, StandardCopyOption.ATOMIC_MOVE);
            return bytes;
        } catch (IOException | RuntimeException error) {
            Arrays.fill(bytes, (byte) 0);
            throw error;
        } finally {
            Files.deleteIfExists(tmp);
        }
    }
}
