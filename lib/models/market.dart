// Tenders and Mami-Koker (tasks and services between users).
// See supabase/tenders_and_mami_koker.sql.

DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : (v is String ? int.tryParse(v) : null));
List<String> _strings(Object? v) => v is List ? [for (final x in v) if (x is String && x.trim().isNotEmpty) x.trim()] : const [];

// ---------------------------------------------------------------------------
// Tenders
// ---------------------------------------------------------------------------

enum TenderCategory {
  goods('Goods', 'Supplies and equipment'),
  works('Works', 'Construction and repairs'),
  services('Services', 'Cleaning, security, transport and more'),
  consultancy('Consultancy', 'Studies, evaluations, training and advice');

  const TenderCategory(this.label, this.hint);
  final String label;
  final String hint;

  static TenderCategory parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => services);
}

enum TenderStatus {
  pending('Waiting for approval'),
  published('Live'),
  rejected('Not approved'),
  removed('Removed');

  const TenderStatus(this.label);
  final String label;

  static TenderStatus parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => pending);
}

class Tender {
  const Tender({
    required this.id,
    required this.title,
    required this.issuer,
    required this.category,
    required this.deadline,
    this.reference = '',
    this.location = '',
    this.summary = '',
    this.description = '',
    this.documentsRequired = const [],
    this.howToSubmit = '',
    this.submitEmail = '',
    this.submitUrl = '',
    this.documentUrl = '',
    this.clarificationDeadline,
    this.siteVisit = '',
    this.status = TenderStatus.pending,
    this.reviewNote = '',
    this.postedBy,
    this.posterName = '',
    this.createdAt,
    this.publishedAt,
  });

  final String id;
  final String title;
  final String issuer;
  final String reference;
  final TenderCategory category;
  final String location;
  final String summary;
  final String description;
  final List<String> documentsRequired;
  final String howToSubmit;
  final String submitEmail;
  final String submitUrl;
  final String documentUrl;
  final DateTime deadline;
  final DateTime? clarificationDeadline;
  final String siteVisit;
  final TenderStatus status;
  final String reviewNote;
  final String? postedBy;
  final String posterName;
  final DateTime? createdAt;
  final DateTime? publishedAt;

  bool get isOpen => status == TenderStatus.published && deadline.isAfter(DateTime.now());

