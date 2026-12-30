package app.rp.relink;

import java.io.File;
import java.io.IOException;

final class VoiceOutputFiles {
    // Validate the private output location, not a list of codecs. The Android
    // extractor reads the container. Partial writes and read receipts are not audio.
    static File resolve(File directory, String path) {
        if (path == null) return null;
        try {
            File file = new File(path).getCanonicalFile();
            String name = file.getName();
            if (!directory.equals(file.getParentFile()) || !file.isFile()
                    || name.endsWith(".part") || name.endsWith(".heard")) return null;
            return file;
        } catch (IOException | SecurityException ignored) {
            return null;
        }
    }
}
