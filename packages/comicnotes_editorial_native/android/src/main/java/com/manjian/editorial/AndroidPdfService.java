package com.manjian.editorial;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.pdf.PdfRenderer;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.os.ProxyFileDescriptorCallback;
import android.os.storage.StorageManager;
import android.system.ErrnoException;
import android.system.OsConstants;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicLong;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Android's seekable PdfRenderer, with a separate lane for Dart range reads. */
final class AndroidPdfService {
    private static final int MAX_EDGE = 2048;
    private static final int MAX_PAGES = 1_000_000;
    private final Context context;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Map<String, OpenedPdf> documents = new HashMap<>(); // PDF worker only
    private final Map<String, PdfLane> lanes = new HashMap<>(); // main thread only
    private HandlerThread rangeThread; // PDF worker only, created on the first streamed PDF
    private volatile boolean closed;
    private volatile RangeRead pendingRead;

    AndroidPdfService(Context context, BinaryMessenger messenger) {
        this.context = context;
        channel = new MethodChannel(messenger, "comicnotes/pdf");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        if ("open".equals(call.method) || "openRemote".equals(call.method)) {
            // Generate the native handle on the main thread only after parsing succeeds.
            worker.execute(() -> open(call, result));
            return;
        }
        String handle = call.argument("handle");
        PdfLane lane = lanes.get(handle);
        switch (call.method) {
            case "render":
                if (lane == null) {
                    result.error("invalid_handle", "PDF 未打开。", null);
                    return;
                }
                Number index = call.argument("index");
                long generation = lane.generation.get();
                worker.execute(() -> {
                    if (closed || lane.generation.get() != generation) {
                        fail(result, "cancelled", "PDF 页面请求已取消。");
                        return;
                    }
                    try {
                        OpenedPdf document = documents.get(handle);
                        if (document == null || index == null || index.intValue() < 0
                                || index.intValue() >= document.renderer.getPageCount()) {
                            fail(result, "invalid_page", "PDF 页面不可用，请重新打开。");
                            return;
                        }
                        document.requireReadable();
                        byte[] bytes = render(document.renderer, index.intValue());
                        document.requireReadable();
                        main.post(() -> {
                            if (lane.generation.get() == generation) result.success(bytes);
                            else result.error("cancelled", "PDF 页面请求已取消。", null);
                        });
                    } catch (IOException | RuntimeException exception) {
                        main.post(() -> {
                            if (lane.generation.get() == generation) {
                                result.error("render_failed", "无法渲染 PDF 页面，请检查文件或网络后重新打开。", null);
                            } else {
                                result.error("cancelled", "PDF 页面请求已取消。", null);
                            }
                        });
                    }
                });
                return;
            case "cancelPending":
                if (lane != null) lane.cancel();
                result.success(null);
                return;
            case "close":
                if (lane != null) lane.cancel();
                lanes.remove(handle);
                worker.execute(() -> {
                    try {
                        OpenedPdf document = documents.remove(handle);
                        if (document != null) document.renderer.close();
                        main.post(() -> result.success(null));
                    } catch (RuntimeException exception) {
                        fail(result, "close_failed", "PDF 无法关闭。请重新打开阅读器。");
                    }
                });
                return;
            default:
                result.notImplemented();
        }
    }

    private void open(MethodCall call, MethodChannel.Result result) {
        boolean remote = "openRemote".equals(call.method);
        PdfRenderer renderer = null;
        ParcelFileDescriptor descriptor = null;
        PdfRangeSource ranges = null;
        try {
            if (closed) throw new IOException();
            if (remote) {
                String source = call.argument("source");
                Number size = call.argument("size");
                if (source == null || source.length() > 128 || size == null || size.longValue() <= 0) {
                    throw new IOException();
                }
                ranges = new PdfRangeSource(source, size.longValue());
                descriptor = openRemote(ranges);
            } else {
                String path = call.argument("path");
                if (path == null || !new File(path).isFile()) throw new IOException();
                descriptor = ParcelFileDescriptor.open(new File(path), ParcelFileDescriptor.MODE_READ_ONLY);
            }
            renderer = new PdfRenderer(descriptor);
            descriptor = null; // PdfRenderer took ownership.
            int pageCount = renderer.getPageCount();
            if (pageCount < 1 || pageCount > MAX_PAGES) throw new IOException();
            OpenedPdf document = new OpenedPdf(renderer, ranges);
            document.requireReadable();
            String handle = UUID.randomUUID().toString();
            PdfLane lane = new PdfLane(ranges);
            documents.put(handle, document);
            renderer = null;
            main.post(() -> {
                if (closed) return; // The queued service teardown releases this handle.
                lanes.put(handle, lane);
                Map<String, Object> metadata = new HashMap<>();
                metadata.put("handle", handle);
                metadata.put("pageCount", pageCount);
                result.success(metadata);
            });
        } catch (SecurityException exception) {
            fail(result, "locked_pdf", "无法读取 PDF，文件可能需要密码或访问权限。");
        } catch (IOException | RuntimeException exception) {
            fail(result, "invalid_pdf", remote
                    ? "无法读取远程 PDF，请检查文件或网络后重试。"
                    : "无法打开 PDF，文件可能已损坏或没有可阅读页面。");
        } finally {
            if (renderer != null) renderer.close();
            if (descriptor != null) {
                try { descriptor.close(); } catch (IOException ignored) { }
            }
        }
    }

