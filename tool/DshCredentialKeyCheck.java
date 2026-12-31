package app.rp.relink;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;

public final class DshCredentialKeyCheck {
    private static byte[] start(Path root, Path home, ArrayList<Exception> failures) throws Exception {
        var launch = new ProcessBuilder("node", "-e",
                "const b=require('fs').readFileSync(0);" +
                "if(process.env.RELINK_SESSION_CREDENTIALS==='1')process.exit(b.length===0?0:1);" +
                "if(b.length!==32)process.exit(1);" +
                "process.stdout.write(require('crypto').createHash('sha256').update(b).digest())");
        launch.environment().put("DSH_HOME", home.toString());
        var child = DshCredentialKey.start(launch, root, failures::add);
        child.getOutputStream().close();
        if (child.waitFor() != 0) throw new AssertionError();
        return child.getInputStream().readAllBytes();
    }

    public static void main(String[] args) throws Exception {
        var root = Files.createTempDirectory("relink-key-check");
        try {
            var home = Files.createDirectories(root.resolve("dsh/home"));
            var failures = new ArrayList<Exception>();
            var first = start(root, home, failures);
            var keyDir = root.resolve(".relink-keys");
            var secret = Files.readAllBytes(keyDir.resolve("dsh"));
            if (secret.length != 32 || !Arrays.equals(first, MessageDigest.getInstance("SHA-256").digest(secret)))
                throw new AssertionError();
            Files.writeString(home.resolve(".relink-credentials"), "fixture");
            if (!Arrays.equals(first, start(root, home, failures)) || !failures.isEmpty()) throw new AssertionError();

            String binding = "role/endpoint/fingerprint";
            String value = "test password";
            String sealed = CloudPassword.transform(root, true, binding, value);
            if (sealed.equals(value) || sealed.equals(CloudPassword.transform(root, true, binding, value)))
                throw new AssertionError();
            if (Arrays.equals(secret, Files.readAllBytes(keyDir.resolve("ssh")))) throw new AssertionError();
            if (!value.equals(CloudPassword.transform(root, false, binding, sealed))) throw new AssertionError();
            try {
                CloudPassword.transform(root, false, "other", sealed);
                throw new AssertionError();
            } catch (GeneralSecurityException expected) {}
            Files.delete(keyDir.resolve("ssh"));
            try {
                CloudPassword.transform(root, false, binding, sealed);
                throw new AssertionError();
            } catch (IOException expected) {}
            if (Files.exists(keyDir.resolve("ssh"))) throw new AssertionError();
            Files.delete(keyDir.resolve("dsh"));
            if (start(root, home, failures).length != 0 || failures.size() != 1 ||
                    Files.exists(keyDir.resolve("dsh"))) throw new AssertionError();
            if (!Files.readString(home.resolve(".relink-credentials")).equals("fixture")) throw new AssertionError();
            var missing = new ProcessBuilder(root.resolve("missing").toString());
            try {
                DshCredentialKey.start(missing, secret);
                throw new AssertionError();
            } catch (IOException expected) {
                if (!Arrays.equals(secret, new byte[32])) throw new AssertionError();
            }
            System.out.println("PASS: restart, independent keys, SSH binding, missing keys, pipe and buffer clearing");
        } finally {
            try (var paths = Files.walk(root)) {
                for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.delete(path);
            }
        }
    }
}
