import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend/scholarship_backend.dart';
import '../models/models.dart';
import 'session_providers.dart';

/// Overridden in main.dart with the Supabase version when live.
final scholarshipBackendProvider = Provider<ScholarshipBackend>((ref) => DemoScholarshipBackend());

final scholarshipSettingsProvider = FutureProvider.autoDispose<ScholarshipSettings>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(scholarshipBackendProvider).settings();
});

final scholarshipsProvider = FutureProvider.autoDispose<List<Scholarship>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(scholarshipBackendProvider).scholarships();
});

final scholarshipProvider =
    FutureProvider.autoDispose.family<Scholarship, String>((ref, id) => ref.watch(scholarshipBackendProvider).scholarship(id));

final myScholarshipsProvider = FutureProvider.autoDispose<List<Scholarship>>((ref) {
  ref.watch(sessionProvider);
  return ref.watch(scholarshipBackendProvider).mine();
});

final adminScholarshipsProvider =
    FutureProvider.autoDispose<List<Scholarship>>((ref) => ref.watch(scholarshipBackendProvider).adminScholarships());
