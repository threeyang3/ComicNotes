import 'dart:convert';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import '../discovery/bangumi_account.dart';
import 'personal_review.dart';

/// Fetches an observation, never writes or publishes the local opinion. The
/// caller supplies the confirmed subject association, not a title match.
Future<ReviewSourceSnapshot?> loadBangumiPersonalReview({
  required BangumiAccount account,
  required int subjectId,
  required bool Function() isCurrent,
}) async {
  final profile = account.profile;
  if (profile == null) {
    throw FormatException(tr('请先在设置中连接你的 Bangumi 账号。'));
  }
  if (subjectId <= 0) throw FormatException(tr('请先关联正确的 Bangumi 条目。'));
  BangumiCollection? collection;
  try {
    collection = await account.collection(subjectId, refresh: true);
  } on BangumiAccountException catch (error) {
    throw FormatException(error.message);
  }
  if (!identical(account.profile, profile) || !isCurrent()) {
    throw FormatException(tr('账号或作品关联已变化，请重新读取评价。'));
  }
  if (collection == null) return null;
  final fields = {
    'hasRating': collection.hasRating,
    'rating': collection.rating,
    'hasComment': collection.hasComment,
    'comment': collection.comment,
  };
  return ReviewSourceSnapshot(
    source: ReviewSourceIdentity(
      provider: ReviewSourceProvider.bangumi,
      accountScope: profile.id.toString(),
      entityType: 'subject',
      entityId: subjectId.toString(),
    ),
    // The collection API has no review revision. A content digest distinguishes
    // absent fields from explicit clearing without inventing a remote date.
    sourceRevision: sha256.convert(utf8.encode(jsonEncode(fields))).toString(),
    acquiredAt: DateTime.now().toUtc(),
    hasRating: collection.hasRating,
    rating: collection.rating?.toDouble(),
    hasComment: collection.hasComment,
    comment: collection.comment,
  );
}
