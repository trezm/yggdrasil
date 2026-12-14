import 'package:http/http.dart' as http;
import 'package:ygg_sources/ygg_sources.dart';

/// The GitHub calls the app makes outside a review session. An interface so
/// that sign-in and the home screen can be tested without a network.
abstract interface class GitHubAccess {
  /// The GitHub CLI's token, or null when signed out. Throws [GhCliFailure]
  /// when the CLI cannot be run.
  Future<String?> ghToken();

  /// The user [token] belongs to. Throws [GitHubAuthException] when GitHub
  /// rejects the token.
  Future<GitHubUser> viewer(String token);

  /// Open pull requests that request the user's review.
  Future<List<ReviewRequest>> reviewRequests(String token);

  /// A new HTTP client; the caller closes it.
  http.Client newClient();

  /// A device flow over [client].
  DeviceFlow deviceFlow(http.Client client);
}

/// [GitHubAccess] against github.com.
final class LiveGitHubAccess implements GitHubAccess {
  const LiveGitHubAccess();

  @override
  Future<String?> ghToken() => GhCli().readToken();

  @override
  Future<GitHubUser> viewer(String token) =>
      _withApi(token, (api) => api.viewer());

  @override
  Future<List<ReviewRequest>> reviewRequests(String token) =>
      _withApi(token, (api) => api.listReviewRequests());

  @override
  http.Client newClient() => http.Client();

  @override
  DeviceFlow deviceFlow(http.Client client) => DeviceFlow(client: client);

  Future<T> _withApi<T>(
    String token,
    Future<T> Function(GitHubApi) call,
  ) async {
    final api = GitHubApi(client: http.Client(), token: token);
    try {
      return await call(api).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw GitHubException(message: 'Request timed out.'),
      );
    } finally {
      api.close();
    }
  }
}
