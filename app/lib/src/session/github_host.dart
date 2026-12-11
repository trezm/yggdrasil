/// The one place where a GitHub token meets a host.
///
/// The app signs in to github.com only, so a token must never be sent
/// anywhere else, whatever host a pasted URL, a launch argument or a stored
/// entry names.
library;

import 'package:http/http.dart' as http;
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

/// The only GitHub host the app signs in to.
const String supportedGitHubHost = 'github.com';

/// Whether pull requests on [host] can be opened (exactly github.com, case
/// ignored).
bool isSupportedHost(String host) => host.toLowerCase() == supportedGitHubHost;

/// The message shown for a pull request on [host], or null when [host] is
/// supported.
String? unsupportedHostMessage(String host) => isSupportedHost(host)
    ? null
    : 'Only github.com pull requests are supported; $host is not.';

/// A pull request on a host other than github.com was about to be opened.
class UnsupportedHostException implements Exception {
  const UnsupportedHostException(this.host);

  final String host;

  @override
  String toString() => unsupportedHostMessage(host)!;
}

/// A pull request was opened without a GitHub token.
class SignInRequiredException implements Exception {
  const SignInRequiredException();

  @override
  String toString() => 'Sign in to GitHub to open pull requests.';
}

/// A [GitHubApi] for [pullRequest] authenticated with [token].
///
/// Throws [UnsupportedHostException] for any host but github.com, and
/// [SignInRequiredException] without a token, before [client] is called, so
/// no client is built and no request is made in either case.
GitHubApi gitHubApiFor(
  PullRequestRef pullRequest,
  String? token, {
  required http.Client Function() client,
}) {
  if (!isSupportedHost(pullRequest.host)) {
    throw UnsupportedHostException(pullRequest.host);
  }
  if (token == null || token.isEmpty) throw const SignInRequiredException();
  return GitHubApi(client: client(), token: token, host: supportedGitHubHost);
}
