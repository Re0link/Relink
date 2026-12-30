package app.rp.relink;
import app.rp.relink.IPhoneDisplay;
import android.view.Surface;

interface IPhoneDriver {
    void open(int displayId, String catalog, IPhoneDisplay display) = 0;
    String request(long channel, String message) = 1;
    void close() = 2;
    oneway void touch(int screenId, int action, float x, float y, long down, long time) = 3;
    int createDisplay(in Surface surface) = 4;
    void outputSurface(int id, in Surface surface) = 5;
    void releaseDisplay(int id) = 6;
    oneway void destroy() = 16777114;
}
