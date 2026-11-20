package com.manjian.editorial;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.ImageDecoder;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.media.ExifInterface;
import android.os.Build;
import android.util.Size;

import com.google.android.gms.tasks.Tasks;
import com.google.mlkit.vision.common.InputImage;
import com.google.mlkit.vision.text.Text;
import com.google.mlkit.vision.text.TextRecognition;
import com.google.mlkit.vision.text.TextRecognizer;
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions;
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

final class AndroidTextRecognition {
    private static final String ENGINE = "ml-kit-text-recognition";
    // Keep persisted OCR keys stable until the model or geometry contract changes.
    private static final int REVISION = 1;
    private static final int CONFIGURATION = 2;
    private static final int MAX_INPUT_BYTES = 32 * 1024 * 1024;
    private static final int MAX_OUTPUT_LINES = 4096;
    private static final int MAX_PAGE_EDGE = 2400;
    private static final int MAX_REGION_EDGE = 3072;
    private static final List<String> LANGUAGES = Arrays.asList("ja-JP", "zh-Hant", "zh-Hans");

    private AndroidTextRecognition() { }

    static Map<String, Object> capabilities() {
        Map<String, Object> data = new HashMap<>();
        data.put("version", 1);
        data.put("engine", ENGINE);
        data.put("available", true);
        data.put("onDevice", true);
        data.put("revision", REVISION);
        data.put("configurationVersion", CONFIGURATION);
        data.put("maximumInputBytes", MAX_INPUT_BYTES);
        data.put("maximumEdge", MAX_PAGE_EDGE);
        data.put("maximumRegionEdge", MAX_REGION_EDGE);
        data.put("languages", LANGUAGES);
        data.put("cbzCopy", false);
        data.put("pdfCopy", false);
        data.put("epubCopy", false);
        return data;
    }

    static Map<String, Object> recognize(byte[] bytes, String language, int turns, List<Number> region,
            AndroidEditorialService.Request request) throws Exception {
        if (bytes == null || bytes.length == 0 || bytes.length > MAX_INPUT_BYTES || turns < 0 || turns > 3) {
            throw new IllegalArgumentException("OCR 图片超过 32 MiB，或旋转参数无效。");
        }
        if (!LANGUAGES.contains(language)) {
            throw new IllegalArgumentException("请选择列表中的日文、繁体中文或简体中文。");
        }
        double[] normalized = validateRegion(region);
        Bitmap upright = readUpright(bytes, turns, normalized);
        Bitmap displayed = upright;
        Bitmap cropped = null;
        try {
            request.check();
            if (turns != 0) {
                Matrix matrix = new Matrix();
                matrix.setRotate(turns * 90);
                displayed = Bitmap.createBitmap(upright, 0, 0, upright.getWidth(), upright.getHeight(), matrix, false);
                if (displayed != upright) upright.recycle();
            }
            int width = displayed.getWidth(), height = displayed.getHeight();
            Rect crop = new Rect((int) Math.floor(normalized[0] * width),
                    (int) Math.floor(normalized[1] * height),
                    Math.min(width, (int) Math.ceil((normalized[0] + normalized[2]) * width)),
                    Math.min(height, (int) Math.ceil((normalized[1] + normalized[3]) * height)));
            if (crop.width() < 2 || crop.height() < 2) throw new IllegalArgumentException("选区太小，请重新选择。");
            cropped = Bitmap.createBitmap(displayed, crop.left, crop.top, crop.width(), crop.height());
            if (cropped != displayed) displayed.recycle();
            request.check();
            Text recognition;
            TextRecognizer recognizer = "ja-JP".equals(language)
                    ? TextRecognition.getClient(new JapaneseTextRecognizerOptions.Builder().build())
                    : TextRecognition.getClient(new ChineseTextRecognizerOptions.Builder().build());
            try {
                recognition = Tasks.await(recognizer.process(InputImage.fromBitmap(cropped, 0)));
            } finally {
                recognizer.close();
            }
            request.check();
            Map<String, Object> data = new HashMap<>();
            data.put("version", 1);
            data.put("engine", ENGINE);
            data.put("requestId", request.id);
            data.put("revision", REVISION);
            data.put("configurationVersion", CONFIGURATION);
            data.put("languages", Collections.singletonList(language));
            data.put("coordinateSpace", "normalized-top-left-displayed-page");
            data.put("quarterTurns", turns);
            data.put("pixelWidth", width);
            data.put("pixelHeight", height);
            data.put("region", fullPageBox(crop, width, height));
            data.put("lines", lines(recognition, crop, width, height));
            return data;
        } finally {
            if (cropped != null && cropped != displayed) cropped.recycle();
            if (!displayed.isRecycled()) displayed.recycle();
        }
    }

    private static double[] validateRegion(List<Number> region) {
        if (region == null || region.size() != 4) throw new IllegalArgumentException("文字识别选区无效。");
        double[] rect = new double[4];
        for (int index = 0; index < 4; index++) {
            rect[index] = region.get(index).doubleValue();
            if (!Double.isFinite(rect[index])) throw new IllegalArgumentException("文字识别选区无效。");
        }
        if (rect[0] < 0 || rect[1] < 0 || rect[2] <= 0 || rect[3] <= 0
                || rect[0] + rect[2] > 1.000001 || rect[1] + rect[3] > 1.000001) {
            throw new IllegalArgumentException("文字识别选区超出页面。");
        }
        return rect;
    }

