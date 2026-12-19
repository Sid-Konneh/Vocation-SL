import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_providers.dart';
import 'admin/data/admin_backend.dart';
import 'admin/data/demo_admin_backend.dart';
import 'admin/data/supabase_admin_backend.dart';
import 'app.dart';
import 'core/config/app_config.dart';
import 'core/dev_settings.dart';
import 'core/network/connectivity_service.dart';
import 'core/platform/deep_link.dart';
import 'core/storage/local_store.dart';
import 'data/backend/backend.dart';
import 'data/backend/demo_backend.dart';
import 'data/backend/hiring_backend.dart';
import 'data/backend/market_backend.dart';
import 'data/backend/scholarship_backend.dart';
import 'data/backend/message_backend.dart';
import 'data/backend/referral_backend.dart';
import 'data/backend/supabase_backend.dart';
import 'employer/data/demo_employer_backend.dart';
import 'employer/data/employer_backend.dart';
import 'employer/data/supabase_employer_backend.dart';
import 'employer/providers.dart';
import 'models/models.dart';
import 'providers/core_providers.dart';
import 'providers/hiring_providers.dart';
import 'providers/market_providers.dart';
import 'providers/scholarship_providers.dart';
import 'providers/message_providers.dart';
import 'providers/push_providers.dart';
import 'providers/referral_providers.dart';
import 'providers/session_providers.dart';
import 'services/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Shared links (app.vocationsl.com/job/123) open the right page on the web.
  movePathLinkToFragment();

  final store = await LocalStore.open();

  // Returning from Google sign-in on the web: the login choice arrives in the
  // URL (?role=seeker|employer). Save it before Supabase finishes sign-in.
  final returnedRole = Uri.base.queryParameters['role'];
  final freshSignIn = Uri.base.queryParameters.containsKey('code');
  if (kIsWeb && freshSignIn && UserRole.values.any((r) => r.name == returnedRole)) {
    await store.setSetting('pending_role', returnedRole);
  }
  // A team invite link (employers.vocationsl.com/?invite=<email>): open the
  // sign-in screen on "Create account" with that email filled in.
  final invited = Uri.base.queryParameters['invite']?.trim() ?? '';
  final inviteToken = Uri.base.queryParameters['t'] ?? '';
  if (kIsWeb && invited.contains('@')) {
    await store.setSetting(inviteEmailKey, invited);
    if (RegExp(r'^[0-9a-f]{32}$').hasMatch(inviteToken)) {
      await store.setSetting(inviteTokenKey, inviteToken);
    } else {
      await store.removeSetting(inviteTokenKey);
    }
  }
  final connectivity = ConnectivityService();
  await connectivity.init(simulateOffline: DevSettings.load(store).simulateOffline);

  final VocationBackend backend;
  final EmployerBackend employerBackend;
  final AdminBackend adminBackend;
  final MessageBackend messageBackend;
  final ReferralBackend referralBackend;
  final HiringBackend hiringBackend;
  final MarketBackend marketBackend;
  final ScholarshipBackend scholarshipBackend;
  PushService? push;
  if (AppConfig.useSupabase) {
    await Supabase.initialize(url: AppConfig.supabaseUrl, publishableKey: AppConfig.supabaseKey);
    backend = SupabaseBackend(Supabase.instance.client);
    employerBackend = SupabaseEmployerBackend(Supabase.instance.client);
    adminBackend = SupabaseAdminBackend(Supabase.instance.client);
    messageBackend = SupabaseMessageBackend(Supabase.instance.client);
    referralBackend = SupabaseReferralBackend(Supabase.instance.client);
    hiringBackend = SupabaseHiringBackend(Supabase.instance.client);
    marketBackend = SupabaseMarketBackend(Supabase.instance.client);
    scholarshipBackend = SupabaseScholarshipBackend(Supabase.instance.client);
    // Opened from an email confirmation link (?token_hash=...): confirm the
    // email and sign in. Unlike Supabase's default link this works in any
    // browser, and link checkers in email apps can't use it up. The splash
    // waits for the session; a failure is explained on the sign-in screen.
    final linkToken = kIsWeb ? emailLinkToken(Uri.base) : null;
    if (linkToken != null && Supabase.instance.client.auth.currentSession == null) {
      unawaited(Supabase.instance.client.auth
          .verifyOTP(tokenHash: linkToken, type: OtpType.email)
          .then<void>((_) {}, onError: (Object e) => store.setSetting(authLinkErrorKey,
              'This confirmation link has expired or was already used. If you confirmed already, sign in with your email and password. '
              'If not, sign up again to get a new link.')));
    }
    push =await PushService.start(Supabase.instance.client);
  } else {
    backend = DemoBackend(store: store, connectivity: connectivity, devSettings: () => DevSettings.load(store));
    employerBackend = DemoEmployerBackend(withSamples: true);
    adminBackend = DemoAdminBackend();
    messageBackend = DemoMessageBackend();
    referralBackend = DemoReferralBackend();
    hiringBackend = DemoHiringBackend();
    marketBackend = DemoMarketBackend();
    scholarshipBackend = DemoScholarshipBackend();
  }

  runApp(ProviderScope(
    overrides: [
      localStoreProvider.overrideWithValue(store),
      connectivityServiceProvider.overrideWithValue(connectivity),
      backendProvider.overrideWithValue(backend),
      employerBackendProvider.overrideWithValue(employerBackend),
      adminBackendProvider.overrideWithValue(adminBackend),
      messageBackendProvider.overrideWithValue(messageBackend),
      referralBackendProvider.overrideWithValue(referralBackend),
      hiringBackendProvider.overrideWithValue(hiringBackend),
      marketBackendProvider.overrideWithValue(marketBackend),
      scholarshipBackendProvider.overrideWithValue(scholarshipBackend),
      pushServiceProvider.overrideWithValue(push),
    ],
    child: const VocationApp(),
  ));
}
