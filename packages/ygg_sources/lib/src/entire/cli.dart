import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../object_id.dart';
import '../process_runner.dart';

part 'api.dart';

/// Only locally authored messages are safe to display. CLI output may contain
/// a credential or the contents of a private repository.
class EntireException implements Exception {
  const EntireException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _invalid = EntireException(
  'Unexpected response from Entire. Check your CLI version and retry.',
);
const _login = EntireException('Run entire login in Terminal, then refresh.');
Map<String, dynamic> object(Object? value) =>
    value is Map<String, dynamic> ? value : throw _invalid;

Iterable<Map<String, dynamic>> objects(Object? value) {
  if (value is! List) throw _invalid;
  return value.map(object);
}

String string(Object? value) =>
    value is String && value.isNotEmpty ? value : throw _invalid;

int positive(Object? value) =>
    value is int && value > 0 ? value : throw _invalid;

final _name = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$');
bool _project(String name) {
  final parts = name.split('/');
  return parts.length == 2 &&
      const ['gh', 'et'].contains(parts.first) &&
      _name.hasMatch(parts.last);
}

/// Accessible via an Entire project Trail or a specific repository Change.
/// Never retain an arbitrary user-supplied host or query string.
final class EntireLink {
  const EntireLink._(this.project, this.trail, this.change);
  final String project;
  final int trail;
  final EntireChangeRef? change;

  static EntireLink? tryParse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        !const {'entire.com', 'entire.io'}.contains(uri.host)) {
      return null;
    }
    final s = uri.pathSegments.toList();
    if (s.isNotEmpty && s.last.isEmpty) s.removeLast();
    if (s.length != 5 && s.length != 8) return null;
    final project = '${s[0]}/${s[1]}';
    if (!_project(project) || s[2] != '-' || s[3] != 'trails') return null;
    int? number(String v) =>
        RegExp(r'^[1-9][0-9]*$').hasMatch(v) ? int.tryParse(v) : null;
    final trail = number(s[4]);
    if (trail == null) return null;
    if (s.length == 5) return EntireLink._(project, trail, null);
    final n = number(s[7]);
    if (s[5] != 'changes' || !_name.hasMatch(s[6]) || n == null) return null;
    return EntireLink._(
      project,
      trail,
      EntireChangeRef._(project, trail, s[6], n),
    );
  }
}

final class EntireChangeRef {
  const EntireChangeRef._(this.project, this.trail, this.repo, this.number);
  final String project;
  final int trail;
  final String repo;
  final int number;
  String get url =>
      'https://entire.com/$project/-/trails/$trail/changes/$repo/$number';
  String get label => '$repo #$number';
  static EntireChangeRef? tryParse(String input) =>
      EntireLink.tryParse(input)?.change;
}

final class EntireChange {
  const EntireChange(this.ref, this.title, this.status);
  final EntireChangeRef ref;
  final String title;
  final String status;
}

final class EntireTrail {
  const EntireTrail(this.project, this.number, this.title, this.changes);
  final String project;
  final int number;
  final String title;
  final List<EntireChange> changes;
}

final class EntireInbox {
  const EntireInbox(this.account, this.trails, {this.warnings = const []});
  final String account;
  final List<EntireTrail> trails;
  final List<String> warnings;
}

abstract interface class EntireAccess {
  Future<EntireInbox> inbox();
  Future<EntireTrail> trail(EntireLink link);
}

typedef _Project = ({String host, String id});

/// The CLI handles keychain access, context selection and token renewal.
/// No credentials go into launch arguments, preferences or review specs.
final class EntireCli implements EntireAccess {
  const EntireCli({
    this.runner = runProcess,
    this.executables,
    this.clientFactory,
  });
  final http.Client Function()? clientFactory;
  final ProcessRunner runner;
  final List<String>? executables;

  Future<String> _run(List<String> args) async {
    final home = Platform.isMacOS
        ? Platform.environment['YGG_ENTIRE_HOME'] ??
              Platform.environment['HOME']
        : null;
    final paths =
        executables ??
        [
          'entire',
          if (home != null) '$home/.local/bin/entire',
          if (Platform.isMacOS) ...[
            '/opt/homebrew/bin/entire',
            '/usr/local/bin/entire',
          ],
        ];
    for (final path in paths) {
      final RunResult result;
      try {
        result = await runner(
          path,
          args,
          environment: {'HOME': ?home, 'NO_COLOR': '1'},
        ).timeout(const Duration(seconds: 30));
      } on ProcessException {
        continue;
      } on TimeoutException {
        throw const EntireException(
          'The Entire CLI timed out. Check your connection and retry.',
        );
      }
      if (result.exitCode != 0) {
        if (args.first == 'auth') throw _login;
        throw const EntireException(
          'Could not load Entire data. Check your access and run entire auth status in Terminal.',
        );
      }
      try {
        return utf8.decode(result.stdout).trim();
      } on FormatException {
        throw _invalid;
      }
    }
    throw const EntireException(
      'Install the Entire CLI and run entire login in Terminal, then refresh.',
    );
  }