    private static Bitmap readUpright(byte[] bytes, int turns, double[] region) throws IOException {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes)), (decoder, info, source) -> {
                Size imageSize = info.getSize();
                int width = imageSize.getWidth(), height = imageSize.getHeight();
                checkDimensions(width, height);
                int edge = targetEdge(width, height, turns, region);
                double scale = Math.min(1.0, (double) edge / Math.max(width, height));
                decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
                decoder.setTargetSize(Math.max(1, (int) (width * scale)), Math.max(1, (int) (height * scale)));
            });
        }

        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        int width = options.outWidth, height = options.outHeight;
        checkDimensions(width, height);
        int orientation = ExifInterface.ORIENTATION_NORMAL;
        try {
            ExifInterface exif = new ExifInterface(new ByteArrayInputStream(bytes));
            orientation = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL);
        } catch (IOException ignored) {
            // Formats without EXIF are already upright.
        }
        boolean swapsAxes = orientation >= ExifInterface.ORIENTATION_TRANSPOSE
                && orientation <= ExifInterface.ORIENTATION_ROTATE_270;
        int edge = targetEdge(swapsAxes ? height : width, swapsAxes ? width : height, turns, region);
        options.inSampleSize = 1;
        while ((Math.max(width, height) + options.inSampleSize - 1) / options.inSampleSize > edge) {
            options.inSampleSize *= 2;
        }
        options.inJustDecodeBounds = false;
        Bitmap bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        if (bitmap == null) throw new IOException();
        Matrix transform = exifTransform(orientation);
        if (transform.isIdentity()) return bitmap;
        try {
            Bitmap upright = Bitmap.createBitmap(bitmap, 0, 0, bitmap.getWidth(), bitmap.getHeight(), transform, false);
            if (upright != bitmap) bitmap.recycle();
            return upright;
        } catch (RuntimeException exception) {
            bitmap.recycle();
            throw exception;
        }
    }

    private static void checkDimensions(int width, int height) {
        if (width <= 0 || height <= 0 || width > 65536 || height > 65536
                || (long) width * height > 64L * 1024 * 1024) {
            throw new IllegalArgumentException("图片不可识别或原始像素超过识别上限。");
        }
    }

    private static int targetEdge(int width, int height, int turns, double[] region) {
        int displayedWidth = turns % 2 == 0 ? width : height;
        int displayedHeight = turns % 2 == 0 ? height : width;
        double fraction = Math.max(region[2] * displayedWidth, region[3] * displayedHeight) / Math.max(width, height);
        return Math.min(MAX_REGION_EDGE, (int) Math.ceil(MAX_PAGE_EDGE / Math.max(fraction, 0.001)));
    }

    private static Matrix exifTransform(int orientation) {
        Matrix matrix = new Matrix();
        switch (orientation) {
            case ExifInterface.ORIENTATION_FLIP_HORIZONTAL: matrix.setScale(-1, 1); break;
            case ExifInterface.ORIENTATION_ROTATE_180: matrix.setRotate(180); break;
            case ExifInterface.ORIENTATION_FLIP_VERTICAL: matrix.setScale(1, -1); break;
            case ExifInterface.ORIENTATION_TRANSPOSE: matrix.setRotate(90); matrix.postScale(-1, 1); break;
            case ExifInterface.ORIENTATION_ROTATE_90: matrix.setRotate(90); break;
            case ExifInterface.ORIENTATION_TRANSVERSE: matrix.setRotate(270); matrix.postScale(-1, 1); break;
            case ExifInterface.ORIENTATION_ROTATE_270: matrix.setRotate(270); break;
            default: break;
        }
        return matrix;
    }

    private static List<Map<String, Object>> lines(Text recognition, Rect crop, int width, int height) {
        List<Map<String, Object>> rows = new ArrayList<>();
        for (Text.TextBlock block : recognition.getTextBlocks()) {
            for (Text.Line line : block.getLines()) {
                Rect bounds = line.getBoundingBox();
                String text = line.getText();
                if (bounds == null || text.trim().isEmpty()) continue;
                Rect box = new Rect(bounds);
                box.offset(crop.left, crop.top);
                if (!box.intersect(crop) || box.isEmpty()) continue;
                Map<String, Object> row = new HashMap<>();
                row.put("text", text.substring(0, Math.min(text.length(), 4096)));
                float confidence = line.getConfidence();
                row.put("confidence", Float.isFinite(confidence) ? Math.max(0.0, Math.min(1.0, confidence)) : 0.0);
                row.put("box", fullPageBox(box, width, height));
                rows.add(row);
                if (rows.size() == MAX_OUTPUT_LINES) return rows;
            }
        }
        return rows;
    }

    private static List<Double> fullPageBox(Rect rect, int width, int height) {
        return Arrays.asList((double) rect.left / width, (double) rect.top / height,
                (double) rect.width() / width, (double) rect.height() / height);
    }
}
