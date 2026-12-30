package app.rp.relink;

import android.content.Context;
import android.view.Gravity;
import android.view.TextureView;
import android.widget.FrameLayout;

final class PreviewViewport extends FrameLayout {
    private TextureView video;

    PreviewViewport(Context context) {
        super(context);
    }

    TextureView getVideo() {
        return video;
    }

    void bind(TextureView next) {
        if (video == next) return;
        if (video != null) removeView(video);
        video = next;
        if (next == null) return;
        // TextureView resets its buffer on layout resize. Keep the source at display
        // resolution and scale only the rendered layer when the viewport changes.
        next.setPivotX(0);
        next.setPivotY(0);
        scaleVideo(getWidth(), getHeight());
        addView(next, 0, new LayoutParams(PhoneWindowState.WIDTH, PhoneWindowState.HEIGHT,
                Gravity.TOP | Gravity.LEFT));
    }

    @Override protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        scaleVideo(w, h);
    }

    private void scaleVideo(int w, int h) {
        if (video == null || w <= 0 || h <= 0) return;
        video.setScaleX((float) w / PhoneWindowState.WIDTH);
        video.setScaleY((float) h / PhoneWindowState.HEIGHT);
    }
}
