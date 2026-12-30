package app.rp.relink;

import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Arrays;
import javax.crypto.KeyGenerator;

public final class DshCredentialKeyCheck {
    public static void main(String[] args) throws Exception {
        var root = Files.createTempDirectory("relink-key-check");
        var file = root.resolve(".credentials.yaml");
        try {
            if (DshCredentialKey.encrypted(root)) throw new AssertionError();
            Files.writeString(file, "version: 1\n");
            if (DshCredentialKey.encrypted(root)) throw new AssertionError();
            Files.writeString(file, "RELINK-DSH-GCM-1.fixture");
            if (!DshCredentialKey.encrypted(root)) throw new AssertionError();
            var generator = KeyGenerator.getInstance("HmacSHA256");
            var master = generator.generateKey();
            var key = DshCredentialKey.derive(master);
            if (key.length != 32 || !Arrays.equals(key, DshCredentialKey.derive(master))
                    || Arrays.equals(key, DshCredentialKey.derive(generator.generateKey()))) throw new AssertionError();
            var expected = MessageDigest.getInstance("SHA-256").digest(key);
            var launch = new ProcessBuilder("node", "-e",
                    "const b=Buffer.alloc(32); if(require('fs').readSync(0,b)!==32) process.exit(1);" +
                    "process.stdout.write(require('crypto').createHash('sha256').update(b).digest())");
            var process = DshCredentialKey.start(launch, key);
            process.getOutputStream().close();
            if (process.waitFor() != 0 || !Arrays.equals(key, new byte[32])
                    || !Arrays.equals(expected, process.getInputStream().readAllBytes())) throw new AssertionError();
            System.out.println("PASS: simulated master, key derivation, startup pipe, buffer clearing, file marker");
        } finally {
            Files.deleteIfExists(file);
            Files.delete(root);
        }
    }
}
