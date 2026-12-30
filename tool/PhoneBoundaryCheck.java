package app.rp.relink;

public final class PhoneBoundaryCheck {
    private static void expect(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    public static void main(String[] args) {
        PhoneBoundary screen = new PhoneBoundary(5);
        int lookups = 0;
        for (int window : new int[]{92, 93}) {
            for (int i = 0; i < 100; i++) {
                if (!screen.owns(window, 13401)) {
                    lookups++;
                    screen.observe(window, 13401);
                }
            }
        }
        expect(lookups == 2 && !screen.owns(92, 13401) && !screen.owns(93, 13402));
        screen.selecting();
        expect(!screen.owns(93, 13401));
        System.out.println("PASS: 200 reads, 2 owner lookups, old window and changed task rejected");
        PhoneBoundary b = new PhoneBoundary(187);
        b.observe(2605, 12071);
        for (int i = 0; i < 100; i++) {
            expect(!b.moved(187, 2605, 12071));
            expect(!b.moved(0, i, 12069));
            b.requireInside();
        }
        expect(b.moved(0, 2700, 12071));
        expect(!b.tracking() && b.exited());
        for (String op : new String[]{"click", "drag", "scroll", "pressKey", "typeText", "invoke", "setValue",
                "screenshot", "getState", "listWindows", "launchApp", "resolveAppChoice"}) {
            expect(!b.recover(op));
            try {
                b.requireInside();
                throw new AssertionError("Old action allowed " + op);
            } catch (IllegalStateException ok) {
                expect(ok.getMessage().contains("DISPLAY_EXIT"));
            }
        }
        for (String op : new String[]{"getCapabilities", "listApps", "findApps", "getApp"}) {
            expect(b.recover(op));
            b.requireInside();
            expect(!b.tracking() && !b.owns(2605, 12071));
            expect(!b.moved(0, 2605, 12071));
            b.observe(2605, 12071);
            for (int i = 0; i < 100; i++) expect(!b.recover(op) && b.owns(2605, 12071));
            expect(b.moved(0, 2700, 12071));
        }
        System.out.println("PASS: 12 stale operations blocked, 4 fresh starts, 400 reads without reset");
        b = new PhoneBoundary(187);
        b.observe(2605, -1);
        expect(!b.moved(0, 2606, -1));
        expect(b.moved(0, 2605, -1));
        b = new PhoneBoundary(187);
        b.observe(90, 12071);
        b.selecting();
        expect(!b.moved(0, 90, 12071));
        System.out.println("PASS: 100 unrelated changes, task migration, window fallback, no replay");
    }
}
