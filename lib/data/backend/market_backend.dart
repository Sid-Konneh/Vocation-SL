import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:uuid/uuid.dart';

import '../../core/errors.dart';
import '../../models/models.dart';
import 'supabase_backend.dart' show guardSupabase;

/// Tenders and Mami-Koker (see supabase/tenders_and_mami_koker.sql).
abstract interface class MarketBackend {
  String? get currentUserId;

  // ---- Settings ------------------------------------------------------------
  Future<MarketSettings> settings();
  Future<void> setAlerts({bool? tenders, bool? gigs});
  Future<void> acceptGigTerms();

  // ---- Tenders -------------------------------------------------------------
  /// Live tenders, closing soonest first (closed ones last).
  Future<List<Tender>> tenders();
  Future<Tender> tender(String id);

  /// Tenders the signed-in user submitted, newest first.
  Future<List<Tender>> myTenders();

  /// Submits a tender. Admins can publish straight away.
  Future<Tender> submitTender(Tender t, {bool publish = false});

  /// Uploads a tender document (PDF) and returns its public link.
  Future<String> uploadTenderDocument(Uint8List bytes, String fileName);

  // ---- Mami-Koker: tasks ---------------------------------------------------
  Future<List<GigTask>> openTasks();
  Future<List<GigTask>> myTasks();
  Future<GigTask> task(String id);
  Future<GigTask> postTask(GigTask t);
  Future<void> setTaskStatus(String taskId, GigTaskStatus status);

  // ---- Offers --------------------------------------------------------------
  /// Offers on a task (the client sees all; anyone else only their own).
  Future<List<GigOffer>> offersFor(String taskId);
  Future<List<GigOffer>> myOffers();
  Future<void> sendOffer(String taskId, int price, int? days, String message);
  Future<void> acceptOffer(String offerId);
  Future<void> declineOffer(String offerId);
  Future<void> withdrawOffer(String offerId);

  // ---- Services ------------------------------------------------------------
  Future<List<GigService>> services();
  Future<List<GigService>> myServices();
  Future<List<GigService>> servicesOf(String userId);
  Future<GigService> service(String id);
  Future<GigService> saveService(GigService s);

  /// Opens (or reopens) a chat with the worker about a service.
  Future<String> contactService(String serviceId);

  // ---- Chats ---------------------------------------------------------------
  Future<List<GigThread>> threads();
  Future<GigThread> thread(String id);
  Future<GigThread?> threadForTask(String taskId, String workerId);
  Future<List<GigMessage>> messages(String threadId);
  Future<void> sendMessage(String threadId, String body, {List<GigAttachment> attachments = const []});

  /// Uploads a photo, PDF or voice note into the user's own folder and returns
  /// it ready to attach (with a link to show it straight away).
  Future<GigAttachment> uploadGigFile(Uint8List bytes, String name, GigFileKind kind, {required String contentType, int? durationMs});

  // ---- Reputation and safety -----------------------------------------------
  Future<GigUserSummary> userSummary(String userId);
  Future<List<GigReview>> reviewsOf(String userId);
  Future<List<GigReview>> reviewsForTask(String taskId);
  Future<void> review(String taskId, int rating, String comment);
  Future<void> report(GigReportKind kind, String targetId, String title, String reason);

  // ---- Admin ---------------------------------------------------------------
  Future<List<Tender>> adminTenders();
  Future<void> reviewTender(String id, TenderStatus status, {String note = ''});
  Future<List<GigTask>> adminTasks();
  Future<List<GigService>> adminServices();
  Future<List<GigReport>> adminReports();
  Future<void> adminRemove(GigReportKind kind, String id, {String reason = ''});
  Future<void> resolveReport(String id);
}

/// Database errors raised on purpose (rules, limits) are shown as written.
Future<T> _guard<T>(Future<T> Function() body) async {
  try {
    return await guardSupabase(body);
  } on ServerException catch (e) {
    final m = RegExp(r'^(.*) \((P0001|23514|23505|42501)\)$').firstMatch(e.message);
    if (m == null) rethrow;
    final code = m.group(2);
    if (code == '23514') throw const ValidationException('Some details are too short or too long. Check the form and try again.');
    if (code == '23505') throw const ValidationException('You have already done this.');
    if (code == '42501') throw const ValidationException('You can\'t do that.');
    throw ValidationException(m.group(1)!);
  }
}

