// Back from Google/Apple on a phone the app opens at
// org.vocationsl.app://login-callback?code=..., which reaches the router as
// "/?code=...". It must show "Signing you in…" (not replay the splash and then
// an idle sign-in form) and move on by itself once the session arrives.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:vocation_sl/app.dart';
import 'package:vocation_sl/core/dev_settings.dart';
import 'package:vocation_sl/core/network/connectivity_service.dart';
import 'package:vocation_sl/core/routing/app_router.dart';
import 'package:vocation_sl/core/storage/local_store.dart';
import 'package:vocation_sl/data/backend/demo_backend.dart';
import 'package:vocation_sl/data/demo/demo_seed.dart';
import 'package:vocation_sl/models/models.dart';
import 'package:vocation_sl/providers/core_providers.dart';
import 'package:vocation_sl/providers/session_providers.dart';

import 'app_flow_test.dart' show settle, waitFor;

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('vocation_return'));
  tearDown(() async {
    try {
      await Hive.close().timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // Writes queued in the fake-async zone never complete.
    }
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  testWidgets('return link shows "Signing you in…", then home once signed in', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late ProviderContainer container;
    await tester.runAsync(() async {
      final store = await LocalStore.open(path: dir.path);
      final connectivity = ConnectivityService();
      await connectivity.init();
      final backend = DemoBackend(store: store, connectivity: connectivity, devSettings: () => DevSettings.load(store));
      container = ProviderContainer(overrides: [
        localStoreProvider.overrideWithValue(store),
        connectivityServiceProvider.overrideWithValue(connectivity),
        backendProvider.overrideWithValue(backend),
      ]);
    });
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const VocationApp()));
    await waitFor(tester, find.text('Continue with demo account'));

    // The browser hands the app its return link.
    container.read(routerProvider).go('/?code=abc123');
    await settle(tester);
    expect(find.text('Signing you in…'), findsOneWidget);
    expect(find.text('Continue with demo account'), findsNothing);

    // The session arrives: the app moves on without another tap.
    await tester.runAsync(() async {
      await container.read(roleProvider.notifier).setIntent(UserRole.seeker);
      await container.read(sessionProvider.notifier).signIn(demoEmail, demoPassword);
    });
    await waitFor(tester, find.text('Find your next role'));

    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
