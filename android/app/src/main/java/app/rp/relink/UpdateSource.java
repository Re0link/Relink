package app.rp.relink;

import java.io.IOException;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;

final class UpdateSource {
    private static final String GITHUB = "https://github.com/Re0link/Relink/releases/download/v";

    static URL source(String primary, String version, String alternate) throws IOException {
        if (!primary.matches("https://download\\.re0link\\.com/android/stable/[a-zA-Z0-9][a-zA-Z0-9._+-]*\\.apk")
                || !version.matches("[a-zA-Z0-9][a-zA-Z0-9._+-]{0,31}")) {
            throw new IOException("Invalid update URL");
        }
        if (alternate == null) return new URL(primary);
        String expected = GITHUB + version + primary.substring(primary.lastIndexOf('/'));
        if (!expected.equals(alternate)) throw new IOException("Invalid release URL");
        return new URL(expected);
    }

    static URL asset(String location) throws IOException {
        if (location == null || !location.matches(
                "https://release-assets\\.githubusercontent\\.com/github-production-release-asset/[0-9]+/[a-zA-Z0-9-]+(?:\\?[^#\\s\\\\]+)?")) {
            throw new IOException("Invalid release redirect");
        }
        return new URL(location);
    }

    private static HttpsURLConnection request(URL url, long offset) throws IOException {
        HttpsURLConnection connection = (HttpsURLConnection) url.openConnection();
        connection.setInstanceFollowRedirects(false);
        connection.setConnectTimeout(12000);
        connection.setReadTimeout(15000);
        connection.setRequestProperty("Accept-Encoding", "identity");
        if (offset > 0) connection.setRequestProperty("Range", "bytes=" + offset + "-");
        return connection;
    }

    static HttpsURLConnection open(String primary, String version, String alternate, long offset)
            throws IOException {
        HttpsURLConnection first = request(source(primary, version, alternate), offset);
        if (alternate == null) return first;
        try {
            int status = first.getResponseCode();
            if (status != 302 && status != 307) return first;
            URL target = asset(first.getHeaderField("Location"));
            first.disconnect();
            return request(target, offset);
        } catch (IOException | RuntimeException error) {
            first.disconnect();
            throw error;
        }
    }
}
