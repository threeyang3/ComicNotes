package com.manjian.editorial;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Semaphore;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

/** The same EPUB.js reader uses a private, intercepted origin in Android WebView. */
final class AndroidEpubView implements PlatformView {
    private static final String BRIDGE = "ManjianAndroidEpub";
    private static final String READER_PATH = "/reader/index.html";
    private static final int MAX_RESOURCE_BYTES = 32 * 1024 * 1024;
    private static final Set<String> COMMANDS = new HashSet<>(Arrays.asList(
            "next", "previous", "display", "settings", "location", "highlight",
            "removeHighlight", "clearHighlights", "clearSelection"));

    private final String session;
    private final String host;
    private final String origin;
    private final FrameLayout container;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Semaphore resourceSlots = new Semaphore(64);
    private final Set<CompletableFuture<Resource>> reads = ConcurrentHashMap.newKeySet();
    private final Map<String, PendingCommand> commands = new HashMap<>();
    private WebView webView;
    private JSONObject configuration;
    private long commandSequence;
    private boolean ready;
    private volatile boolean closed;

    AndroidEpubView(Context context, int id, Object arguments, BinaryMessenger messenger) {
        Object sessionArg = arguments instanceof Map ? ((Map<?, ?>) arguments).get("session") : null;
        session = sessionArg instanceof String && ((String) sessionArg).matches("[0-9a-f]{32}")
                ? (String) sessionArg : "";
        host = session + ".manjian-epub.invalid";
        origin = "https://" + host;
        container = new FrameLayout(context);
        channel = new MethodChannel(messenger, "comicnotes/epub-view/" + id);
        channel.setMethodCallHandler(this::handle);
    }

    @Override
    public View getView() { return container; }

