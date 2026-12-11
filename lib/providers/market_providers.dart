import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend/market_backend.dart';
import '../models/models.dart';
import 'session_providers.dart';

/// Overridden in main.dart with the Supabase version when live.
final marketBackendProvider = Provider<MarketBackend>((ref) => DemoMarketBackend());

final marketSettingsProvider = FutureProvider.autoDispose<MarketSettings>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).settings();
});

// ---- Tenders ----------------------------------------------------------------
final tendersProvider = FutureProvider.autoDispose<List<Tender>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).tenders();
});

final tenderProvider = FutureProvider.autoDispose.family<Tender, String>((ref, id) => ref.watch(marketBackendProvider).tender(id));

final myTendersProvider = FutureProvider.autoDispose<List<Tender>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).myTenders();
});

// ---- Mami-Koker -------------------------------------------------------------
final openTasksProvider = FutureProvider.autoDispose<List<GigTask>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).openTasks();
});

final gigServicesProvider = FutureProvider.autoDispose<List<GigService>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).services();
});

final myTasksProvider = FutureProvider.autoDispose<List<GigTask>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).myTasks();
});

final myOffersProvider = FutureProvider.autoDispose<List<GigOffer>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).myOffers();
});

final myServicesProvider = FutureProvider.autoDispose<List<GigService>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).myServices();
});

final gigThreadsProvider = FutureProvider.autoDispose<List<GigThread>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(marketBackendProvider).threads();
});

final gigTaskProvider = FutureProvider.autoDispose.family<GigTask, String>((ref, id) => ref.watch(marketBackendProvider).task(id));

final gigOffersProvider = FutureProvider.autoDispose.family<List<GigOffer>, String>((ref, taskId) => ref.watch(marketBackendProvider).offersFor(taskId));

final gigTaskReviewsProvider =
    FutureProvider.autoDispose.family<List<GigReview>, String>((ref, taskId) => ref.watch(marketBackendProvider).reviewsForTask(taskId));

final gigServiceProvider = FutureProvider.autoDispose.family<GigService, String>((ref, id) => ref.watch(marketBackendProvider).service(id));

final gigThreadProvider = FutureProvider.autoDispose.family<GigThread, String>((ref, id) => ref.watch(marketBackendProvider).thread(id));

final gigMessagesProvider = FutureProvider.autoDispose.family<List<GigMessage>, String>((ref, id) => ref.watch(marketBackendProvider).messages(id));

final gigUserSummaryProvider =
    FutureProvider.autoDispose.family<GigUserSummary, String>((ref, id) => ref.watch(marketBackendProvider).userSummary(id));

final gigUserReviewsProvider = FutureProvider.autoDispose.family<List<GigReview>, String>((ref, id) => ref.watch(marketBackendProvider).reviewsOf(id));

final gigUserServicesProvider =
    FutureProvider.autoDispose.family<List<GigService>, String>((ref, id) => ref.watch(marketBackendProvider).servicesOf(id));

/// Refreshes everything Mami-Koker shows after the user changes something.
void refreshGigs(WidgetRef ref) {
  ref.invalidate(openTasksProvider);
  ref.invalidate(gigServicesProvider);
  ref.invalidate(myTasksProvider);
  ref.invalidate(myOffersProvider);
  ref.invalidate(myServicesProvider);
  ref.invalidate(gigThreadsProvider);
  ref.invalidate(gigTaskProvider);
  ref.invalidate(gigOffersProvider);
  ref.invalidate(gigTaskReviewsProvider);
}

// ---- Admin ------------------------------------------------------------------
final adminTendersProvider = FutureProvider.autoDispose<List<Tender>>((ref) => ref.watch(marketBackendProvider).adminTenders());
final adminGigTasksProvider = FutureProvider.autoDispose<List<GigTask>>((ref) => ref.watch(marketBackendProvider).adminTasks());
final adminGigServicesProvider = FutureProvider.autoDispose<List<GigService>>((ref) => ref.watch(marketBackendProvider).adminServices());
final adminGigReportsProvider = FutureProvider.autoDispose<List<GigReport>>((ref) => ref.watch(marketBackendProvider).adminReports());
