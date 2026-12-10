import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/foundation.dart';

import 'light_novel_models.dart';
import '../sync/reading_data_versions.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'light_novel_models.dart';

/// Local data for a bundled, optional module. Installing enables capabilities;
/// it does not download executable code. Disabling or uninstalling retains all
/// explicit book associations, edition descriptions, excerpts and notes.
class LightNovelStore extends ChangeNotifier {
  LightNovelStore({this.file, Object? json, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    Object? restored = json;
    try {
      if (json != null) {
        _state = _LightNovelSnapshot.fromJson(json);
      } else if (file?.existsSync() ?? false) {
        if (file!.lengthSync() > maximumFileBytes) {
          throw FormatException(tr('轻小说模块资料超过 16 MiB，未自动截断。'));
        }
        restored = jsonDecode(file!.readAsStringSync());
        _state = _LightNovelSnapshot.fromJson(restored);
      }
    } on FormatException catch (error) {
      _loadError = trf('轻小说模块资料无法读取：{message}', {'message': error.message});
    } on FileSystemException {
      _loadError = tr('轻小说模块资料无法读取，请检查文件和本机存储权限。');
    }
    _sync = ReadingDataVersions.bootstrap(_syncValues(_state.notes));
    if (_loadError == null &&
        restored is Map &&
        restored['readingSync'] != null) {
      try {
        final versions = ReadingDataVersions.fromLocalJson(
          restored['readingSync'],
          _syncValues(_state.notes),
        );
        for (final row in versions.versions) {
          validateSyncVersion(row);
        }
        _sync = versions;
      } on FormatException {
        _loadError = tr('轻小说同步修订无法读取，已保留原文件，请先恢复有效备份。');
      }
    }
  }

  static const fileName = 'light-novel.json';
  static const currentSchemaVersion = 1;
  static const currentModuleVersion = '1.0.0';
  static const maximumSeries = 4096;
  static const maximumEditions = 10000;
  static const maximumNotes = 10000;
  static const maximumFileBytes = 16 * 1024 * 1024;

  final File? file;
  final DateTime Function() _clock;
  _LightNovelSnapshot _state = const _LightNovelSnapshot();
  late ReadingDataVersions _sync;

  /// Only the UI view follows a catalog-proven alias. The stored note and its
  /// causal identity keep the original document/series/publication references.
  LightNovelTextNote Function(LightNovelTextNote note)? localNoteView;
  LightNovelTextNote _localView(LightNovelTextNote note) =>
      localNoteView?.call(note) ?? note;

  Object get syncVersionToken => _sync;
  Iterable<ReadingDataVersion> get syncVersions => _sync.versions;
  List<List<ReadingDataVersion>> get syncConflicts => _sync.conflicts;
  String? _loadError;
  bool _disposed = false;

  bool get installed => _state.installed;
  bool get enabled => _state.enabled;
  int get schemaVersion => currentSchemaVersion;
  String get moduleVersion => _state.moduleVersion;

  /// Invalid or newer data is never silently replaced by an empty snapshot.
  /// The owner can present this error and explicitly restore a valid backup.
  String? get loadError => _loadError;
  bool get canWrite => !_disposed && _loadError == null;

  Set<SeriesId> get seriesIds => Set.unmodifiable(_state.seriesIds);

  bool isLightNovelSeries(SeriesId id) => _state.seriesIds.contains(id);

  void install() => _commit(
    _state.copyWith(
      installed: true,
      enabled: true,
      moduleVersion: currentModuleVersion,
    ),
  );

  /// Re-enabling a removed bundled module restores its retained associations.
  void enable() => install();

  void disable() => _commit(_state.copyWith(enabled: false));

  void uninstall() =>
      _commit(_state.copyWith(installed: false, enabled: false));

  void classifySeries(SeriesId id, {bool lightNovel = true}) {
    _requireEnabled();
    lightNovelIdentifier(id.value, tr('系列 ID'));
    final next = {..._state.seriesIds};
    if (lightNovel) {
      next.add(id);
    } else {
      next.remove(id);
    }
    setSeriesIds(next);
  }

  /// Commits a complete selection once, so a failed save cannot partially
  /// classify a multi-series selection made in the module settings.
  void setSeriesIds(Iterable<SeriesId> ids) {
    _requireEnabled();
    final next = <SeriesId>{};
    for (final id in ids) {
      lightNovelIdentifier(id.value, tr('系列 ID'));
      next.add(id);
      if (next.length > maximumSeries) {
        throw FormatException(tr('轻小说系列数量超过 4096，未修改原有分类。'));
      }
    }
    _commit(_state.copyWith(seriesIds: Set.unmodifiable(next)));
  }

  LightNovelEdition? editionFor(DocumentId documentId) =>
      _state.editions[documentId];

  List<LightNovelEdition> editions({
    SeriesId? seriesId,
    PublicationId? publicationId,
  }) {
    final result =
        _state.editions.values
            .where(
              (edition) =>
                  (seriesId == null || edition.seriesId == seriesId) &&
                  (publicationId == null ||
                      edition.publicationId == publicationId),
            )
            .toList()
          ..sort((a, b) => a.documentId.value.compareTo(b.documentId.value));
    return List.unmodifiable(result);
  }

  void saveEdition(LightNovelEdition edition) {
    _requireEnabled();
    final safe = LightNovelEdition.fromJson(edition.toJson());
    final next = {..._state.editions, safe.documentId: safe};
    if (next.length > maximumEditions) {
      throw FormatException(tr('轻小说版本记录超过 10000，未移除已有版本。'));
    }
    _commit(_state.copyWith(editions: Map.unmodifiable(next)));
  }

  void removeEdition(DocumentId documentId) {
    _requireEnabled();
    final next = {..._state.editions}..remove(documentId);
    _commit(_state.copyWith(editions: Map.unmodifiable(next)));
  }

  LightNovelTextNote? noteFor(String id) {
    final note = _state.notes[id];
    return note == null ? null : _localView(note);
  }

  List<LightNovelTextNote> notes({
    SeriesId? seriesId,
    PublicationId? publicationId,
    DocumentId? documentId,
    String? fingerprint,
  }) {
    final result =
        _state.notes.values
            .map(_localView)
            .where(
              (note) =>
                  (seriesId == null || note.seriesId == seriesId) &&
                  (publicationId == null ||
                      note.publicationId == publicationId) &&
                  (documentId == null || note.documentId == documentId) &&
                  (fingerprint == null || note.fingerprint == fingerprint),
            )
            .toList()
          ..sort((a, b) {
            final byTime = b.updatedAt.compareTo(a.updatedAt);
            return byTime == 0 ? a.id.compareTo(b.id) : byTime;
          });
    return List.unmodifiable(result);
  }

  LightNovelTextNote addNote({
    required SeriesId seriesId,
    required PublicationId publicationId,
    required LightNovelTextAnchor anchor,
    required LightNovelNoteKind kind,
    String body = '',
    Iterable<String> tags = const [],
  }) {
    _requireEnabled();
    if (_state.notes.length >= maximumNotes) {
      throw FormatException(tr('文字笔记超过 10000，未移除已有笔记。'));
    }
    final now = _clock().toUtc();
    final safe = LightNovelTextNote.fromJson(
      LightNovelTextNote(
        id: generateUuidV4(),
        seriesId: seriesId,
        publicationId: publicationId,
        anchor: anchor,
        kind: kind,
        body: body,
        tags: tags,
        createdAt: now,
        updatedAt: now,
      ).toJson(),
    );
    if (safe.kind == LightNovelNoteKind.excerpt && safe.anchor.cfi == null) {
      throw FormatException(tr('新增摘录需要有效的 EPUB 文字位置，请重新选择正文。'));
    }
    _commit(
      _state.copyWith(
        notes: Map.unmodifiable({..._state.notes, safe.id: safe}),
      ),
    );
    return safe;
  }

  LightNovelTextNote updateNote(
    String id, {
    LightNovelTextAnchor? anchor,
    LightNovelNoteKind? kind,
    String? body,
    Iterable<String>? tags,
  }) {
    _requireEnabled();
    final previous = _state.notes[id];
    if (previous == null) throw StateError(tr('文字笔记已不存在，未创建同名记录。'));
    if (anchor != null &&
        !anchor.matches(previous.documentId, previous.fingerprint)) {
      final local = _localView(previous);
      if (!anchor.matches(local.documentId, local.fingerprint)) {
        throw FormatException(tr('不能把文字笔记移动到另一文档或文件版本。'));
      }
      // An editor receives the local view; normalize its proven document alias
      // back to the stored identity before making a new causal revision.
      anchor = anchor.copyWith(documentId: previous.documentId);
    }
    var now = _clock().toUtc();
    if (now.isBefore(previous.updatedAt)) now = previous.updatedAt;
    final safe = previous.copyWith(
      anchor: anchor,
      kind: kind,
      body: body,
      tags: tags,
      updatedAt: now,
    );
    // Existing href-only records remain editable: adding then removing a
    // comment changes note/excerpt presentation, not the historical anchor.
    // Only creation of a new excerpt requires a CFI above.
    _commit(
      _state.copyWith(notes: Map.unmodifiable({..._state.notes, id: safe})),
    );
    return _localView(safe);
  }

  void removeNote(String id) {
    _requireEnabled();
    final next = {..._state.notes}..remove(id);
    _commit(_state.copyWith(notes: Map.unmodifiable(next)));
  }

  Map<String, Object?> toJson() => {
    ..._state.toJson(),
    'readingSync': _sync.toLocalJson(_syncValues(_state.notes)),
  };

  static Iterable<ReadingDataValue> _syncValues(
    Map<String, LightNovelTextNote> notes,
  ) sync* {
    for (final note in notes.values) {
      yield (
        identity: ReadingDataIdentity(
          'text-note',
          note.documentId.value,
          note.fingerprint,
          note.id,
        ),
        value: note.toJson(),
      );
    }
  }

  static void validateSyncVersion(ReadingDataVersion row) {
    if (row.identity.kind != 'text-note') {
      throw const FormatException('Unexpected text note sync data');
    }
    if (row.deleted) return;
    final note = LightNovelTextNote.fromJson(row.value);
    if (note.id != row.identity.id ||
        note.documentId.value != row.identity.documentId ||
        note.fingerprint != row.identity.fingerprint ||
        readingDataCanonical(note.toJson()) != row.contentKey) {
      throw const FormatException('Text note sync identity mismatch');
    }
  }

  bool mergeSyncVersions(Iterable<ReadingDataVersion> incoming) =>
      prepareSyncVersions(incoming)();

  bool Function() prepareSyncVersions(Iterable<ReadingDataVersion> incoming) {
    _ensureWritable();
    final rows = incoming.toList();
    for (final row in rows) {
      validateSyncVersion(row);
    }
    return _prepareSync(
      _sync.capture(_syncValues(_state.notes), _clock()).merge(rows),
    );
  }

  void resolveSyncConflict(String identityKey, String selectedKey) =>
      _applySync(_sync.resolve(identityKey, selectedKey, _clock()));

  bool _applySync(ReadingDataVersions versions) => _prepareSync(versions)();

  bool Function() _prepareSync(ReadingDataVersions versions) {
    _ensureWritable();
    final previous = _sync;
    if (jsonEncode(versions.toJson()) == jsonEncode(previous.toJson())) {
      return () => false;
    }
    final notes = <String, LightNovelTextNote>{};
    for (final row in versions.selected) {
      if (row.deleted) continue;
      final note = LightNovelTextNote.fromJson(row.value);
      if (notes.containsKey(note.id)) {
        // Reusing a note ID for another file revision is never a relink.
        throw FormatException(tr('文字笔记 ID 与另一文档版本冲突，已保留原资料。'));
      }
      notes[note.id] = note;
    }
    if (notes.length > maximumNotes) {
      throw FormatException(tr('文字笔记超过本机上限，未删除已有笔记。'));
    }
    final next = _state.copyWith(notes: Map.unmodifiable(notes));
    final encoded = jsonEncode({
      ...next.toJson(),
      'readingSync': versions.toLocalJson(_syncValues(notes)),
    });
    if (utf8.encode(encoded).length > maximumFileBytes) {
      throw FormatException(tr('轻小说模块资料超过 16 MiB，未删除或截断已有内容。'));
    }
    return () {
      if (!identical(_sync, previous)) throw StateError(tr('文字笔记已更新，请重试同步。'));
      _commit(next, sync: versions);
      return true;
    };
  }

  /// Explicit restoration validates the complete snapshot before replacing
  /// anything. Unlike routine writes, it can replace a damaged local file.
  void replaceFromJson(Object? value) {
    _ensureAlive();
    final next = _LightNovelSnapshot.fromJson(value);
    final versions = value is Map && value['readingSync'] != null
        ? ReadingDataVersions.fromLocalJson(
            value['readingSync'],
            _syncValues(next.notes),
          )
        : ReadingDataVersions.bootstrap(_syncValues(next.notes));
    for (final row in versions.versions) {
      validateSyncVersion(row);
    }
    _commit(next, restoring: true, sync: versions.rotatedForRestore());
  }

  void _requireEnabled() {
    _ensureWritable();
    if (!enabled) throw StateError(tr('请先启用内置轻小说模块，再修改模块资料。'));
  }

  void _ensureAlive() {
    if (_disposed) throw StateError(tr('轻小说模块资料已关闭。'));
  }

  void _ensureWritable() {
    _ensureAlive();
    if (_loadError != null) {
      throw StateError(tr('现有轻小说资料未能读取；请先恢复有效备份，未覆盖原文件。'));
    }
  }

  void _commit(
    _LightNovelSnapshot next, {
    bool restoring = false,
    ReadingDataVersions? sync,
  }) {
    if (restoring) {
      _ensureAlive();
    } else {
      _ensureWritable();
    }
    final versions = sync ?? _sync.capture(_syncValues(next.notes), _clock());
    final encoded = jsonEncode({
      ...next.toJson(),
      'readingSync': versions.toLocalJson(_syncValues(next.notes)),
    });
    if (utf8.encode(encoded).length > maximumFileBytes) {
      throw FormatException(tr('轻小说模块资料超过 16 MiB，未删除或截断已有内容。'));
    }
    if (!restoring && encoded == jsonEncode(toJson())) return;
    final destination = file;
    if (destination != null) {
      destination.parent.createSync(recursive: true);
      final temporary = File('${destination.path}.${generateUuidV4()}.tmp');
      try {
        temporary.writeAsStringSync(encoded, flush: true);
        temporary.renameSync(destination.path);
      } finally {
        if (temporary.existsSync()) temporary.deleteSync();
      }
    }
    // Writes are synchronous and serialized on the owning isolate. Listeners
    // only observe committed state; failed writes never install a new snapshot.
    _state = next;
    _sync = versions;
    _loadError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _LightNovelSnapshot {
  const _LightNovelSnapshot({
    this.installed = false,
    this.enabled = false,
    this.moduleVersion = LightNovelStore.currentModuleVersion,
    this.seriesIds = const {},
    this.editions = const {},
    this.notes = const {},
  });

  final bool installed, enabled;
  final String moduleVersion;
  final Set<SeriesId> seriesIds;
  final Map<DocumentId, LightNovelEdition> editions;
  final Map<String, LightNovelTextNote> notes;

  factory _LightNovelSnapshot.fromJson(Object? value) {
    final json = lightNovelObject(value, tr('轻小说模块资料'));
    if (json['schemaVersion'] != LightNovelStore.currentSchemaVersion) {
      throw FormatException(tr('轻小说模块资料版本不受支持，请使用兼容版本或恢复备份。'));
    }
    final installed = json['installed'];
    final enabled = json['enabled'];
    if (installed is! bool || enabled is! bool || enabled && !installed) {
      throw FormatException(tr('轻小说模块的安装或启用状态无效。'));
    }
    final moduleVersion = lightNovelText(
      json['moduleVersion'],
      tr('轻小说模块版本'),
      maximum: 64,
    );
    if (!RegExp(
      r'^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$',
    ).hasMatch(moduleVersion)) {
      throw FormatException(tr('轻小说模块版本标识无效。'));
    }
    // Check aggregate growth while parsing records, instead of first building
    // an arbitrarily large set of otherwise individually valid text notes.
    var bytes = utf8
        .encode(
          jsonEncode({
            'schemaVersion': LightNovelStore.currentSchemaVersion,
            'moduleVersion': moduleVersion,
            'installed': installed,
            'enabled': enabled,
            'seriesIds': <Object?>[],
            'editions': <Object?>[],
            'notes': <Object?>[],
          }),
        )
        .length;
    void reserve(Object? row, {required bool afterPrevious}) {
      bytes += utf8.encode(jsonEncode(row)).length + (afterPrevious ? 1 : 0);
      if (bytes > LightNovelStore.maximumFileBytes) {
        throw FormatException(tr('轻小说模块资料超过 16 MiB，未自动截断。'));
      }
    }

    final series = _rows(
      json['seriesIds'],
      LightNovelStore.maximumSeries,
      tr('系列分类'),
    );
    final seriesIds = <SeriesId>{};
    for (final row in series) {
      final id = SeriesId(lightNovelIdentifier(row, tr('系列 ID')));
      reserve(id.value, afterPrevious: seriesIds.isNotEmpty);
      if (!seriesIds.add(id)) throw FormatException(tr('轻小说系列分类有重复 ID。'));
    }
    final editions = <DocumentId, LightNovelEdition>{};
    for (final row in _rows(
      json['editions'],
      LightNovelStore.maximumEditions,
      tr('版本资料'),
    )) {
      final edition = LightNovelEdition.fromJson(row);
      reserve(edition.toJson(), afterPrevious: editions.isNotEmpty);
      if (editions.containsKey(edition.documentId)) {
        throw FormatException(tr('同一文档有重复的轻小说版本记录，未按名称合并。'));
      }
      editions[edition.documentId] = edition;
    }
    final notes = <String, LightNovelTextNote>{};
    for (final row in _rows(
      json['notes'],
      LightNovelStore.maximumNotes,
      tr('文字笔记'),
    )) {
      final note = LightNovelTextNote.fromJson(row);
      reserve(note.toJson(), afterPrevious: notes.isNotEmpty);
      if (notes.containsKey(note.id)) {
        throw FormatException(tr('文字笔记有重复 ID，未覆盖任何记录。'));
      }
      notes[note.id] = note;
    }
    return _LightNovelSnapshot(
      installed: installed,
      enabled: enabled,
      moduleVersion: moduleVersion,
      seriesIds: Set.unmodifiable(seriesIds),
      editions: Map.unmodifiable(editions),
      notes: Map.unmodifiable(notes),
    );
  }

  _LightNovelSnapshot copyWith({
    bool? installed,
    bool? enabled,
    String? moduleVersion,
    Set<SeriesId>? seriesIds,
    Map<DocumentId, LightNovelEdition>? editions,
    Map<String, LightNovelTextNote>? notes,
  }) => _LightNovelSnapshot(
    installed: installed ?? this.installed,
    enabled: enabled ?? this.enabled,
    moduleVersion: moduleVersion ?? this.moduleVersion,
    seriesIds: seriesIds ?? this.seriesIds,
    editions: editions ?? this.editions,
    notes: notes ?? this.notes,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': LightNovelStore.currentSchemaVersion,
    'moduleVersion': moduleVersion,
    'installed': installed,
    'enabled': enabled,
    'seriesIds': (seriesIds.map((id) => id.value).toList()..sort()),
    'editions': [
      for (final id
          in (editions.keys.toList()
            ..sort((a, b) => a.value.compareTo(b.value))))
        editions[id]!.toJson(),
    ],
    'notes': [
      for (final id in (notes.keys.toList()..sort())) notes[id]!.toJson(),
    ],
  };
}

List<Object?> _rows(Object? value, int maximum, String field) {
  if (value is! List || value.length > maximum) {
    throw FormatException(
      trf('{field} 需要是最多 {maximum} 项的列表，未自动截断。', {
        'field': field,
        'maximum': maximum,
      }),
    );
  }
  return value;
}
