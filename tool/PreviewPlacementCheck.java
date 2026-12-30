package app.rp.relink;

public class PreviewPlacementCheck {
    public static void main(String[] args) {
        var p = new PreviewPlacement(1, 8, 64);
        assert p.fit(8, 32, 352, 720);
        assert p.x + p.width == 352 && p.width == 168 && p.y == 108;
        assert (p.width - 8) * 16 / 9 == p.height - 64;
        p.begin();
        int translations = 0, layouts = 0;
        int originalHeight = p.height;
        for (int i = 1; i <= 120; i++) {
            if (p.move(-i, i)) translations++;
            if (p.height != originalHeight) layouts++;
            assert !p.move(-i, i);
        }
        assert translations == 120 && layouts == 0;
        assert p.move(900, 900);
        assert p.x + p.width == 352 && p.y + p.height == 720;
        p.begin();
        assert p.resize(true, -30, 0);
        assert p.width == 198 && p.x + p.width == 352;
        assert p.y + p.height == 720;
        for (int i = 0; i < 120; i++) assert !p.resize(true, -30, 0);
        int oldX = p.x, oldY = p.y;
        assert p.fit(8, 32, 352, 330);
        assert p.y >= 32 && p.y + p.height <= 330 && p.width < 198;
        for (int i = 0; i < 120; i++) assert !p.fit(8, 32, 352, 330);
        assert p.fit(8, 32, 352, 720);
        assert p.width == 198 && p.x == oldX && p.y == oldY;
        p.begin();
        assert p.move(-900, -900);
        assert p.x == 8 && p.y == 32;
        p.begin();
        assert p.resize(false, 0, 160);
        assert p.x == 8 && p.width == 288;
        assert p.resize(false, -500, 0);
        assert p.width == 116;
        p.begin();
        assert p.resize(false, 999, 999);
        assert p.width == 344;
        assert p.fit(40, 8, 760, 236);
        assert p.x >= 40 && p.y + p.height <= 236;
        assert p.fit(8, 32, 352, 720);
        assert p.width == 344;
        System.out.println("120 translations, 0 size changes, 0 duplicate moves/resizes/insets applied");
    }
}