class SupabaseMarketBackend implements MarketBackend {
  SupabaseMarketBackend(this._client);
  final sb.SupabaseClient _client;
  static const _uuid = Uuid();

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  String _uid() {
    final id = currentUserId;
    if (id == null) throw const AuthException('Please sign in again.');
    return id;
  }

  /// Adds short-lived links to private files (the gig-files bucket).
  Future<List<List<GigAttachment>>> _sign(List<List<GigAttachment>> groups) async {
    final paths = {for (final g in groups) for (final a in g) a.path}.toList();
    if (paths.isEmpty) return groups;
    try {
      final signed = await _client.storage.from('gig-files').createSignedUrlsResult(paths, 3600);
      final urls = {for (final x in signed) if (x is sb.SignedUrlSuccess) x.path: x.signedUrl};
      return [for (final g in groups) [for (final a in g) a.withUrl(urls[a.path] ?? '')]];
    } catch (_) {
      return groups;
    }
  }

  // ---- Settings ------------------------------------------------------------
  @override
  Future<MarketSettings> settings() => _guard(() async {
        final r = await _client.rpc('my_market_settings');
        return MarketSettings.fromJson(r is Map ? Map<String, dynamic>.from(r) : null);
      });

  @override
  Future<void> setAlerts({bool? tenders, bool? gigs}) =>
      _guard(() => _client.rpc('set_market_alerts', params: {'p_tenders': tenders, 'p_gigs': gigs}));

  @override
  Future<void> acceptGigTerms() => _guard(() => _client.rpc('accept_gig_terms'));

  // ---- Tenders -------------------------------------------------------------
  @override
  Future<List<Tender>> tenders() => _guard(() async {
        final rows = await _client
            .from('tenders')
            .select()
            .eq('status', 'published')
            .gte('deadline', DateTime.now().subtract(const Duration(days: 30)).toUtc().toIso8601String())
            .order('deadline')
            .limit(300);
        final list = rows.map(Tender.fromJson).toList();
        return [...list.where((t) => t.isOpen), ...list.where((t) => !t.isOpen).toList().reversed];
      });

  @override
  Future<Tender> tender(String id) => _guard(() async => Tender.fromJson(await _client.from('tenders').select().eq('id', id).single()));

  @override
  Future<List<Tender>> myTenders() => _guard(() async {
        final rows = await _client.from('tenders').select().eq('posted_by', _uid()).order('created_at', ascending: false);
        return rows.map(Tender.fromJson).toList();
      });

  @override
  Future<Tender> submitTender(Tender t, {bool publish = false}) => _guard(() async {
        final row = {...t.toInsert(publish: publish), 'id': t.id.isEmpty ? _uuid.v4() : t.id};
        return Tender.fromJson(await _client.from('tenders').insert(row).select().single());
      });

  @override
  Future<String> uploadTenderDocument(Uint8List bytes, String fileName) => _guard(() async {
        final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final path = '${_uid()}/${DateTime.now().millisecondsSinceEpoch}-$safe';
        await _client.storage.from('tender-docs').uploadBinary(path, bytes,
            fileOptions: const sb.FileOptions(contentType: 'application/pdf', upsert: false));
        return _client.storage.from('tender-docs').getPublicUrl(path);
      });

  // ---- Tasks ---------------------------------------------------------------
  @override
  Future<List<GigTask>> openTasks() => _guard(() async {
        final rows = await _client.from('gig_tasks').select().eq('status', 'open').order('created_at', ascending: false).limit(300);
        return rows.map(GigTask.fromJson).toList();
      });

  @override
  Future<List<GigTask>> myTasks() => _guard(() async {
        final rows = await _client.from('gig_tasks').select().eq('client_id', _uid()).neq('status', 'removed').order('created_at', ascending: false);
        return rows.map(GigTask.fromJson).toList();
      });

  @override
  Future<GigTask> task(String id) => _guard(() async {
        final t = GigTask.fromJson(await _client.from('gig_tasks').select().eq('id', id).single());
        return t.attachments.isEmpty ? t : t.withAttachments((await _sign([t.attachments])).first);
      });

  @override
  Future<GigTask> postTask(GigTask t) => _guard(() async {
        final row = {...t.toInsert(), 'id': t.id.isEmpty ? _uuid.v4() : t.id};
        return GigTask.fromJson(await _client.from('gig_tasks').insert(row).select().single());
      });

  @override
  Future<void> setTaskStatus(String taskId, GigTaskStatus status) =>
      _guard(() => _client.rpc('gig_set_task_status', params: {'p_task': taskId, 'p_status': status.name}));

