package at.tbtransport.tbscan;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbDeviceConnection;
import android.hardware.usb.UsbManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {

    private static final String ACTION_USB_PERMISSION = "at.tbtransport.tbscan.USB_PERMISSION";
    private static final int CANON_VENDOR = 0x04a9;

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());

    private UsbManager usb;
    private TextView status;
    private TextView logView;
    private ImageView preview;
    private CheckBox colorBox;
    private Button scan150, scan300, saveBtn, shareBtn, logBtn;
    private boolean busy = false;
    private int pendingDpi = 0;
    private File lastJpeg;
    private Uri lastUri;

    private final BroadcastReceiver permissionReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (!ACTION_USB_PERMISSION.equals(intent.getAction())) return;
            boolean granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false);
            if (granted && pendingDpi > 0) {
                int dpi = pendingDpi;
                pendingDpi = 0;
                startScan(dpi);
            } else {
                pendingDpi = 0;
                setStatus("Доступ до сканера не надано. Натисни «Сканувати» ще раз і дозволь доступ.");
            }
        }
    };

    // ---------- UI ----------

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        usb = (UsbManager) getSystemService(Context.USB_SERVICE);

        int pad = dp(16);
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.parseColor("#F3F5FA"));
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, dp(28), pad, pad);
        scroll.addView(root);

        TextView title = new TextView(this);
        title.setText("TB Scan");
        title.setTextSize(28);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextColor(Color.parseColor("#0D2A7A"));
        root.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Тест сканера Canon LiDE 210 через USB-C");
        sub.setTextColor(Color.parseColor("#5A6478"));
        root.addView(sub);

        status = new TextView(this);
        status.setTextSize(16);
        status.setTextColor(Color.parseColor("#1B1F2A"));
        status.setPadding(dp(14), dp(12), dp(14), dp(12));
        status.setBackground(rounded("#FFFFFF"));
        LinearLayout.LayoutParams lp = full();
        lp.topMargin = dp(16);
        root.addView(status, lp);

        colorBox = new CheckBox(this);
        colorBox.setText("Кольоровий скан");
        colorBox.setChecked(true);
        LinearLayout.LayoutParams cl = full();
        cl.topMargin = dp(8);
        root.addView(colorBox, cl);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        scan150 = bigButton("Сканувати\n150 dpi (швидко)", "#2A6BF2");
        scan300 = bigButton("Сканувати\n300 dpi", "#0D2A7A");
        LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(0, dp(72), 1f);
        bl.rightMargin = dp(6);
        row.addView(scan150, bl);
        LinearLayout.LayoutParams br = new LinearLayout.LayoutParams(0, dp(72), 1f);
        br.leftMargin = dp(6);
        row.addView(scan300, br);
        LinearLayout.LayoutParams rl = full();
        rl.topMargin = dp(8);
        root.addView(row, rl);

        preview = new ImageView(this);
        preview.setAdjustViewBounds(true);
        preview.setBackground(rounded("#FFFFFF"));
        preview.setPadding(dp(6), dp(6), dp(6), dp(6));
        preview.setVisibility(View.GONE);
        LinearLayout.LayoutParams pl = full();
        pl.topMargin = dp(14);
        root.addView(preview, pl);

        LinearLayout row2 = new LinearLayout(this);
        row2.setOrientation(LinearLayout.HORIZONTAL);
        saveBtn = smallButton("Зберегти в Галерею");
        shareBtn = smallButton("Поділитися");
        LinearLayout.LayoutParams sl = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        sl.rightMargin = dp(6);
        row2.addView(saveBtn, sl);
        LinearLayout.LayoutParams sr = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        sr.leftMargin = dp(6);
        row2.addView(shareBtn, sr);
        LinearLayout.LayoutParams r2 = full();
        r2.topMargin = dp(10);
        root.addView(row2, r2);
        saveBtn.setEnabled(false);
        shareBtn.setEnabled(false);

        logBtn = smallButton("Показати й скопіювати журнал драйвера");
        LinearLayout.LayoutParams ll = full();
        ll.topMargin = dp(18);
        root.addView(logBtn, ll);

        logView = new TextView(this);
        logView.setTextSize(11);
        logView.setTypeface(Typeface.MONOSPACE);
        logView.setTextIsSelectable(true);
        logView.setPadding(dp(10), dp(10), dp(10), dp(10));
        logView.setBackground(rounded("#FFFFFF"));
        logView.setVisibility(View.GONE);
        LinearLayout.LayoutParams lv = full();
        lv.topMargin = dp(8);
        root.addView(logView, lv);

        TextView ver = new TextView(this);
        ver.setText("Версія " + versionName());
        ver.setTextColor(Color.parseColor("#8A93A6"));
        ver.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams vl = full();
        vl.topMargin = dp(20);
        root.addView(ver, vl);

        setContentView(scroll);

        scan150.setOnClickListener(v -> onScanClicked(150));
        scan300.setOnClickListener(v -> onScanClicked(300));
        saveBtn.setOnClickListener(v -> saveToGallery(true));
        shareBtn.setOnClickListener(v -> share());
        logBtn.setOnClickListener(v -> showLog());

        IntentFilter f = new IntentFilter(ACTION_USB_PERMISSION);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(permissionReceiver, f, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(permissionReceiver, f);
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (!busy) refreshStatus();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (!busy) refreshStatus();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        try { unregisterReceiver(permissionReceiver); } catch (Exception ignored) {}
    }

    private void refreshStatus() {
        UsbDevice d = findScanner();
        if (d == null) {
            setStatus("Сканер не підключено.\nПідключи Canon LiDE 210 через адаптер USB-C (OTG).");
        } else {
            setStatus("Сканер підключено: " + safe(d.getProductName())
                    + String.format(Locale.US, " (0x%04x)", d.getProductId())
                    + "\nПоклади документ і натисни «Сканувати».");
        }
    }

    // ---------- Сканування ----------

    private UsbDevice findScanner() {
        if (usb == null) return null;
        for (UsbDevice d : usb.getDeviceList().values()) {
            if (d.getVendorId() == CANON_VENDOR) return d;
        }
        return null;
    }

    private void onScanClicked(int dpi) {
        if (busy) return;
        UsbDevice d = findScanner();
        if (d == null) {
            refreshStatus();
            return;
        }
        if (!usb.hasPermission(d)) {
            pendingDpi = dpi;
            Intent i = new Intent(ACTION_USB_PERMISSION).setPackage(getPackageName());
            int flags = PendingIntent.FLAG_UPDATE_CURRENT
                    | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);
            PendingIntent pi = PendingIntent.getBroadcast(this, 0, i, flags);
            setStatus("Дозволь доступ до сканера у вікні, що з'явилося.");
            usb.requestPermission(d, pi);
            return;
        }
        startScan(dpi);
    }

    private void startScan(int dpi) {
        busy = true;
        setButtons(false);
        final boolean color = colorBox.isChecked();
        setStatus("Сканую " + dpi + " dpi…\nПерший скан довший: сканер калібрується (до 30–60 с).");
        final long t0 = System.currentTimeMillis();
        worker.submit(() -> {
            String error = null;
            Bitmap shown = null;
            File log = new File(getFilesDir(), "scan-log.txt");
            try {
                UsbDevice d = findScanner();
                if (d == null) throw new IOException("Сканер від'єднано");
                UsbDeviceConnection conn = usb.openDevice(d);
                if (conn == null) throw new IOException("Android не відкрив USB-з'єднання зі сканером");
                File confDir = prepareConfig();
                File pnm = new File(getCacheDir(), "scan.pnm");
                pnm.delete();
                try {
                    error = NativeScanner.scan(conn.getFileDescriptor(), pnm.getAbsolutePath(), dpi, color,
                            confDir.getAbsolutePath(), getFilesDir().getAbsolutePath(), log.getAbsolutePath());
                } finally {
                    conn.close();
                }
                if (error == null) {
                    File jpg = new File(getCacheDir(), "scan.jpg");
                    shown = convertPnmToJpeg(pnm, jpg);
                    pnm.delete();
                    lastJpeg = jpg;
                    lastUri = null;
                }
            } catch (Throwable t) {
                error = t.getClass().getSimpleName() + ": " + t.getMessage();
            }
            final String err = error;
            final Bitmap bmp = shown;
            final long secs = (System.currentTimeMillis() - t0) / 1000;
            ui.post(() -> {
                busy = false;
                setButtons(true);
                if (err == null) {
                    preview.setImageBitmap(bmp);
                    preview.setVisibility(View.VISIBLE);
                    saveBtn.setEnabled(true);
                    shareBtn.setEnabled(true);
                    setStatus("Готово за " + secs + " с ✅\nЗбережи скан або поділися ним.");
                } else {
                    setStatus("❌ " + err + "\n\nНатисни «Показати й скопіювати журнал драйвера» і надішли його.");
                }
            });
        });
    }

    private File prepareConfig() throws IOException {
        File dir = new File(getFilesDir(), "sane.d");
        if (!dir.exists() && !dir.mkdirs()) throw new IOException("Не вдалося створити папку конфігурації");
        try (InputStream in = getAssets().open("genesys.conf");
             OutputStream out = new FileOutputStream(new File(dir, "genesys.conf"))) {
            copy(in, out);
        }
        return dir;
    }

    /** Читає PNM (P5/P6) від драйвера, зберігає JPEG і повертає зменшене зображення для перегляду. */
    private Bitmap convertPnmToJpeg(File pnm, File jpg) throws IOException {
        try (InputStream in = new BufferedInputStream(new FileInputStream(pnm), 1 << 16)) {
            String magic = token(in);
            int w = Integer.parseInt(token(in));
            int h = Integer.parseInt(token(in));
            int max = Integer.parseInt(token(in));
            if (max != 255) throw new IOException("Непідтримуваний PNM");
            boolean rgb = "P6".equals(magic);
            if (!rgb && !"P5".equals(magic)) throw new IOException("Непідтримуваний PNM " + magic);
            int bpp = rgb ? 3 : 1;
            Bitmap full = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
            byte[] row = new byte[w * bpp];
            int[] px = new int[w];
            for (int y = 0; y < h; y++) {
                readFully(in, row);
                if (rgb) {
                    for (int x = 0, i = 0; x < w; x++, i += 3) {
                        px[x] = 0xFF000000 | ((row[i] & 0xFF) << 16) | ((row[i + 1] & 0xFF) << 8) | (row[i + 2] & 0xFF);
                    }
                } else {
                    for (int x = 0; x < w; x++) {
                        int g = row[x] & 0xFF;
                        px[x] = 0xFF000000 | (g << 16) | (g << 8) | g;
                    }
                }
                full.setPixels(px, 0, w, 0, y, w, 1);
            }
            try (OutputStream out = new FileOutputStream(jpg)) {
                full.compress(Bitmap.CompressFormat.JPEG, 90, out);
            }
            int pw = Math.min(1200, w);
            int ph = Math.max(1, (int) ((long) h * pw / w));
            Bitmap small = Bitmap.createScaledBitmap(full, pw, ph, true);
            if (small != full) full.recycle();
            return small;
        }
    }

    private static String token(InputStream in) throws IOException {
        StringBuilder sb = new StringBuilder();
        int c;
        while ((c = in.read()) != -1) {
            if (c == '#') { while ((c = in.read()) != -1 && c != '\n') { } continue; }
            if (Character.isWhitespace(c)) { if (sb.length() > 0) break; else continue; }
            sb.append((char) c);
        }
        return sb.toString();
    }

    private static void readFully(InputStream in, byte[] buf) throws IOException {
        int off = 0;
        while (off < buf.length) {
            int n = in.read(buf, off, buf.length - off);
            if (n < 0) throw new IOException("Файл скану обрізаний");
            off += n;
        }
    }

    // ---------- Збереження / поділитися ----------

    private boolean saveToGallery(boolean toast) {
        if (lastJpeg == null) return false;
        if (lastUri != null) {
            if (toast) Toast.makeText(this, "Вже збережено", Toast.LENGTH_SHORT).show();
            return true;
        }
        String name = "TBScan_" + new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(new Date()) + ".jpg";
        ContentValues v = new ContentValues();
        v.put(MediaStore.Images.Media.DISPLAY_NAME, name);
        v.put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg");
        v.put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/TB Scan");
        Uri uri = getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v);
        if (uri == null) {
            Toast.makeText(this, "Не вдалося зберегти", Toast.LENGTH_LONG).show();
            return false;
        }
        try (OutputStream out = getContentResolver().openOutputStream(uri);
             InputStream in = new FileInputStream(lastJpeg)) {
            if (out == null) throw new IOException("no stream");
            copy(in, out);
        } catch (IOException e) {
            Toast.makeText(this, "Помилка збереження: " + e.getMessage(), Toast.LENGTH_LONG).show();
            return false;
        }
        lastUri = uri;
        if (toast) Toast.makeText(this, "Збережено: Галерея → TB Scan", Toast.LENGTH_LONG).show();
        return true;
    }

    private void share() {
        if (!saveToGallery(false) || lastUri == null) return;
        Intent send = new Intent(Intent.ACTION_SEND);
        send.setType("image/jpeg");
        send.putExtra(Intent.EXTRA_STREAM, lastUri);
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        startActivity(Intent.createChooser(send, "Поділитися сканом"));
    }

    private void showLog() {
        File log = new File(getFilesDir(), "scan-log.txt");
        String text;
        try {
            text = new String(Files.readAllBytes(log.toPath()), StandardCharsets.UTF_8);
        } catch (IOException e) {
            text = "Журналу ще немає — спершу спробуй сканувати.";
        }
        if (text.length() > 30000) text = "…\n" + text.substring(text.length() - 30000);
        String full = "TB Scan " + versionName() + ", Android " + Build.VERSION.RELEASE + ", " + Build.MODEL + "\n" + text;
        logView.setText(full);
        logView.setVisibility(View.VISIBLE);
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        cm.setPrimaryClip(ClipData.newPlainText("TB Scan log", full));
        Toast.makeText(this, "Журнал скопійовано — встав його в чат", Toast.LENGTH_LONG).show();
    }

    // ---------- Допоміжне ----------

    private void setStatus(String s) { status.setText(s); }

    private void setButtons(boolean on) {
        scan150.setEnabled(on);
        scan300.setEnabled(on);
        scan150.setAlpha(on ? 1f : 0.5f);
        scan300.setAlpha(on ? 1f : 0.5f);
    }

    private Button bigButton(String text, String color) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(16);
        b.setBackground(rounded(color));
        return b;
    }

    private Button smallButton(String text) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.parseColor("#0D2A7A"));
        b.setBackground(rounded("#DDE6FB"));
        return b;
    }

    private GradientDrawable rounded(String color) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(Color.parseColor(color));
        g.setCornerRadius(dp(14));
        return g;
    }

    private LinearLayout.LayoutParams full() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private int dp(int v) { return Math.round(v * getResources().getDisplayMetrics().density); }

    private String versionName() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception e) {
            return "?";
        }
    }

    private static String safe(String s) { return s == null ? "Canon" : s; }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[1 << 16];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
    }
}
