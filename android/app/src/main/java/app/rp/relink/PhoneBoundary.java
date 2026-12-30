package app.rp.relink;

final class PhoneBoundary {
    private final int display;
    private int window = -1;
    private int task = -1;
    private volatile boolean exited;

    PhoneBoundary(int display) {
        if (display <= 0) throw new IllegalArgumentException("INVALID_DISPLAY");
        this.display = display;
    }

    synchronized void observe(int window, int task) {
        requireInside();
        this.window = window;
        if (task >= 0) this.task = task;
    }

    synchronized boolean owns(int windowId, int taskId) {
        return !exited && windowId >= 0 && window == windowId && taskId == task;
    }

    synchronized void selecting() {
        requireInside();
        task = window = -1;
    }

    synchronized boolean moved(int otherDisplay, int otherWindow, int otherTask) {
        if (exited || otherDisplay == display || otherDisplay < 0) return false;
        if ((window >= 0 && window == otherWindow) || (task >= 0 && task == otherTask)) {
            exited = true;
            return true;
        }
        return false;
    }

    synchronized boolean tracking() { return !exited && window >= 0; }

    boolean exited() { return exited; }

    static boolean canStart(String method) {
        return switch (method) {
            case "getCapabilities", "listApps", "findApps", "getApp" -> true;
            default -> false;
        };
    }

    synchronized boolean recover(String method) {
        if (!exited || !canStart(method)) return false;
        task = window = -1;
        exited = false;
        return true;
    }

    void requireInside() {
        if (exited) throw new IllegalStateException("DISPLAY_EXIT: 目标已离开虚拟屏。用 cua.getApp 重新打开并查看当前页面，勿重复上一步操作。");
    }
}
