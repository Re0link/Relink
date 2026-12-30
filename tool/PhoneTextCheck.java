package app.rp.relink;

import android.content.ClipData;
import android.view.accessibility.AccessibilityNodeInfo;
import java.util.ArrayList;
import java.util.List;
import kotlin.Unit;

public class PhoneTextCheck {
    static void denied(Runnable run, String expected) {
        try {
            run.run();
            throw new AssertionError("Expected " + expected);
        } catch (IllegalStateException e) {
            assert expected.equals(e.getMessage()) : e;
        }
    }

    public static void main(String[] args) {
        var policies = new ArrayList<Integer>();
        var ime = new PhoneIme(policy -> { policies.add(policy); return Unit.INSTANCE; });
        for (boolean manual : new boolean[]{false, true, false}) {
            for (int i = 0; i < 100; i++) ime.manual(manual);
        }
        assert policies.equals(List.of(2, 0, 2));
        var node = new AccessibilityNodeInfo();
        var board = new android.content.ClipboardManager();
        int[] lookups = {0};
        var windowClipboard = new PhoneClipboard(() -> { lookups[0]++; return board; });
        var editorClipboard = new PhoneClipboard(() -> node.board);
        var saved = ClipData.newPlainText("old","preserve");
        board.clip = saved;
        int[] count = {0};
        for (int i = 0; i < 100; i++) {
            PhoneTextKt.pastePhoneText("中文 🌊", windowClipboard, () -> Unit.INSTANCE, () -> {
                assert board.clip.getDescription().sensitive && board.clip.text.equals("中文 🌊");
                count[0]++;
                return Unit.INSTANCE;
            });
            assert board.clip == saved;
        }
        denied(() -> PhoneTextKt.pastePhoneText("no", windowClipboard,
            () -> { throw new IllegalStateException("WINDOW_CHANGED"); },
            () -> { throw new AssertionError(); }), "WINDOW_CHANGED");
        assert count[0] == 100 && board.clip == saved && lookups[0] == 1;
        System.out.println("PASS: 100 window pastes without editor reads, changed window blocked and clipboard restored");
        node.hint = true;
        node.text = "Placeholder";
        String value = "  中文 aB2 someone@example.org 🌊 123456  ";
        PhoneTextKt.insertPhoneText(node, value, editorClipboard, () -> Unit.INSTANCE);
        assert node.replacements == 1 && node.text.equals(value) && node.board.writes == 0;

        var previous = ClipData.newPlainText("old", "previous");
        node.board.clip = previous;
        int[] checks = {0};
        for (int i = 0; i < 100; i++) {
            node.text = "前缀XYZ后缀";
            node.start = i % 2 == 0 ? 2 : 5;
            node.end = 2;
            String input = i % 3 == 0 ? "字" : value;
            PhoneTextKt.insertPhoneText(node, input, editorClipboard, () -> { checks[0]++; return Unit.INSTANCE; });
            assert node.text.equals("前缀" + input + (i % 2 == 0 ? "XYZ后缀" : "后缀"));
            assert node.board.clip == previous;
        }
        assert node.pastes == 100 && checks[0] == 100 && node.refreshes == 101;
        assert node.replacements == 1 && node.board.writes == 200;
        node.board.clip = null;
        node.start = node.end = 2;
        node.reject = true;
        Runnable insert = () -> PhoneTextKt.insertPhoneText(node, value, editorClipboard, () -> Unit.INSTANCE);
        denied(insert, "TEXT_UNCONFIRMED");
        assert node.board.clip == null;
        node.reject = false;
        node.filtered = true;
        node.board.clip = previous;
        denied(insert, "TEXT_UNCONFIRMED");
        assert node.board.clip == previous && node.pastes == 102;
        denied(() -> PhoneTextKt.insertPhoneText(node, value, editorClipboard, () -> {
            throw new IllegalStateException("STALE_SNAPSHOT");
        }), "STALE_SNAPSHOT");
        assert node.board.clip == previous;
        var deniedRead = new PhoneClipboard(ignored -> null, () -> node.board);
        int beforeDenied = node.board.writes;
        denied(() -> PhoneTextKt.pastePhoneText(value, deniedRead, () -> Unit.INSTANCE,
            () -> { throw new AssertionError(); }), "CLIPBOARD_UNAVAILABLE");
        assert node.board.writes == beforeDenied && node.board.clip == previous;
        var copied = ClipData.newPlainText("new", "new");
        denied(() -> PhoneTextKt.insertPhoneText(node, value, editorClipboard, () -> {
            node.board.clip = copied;
            return Unit.INSTANCE;
        }), "CLIPBOARD_CHANGED");
        assert node.board.clip == copied && node.pastes == 102;
        copied.item.uri = new android.net.Uri();
        denied(insert, "CLIPBOARD_RESTORE_UNAVAILABLE");
        assert node.board.clip == copied && node.pastes == 102;
        System.out.println("PASS: 300 IME requests / 3 transitions, empty field 0 clipboard writes, " +
            "100 inserts / 100 pastes / 100 verification reads, selection, concurrent copy, no replays");
    }
}
