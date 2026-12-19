import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../admin/admin_providers.dart';
import '../../admin/admin_shell.dart';
import '../../admin/features/invoices.dart';
import '../../admin/features/moderation.dart';
import '../../admin/features/overview_insights.dart';
import '../../admin/features/people.dart';
import '../../admin/features/platform.dart';
import '../../admin/features/support_digest.dart';
import '../../employer/employer_shell.dart';
import '../../employer/features/candidates/candidate_detail_screen.dart';
import '../../employer/features/candidates/candidates_screen.dart';
import '../../employer/features/company/company_screens.dart';
import '../../employer/features/dashboard/dashboard_screens.dart';
import '../../employer/features/invoices/employer_invoices_screen.dart';
import '../../employer/features/invoices/how_to_pay_screen.dart';
import '../../employer/features/jobs/job_editor_screen.dart';
import '../../employer/features/jobs/job_report_screen.dart';
import '../../employer/features/jobs/my_jobs_screen.dart';
import '../../employer/features/talent/talent_profile_screen.dart';
import '../../features/onboarding/onboarding_screen.dart';
import '../../employer/features/talent/talent_search_screen.dart';
import '../../features/about/about_screen.dart';
import '../../features/about/site_page_screen.dart';
import '../../features/applications/application_detail_screen.dart';
import '../../features/apply/apply_flow_screen.dart';
import '../../features/apply/apply_success_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/role_choice_screen.dart';
import '../../features/auth/suspended_screen.dart';
import '../../features/jobs/company_screen.dart';
import '../../features/jobs/home_screen.dart';
import '../../features/jobs/job_details_screen.dart';
import '../../features/jobs/search_screen.dart';
import '../../features/notifications/notification_settings_screen.dart';
import '../../features/notifications/notifications_screen.dart';
import '../../features/profile/change_password_screen.dart';
import '../../features/profile/delete_account_screen.dart';
import '../../features/profile/edit_profile_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/profile/settings_screen.dart';
import '../../features/referrals/referral_landing_screen.dart';
import '../../features/referrals/referral_screen.dart';
import '../../admin/features/referrals.dart';
import '../../admin/features/traction.dart';
import '../../admin/features/analytics.dart';
import '../../admin/features/listed_jobs.dart';
import '../../admin/features/market.dart';
import '../../admin/features/scholarships.dart';
import '../../features/mami_koker/mami_koker_screen.dart';
import '../../features/mami_koker/service_screens.dart';
import '../../features/mami_koker/task_screens.dart';
import '../../features/scholarships/scholarships_screen.dart';
import '../../features/tenders/tenders_screen.dart';
import '../../features/saved/saved_screen.dart';
import '../../features/shell/home_shell.dart';
import '../../features/splash/splash_screen.dart';
import '../../features/support/support_screens.dart';
import '../config/app_config.dart';
import '../../models/models.dart';
import '../../providers/core_providers.dart';
import '../../providers/session_providers.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Fade + slight upward slide for pushed pages.
CustomTransitionPage<void> _page(GoRouterState state, Widget child) => CustomTransitionPage(
      key: state.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      transitionsBuilder: (context, animation, secondary, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    );

GoRoute _pushed(String path, Widget Function(GoRouterState s) build, {List<RouteBase> routes = const []}) => GoRoute(
      path: path,
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (c, s) => _page(s, build(s)),
      routes: routes,
    );

/// Pages both kinds of user can open.
const _shared = ['/tenders/', '/scholarships/', '/mami-koker/', '/alerts', '/about', '/welcome/','/settings/password', '/choose-role', '/account/delete', '/pages/', '/suspended', '/admin', '/r/', '/support'];

/// A shared job link opened while signed out; reopened after sign-in.
const _pendingLinkKey = 'pending_link';

/// Where each role lands after signing in.
String homeFor(UserRole? role) => switch (role) {
      UserRole.employer => '/employer/dashboard',
      UserRole.seeker => '/jobs',
      null => '/choose-role',
    };

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run redirects whenever the session or role changes.
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.listen(roleProvider, (_, _) => refresh.value++);
  ref.listen(suspendedProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final signedIn = ref.read(sessionProvider) != null;
      final role = ref.read(roleProvider);
      final loc = state.matchedLocation;
      // Back from Google, Apple or an email link on a phone: the app opens at
      // org.vocationsl.app://login-callback?code=... while the code is still
      // being turned into a session. Replaying the splash here used to drop
      // people on an idle sign-in screen, so they thought it had failed.
      final q = state.uri.queryParameters;
      if (!kIsWeb && loc == '/' && (q.containsKey('code') || q.containsKey('error_description'))) {
        if (signedIn || q.containsKey('error_description')) return '/login';
        return '/login?finishing=1';
      }
      if (loc == '/') return null; // splash decides
      final store = ref.read(localStoreProvider);
      // Terms, Privacy, Help and referral links work before signing in.
      if (!signedIn) {
        if (loc == '/login' || loc.startsWith('/pages/') || loc.startsWith('/r/')) return null;
        // A shared job link: remember it and open it once signed in.
        if (loc.startsWith('/job/') || loc.startsWith('/tenders/') || loc.startsWith('/scholarships/') || loc.startsWith('/mami-koker')) {
          store.setSetting(_pendingLinkKey, state.uri.toString());
        }
        return '/login';
      }
      // admin.vocationsl.com goes straight to the dashboard after sign-in.
      if (loc == '/login') {
        if (AppConfig.adminSite) return '/admin';
        final pending = store.setting<String>(_pendingLinkKey);
        if (pending != null) {
          store.removeSetting(_pendingLinkKey);
          if (role == UserRole.seeker || (role != null && !pending.startsWith('/job/'))) return pending;
        }
        return homeFor(role);
      }
      final suspended = ref.read(suspendedProvider).value ?? false;
      if (suspended && !loc.startsWith('/suspended') && !loc.startsWith('/pages/') && !loc.startsWith('/account/delete')) return '/suspended';
      if (!suspended && loc.startsWith('/suspended')) return homeFor(role);
      // Employers open Tenders, Scholarships and Mami-Koker inside their own shell.
      if (role == UserRole.employer && (loc == '/tenders' || loc == '/scholarships' || loc == '/mami-koker')) {
        return Uri(path: '/employer$loc', queryParameters: state.uri.queryParameters.isEmpty ? null : state.uri.queryParameters).toString();
      }
      if (_shared.any(loc.startsWith)) return null;
      if (role == null) return '/choose-role';
      final inEmployer = loc.startsWith('/employer');
      if (role == UserRole.employer && !inEmployer) return homeFor(role);
      if (role == UserRole.seeker && inEmployer) return homeFor(role);
      return null;
    },
    routes: [
      GoRoute(path: '/', pageBuilder: (c, s) => _page(s, const SplashScreen())),
      GoRoute(path: '/login', pageBuilder: (c, s) => _page(s, LoginScreen(finishing: s.uri.queryParameters['finishing'] == '1'))),
      GoRoute(path: '/choose-role', pageBuilder: (c, s) => _page(s, const RoleChoiceScreen())),
      GoRoute(path: '/r/:code', pageBuilder: (c, s) => _page(s, ReferralLandingScreen(code: s.pathParameters['code']!))),

      // ---- Job seeker -------------------------------------------------------
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/jobs', builder: (c, s) => const HomeScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/my-jobs', builder: (c, s) => SeekerMyJobsScreen(initialTab: int.tryParse(s.uri.queryParameters['tab'] ?? '') ?? 0)),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/mami-koker', builder: (c, s) => MamiKokerScreen(initialTab: int.tryParse(s.uri.queryParameters['tab'] ?? '') ?? 0)),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/scholarships', builder: (c, s) => const ScholarshipsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/profile', builder: (c, s) => const ProfileScreen())]),
          // Not in the phone bar (Scholarships took its place); opened from the
          // Tenders card on Jobs and Profile, and from the web sidebar.
          StatefulShellBranch(routes: [GoRoute(path: '/tenders', builder: (c, s) => const TendersScreen())]),
        ],
      ),
      // Old tab addresses (links in alerts, older app versions).
      GoRoute(path: '/saved', redirect: (c, s) => '/my-jobs?tab=1'),
      GoRoute(path: '/applications', redirect: (c, s) => '/my-jobs?tab=0'),
      _pushed('/alerts', (s) => const NotificationsScreen()),
      _pushed('/search', (s) => SearchScreen(initialFilter: s.extra is JobFilter ? s.extra as JobFilter : null)),
      _pushed('/job/:id', (s) => JobDetailsScreen(jobId: s.pathParameters['id']!), routes: [
        GoRoute(
          path: 'apply',
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (c, s) => _page(s, ApplyFlowScreen(jobId: s.pathParameters['id']!)),
        ),
      ]),
      _pushed('/applied/:appId', (s) => ApplySuccessScreen(applicationId: s.pathParameters['appId']!)),
      _pushed('/application/:id', (s) => ApplicationDetailScreen(applicationId: s.pathParameters['id']!)),
      _pushed('/company/:id', (s) => CompanyScreen(companyId: s.pathParameters['id']!)),
      _pushed('/profile/edit', (s) => EditProfileScreen(section: s.uri.queryParameters['section'])),
      _pushed('/settings', (s) => const SettingsScreen()),
      _pushed('/settings/notifications', (s) => const NotificationSettingsScreen()),
      _pushed('/refer', (s) => const ReferralScreen()),

      // ---- Employer ---------------------------------------------------------
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => EmployerShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/employer/dashboard', builder: (c, s) => const DashboardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/insights', builder: (c, s) => const InsightsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/jobs', builder: (c, s) => const MyJobsScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/employer/candidates', builder: (c, s) => CandidatesScreen(jobId: s.uri.queryParameters['job'])),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/company', builder: (c, s) => const CompanyProfileScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/how-to-pay', builder: (c, s) => const HowToPayScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/invoices', builder: (c, s) => const EmployerInvoicesScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/talent', builder: (c, s) => const TalentSearchScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/employer/mami-koker', builder: (c, s) => MamiKokerScreen(initialTab: int.tryParse(s.uri.queryParameters['tab'] ?? '') ?? 0)),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/tenders', builder: (c, s) => const TendersScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/employer/scholarships', builder: (c, s) => const ScholarshipsScreen())]),
        ],
      ),
      _pushed('/employer/jobs/:id/report', (s) => JobReportScreen(jobId: s.pathParameters['id']!)),
      _pushed('/employer/talent/:id', (s) => TalentProfileScreen(
            userId: s.pathParameters['id']!,
            invitedJobIds: s.extra is List<String> ? s.extra as List<String> : const [],
          )),
      _pushed('/employer/jobs/new', (s) => const JobEditorScreen()),
      _pushed('/employer/jobs/:id/edit', (s) => JobEditorScreen(jobId: s.pathParameters['id'])),
      _pushed('/employer/candidates/:id', (s) => CandidateDetailScreen(applicationId: s.pathParameters['id']!)),

      // ---- Shared -----------------------------------------------------------
      // Tenders and Mami-Koker are for everyone: job seekers and employers.
      _pushed('/tenders/new', (s) => const TenderFormScreen()),
      _pushed('/tenders/mine', (s) => const MyTendersScreen()),
      _pushed('/tenders/:id', (s) => TenderDetailsScreen(tenderId: s.pathParameters['id']!)),
      _pushed('/scholarships/new', (s) => const ScholarshipFormScreen()),
      _pushed('/scholarships/mine', (s) => const MyScholarshipsScreen()),
      _pushed('/scholarships/:id', (s) => ScholarshipDetailsScreen(scholarshipId: s.pathParameters['id']!)),
      _pushed('/mami-koker/task/new', (s) => const GigTaskFormScreen()),
      _pushed('/mami-koker/task/:id', (s) => GigTaskDetailsScreen(taskId: s.pathParameters['id']!)),
      _pushed('/mami-koker/service/new', (s) => const GigServiceFormScreen()),
      _pushed('/mami-koker/service/:id', (s) => GigServiceDetailsScreen(serviceId: s.pathParameters['id']!)),
      _pushed('/mami-koker/service/:id/edit', (s) => GigServiceFormScreen(serviceId: s.pathParameters['id']!)),
      _pushed('/mami-koker/chat/:id', (s) => GigChatScreen(threadId: s.pathParameters['id']!)),
      _pushed('/mami-koker/user/:id', (s) => GigUserScreen(userId: s.pathParameters['id']!)),
      _pushed('/about', (s) => const AboutScreen()),
      _pushed('/account/delete', (s) => const DeleteAccountScreen()),
      _pushed('/pages/:slug', (s) => SitePageScreen(slug: s.pathParameters['slug']!)),
      _pushed('/welcome/:role', (s) => OnboardingScreen(
            role: s.pathParameters['role'] == UserRole.employer.name ? UserRole.employer : UserRole.seeker,
          )),
      _pushed('/support', (s) => const SupportScreen(), routes: [
        GoRoute(path: 'new', parentNavigatorKey: rootNavigatorKey, pageBuilder: (c, s) => _page(s, const NewSupportRequestScreen())),
        GoRoute(
          path: ':ticket',
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (c, s) => _page(s, SupportThreadScreen(ticketId: s.pathParameters['ticket']!)),
        ),
      ]),
      GoRoute(path: '/suspended', pageBuilder: (c, s) => _page(s, const SuspendedScreen())),

      // ---- Admin ------------------------------------------------------------
      GoRoute(path: '/admin', redirect: (c, s) => '/admin/overview'),
      // Admins post a job for a company (opened from Employer verification).
      GoRoute(
        path: '/admin/post-job',
        parentNavigatorKey: rootNavigatorKey,
        redirect: (c, s) => s.extra is Company ? null : '/admin/employers',
        pageBuilder: (c, s) => _page(s, JobEditorScreen(forCompany: s.extra as Company)),
      ),
      ShellRoute(
        builder: (context, state, child) => AdminShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/admin/overview', pageBuilder: (c, s) => _page(s, const AdminOverviewScreen())),
          GoRoute(path: '/admin/analytics', pageBuilder: (c, s) => _page(s, const AdminAnalyticsScreen())),
          GoRoute(path: '/admin/listed-jobs', pageBuilder: (c, s) => _page(s, const AdminListedJobsScreen())),
          GoRoute(path: '/admin/insights', pageBuilder: (c, s) => _page(s, const AdminInsightsScreen())),
          GoRoute(path: '/admin/traction', pageBuilder: (c, s) => _page(s, const AdminTractionScreen())),
          GoRoute(path: '/admin/jobs', pageBuilder: (c, s) => _page(s, const AdminJobsScreen())),
          GoRoute(path: '/admin/employers', pageBuilder: (c, s) => _page(s, const AdminEmployersScreen())),
          GoRoute(path: '/admin/users', pageBuilder: (c, s) => _page(s, const AdminUsersScreen())),
          GoRoute(path: '/admin/applications', pageBuilder: (c, s) => _page(s, const AdminApplicationsScreen())),
          GoRoute(path: '/admin/reports', pageBuilder: (c, s) => _page(s, const AdminReportsScreen())),
          GoRoute(path: '/admin/content', pageBuilder: (c, s) => _page(s, const AdminContentScreen())),
          GoRoute(path: '/admin/settings', pageBuilder: (c, s) => _page(s, const AdminSettingsScreen())),
          GoRoute(path: '/admin/team', pageBuilder: (c, s) => _page(s, const AdminTeamScreen())),
          GoRoute(path: '/admin/how-to-pay', pageBuilder: (c, s) => _page(s, const HowToPayScreen())),
          GoRoute(path: '/admin/invoices', pageBuilder: (c, s) => _page(s, const AdminInvoicesScreen())),
          GoRoute(path: '/admin/tenders', pageBuilder: (c, s) => _page(s, const AdminTendersScreen())),
          GoRoute(path: '/admin/scholarships', pageBuilder: (c, s) => _page(s, const AdminScholarshipsScreen())),
          GoRoute(path: '/admin/mami-koker', pageBuilder: (c, s) => _page(s, const AdminMamiKokerScreen())),
          GoRoute(path: '/admin/referrals', pageBuilder: (c, s) => _page(s, const AdminReferralsScreen())),
          GoRoute(path: '/admin/activity', pageBuilder: (c, s) => _page(s, const AdminActivityScreen())),
          GoRoute(path: '/admin/support', pageBuilder: (c, s) => _page(s, const AdminSupportScreen())),
          GoRoute(path: '/admin/digest', pageBuilder: (c, s) => _page(s, const AdminDigestScreen())),
        ],
      ),
      _pushed('/settings/password', (s) => ChangePasswordScreen(fromReset: s.uri.queryParameters['reset'] == '1')),
    ],
  );
});
