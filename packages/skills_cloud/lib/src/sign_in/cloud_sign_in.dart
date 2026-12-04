import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'package:http/http.dart' as http;

import '../api/cloud_api.dart';
import '../api/cloud_result.dart';
import '../api/store_values.dart';
import 'cloud_device.dart';
import 'cloud_service_origin.dart';
import 'cloud_session_store.dart';

/// Why a sign-in or session call failed. Carries no server text.
enum CloudFailureCode {
  /// The service answered in a way the API contract does not allow.
  protocol,

  /// The service could not be reached.
  network,

  /// The service answered with a server error.
  server,
}

enum EmailSignInError {
  invalidEmail,
  wrongCode,
  codeExpired,
  attemptExpired,
  tooManyAttempts,
  throttled,
  invalidRequest,
  unauthorized,
  network,
  server,
  protocol,
}

sealed class EmailSignInResult<T> {
  const EmailSignInResult();
}

final class EmailSignInSuccess<T> extends EmailSignInResult<T> {
  const EmailSignInSuccess(this.value);
  final T value;
}

final class EmailSignInFailure extends EmailSignInResult<Never> {
  const EmailSignInFailure(this.reason, {this.retryAfter});
  final EmailSignInError reason;
  final Duration? retryAfter;
}

final class EmailSignInAttempt {
  EmailSignInAttempt._(this._owner, this._id, this._state, this._verifier);
  final CloudSignIn _owner;
  final String _id;
  final String _state;
  final String _verifier;
}

final class CloudSignInSucceeded {
  const CloudSignInSucceeded(this.account, {this.entitlements});
  final CloudAccount account;
  final CloudApiResult<BillingAccount>? entitlements;
}

/// The result of [CloudSignIn.currentSession].
sealed class CloudSessionStatus {
  const CloudSessionStatus();
}

final class CloudSignedIn extends CloudSessionStatus {
  const CloudSignedIn(this.account);

  final CloudAccount account;
}

/// There is no live Cloud Session for this origin. Any stored token is gone.
final class CloudSignInRequired extends CloudSessionStatus {
  const CloudSignInRequired();
}

/// The session could not be checked. The stored token is kept.
final class CloudSessionUnavailable extends CloudSessionStatus {
  const CloudSessionUnavailable(this.code, {this.account});

  final CloudFailureCode code;

  /// The last verified account, if stored. The session is not verified now.
  final CloudAccount? account;
}

/// Native sign-in and session management for one Cloud origin.
final class CloudSignIn {
  CloudSignIn({
    required this._client,
    required this.origin,
    required this._store,
  });

  static const clientId = 'skilldeck-desktop';
  static const _redirect = 'cc.skilldeck.signin:/callback';
  final CloudServiceOrigin origin;
  final http.Client _client;
  final CloudSessionStore _store;

  Future<EmailSignInResult<EmailSignInAttempt>> startEmailSignIn(
    CloudDevice device, {
    String? uiLocale,
  }) async {
    final random = Random.secure();
    String nonce() => base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final verifier = nonce();
    final state = nonce();
    final reply = await _postJson('/app/sign-in/start', {
      'client_id': clientId,
      'redirect_uri': _redirect,
      'response_type': 'code',
      'code_challenge': base64Url
          .encode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', ''),
      'code_challenge_method': 'S256',
      'state': state,
      'device_name': device.name,
      'device_platform': device.platform.wireName,
      if (uiLocale == 'zh' || uiLocale == 'en') 'ui_locales': uiLocale!,
    });
    if (reply is EmailSignInFailure) return reply;
    final body = (reply as EmailSignInSuccess<Map<String, Object?>>).value;
    if (body case {'attempt_id': final String id, 'expires_in': final int ttl}
        when id.isNotEmpty && ttl > 0) {
      return EmailSignInSuccess(
        EmailSignInAttempt._(this, id, state, verifier),
      );
    }
    return const EmailSignInFailure(EmailSignInError.protocol);
  }

  Future<EmailSignInResult<void>> sendEmailCode(
    EmailSignInAttempt attempt,
    String email,
  ) async {
    if (!identical(attempt._owner, this)) {
      return const EmailSignInFailure(EmailSignInError.invalidRequest);
    }
    final reply = await _postJson('/app/sign-in/send', {
      'attempt_id': attempt._id,
      'email': email,
    });
    if (reply is EmailSignInFailure) return reply;
    return (reply as EmailSignInSuccess<Map<String, Object?>>).value['sent'] ==
            true
        ? const EmailSignInSuccess(null)
        : const EmailSignInFailure(EmailSignInError.protocol);
  }

