package com.manjian.editorial;

import io.flutter.embedding.engine.plugins.FlutterPlugin;

/** Services are registered up front and open files, models or views only on demand. */
public final class ComicNotesEditorialPlugin implements FlutterPlugin {
    private AndroidPdfService pdf;
    private AndroidEditorialService editorial;
    private AndroidNativeTranslation translation;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        pdf = new AndroidPdfService(binding.getApplicationContext(), binding.getBinaryMessenger());
        editorial = new AndroidEditorialService(binding.getApplicationContext(), binding.getBinaryMessenger());
        translation = new AndroidNativeTranslation(binding.getBinaryMessenger());
        binding.getPlatformViewRegistry().registerViewFactory(
                "comicnotes/epub-view", new AndroidEpubView.Factory(binding.getBinaryMessenger()));
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        pdf.close();
        editorial.close();
        translation.close();
    }
}
