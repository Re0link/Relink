"""Run the compiled phone touch and text paths with a deterministic clock and an event recorder."""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
STUBS = {
    'android/content/Intent': 'package android.content; public class Intent {}',
    'android/net/Uri': 'package android.net; public class Uri {}',
    'android/os/Bundle': """
package android.os;
public class Bundle {
    public String value;
    public void putCharSequence(String key, CharSequence input) { value = input.toString(); }
}
""",
    'android/os/PersistableBundle': """
package android.os;
public class PersistableBundle {
    public boolean sensitive;
    public void putBoolean(String key, boolean value) {
        sensitive = "android.content.extra.IS_SENSITIVE".equals(key) && value;
    }
}
""",
    'android/content/ClipDescription': """
package android.content;
import android.os.PersistableBundle;
public class ClipDescription {
    CharSequence label;
    public boolean sensitive;
    public CharSequence getLabel() { return label; }
    public void setExtras(PersistableBundle extras) { sensitive = extras.sensitive; }
}
""",
    'android/content/ClipData': """
package android.content;
public class ClipData {
    public static class Item {
        public android.net.Uri uri;
        public android.net.Uri getUri() { return uri; }
        public Intent getIntent() { return null; }
    }
    public final Item item = new Item();
    public CharSequence text;
    final ClipDescription description = new ClipDescription();
    public int getItemCount() { return 1; }
    public Item getItemAt(int i) { return item; }
    public ClipDescription getDescription() { return description; }
    public static ClipData newPlainText(CharSequence label, CharSequence text) {
        ClipData c = new ClipData();
        c.description.label = label;
        c.text = text;
        return c;
    }
}
""",
    'android/content/ClipboardManager': """
package android.content;
public class ClipboardManager {
    public ClipboardManager() {}
    public ClipData clip;
    public int writes;
    public ClipData getPrimaryClip() { return clip; }
    public boolean hasPrimaryClip() { return clip != null; }
    public ClipDescription getPrimaryClipDescription() { return clip == null ? null : clip.description; }
    public void setPrimaryClip(ClipData c) { clip = c; writes++; }
    public void clearPrimaryClip() { setPrimaryClip(null); }
}
""",
    'android/view/accessibility/AccessibilityNodeInfo': """
package android.view.accessibility;
import android.content.ClipboardManager;
public class AccessibilityNodeInfo {
    public final ClipboardManager board = new ClipboardManager();
    public String text = "";
    public boolean hint, reject, filtered;
    public int start, end, replacements, pastes, refreshes;
    public int getTextSelectionStart() { return start; }
    public int getTextSelectionEnd() { return end; }
    public boolean isPassword() { return false; }
    public boolean isShowingHintText() { return hint; }
    public CharSequence getText() { return text; }
    public boolean refresh() { refreshes++; return true; }
    public boolean performAction(int action, android.os.Bundle args) {
        assert action == 2097152;
        replacements++;
        text = args.value;
        hint = false;
        return true;
    }
    public boolean performAction(int action) {
        assert action == 32768 && board.clip.getDescription().sensitive;
        pastes++;
        if (reject) return false;
        if (!filtered) text = text.substring(0, Math.min(start,end)) + board.clip.text + text.substring(Math.max(start,end));
        return true;
    }
}
""",
    'android/graphics/Rect': """
package android.graphics;
public class Rect {
    public int left, top, right, bottom;
    public boolean isEmpty() { return left >= right || top >= bottom; }
    public boolean equals(Object other) {
        return other instanceof Rect r && left == r.left && top == r.top && right == r.right && bottom == r.bottom;
    }
}
""",
    'android/view/accessibility/AccessibilityWindowInfo': """
package android.view.accessibility;
import android.graphics.Rect;
public class AccessibilityWindowInfo {
    public int id = 2704, bottom = 1104, focusReads, boundsReads;
    public boolean focused;
    public int getId() { return id; }
    public boolean isFocused() { focusReads++; return focused; }
    public void getBoundsInScreen(Rect out) {
        boundsReads++;
        out.right = 720;
        out.bottom = bottom;
    }
}
""",
    'android/view/InputEvent': 'package android.view; public class InputEvent {}',
    'android/view/MotionEvent': """
package android.view;
public class MotionEvent extends InputEvent {
    public int action, id, source;
    public long time;
    public float x, y;
    public static MotionEvent obtain(long down, long time, int a, float x, float y, int meta) {
        MotionEvent ev = new MotionEvent();
        ev.action = a; ev.x = x; ev.y = y; ev.time = time;
        return ev;
    }
    public void setDisplayId(int value) { id = value; }
    public int getDisplayId() { return id; }
    public void setSource(int value) { source = value; }
    public void recycle() {}
}
""",
    'android/app/UiAutomation': """
package android.app;
import android.view.*;
import java.util.ArrayList;
public class UiAutomation {
    public final ArrayList<MotionEvent> events = new ArrayList<>();
    public boolean injectInputEvent(InputEvent event, boolean sync) {
        MotionEvent e = (MotionEvent) event;
        if (e.id != 187 || e.source != 4098) throw new AssertionError();
        events.add(e);
        return true;
    }
}
""",
    'android/os/SystemClock': """
package android.os;
public class SystemClock {
    static long now = 1000;
    public static Runnable interrupt;
    public static long uptimeMillis() { return now; }
    public static void sleep(long ms) {
        now += ms;
        if (interrupt != null) {
            Runnable r = interrupt;
            interrupt = null;
            r.run();
        }
    }
}
""",
    'app/rp/relink/PhoneTouchCheck': """
package app.rp.relink;
import android.app.UiAutomation;
import android.os.SystemClock;
public class PhoneTouchCheck {
    static void denied(Runnable operation, String reason) {
        try {
            operation.run();
            throw new AssertionError("Unexpected input");
        } catch (IllegalStateException e) {
            assert e.getMessage().startsWith(reason);
        }
    }
    public static void main(String[] args) {
        var popup = new android.view.accessibility.AccessibilityWindowInfo();
        var observed = new android.graphics.Rect();
        popup.getBoundsInScreen(observed);
        popup.boundsReads = 0;
        var ui = new UiAutomation();
        var events = ui.events;
        int[] checks = {0};
        var touch = new PhoneTouch(ui, 187, () -> { checks[0]++; return true; });
        var drag = PhoneGesture.drag(10, 20, 200, 500);
        for (int i = 0; i < 100; i++) {
            events.clear();
            assert PhoneTouchKt.checkedInputBounds(popup, 2704, observed, true).equals(observed);
            touch.play(drag, 5, 10, 0, () -> true);
            assert events.size() == 22 && events.get(0).action == 0 && events.get(21).action == 1;
            for (int j = 1; j <= 20; j++) assert events.get(j).action == 2;
            assert events.get(21).x == 205 && events.get(21).y == 510;
            assert events.get(21).time - events.get(0).time == 320;
        }
        assert checks[0] == 200;
        assert popup.focusReads == 0 && popup.boundsReads == 100;
        denied(() -> PhoneTouchKt.checkedInputBounds(popup, 2704, observed, false), "FOCUS_REQUIRED");
        popup.focused = true;
        assert PhoneTouchKt.checkedInputBounds(popup, 2704, observed, false).equals(observed);
        denied(() -> PhoneTouchKt.checkedInputBounds(popup, 2702, observed, true), "WINDOW_CHANGED");
        popup.bottom = 1000;
        denied(() -> PhoneTouchKt.checkedInputBounds(popup, 2704, observed, true), "WINDOW_CHANGED");
        for (int bottom : new int[]{0, 1281}) {
            popup.bottom = bottom;
            popup.getBoundsInScreen(observed);
            denied(() -> PhoneTouchKt.checkedInputBounds(popup, 2704, observed, true), "WINDOW_CHANGED");
        }
        System.out.println("PASS: 100 unfocused popup gestures, 0 focus reads, keyboard focus and bounds enforced");
        assert PhoneGesture.scroll(200, 300, 0, 10, 720, 1280).endY > 300;
        assert PhoneGesture.scroll(200, 300, 0, -10, 720, 1280).endY == 0;
        events.clear();
        touch.play(PhoneGesture.tap(50, 60, 800, 400), 0, 0, 0, () -> true);
        assert events.size() == 2 && events.get(1).time - events.get(0).time == 800;
        assert events.get(1).action == 3;
        events.clear();
        touch.play(PhoneGesture.tap(50, 60, 0, 400), 0, 0, 0, () -> true);
        assert events.size() == 2 && events.get(1).action == 1;
        try {
            PhoneGesture.tap(50, 60, 100, 400);
            throw new AssertionError();
        } catch (IllegalArgumentException expected) {}
        events.clear();
        SystemClock.interrupt = () -> touch.manual(0, 40, 45, 12345, 12345);
        try {
            touch.play(drag, 0, 0, 0, () -> true);
            throw new AssertionError();
        } catch (IllegalStateException expected) {}
        assert events.size() == 3 && events.get(1).action == 3 && events.get(2).action == 0;
        touch.manual(1, 40, 45, 12345, 12360);
        assert touch.available() && events.size() == 4 && events.get(3).action == 1;
        try {
            touch.play(drag, 0, 0, 0, () -> true);
            throw new AssertionError();
        } catch (IllegalStateException expected) {}
        assert events.size() == 4;
        events.clear();
        try {
            touch.play(drag, 0, 0, touch.getEpoch(), () -> false);
            throw new AssertionError();
        } catch (IllegalStateException expected) {}
        assert events.get(21).action == 3;
        System.out.println("PASS: 100 drags, 200 boundary checks, 2000 moves, hold, cancel, manual takeover, stale input");
    }
}
""",
}

