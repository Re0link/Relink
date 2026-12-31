package app.rp.relink;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.util.Arrays;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

final class CloudPassword {
    static String transform(Path root, boolean seal, String binding, String value)
            throws GeneralSecurityException, IOException {
        if (binding.isEmpty() || value.isEmpty()) throw new IllegalArgumentException();
        byte[] secret = PrivateCredentialKeys.load(root, "ssh", seal);
        SecretKeySpec key;
        try {
            key = new SecretKeySpec(secret, "AES");
        } finally {
            Arrays.fill(secret, (byte) 0);
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        byte[] aad = binding.getBytes(StandardCharsets.UTF_8);
        if (seal) {
            cipher.init(Cipher.ENCRYPT_MODE, key);
            cipher.updateAAD(aad);
            byte[] iv = cipher.getIV();
            if (iv.length != 12) throw new GeneralSecurityException("Invalid IV");
            byte[] encrypted = cipher.doFinal(value.getBytes(StandardCharsets.UTF_8));
            byte[] result = Arrays.copyOf(iv, iv.length + encrypted.length);
            System.arraycopy(encrypted, 0, result, iv.length, encrypted.length);
            return Base64.getEncoder().encodeToString(result);
        }
        byte[] bytes = Base64.getDecoder().decode(value);
        if (bytes.length <= 28) throw new GeneralSecurityException("Invalid credential");
        cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, bytes, 0, 12));
        cipher.updateAAD(aad);
        return new String(cipher.doFinal(bytes, 12, bytes.length - 12), StandardCharsets.UTF_8);
    }
}
