final _timestamp = RegExp(
  r'^([+-]?\d{4,6}-(?:0[1-9]|1[0-2])-(\d{2}))T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d'
  r'(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):?[0-5]\d)$',
);

DateTime readSyncTimestamp(Object? value) {
  if (value is String) {
    final match = _timestamp.firstMatch(value);
    if (match != null) {
      // DateTime.tryParse normalizes out-of-range calendar days.
      final day = DateTime.tryParse('${match[1]}T00:00:00Z');
      final time = DateTime.tryParse(value);
      if (day?.day == int.parse(match[2]!) && time != null) return time;
    }
  }
  throw const FormatException('Invalid sync timestamp');
}