  // ---- Offers --------------------------------------------------------------
  @override
  Future<List<GigOffer>> offersFor(String taskId) => _guard(() async {
        final rows = await _client.from('gig_offers').select().eq('task_id', taskId).order('created_at');
        return rows.map(GigOffer.fromJson).toList();
      });

  @override
  Future<List<GigOffer>> myOffers() => _guard(() async {
        final rows = await _client.from('gig_offers').select().eq('worker_id', _uid()).order('created_at', ascending: false);
        return rows.map(GigOffer.fromJson).toList();
      });

  @override
  Future<void> sendOffer(String taskId, int price, int? days, String message) => _guard(() =>
      _client.from('gig_offers').insert({'task_id': taskId, 'price_sle': price, 'days': days, 'message': message.trim()}));

  @override
  Future<void> acceptOffer(String offerId) => _guard(() => _client.rpc('gig_accept_offer', params: {'p_offer': offerId}));

  @override
  Future<void> declineOffer(String offerId) => _guard(() => _client.rpc('gig_decline_offer', params: {'p_offer': offerId}));

  @override
  Future<void> withdrawOffer(String offerId) => _guard(() => _client.rpc('gig_withdraw_offer', params: {'p_offer': offerId}));

  // ---- Services ------------------------------------------------------------
  @override
  Future<List<GigService>> services() => _guard(() async {
        final rows = await _client.from('gig_services').select().eq('status', 'active').order('created_at', ascending: false).limit(300);
        return rows.map(GigService.fromJson).toList();
      });

  @override
  Future<List<GigService>> myServices() => _guard(() async {
        final rows = await _client.from('gig_services').select().eq('worker_id', _uid()).neq('status', 'removed').order('created_at', ascending: false);
        return rows.map(GigService.fromJson).toList();
      });

  @override
  Future<List<GigService>> servicesOf(String userId) => _guard(() async {
        final rows = await _client.from('gig_services').select().eq('worker_id', userId).eq('status', 'active').order('created_at', ascending: false);
        return rows.map(GigService.fromJson).toList();
      });

  @override
  Future<GigService> service(String id) => _guard(() async {
        final s = GigService.fromJson(await _client.from('gig_services').select().eq('id', id).single());
        return s.attachments.isEmpty ? s : s.withAttachments((await _sign([s.attachments])).first);
      });

  @override
  Future<GigService> saveService(GigService s) => _guard(() async {
        if (s.id.isEmpty) {
          return GigService.fromJson(await _client.from('gig_services').insert({...s.toWrite(), 'id': _uuid.v4()}).select().single());
        }
        final row = s.toWrite()..remove('id');
        return GigService.fromJson(await _client.from('gig_services').update(row).eq('id', s.id).select().single());
      });

  @override
  Future<String> contactService(String serviceId) =>
      _guard(() async => (await _client.rpc('gig_contact_service', params: {'p_service': serviceId})) as String);

  // ---- Chats ---------------------------------------------------------------
  @override
  Future<List<GigThread>> threads() => _guard(() async {
        final me = _uid();
        final rows = await _client.from('gig_threads').select().or('client_id.eq.$me,worker_id.eq.$me').order('last_message_at', ascending: false);
        return rows.map(GigThread.fromJson).toList();
      });

  @override
  Future<GigThread> thread(String id) => _guard(() async => GigThread.fromJson(await _client.from('gig_threads').select().eq('id', id).single()));

  @override
  Future<GigThread?> threadForTask(String taskId, String workerId) => _guard(() async {
        final row = await _client.from('gig_threads').select().eq('topic', 'task:$taskId').eq('worker_id', workerId).maybeSingle();
        return row == null ? null : GigThread.fromJson(row);
      });

  @override
  Future<List<GigMessage>> messages(String threadId) => _guard(() async {
        final rows = await _client.from('gig_messages').select().eq('thread_id', threadId).order('created_at').limit(500);
        final list = rows.map(GigMessage.fromJson).toList();
        final signed = await _sign([for (final m in list) m.attachments]);
        return [for (var i = 0; i < list.length; i++) list[i].attachments.isEmpty ? list[i] : list[i].withAttachments(signed[i])];
      });

  @override
  Future<void> sendMessage(String threadId, String body, {List<GigAttachment> attachments = const []}) => _guard(() => _client
      .from('gig_messages')
      .insert({'thread_id': threadId, 'body': body.trim(), 'attachments': [for (final a in attachments) a.toJson()]}));

