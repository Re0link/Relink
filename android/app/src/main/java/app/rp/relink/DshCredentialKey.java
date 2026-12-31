package app.rp.relink;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.function.Consumer;

final class DshCredentialKey {
    static Process start(ProcessBuilder launch, Path root, Consumer<Exception> unavailable) throws IOException {
        Path home = Paths.get(launch.environment().get("DSH_HOME"));
        final byte[] key;
        launch.environment().remove("RELINK_SESSION_CREDENTIALS");
        try {
            key = PrivateCredentialKeys.load(root, "dsh", Files.notExists(home.resolve(".relink-credentials")));
        } catch (IOException | RuntimeException failure) {
            unavailable.accept(failure);
            launch.environment().put("RELINK_SESSION_CREDENTIALS", "1");
            return launch.start();
        }
        return start(launch, key);
    }

    static Process start(ProcessBuilder launch, byte[] key) throws IOException {
        try {
            Process process = launch.start();
            try {
                OutputStream pipe = process.getOutputStream();
                pipe.write(key);
                pipe.flush();
                return process;
            } catch (IOException | RuntimeException error) {
                process.destroyForcibly();
                throw error;
            }
        } finally {
            Arrays.fill(key, (byte) 0);
        }
    }
}
