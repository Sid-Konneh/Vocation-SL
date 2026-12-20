// Scholarships (see supabase/scholarships.sql). Admins and organisations post
// them; organisations' scholarships wait for admin approval and are billed
// like job posts when they go live (see scholarships_billing.sql).

DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
List<String> _strings(Object? v) => v is List ? [for (final x in v) if (x is String && x.trim().isNotEmpty) x.trim()] : const [];

enum ScholarshipLevel {
  secondary('Secondary school'),
  certificate('Certificate / Diploma'),
  undergraduate('Undergraduate'),
  masters("Master's"),
  phd('PhD'),
  shortCourse('Short course / Training'),
  other('Other');

  const ScholarshipLevel(this.label);
  final String label;

  static ScholarshipLevel parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => other);
}

enum ScholarshipFunding {
  full('Fully funded'),
  partial('Partly funded'),
  other('Other support');

  const ScholarshipFunding(this.label);
  final String label;

  static ScholarshipFunding parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => other);
}

enum ScholarshipStatus {
  pending('Waiting for approval'),
  published('Live'),
  rejected('Not approved'),
  removed('Removed');

  const ScholarshipStatus(this.label);
  final String label;

  static ScholarshipStatus parse(String? s) => values.firstWhere((v) => v.name == s, orElse: () => pending);
}

class Scholarship {
  const Scholarship({
    required this.id,
    required this.title,
    required this.provider,
    required this.level,
    required this.deadline,
    this.funding = ScholarshipFunding.full,
    this.award = '',
    this.studyLocation = '',
    this.fields = '',
    this.summary = '',
    this.description = '',
    this.eligibility = const [],
    this.documentsRequired = const [],
    this.howToApply = '',
    this.applyEmail = '',
    this.applyUrl = '',
    this.documentUrl = '',
    this.status = ScholarshipStatus.pending,
    this.reviewNote = '',
    this.postedBy,
    this.posterName = '',
    this.createdAt,
    this.publishedAt,
  });

  final String id;
  final String title;
  final String provider;
  final ScholarshipLevel level;
  final ScholarshipFunding funding;

  /// What it pays for, e.g. "Tuition, flights and a monthly stipend".
  final String award;

  /// Where students study, e.g. "Sierra Leone", "United Kingdom", "Online".
  final String studyLocation;

  /// Fields of study, free text.
  final String fields;
  final String summary;
  final String description;
  final List<String> eligibility;
  final List<String> documentsRequired;
  final String howToApply;
  final String applyEmail;
  final String applyUrl;
  final String documentUrl;
  final DateTime deadline;
  final ScholarshipStatus status;
  final String reviewNote;
  final String? postedBy;
  final String posterName;
  final DateTime? createdAt;
  final DateTime? publishedAt;

  bool get isOpen => status == ScholarshipStatus.published && deadline.isAfter(DateTime.now());

  factory Scholarship.fromJson(Map<String, dynamic> j) => Scholarship(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        provider: j['provider'] as String? ?? '',
        level: ScholarshipLevel.parse(j['level'] as String?),
        funding: ScholarshipFunding.parse(j['funding'] as String?),
        award: j['award'] as String? ?? '',
        studyLocation: j['study_location'] as String? ?? '',
        fields: j['fields'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        description: j['description'] as String? ?? '',
        eligibility: _strings(j['eligibility']),
        documentsRequired: _strings(j['documents_required']),
        howToApply: j['how_to_apply'] as String? ?? '',
        applyEmail: j['apply_email'] as String? ?? '',
        applyUrl: j['apply_url'] as String? ?? '',
        documentUrl: j['document_url'] as String? ?? '',
        deadline: _date(j['deadline']) ?? DateTime.now(),
        status: ScholarshipStatus.parse(j['status'] as String?),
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
        'provider': provider.trim(),
        'level': level.name,
        'funding': funding.name,
        'award': award.trim(),
        'study_location': studyLocation.trim(),
        'fields': fields.trim(),
        'summary': summary.trim(),
        'description': description.trim(),
        'eligibility': eligibility,
        'documents_required': documentsRequired,
        'how_to_apply': howToApply.trim(),
        'apply_email': applyEmail.trim(),
        'apply_url': applyUrl.trim(),
        'document_url': documentUrl.trim(),
        'deadline': deadline.toUtc().toIso8601String(),
        'status': publish ? 'published' : 'pending',
      };

  Scholarship copyWith({ScholarshipStatus? status, String? reviewNote}) => Scholarship.fromJson({
        ...toInsert(),
        'id': id,
        'status': (status ?? this.status).name,
        'review_note': reviewNote ?? this.reviewNote,
        'posted_by': postedBy,
        'poster_name': posterName,
        'created_at': createdAt?.toIso8601String(),
        'published_at': publishedAt?.toIso8601String(),
      });
}

/// The signed-in user's scholarship settings.
class ScholarshipSettings {
  const ScholarshipSettings({this.alerts = true, this.admin = false, this.company, this.price = 0, this.free = false, this.freePostsLeft = 0});

  /// Posting price (same as a job post), billed when the scholarship goes live.
  final num price;

  /// This organisation posts free (free-posting list or launch offer).
  final bool free;

  /// Launch-offer free posts left (jobs, tenders and scholarships together).
  final int freePostsLeft;

  /// An alert for every new scholarship (on unless switched off).
  final bool alerts;

  /// Admins can publish straight away.
  final bool admin;

  /// The organisation the user posts for; null for job seekers.
  final String? company;

  bool get canPost => admin || company != null;

  factory ScholarshipSettings.fromJson(Map<String, dynamic>? j) => ScholarshipSettings(
        alerts: j?['alerts'] as bool? ?? true,
        admin: j?['admin'] as bool? ?? false,
        company: j?['company'] as String?,
        price: j?['price'] as num? ?? 0,
        free: j?['free'] as bool? ?? false,
        freePostsLeft: (j?['free_posts_left'] as num?)?.toInt() ?? 0,
      );
}