  @override
  Future<GigAttachment> uploadGigFile(Uint8List bytes, String name, GigFileKind kind, {required String contentType, int? durationMs}) =>
      _guard(() async {
        if (bytes.length > 6 * 1024 * 1024) throw const ValidationException('Files must be 6 MB or smaller.');
        final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final path = '${_uid()}/${DateTime.now().millisecondsSinceEpoch}-${_uuid.v4().substring(0, 8)}-$safe';
        await _client.storage.from('gig-files').uploadBinary(path, bytes, fileOptions: sb.FileOptions(contentType: contentType, upsert: false));
        final a = GigAttachment(kind: kind, path: path, name: name, size: bytes.length, durationMs: durationMs);
        return (await _sign([[a]])).first.first;
      });

  // ---- Reputation and safety -----------------------------------------------
  @override
  Future<GigUserSummary> userSummary(String userId) => _guard(() async {
        final r = await _client.rpc('gig_user_summary', params: {'p_user': userId});
        return GigUserSummary.fromJson(Map<String, dynamic>.from(r as Map));
      });

  @override
  Future<List<GigReview>> reviewsOf(String userId) => _guard(() async {
        final rows = await _client.from('gig_reviews').select().eq('to_id', userId).order('created_at', ascending: false).limit(50);
        return rows.map(GigReview.fromJson).toList();
      });

  @override
  Future<List<GigReview>> reviewsForTask(String taskId) => _guard(() async {
        final rows = await _client.from('gig_reviews').select().eq('task_id', taskId);
        return rows.map(GigReview.fromJson).toList();
      });

  @override
  Future<void> review(String taskId, int rating, String comment) => _guard(() =>
      _client.from('gig_reviews').insert({'task_id': taskId, 'to_id': _uid(), 'rating': rating, 'comment': comment.trim()}));

  @override
  Future<void> report(GigReportKind kind, String targetId, String title, String reason) => _guard(() =>
      _client.from('gig_reports').insert({'kind': kind.name, 'target_id': targetId, 'title': title, 'reason': reason.trim()}));

  // ---- Admin ---------------------------------------------------------------
  @override
  Future<List<Tender>> adminTenders() => _guard(() async {
        final rows = await _client.from('tenders').select().order('created_at', ascending: false).limit(500);
        return rows.map(Tender.fromJson).toList();
      });

  @override
  Future<void> reviewTender(String id, TenderStatus status, {String note = ''}) =>
      _guard(() => _client.rpc('admin_review_tender', params: {'p_id': id, 'p_status': status.name, 'p_note': note}));

  @override
  Future<List<GigTask>> adminTasks() => _guard(() async {
        final rows = await _client.from('gig_tasks').select().order('created_at', ascending: false).limit(500);
        return rows.map(GigTask.fromJson).toList();
      });

  @override
  Future<List<GigService>> adminServices() => _guard(() async {
        final rows = await _client.from('gig_services').select().order('created_at', ascending: false).limit(500);
        return rows.map(GigService.fromJson).toList();
      });

  @override
  Future<List<GigReport>> adminReports() => _guard(() async {
        final rows = await _client.from('gig_reports').select().order('created_at', ascending: false).limit(300);
        return rows.map(GigReport.fromJson).toList();
      });

  @override
  Future<void> adminRemove(GigReportKind kind, String id, {String reason = ''}) =>
      _guard(() => _client.rpc('gig_admin_remove', params: {'p_kind': kind.name, 'p_id': id, 'p_reason': reason}));

  @override
  Future<void> resolveReport(String id) => _guard(() => _client.rpc('gig_admin_resolve_report', params: {'p_id': id}));
}

/// In-memory Tenders and Mami-Koker for demo mode and tests. Follows the same
/// rules as the database.
class DemoMarketBackend implements MarketBackend {
  DemoMarketBackend({this.userId = 'demo-user', this.userName = 'Demo User', this.isAdmin = false, this.company});

  String userId;
  String userName;
  bool isAdmin;

  /// The employer company the demo user posts tenders for (null: job seeker).
  String? company;

  @override
  String? get currentUserId => userId;

  MarketSettings _settings = const MarketSettings();
  final tendersList = <Tender>[];
  final tasks = <GigTask>[];
  final offers = <GigOffer>[];
  final servicesList = <GigService>[];
  final threadsList = <GigThread>[];
  final messagesList = <GigMessage>[];
  final reviews = <GigReview>[];
  final reports = <GigReport>[];
  int _seq = 0;
  String _id(String p) => '$p-${++_seq}';

