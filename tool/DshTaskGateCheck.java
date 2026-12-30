package app.rp.relink;

import static app.rp.relink.DshTaskGate.Action.*;

public final class DshTaskGateCheck {
    static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    public static void main(String[] args) {
        var gate = new DshTaskGate<String>();
        var page = new Object();
        var host = new Object();
        var next = new Object();
        var service = new Object();
        var replacement = new Object();
        check(gate.reconcile() == NONE);
        check(gate.preparing(page, "a") == START);
        check(gate.promoted(service));
        check(gate.running(host, "a") == NONE);
        check(gate.preparing(page, null) == NONE);
        for (int i = 0; i < 10000; i++) {
            check(gate.running(host, "a") == NONE);
            check(gate.reconcile() == NONE);
        }
        check(gate.running(next, "b") == NONE);
        check(gate.running(host, null) == NONE);
        check("b".equals(gate.role()));
        check(gate.running(next, null) == STOP);
        check(gate.role() == null);
        check(gate.preparing(page, "a") == NONE);
        check(!gate.stopIfIdle(service));
        check(gate.preparing(page, null) == STOP);
        check(gate.stopIfIdle(service));
        check(gate.running(next, null) == NONE);
        check(gate.running(next, "b") == START);
        gate.destroyed(service);
        check(gate.reconcile() == NONE);
        check(gate.promoted(replacement));
        gate.destroyed(service);
        check(gate.reconcile() == NONE);
        gate.destroyed(replacement);
        check(gate.reconcile() == START);
        gate.startFailed();
        check(gate.reconcile() == START);
        check(gate.running(next, null) == NONE);
        check(!gate.promoted(service));
        check(gate.preparing(page, "a") == START);
        check(gate.preparing(page, null) == NONE);
        check(gate.running(host, "a") == NONE);
        check(gate.promoted(service));
        check(gate.running(host, null) == STOP);
        check(!gate.stopIfIdle(replacement));
        check(gate.stopIfIdle(service));
        check(gate.visible(page, true) == NONE);
        check(gate.preparing(page, "a") == NONE);
        for (int i = 0; i < 10000; i++) {
            check(gate.running(host, "a") == NONE);
            check(gate.role() == null && gate.background() == null);
        }
        check(gate.preparing(page, null) == NONE);
        check(gate.visible(next, true) == NONE);
        check(gate.visible(page, false) == NONE); // stale Activity
        check(gate.visible(next, false) == START);
        var interval = gate.background();
        check(interval != null && "a".equals(gate.role()));
        check(gate.visible(next, true) == NONE);
        check(!gate.promoted(service)); // returned before onStartCommand
        check(gate.visible(next, false) == START);
        check(gate.background() != interval);
        check(gate.promoted(service));
        check(gate.visible(next, true) == STOP);
        check(gate.visible(next, false) == NONE);
        check(!gate.stopIfIdle(service));
        check(gate.visible(next, true) == STOP);
        check(gate.stopIfIdle(service));
        check(gate.running(host, null) == NONE);
        check(gate.visible(next, false) == NONE);
        check(gate.visible(page, true) == NONE);
        check(gate.preparing(page, "a") == NONE);
        check(gate.visible(page, false) == START);
        check(gate.promoted(service));
        check(gate.running(host, "a") == NONE);
        check(gate.preparing(page, null) == NONE);
        check(gate.running(host, null) == STOP);
        check(gate.stopIfIdle(service));
        System.out.println("Visible: 10000 events, 0 starts. Background handoff and quick return OK");
        System.out.println("DshTaskGate: handoff, 10000 duplicates, stale exit, re-entry and startup races OK");
    }
}
