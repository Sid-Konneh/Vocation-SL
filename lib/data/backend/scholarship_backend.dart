import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../../core/errors.dart';
import '../../models/models.dart';
import 'supabase_backend.dart' show guardSupabase;

/// Scholarships (see supabase/scholarships.sql).
abstract interface class ScholarshipBackend {
  Future<ScholarshipSettings> settings();
  Future<void> setAlerts(bool on);

  /// Live scholarships, closing soonest first (recently closed ones last).
  Future<List<Scholarship>> scholarships();
  Future<Scholarship> scholarship(String id);

  /// Scholarships the signed-in user submitted, newest first.
  Future<List<Scholarship>> mine();

  /// Submits a scholarship. Admins can publish straight away.
  Future<Scholarship> submit(Scholarship s, {bool publish = false});

  /// Uploads a scholarship document (PDF) and returns its public link.
  Future<String> uploadDocument(Uint8List bytes, String fileName);

  // ---- Admin ---------------------------------------------------------------
  Future<List<Scholarship>> adminScholarships();
  Future<void> review(String id, ScholarshipStatus status, {String note = ''});
}

/// Database errors raised on purpose (rules) are shown as written.
Future<T> _guard<T>(Future<T> Function() body) async {
  try {
    return await guardSupabase(body);
  } on ServerException catch (e) {
    final m = RegExp(r'^(.*) \((P0001|23514|42501)\)$').firstMatch(e.message);
    if (m == null) rethrow;
    final code = m.group(2);
    if (code == '23514') throw const ValidationException('Some details are too short or too long. Check the form and try again.');
    if (code == '42501') throw const ValidationException('You can\'t do that.');
    throw ValidationException(m.group(1)!);
  }
}

List<Scholarship> _openFirst(List<Scholarship> live) =>
    [...live.where((s) => s.isOpen), ...live.where((s) => !s.isOpen).toList().reversed];

class SupabaseScholarshipBackend implements ScholarshipBackend {
  SupabaseScholarshipBackend(this._client);
  final sb.SupabaseClient _client;
  static const _uuid = Uuid();

  String _uid() {
    final id = _client.auth.currentUser?.id;
    if (id == null) throw const AuthException('Please sign in again.');
    return id;
  }

  @override
  Future<ScholarshipSettings> settings() => _guard(() async {
        final r = await _client.rpc('my_scholarship_settings');
        return ScholarshipSettings.fromJson(r is Map ? Map<String, dynamic>.from(r) : null);
      });

  @override
  Future<void> setAlerts(bool on) => _guard(() => _client.rpc('set_scholarship_alerts', params: {'p_on': on}));

  @override
  Future<List<Scholarship>> scholarships() => _guard(() async {
        final rows = await _client
            .from('scholarships')
            .select()
            .eq('status', 'published')
            .gte('deadline', DateTime.now().subtract(const Duration(days: 30)).toUtc().toIso8601String())
            .order('deadline')
            .limit(300);
        return _openFirst(rows.map(Scholarship.fromJson).toList());
      });

  @override
  Future<Scholarship> scholarship(String id) =>
      _guard(() async => Scholarship.fromJson(await _client.from('scholarships').select().eq('id', id).single()));

  @override
  Future<List<Scholarship>> mine() => _guard(() async {
        final rows = await _client.from('scholarships').select().eq('posted_by', _uid()).order('created_at', ascending: false);
        return rows.map(Scholarship.fromJson).toList();
      });

  @override
  Future<Scholarship> submit(Scholarship s, {bool publish = false}) => _guard(() async {
        final row = {...s.toInsert(publish: publish), 'id': s.id.isEmpty ? _uuid.v4() : s.id};
        return Scholarship.fromJson(await _client.from('scholarships').insert(row).select().single());
      });

  @override
  Future<String> uploadDocument(Uint8List bytes, String fileName) => _guard(() async {
        final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final path = '${_uid()}/${DateTime.now().millisecondsSinceEpoch}-$safe';
        await _client.storage.from('scholarship-docs').uploadBinary(path, bytes,
            fileOptions: const sb.FileOptions(contentType: 'application/pdf', upsert: false));
        return _client.storage.from('scholarship-docs').getPublicUrl(path);
      });

  @override
  Future<List<Scholarship>> adminScholarships() => _guard(() async {
        final rows = await _client.from('scholarships').select().order('created_at', ascending: false).limit(500);
        return rows.map(Scholarship.fromJson).toList();
      });

  @override
  Future<void> review(String id, ScholarshipStatus status, {String note = ''}) =>
      _guard(() => _client.rpc('admin_review_scholarship', params: {'p_id': id, 'p_status': status.name, 'p_note': note}));
}

/// In-memory scholarships for demo mode and tests. Follows the database rules.
class DemoScholarshipBackend implements ScholarshipBackend {
  DemoScholarshipBackend({this.userId = 'demo-user', this.userName = 'Demo User', this.isAdmin = false, this.company});

  String userId;
  String userName;
  bool isAdmin;

  /// The organisation the demo user posts for (null: job seeker).
  String? company;

  bool _alerts = true;
  final list = <Scholarship>[];
  int _seq = 0;

  @override
  Future<ScholarshipSettings> settings() async => ScholarshipSettings(alerts: _alerts, admin: isAdmin, company: company, price: 4000);

  @override
  Future<void> setAlerts(bool on) async => _alerts = on;

  @override
  Future<List<Scholarship>> scholarships() async {
    final live = list.where((s) => s.status == ScholarshipStatus.published).toList()..sort((a, b) => a.deadline.compareTo(b.deadline));
    return _openFirst(live);
  }

  @override
  Future<Scholarship> scholarship(String id) async => list.firstWhere((s) => s.id == id, orElse: () => throw const NotFoundException());

  @override
  Future<List<Scholarship>> mine() async => list.where((s) => s.postedBy == userId).toList().reversed.toList();

  @override
  Future<Scholarship> submit(Scholarship s, {bool publish = false}) async {
    if (!isAdmin && company == null) throw const ValidationException('Only organisations can post scholarships. Create your employer account first.');
    if (s.deadline.isBefore(DateTime.now())) throw const ValidationException('The closing date has already passed.');
    if (s.applyEmail.isEmpty && s.applyUrl.isEmpty && s.howToApply.isEmpty) {
      throw const ValidationException('Say how students apply: an email, a link, or instructions.');
    }
    final live = publish && isAdmin;
    final row = Scholarship.fromJson({
      ...s.toInsert(publish: live),
      'id': s.id.isEmpty ? 'scholarship-${++_seq}' : s.id,
      'posted_by': userId,
      'poster_name': userName,
      'created_at': DateTime.now().toIso8601String(),
      'published_at': live ? DateTime.now().toIso8601String() : null,
    });
    list.add(row);
    return row;
  }

  @override
  Future<String> uploadDocument(Uint8List bytes, String fileName) async => 'https://example.org/scholarship-docs/$fileName';

  @override
  Future<List<Scholarship>> adminScholarships() async => list.reversed.toList();

  @override
  Future<void> review(String id, ScholarshipStatus status, {String note = ''}) async {
    final i = list.indexWhere((s) => s.id == id);
    if (i < 0) throw const NotFoundException();
    list[i] = list[i].copyWith(status: status, reviewNote: note);
  }
}
