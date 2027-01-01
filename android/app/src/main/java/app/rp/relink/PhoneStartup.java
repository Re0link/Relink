package app.rp.relink;

import java.util.function.Consumer;
import java.util.function.ObjLongConsumer;

final class PhoneStartup {
    private final ObjLongConsumer<Runnable> schedule;
    private final Consumer<Runnable> cancel;
    private final Consumer<String> timeout;
    private Runnable alarm;
    private String stage = "bind";

    PhoneStartup(ObjLongConsumer<Runnable> schedule, Consumer<Runnable> cancel, Consumer<String> timeout) {
        this.schedule = schedule;
        this.cancel = cancel;
        this.timeout = timeout;
    }

    void start() {
        arm("bind", 35000);
    }

    boolean waitingForService() {
        return "bind".equals(stage);
    }

    boolean fallback() {
        if (!waitingForService()) return false;
        arm("compat", 15000);
        return true;
    }

    boolean bound(boolean compatibility) {
        if (!(compatibility ? "compat" : "bind").equals(stage)) return false;
        arm("catalog", 30000);
        return true;
    }

    void published() {
        arm("host", 30000);
    }

    private void arm(String next, long millis) {
        if (alarm != null) cancel.accept(alarm);
        stage = next;
        alarm = () -> {
            if (next.equals(stage)) {
                alarm = null;
                timeout.accept(next);
                if (next.equals(stage)) finish();
            }
        };
        schedule.accept(alarm, millis);
    }

    void finish() {
        if (alarm != null) cancel.accept(alarm);
        alarm = null;
        stage = null;
    }
}