    private void handle(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "start":
                start(call, result);
                return;
            case "command":
                command(call, result);
                return;
            case "dispose":
                dispose();
                result.success(null);
                return;
            default:
                result.notImplemented();
        }
    }

    private void start(MethodCall call, MethodChannel.Result result) {
        if (session.isEmpty() || closed || webView != null) {
            result.error("epub_session", "EPUB 阅读器已关闭或会话无效。", null);
            return;
        }
        try {
            if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                result.error("epub_webview", "请启用并更新 Android 系统 WebView 后重新打开文字 EPUB。", null);
                return;
            }
            Map<?, ?> args = call.arguments();
            configuration = new JSONObject(args);
            configuration.put("origin", origin);
            WebView view = new WebView(container.getContext());
            webView = view;
            container.addView(view, new FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
            WebSettings settings = view.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setJavaScriptCanOpenWindowsAutomatically(false);
            settings.setSupportMultipleWindows(false);
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setBlockNetworkLoads(true);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
            settings.setCacheMode(WebSettings.LOAD_NO_CACHE);

            WebViewCompat.addWebMessageListener(view, BRIDGE, Collections.singleton(origin),
                    (source, message, sourceOrigin, mainFrame, replyProxy) -> {
                        if (mainFrame && origin.equals(sourceOrigin.toString()) && source == webView) {
                            receive(message.getData());
                        }
                    });
            view.setWebViewClient(new Client());
            view.loadUrl(origin + READER_PATH);
            result.success(null);
        } catch (JSONException | RuntimeException exception) {
            dispose();
            result.error("epub_webview", "Android 阅读组件无法启动，请检查系统 WebView。", null);
        }
    }

    private void command(MethodCall call, MethodChannel.Result result) {
        String name = call.argument("name");
        if (closed || !ready || !COMMANDS.contains(name) || commands.size() >= 32) {
            result.success(null);
            return;
        }
        String id = Long.toString(++commandSequence);
        Runnable timeout = () -> {
            PendingCommand pending = commands.remove(id);
            if (pending != null) pending.result.error("epub_command_timeout", "EPUB 阅读操作超时，请重试。", null);
        };
        Map<?, ?> args = call.argument("arguments");
        JSONObject values = args == null ? new JSONObject() : new JSONObject(args);
        commands.put(id, new PendingCommand(result, timeout));
        main.postDelayed(timeout, 30000);
        webView.evaluateJavascript("(() => { const id = " + JSONObject.quote(id) + ";"
                + "const send = (error, value) => window.ManjianAndroidEpub.postMessage("
                + "JSON.stringify({kind:'commandResult',id,error,value}));"
                + "Promise.resolve().then(() => window.ManjianEpub.command("
                + JSONObject.quote(name) + "," + values + "))"
                + ".then(value => send(false,value), () => send(true,null)); })();", null);
    }

    private void receive(String data) {
        if (closed || data == null || data.length() > 96 * 1024) return;
        try {
            JSONObject message = new JSONObject(data);
            switch (message.optString("kind")) {
                case "boot":
                    JSONObject config = configuration;
                    if (config == null) return;
                    configuration = null;
                    webView.evaluateJavascript("window.ManjianEpub.open(" + config + ").catch(() => "
                            + "window.ManjianAndroidEpub.postMessage('{\"kind\":\"error\"}'));", null);
                    return;
                case "ready":
                    ready = true;
                    channel.invokeMethod("ready", null);
                    return;
                case "location":
                case "selection":
                    channel.invokeMethod(message.getString("kind"), messageValue(message.opt("value")));
                    return;
                case "commandResult":
                    PendingCommand command = commands.remove(message.optString("id"));
                    if (command == null) return;
                    main.removeCallbacks(command.timeout);
                    if (message.optBoolean("error")) {
                        command.result.error("epub_command_failed", "EPUB 阅读操作未完成，请重试。", null);
                    } else {
                        command.result.success(messageValue(message.opt("value")));
                    }
                    return;
                case "error":
                    fail("EPUB 页面显示失败，请检查文件或网络后重试。");
                    return;
                default:
                    return;
            }
        } catch (JSONException ignored) {
            // Ignore malformed messages from the local page.
        }
    }

    private static Object messageValue(Object value) throws JSONException {
        if (value == JSONObject.NULL) return null;
        if (value instanceof JSONObject) {
            JSONObject object = (JSONObject) value;
            Map<String, Object> map = new HashMap<>();
            Iterator<String> keys = object.keys();
            while (keys.hasNext()) {
                String key = keys.next();
                map.put(key, messageValue(object.get(key)));
            }
            return map;
        }
        if (value instanceof JSONArray) {
            JSONArray array = (JSONArray) value;
            List<Object> items = new ArrayList<>(array.length());
            for (int i = 0; i < array.length(); i++) items.add(messageValue(array.get(i)));
            return items;
        }
        return value;
    }

    private boolean permitted(Uri uri) {
        return "https".equals(uri.getScheme()) && host.equals(uri.getEncodedAuthority())
                && uri.getEncodedQuery() == null && uri.getEncodedFragment() == null;
    }

    private Resource loadResource(String path) {
        if (closed || path.length() > 16000 || !resourceSlots.tryAcquire()) return null;
        CompletableFuture<Resource> pending = new CompletableFuture<>();
        reads.add(pending);
        main.post(() -> {
            if (closed || pending.isDone()) {
                pending.complete(null);
                return;
            }
            String url = "manjian-epub://" + session + path;
            channel.invokeMethod("readResource", Collections.singletonMap("url", url), new MethodChannel.Result() {
                @Override
                public void success(Object value) { pending.complete(Resource.from(value)); }

                @Override
                public void error(String code, String message, Object details) { pending.complete(null); }

                @Override
                public void notImplemented() { pending.complete(null); }
            });
        });
        try {
            return pending.get(60, TimeUnit.SECONDS);
        } catch (InterruptedException exception) {
            Thread.currentThread().interrupt();
            return null;
        } catch (ExecutionException | TimeoutException exception) {
            return null;
        } finally {
            pending.complete(null);
            reads.remove(pending);
            resourceSlots.release();
        }
    }

    @Override
    public void dispose() {
        if (closed) return;
        closed = true;
        ready = false;
        configuration = null;
        channel.setMethodCallHandler(null);
        for (CompletableFuture<Resource> read : reads) read.complete(null);
        for (PendingCommand command : commands.values()) {
            main.removeCallbacks(command.timeout);
            command.result.error("epub_closed", null, null);
        }
        commands.clear();
        WebView view = webView;
        webView = null;
        if (view != null) {
            container.removeView(view);
            view.stopLoading();
            view.destroy();
        }
    }

    private void fail(String message) {
        if (!closed) channel.invokeMethod("error", message);
    }

    private final class Client extends WebViewClient {
        @Override
        public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            Uri uri = request.getUrl();
            String path = uri.getEncodedPath();
            if ("data".equals(uri.getScheme()) || "about".equals(uri.getScheme())) return null;
            if (!permitted(uri) || !"GET".equals(request.getMethod()) || path == null
                    || (!path.startsWith("/reader/") && !path.startsWith("/book/"))) {
                return unavailable(403, "Forbidden");
            }
            Resource resource = loadResource(path);
            if (resource == null || closed) return unavailable(404, "Not Found");
            Map<String, String> headers = new HashMap<>();
            headers.put("Cache-Control", "no-store");
            headers.put("X-Content-Type-Options", "nosniff");
            headers.put("X-DNS-Prefetch-Control", "off");
            headers.put("Content-Type", resource.mimeType);
            if (path.startsWith("/book/")) {
                headers.put("Content-Security-Policy", "default-src 'none'; style-src 'self' 'unsafe-inline'; "
                        + "img-src 'self' data: blob:; font-src 'self' data:; base-uri 'none'; form-action 'none'");
            }
            return new WebResourceResponse(resource.mimeType, null, 200, "OK", headers,
                    new ByteArrayInputStream(resource.bytes));
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            String value = request.getUrl().toString();
            if (request.isForMainFrame()) return !value.equals(origin + READER_PATH);
            return !value.equals("about:blank") && !value.equals("about:srcdoc")
                    && !value.startsWith("blob:" + origin + "/");
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            if (request.isForMainFrame()) fail("EPUB 页面加载失败，请重试。");
        }

        @Override
        public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse response) {
            if (request.isForMainFrame()) fail("EPUB 页面资源不可用，请重试。");
        }

        @Override
        public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            fail("系统已回收阅读页面，请退出后重新打开；阅读进度已保留。");
            dispose();
            return true;
        }
    }

    private static WebResourceResponse unavailable(int status, String reason) {
        return new WebResourceResponse("text/plain", "UTF-8", status, reason,
                Collections.singletonMap("Cache-Control", "no-store"), new ByteArrayInputStream(new byte[0]));
    }

    private static final class Resource {
        final byte[] bytes;
        final String mimeType;

        Resource(byte[] bytes, String mimeType) {
            this.bytes = bytes;
            this.mimeType = mimeType;
        }

        static Resource from(Object value) {
            if (!(value instanceof Map)) return null;
            Object bytes = ((Map<?, ?>) value).get("bytes");
            Object mime = ((Map<?, ?>) value).get("mimeType");
            if (!(bytes instanceof byte[]) || ((byte[]) bytes).length > MAX_RESOURCE_BYTES
                    || !(mime instanceof String) || !((String) mime).matches("[a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+")) {
                return null;
            }
            return new Resource((byte[]) bytes, (String) mime);
        }
    }

    private static final class PendingCommand {
        final MethodChannel.Result result;
        final Runnable timeout;

        PendingCommand(MethodChannel.Result result, Runnable timeout) {
            this.result = result;
            this.timeout = timeout;
        }
    }

    static final class Factory extends PlatformViewFactory {
        private final BinaryMessenger messenger;

        Factory(BinaryMessenger messenger) {
            super(StandardMessageCodec.INSTANCE);
            this.messenger = messenger;
        }

        @Override
        public PlatformView create(Context context, int id, Object arguments) {
            return new AndroidEpubView(context, id, arguments, messenger);
        }
    }
}
