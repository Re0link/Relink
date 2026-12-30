package app.rp.relink;

final class PreviewPlacement {
    private final int frameWidth, frameHeight, minimum, initial, offset;
    private int left, top, right, bottom;
    private int preferredWidth, preferredX, preferredY;
    private int startX, startY, startWidth;
    int x, y, width, height;

    PreviewPlacement(float density, int frameWidth, int frameHeight) {
        this.frameWidth = frameWidth;
        this.frameHeight = frameHeight;
        minimum = Math.round(116 * density);
        initial = Math.round(168 * density);
        offset = Math.round(76 * density);
    }

    // Keep the user's placement while an IME or a short landscape viewport limits it.
    boolean fit(int left, int top, int right, int bottom) {
        if (right <= left + frameWidth || bottom <= top + frameHeight) return false;
        this.left = left;
        this.top = top;
        this.right = right;
        this.bottom = bottom;
        if (preferredWidth == 0) {
            preferredWidth = Math.max(minimum, Math.min(initial, (right - left) / 2));
            preferredX = right - preferredWidth;
            preferredY = top + offset;
        }
        return place(preferredX, preferredY, preferredWidth);
    }

    void begin() {
        startX = x;
        startY = y;
        startWidth = width;
    }

    boolean move(int dx, int dy) {
        if (!place(startX + dx, startY + dy, width)) return false;
        preferredX = x;
        preferredY = y;
        return true;
    }

    boolean resize(boolean fromLeft, int dx, int dy) {
        int horizontal = fromLeft ? -dx : dx;
        int vertical = Math.round(dy * 9f / 16);
        int delta = Math.abs(horizontal) >= Math.abs(vertical) ? horizontal : vertical;
        int next = boundedWidth(startWidth + delta);
        if (!place(fromLeft ? startX + startWidth - next : startX, startY, next)) return false;
        preferredWidth = width;
        preferredX = x;
        preferredY = y;
        return true;
    }

    private int boundedWidth(int requested) {
        int available = Math.min(right - left, (bottom - top - frameHeight) * 9 / 16 + frameWidth);
        return Math.min(available, Math.max(minimum, requested));
    }

    private boolean place(int px, int py, int requested) {
        int w = boundedWidth(requested);
        int h = frameHeight + (w - frameWidth) * 16 / 9;
        int nx = Math.max(left, Math.min(px, right - w));
        int ny = Math.max(top, Math.min(py, bottom - h));
        if (nx == x && ny == y && w == width) return false;
        x = nx;
        y = ny;
        width = w;
        height = h;
        return true;
    }
}
