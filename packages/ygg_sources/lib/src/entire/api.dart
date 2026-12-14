part of 'cli.dart';

/// One operation for one Change. Resolve the project's region from the
/// active CLI login, then obtain the opaque repo ID from the Trail itself.
final class EntireApi extends _RegionalApi {
  EntireApi._(_RegionalApi api, this.ref, this._repoId)
    : super(api._client, api._region, api._token);

  static Future<EntireApi> connect(
    http.Client client,
    EntireChangeRef ref,
    EntireCli cli,
  ) async {
    final api = await cli._region(client, ref.project);
    final t = await api.show(ref.project, ref.trail);
    for (final c in objects(t['changes'] ?? const [])) {
      if (c['repository'] == ref.repo && c['number'] == ref.number) {
        final id = string(c['repositoryId']);
        if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) throw _invalid;
        return EntireApi._(api, ref, id);
      }
    }
    throw const EntireException(
      'The Change does not belong to this Trail. Check the URL.',
    );
  }

  final EntireChangeRef ref;
  final String _repoId;

  String get git => '/git/repos/$_repoId';
  String get change => '/repos/$_repoId/changes/${ref.number}';

  Future<Map<String, dynamic>> detail() async {
    final data = await requestJson(change);
    if (data['number'] != ref.number ||
        object(data['parent'])['number'] != ref.trail) {
      throw const EntireException(
        'The Change moved. Reopen it from the Entire inbox.',
      );
    }
    return data;
  }
}

/// Use the regional API for project data. The CLI's trail commands probe the
/// current Git worktree, which is unavailable in a Finder-launched sandbox.
class _RegionalApi {
  _RegionalApi(this._client, this._region, this._token);
  final http.Client _client;
  final _Project _region;
  final String _token;

  Future<Map<String, dynamic>> show(String project, int number) async {
    final t = await requestJson('/$project/trails/$number');
    if (t['number'] != number || t['projectId'] != _region.id) throw _invalid;
    return t;
  }

  Future<Map<String, dynamic>> requestJson(
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? post,
  }) async {
    final bytes = await read(path, query: query, post: post);
    try {
      return object(jsonDecode(utf8.decode(bytes!)));
    } on FormatException {
      throw const EntireException('Entire did not return valid JSON.');
    }
  }

  Future<List<int>?> read(
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? post,
    int? fileLimit,
  }) async {
    final request =
        http.Request(
            post == null ? 'GET' : 'POST',
            Uri.https(_region.host, '/api/v1$path', query),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $_token',
            'User-Agent': 'Yggdrasil',
          });
    if (post != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(post));
    }
    try {
      const timeout = Duration(seconds: 45);
      final response = await _client.send(request).timeout(timeout);
      final code = response.statusCode;
      if (code < 200 || code >= 300) {
        await response.stream.listen(null).cancel();
        if (code == 404 &&
            fileLimit != null &&
            response.headers.containsKey('entire-path-missing')) {
          return null;
        }
        throw EntireException(switch (code) {
          401 =>
            'Entire sign-in expired. Run entire login in Terminal and retry.',
          403 => 'Entire denied permission for this operation.',
          404 =>
            'Entire could not find this Change or revision. Check access and refresh.',
          409 =>
            'The Change has moved or conflicts with this review. Reload it before submitting.',
          429 => 'Entire rate limit reached. Try again later.',
          _ => 'Entire returned HTTP $code. Check the Change before retrying.',
        });
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(timeout)) {
        if (fileLimit != null && data.length + chunk.length > fileLimit) {
          return null;
        }
        if (data.length + chunk.length > 64 * 1024 * 1024) {
          throw const EntireException('This Entire response exceeds 64 MB.');
        }
        data.add(chunk);
      }
      return data.takeBytes();
    } on EntireException {
      rethrow;
    } on Exception {
      throw EntireException(
        post == null
            ? 'Could not reach Entire. Check the connection and retry.'
            : 'Entire did not confirm this request. Check the Change before retrying.',
      );
    }
  }
}

String sha(Object? id) {
  if (id is String && isObjectId(id)) return id;
  throw const EntireException(
    'Entire could not resolve the Git revision. Refresh after the repository syncs.',
  );
}