  void _guardTerms() {
    if (!_settings.acceptedGigTerms) throw const ValidationException('Please read and accept the Mami-Koker rules first.');
  }

  void _scam(String text) {
    if (RegExp(r'(registration|processing|application|joining|training|clearance|medical)\s+fee', caseSensitive: false).hasMatch(text)) {
      throw const ValidationException('Posts that ask for a fee up front are not allowed on Mami-Koker.');
    }
  }

  @override
  Future<MarketSettings> settings() async => MarketSettings(
        tenderAlerts: _settings.tenderAlerts,
        gigAlerts: _settings.gigAlerts,
        acceptedGigTerms: _settings.acceptedGigTerms,
        tenderAdmin: isAdmin,
        tenderCompany: company,
        tenderPrice: 4000,
        tenderFree: company != null,
        freePostsLeft: company != null ? 5 : 0,
      );

  @override
  Future<void> setAlerts({bool? tenders, bool? gigs}) async => _settings = _settings.copyWith(tenderAlerts: tenders, gigAlerts: gigs);

  @override
  Future<void> acceptGigTerms() async => _settings = _settings.copyWith(acceptedGigTerms: true);

  // ---- Tenders -------------------------------------------------------------
  @override
  Future<List<Tender>> tenders() async {
    final live = tendersList.where((t) => t.status == TenderStatus.published).toList()..sort((a, b) => a.deadline.compareTo(b.deadline));
    return [...live.where((t) => t.isOpen), ...live.where((t) => !t.isOpen).toList().reversed];
  }

  @override
  Future<Tender> tender(String id) async =>
      tendersList.firstWhere((t) => t.id == id, orElse: () => throw const NotFoundException());

  @override
  Future<List<Tender>> myTenders() async => tendersList.where((t) => t.postedBy == userId).toList().reversed.toList();

  @override
  Future<Tender> submitTender(Tender t, {bool publish = false}) async {
    if (!isAdmin && company == null) throw const ValidationException('Only employers can post tenders. Create your employer account first.');
    if (t.deadline.isBefore(DateTime.now())) throw const ValidationException('The closing date has already passed.');
    if (t.submitEmail.isEmpty && t.submitUrl.isEmpty && t.howToSubmit.isEmpty) {
      throw const ValidationException('Say how bidders submit: an email, a link, or where to deliver the bid.');
    }
    final row = Tender.fromJson({
      ...t.toInsert(publish: publish && isAdmin),
      'id': t.id.isEmpty ? _id('tender') : t.id,
      'status': publish && isAdmin ? 'published' : 'pending',
      'posted_by': userId,
      'poster_name': userName,
      'created_at': DateTime.now().toIso8601String(),
    });
    tendersList.add(row);
    return row;
  }

  @override
  Future<String> uploadTenderDocument(Uint8List bytes, String fileName) async => 'https://example.org/tender-docs/$fileName';

  // ---- Tasks ---------------------------------------------------------------
  @override
  Future<List<GigTask>> openTasks() async => tasks.where((t) => t.status == GigTaskStatus.open).toList().reversed.toList();

  @override
  Future<List<GigTask>> myTasks() async =>
      tasks.where((t) => t.clientId == userId && t.status != GigTaskStatus.removed).toList().reversed.toList();

  @override
  Future<GigTask> task(String id) async => tasks.firstWhere((t) => t.id == id, orElse: () => throw const NotFoundException());

  @override
  Future<GigTask> postTask(GigTask t) async {
    _guardTerms();
    if (tasks.where((x) => x.clientId == userId && x.status == GigTaskStatus.open).length >= 5) {
      throw const ValidationException('You already have 5 open tasks. Close or cancel one before posting another.');
    }
    _scam('${t.title} ${t.description}');
    final row = GigTask(
      id: t.id.isEmpty ? _id('task') : t.id,
      clientId: userId,
      clientName: userName,
      title: t.title.trim(),
      category: t.category,
      description: t.description.trim(),
      createdAt: DateTime.now(),
      budget: t.budget,
      location: t.remote ? '' : t.location,
      remote: t.remote,
      neededBy: t.neededBy,
      attachments: t.attachments,
    );
    tasks.add(row);
    return row;
  }

  int _taskIndex(String id) {
    final i = tasks.indexWhere((t) => t.id == id);
    if (i < 0) throw const NotFoundException();
    return i;
  }

