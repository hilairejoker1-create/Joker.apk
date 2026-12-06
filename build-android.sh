#!/usr/bin/env bash
set -e
APP_NAME_XML=$(python3 -c 'import os; from xml.sax.saxutils import escape; print(escape(os.environ["APP_NAME"]))')
WEBSITE_JAVA=$(python3 -c 'import os,json; print(json.dumps(os.environ["WEBSITE_URL"])[1:-1])')
UPDATE_JAVA=$(python3 -c 'import os,json; print(json.dumps(os.environ.get("UPDATE_URL", ""))[1:-1])')
PKG_PATH=$(echo "$PACKAGE_NAME" | tr '.' '/')
mkdir -p app/src/main/java/$PKG_PATH
mkdir -p app/src/main/res/values app/src/main/res/mipmap-xxxhdpi app/src/main/res/drawable

cat > settings.gradle <<'EOF'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "app"
include ":app"
EOF

cat > build.gradle <<'EOF'
plugins { id 'com.android.application' version '8.10.1' apply false }
EOF

cat > gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx3g
android.useAndroidX=true
EOF

cat > app/build.gradle <<EOF
plugins { id 'com.android.application' }
def signingData = new groovy.json.JsonSlurper().parse(rootProject.file('signing.json'))
android {
    namespace '$PACKAGE_NAME'
    compileSdk 36
    defaultConfig {
        applicationId "$PACKAGE_NAME"
        minSdk 23
        targetSdk 36
        versionCode $VERSION_CODE
        versionName "$VERSION"
    }
    signingConfigs {
        release {
            storeFile file("../release.keystore")
            storePassword signingData.password
            keyAlias "appmaker"
            keyPassword signingData.password
        }
    }
    buildTypes {
        release {
            minifyEnabled true
            shrinkResources true
            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt')
            signingConfig signingConfigs.release
        }
    }
    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
}
dependencies {
    implementation platform('org.jetbrains.kotlin:kotlin-bom:1.8.22')
    implementation 'androidx.appcompat:appcompat:1.7.0'
    implementation 'androidx.swiperefreshlayout:swiperefreshlayout:1.1.0'
}
EOF

cat > app/src/main/AndroidManifest.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.CAMERA" />
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-feature android:name="android.hardware.camera" android:required="false" />
    <application
        android:allowBackup="false"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:usesCleartextTraffic="false"
        android:theme="@style/AppTheme">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:screenOrientation="$ORIENTATION"
            android:configChanges="orientation|screenSize|keyboardHidden">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

cat > app/src/main/res/values/strings.xml <<EOF
<resources><string name="app_name">$APP_NAME_XML</string></resources>
EOF

cat > app/src/main/res/values/colors.xml <<EOF
<resources>
    <color name="primary">$PRIMARY_COLOR</color>
    <color name="secondary">${SECONDARY_COLOR:-$PRIMARY_COLOR}</color>
    <color name="background">$BACKGROUND_COLOR</color>
</resources>
EOF

if [ "$OPT_FULLSCREEN" = "true" ]; then
  EXTRA_THEME='<item name="android:windowFullscreen">true</item>'
else
  EXTRA_THEME=''
fi

cat > app/src/main/res/values/themes.xml <<EOF
<resources>
    <style name="AppTheme" parent="Theme.AppCompat.Light.NoActionBar">
        <item name="android:statusBarColor">@color/primary</item>
        <item name="android:windowBackground">@color/background</item>
        $EXTRA_THEME
    </style>
</resources>
EOF

cat > app/src/main/java/$PKG_PATH/MainActivity.java <<EOF
package $PACKAGE_NAME;

import android.annotation.SuppressLint;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.WebView;
import android.webkit.CookieManager;
import android.webkit.WebChromeClient;
import android.os.Message;
import android.app.Dialog;
import android.content.ActivityNotFoundException;
import android.app.AlertDialog;
import android.widget.ImageView;
import android.widget.FrameLayout;
import org.json.JSONObject;
import java.net.URL;
import java.net.HttpURLConnection;
import android.webkit.WebViewClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceError;
import android.webkit.WebSettings;
import android.net.ConnectivityManager;
import android.net.NetworkInfo;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.Manifest;
import android.content.pm.PackageManager;
import android.webkit.PermissionRequest;
import android.webkit.GeolocationPermissions;
import android.webkit.ValueCallback;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import androidx.core.app.NotificationCompat;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout;

