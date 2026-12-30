package app.rp.relink;

import androidx.annotation.Keep;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.function.LongConsumer;

// librelink_archive.so exports this exact JNI class and method name.
@Keep
public final class RuntimeArchiveExtractor {
    private RuntimeArchiveExtractor() {}

    public static void extract(File archive, File destination, long unpackedBytes) throws IOException {
        try {
            System.loadLibrary("relink_archive");
            byte[] failure = unpack(archive.getAbsolutePath(), destination.getAbsolutePath(),
                    destination.getName().equals("rootfs"), unpackedBytes, bytes -> {});
            if (failure != null) throw new IOException(new String(failure, StandardCharsets.UTF_8));
        } catch (UnsatisfiedLinkError error) {
            throw new IOException("无法加载内置解压器：" + error.getMessage(), error);
        }
    }

    private static native byte[] unpack(String archive, String destination, boolean rootfs,
                                        long unpackedBytes, LongConsumer progress);
}
