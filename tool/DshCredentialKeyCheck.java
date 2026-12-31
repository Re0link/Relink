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
            var fallback = new ProcessBuilder("node", "-e",
                    "if (process.env.RELINK_SESSION_CREDENTIALS!=='1' || " +
                    "require('fs').readFileSync(0,'utf8')!=='invite') process.exit(1)");
            var reports = new java.util.ArrayList<Exception>();
            for (var problem : new Exception[]{new java.security.KeyStoreException(),
                    new java.security.ProviderException(), new java.io.IOException()}) {
                var session = DshCredentialKey.start(fallback, () -> {
                    if (problem instanceof java.security.KeyStoreException e) throw e;
                    if (problem instanceof java.io.IOException e) throw e;
                    throw (RuntimeException) problem;
                }, reports::add);
                try (var pipe = session.getOutputStream()) { pipe.write("invite".getBytes()); }
                if (session.waitFor() != 0 || reports.get(reports.size()-1) != problem) throw new AssertionError();
            }
            if (reports.size() != 3) throw new AssertionError();
            var missing = new ProcessBuilder(root.resolve("missing").toString());
            var unused = DshCredentialKey.derive(master);
            try {
                DshCredentialKey.start(missing, () -> unused, reports::add);
                throw new AssertionError();
            } catch (java.io.IOException expectedFailure) {
                if (reports.size() != 3 || !Arrays.equals(unused, new byte[32])) throw new AssertionError();
            }
            System.out.println("PASS: 3 session fallbacks, no credential bytes, launch failure not retried");
            System.out.println("PASS: simulated master, key derivation, startup pipe, buffer clearing, file marker");
        } finally {
            Files.deleteIfExists(file);
            Files.delete(root);
        }
    }
}