public class MainActivity extends AppCompatActivity {
    private WebView webView;
    private SwipeRefreshLayout refreshLayout;
    private static final String START_URL = "$WEBSITE_JAVA";
    private static final boolean OPEN_EXTERNAL = $OPT_EXTERNAL;
    private static final boolean BACK_NAV = $OPT_BACK;
    private static final boolean PULL_REFRESH = $OPT_REFRESH;
    private static final boolean OFFLINE_MODE = ${OPT_OFFLINE:-false};
    private LinearLayout offlinePanel;
    private static final String UPDATE_URL = "$UPDATE_JAVA";
    private ImageView splash;
    private WebView loginWindow;
    private Dialog loginDialog;
    private long lastUpdateCheck;
    private boolean updateChecking;
    private static final boolean CAMERA_ACCESS = ${OPT_CAMERA:-false};
    private static final boolean MICROPHONE_ACCESS = ${OPT_MICROPHONE:-false};
    private static final boolean LOCATION_ACCESS = ${OPT_LOCATION:-false};
    private static final boolean NOTIFICATIONS_ACCESS = ${OPT_NOTIFICATIONS:-false};
    private Runnable permissionResult;
    private ValueCallback<Uri[]> fileCallback;
    private final android.os.Handler updateHandler = new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable updatePoll = new Runnable() { public void run() { checkUpdate(); updateHandler.postDelayed(this, 300000); } };

