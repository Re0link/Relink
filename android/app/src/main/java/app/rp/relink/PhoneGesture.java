package app.rp.relink;

final class PhoneGesture {
    final float x, y, endX, endY;
    final int duration, steps;

    private PhoneGesture(float x, float y, float endX, float endY, int duration, int steps) {
        this.x = x;
        this.y = y;
        this.endX = endX;
        this.endY = endY;
        this.duration = duration;
        this.steps = steps;
    }

    static PhoneGesture tap(float x, float y, int hold, int timeout) {
        if (hold < 0 || hold > 1500 || (hold > 0 && hold < timeout + 80))
            throw new IllegalArgumentException("INVALID_HOLD: use at least " + (timeout + 80) + " ms");
        return new PhoneGesture(x, y, x, y, hold, 0);
    }

    static PhoneGesture drag(float x, float y, float endX, float endY) {
        if (Math.hypot(endX - x, endY - y) < 24) throw new IllegalArgumentException("DRAG_TOO_SHORT");
        return new PhoneGesture(x, y, endX, endY, 320, 20);
    }

    static PhoneGesture scroll(float x, float y, int dx, int dy, int width, int height) {
        if (dx < -10 || dx > 10 || dy < -10 || dy > 10 || (dx == 0 && dy == 0))
            throw new IllegalArgumentException("INVALID_SCROLL");
        return drag(x, y, Math.max(0, Math.min(width - 1, x + dx * width / 14f)),
                Math.max(0, Math.min(height - 1, y + dy * height / 14f)));
    }
}