  factory Tender.fromJson(Map<String, dynamic> j) => Tender(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        issuer: j['issuer'] as String? ?? '',
        reference: j['reference'] as String? ?? '',
        category: TenderCategory.parse(j['category'] as String?),
        location: j['location'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        description: j['description'] as String? ?? '',
        documentsRequired: _strings(j['documents_required']),
        howToSubmit: j['how_to_submit'] as String? ?? '',
        submitEmail: j['submit_email'] as String? ?? '',
        submitUrl: j['submit_url'] as String? ?? '',
        documentUrl: j['document_url'] as String? ?? '',
        deadline: _date(j['deadline']) ?? DateTime.now(),
        clarificationDeadline: _date(j['clarification_deadline']),
        siteVisit: j['site_visit'] as String? ?? '',
        status: TenderStatus.parse(j['status'] as String?),
        reviewNote: j['review_note'] as String? ?? '',
        postedBy: j['posted_by'] as String?,
        posterName: j['poster_name'] as String? ?? '',
        createdAt: _date(j['created_at']),
        publishedAt: _date(j['published_at']),
      );

  /// Columns a poster can set (status is decided by the server).
  Map<String, dynamic> toInsert({bool publish = false}) => {
        'id': id,
        'title': title.trim(),
        'issuer': issuer.trim(),
        'reference': reference.trim(),
        'category': category.name,
        'location': location.trim(),
        'summary': summary.trim(),
        'description': description.trim(),
        'documents_required': documentsRequired,
        'how_to_submit': howToSubmit.trim(),
        'submit_email': submitEmail.trim(),
        'submit_url': submitUrl.trim(),
        'document_url': documentUrl.trim(),
        'deadline': deadline.toUtc().toIso8601String(),
        'clarification_deadline': clarificationDeadline?.toUtc().toIso8601String(),
        'site_visit': siteVisit.trim(),
        'status': publish ? 'published' : 'pending',
      };

  Tender copyWith({TenderStatus? status, String? reviewNote}) => Tender(
        id: id,
        title: title,
        issuer: issuer,
        reference: reference,
        category: category,
        location: location,
        summary: summary,
        description: description,
        documentsRequired: documentsRequired,
        howToSubmit: howToSubmit,
        submitEmail: submitEmail,
        submitUrl: submitUrl,
        documentUrl: documentUrl,
        deadline: deadline,
        clarificationDeadline: clarificationDeadline,
        siteVisit: siteVisit,
        status: status ?? this.status,
        reviewNote: reviewNote ?? this.reviewNote,
        postedBy: postedBy,
        posterName: posterName,
        createdAt: createdAt,
        publishedAt: status == TenderStatus.published ? (publishedAt ?? DateTime.now()) : publishedAt,
      );
}

// ---------------------------------------------------------------------------
// Mami-Koker
// ---------------------------------------------------------------------------

/// Kinds of work on Mami-Koker, grouped for the pickers.
const gigCategoryGroups = <String, List<String>>{
  'Office and digital': [
    'CV writing',
    'Typing and data entry',
    'Graphic design',
    'Photography and video',
    'Translation',
    'Tutoring and lessons',
    'Survey and data collection',
    'Computer help',
  ],
  'Trades and repairs': [
    'Electrical',
    'Plumbing',
    'Tailoring',
    'Phone repair',
    'Carpentry',
    'Masonry and building',
    'Painting',
    'Welding',
    'Mechanic',
    'AC and fridge repair',
    'Hair and beauty',
  ],
  'Home and errands': [
    'Cleaning',
    'Laundry',
    'Cooking and catering',
    'Delivery and errands',
    'Driving',
    'Moving help',
    'Event help',
    'Gardening',
  ],
  'Other': ['Other'],
};

final gigCategories = [for (final g in gigCategoryGroups.values) ...g];

enum GigFileKind { image, pdf, audio }

/// A photo, PDF or voice note on a task, service or chat message. Files live
/// in the private gig-files bucket; [url] is a short-lived signed link.
class GigAttachment {
  const GigAttachment({required this.kind, required this.path, this.name = '', this.size = 0, this.durationMs, this.url = ''});

  static const maxPerItem = 5;
  static const maxVoiceSeconds = 120;

  final GigFileKind kind;
  final String path;
  final String name;
  final int size;
  final int? durationMs;
  final String url;

  GigAttachment withUrl(String u) => GigAttachment(kind: kind, path: path, name: name, size: size, durationMs: durationMs, url: u);

  factory GigAttachment.fromJson(Map<String, dynamic> j) => GigAttachment(
        kind: GigFileKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => GigFileKind.pdf),
        path: j['path'] as String? ?? '',
        name: j['name'] as String? ?? '',
        size: _int(j['size']) ?? 0,
        durationMs: _int(j['duration_ms']),
      );

  Map<String, dynamic> toJson() => {'kind': kind.name, 'path': path, 'name': name, 'size': size, if (durationMs != null) 'duration_ms': durationMs};

  static List<GigAttachment> listFrom(Object? v) =>
      v is List ? [for (final x in v) if (x is Map) GigAttachment.fromJson(Map<String, dynamic>.from(x))] : const [];
}

enum GigTaskStatus {
  open('Taking offers'),
  assigned('In progress'),
  done('Done'),
  cancelled('Cancelled'),
  removed('Removed');

  const GigTaskStatus(this.label);
  final String label;

  static GigTaskStatus parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => open);
}