if __name__ == '__main__':
    gradle = Path(os.environ.get('GRADLE_USER_HOME', Path.home() / '.gradle'))
    kotlin = gradle / 'caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib'
    jars = sorted(kotlin.glob('*/*/kotlin-stdlib-*.jar'))
    classes = ROOT / 'build/app/tmp/kotlin-classes/debug'
    with tempfile.TemporaryDirectory() as folder:
        paths = []
        for name, source in STUBS.items():
            file = Path(folder) / (name + '.java')
            file.parent.mkdir(exist_ok=True, parents=True)
            file.write_text(source, encoding='utf-8')
            paths.append(file)
        cp = os.pathsep.join(map(str, [folder, classes, jars[-1]]))
        main = ROOT / 'android/app/src/main/java/app/rp/relink'
        subprocess.run(['javac', '-encoding', 'UTF-8', '-cp', cp, '-d', folder, *paths,
                        main / 'PhoneGesture.java', main / 'PhoneBoundary.java',
                        ROOT / 'tool/PhoneTextCheck.java', ROOT / 'tool/PhoneBoundaryCheck.java'], check=True)
        for name in ('PhoneTouchCheck', 'PhoneBoundaryCheck', 'PhoneTextCheck'):
            subprocess.run(['java', '-ea', '-cp', cp, 'app.rp.relink.' + name], check=True)
