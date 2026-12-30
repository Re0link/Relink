package app.rp.relink;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

public final class CallSpeechWindowCheck {
    private static final int RATE = 16000, BLOCK = RATE / 20;
    private final CallSpeechWindow detector = new CallSpeechWindow(RATE);
    private final ByteBuffer wave = ByteBuffer.allocate(8 * 2 * RATE).order(ByteOrder.LITTLE_ENDIAN);
    private final short[] audio = new short[BLOCK];

    private boolean push(int rms) {
        Arrays.fill(audio, (short) rms);
        return detector.accept(audio, BLOCK, rms, wave);
    }

    private static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    private void run(int background) {
        for (int i = 0; i < 5; i++) check(!push(0));
        for (int i = 0; i < 2400; i++) check(!push(background + i % 5));
        for (int i = 0; i < 3; i++) check(!push(background * (6 - i)));
        for (int i = 0; i < 14; i++) check(!push(background));
        check(!detector.active() && wave.position() == 0);
        for (int i = 0; i < 8; i++) check(!push(background * (3 + i % 3)));
        check(detector.active() && detector.level() > 0);
        check(wave.position() == (10 + 5) * 2 * BLOCK);
        check(wave.getShort(0) == background);
        check(wave.getShort(7 * 2 * BLOCK) == background * 3);
        for (int i = 0; i < 8; i++) check(!push(background));
        check(!push(background * 3));
        for (int i = 0; i < 10; i++) check(!push(background));
        check(push(background));
        CallSpeechWindow.amplify(wave, 0);
        if (background < 50) check(wave.getShort(7 * 2 * BLOCK) > background * 3);
    }

    public static void main(String[] args) {
        for (int noise : new int[]{10, 25, 90, 225, 450}) {
            new CallSpeechWindowCheck().run(noise);
        }
        CallSpeechWindowCheck room = new CallSpeechWindowCheck();
        room.push(30);
        for (int i = 0; i < 60; i++) check(!room.push(200));
        check(!room.detector.active() && room.wave.position() == 0);
        for (int i = 0; i < 4; i++) check(!room.push(600 + i * 100));
        check(room.detector.active());
        ByteBuffer loud = ByteBuffer.allocate(4).putShort((short)1).putShort(Short.MIN_VALUE);
        CallSpeechWindow.amplify(loud, 2);
        check(loud.getShort(0) == 1 && loud.getShort(2) == Short.MIN_VALUE);
        System.out.println("Passed: 5 noise levels, 120 s idle, 400 ms pause, 550 ms stop, fan and gain");
    }
}
