import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skills_cloud/skills_cloud.dart';
import 'package:skills_manager/features/cloud/cloud_providers.dart';
import 'package:skills_manager/features/cloud/presentation/view_models/cloud_sign_in_view_model.dart';
import 'package:skills_manager/features/store/store_providers.dart';

void main() {
  test(
    'Store entitlements load after session verification and clear on sign-out',
    () {
      fakeAsync((clock) {
        final fixture = _SessionFixture(
          clock,
          initialReply: () async => _signedIn(),
        );
        final container = fixture.container;
        final entitlement = container.read(entitlementsProvider.notifier);
        clock.flushMicrotasks();
        expect(container.read(entitlementsProvider), {'pro'});
        expect(fixture.billingReads, 1);

        entitlement.apply(
          'another-account',
          BillingAccount.fromJson({
            'status': 'none',
            'plan': null,
            'entitlements': <String>[],
          }),
        );
        expect(container.read(entitlementsProvider), {'pro'});

        entitlement.apply(
          'test-account',
          BillingAccount.fromJson({
            'status': 'canceled',
            'plan': 'plan',
            'entitlements': <String>[],
          }),
        );
        expect(container.read(entitlementsProvider), isEmpty);
        unawaited(entitlement.refresh());
        clock.flushMicrotasks();
        expect(container.read(entitlementsProvider), {'pro'});

        unawaited(fixture.vm.signOut());
        clock.flushMicrotasks();
        expect(container.read(entitlementsProvider), isEmpty);
        expect(fixture.phase, CloudSignInPhase.signedOut);
        container.dispose();
      });
    },
  );

  test('offline session retries on the bounded schedule', () {
    fakeAsync((clock) {
      final fixture = _SessionFixture(clock);
      expect(fixture.phase, CloudSignInPhase.offline);

      for (final (index, seconds) in [15, 30, 60, 120, 300, 300].indexed) {
        final earliest = fixture.checks.last + Duration(seconds: seconds);
        final latest = earliest + Duration(milliseconds: seconds * 100);
        clock.elapse(
          earliest - clock.elapsed - const Duration(milliseconds: 1),
        );
        expect(fixture.checks, hasLength(index + 1));
        clock.elapse(latest - clock.elapsed);
        expect(fixture.checks, hasLength(index + 2));
        expect(
          fixture.checks.last.inMilliseconds,
          inInclusiveRange(earliest.inMilliseconds, latest.inMilliseconds),
        );
        expect(fixture.phase, CloudSignInPhase.offline);
      }
      fixture.container.dispose();
    });
  });

  test('successful check stops retries and verifies the account', () {
    fakeAsync((clock) {
      final fixture = _SessionFixture(clock);
      fixture.reply = () async => _signedIn();
      clock.elapse(const Duration(seconds: 17));
      expect(fixture.phase, CloudSignInPhase.signedIn);
      expect(fixture.checks, hasLength(2));
      clock.elapse(const Duration(minutes: 20));
      expect(fixture.checks, hasLength(2));
      fixture.container.dispose();
    });
  });

  test('manual retry restarts from 15 seconds', () {
    fakeAsync((clock) {
      final fixture = _SessionFixture(clock);
      clock.elapse(const Duration(seconds: 17));
      expect(fixture.checks, hasLength(2));
      unawaited(fixture.vm.refreshSession());
      clock.flushMicrotasks();
      expect(fixture.checks, hasLength(3));
      clock.elapse(const Duration(seconds: 14));
      expect(fixture.checks, hasLength(3));
      clock.elapse(const Duration(seconds: 3));
      expect(fixture.checks, hasLength(4));
      fixture.container.dispose();
    });
  });

  test('a timer tick skips a check already in flight', () {
    fakeAsync((clock) {
      final fixture = _SessionFixture(clock);
      final pending = Completer<http.Response>();
      fixture.reply = () => pending.future;
      clock.elapse(const Duration(seconds: 17));
      final nextTick = fixture.checks.last + const Duration(seconds: 34);
      clock.elapse(nextTick - clock.elapsed);
      expect(fixture.checks, hasLength(2));
      expect(fixture.phase, CloudSignInPhase.offline);
      pending.complete(http.Response('', 503));
      clock.flushMicrotasks();
      fixture.reply = _unavailable;
      clock.elapse(const Duration(seconds: 67));
      expect(fixture.checks, hasLength(3));
      fixture.container.dispose();
    });
  });

  for (final label in ['sign out', 'dispose', 'app close']) {
    test('$label stops retries during a check', () {
      fakeAsync((clock) {
        final fixture = _SessionFixture(clock);
        final pending = Completer<http.Response>();
        fixture.reply = () => pending.future;
        clock.elapse(const Duration(seconds: 17));
        expect(fixture.checks, hasLength(2));

        switch (label) {
          case 'sign out':
            unawaited(fixture.vm.signOut());
            expect(fixture.phase, CloudSignInPhase.signingOut);
          case 'dispose':
            fixture.container.dispose();
          case 'app close':
            fixture.vm.stopSessionChecks();
        }
        pending.complete(_signedIn());
        clock.flushMicrotasks();
        clock.elapse(const Duration(minutes: 20));
        expect(fixture.checks, hasLength(2));

        if (label == 'sign out') {
          expect(fixture.phase, CloudSignInPhase.signedOut);
          fixture.store
              .read(_origin)
              .then(
                expectAsync1((value) {
                  expect(value, isNull);
                }),
              );
          clock.flushMicrotasks();
        }
        if (label == 'app close') {
          expect(fixture.phase, CloudSignInPhase.offline);
        }
        if (label != 'dispose') fixture.container.dispose();
      });
    });
  }

  test('there are no retries in signed-out or session-check-failed states', () {
    fakeAsync((clock) {
      for (final (reply, phase) in [
        (() async => http.Response('null', 200), CloudSignInPhase.signedOut),
        (
          () async => throw StateError('synthetic storage failure'),
          CloudSignInPhase.sessionCheckFailed,
        ),
      ]) {
        final fixture = _SessionFixture(clock, initialReply: reply);
        expect(fixture.phase, phase);
        clock.elapse(const Duration(minutes: 20));
        expect(fixture.checks, hasLength(1));
        fixture.container.dispose();
      }
    });
  });

  test('there are no retries while signing in', () {
    fakeAsync((clock) {
      final fixture = _SessionFixture(
        clock,
        initialReply: () async => http.Response('null', 200),
      );
      expect(fixture.vm.beginSignIn(), isTrue);
      expect(fixture.phase, CloudSignInPhase.signingIn);
      clock.elapse(const Duration(minutes: 20));
      expect(fixture.phase, CloudSignInPhase.signingIn);
      expect(fixture.checks, hasLength(1));
      fixture.container.dispose();
    });
  });
}

