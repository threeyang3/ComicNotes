import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

final _registered = Expando<bool>();

/// Match a folded needle against individual original fields before counting
/// or paging results. No normalized copy is written into user or sync data.
void registerJapaneseSearch(Database database) {
  if (_registered[database] == true) return;
  database.createFunction(
    functionName: 'manjian_contains',
    argumentCount: const AllowedArgumentCount.any(),
    deterministic: true,
    function: (args) {
      final needle = args.first as String;
      for (var i = 1; i < args.length; i++) {
        final field = args[i];
        if (field is String &&
            field.isNotEmpty &&
            japaneseSearchKey(field).contains(needle)) {
          return 1;
        }
      }
      return 0;
    },
  );
  _registered[database] = true;
}