    private void askPermissions(String[] permissions, Runnable result) {
        if (permissionResult != null) return;
        boolean granted = true;
        for (String permission : permissions) if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) granted = false;
        if (granted) { result.run(); return; }
        permissionResult = result; requestPermissions(permissions, 71);
    }
    @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        if (code == 71 && permissionResult != null) { Runnable result = permissionResult; permissionResult = null; result.run(); }
    }
    private void setupNotifications() {
        if (!NOTIFICATIONS_ACCESS) return;
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            NotificationManager manager = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (manager != null) manager.createNotificationChannel(new NotificationChannel("updates", "Mises à jour", NotificationManager.IMPORTANCE_DEFAULT));
        }
        if (android.os.Build.VERSION.SDK_INT >= 33 && !getPreferences(MODE_PRIVATE).getBoolean("notificationAsked", false)) {
            new AlertDialog.Builder(this).setTitle("Notifications de mises à jour").setMessage("Autoriser les alertes lorsqu’une nouvelle version est disponible ?")
                .setNegativeButton("Refuser", (dialog, which) -> getPreferences(MODE_PRIVATE).edit().putBoolean("notificationAsked", true).apply())
                .setPositiveButton("Autoriser", (dialog, which) -> { getPreferences(MODE_PRIVATE).edit().putBoolean("notificationAsked", true).apply(); askPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, () -> {}); }).show();
        }
    }
    private void notifyUpdate(String link, int version) {
        if (!NOTIFICATIONS_ACCESS || (android.os.Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)) return;
        if (getPreferences(MODE_PRIVATE).getInt("notifiedVersion", 0) >= version) return;
        String installer = getPackageManager().getInstallerPackageName(getPackageName());
        String target = "com.android.vending".equals(installer) ? "https://play.google.com/store/apps/details?id=" + getPackageName() : link;
        PendingIntent intent = PendingIntent.getActivity(this, version, new Intent(Intent.ACTION_VIEW, Uri.parse(target)), PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        NotificationManager manager = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (manager != null) manager.notify(version, new NotificationCompat.Builder(this, "updates").setSmallIcon(android.R.drawable.stat_sys_download_done).setContentTitle("Nouvelle mise à jour disponible").setContentText("Une nouvelle version de votre application est prête.").setContentIntent(intent).setAutoCancel(true).build());
        getPreferences(MODE_PRIVATE).edit().putInt("notifiedVersion", version).apply();
    }

    @SuppressWarnings("deprecation")
    private boolean connected() {
        ConnectivityManager manager = (ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
        NetworkInfo network = manager == null ? null : manager.getActiveNetworkInfo();
        return network != null && network.isConnected();
    }
    private void configureCache() {
        if (webView != null) webView.getSettings().setCacheMode(OFFLINE_MODE && !connected() ? WebSettings.LOAD_CACHE_ELSE_NETWORK : WebSettings.LOAD_DEFAULT);
    }
    private void showOffline() {
        if (!OFFLINE_MODE || isFinishing() || isDestroyed() || offlinePanel != null) return;
        if (refreshLayout != null) refreshLayout.setRefreshing(false);
        if (splash != null) splash.setVisibility(android.view.View.GONE);
        offlinePanel = new LinearLayout(this);
        offlinePanel.setOrientation(LinearLayout.VERTICAL); offlinePanel.setGravity(android.view.Gravity.CENTER);
        int padding = (int) (32 * getResources().getDisplayMetrics().density);
        offlinePanel.setPadding(padding, padding, padding, padding); offlinePanel.setBackgroundColor(Color.parseColor("$BACKGROUND_COLOR"));
        ImageView logo = new ImageView(this); logo.setImageResource(getApplicationInfo().icon);
        offlinePanel.addView(logo, new LinearLayout.LayoutParams(padding * 3, padding * 3));
        TextView title = new TextView(this); title.setText("Connexion indisponible"); title.setTextSize(24); title.setGravity(android.view.Gravity.CENTER); title.setTextColor(Color.parseColor("$PRIMARY_COLOR"));
        offlinePanel.addView(title);
        TextView message = new TextView(this); message.setText("Les pages déjà consultées restent accessibles si elles sont disponibles en cache. Reconnectez-vous pour continuer."); message.setTextSize(16); message.setGravity(android.view.Gravity.CENTER); message.setPadding(0, padding, 0, padding); message.setTextColor(Color.parseColor("$PRIMARY_COLOR"));
        offlinePanel.addView(message);
        android.widget.Button retry = new android.widget.Button(this); retry.setText("Réessayer");
        retry.setOnClickListener(view -> { hideOffline(); configureCache(); webView.loadUrl(START_URL); }); offlinePanel.addView(retry);
        addContentView(offlinePanel, new android.view.ViewGroup.LayoutParams(-1, -1));
    }
    private void hideOffline() {
        if (offlinePanel != null && offlinePanel.getParent() instanceof android.view.ViewGroup) ((android.view.ViewGroup) offlinePanel.getParent()).removeView(offlinePanel);
        offlinePanel = null;
    }

    private boolean sameSite(Uri uri) {
        Uri start = Uri.parse(START_URL);
        return "https".equalsIgnoreCase(uri.getScheme()) && start.getHost() != null && start.getHost().equalsIgnoreCase(uri.getHost());
    }
    private boolean navigateLink(Uri uri, boolean gesture) {
        String scheme = uri.getScheme();
        if ("https".equalsIgnoreCase(scheme)) {
            // Redirects remain in the same cookie/session context after first-party login.
            if (sameSite(uri) || !gesture || !OPEN_EXTERNAL) return false;
        } else if (!"mailto".equalsIgnoreCase(scheme) && !"tel".equalsIgnoreCase(scheme)) {
            return true;
        }
        try { CookieManager.getInstance().flush(); startActivity(new Intent(Intent.ACTION_VIEW, uri)); }
        catch (ActivityNotFoundException ignored) { }
        return true;
    }
    private void closeLoginWindow() {
        if (loginWindow != null) { loginWindow.stopLoading(); loginWindow.destroy(); loginWindow = null; }
        if (loginDialog != null) { loginDialog.dismiss(); loginDialog = null; }
        CookieManager.getInstance().flush();
    }
    private static byte[] readResponse(java.io.InputStream input) throws java.io.IOException {
        java.io.ByteArrayOutputStream output = new java.io.ByteArrayOutputStream(); byte[] buffer = new byte[4096]; int count;
        while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count); input.close(); return output.toByteArray();
    }
    private void checkUpdate() {
        if (UPDATE_URL.isEmpty() || updateChecking || (lastUpdateCheck > 0 && android.os.SystemClock.elapsedRealtime() - lastUpdateCheck < 300000)) return;
        updateChecking = true; lastUpdateCheck = android.os.SystemClock.elapsedRealtime();
        new Thread(() -> {
            try {
                HttpURLConnection connection = (HttpURLConnection) new URL(UPDATE_URL + "&installed=$VERSION_CODE").openConnection();
                connection.setConnectTimeout(10000); connection.setReadTimeout(10000);
                JSONObject update = new JSONObject(new String(readResponse(connection.getInputStream()), java.nio.charset.StandardCharsets.UTF_8));
                connection.disconnect();
                if (!getPackageName().equals(update.optString("package_name"))) return;
                if (update.optInt("version_code") <= $VERSION_CODE) return;
                String link = update.optString("url");
                if (!link.startsWith("https://")) return;
                notifyUpdate(link, update.optInt("version_code"));
                runOnUiThread(() -> { if (isFinishing() || isDestroyed()) return; new AlertDialog.Builder(this).setTitle("Mise à jour disponible")
                    .setMessage("Version " + update.optString("version", "") + " : " + update.optString("release_notes", "Améliorations de l’application."))
                    .setNegativeButton("Continuer avec l’ancienne version", null).setPositiveButton("Mettre à jour", (dialog, which) -> {
                        String installer = getPackageManager().getInstallerPackageName(getPackageName());
                        Uri target = Uri.parse("com.android.vending".equals(installer) ? "https://play.google.com/store/apps/details?id=" + getPackageName() : link);
                        startActivity(new Intent(Intent.ACTION_VIEW, target));
                    }).show(); });
            } catch (Exception ignored) { } finally { updateChecking = false; }
        }).start();
    }

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        webView = new WebView(this);
        webView.setBackgroundColor(Color.parseColor("$BACKGROUND_COLOR"));
        webView.getSettings().setJavaScriptEnabled(true);
        webView.getSettings().setDomStorageEnabled(true);
        webView.getSettings().setGeolocationEnabled(LOCATION_ACCESS);
        configureCache();
        CookieManager.getInstance().setAcceptCookie(true);
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false);
        webView.getSettings().setSupportMultipleWindows(true);
        webView.setWebChromeClient(new WebChromeClient() {
            @Override public void onPermissionRequest(PermissionRequest request) {
                runOnUiThread(() -> {
                    if (!sameSite(request.getOrigin())) { request.deny(); return; }
                    java.util.ArrayList<String> permissions = new java.util.ArrayList<>();
                    for (String resource : request.getResources()) {
                        if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource) && CAMERA_ACCESS) permissions.add(Manifest.permission.CAMERA);
                        else if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource) && MICROPHONE_ACCESS) permissions.add(Manifest.permission.RECORD_AUDIO);
                        else { request.deny(); return; }
                    }
                    if (permissionResult != null) { request.deny(); return; }
                    new AlertDialog.Builder(MainActivity.this).setTitle("Caméra et microphone").setMessage("Autoriser ce site à utiliser les appareils demandés ?")
                        .setNegativeButton("Refuser", (d,w) -> request.deny()).setPositiveButton("Autoriser", (d,w) -> askPermissions(permissions.toArray(new String[0]), () -> {
                            for (String permission : permissions) if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) { request.deny(); return; }
                            request.grant(request.getResources());
                        })).show();
                });
            }
            @Override public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
                if (!LOCATION_ACCESS || !sameSite(Uri.parse(origin)) || permissionResult != null) { callback.invoke(origin, false, false); return; }
                new AlertDialog.Builder(MainActivity.this).setTitle("Localisation").setMessage("Autoriser ce site à accéder à votre position ?")
                    .setNegativeButton("Refuser", (d,w) -> callback.invoke(origin, false, false)).setPositiveButton("Autoriser", (d,w) -> askPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION}, () -> callback.invoke(origin, checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED, false))).show();
            }
            @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (fileCallback != null) fileCallback.onReceiveValue(null);
                fileCallback = callback;
                try { startActivityForResult(params.createIntent(), 72); return true; }
                catch (ActivityNotFoundException ignored) { fileCallback = null; return false; }
            }
            @Override public boolean onCreateWindow(WebView view, boolean dialog, boolean userGesture, Message message) {
                if (!userGesture || loginWindow != null) return false;
                loginWindow = new WebView(MainActivity.this);
                loginWindow.getSettings().setJavaScriptEnabled(true);
                loginWindow.getSettings().setDomStorageEnabled(true);
                CookieManager.getInstance().setAcceptThirdPartyCookies(loginWindow, false);
                loginWindow.setWebViewClient(new WebViewClient() {
                    @Override public boolean shouldOverrideUrlLoading(WebView child, WebResourceRequest request) {
                        Uri uri = request.getUrl();
                        return !"https".equalsIgnoreCase(uri.getScheme());
                    }
                });
                loginWindow.setWebChromeClient(new WebChromeClient() {
                    @Override public void onCloseWindow(WebView window) { closeLoginWindow(); }
                });
                loginDialog = new Dialog(MainActivity.this);
                loginDialog.setContentView(loginWindow);
                loginDialog.setOnCancelListener(d -> closeLoginWindow());
                loginDialog.show();
                if (loginDialog.getWindow() != null) loginDialog.getWindow().setLayout(-1, -1);
                ((WebView.WebViewTransport) message.obj).setWebView(loginWindow); message.sendToTarget(); return true;
            }
        });
        webView.setWebViewClient(new WebViewClient() {
            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame() && OFFLINE_MODE) showOffline();
            }
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                return navigateLink(uri, request.hasGesture());
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                if (refreshLayout != null) refreshLayout.setRefreshing(false);
                if (splash != null) splash.setVisibility(android.view.View.GONE);
            }
        });

        if (PULL_REFRESH) {
            refreshLayout = new SwipeRefreshLayout(this);
            refreshLayout.addView(webView);
            refreshLayout.setOnRefreshListener(new SwipeRefreshLayout.OnRefreshListener() {
                @Override public void onRefresh() { webView.reload(); }
            });
            setContentView(refreshLayout);
        } else {
            setContentView(webView);
        }

        if (${OPT_SPLASH:-true}) {
            android.view.View content = PULL_REFRESH ? refreshLayout : webView;
            ((android.view.ViewGroup) content.getParent()).removeView(content);
            FrameLayout frame = new FrameLayout(this); frame.addView(content);
            splash = new ImageView(this); splash.setImageResource(getApplicationInfo().icon);
            splash.setBackgroundColor(Color.parseColor("$BACKGROUND_COLOR")); splash.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
            frame.addView(splash, new FrameLayout.LayoutParams(-1, -1)); setContentView(frame);
            splash.postDelayed(() -> splash.setVisibility(android.view.View.GONE), 2500);
        }
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(android.R.id.content), (view, insets) -> {
            androidx.core.graphics.Insets bars = insets.getInsets(WindowInsetsCompat.Type.systemBars());
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom); return insets;
        });
        if (savedInstanceState == null || webView.restoreState(savedInstanceState) == null) webView.loadUrl(START_URL);
        android.view.ViewGroup root = findViewById(android.R.id.content);
        android.view.View content = root.getChildAt(0); root.removeView(content);
        LinearLayout shell = new LinearLayout(this); shell.setOrientation(LinearLayout.VERTICAL);
        shell.addView(content, new LinearLayout.LayoutParams(-1, 0, 1));
        TextView credit = new TextView(this); credit.setText("Créé avec ⇢ • 〈 • • ᴅᴇᴠ • • ᴋʟɪɴᴛʜᴏɴ • ↼ · association jokerdev"); credit.setTextSize(9); credit.setGravity(android.view.Gravity.CENTER); credit.setPadding(8,8,8,8); credit.setTextColor(Color.parseColor("$PRIMARY_COLOR")); credit.setBackgroundColor(Color.parseColor("$BACKGROUND_COLOR")); shell.addView(credit); setContentView(shell);
        setupNotifications();
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == 72 && fileCallback != null) { fileCallback.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result, data)); fileCallback = null; }
    }

    @Override protected void onResume() {
        super.onResume(); if (webView != null) { webView.onResume(); configureCache(); } updateHandler.removeCallbacks(updatePoll); updateHandler.post(updatePoll);
    }
    @Override protected void onPause() {
        updateHandler.removeCallbacks(updatePoll); CookieManager.getInstance().flush(); if (webView != null) webView.onPause(); super.onPause();
    }
    @Override protected void onSaveInstanceState(Bundle state) {
        if (webView != null) webView.saveState(state); super.onSaveInstanceState(state);
    }
    @Override protected void onDestroy() {
        closeLoginWindow();
        if (webView != null) {
            webView.stopLoading();
            if (webView.getParent() instanceof android.view.ViewGroup) ((android.view.ViewGroup) webView.getParent()).removeView(webView);
            webView.destroy(); webView = null;
        }
        super.onDestroy();
    }
    @Override
    public void onBackPressed() {
        if (loginWindow != null) { if (loginWindow.canGoBack()) loginWindow.goBack(); else closeLoginWindow(); return; }
        if (BACK_NAV && webView.canGoBack()) {
            webView.goBack();
        } else {
            super.onBackPressed();
        }
    }
}
EOF

if [ -n "$ICON_URL" ]; then
  curl --fail -sL "$ICON_URL" -o /tmp/icon.png
  identify /tmp/icon.png >/dev/null
fi
if [ ! -s /tmp/icon.png ]; then
  convert -size 512x512 xc:"$PRIMARY_COLOR" /tmp/icon.png
fi
for d in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  name=${d%%:*}; size=${d##*:}
  mkdir -p app/src/main/res/mipmap-$name
  convert /tmp/icon.png -resize ${size}x${size}^ -gravity center -extent ${size}x${size} \
    app/src/main/res/mipmap-$name/ic_launcher.png
done

