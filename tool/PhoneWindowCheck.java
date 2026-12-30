package app.rp.relink;

public class PhoneWindowCheck {
    public static void main(String[] args) {
        if (PhoneWindowState.inFrame(756, 0, 1476, 1280) ||
            PhoneWindowState.inFrame(0, 0, 0, 1280) ||
            !PhoneWindowState.inFrame(0, 0, 720, 1280) ||
            !PhoneWindowState.inFrame(80, 320, 640, 1100)) throw new AssertionError();
        if (PhoneWindowState.local(360f, 80, 640) != 280f ||
            PhoneWindowState.local(600f, 320, 1100) != 280f) throw new AssertionError();
        for (float pixel : new float[]{79, 640, Float.NaN}) {
            try {
                PhoneWindowState.local(pixel, 80, 640);
                throw new AssertionError("Touch outside popup");
            } catch (IllegalArgumentException expected) {
                if (!"OUTSIDE_WINDOW".equals(expected.getMessage())) throw expected;
            }
        }
        if (!PhoneWindowState.option("AB", "AB").equals("original") ||
            !PhoneWindowState.option("AB", "Ⅱ · AB").equals("clone") ||
            !PhoneWindowState.option("AB", "\u200eⅡ·\u00a0AB").equals("clone") ||
            !PhoneWindowState.option("AB", "AB 分身").equals("clone") ||
            !PhoneWindowState.option("相册", "Ⅱ·相册").equals("clone") ||
            !PhoneWindowState.option("测试应用", "测试应用（分身）").equals("clone") ||
            !PhoneWindowState.option("AB", "II·AB音乐").isEmpty() ||
            !PhoneWindowState.option("AB", "前往设置").isEmpty()) throw new AssertionError();
        for (String app : new String[]{"com.example.reader", "com.example.gallery", "example.app"}) checkApp(app);
    }

    private static void checkApp(String app) {
        var state = new PhoneWindowState();
        String resolver = "com.vivo.doubleinstance";
        state.begin(app);
        if (state.accept("other.app", 8, true) || state.accept(resolver, 42, false)) throw new AssertionError();
        if (!state.accept(resolver, 42, true) || !state.choosing()) throw new AssertionError();
        if (!state.label().contains("APP_CHOICE_REQUIRED")) throw new AssertionError();
        String stale = state.issueChoice();
        String active = state.issueChoice();
        if (state.consumeChoice(stale) || !state.consumeChoice(active) || state.consumeChoice(active)) throw new AssertionError();
        String last = state.issueChoice();
        for (int i = 0; i < 9; i++) {
            if (!state.accept(resolver, 42, false) || !state.choosing()) throw new AssertionError();
        }
        if (state.accept(resolver, 43, false) || state.accept(null, 42, false)) throw new AssertionError();
        if (!state.consumeChoice(last) || state.refreshChoice(app, null, 43) ||
            state.refreshChoice(app, "other.app", 43) || state.refreshChoice("other.app", resolver, 43) ||
            !state.refreshChoice(app, resolver, 43) || state.consumeChoice(last) ||
            state.accept(resolver, 42, false)) throw new AssertionError();
        if (!state.refreshChoice(app, app, 44) || state.choosing() || !app.equals(state.label()) ||
            state.refreshChoice(app, resolver, 45)) throw new AssertionError();
        for (int i = 0; i < 100; i++) {
            if (!state.accept(app, 44, false) || state.choosing() || state.consumeChoice(last)) throw new AssertionError();
        }
        for (int i = 0; i < 100; i++) {
            state.windowPresent();
            if (state.accept(null, 44, false) || state.accept("keyboard", 45, false)) throw new AssertionError();
            if (state.empty(2000L * i) || state.empty(2000L * i + 1499) || !state.matches(app)) throw new AssertionError();
        }
        state.windowPresent();
        if (state.empty(200000L) || !state.empty(201500L) || state.matches(app)) throw new AssertionError();
        state.begin(app);
        if (state.accept(resolver, 42, false)) throw new AssertionError();
        if (!state.accept(resolver, 42, true)) throw new AssertionError();
        last = state.issueChoice();
        state.begin("another.app");
        if (state.consumeChoice(last)) throw new AssertionError();
        if (state.accept(app, 44, false) || state.accept(resolver, 42, false)) throw new AssertionError();
        System.out.println("PASS: " + app + " chooser 42 -> 43 -> app 44, 100 reads without replay, 100 transient gaps, stale choices rejected");
    }
}
