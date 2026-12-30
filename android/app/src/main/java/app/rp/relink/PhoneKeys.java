package app.rp.relink;

import static android.view.KeyEvent.*;

final class PhoneKeys {
    interface Stroke {
        void send(int code, int meta);
    }

    private static final int SHIFT = META_SHIFT_ON | META_SHIFT_LEFT_ON;
    private static final String PLAIN = " `-=[]\\;',./";
    private static final String SHIFTED = " ~_+{}|:\"<>?";
    private static final int[] PUNCTUATION = {
        KEYCODE_SPACE, KEYCODE_GRAVE, KEYCODE_MINUS, KEYCODE_EQUALS, KEYCODE_LEFT_BRACKET,
        KEYCODE_RIGHT_BRACKET, KEYCODE_BACKSLASH, KEYCODE_SEMICOLON, KEYCODE_APOSTROPHE,
        KEYCODE_COMMA, KEYCODE_PERIOD, KEYCODE_SLASH
    };

    static boolean isSymbolKey(String value) {
        if (value.length() != 1) return false;
        char c = value.charAt(0);
        return c >= '!' && c <= '~' && !Character.isLetterOrDigit(c);
    }

    static void dispatch(String value, Stroke stroke) {
        if (value.length() != 1) {
            int code = switch (value) {
                case "Backspace" -> KEYCODE_DEL;
                case "ArrowLeft" -> KEYCODE_DPAD_LEFT;
                case "ArrowRight" -> KEYCODE_DPAD_RIGHT;
                case "Space" -> KEYCODE_SPACE;
                default -> throw new IllegalArgumentException("UNSUPPORTED_KEY");
            };
            stroke.send(code, 0);
            return;
        }
        char c = value.charAt(0);
        if (c < ' ' || c > '~') throw new IllegalArgumentException("PRINTABLE_ASCII_ONLY");
        if (c == '@') stroke.send(KEYCODE_AT, 0);
        else if (c >= 'a' && c <= 'z') stroke.send(KEYCODE_A + (c - 'a'), 0);
        else if (c >= 'A' && c <= 'Z') stroke.send(KEYCODE_A + (c - 'A'), SHIFT);
        else if (c >= '0' && c <= '9') stroke.send(KEYCODE_0 + (c - '0'), 0);
        else {
            int digit = ")!@#$%^&*(".indexOf(c);
            int plain = PLAIN.indexOf(c);
            if (digit >= 0) stroke.send(KEYCODE_0 + digit, SHIFT);
            else if (plain >= 0) stroke.send(PUNCTUATION[plain], 0);
            else stroke.send(PUNCTUATION[SHIFTED.indexOf(c)], SHIFT);
        }
    }
}