String gigMoney(int? sle) {
  if (sle == null) return 'Open to offers';
  final s = sle.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return 'SLE $s';
}

class GigTask {
  const GigTask({
    required this.id,
    required this.clientId,
    required this.title,
    required this.category,
    required this.description,
    required this.createdAt,
    this.clientName = '',
    this.budget,
    this.location = '',
    this.remote = false,
    this.neededBy,
    this.status = GigTaskStatus.open,
    this.workerId,
    this.offersCount = 0,
    this.doneAt,
    this.attachments = const [],
  });

  final String id;
  final String clientId;
  final String clientName;
  final String title;
  final String category;
  final String description;

  /// Budget in SLE (null: open to offers).
  final int? budget;
  final String location;
  final bool remote;
  final DateTime? neededBy;
  final GigTaskStatus status;
  final String? workerId;
  final int offersCount;
  final DateTime createdAt;
  final DateTime? doneAt;
  final List<GigAttachment> attachments;

  String get place => remote ? 'Remote' : (location.isEmpty ? 'Sierra Leone' : location);

  factory GigTask.fromJson(Map<String, dynamic> j) => GigTask(
        id: j['id'] as String,
        clientId: j['client_id'] as String,
        clientName: j['client_name'] as String? ?? '',
        title: j['title'] as String? ?? '',
        category: j['category'] as String? ?? 'Other',
        description: j['description'] as String? ?? '',
        budget: _int(j['budget_sle']),
        location: j['location'] as String? ?? '',
        remote: j['remote'] as bool? ?? false,
        neededBy: _date(j['needed_by']),
        status: GigTaskStatus.parse(j['status'] as String?),
        workerId: j['worker_id'] as String?,
        offersCount: _int(j['offers_count']) ?? 0,
        createdAt: _date(j['created_at']) ?? DateTime.now(),
        doneAt: _date(j['done_at']),
        attachments: GigAttachment.listFrom(j['attachments']),
      );

  GigTask withAttachments(List<GigAttachment> a) => GigTask(
        id: id, clientId: clientId, clientName: clientName, title: title, category: category, description: description,
        createdAt: createdAt, budget: budget, location: location, remote: remote, neededBy: neededBy, status: status,
        workerId: workerId, offersCount: offersCount, doneAt: doneAt, attachments: a);

  Map<String, dynamic> toInsert() => {
        'id': id,
        'title': title.trim(),
        'category': category,
        'description': description.trim(),
        'budget_sle': budget,
        'location': remote ? '' : location,
        'remote': remote,
        'attachments': [for (final a in attachments) a.toJson()],
        'needed_by': neededBy == null ? null : '${neededBy!.year}-${neededBy!.month.toString().padLeft(2, '0')}-${neededBy!.day.toString().padLeft(2, '0')}',
      };

  GigTask copyWith({GigTaskStatus? status, String? workerId, bool clearWorker = false, int? offersCount, DateTime? doneAt}) => GigTask(
        id: id,
        clientId: clientId,
        clientName: clientName,
        title: title,
        category: category,
        description: description,
        createdAt: createdAt,
        budget: budget,
        location: location,
        remote: remote,
        neededBy: neededBy,
        status: status ?? this.status,
        workerId: clearWorker ? null : (workerId ?? this.workerId),
        offersCount: offersCount ?? this.offersCount,
        doneAt: doneAt ?? this.doneAt,
        attachments: attachments,
      );
}

enum GigOfferStatus {
  sent('Sent'),
  accepted('Accepted'),
  declined('Not chosen'),
  withdrawn('Withdrawn');

  const GigOfferStatus(this.label);
  final String label;

  static GigOfferStatus parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => sent);
}

class GigOffer {
  const GigOffer({
    required this.id,
    required this.taskId,
    required this.workerId,
    required this.price,
    required this.message,
    required this.createdAt,
    this.workerName = '',
    this.days,
    this.status = GigOfferStatus.sent,
  });

