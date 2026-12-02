import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';

enum CloudSignInPhase {
  signedOut,
  signingIn,
  failed,
  sessionCheckFailed,
  offline,
  signedIn,
  signingOut,
  signOutFailed,
}

enum CloudSignInFailure { network, busy, other }

final class CloudSignInState {
  const CloudSignInState._(
    this.phase, {
    this.account,
    this.failure,
    this.explicitSignIn = false,
    this.initialEntitlements,
  });

  final CloudSignInPhase phase;
  final CloudAccount? account;
  final CloudSignInFailure? failure;
  final bool explicitSignIn;
  final List<String>? initialEntitlements;

  CloudAccount? get verifiedAccount =>
      phase == CloudSignInPhase.signedIn ? account : null;
}

final cloudSignInViewModelProvider =
    AsyncNotifierProvider<CloudSignInViewModel, CloudSignInState>(
      CloudSignInViewModel.new,
    );

final class CloudSignInViewModel extends AsyncNotifier<CloudSignInState> {
  static const _retrySeconds = [15, 30, 60, 120, 300];

  final _random = Random();
  Timer? _retryTimer;
  int _retryIndex = 0;
  Future<CloudSignInState>? _sessionCheck;
  bool _closing = false;

  @override
  Future<CloudSignInState> build() {
    final signIn = ref.watch(cloudSignInProvider);
    _closing = false;
    listenSelf((_, next) {
      if (next.isLoading || next.value?.phase != CloudSignInPhase.offline) {
        _resetRetry();
      } else if (_retryTimer == null) {
        _scheduleRetry();
      }
    });
    ref.onDispose(stopSessionChecks);
    return _readSession(signIn);
  }

  Future<void> refreshSession({bool automatic = false}) async {
    final status = state.value?.phase;
    if (_closing ||
        state.isLoading ||
        status == CloudSignInPhase.signingIn ||
        status == CloudSignInPhase.signingOut ||
        (automatic && status != CloudSignInPhase.offline)) {
      return;
    }
    final pending = _sessionCheck;
    if (automatic && pending != null) return;
    final check = pending ?? _readSession(ref.read(cloudSignInProvider));
    _sessionCheck = check;
    if (!automatic) state = const AsyncLoading();
    final next = await check;
    if (_sessionCheck != check ||
        _closing ||
        state.value?.phase == CloudSignInPhase.signingOut ||
        (automatic && state.isLoading)) {
      return;
    }
    _sessionCheck = null;
    state = AsyncData(next);
  }

  void stopSessionChecks() {
    _closing = true;
    _sessionCheck = null;
    _resetRetry();
  }

  void _resetRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryIndex = 0;
  }

  void _scheduleRetry() {
    if (_closing) return;
    final milliseconds = _retrySeconds[_retryIndex] * 1000;
    final jitter = _random.nextInt(milliseconds ~/ 10 + 1);
    _retryIndex = min(_retryIndex + 1, _retrySeconds.length - 1);
    _retryTimer = Timer(Duration(milliseconds: milliseconds + jitter), () {
      _scheduleRetry();
      unawaited(refreshSession(automatic: true));
    });
  }

  Future<CloudSignInState> _readSession(CloudSignIn? signIn) async {
    if (signIn == null) {
      return const CloudSignInState._(CloudSignInPhase.signedOut);
    }
    try {
      return switch (await signIn.currentSession()) {
        CloudSignedIn(:final account) => CloudSignInState._(
          CloudSignInPhase.signedIn,
          account: account,
        ),
        CloudSignInRequired() => const CloudSignInState._(
          CloudSignInPhase.signedOut,
        ),
        CloudSessionUnavailable(:final account) => CloudSignInState._(
          CloudSignInPhase.offline,
          account: account,
        ),
      };
    } on Object {
      // Platform exceptions and service data can include private details.
      return const CloudSignInState._(CloudSignInPhase.sessionCheckFailed);
    }
  }

  Future<void> startSignIn({String? uiLocale}) async {
    final phase = state.value?.phase;
    if (phase != CloudSignInPhase.signedOut &&
        phase != CloudSignInPhase.failed) {
      return;
    }
    final signIn = ref.read(cloudSignInProvider);
    if (signIn == null) return;
    _set(CloudSignInPhase.signingIn);
    final readDevice = ref.read(cloudDeviceProvider);
    final authenticator = ref.read(cloudWebAuthenticatorProvider);
    try {
      final device = await readDevice();
      if (!ref.mounted) return;
      switch (await signIn.signInWithBrowser(
        device,
        authenticator,
        uiLocale: uiLocale,
      )) {
        case CloudSignInSucceeded(:final account, :final entitlements):
          _set(
            CloudSignInPhase.signedIn,
            account: account,
            explicitSignIn: true,
            initialEntitlements: switch (entitlements) {
              CloudApiSuccess<BillingAccount>(:final value) =>
                value.entitlements,
              _ => null,
            },
          );
        case CloudSignInCancelled() || CloudSignInDenied():
          _set(CloudSignInPhase.signedOut);
        case CloudSignInFailed(:final code):
          _set(
            CloudSignInPhase.failed,
            failure: switch (code) {
              CloudFailureCode.network => CloudSignInFailure.network,
              CloudFailureCode.server => CloudSignInFailure.busy,
              CloudFailureCode.protocol => CloudSignInFailure.other,
            },
          );
        case CloudSignInExpired():
          _set(CloudSignInPhase.failed, failure: CloudSignInFailure.other);
      }
    } on Object {
      _set(CloudSignInPhase.failed, failure: CloudSignInFailure.other);
    }
  }

  Future<void> signOut() async {
    final previous = state.value;
    if (previous == null ||
        (previous.phase != CloudSignInPhase.signedIn &&
            previous.phase != CloudSignInPhase.offline &&
            previous.phase != CloudSignInPhase.signOutFailed)) {
      return;
    }
    final signIn = ref.read(cloudSignInProvider);
    if (signIn == null) return;
    final pending = _sessionCheck;
    _sessionCheck = null;
    _set(CloudSignInPhase.signingOut, account: previous.account);
    try {
      // A session check can update the cached session in secure storage.
      await pending;
      await signIn.signOut();
      _set(CloudSignInPhase.signedOut);
    } on Object {
      _set(CloudSignInPhase.signOutFailed, account: previous.account);
    }
  }

  /// A 401 from the active sync runtime invalidates that account's session.
  Future<void> sessionExpired(String accountId) async {
    final account = state.value?.verifiedAccount;
    if (account?.id != accountId) return;
    final origin = ref.read(cloudOriginProvider);
    if (origin == null) return;
    final store = ref.read(cloudSessionStoreProvider);
    _set(CloudSignInPhase.signingOut, account: account);
    try {
      await store.delete(origin);
      _set(CloudSignInPhase.signedOut);
    } on Object {
      _set(CloudSignInPhase.signOutFailed, account: account);
    }
  }

  void _set(
    CloudSignInPhase phase, {
    CloudAccount? account,
    CloudSignInFailure? failure,
    bool explicitSignIn = false,
    List<String>? initialEntitlements,
  }) {
    if (!ref.mounted) return;
    state = AsyncData(
      CloudSignInState._(
        phase,
        account: account,
        failure: failure,
        explicitSignIn: explicitSignIn,
        initialEntitlements: initialEntitlements,
      ),
    );
  }
}
