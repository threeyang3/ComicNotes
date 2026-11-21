package com.manjian.editorial;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.AtomicFile;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

final class AndroidEditorialService {
    private final Context context;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private Request active;
    private boolean closed;

    AndroidEditorialService(Context context, BinaryMessenger messenger) {
        this.context = context;
        channel = new MethodChannel(messenger, "comicnotes/editorial");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "capabilities":
                result.success(AndroidTextRecognition.capabilities());
                return;
            case "installationId":
                String namespace = call.argument("namespace");
                worker.execute(() -> {
                    try {
                        reply(result, installationId(namespace));
                    } catch (IOException exception) {
                        fail(result, "installation_id", "无法保存本机编辑身份，请检查设备存储后重试。");
                    }
                });
                return;
            case "cancel":
                if (active != null && active.id.equals(call.argument("requestId"))) active.cancelled = true;
                result.success(null);
                return;
            case "recognize":
            case "fileDigest":
                start(call, result);
                return;
            default:
                result.notImplemented();
        }
    }

    private void start(MethodCall call, MethodChannel.Result result) {
        if (active != null) {
            result.error("busy", "请先完成或取消当前识别。", null);
            return;
        }
        String id = call.argument("requestId");
        if (id == null || id.isEmpty() || id.length() > 128) {
            result.error("invalid_request", "识别请求标识无效。", null);
            return;
        }
        Request request = active = new Request(id);
        worker.execute(() -> {
            Object value = null;
            String message = null;
            try {
                request.check();
                if ("recognize".equals(call.method)) {
                    Number turns = call.argument("quarterTurns");
                    value = AndroidTextRecognition.recognize(call.argument("bytes"), call.argument("language"),
                            turns == null ? -1 : turns.intValue(), call.argument("region"), request);
                } else {
                    value = fileDigest(call.argument("path"), request);
                }
            } catch (IllegalArgumentException exception) {
                message = exception.getMessage();
            } catch (Exception exception) {
                message = "recognize".equals(call.method)
                        ? "本机文字识别失败，请检查图片后重试。"
                        : "无法读取文件摘要，请检查文件权限。";
            }
            Object output = value;
            String error = message;
            main.post(() -> {
                if (active == request) active = null;
                if (closed) return;
                if (request.cancelled) result.error("cancelled", "当前操作已取消。", null);
                else if (error != null) result.error("editorial_failed", error, null);
                else result.success(output);
            });
        });
    }

    private synchronized String installationId(String namespace) throws IOException {
        if (namespace == null || namespace.length() > 4096 || namespace.indexOf(0) >= 0) {
            throw new IOException();
        }
        MessageDigest digest = sha256();
        String suffix = hex(digest.digest(namespace.getBytes(StandardCharsets.UTF_8)));
        AtomicFile file = new AtomicFile(new File(context.getNoBackupFilesDir(), "editorial-v1-" + suffix));
        try {
            String existing = new String(file.readFully(), StandardCharsets.UTF_8);
            if (!existing.isEmpty() && existing.length() <= 128) return existing;
        } catch (FileNotFoundException ignored) { }
        String id = UUID.randomUUID().toString();
        FileOutputStream output = file.startWrite();
        try {
            output.write(id.getBytes(StandardCharsets.UTF_8));
            file.finishWrite(output);
        } catch (IOException exception) {
            file.failWrite(output);
            throw exception;
        }
        return id;
    }

    private String fileDigest(String path, Request request) throws IOException {
        if (path == null || !path.startsWith("/")) throw new IOException();
        MessageDigest digest = sha256();
        byte[] block = new byte[256 * 1024];
        try (FileInputStream input = new FileInputStream(path)) {
            int read;
            while ((read = input.read(block)) != -1) {
                request.check();
                digest.update(block, 0, read);
            }
        }
        return hex(digest.digest());
    }

    private static MessageDigest sha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException(exception);
        }
    }

    private static String hex(byte[] bytes) {
        StringBuilder text = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) {
            text.append(Character.forDigit((value >>> 4) & 15, 16));
            text.append(Character.forDigit(value & 15, 16));
        }
        return text.toString();
    }

    private void reply(MethodChannel.Result result, Object value) {
        main.post(() -> { if (!closed) result.success(value); });
    }

    private void fail(MethodChannel.Result result, String code, String message) {
        main.post(() -> { if (!closed) result.error(code, message, null); });
    }

    void close() {
        closed = true;
        if (active != null) active.cancelled = true;
        channel.setMethodCallHandler(null);
        worker.shutdown();
    }

    static final class Request {
        final String id;
        volatile boolean cancelled;

        Request(String id) { this.id = id; }

        void check() throws IOException {
            if (cancelled) throw new IOException("Cancelled");
        }
    }
}