  Future<EmailSignInResult<CloudSignInSucceeded>> verifyEmailCode(
    EmailSignInAttempt attempt,
    String email,
    String otp,
  ) async {
    if (!identical(attempt._owner, this)) {
      return const EmailSignInFailure(EmailSignInError.invalidRequest);
    }
    final reply = await _postJson('/app/sign-in/verify', {
      'attempt_id': attempt._id,
      'email': email,
      'otp': otp,
    });
    if (reply is EmailSignInFailure) return reply;
    final body = (reply as EmailSignInSuccess<Map<String, Object?>>).value;
    final code = body['code'];
    if (code is! String || code.isEmpty || body['state'] != attempt._state) {
      return const EmailSignInFailure(EmailSignInError.protocol);
    }
    final token = await _send(
      () => _client.post(
        origin.resolve('/app/token'),
        headers: const {'Accept': 'application/json'},
        body: {
          'grant_type': 'authorization_code',
          'code': code,
          'code_verifier': attempt._verifier,
          'client_id': clientId,
          'redirect_uri': _redirect,
        },
      ),
    );
    if (token is! _Response) {
      return const EmailSignInFailure(EmailSignInError.network);
    }
    if (token.response.statusCode != 200) return _failure(token.response);
    return _finishSignIn(token.response);
  }

  Future<EmailSignInResult<Uri>> storeHandoff(String returnPath) async {
    final session = await _readOwnSession();
    if (session == null) {
      return const EmailSignInFailure(EmailSignInError.unauthorized);
    }
    final reply = await _postJson('/app/store/handoff', {
      'return_path': returnPath,
    }, token: session.token);
    if (reply is EmailSignInFailure) return reply;
    final body = (reply as EmailSignInSuccess<Map<String, Object?>>).value;
    final url = _ownedUri(body['handoff_url']);
    if (url == null ||
        url.path != '/app/store/handoff' ||
        url.hasFragment ||
        url.queryParametersAll.length != 1 ||
        url.queryParametersAll['code']?.length != 1 ||
        url.queryParameters['code']!.isEmpty ||
        url.queryParameters['code'] == session.token ||
        body['expires_in'] is! int ||
        (body['expires_in'] as int) <= 0) {
      return const EmailSignInFailure(EmailSignInError.protocol);
    }
    return EmailSignInSuccess(url);
  }

