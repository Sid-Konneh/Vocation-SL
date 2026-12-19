// Scholarships: who can post, approval, alerts and the details screen.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vocation_sl/core/errors.dart';
import 'package:vocation_sl/core/theme/app_theme.dart';
import 'package:vocation_sl/data/backend/scholarship_backend.dart';
import 'package:vocation_sl/features/scholarships/scholarships_screen.dart';
import 'package:vocation_sl/models/models.dart';
import 'package:vocation_sl/providers/scholarship_providers.dart';

void main() {
  Scholarship scholarship({DateTime? deadline, String email = 'apply@example.org', String url = ''}) => Scholarship(
        id: '',
        title: 'Masters scholarship in public health',
        provider: 'Test Foundation',
        level: ScholarshipLevel.masters,
        deadline: deadline ?? DateTime.now().add(const Duration(days: 20)),
        applyEmail: email,
        applyUrl: url,
      );

  test('only organisations and admins can post scholarships', () async {
    final seeker = DemoScholarshipBackend();
    expect((await seeker.settings()).canPost, isFalse);
    expect(() => seeker.submit(scholarship()), throwsA(isA<ValidationException>()));
    expect((await DemoScholarshipBackend(company: 'Test NGO').settings()).canPost, isTrue);
    expect((await DemoScholarshipBackend(isAdmin: true).settings()).canPost, isTrue);
  });

  test('organisations wait for approval; admins publish straight away', () async {
    final b = DemoScholarshipBackend(company: 'Test NGO');
    final s = await b.submit(scholarship(), publish: true);
    expect(s.status, ScholarshipStatus.pending);
    expect(await b.scholarships(), isEmpty);
    b.isAdmin = true;
    await b.review(s.id, ScholarshipStatus.published);
    expect((await b.scholarships()).single.isOpen, isTrue);

    final admin = DemoScholarshipBackend(isAdmin: true);
    final direct = await admin.submit(scholarship(), publish: true);
    expect(direct.status, ScholarshipStatus.published);
  });

  test('a past closing date or no way to apply is refused', () async {
    final b = DemoScholarshipBackend(isAdmin: true);
    expect(() => b.submit(scholarship(deadline: DateTime.now().subtract(const Duration(days: 1)))), throwsA(isA<ValidationException>()));
    expect(() => b.submit(scholarship(email: '')), throwsA(isA<ValidationException>()));
  });

  test('scholarship alerts are on unless switched off', () async {
    final b = DemoScholarshipBackend();
    expect((await b.settings()).alerts, isTrue);
    expect(ScholarshipSettings.fromJson(const {}).alerts, isTrue);
    await b.setAlerts(false);
    expect((await b.settings()).alerts, isFalse);
  });

  test('a scholarship alert opens the scholarship', () {
    final n = AppNotification.fromJson({
      'id': 'n1',
      'user_id': 'u1',
      'type': 'scholarship',
      'title': 'New scholarship',
      'body': 'Masters scholarship',
      'link': '/scholarships/s1',
      'created_at': DateTime.now().toIso8601String(),
    });
    expect(n.type, NotificationType.scholarship);
    expect(n.link, '/scholarships/s1');
  });

  testWidgets('the list and details show the scholarship and how to apply', (tester) async {
    final b = DemoScholarshipBackend(isAdmin: true);
    final s = await b.submit(scholarship(email: '', url: 'https://example.org/apply'), publish: true);
    await tester.pumpWidget(ProviderScope(
      // The live app supplies the signed-in session; here the lists come straight from the demo backend.
      overrides: [
        scholarshipBackendProvider.overrideWithValue(b),
        scholarshipsProvider.overrideWith((ref) => b.scholarships()),
        scholarshipSettingsProvider.overrideWith((ref) => b.settings()),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const ScholarshipsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Masters scholarship in public health'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(
      overrides: [scholarshipBackendProvider.overrideWithValue(b)],
      child: MaterialApp(theme: AppTheme.light(), home: ScholarshipDetailsScreen(scholarshipId: s.id)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Test Foundation'), findsWidgets);
    expect(find.text('Apply on their website'), findsOneWidget);
  });
}
