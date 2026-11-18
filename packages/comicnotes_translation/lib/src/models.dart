import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';

String translationDigest(String text) =>
    sha256.convert(utf8.encode(text)).toString();

/// Exact page content, existing page identity, source-space selection and OCR
/// settings form the key. The digest is computed from already-read page bytes.
final class TranslationOcrKey {
  TranslationOcrKey({
    required this.documentId,
    required this.pageId,
    required this.pageDigest,
    required this.region,
    required this.engineVersion,
    this.language = 'ja-JP',
    this.settingsVersion = 'vision-v1',
    this.coordinateVersion = 1,
  }) {
    if (documentId.value.isEmpty ||
        pageId.value.isEmpty ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(pageDigest) ||
        engineVersion.isEmpty ||
        language.isEmpty ||
        settingsVersion.isEmpty ||
        coordinateVersion != 1) {
      throw ArgumentError('Invalid translation page or OCR identity');
    }
  }

  final DocumentId documentId;
  final PageId pageId;
  final String pageDigest;
  final NormalizedRect region;
  final String engineVersion;
  final String language;
  final String settingsVersion;
  final int coordinateVersion;

  /// Human edits belong to the page; each block retains its own source box.
  /// They must remain discoverable after reopening a hand-drawn selection as a
  /// full page, so the selection belongs in the OCR key, not this scope.
  String get scopeKey => translationDigest(
    jsonEncode([documentId.value, pageId.value, pageDigest, coordinateVersion]),
  );

  String get cacheKey => translationDigest(
    jsonEncode([
      scopeKey,
      region.toJson(),
      'apple-vision',
      engineVersion,
      language,
      settingsVersion,
    ]),
  );
}

/// IDs derive from source coordinates, never from order or the OCR text. If a
/// later detection changes its box it receives a new ID; old edited blocks are
/// retained separately rather than being silently attached to different text.
String translationBlockId(NormalizedRect region) => translationDigest(
  jsonEncode([
    region.left.toStringAsFixed(6),
    region.top.toStringAsFixed(6),
    region.right.toStringAsFixed(6),
    region.bottom.toStringAsFixed(6),
  ]),
).substring(0, 24);

final class TranslationBlock {
  TranslationBlock({
    required this.id,
    required this.text,
    required this.region,
    this.confidence,
  }) {
    if (id.isEmpty ||
        id.length > 128 ||
        text.length > 8000 ||
        (confidence != null &&
            (!confidence!.isFinite || confidence! < 0 || confidence! > 1))) {
      throw ArgumentError('Invalid OCR block');
    }
  }

  final String id;
  final String text;
  final NormalizedRect region;
  final double? confidence;

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'region': region.toJson(),
    if (confidence != null) 'confidence': confidence,
  };

  factory TranslationBlock.fromJson(Map<String, Object?> value) =>
      TranslationBlock(
        id: value['id'] as String,
        text: value['text'] as String,
        region: NormalizedRect.fromJson(
          Map<String, Object?>.from(value['region'] as Map),
        ),
        confidence: (value['confidence'] as num?)?.toDouble(),
      );
}

final class TranslationEngine {
  const TranslationEngine({
    required this.id,
    required this.model,
    required this.promptVersion,
    this.targetLanguage = 'zh-Hans',
  });

  final String id;
  final String model;
  final String promptVersion;
  final String targetLanguage;

  String get cacheKey =>
      translationDigest(jsonEncode([id, model, promptVersion, targetLanguage]));
}

final class MachineTranslation {
  const MachineTranslation({
    required this.text,
    required this.sourceDigest,
    required this.engineKey,
  });

  final String text;
  final String sourceDigest;
  final String engineKey;
}

final class TranslationEntry {
  const TranslationEntry({
    required this.block,
    this.sourceCorrection,
    this.sourceRevision = 0,
    this.machineTranslation,
    this.translationCorrection,
    this.correctionSourceDigest,
    this.retainedCorrection = false,
    this.historicalResult = false,
  });

  final TranslationBlock block;
  final String? sourceCorrection;
  final int sourceRevision;
  final MachineTranslation? machineTranslation;
  final String? translationCorrection;
  final String? correctionSourceDigest;

  /// An edited block from an earlier detection remains visible if a fresh OCR
  /// run does not detect its exact box. It must not be silently discarded.
  final bool retainedCorrection;

  /// Read-only fallback from an older OCR/provider configuration. This result
  /// may be copied or located, but cannot stand in for a current cache hit.
  final bool historicalResult;

  String get effectiveSource => sourceCorrection ?? block.text;
  String get sourceDigest => translationDigest(effectiveSource);
  String? get effectiveTranslation =>
      translationCorrection ?? machineTranslation?.text;
  bool get translationIsStale =>
      effectiveTranslation != null &&
      (translationCorrection != null
          ? correctionSourceDigest != sourceDigest
          : machineTranslation!.sourceDigest != sourceDigest);
  bool get machineTranslationIsCurrent =>
      !historicalResult &&
      machineTranslation != null &&
      machineTranslation!.sourceDigest == sourceDigest;
  bool get hasHumanEdits =>
      sourceCorrection != null || translationCorrection != null;
}
