package com.electrician.test.pdfreceiver;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.pdf.PdfRenderer;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.util.Log;
import android.widget.ImageView;

public class PdfReceiverActivity extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        Intent intent = getIntent();
        Uri uri = Intent.ACTION_SEND.equals(intent.getAction())
            ? (Uri) intent.getParcelableExtra(Intent.EXTRA_STREAM) : intent.getData();
        try {
            ParcelFileDescriptor fd = getContentResolver().openFileDescriptor(uri, "r");
            if (fd == null) throw new IllegalArgumentException("Missing readable descriptor");
            try (PdfRenderer renderer = new PdfRenderer(fd);
                 PdfRenderer.Page page = renderer.openPage(0)) {
                Bitmap bitmap = Bitmap.createBitmap(page.getWidth(), page.getHeight(), Bitmap.Config.ARGB_8888);
                bitmap.eraseColor(Color.WHITE);
                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                boolean drawn = false;
                for (int y = 0; y < bitmap.getHeight() && !drawn; y += 2) {
                    for (int x = 0; x < bitmap.getWidth(); x += 2) {
                        if (bitmap.getPixel(x, y) != Color.WHITE) { drawn = true; break; }
                    }
                }
                if (!drawn) throw new IllegalStateException("Blank page");
                ImageView view = new ImageView(this);
                view.setImageBitmap(bitmap);
                view.setScaleType(ImageView.ScaleType.FIT_CENTER);
                setContentView(view);
                Log.i("PDF_RECEIVER", "PASS " + intent.getAction() + " rendered pages=" + renderer.getPageCount());
            }
        } catch (Exception e) {
            Log.e("PDF_RECEIVER", "FAIL " + intent.getAction(), e);
        }
    }
}
