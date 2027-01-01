package app.rp.relink;

import java.util.ArrayList;
import java.util.LinkedHashMap;

public final class PhoneStartupCheck {
    public static void main(String[] args) {
        var pending = new LinkedHashMap<Runnable, Long>();
        var expired = new ArrayList<String>();
        var wait = new PhoneStartup(pending::put, pending::remove, expired::add);
        wait.start();
        var binding = pending.keySet().iterator().next();
        if (pending.get(binding) != 35000 || !wait.bound(false)) throw new AssertionError();
        for (int i = 0; i < 100; i++) if (wait.bound(false)) throw new AssertionError();
        binding.run();
        if (!expired.isEmpty() || pending.size() != 1) throw new AssertionError();
        var catalog = pending.keySet().iterator().next();
        if (pending.get(catalog) != 30000) throw new AssertionError();
        wait.published();
        catalog.run();
        if (pending.size() != 1) throw new AssertionError();
        var host = pending.keySet().iterator().next();
        wait.finish();
        host.run();
        if (!pending.isEmpty() || !expired.isEmpty()) throw new AssertionError();
        for (String stage : new String[]{"bind", "catalog", "host"}) {
            wait = new PhoneStartup(pending::put, pending::remove, expired::add);
            wait.start();
            if (!stage.equals("bind")) wait.bound(false);
            if (stage.equals("host")) wait.published();
            var alarm = pending.keySet().iterator().next();
            pending.clear();
            alarm.run();
            alarm.run();
            if (!pending.isEmpty() || expired.size() != 1 || !expired.remove(0).equals(stage) ||
                    wait.bound(false)) throw new AssertionError();
        }
        var holder = new PhoneStartup[1];
        holder[0] = new PhoneStartup(pending::put, pending::remove, stage -> {
            if (!stage.equals("bind") || !holder[0].fallback()) expired.add(stage);
        });
        wait = holder[0];
        wait.start();
        binding = pending.keySet().iterator().next();
        pending.clear();
        binding.run();
        binding.run();
        if (pending.size() != 1 || wait.waitingForService() || wait.fallback() || wait.bound(false)) throw new AssertionError();
        var compat = pending.keySet().iterator().next();
        if (pending.get(compat) != 15000 || !wait.bound(true) || wait.bound(true)) throw new AssertionError();
        compat.run();
        wait.finish();
        if (!pending.isEmpty() || !expired.isEmpty() || wait.fallback()) throw new AssertionError();
        wait.start();
        if (!wait.fallback()) throw new AssertionError();
        compat = pending.keySet().iterator().next();
        pending.clear();
        compat.run();
        if (!expired.equals(java.util.List.of("compat")) || wait.bound(true)) throw new AssertionError();
        System.out.println("PASS: bind/catalog/host deadlines, stale alarms, 100 duplicate callbacks ignored, single fallback, late drivers ignored");
    }
}
