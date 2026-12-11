/// Persistence of review state and of the recent-reviews list.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ygg_core/model.dart';

import 'review_spec.dart';

/// The persisted part of one review.
final class SessionSnapshot {
  const SessionSnapshot({
    this.drafts = const [],
    this.viewed = const {},
    this.body = '',
  });

  /// Pending comments, including orphaned ones.
  final List<DraftComment> drafts;

  /// Block id → fingerprint of the block when it was marked viewed.
  final Map<String, String> viewed;

  /// The review's overall comment.
  final String body;

  bool get isEmpty => drafts.isEmpty && viewed.isEmpty && body.isEmpty;

  Map<String, Object?> toJson() => {
    'version': 1,
    'drafts': [for (final d in drafts) d.toJson()],
    'viewed': viewed,
    'body': body,
  };

  /// Parses [toJson] output. Throws [FormatException] when it is malformed.
  static SessionSnapshot fromJson(Object? json) {
    try {
      final map = json! as Map;
      return SessionSnapshot(
        drafts: [
          for (final d in map['drafts']! as List)
            DraftComment.fromJson((d as Map).cast<String, Object?>()),
        ],
        viewed: (map['viewed']! as Map).cast<String, String>().map(
          MapEntry.new,
        ),
        body: map['body']! as String,
      );
    } on Object catch (e) {
      throw FormatException('Not a review snapshot: $e');
    }
  }
}

/// A review the user opened recently.
final class RecentReview {
  const RecentReview({
    required this.spec,
    required this.title,
    required this.openedAt,
  });

  final ReviewSpec spec;

  /// The change set's title when it was last opened.
  final String title;
  final DateTime openedAt;

  Map<String, Object?> toJson() => {
    'spec': spec.toJson(),
    'title': title,
    'openedAt': openedAt.toUtc().toIso8601String(),
  };

  static RecentReview? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final spec = ReviewSpec.tryFromJson(json['spec']);
    final title = json['title'];
    final openedAt = DateTime.tryParse('${json['openedAt']}');
    if (spec == null || title is! String || openedAt == null) return null;
    return RecentReview(spec: spec, title: title, openedAt: openedAt);
  }
}

/// Where review state and recent reviews are kept.
abstract interface class SessionStore {
  /// The snapshot stored under [key]; an empty one when there is none or it
  /// cannot be read.
  Future<SessionSnapshot> load(String key);

  /// Stores [snapshot] under [key] (removes it when empty).
  Future<void> save(String key, SessionSnapshot snapshot);

  /// Most recent first; empty when unreadable.
  Future<List<RecentReview>> recentReviews();

  /// Puts [review] first, replacing an entry for the same spec, and keeps at
  /// most [maxRecentReviews] entries.
  Future<void> addRecentReview(RecentReview review);

  /// Removes the entry for [spec].
  Future<void> removeRecentReview(ReviewSpec spec);
}

/// How many recent reviews are kept.
const maxRecentReviews = 12;

List<RecentReview> _withRecent(List<RecentReview> list, RecentReview review) =>
    [
      review,
      ...list.where((r) => r.spec != review.spec),
    ].take(maxRecentReviews).toList();

/// Keeps everything in memory. For tests and the sample.
final class MemorySessionStore implements SessionStore {
  MemorySessionStore({Map<String, SessionSnapshot>? snapshots})
    : snapshots = snapshots ?? {};

  /// Stored snapshots by key; exposed for tests.
  final Map<String, SessionSnapshot> snapshots;
  List<RecentReview> _recent = const [];

  @override
  Future<SessionSnapshot> load(String key) async =>
      snapshots[key] ?? const SessionSnapshot();

  @override
  Future<void> save(String key, SessionSnapshot snapshot) async {
    if (snapshot.isEmpty) {
      snapshots.remove(key);
    } else {
      snapshots[key] = snapshot;
    }
  }

  @override
  Future<List<RecentReview>> recentReviews() async => _recent;

  @override
  Future<void> addRecentReview(RecentReview review) async =>
      _recent = _withRecent(_recent, review);

  @override
  Future<void> removeRecentReview(ReviewSpec spec) async =>
      _recent = _recent.where((r) => r.spec != spec).toList();
}

/// JSON files under [directory]: `sessions/<hash>.json` per review and
/// `recent.json`. Unreadable or corrupt files are ignored. Writes are atomic
/// (temporary file, then rename).
final class FileSessionStore implements SessionStore {
  FileSessionStore(this.directory);

  final Directory directory;

  File _sessionFile(String key) =>
      File(p.join(directory.path, 'sessions', '${_hash(key)}.json'));

  File get _recentFile => File(p.join(directory.path, 'recent.json'));

  @override
  Future<SessionSnapshot> load(String key) async {
    final json = await _read(_sessionFile(key));
    if (json is! Map || json['key'] != key) return const SessionSnapshot();
    try {
      return SessionSnapshot.fromJson(json['snapshot']);
    } on FormatException {
      return const SessionSnapshot();
    }
  }

  @override
  Future<void> save(String key, SessionSnapshot snapshot) async {
    final file = _sessionFile(key);
    if (snapshot.isEmpty) {
      if (await file.exists()) await file.delete();
      return;
    }
    await _write(file, {'key': key, 'snapshot': snapshot.toJson()});
  }

  @override
  Future<List<RecentReview>> recentReviews() async {
    final json = await _read(_recentFile);
    if (json is! List) return const [];
    return [for (final r in json) ?RecentReview.tryFromJson(r)];
  }

  @override
  Future<void> addRecentReview(RecentReview review) async =>
      _writeRecent(_withRecent(await recentReviews(), review));

  @override
  Future<void> removeRecentReview(ReviewSpec spec) async => _writeRecent(
    (await recentReviews()).where((r) => r.spec != spec).toList(),
  );

  Future<void> _writeRecent(List<RecentReview> list) =>
      _write(_recentFile, [for (final r in list) r.toJson()]);

  static Future<Object?> _read(File file) async {
    try {
      return jsonDecode(await file.readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static Future<void> _write(File file, Object json) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(json), flush: true);
    await temp.rename(file.path);
  }

  /// 64-bit FNV-1a of [key], as hex: a stable, filesystem-safe file name.
  static String _hash(String key) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(key)) {
      hash ^= byte;
      // Native ints wrap at 64 bits, which is what FNV-1a expects.
      hash *= 0x100000001b3;
    }
    return hash.toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }
}
