package app.rp.relink;

/** Only the requested app or its explicitly recognized chooser may be observed. */
final class PhoneWindowState {
    static final int WIDTH = 720, HEIGHT = 1280;

    static boolean inFrame(int left, int top, int right, int bottom) {
        return left < right && top < bottom && left >= 0 && top >= 0 && right <= WIDTH && bottom <= HEIGHT;
    }

    static float local(float pixel, int start, int end) {
        if (!(pixel >= start && pixel < end)) throw new IllegalArgumentException("OUTSIDE_WINDOW");
        return pixel - start;
    }

    static final String RESOLVER = "com.vivo.doubleinstance";
    static final String CHOICE = "APP_CHOICE_REQUIRED";
    private String requested = "";
    private int chooserId = -1;
    private String choiceId;
    private long emptySince = -1;

    boolean matches(String pkg) {
        return !requested.isEmpty() && requested.equals(pkg);
    }

    void begin(String pkg) {
        requested = pkg;
        choiceId = null;
        chooserId = -1;
        windowPresent();
    }

    void windowPresent() { emptySince = -1; }

    boolean empty(long now) {
        if (emptySince < 0) emptySince = now;
        if (now - emptySince < 1500) return false;
        begin("");
        return true;
    }

    boolean accept(String pkg, int id, boolean launching) {
        if (id < 0 || requested.isEmpty()) return false;
        if (matches(pkg)) {
            chooserId = -1;
            return true;
        }
        if (!RESOLVER.equals(pkg) || (!launching && chooserId != id)) return false;
        if (chooserId != id) choiceId = null;
        chooserId = id;
        return true;
    }

    boolean choosing() {
        return chooserId >= 0;
    }

    boolean refreshChoice(String target, String pkg, int id) {
        return matches(target) && choosing() && accept(pkg, id, true);
    }

    String issueChoice() {
        if (!choosing()) throw new IllegalStateException("WINDOW_CHANGED");
        choiceId = java.util.UUID.randomUUID().toString();
        return choiceId;
    }

    boolean consumeChoice(String id) {
        if (choiceId == null || !choiceId.equals(id)) return false;
        choiceId = null;
        return true;
    }

    static String option(String name, String label) {
        if (name == null || name.isEmpty() || label == null) return "";
        String text = label.replace("\u200e", "").replace("\u200f", "")
                .replace('\u00a0', ' ').trim();
        if (text.equals(name)) return "original";
        if (text.equals(name + "（分身）") || text.equals(name + "(分身)") ||
                text.equals(name + " 分身")) return "clone";
        if (!text.endsWith(name)) return "";
        String prefix = text.substring(0, text.length() - name.length()).replace(" ", "");
        return prefix.equals("Ⅱ·") || prefix.equals("II·") ? "clone" : "";
    }

    String label() {
        return choosing() ? CHOICE + " 正在等待用户选择，请勿重复启动" : requested;
    }
}
