import 'dart:ui' show Rect;

/// Background appearance is local to a series; it is never cover metadata.
enum SeriesBackgroundMode { automatic, image, gradient, blurredCover }

enum SeriesBackgroundFit { cover, contain }

/// The image remains uncropped on disk. Framing is applied only when painting.
class SeriesBackgroundSettings {
  const SeriesBackgroundSettings({
    this.fit = SeriesBackgroundFit.cover,
    double focalX = 0,
    double focalY = -.5,
    int zoomPercent = minZoomPercent,
    Rect? cropRect,
  }) : _focalX = focalX,
       _focalY = focalY,
       _zoomPercent = zoomPercent,
       _cropRect = cropRect;

  // Keep the framing of backgrounds saved before layout settings existed.
  static const legacy = SeriesBackgroundSettings(focalX: -.10, focalY: -.16);
  static const minZoomPercent = 100;
  static const maxZoomPercent = 130;

  final SeriesBackgroundFit fit;
  final double _focalX;
  final double _focalY;
  final int _zoomPercent;
  final Rect? _cropRect;

  double get focalX => _coordinate(_focalX, 0);
  double get focalY => _coordinate(_focalY, -.5);
  int get zoomPercent => _zoomPercent.clamp(minZoomPercent, maxZoomPercent);

  /// Selected source area in normalized coordinates.
  Rect? get cropRect {
    final rect = _cropRect;
    if (rect == null ||
        !rect.isFinite ||
        rect.left < 0 ||
        rect.top < 0 ||
        rect.right > 1 ||
        rect.bottom > 1 ||
        rect.width <= 1e-6 ||
        rect.height <= 1e-6) {
      return null;
    }
    return rect;
  }

  SeriesBackgroundSettings copyWith({
    SeriesBackgroundFit? fit,
    double? focalX,
    double? focalY,
    int? zoomPercent,
    Rect? cropRect,
    bool clearCrop = false,
  }) => SeriesBackgroundSettings(
    fit: fit ?? this.fit,
    focalX: focalX ?? this.focalX,
    focalY: focalY ?? this.focalY,
    zoomPercent: zoomPercent ?? this.zoomPercent,
    cropRect: clearCrop ? null : cropRect ?? this.cropRect,
  );

  Map<String, Object> toJson() => {
    'fit': fit.name,
    'focalX': focalX,
    'focalY': focalY,
    if (zoomPercent != minZoomPercent) 'zoomPercent': zoomPercent,
    if (cropRect case final rect?)
      'cropRect': {
        'left': rect.left,
        'top': rect.top,
        'right': rect.right,
        'bottom': rect.bottom,
      },
  };

  static SeriesBackgroundSettings fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      return const SeriesBackgroundSettings();
    }
    return SeriesBackgroundSettings(
      fit: value['fit'] == 'contain'
          ? SeriesBackgroundFit.contain
          : SeriesBackgroundFit.cover,
      focalX: value['focalX'] is num ? (value['focalX'] as num).toDouble() : 0,
      focalY: value['focalY'] is num
          ? (value['focalY'] as num).toDouble()
          : -.5,
      zoomPercent: value['zoomPercent'] is int
          ? value['zoomPercent'] as int
          : minZoomPercent,
      cropRect: _readCrop(value['cropRect']),
    );
  }

  static Rect? _readCrop(Object? value) => switch (value) {
    {
      'left': final num left,
      'top': final num top,
      'right': final num right,
      'bottom': final num bottom,
    } =>
      Rect.fromLTRB(
        left.toDouble(),
        top.toDouble(),
        right.toDouble(),
        bottom.toDouble(),
      ),
    _ => null,
  };

  static double _coordinate(double value, double fallback) =>
      value.isFinite ? value.clamp(-1.0, 1.0) : fallback;

  @override
  bool operator ==(Object other) =>
      other is SeriesBackgroundSettings &&
      other.fit == fit &&
      other.focalX == focalX &&
      other.focalY == focalY &&
      other.zoomPercent == zoomPercent &&
      other.cropRect == cropRect;

  @override
  int get hashCode => Object.hash(fit, focalX, focalY, zoomPercent, cropRect);
}

/// Public attribution only. Credentials, local paths and signed image queries
/// must not become part of a long-lived local setting or library backup.
class SeriesBackgroundSource {
  const SeriesBackgroundSource({
    required this.provider,
    required this.title,
    this.itemId,
    this.pageUri,
    this.imageUri,
  });

  final String provider;
  final String title;
  final String? itemId;
  final Uri? pageUri;
  final Uri? imageUri;

  bool get isValid =>
      _validText(provider, 64) &&
      _validText(title, 256) &&
      (itemId == null || _validText(itemId!, 128)) &&
      (pageUri == null || _publicUri(pageUri!)) &&
      (imageUri == null || _publicUri(imageUri!));

  Map<String, String> toJson() => {
    'provider': provider.trim(),
    'title': title.trim(),
    if (itemId != null) 'itemId': itemId!.trim(),
    if (pageUri != null) 'pageUri': pageUri.toString(),
    if (imageUri != null) 'imageUri': imageUri.toString(),
  };

