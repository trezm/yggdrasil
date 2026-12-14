/// A thin client for the GitHub REST API (v3).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:ygg_core/model.dart';

import 'exceptions.dart';
import 'json.dart';

/// The default `Accept` header of the REST API.
const githubJsonMediaType = 'application/vnd.github+json';

/// The media type that makes content endpoints return raw file bytes.
const githubRawMediaType = 'application/vnd.github.raw+json';

/// Percent-encodes each segment of [segments] and joins them with `/`,
/// starting with a `/`. Use it to build the `path` argument of [GitHubApi]
/// methods from untrusted parts such as owner names or file paths.
String encodePath(Iterable<String> segments) =>
    segments.map((s) => '/${Uri.encodeComponent(s)}').join();

/// The authenticated user, as returned by `GET /user`.
final class GitHubUser {
  const GitHubUser({required this.login, this.name, this.avatarUrl});

  final String login;

  /// Display name; null when the user has not set one.
  final String? name;
  final String? avatarUrl;
}

/// A pull request that awaits the authenticated user's review.
final class ReviewRequest {
  const ReviewRequest({
    required this.pullRequest,
    required this.title,
    required this.updatedAt,
    this.author,
    this.isDraft = false,
    this.url,
  });

  final PullRequestRef pullRequest;
  final String title;
  final String? author;
  final DateTime updatedAt;
  final bool isDraft;

  /// The pull request's page on the web.
  final String? url;
}

/// The root of the REST API for the web [host]: `https://api.github.com` for
/// github.com, `https://api.<tenant>.ghe.com` for GitHub Enterprise Cloud with
/// data residency (`<tenant>.ghe.com`), and `https://<host>/api/v3` for any
/// other host, which is taken to be GitHub Enterprise Server.
Uri apiRootFor(String host) {
  final h = host.toLowerCase();
  if (h == 'github.com') return Uri.parse('https://api.github.com');
  if (h.endsWith('.ghe.com')) return Uri.parse('https://api.$h');
  return Uri.parse('https://$h/api/v3');
}

/// A client for the GitHub REST API of one host.
///
/// All `path` arguments are relative to the API root, start with `/` and must
/// already be percent-encoded (see [encodePath]).
class GitHubApi {
  /// The API root is chosen from [host] by [apiRootFor].
  GitHubApi({
    required http.Client client,
    required String token,
    String host = 'github.com',
    this.userAgent = 'yggdrasil',
    DateTime Function()? clock,
  }) : _client = client,
       _token = token,
       host = host.toLowerCase(),
       baseUri = apiRootFor(host),
       _clock = clock ?? DateTime.now;

  final http.Client _client;
  final DateTime Function() _clock;
  String _token;

  /// Replace an expired credential for this host without interrupting the
  /// review. Future requests use the new access token.
  void updateToken(String token) => _token = token;

  /// The web host (`github.com` or an Enterprise host name).
  final String host;

  /// The root of the REST API.
  final Uri baseUri;

  final String userAgent;

  /// Page size used by [getPaginated] (GitHub's maximum).
  static const pageSize = 100;

  /// `GET` a JSON document.
  Future<Object?> getJson(String path, {Map<String, String>? query}) async {
    final response = await _request('GET', _uri(path, query));
    return _decode(response, 'GET', path);
  }

  /// `POST` [body] as JSON and return the decoded JSON response.
  Future<Object?> postJson(String path, Object? body) async {
    final response = await _request(
      'POST',
      _uri(path, null),
      body: jsonEncode(body),
    );
    return _decode(response, 'POST', path);
  }