  final String id;
  final String taskId;
  final String workerId;
  final String workerName;
  final int price;
  final int? days;
  final String message;
  final GigOfferStatus status;
  final DateTime createdAt;

  factory GigOffer.fromJson(Map<String, dynamic> j) => GigOffer(
        id: j['id'] as String,
        taskId: j['task_id'] as String,
        workerId: j['worker_id'] as String,
        workerName: j['worker_name'] as String? ?? '',
        price: _int(j['price_sle']) ?? 0,
        days: _int(j['days']),
        message: j['message'] as String? ?? '',
        status: GigOfferStatus.parse(j['status'] as String?),
        createdAt: _date(j['created_at']) ?? DateTime.now(),
      );

  GigOffer copyWith({GigOfferStatus? status}) => GigOffer(
        id: id,
        taskId: taskId,
        workerId: workerId,
        workerName: workerName,
        price: price,
        days: days,
        message: message,
        status: status ?? this.status,
        createdAt: createdAt,
      );
}

enum GigPriceUnit {
  job('per job'),
  hour('per hour'),
  day('per day');

  const GigPriceUnit(this.label);
  final String label;

  static GigPriceUnit parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => job);
}

enum GigServiceStatus {
  active('Active'),
  paused('Paused'),
  removed('Removed');

  const GigServiceStatus(this.label);
  final String label;

  static GigServiceStatus parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => active);
}

class GigService {
  const GigService({
    required this.id,
    required this.workerId,
    required this.title,
    required this.category,
    required this.description,
    this.workerName = '',
    this.price,
    this.unit = GigPriceUnit.job,
    this.location = '',
    this.remote = false,
    this.status = GigServiceStatus.active,
    this.createdAt,
    this.attachments = const [],
  });

  final String id;
  final String workerId;
  final String workerName;
  final String title;
  final String category;
  final String description;

  /// Starting price in SLE (null: ask for a price).
  final int? price;
  final GigPriceUnit unit;
  final String location;
  final bool remote;
  final GigServiceStatus status;
  final DateTime? createdAt;

  /// Photos of past work or a PDF (a portfolio).
  final List<GigAttachment> attachments;

  String get priceLabel => price == null ? 'Ask for a price' : 'From ${gigMoney(price)} ${unit.label}';
  String get place => remote ? (location.isEmpty ? 'Remote' : '$location or remote') : (location.isEmpty ? 'Sierra Leone' : location);

  factory GigService.fromJson(Map<String, dynamic> j) => GigService(
        id: j['id'] as String,
        workerId: j['worker_id'] as String,
        workerName: j['worker_name'] as String? ?? '',
        title: j['title'] as String? ?? '',
        category: j['category'] as String? ?? 'Other',
        description: j['description'] as String? ?? '',
        price: _int(j['price_sle']),
        unit: GigPriceUnit.parse(j['price_unit'] as String?),
        location: j['location'] as String? ?? '',
        remote: j['remote'] as bool? ?? false,
        status: GigServiceStatus.parse(j['status'] as String?),
        createdAt: _date(j['created_at']),
        attachments: GigAttachment.listFrom(j['attachments']),
      );

  GigService withAttachments(List<GigAttachment> a) => GigService(
        id: id, workerId: workerId, workerName: workerName, title: title, category: category, description: description,
        price: price, unit: unit, location: location, remote: remote, status: status, createdAt: createdAt, attachments: a);

  Map<String, dynamic> toWrite() => {
        'id': id,
        'title': title.trim(),
        'category': category,
        'description': description.trim(),
        'price_sle': price,
        'price_unit': unit.name,
        'location': location,
        'remote': remote,
        'attachments': [for (final a in attachments) a.toJson()],
        'status': status == GigServiceStatus.removed ? GigServiceStatus.paused.name : status.name,
      };