  @override
  Future<void> setTaskStatus(String taskId, GigTaskStatus status) async {
    final i = _taskIndex(taskId);
    final t = tasks[i];
    if (t.clientId != userId) throw const ValidationException('Only the person who posted the task can change it.');
    if (status == GigTaskStatus.cancelled && (t.status == GigTaskStatus.open || t.status == GigTaskStatus.assigned)) {
      tasks[i] = t.copyWith(status: status);
    } else if (status == GigTaskStatus.done && t.status == GigTaskStatus.assigned) {
      tasks[i] = t.copyWith(status: status, doneAt: DateTime.now());
    } else if (status == GigTaskStatus.open && t.status == GigTaskStatus.assigned) {
      for (var k = 0; k < offers.length; k++) {
        if (offers[k].taskId == taskId && offers[k].status == GigOfferStatus.accepted) offers[k] = offers[k].copyWith(status: GigOfferStatus.declined);
      }
      tasks[i] = t.copyWith(status: status, clearWorker: true);
    } else {
      throw const ValidationException('This task can\'t be changed that way.');
    }
  }

  // ---- Offers --------------------------------------------------------------
  @override
  Future<List<GigOffer>> offersFor(String taskId) async {
    final t = await task(taskId);
    return offers.where((o) => o.taskId == taskId && (t.clientId == userId || o.workerId == userId || isAdmin)).toList();
  }

  @override
  Future<List<GigOffer>> myOffers() async => offers.where((o) => o.workerId == userId).toList().reversed.toList();

  @override
  Future<void> sendOffer(String taskId, int price, int? days, String message) async {
    _guardTerms();
    final i = _taskIndex(taskId);
    final t = tasks[i];
    if (t.status != GigTaskStatus.open) throw const ValidationException('This task is no longer taking offers.');
    if (t.clientId == userId) throw const ValidationException('You can\'t send an offer on your own task.');
    if (offers.any((o) => o.taskId == taskId && o.workerId == userId)) throw const ValidationException('You have already done this.');
    if (message.trim().length < 10) throw const ValidationException('Some details are too short or too long. Check the form and try again.');
    _scam(message);
    offers.add(GigOffer(id: _id('offer'), taskId: taskId, workerId: userId, workerName: userName, price: price, days: days, message: message.trim(), createdAt: DateTime.now()));
    tasks[i] = t.copyWith(offersCount: t.offersCount + 1);
    final th = GigThread(
      id: _id('thread'),
      topic: 'task:$taskId',
      title: t.title,
      clientId: t.clientId,
      workerId: userId,
      clientName: t.clientName,
      workerName: userName,
      lastMessage: message.trim(),
      lastMessageAt: DateTime.now(),
    );
    threadsList.add(th);
    messagesList.add(GigMessage(id: _id('msg'), threadId: th.id, senderId: userId, body: 'Offer: ${gigMoney(price)}. ${message.trim()}', createdAt: DateTime.now()));
  }

  @override
  Future<void> acceptOffer(String offerId) async {
    _guardTerms();
    final oi = offers.indexWhere((o) => o.id == offerId);
    if (oi < 0) throw const NotFoundException();
    final o = offers[oi];
    final ti = _taskIndex(o.taskId);
    final t = tasks[ti];
    if (t.clientId != userId) throw const ValidationException('Only the person who posted the task can choose an offer.');
    if (t.status != GigTaskStatus.open) throw const ValidationException('This task already has a worker.');
    if (o.status != GigOfferStatus.sent) throw const ValidationException('This offer was withdrawn.');
    for (var k = 0; k < offers.length; k++) {
      if (offers[k].taskId != t.id) continue;
      if (k == oi) {
        offers[k] = offers[k].copyWith(status: GigOfferStatus.accepted);
      } else if (offers[k].status == GigOfferStatus.sent) {
        offers[k] = offers[k].copyWith(status: GigOfferStatus.declined);
      }
    }
    tasks[ti] = t.copyWith(status: GigTaskStatus.assigned, workerId: o.workerId);
  }

  @override
  Future<void> declineOffer(String offerId) async {
    final oi = offers.indexWhere((o) => o.id == offerId);
    if (oi < 0) throw const NotFoundException();
    if ((await task(offers[oi].taskId)).clientId != userId) throw const ValidationException('Only the person who posted the task can decline an offer.');
    if (offers[oi].status == GigOfferStatus.sent) offers[oi] = offers[oi].copyWith(status: GigOfferStatus.declined);
  }

