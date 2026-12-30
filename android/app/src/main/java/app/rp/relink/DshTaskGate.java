package app.rp.relink;

/** All transitions run on Android's main thread, including delivery of start commands. */
final class DshTaskGate<T> {
    enum Action { NONE, START, STOP }
    private Object preparation;
    private Object engine;
    private T preparingRole;
    private T runningRole;
    private Object service;
    private boolean starting;

    // Keep the work handoff while the app is visible. Only background work
    // needs a service. A new background interval invalidates old async replies.
    private Object visibleOwner;
    private Object background = new Object();

    Action visible(Object owner, boolean visible) {
        if (visible) {
            visibleOwner = owner;
            background = null;
        } else if (visibleOwner == owner) {
            visibleOwner = null;
            background = new Object();
        }
        return reconcile();
    }

    Object background() { return background; }

    T role() {
        if (background == null) return null;
        return runningRole != null ? runningRole : preparingRole;
    }

    Action preparing(Object owner, T role) {
        if (role != null || preparation == owner) {
            preparation = role != null ? owner : null;
            preparingRole = role;
        }
        return reconcile();
    }

    Action running(Object owner, T role) {
        if (role != null || engine == owner) {
            engine = role != null ? owner : null;
            runningRole = role;
        }
        return reconcile();
    }

    Action reconcile() {
        boolean busy = role() != null;
        if (busy && !starting && service == null) {
            starting = true;
            return Action.START;
        }
        if (!busy && service != null) return Action.STOP;
        return Action.NONE;
    }

    boolean stopIfIdle(Object owner) {
        if (service != owner || role() != null) return false;
        service = null;
        return true;
    }

    boolean promoted(Object owner) {
        // A fast completion still owes Android a startForeground call. Recheck
        // demand here so a newer turn can reuse the outstanding start.
        starting = false;
        if (role() == null) return false;
        service = owner;
        return true;
    }

    void startFailed() { starting = false; }

    void destroyed(Object owner) {
        if (service == owner) service = null;
    }
}
