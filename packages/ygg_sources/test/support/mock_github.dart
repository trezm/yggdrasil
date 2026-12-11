import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ygg_sources/ygg_sources.dart';

const testToken = 'ghp_SECRETTOKEN123';

/// A canned response.
http.Response json(
  Object? body, {
  int status = 200,
  Map<String, String> headers = const {},
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...headers},
);

/// A fake GitHub host that answers by `METHOD url` and records requests.
final class FakeGitHub {
  FakeGitHub(this.routes);

  /// `'GET https://api.github.com/user'` → response factory.
  final Map<String, http.Response Function(http.Request)> routes;
  final requests = <http.Request>[];

  late final client = MockClient((request) async {
    requests.add(request);
    final key = '${request.method} ${request.url}';
    final route = routes[key];
    if (route == null) {
      return json({'message': 'Not Found (no route for $key)'}, status: 404);
    }
    return route(request);
  });

  GitHubApi api({String host = 'github.com', DateTime Function()? clock}) =>
      GitHubApi(client: client, token: testToken, host: host, clock: clock);

  /// Request URLs, in order.
  List<String> get urls => [for (final r in requests) '${r.method} ${r.url}'];
}