  GigService copyWith({GigServiceStatus? status}) => GigService(
        id: id,
        workerId: workerId,
        workerName: workerName,
        title: title,
        category: category,
        description: description,
        price: price,
        unit: unit,
        location: location,
        remote: remote,
        status: status ?? this.status,
        createdAt: createdAt,
        attachments: attachments,
      );
}

/// A conversation between a client and a worker about a task or a service.
class GigThread {
  const GigThread({
    required this.id,
    required this.topic,
    required this.clientId,
    required this.workerId,
    required this.lastMessageAt,
    this.title = '',
    this.clientName = '',
    this.workerName = '',
    this.lastMessage = '',
  });

  final String id;

  /// `task:ID` or `service:ID`.
  final String topic;
  final String title;
  final String clientId;
  final String workerId;
  final String clientName;
  final String workerName;
  final String lastMessage;
  final DateTime lastMessageAt;

  String? get taskId => topic.startsWith('task:') ? topic.substring(5) : null;
  String? get serviceId => topic.startsWith('service:') ? topic.substring(8) : null;

  String otherId(String me) => me == clientId ? workerId : clientId;
  String otherName(String me) => me == clientId ? workerName : clientName;

  factory GigThread.fromJson(Map<String, dynamic> j) => GigThread(
        id: j['id'] as String,
        topic: j['topic'] as String? ?? '',
        title: j['title'] as String? ?? '',
        clientId: j['client_id'] as String,
        workerId: j['worker_id'] as String,
        clientName: j['client_name'] as String? ?? '',
        workerName: j['worker_name'] as String? ?? '',
        lastMessage: j['last_message'] as String? ?? '',
        lastMessageAt: _date(j['last_message_at']) ?? DateTime.now(),
      );
}

class GigMessage {
  const GigMessage({required this.id, required this.threadId, required this.senderId, required this.body, required this.createdAt, this.attachments = const []});

  final String id;
  final String threadId;
  final String senderId;
  final String body;
  final DateTime createdAt;
  final List<GigAttachment> attachments;

  GigMessage withAttachments(List<GigAttachment> a) =>
      GigMessage(id: id, threadId: threadId, senderId: senderId, body: body, createdAt: createdAt, attachments: a);

  factory GigMessage.fromJson(Map<String, dynamic> j) => GigMessage(
        id: j['id'] as String,
        threadId: j['thread_id'] as String,
        senderId: j['sender_id'] as String,
        body: j['body'] as String? ?? '',
        createdAt: _date(j['created_at']) ?? DateTime.now(),
        attachments: GigAttachment.listFrom(j['attachments']),
      );
}

class GigReview {
  const GigReview({
    required this.id,
    required this.taskId,
    required this.fromId,
    required this.toId,
    required this.rating,
    required this.createdAt,
    this.fromName = '',
    this.comment = '',
  });

  final String id;
  final String taskId;
  final String fromId;
  final String fromName;
  final String toId;
  final int rating;
  final String comment;
  final DateTime createdAt;

  factory GigReview.fromJson(Map<String, dynamic> j) => GigReview(
        id: j['id'] as String,
        taskId: j['task_id'] as String,
        fromId: j['from_id'] as String,
        fromName: j['from_name'] as String? ?? '',
        toId: j['to_id'] as String,
        rating: _int(j['rating']) ?? 0,
        comment: j['comment'] as String? ?? '',
        createdAt: _date(j['created_at']) ?? DateTime.now(),
      );
}

/// Someone's Mami-Koker record, shown on their public page.
class GigUserSummary {
  const GigUserSummary({
    required this.userId,
    required this.name,
    this.location = '',
    this.headline = '',
    this.rating,
    this.reviews = 0,
    this.doneAsWorker = 0,
    this.doneAsClient = 0,
    this.memberSince,
  });

  final String userId;
  final String name;
  final String location;
  final String headline;
  final double? rating;
  final int reviews;
  final int doneAsWorker;
  final int doneAsClient;
  final DateTime? memberSince;