    private byte[] render(PdfRenderer renderer, int index) throws IOException {
        try (PdfRenderer.Page page = renderer.openPage(index)) {
            int pageWidth = page.getWidth();
            int pageHeight = page.getHeight();
            if (pageWidth < 1 || pageHeight < 1) throw new IOException();
            double scale = (double) MAX_EDGE / Math.max(pageWidth, pageHeight);
            int width = Math.max(1, (int) Math.round(pageWidth * scale));
            int height = Math.max(1, (int) Math.round(pageHeight * scale));
            Bitmap image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
            try {
                image.eraseColor(Color.WHITE);
                Matrix transform = new Matrix();
                transform.setScale((float) width / pageWidth, (float) height / pageHeight);
                page.render(image, null, transform, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                if (!image.compress(Bitmap.CompressFormat.PNG, 100, bytes)) throw new IOException();
                return bytes.toByteArray();
            } finally {
                image.recycle();
            }
        }
    }

    private ParcelFileDescriptor openRemote(PdfRangeSource ranges) throws IOException {
        if (rangeThread == null) {
            rangeThread = new HandlerThread("manjian-pdf-ranges");
            rangeThread.start();
        }
        StorageManager storage = context.getSystemService(StorageManager.class);
        if (storage == null) throw new IOException();
        return storage.openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_ONLY,
                ranges, new Handler(rangeThread.getLooper()));
    }

    private byte[] readRange(PdfRangeSource ranges, long offset, int count) throws ErrnoException {
        RangeRead read = new RangeRead(ranges);
        CompletableFuture<byte[]> response = read.response;
        pendingRead = read;
        main.post(() -> {
            if (closed || ranges.cancelled || response.isDone()) {
                response.complete(null);
                return;
            }
            Map<String, Object> arguments = new HashMap<>();
            arguments.put("source", ranges.source);
            arguments.put("offset", offset);
            arguments.put("count", count);
            channel.invokeMethod("readRange", arguments, new MethodChannel.Result() {
                @Override
                public void success(Object value) {
                    response.complete(value instanceof byte[] ? (byte[]) value : null);
                }

                @Override
                public void error(String code, String message, Object details) { response.complete(null); }

                @Override
                public void notImplemented() { response.complete(null); }
            });
        });
        try {
            byte[] bytes = response.get(60, TimeUnit.SECONDS);
            if (bytes != null && bytes.length == count) return bytes;
        } catch (InterruptedException exception) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException | TimeoutException exception) {
            response.complete(null);
        } finally {
            pendingRead = null;
        }
        throw new ErrnoException("readRange", OsConstants.EIO);
    }

    private void fail(MethodChannel.Result result, String code, String message) {
        main.post(() -> result.error(code, message, null));
    }

    void close() {
        closed = true;
        channel.setMethodCallHandler(null);
        RangeRead read = pendingRead;
        if (read != null) read.response.complete(null);
        for (PdfLane lane : lanes.values()) lane.cancel();
        lanes.clear();
        worker.execute(() -> {
            for (OpenedPdf document : documents.values()) document.renderer.close();
            documents.clear();
            if (rangeThread != null) rangeThread.quitSafely();
        });
        worker.shutdown();
    }

    private final class PdfRangeSource extends ProxyFileDescriptorCallback {
        private final String source;
        private final long size;
        private volatile boolean failed;
        private volatile boolean cancelled;

        PdfRangeSource(String source, long size) {
            this.source = source;
            this.size = size;
        }

        @Override
        public long onGetSize() { return size; }

        @Override
        public int onRead(long offset, int requested, byte[] target) throws ErrnoException {
            if (closed || cancelled || failed || offset < 0 || requested < 0) {
                throw new ErrnoException("readRange", OsConstants.EIO);
            }
            if (offset >= size || requested == 0) return 0;
            int count = (int) Math.min(requested, size - offset);
            try {
                byte[] bytes = readRange(this, offset, count);
                System.arraycopy(bytes, 0, target, 0, count);
                return count;
            } catch (ErrnoException exception) {
                failed = true;
                throw exception;
            }
        }

        @Override
        public void onRelease() { }

        void cancel() {
            // PdfRenderer may hold a process-wide native lock while awaiting
            // this callback. Stop waiting without waiting for Dart's transport.
            cancelled = true;
            RangeRead read = pendingRead;
            if (read != null && read.source == this) read.response.complete(null);
        }
    }

    private static final class RangeRead {
        final PdfRangeSource source;
        final CompletableFuture<byte[]> response = new CompletableFuture<>();

        RangeRead(PdfRangeSource source) { this.source = source; }
    }

    private static final class PdfLane {
        final AtomicLong generation = new AtomicLong();
        final PdfRangeSource ranges;

        PdfLane(PdfRangeSource ranges) { this.ranges = ranges; }

        void cancel() {
            generation.incrementAndGet();
            if (ranges != null) ranges.cancel();
        }
    }

    private static final class OpenedPdf {
        final PdfRenderer renderer;
        final PdfRangeSource ranges;

        OpenedPdf(PdfRenderer renderer, PdfRangeSource ranges) {
            this.renderer = renderer;
            this.ranges = ranges;
        }

        void requireReadable() throws IOException {
            if (ranges != null && ranges.failed) throw new IOException();
        }
    }
}
