package app.rp.relink;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.function.Consumer;
import javax.crypto.KeyGenerator;
import javax.crypto.Mac;
import javax.crypto.SecretKey;

final class DshCredentialKey {
    private static final String STORE = "AndroidKeyStore";
    private static final String ALIAS = "relink.dsh.credentials.v1";

    static boolean encrypted(Path home) throws IOException {
        String marker = "RELINK-DSH-";
        try (var input = Files.newInputStream(home.resolve(".credentials.yaml"))) {
            for (int i = 0; i < marker.length(); i++) {
                if (input.read() != marker.charAt(i)) return false;
            }
            return true;
        } catch (NoSuchFileException absent) {
            return false;
        }
    }

    private static SecretKey master(Path home) throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance(STORE);
        store.load(null);
        if (store.containsAlias(ALIAS)) {
            SecretKey key = (SecretKey) store.getKey(ALIAS, null);
            if (key == null) throw new GeneralSecurityException("Credential key unavailable");
            return key;
        }
        if (encrypted(home)) throw new GeneralSecurityException("Credential key unavailable");
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, STORE);
        generator.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                .setKeySize(256)
                .setUserAuthenticationRequired(false)
                .build());
        return generator.generateKey();
    }

    static byte[] derive(SecretKey master) throws GeneralSecurityException {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(master);
        return mac.doFinal("Relink/DSH/credentials/AES-256-GCM/v1\001".getBytes(StandardCharsets.US_ASCII));
    }

    interface KeySource {
        byte[] load() throws GeneralSecurityException, IOException;
    }

    static Process start(ProcessBuilder launch, Consumer<Exception> unavailable) throws IOException {
        Path home = Paths.get(launch.environment().get("DSH_HOME"));
        return start(launch, () -> derive(master(home)), unavailable);
    }

    static Process start(ProcessBuilder launch, KeySource source, Consumer<Exception> unavailable) throws IOException {
        final byte[] key;
        launch.environment().remove("RELINK_SESSION_CREDENTIALS");
        try {
            key = source.load();
        } catch (GeneralSecurityException | IOException | RuntimeException failure) {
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