  @override
  Future<void> withdrawOffer(String offerId) async {
    final oi = offers.indexWhere((o) => o.id == offerId && o.workerId == userId);
    if (oi < 0) throw const NotFoundException();
    if (offers[oi].status == GigOfferStatus.accepted) {
      throw const ValidationException('This offer was accepted. Message the client if you can no longer do the task.');
    }
    offers[oi] = offers[oi].copyWith(status: GigOfferStatus.withdrawn);
  }

  // ---- Services ------------------------------------------------------------
  @override
  Future<List<GigService>> services() async => servicesList.where((s) => s.status == GigServiceStatus.active).toList().reversed.toList();

  @override
  Future<List<GigService>> myServices() async =>
      servicesList.where((s) => s.workerId == userId && s.status != GigServiceStatus.removed).toList().reversed.toList();

  @override
  Future<List<GigService>> servicesOf(String uid) async =>
      servicesList.where((s) => s.workerId == uid && s.status == GigServiceStatus.active).toList();

  @override
  Future<GigService> service(String id) async =>
      servicesList.firstWhere((s) => s.id == id, orElse: () => throw const NotFoundException());

  @override
  Future<GigService> saveService(GigService s) async {
    _guardTerms();
    _scam('${s.title} ${s.description}');
    if (s.id.isEmpty) {
      if (servicesList.where((x) => x.workerId == userId && x.status != GigServiceStatus.removed).length >= 10) {
        throw const ValidationException('You can list up to 10 services.');
      }
      final row = GigService.fromJson({...s.toWrite(), 'id': _id('service'), 'worker_id': userId, 'worker_name': userName, 'status': 'active'});
      servicesList.add(row);
      return row;
    }
    final i = servicesList.indexWhere((x) => x.id == s.id && x.workerId == userId);
    if (i < 0) throw const NotFoundException();
    final row = GigService.fromJson({...s.toWrite(), 'worker_id': userId, 'worker_name': userName});
    servicesList[i] = row;
    return row;
  }

  @override
  Future<String> contactService(String serviceId) async {
    _guardTerms();
    final s = await service(serviceId);
    if (s.workerId == userId) throw const ValidationException('This is your own service.');
    final existing = threadsList.where((t) => t.topic == 'service:$serviceId' && t.clientId == userId).firstOrNull;
    if (existing != null) return existing.id;
    final th = GigThread(
      id: _id('thread'),
      topic: 'service:$serviceId',
      title: s.title,
      clientId: userId,
      workerId: s.workerId,
      clientName: userName,
      workerName: s.workerName,
      lastMessageAt: DateTime.now(),
    );
    threadsList.add(th);
    return th.id;
  }