final _origin = CloudServiceOrigin.parse('https://cloud.example.test');

Future<http.Response> _unavailable() async => http.Response('', 503);

http.Response _signedIn() => http.Response(
  '{"user":{"id":"test-account","email":"test@example.test"},'
  '"session":{"expiresAt":"2099-01-01T00:00:00Z"}}',
  200,
  headers: {'content-type': 'application/json'},
);

final class _SessionFixture {
  _SessionFixture(
    FakeAsync clock, {
    Future<http.Response> Function()? initialReply,
  }) {
    reply = initialReply ?? _unavailable;
    unawaited(store.write(StoredCloudSession(origin: _origin, token: 'test')));
    final client = MockClient((request) async {
      if (request.url.path == '/v0/billing/account') {
        billingReads++;
        return http.Response(
          '{"status":"active","plan":"plan","entitlements":["pro"]}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/sign-out')) {
        return http.Response('{}', 200);
      }
      expect(request.url.path, '/api/auth/get-session');
      checks.add(clock.elapsed);
      return reply();
    });
    container = ProviderContainer(
      overrides: [
        cloudOriginProvider.overrideWithValue(_origin),
        cloudHttpClientProvider.overrideWithValue(client),
        cloudSessionStoreProvider.overrideWithValue(store),
        cloudSignInProvider.overrideWithValue(
          CloudSignIn(origin: _origin, client: client, store: store),
        ),
        cloudDeviceProvider.overrideWithValue(
          () => Completer<CloudDevice>().future,
        ),
      ],
    );
    vm = container.read(cloudSignInViewModelProvider.notifier);
    clock.flushMicrotasks();
  }

  final store = InMemoryCloudSessionStore();
  final checks = <Duration>[];
  int billingReads = 0;
  late Future<http.Response> Function() reply;
  late final ProviderContainer container;
  late final CloudSignInViewModel vm;

  CloudSignInPhase? get phase =>
      container.read(cloudSignInViewModelProvider).value?.phase;
}