  factory GigUserSummary.fromJson(Map<String, dynamic> j) => GigUserSummary(
        userId: j['user_id'] as String,
        name: j['name'] as String? ?? '',
        location: j['location'] as String? ?? '',
        headline: j['headline'] as String? ?? '',
        rating: (j['rating'] as num?)?.toDouble(),
        reviews: _int(j['reviews']) ?? 0,
        doneAsWorker: _int(j['done_as_worker']) ?? 0,
        doneAsClient: _int(j['done_as_client']) ?? 0,
        memberSince: _date(j['member_since']),
      );
}

enum GigReportKind { task, service, user, thread }

class GigReport {
  const GigReport({
    required this.id,
    required this.kind,
    required this.targetId,
    required this.reason,
    required this.createdAt,
    this.title = '',
    this.reporterId = '',
    this.open = true,
  });

  final String id;
  final GigReportKind kind;
  final String targetId;
  final String title;
  final String reporterId;
  final String reason;
  final bool open;
  final DateTime createdAt;

  factory GigReport.fromJson(Map<String, dynamic> j) => GigReport(
        id: j['id'] as String,
        kind: GigReportKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => GigReportKind.task),
        targetId: j['target_id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        reporterId: j['reporter_id'] as String? ?? '',
        reason: j['reason'] as String? ?? '',
        open: (j['status'] as String? ?? 'open') == 'open',
        createdAt: _date(j['created_at']) ?? DateTime.now(),
      );
}

/// The signed-in user's Tenders and Mami-Koker settings.
class MarketSettings {
  const MarketSettings({
    this.tenderAlerts = true,
    this.gigAlerts = true,
    this.acceptedGigTerms = false,
    this.tenderAdmin = false,
    this.tenderCompany,
    this.tenderPrice = 0,
    this.tenderFree = false,
    this.freePostsLeft = 0,
  });

  /// An alert for every new tender (on unless switched off in settings).
  final bool tenderAlerts;

  /// An alert for every new Mami-Koker task (on unless switched off).
  final bool gigAlerts;
  final bool acceptedGigTerms;

  /// Admins can publish tenders straight away (not invoiced).
  final bool tenderAdmin;

  /// The employer company the user posts tenders for; null for job seekers.
  final String? tenderCompany;

  /// Price of a tender listing before GST (same as a job post).
  final num tenderPrice;

  /// The next tender is free (launch offer or a free-posting employer).
  final bool tenderFree;
  final int freePostsLeft;

  /// Only employers and admins can post tenders.
  bool get canPostTender => tenderAdmin || tenderCompany != null;

  factory MarketSettings.fromJson(Map<String, dynamic>? j) => MarketSettings(
        tenderAlerts: j?['tender_alerts'] as bool? ?? true,
        gigAlerts: j?['gig_alerts'] as bool? ?? true,
        acceptedGigTerms: j?['gig_terms_at'] != null,
        tenderAdmin: j?['tender_admin'] as bool? ?? false,
        tenderCompany: j?['tender_company'] as String?,
        tenderPrice: j?['tender_price'] as num? ?? 0,
        tenderFree: j?['tender_free'] as bool? ?? false,
        freePostsLeft: (j?['free_posts_left'] as num?)?.toInt() ?? 0,
      );

  MarketSettings copyWith({bool? tenderAlerts, bool? gigAlerts, bool? acceptedGigTerms}) => MarketSettings(
        tenderAlerts: tenderAlerts ?? this.tenderAlerts,
        gigAlerts: gigAlerts ?? this.gigAlerts,
        acceptedGigTerms: acceptedGigTerms ?? this.acceptedGigTerms,
        tenderAdmin: tenderAdmin,
        tenderCompany: tenderCompany,
        tenderPrice: tenderPrice,
        tenderFree: tenderFree,
        freePostsLeft: freePostsLeft,
      );
}
