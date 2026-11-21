package com.manjian.editorial;

import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.mlkit.common.model.DownloadConditions;
import com.google.mlkit.common.model.RemoteModelManager;
import com.google.mlkit.nl.translate.TranslateLanguage;
import com.google.mlkit.nl.translate.TranslateRemoteModel;
import com.google.mlkit.nl.translate.Translation;
import com.google.mlkit.nl.translate.Translator;
import com.google.mlkit.nl.translate.TranslatorOptions;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;

/** Shares the reader's versioned native translation protocol with the Apple hosts. */
final class AndroidNativeTranslation {
    private static final String SOURCE = "ja";
    private static final String TARGET = "zh-Hans";
    private static final int MAX_TEXT = 32_768;
    private final MethodChannel channel;
    private Request active;
    private boolean closed;

    AndroidNativeTranslation(BinaryMessenger messenger) {
        channel = new MethodChannel(messenger, "comicnotes/translation");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        if (call.method.equals("cancel")) {
            if (active != null && active.id.equals(call.argument("requestId"))) {
                fail(active, "cancelled", "本机翻译已取消。");
            }
            result.success(null);
            return;
        }
        if (!call.method.equals("availability") && !call.method.equals("prepare")
                && !call.method.equals("translate")) {
            result.notImplemented();
            return;
        }
        if (!(call.arguments instanceof Map<?, ?> args)
                || !(args.get("sourceLanguage") instanceof String source)
                || !(args.get("targetLanguage") instanceof String target)) {
            result.error("invalid_arguments", "翻译语言无效。", null);
            return;
        }
        if (!SOURCE.equals(source) || !TARGET.equals(target)) {
            if (call.method.equals("availability")) {
                result.success(availability(source, target, "unsupported", "本机翻译目前支持日语到简体中文。"));
            } else {
                result.error("unsupported", "本机翻译目前支持日语到简体中文。", null);
            }
            return;
        }
        if (call.method.equals("availability")) {
            installed().addOnCompleteListener(task -> {
                if (closed) {
                    result.error("cancelled", "本机翻译已关闭。", null);
                } else if (!task.isSuccessful()) {
                    result.error("availability", "无法检查本机翻译语言包。", null);
                } else {
                    boolean ready = Boolean.TRUE.equals(task.getResult());
                    result.success(availability(source, target, ready ? "installed" : "supported",
                            ready ? "由 Google 提供本机翻译。" : "请先通过 Wi-Fi 下载 Google 本机翻译语言包。"));
                }
            });
            return;
        }
        if (active != null) {
            result.error("busy", "请等待当前本机翻译完成。", null);
            return;
        }
        if (!(args.get("requestId") instanceof String id) || !validId(id)) {
            result.error("invalid_arguments", "翻译请求标识无效。", null);
            return;
        }
        boolean prepare = call.method.equals("prepare");
        List<Item> items = prepare ? Collections.emptyList() : parseItems(args.get("items"));
        if (items == null) {
            result.error("invalid_arguments", "翻译文字或条目数量超出限制。", null);
            return;
        }
        Request request = new Request(id, result, items);
        active = request;
        try {
            if (prepare) prepare(request);
            else installed().addOnCompleteListener(task -> startTranslation(request, task));
        } catch (RuntimeException error) {
            fail(request, "unavailable", "本机翻译暂不可用。");
        }
    }

    private static Task<Boolean> installed() {
        RemoteModelManager manager = RemoteModelManager.getInstance();
        return manager.isModelDownloaded(new TranslateRemoteModel.Builder(TranslateLanguage.JAPANESE).build())
                .onSuccessTask(sourceReady -> sourceReady
                        ? manager.isModelDownloaded(new TranslateRemoteModel.Builder(TranslateLanguage.CHINESE).build())
                        : Tasks.forResult(false));
    }

    private static Translator openTranslator() {
        return Translation.getClient(new TranslatorOptions.Builder()
                .setSourceLanguage(TranslateLanguage.JAPANESE)
                .setTargetLanguage(TranslateLanguage.CHINESE)
                .build());
    }

