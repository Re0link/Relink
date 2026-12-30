package app.rp.relink;

import java.io.IOException;

public final class UpdateSourceCheck {
    interface Check { void run() throws IOException; }

    private static void reject(Check check) throws IOException {
        try {
            check.run();
            throw new AssertionError("Unexpected download allowed");
        } catch (IOException expected) {
        }
    }

    public static void main(String[] args) throws IOException {
        String primary = "https://download.re0link.com/android/stable/Relink-1.0.0-arm64.apk";
        String alternate = "https://github.com/Re0link/Relink/releases/download/v1.0.0/Relink-1.0.0-arm64.apk";
        String target = "https://release-assets.githubusercontent.com/github-production-release-asset/123/abc-123?sig=abc%2F";
        var direct = UpdateSource.open(primary, "1.0.0", null, 1024);
        if (direct.getInstanceFollowRedirects() || !"bytes=1024-".equals(direct.getRequestProperty("Range"))
                || !"identity".equals(direct.getRequestProperty("Accept-Encoding"))) throw new AssertionError();
        direct.disconnect();
        UpdateSource.source(primary, "1.0.0", alternate);
        UpdateSource.asset(target);
        reject(() -> UpdateSource.source(primary, "1.0.1", alternate));
        reject(() -> UpdateSource.source(primary, "1.0.0", alternate.replace("Re0link", "other")));
        reject(() -> UpdateSource.source(primary.replace("stable/", "stable/../"), "1.0.0", null));
        reject(() -> UpdateSource.asset(null));
        reject(() -> UpdateSource.asset(target.replace("https:", "http:")));
        reject(() -> UpdateSource.asset(target.replace(".com/", ".com@other.test/")));
        reject(() -> UpdateSource.asset(target.replace(".com/", ".com.example/")));
        reject(() -> UpdateSource.asset(target.replace(".com/", ".com:443/")));
        reject(() -> UpdateSource.asset(target + "#fragment"));
    }
}
