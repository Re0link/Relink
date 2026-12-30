package app.rp.relink;

final class PreviewGesture {
    interface Sink {
        void send(int action, float x, float y, long down, long time);
    }

    private static final int DOWN = 0, UP = 1, MOVE = 2, CANCEL = 3;
    private final Sink sink;
    private long down = -1;
    private float x, y;

    PreviewGesture(Sink sink) {
        this.sink = sink;
    }

    void accept(int action, int pointers, int width, int height, float rawX, float rawY, long start, long time) {
        if (pointers != 1 || action == CANCEL || width <= 0 || height <= 0) {
            cancel(time);
            return;
        }
        if (action == DOWN) {
            cancel(time);
            down = start;
        }
        if (down < 0 || down != start || action < DOWN || action > MOVE) return;
        float nextX = Math.max(0f, Math.min(719f, rawX * 720f / width));
        float nextY = Math.max(0f, Math.min(1279f, rawY * 1280f / height));
        // Stationary MOVE events need no Binder call. Preserve UP even at the same position.
        if (action == MOVE && x == nextX && y == nextY) return;
        x = nextX;
        y = nextY;
        sink.send(action, x, y, down, time);
        if (action == UP) down = -1;
    }

    void cancel(long time) {
        if (down >= 0) sink.send(CANCEL, x, y, down, time);
        down = -1;
    }
}
