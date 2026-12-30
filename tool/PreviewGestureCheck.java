package app.rp.relink;

import java.util.ArrayList;
import java.util.List;

public class PreviewGestureCheck {
    record Touch(int action, float x, float y, long down, long time) {}

    public static void main(String[] args) {
        var calls = new ArrayList<Touch>();
        var gesture = new PreviewGesture((a, x, y, d, t) -> calls.add(new Touch(a, x, y, d, t)));
        gesture.accept(0, 1, 360, 640, 180, 320, 100, 100);
        for (int i = 0; i < 120; i++) gesture.accept(2, 1, 360, 640, 180, 320, 100, 101 + i);
        gesture.accept(1, 1, 360, 640, 180, 320, 100, 900);
        gesture.accept(0, 1, 216, 384, 108, 288, 950, 950);
        gesture.accept(2, 1, 216, 384, 108, 96, 950, 980);
        gesture.accept(1, 1, 216, 384, 217, -3, 950, 995);
        gesture.accept(0, 1, 720, 1280, 100, 100, 1000, 1000);
        gesture.accept(5, 2, 720, 1280, 100, 100, 1000, 1001);
        gesture.accept(1, 1, 720, 1280, 100, 100, 1000, 1002);
        gesture.cancel(1003);
        if (!calls.equals(List.of(
            new Touch(0, 360, 640, 100, 100), new Touch(1, 360, 640, 100, 900),
            new Touch(0, 360, 960, 950, 950), new Touch(2, 360, 320, 950, 980),
            new Touch(1, 719, 0, 950, 995), new Touch(0, 100, 100, 1000, 1000),
            new Touch(3, 100, 100, 1000, 1001)
        ))) throw new AssertionError(calls);
        for (int width : new int[]{540, 972, 414, 720, 1008, 414}) {
            int height = width * 16 / 9;
            for (float x : new float[]{.125f, .5f, .875f}) {
                for (float y : new float[]{.125f, .5f, .875f}) {
                    calls.clear();
                    gesture.accept(0, 1, width, height, width * x, height * y, 2000, 2000);
                    gesture.accept(1, 1, width, height, width * x, height * y, 2000, 2010);
                    assert calls.size() == 2;
                    for (Touch touch : calls) assert touch.x == 720 * x && touch.y == 1280 * y;
                }
            }
        }
        System.out.println("PASS: 120 stationary moves skipped, long press, swipe, bounds, cancel, 54 scaled taps");
    }
}