  Future<Object?> _json(List<String> args) async {
    try {
      return jsonDecode(await _run([...args, '--json']));
    } on FormatException {
      throw _invalid;
    }
  }

  Future<String> token() async {
    final value = await _run(['auth', 'token']);
    if (value.isEmpty || value.contains(RegExp(r'\s'))) throw _login;
    return value;
  }

  Future<String> account() async {
    final status = object(await _json(['auth', 'status']));
    if (status['logged_in'] != true) throw _login;
    return string(status['user'] ?? status['display_name']);
  }

  Future<Map<String, _Project>> _projects() async {
    final projects = <String, _Project>{};
    for (final project in objects(await _json(['project', 'list']))) {
      final ref = object(project['reference']);
      final key = '${ref['forge_prefix'] ?? ref['forge']}/${ref['project']}';
      if (!_project(key)) continue;
      // Build the origin from a single DNS label supplied by the CLI. Never
      // forward a bearer to a URL from a pasted link, JSON file or redirect.
      final region = string(project['primaryProcessingCell']);
      if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,62}$').hasMatch(region)) {
        throw _invalid;
      }
      projects[key] = (
        host: '$region.api.entire.io',
        id: string(project['id']),
      );
    }
    return projects;
  }

  EntireTrail _trail(
    String project,
    Map<String, dynamic> t, {
    bool onlyOpen = false,
  }) {
    final n = positive(t['number']);
    final changes = <EntireChange>[];
    for (final change in objects(t['changes'] ?? const [])) {
      final status = string(change['status']);
      if (onlyOpen && status != 'open') continue;
      final repo = string(change['repository']);
      if (!_name.hasMatch(repo)) throw _invalid;
      final ref = EntireChangeRef._(
        project,
        n,
        repo,
        positive(change['number']),
      );
      changes.add(
        EntireChange(ref, change['title'] as String? ?? ref.label, status),
      );
    }
    return EntireTrail(
      project,
      n,
      t['title'] as String? ?? 'Trail #$n',
      changes,
    );
  }

  Future<_RegionalApi> _region(http.Client client, String project) async {
    final destination = (await _projects())[project];
    if (destination == null) {
      throw const EntireException(
        'This project is unavailable in the active Entire account.',
      );
    }
    return _RegionalApi(client, destination, await token());
  }

  @override
  Future<EntireTrail> trail(EntireLink link) async {
    final client = clientFactory?.call() ?? http.Client();
    try {
      final api = await _region(client, link.project);
      return _trail(link.project, await api.show(link.project, link.trail));
    } finally {
      client.close();
    }
  }

  @override
  Future<EntireInbox> inbox() async {
    final user = await account();
    final projects = await _projects();
    if (projects.isEmpty) return EntireInbox(user, const []);
    final bearer = await token();
    final client = clientFactory?.call() ?? http.Client();
    try {
      final trails = <EntireTrail>[];
      final warnings = <String>[];
      for (final project in projects.keys) {
        try {
          final visited = <String>{};
          String? cursor;
          do {
            final region = projects[project]!;
            final page = await _RegionalApi(client, region, bearer).requestJson(
              '/trails',
              query: {
                'projectId': region.id,
                'status': 'open',
                'pageSize': '100',
                'pageToken': ?cursor,
              },
            );
            for (final t in objects(page['items'])) {
              final trail = _trail(project, t, onlyOpen: true);
              if (trail.changes.isNotEmpty) trails.add(trail);
            }
            cursor = page['nextPageToken'] as String?;
            if (cursor == null || cursor.isEmpty) break;
            if (!visited.add(cursor)) throw _invalid;
          } while (true);
        } on EntireException catch (e) {
          warnings.add('$project · $e');
        }
      }
      return EntireInbox(user, trails, warnings: warnings);
    } finally {
      client.close();
    }
  }
}