  // ---- Chats ---------------------------------------------------------------
  @override
  Future<List<GigThread>> threads() async =>
      threadsList.where((t) => t.clientId == userId || t.workerId == userId).toList()..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));

  @override
  Future<GigThread> thread(String id) async => threadsList.firstWhere((t) => t.id == id, orElse: () => throw const NotFoundException());

  @override
  Future<GigThread?> threadForTask(String taskId, String workerId) async =>
      threadsList.where((t) => t.topic == 'task:$taskId' && t.workerId == workerId).firstOrNull;

  @override
  Future<List<GigMessage>> messages(String threadId) async => messagesList.where((m) => m.threadId == threadId).toList();

  @override
  Future<GigAttachment> uploadGigFile(Uint8List bytes, String name, GigFileKind kind, {required String contentType, int? durationMs}) async {
    if (bytes.length > 6 * 1024 * 1024) throw const ValidationException('Files must be 6 MB or smaller.');
    return GigAttachment(kind: kind, path: '$userId/${_id('file')}-$name', name: name, size: bytes.length, durationMs: durationMs);
  }

  @override
  Future<void> sendMessage(String threadId, String body, {List<GigAttachment> attachments = const []}) async {
    final t = await thread(threadId);
    if (t.clientId != userId && t.workerId != userId) throw const ValidationException('You can\'t do that.');
    if (body.trim().isEmpty && attachments.isEmpty) return;
    if (attachments.length > GigAttachment.maxPerItem) throw const ValidationException('You can add up to 5 files.');
    _scam(body);
    messagesList.add(GigMessage(id: _id('msg'), threadId: threadId, senderId: userId, body: body.trim(), createdAt: DateTime.now(), attachments: attachments));
    final i = threadsList.indexWhere((x) => x.id == threadId);
    threadsList[i] = GigThread(
      id: t.id,
      topic: t.topic,
      title: t.title,
      clientId: t.clientId,
      workerId: t.workerId,
      clientName: t.clientName,
      workerName: t.workerName,
      lastMessage: body.trim().isNotEmpty
          ? body.trim()
          : (attachments.any((a) => a.kind == GigFileKind.audio) ? '🎤 Voice note' : (attachments.any((a) => a.kind == GigFileKind.image) ? '📷 Photo' : '📎 PDF')),
      lastMessageAt: DateTime.now(),
    );
  }

  // ---- Reputation and safety -----------------------------------------------
  @override
  Future<GigUserSummary> userSummary(String uid) async {
    final mine = reviews.where((r) => r.toId == uid).toList();
    return GigUserSummary(
      userId: uid,
      name: uid == userId ? userName : (servicesList.where((s) => s.workerId == uid).firstOrNull?.workerName ?? 'A Vocation SL user'),
      rating: mine.isEmpty ? null : mine.map((r) => r.rating).reduce((a, b) => a + b) / mine.length,
      reviews: mine.length,
      doneAsWorker: tasks.where((t) => t.workerId == uid && t.status == GigTaskStatus.done).length,
      doneAsClient: tasks.where((t) => t.clientId == uid && t.status == GigTaskStatus.done).length,
    );
  }

  @override
  Future<List<GigReview>> reviewsOf(String uid) async => reviews.where((r) => r.toId == uid).toList().reversed.toList();

  @override
  Future<List<GigReview>> reviewsForTask(String taskId) async => reviews.where((r) => r.taskId == taskId).toList();

  @override
  Future<void> review(String taskId, int rating, String comment) async {
    final t = await task(taskId);
    if (t.status != GigTaskStatus.done) throw const ValidationException('You can rate once the task is marked done.');
    final String? to = userId == t.clientId ? t.workerId : (userId == t.workerId ? t.clientId : null);
    if (to == null) throw const ValidationException('Only the client and the worker can rate this task.');
    if (reviews.any((r) => r.taskId == taskId && r.fromId == userId)) throw const ValidationException('You have already done this.');
    reviews.add(GigReview(id: _id('review'), taskId: taskId, fromId: userId, fromName: userName, toId: to, rating: rating, comment: comment.trim(), createdAt: DateTime.now()));
  }

  @override
  Future<void> report(GigReportKind kind, String targetId, String title, String reason) async =>
      reports.add(GigReport(id: _id('report'), kind: kind, targetId: targetId, title: title, reporterId: userId, reason: reason, createdAt: DateTime.now()));

  // ---- Admin ---------------------------------------------------------------
  @override
  Future<List<Tender>> adminTenders() async => tendersList.reversed.toList();

  @override
  Future<void> reviewTender(String id, TenderStatus status, {String note = ''}) async {
    final i = tendersList.indexWhere((t) => t.id == id);
    if (i < 0) throw const NotFoundException();
    tendersList[i] = tendersList[i].copyWith(status: status, reviewNote: note);
  }

  @override
  Future<List<GigTask>> adminTasks() async => tasks.reversed.toList();

  @override
  Future<List<GigService>> adminServices() async => servicesList.reversed.toList();

  @override
  Future<List<GigReport>> adminReports() async => reports.reversed.toList();

  @override
  Future<void> adminRemove(GigReportKind kind, String id, {String reason = ''}) async {
    if (kind == GigReportKind.task) {
      final i = _taskIndex(id);
      tasks[i] = tasks[i].copyWith(status: GigTaskStatus.removed);
    } else if (kind == GigReportKind.service) {
      final i = servicesList.indexWhere((s) => s.id == id);
      if (i < 0) throw const NotFoundException();
      servicesList[i] = servicesList[i].copyWith(status: GigServiceStatus.removed);
    }
    for (var k = 0; k < reports.length; k++) {
      final r = reports[k];
      if (r.targetId == id) {
        reports[k] = GigReport(id: r.id, kind: r.kind, targetId: r.targetId, title: r.title, reporterId: r.reporterId, reason: r.reason, open: false, createdAt: r.createdAt);
      }
    }
  }

  @override
  Future<void> resolveReport(String id) async {
    final k = reports.indexWhere((r) => r.id == id);
    if (k < 0) return;
    final r = reports[k];
    reports[k] = GigReport(id: r.id, kind: r.kind, targetId: r.targetId, title: r.title, reporterId: r.reporterId, reason: r.reason, open: false, createdAt: r.createdAt);
  }
}