  static SeriesBackgroundSource? fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value['provider'] is! String ||
        value['title'] is! String ||
        (value['itemId'] != null && value['itemId'] is! String)) {
      return null;
    }
    Uri? readUri(String key) {
      final text = value[key];
      if (text == null) return null;
      if (text is! String || text.length > 1024) {
        throw const FormatException('无效的图片来源地址'); // l10n-ignore
      }
      final uri = Uri.tryParse(text);
      if (uri == null || !_publicUri(uri)) {
        throw const FormatException('无效的图片来源地址'); // l10n-ignore
      }
      return uri;
    }

    try {
      final source = SeriesBackgroundSource(
        provider: (value['provider'] as String).trim(),
        title: (value['title'] as String).trim(),
        itemId: (value['itemId'] as String?)?.trim(),
        pageUri: readUri('pageUri'),
        imageUri: readUri('imageUri'),
      );
      return source.isValid ? source : null;
    } on FormatException {
      return null;
    }
  }

  static bool _validText(String value, int maximum) =>
      value.trim().isNotEmpty &&
      value.length <= maximum &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);

  static bool _publicUri(Uri uri) {
    final host = uri.host.toLowerCase();
    return uri.scheme == 'https' &&
        uri.toString().length <= 1024 &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        (!uri.hasPort || uri.port == 443) &&
        host.contains('.') &&
        RegExp(r'^[a-z0-9.-]+$').hasMatch(host) &&
        RegExp(r'[a-z]').hasMatch(host) &&
        !host.endsWith('.local') &&
        !host.endsWith('.localhost');
  }

  @override
  bool operator ==(Object other) =>
      other is SeriesBackgroundSource &&
      other.provider == provider &&
      other.title == title &&
      other.itemId == itemId &&
      other.pageUri == pageUri &&
      other.imageUri == imageUri;

  @override
  int get hashCode => Object.hash(provider, title, itemId, pageUri, imageUri);
}

class SeriesBackgroundSelection {
  const SeriesBackgroundSelection({
    this.mode = SeriesBackgroundMode.automatic,
    this.uri,
    this.settings = const SeriesBackgroundSettings(),
    this.source,
  });

  final SeriesBackgroundMode mode;
  final Uri? uri;
  final SeriesBackgroundSettings settings;
  final SeriesBackgroundSource? source;

  SeriesBackgroundSelection copyWith({
    SeriesBackgroundMode? mode,
    Uri? uri,
    SeriesBackgroundSettings? settings,
    SeriesBackgroundSource? source,
    bool clearSource = false,
    bool clearUri = false,
  }) => SeriesBackgroundSelection(
    mode: mode ?? this.mode,
    uri: clearUri ? null : (uri ?? this.uri),
    settings: settings ?? this.settings,
    source: clearSource ? null : (source ?? this.source),
  );

  @override
  bool operator ==(Object other) =>
      other is SeriesBackgroundSelection &&
      other.mode == mode &&
      other.uri == uri &&
      other.settings == settings &&
      other.source == source;

  @override
  int get hashCode => Object.hash(mode, uri, settings, source);
}

/// Shared, pure validation keeps backup and on-screen loading in agreement.
/// Only a UUID asset basename may leave this parser; no filesystem is read.
class SeriesBackgroundManifest {
  const SeriesBackgroundManifest({
    required this.mode,
    this.asset,
    this.settings = const SeriesBackgroundSettings(),
    this.source,
  });

  static const maxBytes = 4096;
  static final assetName = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.png$',
  );

  final SeriesBackgroundMode mode;
  final String? asset;
  final SeriesBackgroundSettings settings;
  final SeriesBackgroundSource? source;

  static SeriesBackgroundManifest? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final version = value['version'];
    final imageFreeMode = switch (value['mode']) {
      'gradient' => SeriesBackgroundMode.gradient,
      'blurredCover' => SeriesBackgroundMode.blurredCover,
      _ => null,
    };
    if (version == 2 && imageFreeMode != null) {
      if (value['asset'] != null) return null;
      return SeriesBackgroundManifest(mode: imageFreeMode);
    }
    if (version != 1 && !(version == 2 && value['mode'] == 'image')) {
      return null;
    }
    final name = value['asset'];
    if (name is! String || !assetName.hasMatch(name)) return null;
    return SeriesBackgroundManifest(
      mode: SeriesBackgroundMode.image,
      asset: name,
      settings: version == 1
          ? SeriesBackgroundSettings.legacy
          : SeriesBackgroundSettings.fromJson(value['settings']),
      source: version == 1
          ? null
          : SeriesBackgroundSource.fromJson(value['source']),
    );
  }

  Map<String, Object> toJson() => {
    'version': 2,
    'mode': mode.name,
    if (mode == SeriesBackgroundMode.image) ...{
      'asset': asset!,
      'settings': settings.toJson(),
      if (source != null) 'source': source!.toJson(),
    },
  };
}