    private void prepare(Request request) {
        request.translator = openTranslator();
        request.translator.downloadModelIfNeeded(new DownloadConditions.Builder().requireWifi().build())
                .addOnCompleteListener(task -> {
                    if (task.isSuccessful()) finish(request);
                    else fail(request, "download_failed", "语言包未能下载。请检查 Wi-Fi 和设备空间后重试。");
                });
    }

    private void startTranslation(Request request, Task<Boolean> task) {
        if (active != request) return;
        if (!task.isSuccessful() || !Boolean.TRUE.equals(task.getResult())) {
            fail(request, "resources_not_ready", "请先准备本机翻译语言包。");
            return;
        }
        try {
            request.translator = openTranslator();
            translateNext(request);
        } catch (RuntimeException error) {
            fail(request, "unavailable", "本机翻译暂不可用。");
        }
    }

    private void translateNext(Request request) {
        if (active != request) return;
        if (request.translations.size() == request.items.size()) {
            finish(request);
            return;
        }
        Item item = request.items.get(request.translations.size());
        request.translator.translate(item.text).addOnCompleteListener(task -> {
            if (active != request) return;
            String text = task.isSuccessful() ? task.getResult() : null;
            if (text == null || text.trim().isEmpty() || text.length() > MAX_TEXT
                    || request.outputLength + text.length() > MAX_TEXT * 4) {
                fail(request, "translation_failed", "本机翻译未能返回完整译文。");
                return;
            }
            Map<String, String> row = new HashMap<>();
            row.put("id", item.id);
            row.put("text", text);
            request.translations.add(row);
            request.outputLength += text.length();
            translateNext(request);
        });
    }

    private void finish(Request request) {
        if (clear(request)) {
            Map<String, Object> response = envelope(SOURCE, TARGET);
            response.put("requestId", request.id);
            response.put("items", request.translations);
            request.result.success(response);
        }
    }

    private void fail(Request request, String code, String message) {
        if (clear(request)) request.result.error(code, message, null);
    }

    private boolean clear(Request request) {
        if (active != request) return false;
        active = null;
        if (request.translator != null) request.translator.close();
        return true;
    }

    void close() {
        closed = true;
        channel.setMethodCallHandler(null);
        if (active != null) fail(active, "cancelled", "本机翻译已关闭。");
    }

    private static Map<String, Object> availability(String source, String target, String status, String message) {
        Map<String, Object> response = envelope(source, target);
        response.put("status", status);
        response.put("message", message);
        return response;
    }

    private static Map<String, Object> envelope(String source, String target) {
        Map<String, Object> response = new HashMap<>();
        response.put("version", 1);
        response.put("engine", "ml-kit-translation");
        response.put("sourceLanguage", source);
        response.put("targetLanguage", target);
        return response;
    }

    private static List<Item> parseItems(Object value) {
        if (!(value instanceof List<?> raw) || raw.isEmpty() || raw.size() > 128) return null;
        List<Item> items = new ArrayList<>(raw.size());
        var ids = new HashSet<String>();
        int length = 0;
        for (Object entry : raw) {
            if (!(entry instanceof Map<?, ?> row)
                    || !(row.get("id") instanceof String id) || !validId(id) || !ids.add(id)
                    || !(row.get("text") instanceof String text)
                    || text.trim().isEmpty() || text.length() > 8192) return null;
            length += text.length();
            if (length > MAX_TEXT) return null;
            items.add(new Item(id, text));
        }
        return items;
    }

    private static boolean validId(String id) {
        return !id.isEmpty() && id.length() <= 128 && id.indexOf(0) < 0;
    }

    private static final class Item {
        final String id;
        final String text;

        Item(String id, String text) {
            this.id = id;
            this.text = text;
        }
    }

    private static final class Request {
        final String id;
        final MethodChannel.Result result;
        final List<Item> items;
        final List<Map<String, String>> translations = new ArrayList<>();
        int outputLength;
        Translator translator;

        Request(String id, MethodChannel.Result result, List<Item> items) {
            this.id = id;
            this.result = result;
            this.items = items;
        }
    }
}
