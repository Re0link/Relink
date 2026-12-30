package app.rp.relink;

import java.util.HashSet;
import static android.view.KeyEvent.*;

public class PhoneKeysCheck {
    public static void main(String[] args) {
        var seen = new HashSet<Integer>();
        for (int c = 32; c <= 126; c++) {
            PhoneKeys.dispatch(Character.toString(c), (code, meta) -> {
                if (code <= 0 || !seen.add(code * 256 + meta)) throw new AssertionError();
            });
        }
        if (seen.size() != 95) throw new AssertionError();
        int symbols = 0;
        for (int c = 32; c <= 126; c++) {
            if (PhoneKeys.isSymbolKey(Character.toString(c))) symbols++;
        }
        assert symbols == 32;
        for (String key : new String[]{"@", "/", "#", ":", "+"}) assert PhoneKeys.isSymbolKey(key);
        for (String input : new String[]{"", " ", "a", "1", "中", "🌊", "ab@example.org", "@name", "/help"})
            assert !PhoneKeys.isSymbolKey(input);
        int[] calls = {0};
        for (int round = 0; round < 100; round++) {
            PhoneKeys.dispatch("@", (code, meta) -> {
                if (code != KEYCODE_AT || meta != 0) throw new AssertionError();
                calls[0]++;
            });
        }
        if (calls[0] != 100) throw new AssertionError();
        for (String input : new String[]{"", "ab", "\n", "\t", "中", "Enter", "Home", "@name"}) {
            try {
                PhoneKeys.dispatch(input, (code, meta) -> { throw new AssertionError("Partial input"); });
                throw new AssertionError("Accepted invalid input");
            } catch (IllegalArgumentException expected) {}
        }
        System.out.println("PASS: 95 printable keys, 100 @ actions, rejected non-key strings");
    }
}