  Future<EmailSignInResult<Map<String, Object?>>> _postJson(
    String path,
    Map<String, String> data, {
    String? token,
  }) async {
    final reply = await _send(
      () => _client.post(
        origin.resolve(path),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          if (token != null) ..._authorization(token),
        },
        body: jsonEncode(data),
      ),
    );
    if (reply is! _Response) {
      return const EmailSignInFailure(EmailSignInError.network);
    }
    if (reply.response.statusCode != 200) return _failure(reply.response);
    final body = _decodeObject(reply.response);
    return body == null
        ? const EmailSignInFailure(EmailSignInError.protocol)
        : EmailSignInSuccess(body);
  }

  static EmailSignInFailure _failure(http.Response response) {
    final reason = switch ((response.statusCode, _errorCode(response))) {
      (400, 'invalid_email') => EmailSignInError.invalidEmail,
      (400, 'wrong_code') => EmailSignInError.wrongCode,
      (400, 'code_expired') => EmailSignInError.codeExpired,
      (400, 'attempt_expired') => EmailSignInError.attemptExpired,
      (400, 'invalid_request') => EmailSignInError.invalidRequest,
      (403, 'too_many_attempts') => EmailSignInError.tooManyAttempts,
      (429, 'throttled') => EmailSignInError.throttled,
      (401, 'unauthorized') => EmailSignInError.unauthorized,
      (>= 500, _) => EmailSignInError.server,
      _ => EmailSignInError.protocol,
    };
    if (reason == EmailSignInError.throttled) {
      final header = response.headers.entries
          .where((entry) => entry.key.toLowerCase() == 'retry-after')
          .firstOrNull;
      final seconds = int.tryParse(header?.value ?? '');
      if (seconds == null || seconds < 0) {
        return EmailSignInFailure(reason);
      }
      return EmailSignInFailure(reason, retryAfter: Duration(seconds: seconds));
    }
    return EmailSignInFailure(reason);
  }

  /// Checks the stored Cloud Session with the service.
  Future<CloudSessionStatus> currentSession() async {
    final stored = await _readOwnSession();
    if (stored == null) return const CloudSignInRequired();
    switch (await _readAccount(stored.token)) {
      case _AccountFound(:final account):
        final previous = stored.account;
        if (previous?.id != account.id ||
            previous?.email != account.email ||
            previous?.sessionExpiresAt != account.sessionExpiresAt) {
          await _store.write(
            StoredCloudSession(
              origin: origin,
              token: stored.token,
              account: account,
            ),
          );
        }
        return CloudSignedIn(account);
      case _SessionEnded():
        await _store.delete(origin);
        return const CloudSignInRequired();
      case _AccountUnreadable(:final code):
        return CloudSessionUnavailable(code, account: stored.account);
    }
  }

  /// Ends this Device's Cloud Session and deletes the stored token.
  ///
  /// The token is deleted whatever the service answers. A failed request is
  /// not retried.
  Future<void> signOut() async {
    try {
      final stored = await _readOwnSession();
      if (stored != null) {
        await _send(
          () => _client.post(
            origin.resolve('/api/auth/sign-out'),
            headers: {
              ..._authorization(stored.token),
              'Content-Type': 'application/json',
            },
            body: '{}',
          ),
        );
      }
    } finally {
      await _store.delete(origin);
    }
  }

  Future<EmailSignInResult<CloudSignInSucceeded>> _finishSignIn(
    http.Response response,
  ) async {
    final body = _decodeObject(response);
    final token = body?['access_token'];
    final tokenType = body?['token_type'];
    if (token is! String ||
        token.isEmpty ||
        tokenType is! String ||
        tokenType.toLowerCase() != 'bearer') {
      return const EmailSignInFailure(EmailSignInError.protocol);
    }
    final read = await _readAccount(token);
    switch (read) {
      case _AccountFound(:final account):
        await _store.write(
          StoredCloudSession(origin: origin, token: token, account: account),
        );
        final entitlements = await CloudApi(
          client: _client,
          origin: origin,
          sessions: _store,
        ).readEntitlements();
        if (entitlements is ApiSignInRequired) {
          return const EmailSignInFailure(EmailSignInError.protocol);
        }
        return EmailSignInSuccess(
          CloudSignInSucceeded(account, entitlements: entitlements),
        );
      case _SessionEnded():
        return const EmailSignInFailure(EmailSignInError.protocol);
      case _AccountUnreadable(:final code):
        return EmailSignInFailure(switch (code) {
          CloudFailureCode.network => EmailSignInError.network,
          CloudFailureCode.protocol => EmailSignInError.protocol,
          CloudFailureCode.server => EmailSignInError.server,
        });
    }
  }

  Future<_AccountRead> _readAccount(String token) async {
    final reply = await _send(
      () => _client.get(
        origin.resolve('/api/auth/get-session'),
        headers: {..._authorization(token), 'Accept': 'application/json'},
      ),
    );
    switch (reply) {
      case _NetworkFailure():
        return const _AccountUnreadable(CloudFailureCode.network);
      case _Response(:final response) when response.statusCode == 401:
        return const _SessionEnded();
      case _Response(:final response) when response.statusCode != 200:
        return _AccountUnreadable(_statusFailure(response.statusCode));
      case _Response(:final response):
        final Object? body;
        try {
          body = jsonDecode(utf8.decode(response.bodyBytes));
        } on FormatException {
          return const _AccountUnreadable(CloudFailureCode.protocol);
        }
        if (body == null) return const _SessionEnded();
        final account = _parseAccount(body);
        return account == null
            ? const _AccountUnreadable(CloudFailureCode.protocol)
            : _AccountFound(account);
    }
  }

  static CloudAccount? _parseAccount(Object body) {
    if (body is! Map<String, Object?>) return null;
    final user = body['user'];
    final session = body['session'];
    if (user is! Map<String, Object?> || session is! Map<String, Object?>) {
      return null;
    }
    final id = user['id'];
    final email = user['email'];
    final expiresAt = session['expiresAt'];
    final expiry = expiresAt is String ? DateTime.tryParse(expiresAt) : null;
    if (id is! String || id.isEmpty || email is! String || expiry == null) {
      return null;
    }
    return CloudAccount(id: id, email: email, sessionExpiresAt: expiry);
  }

  Future<StoredCloudSession?> _readOwnSession() async {
    final stored = await _store.read(origin);
    // A token is only ever sent to the origin that issued it.
    if (stored == null || stored.origin != origin) return null;
    return stored;
  }

  Uri? _ownedUri(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value);
    return uri != null && origin.owns(uri) ? uri : null;
  }

  static Future<_Reply> _send(Future<http.Response> Function() request) async {
    try {
      return _Response(await request());
    } on Exception {
      // Includes ClientException and socket failures. Their text may hold
      // the URL, so it is dropped.
      return const _NetworkFailure();
    }
  }

  static Map<String, Object?>? _decodeObject(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      return body is Map<String, Object?> ? body : null;
    } on FormatException {
      return null;
    }
  }

  static String? _errorCode(http.Response response) {
    final error = _decodeObject(response)?['error'];
    return error is String ? error : null;
  }

  static Map<String, String> _authorization(String token) => {
    'Authorization': 'Bearer $token',
  };

  /// HTTP 429 means "try again later", like a server error (contract v0).
  static CloudFailureCode _statusFailure(int status) =>
      status >= 500 || status == 429
      ? CloudFailureCode.server
      : CloudFailureCode.protocol;
}

sealed class _Reply {
  const _Reply();
}

final class _Response extends _Reply {
  const _Response(this.response);

  final http.Response response;
}

final class _NetworkFailure extends _Reply {
  const _NetworkFailure();
}

sealed class _AccountRead {
  const _AccountRead();
}

final class _AccountFound extends _AccountRead {
  const _AccountFound(this.account);

  final CloudAccount account;
}

final class _SessionEnded extends _AccountRead {
  const _SessionEnded();
}

final class _AccountUnreadable extends _AccountRead {
  const _AccountUnreadable(this.code);

  final CloudFailureCode code;
}
