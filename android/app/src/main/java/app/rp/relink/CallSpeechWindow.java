package app.rp.relink;

import java.nio.ByteBuffer;

/** Per-call utterance boundary. The local recognizer still verifies speech with Silero. */
final class CallSpeechWindow {
    private final int sampleRate;
    private final short[] prefix;
    private int head, buffered, onset, quiet;
    private double floor = -1;
    private double onsetLow = Double.MAX_VALUE, onsetHigh;
    private int observed;
    private double low = Double.MAX_VALUE, high;
    private boolean active;
    private float level;

    CallSpeechWindow(int rate) {
        sampleRate = rate;
        prefix = new short[rate / 2];
    }

    boolean active() { return active; }
    float level() { return level; }

    // Run on every audio block, including levels too similar to repaint.
    // Idle audio only rotates through the prefix. Never rescan elapsed silence.
    boolean accept(short[] samples, int count, double rms, ByteBuffer wave) {
        // Ignore zero-filled startup blocks. A stationary fan switching on
        // mid-sentence must not hold a recording open until its hard limit.
        if (floor < 0 && rms > 0) floor = rms;
        if (rms > 0) {
            low = Math.min(low, rms);
            high = Math.max(high, rms);
            observed += count;
            if (observed >= sampleRate) {
                if (high <= low * 1.8 && (active || onset == 0 || high < low * 1.12)) {
                    floor = low + (high - low) * .4;
                    onset = 0;
                }
                low = Double.MAX_VALUE;
                high = 0;
                observed = 0;
            }
        }
        double base = Math.max(1, floor);
        double contrast = rms / base;
        level = (float) Math.min(1, Math.max(0, contrast - 1.25) * .27);
        if (!active) {
            if (contrast >= 2) {
                onset += count;
                onsetLow = Math.min(onsetLow, rms);
                onsetHigh = Math.max(onsetHigh, rms);
            } else {
                onset = onsetHigh < onsetLow * 1.12 ? 0 : Math.max(0, onset - count);
                if (rms > 0) floor += (rms - floor) * (rms < floor ? .25 : .04);
            }
            // Reuse the 50 ms RMS. Reject short bumps and a steady jump in
            // room noise before committing the prefix or calling recognition.
            if (onset == 0) {
                onsetLow = Double.MAX_VALUE;
                onsetHigh = 0;
            }
            if (onset < sampleRate / 5 || onsetHigh < onsetLow * 1.12 || contrast < 2) {
                int first = Math.min(count, prefix.length - head);
                System.arraycopy(samples, 0, prefix, head, first);
                System.arraycopy(samples, first, prefix, 0, count - first);
                head = (head + count) % prefix.length;
                buffered = Math.min(buffered + count, prefix.length);
                return false;
            }
            active = true;
            int start = buffered == prefix.length ? head : 0;
            for (int i = 0; i < buffered; i++) {
                wave.putShort(prefix[(start + i) % prefix.length]);
            }
        }
        for (int i = 0; i < count; i++) wave.putShort(samples[i]);
        quiet = contrast < 1.55 ? quiet + count : 0;
        return quiet >= sampleRate * 550 / 1000;
    }

    // Only boost quiet utterances, once before encoding the completed WAV.
    static void amplify(ByteBuffer wave, int header) {
        int peak = 0;
        for (int i = header; i < wave.position(); i += 2) {
            peak = Math.max(peak, Math.abs((int) wave.getShort(i)));
            if (peak >= 8192) return;
        }
        if (peak == 0) return;
        double gain = Math.min(12, 8192.0 / peak);
        for (int i = header; i < wave.position(); i += 2) {
            wave.putShort(i, (short) (wave.getShort(i) * gain));
        }
    }
}
