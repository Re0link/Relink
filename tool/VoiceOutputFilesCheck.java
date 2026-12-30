package app.rp.relink;

import java.io.File;
import java.nio.file.Files;

public final class VoiceOutputFilesCheck {
    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("relink-voice").toFile().getCanonicalFile();
        root.deleteOnExit();
        for (String name : new String[]{"reading-test.wav", "preview-test.wav", "clip.mp3", "clip.m4a", "clip.ogg", "clip.wav.part", "clip.mp3.heard"}) {
            File file = new File(root, name);
            Files.createFile(file.toPath());
            file.deleteOnExit();
            File result = VoiceOutputFiles.resolve(root, file.getPath());
            if (name.endsWith(".part") || name.endsWith(".heard")) {
                if (result != null) throw new AssertionError(name);
            } else if (!file.equals(result)) throw new AssertionError(name);
        }
        File sub = Files.createDirectory(root.toPath().resolve("sub")).toFile();
        sub.deleteOnExit();
        if (VoiceOutputFiles.resolve(sub, new File(sub, "../reading-test.wav").getPath()) != null
                || VoiceOutputFiles.resolve(root, new File(root, "missing.wav").getPath()) != null
                || VoiceOutputFiles.resolve(root, null) != null) throw new AssertionError();
        System.out.println("VoiceOutputFiles: WAV, MP3, M4A, OGG, missing file, sidecars and directory boundary OK");
    }
}