  /// `GET` raw bytes with the given [accept] media type.
  ///
  /// Returns null without downloading the rest when the body is longer than
  /// [maxBytes].
  Future<Uint8List?> getRaw(
    String path, {
    Map<String, String>? query,
    String accept = githubRawMediaType,
    int? maxBytes,
  }) async {
    final uri = _uri(path, query);
    final response = await _send('GET', uri, accept: accept);
    if (response.statusCode >= 300) {
      final full = await http.Response.fromStream(response);
      throw _error(full, 'GET', path);
    }
    final declared = response.contentLength;
    if (maxBytes != null && declared != null && declared > maxBytes) {
      unawaited(response.stream.listen(null).cancel());
      return null;
    }
    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream) {
        builder.add(chunk);
        if (maxBytes != null && builder.length > maxBytes) return null;
      }
    } on http.ClientException catch (e) {
      throw GitHubException(
        message: 'Network error: ${e.message}',
        method: 'GET',
        path: path,
      );
    }
    return builder.takeBytes();
  }

  /// `GET` every page of a list endpoint, following `Link: <…>; rel="next"`
  /// with `per_page=100`, and return all items in order.
  Future<List<Object?>> getPaginated(
    String path, {
    Map<String, String>? query,
  }) async {
    final items = <Object?>[];
    Uri? next = _uri(path, {...?query, 'per_page': '$pageSize'});
    while (next != null) {
      final response = await _request('GET', next);
      final page = _decode(response, 'GET', next.path);
      if (page is List<Object?>) {
        items.addAll(page);
      } else if (page is Map<String, Object?> && page['items'] is List) {
        // Search endpoints wrap each page in `{total_count, items}`.
        items.addAll(page['items']! as List<Object?>);
      } else {
        throw GitHubException(
          message: 'Unexpected response from GitHub: not a list',
          method: 'GET',
          path: path,
        );
      }
      next = _nextPage(response.headers['link']);
    }
    return items;
  }

  /// The user the token belongs to (`GET /user`). Use it to validate a token.
  Future<GitHubUser> viewer() async {
    final json = Json.of(await getJson('/user'), 'user');
    return GitHubUser(
      login: json.string('login'),
      name: json.optString('name'),
      avatarUrl: json.optString('avatar_url'),
    );
  }

  /// Open pull requests that request the authenticated user's review, most
  /// recently updated first.
  Future<List<ReviewRequest>> listReviewRequests() async {
    final items = await getPaginated(
      '/search/issues',
      query: {
        'q': 'is:pr is:open review-requested:@me archived:false',
        'sort': 'updated',
        'order': 'desc',
      },
    );
    return [
      for (final item in Json.list(items, 'search results'))
        _reviewRequest(item),
    ];
  }

  ReviewRequest _reviewRequest(Json item) {
    final repoUrl = item.string('repository_url');
    final match = RegExp(r'/repos/([^/]+)/([^/]+)/?$').firstMatch(repoUrl);
    if (match == null) {
      throw GitHubException(
        message: 'Unexpected repository_url in search result: $repoUrl',
      );
    }
    return ReviewRequest(
      pullRequest: PullRequestRef(
        host: host,
        owner: Uri.decodeComponent(match.group(1)!),
        repo: Uri.decodeComponent(match.group(2)!),
        number: item.integer('number'),
      ),
      title: item.string('title'),
      author: item.optObject('user')?.optString('login'),
      updatedAt: item.dateTime('updated_at'),
      isDraft: item.flag('draft'),
      url:
          item.optObject('pull_request')?.optString('html_url') ??
          item.optString('html_url'),
    );
  }

  /// Closes the underlying HTTP client.
  void close() => _client.close();

  Uri _uri(String path, Map<String, String>? query) {
    final uri = Uri.parse('$baseUri$path');
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: {...uri.queryParameters, ...query});
  }

  Uri? _nextPage(String? link) {
    if (link == null) return null;
    for (final part in link.split(',')) {
      final match = RegExp(r'<([^>]*)>\s*;(.*)').firstMatch(part.trim());
      if (match == null) continue;
      final rel = RegExp(r'rel="([^"]*)"').firstMatch(match.group(2)!);
      if (rel == null || !rel.group(1)!.split(' ').contains('next')) continue;
      final next = Uri.parse(match.group(1)!);
      // The token is sent with every request, so never follow a link off the
      // API's own origin.
      if (next.scheme != baseUri.scheme ||
          next.host != baseUri.host ||
          next.port != baseUri.port) {
        throw GitHubException(
          message: 'Refusing to follow a pagination link to another host',
          method: 'GET',
          path: next.path,
        );
      }
      return next;
    }
    return null;
  }

  Future<http.StreamedResponse> _send(
    String method,
    Uri uri, {
    String accept = githubJsonMediaType,
    String? body,
  }) async {
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Authorization': 'Bearer $_token',
        'Accept': accept,
        'X-GitHub-Api-Version': '2022-11-28',
        'User-Agent': userAgent,
      });
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(body);
    }
    try {
      return await _client.send(request);
    } on http.ClientException catch (e) {
      throw GitHubException(
        message: 'Network error: ${e.message}',
        method: method,
        path: uri.path,
      );
    }
  }

  Future<http.Response> _request(String method, Uri uri, {String? body}) async {
    final streamed = await _send(method, uri, body: body);
    try {
      return await http.Response.fromStream(streamed);
    } on http.ClientException catch (e) {
      throw GitHubException(
        message: 'Network error: ${e.message}',
        method: method,
        path: uri.path,
      );
    }
  }

  Object? _decode(http.Response response, String method, String path) {
    if (response.statusCode >= 300) throw _error(response, method, path);
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw GitHubException(
        message: 'GitHub returned a response that is not JSON',
        statusCode: response.statusCode,
        method: method,
        path: path,
      );
    }
  }

  GitHubException _error(http.Response response, String method, String path) {
    final status = response.statusCode;
    var message = response.reasonPhrase ?? 'HTTP $status';
    var errors = const <String>[];
    String? documentationUrl;
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is Map<String, Object?>) {
        if (body['message'] case final String m when m.isNotEmpty) message = m;
        if (body['documentation_url'] case final String url) {
          documentationUrl = url;
        }
        if (body['errors'] case final List<Object?> list) {
          errors = [for (final e in list) ?_errorText(e)];
        }
      }
    } on FormatException {
      // Not JSON (for example an HTML error page from a proxy): keep the
      // reason phrase.
    }
    final headers = response.headers;
    final retryAfter = int.tryParse(headers['retry-after'] ?? '');
    final rateLimited =
        status == 429 ||
        (status == 403 &&
            (headers['x-ratelimit-remaining'] == '0' || retryAfter != null));
    if (rateLimited) {
      final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
      return GitHubRateLimitException(
        message: message,
        statusCode: status,
        resetAt: retryAfter != null
            ? _clock().add(Duration(seconds: retryAfter))
            : reset == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true),
        method: method,
        path: path,
        errors: errors,
        documentationUrl: documentationUrl,
      );
    }
    return switch (status) {
      401 => GitHubAuthException(
        message: message,
        method: method,
        path: path,
        errors: errors,
        documentationUrl: documentationUrl,
      ),
      404 => GitHubNotFoundException(
        message: message,
        method: method,
        path: path,
        errors: errors,
        documentationUrl: documentationUrl,
      ),
      422 => GitHubValidationException(
        message: message,
        method: method,
        path: path,
        errors: errors,
        documentationUrl: documentationUrl,
      ),
      _ => GitHubException(
        message: message,
        statusCode: status,
        method: method,
        path: path,
        errors: errors,
        documentationUrl: documentationUrl,
      ),
    };
  }

  /// GitHub's `errors` entries are either plain strings or objects with
  /// `message`, or `resource`/`field`/`code`.
  static String? _errorText(Object? error) {
    if (error is String) return error;
    if (error is Map<String, Object?>) {
      if (error['message'] case final String m when m.isNotEmpty) return m;
      final parts = [
        error['resource'],
        error['field'],
        error['code'],
      ].whereType<String>().join(' ');
      return parts.isEmpty ? null : parts;
    }
    return null;
  }
}
