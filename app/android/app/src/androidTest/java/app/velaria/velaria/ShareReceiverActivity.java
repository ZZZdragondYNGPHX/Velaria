package app.velaria.velaria;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.widget.TextView;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/** Offline test recipient; the URI is read again after the sender released staging. */
public class ShareReceiverActivity extends Activity {
    private Uri uri;
    private JSONObject report;
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        TextView label = new TextView(this);
        label.setText("本机分享测试：稍后读取原文件");
        setContentView(label);
        try {
            uri = getIntent().getParcelableExtra(Intent.EXTRA_STREAM);
            report = new JSONObject();
            report.put("uri", uri.toString());
            report.put("mime", getIntent().getType());
            report.put("providerMime", getContentResolver().getType(uri));
            report.put("flags", getIntent().getFlags());
            report.put("first", read());
            boolean denied = false;
            try (android.os.ParcelFileDescriptor writable = getContentResolver().openFileDescriptor(uri, "rw")) {
                if (writable != null) throw new IllegalStateException("Writable share");
            } catch (SecurityException expected) { denied = true; }
            report.put("writeDenied", denied);
            boolean otherDenied = false;
            try (InputStream other = getContentResolver().openInputStream(uri.buildUpon().appendPath("unrelated").build())) {
                if (other != null) throw new IllegalStateException("Unexpected sibling access");
            } catch (SecurityException expected) { otherDenied = true; }
            report.put("otherUriDenied", otherDenied);
            new Handler(Looper.getMainLooper()).postDelayed(() -> {
                try {
                    report.put("later", read());
                    save("received.json", report.toString());
                    label.setText("本机分享测试：两次读取完成");
                } catch (Exception error) { failed(error); }
            }, 6000);
        } catch (Exception error) { failed(error); }
    }
    private JSONObject read() throws Exception {
        MessageDigest hash = MessageDigest.getInstance("SHA-256");
        long bytes = 0;
        try (InputStream input = getContentResolver().openInputStream(uri)) {
            byte[] buffer = new byte[32768];
            int read;
            while ((read = input.read(buffer)) >= 0) { hash.update(buffer, 0, read); bytes += read; }
        }
        StringBuilder digest = new StringBuilder();
        for (byte b : hash.digest()) digest.append(String.format("%02x", b));
        return new JSONObject().put("bytes", bytes).put("sha256", digest.toString());
    }
    private void failed(Exception error) {
        try { save("receiver-error.txt", error.toString()); } catch (Exception ignored) { }
    }
    private void save(String name, String text) throws Exception {
        try (FileOutputStream file = new FileOutputStream(new File(getFilesDir(), name))) {
            file.write(text.getBytes(StandardCharsets.UTF_8));
        }
    }
}
