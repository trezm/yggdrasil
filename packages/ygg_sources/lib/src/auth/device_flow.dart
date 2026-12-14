/// The OAuth 2.0 device authorization grant against GitHub.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// GitHub may issue an expiring access token and a rotating refresh token.
/// Both are secrets. Only the access token belongs in API requests.
final class DeviceCredentials {
  const DeviceCredentials(
    this.accessToken, {
    this.refreshToken,
    this.expiresAt,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
}

/// What the user needs to authorize the app, from the device code request.
final class DeviceCode {
  const DeviceCode({
    required this.clientId,
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.interval,
    required this.expiresAt,
  });

  /// The OAuth app the code was requested for.
  final String clientId;

  /// Secret polling code. Never show or log it.
  final String deviceCode;

  /// The code the user types at [verificationUri], e.g. `WDJB-MJHT`.
  final String userCode;
  final String verificationUri;

  /// Lifetime of the codes in seconds, as sent by GitHub.
  final int expiresIn;

  /// Minimum number of seconds between polls, as sent by GitHub.
  final int interval;

  /// When the codes expire, measured with the [DeviceFlow]'s clock when they
  /// were received.
  final DateTime expiresAt;
}

/// A failed or aborted device flow. [code] is GitHub's OAuth error code
/// (`expired_token`, `access_denied`, `device_flow_disabled`, …) or one of
/// the codes defined here.
class DeviceFlowException implements Exception {
  DeviceFlowException(this.code, [this.description]);

  /// [DeviceFlow.waitForToken] was cancelled.
  static const cancelled = 'cancelled';

  /// The network request failed or GitHub answered with something that is not
  /// an OAuth response.
  static const networkError = 'network_error';
  static const unexpectedResponse = 'unexpected_response';

  final String code;

  /// GitHub's `error_description`, or details of the failure.
  final String? description;

  @override
  String toString() {
    final summary = switch (code) {
      'expired_token' => 'The sign-in code expired. Please start again.',
      'access_denied' => 'Sign-in was denied.',
      'bad_refresh_token' => 'Your GitHub sign-in expired. Sign in again.',
      cancelled => 'Sign-in was cancelled.',
      'device_flow_disabled' => 'Device sign-in is not enabled for this app.',
      'incorrect_client_credentials' => 'The OAuth client id is not valid.',
      networkError => 'Could not reach GitHub to sign in.',
      _ => 'GitHub sign-in failed ($code).',
    };
    return description == null || description!.isEmpty
        ? summary
        : '$summary $description';
  }
}

/// Lets a caller stop [DeviceFlow.waitForToken], for example when the user
/// closes the sign-in dialog.
final class DeviceFlowCancellation {
  final _completer = Completer<void>();

  bool get isCancelled => _completer.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// The OAuth device authorization grant: needs only a public client id, no
/// client secret and no redirect server.
class DeviceFlow {
  /// [sleep] and [clock] are injectable so that tests run instantly.
  DeviceFlow({
    required http.Client client,
    String host = 'github.com',
    Future<void> Function(Duration) sleep = _defaultSleep,
    DateTime Function() clock = DateTime.now,
    this.userAgent = 'yggdrasil',
  }) : _client = client,
       _sleep = sleep,
       _clock = clock,
       baseUri = Uri.parse('https://${host.toLowerCase()}');

  static Future<void> _defaultSleep(Duration duration) =>
      Future<void>.delayed(duration);

  final http.Client _client;
  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _clock;

  /// The web root of the host, e.g. `https://github.com`.
  final Uri baseUri;
  final String userAgent;

  /// Extra seconds added to the polling interval on `slow_down` when GitHub
  /// does not send a new interval (RFC 8628 §3.5).
  static const slowDownIncrement = 5;

  /// Requests a device and user code (`POST /login/device/code`).
  Future<DeviceCode> start(
    String clientId, {
    List<String> scopes = const ['repo'],
  }) async {
    final json = await _post('/login/device/code', {
      'client_id': clientId,
      'scope': scopes.join(' '),
    });
    final error = json['error'];
    if (error is String) {
      throw DeviceFlowException(error, _description(json));
    }
    final deviceCode = json['device_code'];
    final userCode = json['user_code'];
    final verificationUri = json['verification_uri'];
    final expiresIn = json['expires_in'];
    final interval = json['interval'];
    if (deviceCode is! String ||
        userCode is! String ||
        verificationUri is! String ||
        expiresIn is! int) {
      throw DeviceFlowException(
        DeviceFlowException.unexpectedResponse,
        'The device code response is incomplete.',
      );
    }
    return DeviceCode(
      clientId: clientId,
      deviceCode: deviceCode,
      userCode: userCode,
      verificationUri: verificationUri,
      expiresIn: expiresIn,
      interval: interval is int && interval > 0 ? interval : 5,
      expiresAt: _clock().add(Duration(seconds: expiresIn)),
    );
  }

  /// Polls `POST /login/oauth/access_token` every [DeviceCode.interval]
  /// seconds until the user has authorized the app, and returns the access
  /// token.
  ///
  /// Throws [DeviceFlowException] when the user denies access, the code
  /// expires, [cancellation] is triggered, or GitHub reports another error.
  Future<String> waitForToken(
    DeviceCode code, {
    DeviceFlowCancellation? cancellation,
  }) async =>
      (await waitForCredentials(code, cancellation: cancellation)).accessToken;

  /// Like [waitForToken], retaining the refresh token when GitHub issues one.
  Future<DeviceCredentials> waitForCredentials(
    DeviceCode code, {
    DeviceFlowCancellation? cancellation,
  }) async {
    var interval = code.interval;
    while (true) {
      await _wait(Duration(seconds: interval), cancellation);
      if (!_clock().isBefore(code.expiresAt)) {
        throw DeviceFlowException('expired_token');
      }
      final json = await _post('/login/oauth/access_token', {
        'client_id': code.clientId,
        'device_code': code.deviceCode,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      });
      if (cancellation?.isCancelled ?? false) {
        throw DeviceFlowException(DeviceFlowException.cancelled);
      }
      if (json.containsKey('access_token')) return _credentials(json);
      final error = json['error'];
      switch (error) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          final next = json['interval'];
          interval = next is int && next > interval
              ? next
              : interval + slowDownIncrement;
        case final String error:
          throw DeviceFlowException(error, _description(json));
        default:
          throw DeviceFlowException(
            DeviceFlowException.unexpectedResponse,
            'The token response has neither a token nor an error.',
          );
      }
    }
  }

  /// Rotates a device-flow token pair. GitHub invalidates the old pair.
  Future<DeviceCredentials> refresh(
    String clientId,
    String refreshToken,
  ) async {
    final json = await _post('/login/oauth/access_token', {
      'client_id': clientId,
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
    });
    if (json['error'] case final String error) {
      throw DeviceFlowException(error);
    }
    return _credentials(json);
  }

  DeviceCredentials _credentials(Map<String, Object?> json) {
    final token = json['access_token'];
    final refresh = json['refresh_token'];
    final lifetime = json['expires_in'];
    if (token is! String || token.isEmpty || token.contains(RegExp(r'\s'))) {
      throw DeviceFlowException(DeviceFlowException.unexpectedResponse);
    }
    return DeviceCredentials(
      token,
      refreshToken: refresh is String && refresh.isNotEmpty ? refresh : null,
      expiresAt: lifetime is int && lifetime > 0
          ? _clock().add(Duration(seconds: lifetime))
          : null,
    );
  }

  Future<void> _wait(
    Duration duration,
    DeviceFlowCancellation? cancellation,
  ) async {
    if (cancellation == null) return _sleep(duration);
    if (cancellation.isCancelled) {
      throw DeviceFlowException(DeviceFlowException.cancelled);
    }
    await Future.any([_sleep(duration), cancellation.whenCancelled]);
    if (cancellation.isCancelled) {
      throw DeviceFlowException(DeviceFlowException.cancelled);
    }
  }

  static String? _description(Map<String, Object?> json) =>
      switch (json['error_description']) {
        final String text => text,
        _ => null,
      };

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, String> form,
  ) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            baseUri.replace(path: path),
            headers: {'Accept': 'application/json', 'User-Agent': userAgent},
            body: form,
          )
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw DeviceFlowException(DeviceFlowException.networkError);
    } on http.ClientException catch (e) {
      throw DeviceFlowException(DeviceFlowException.networkError, e.message);
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      json = null;
    }
    if (json is Map<String, Object?>) return json;
    throw DeviceFlowException(
      DeviceFlowException.unexpectedResponse,
      'HTTP ${response.statusCode}',
    );
  }
}
