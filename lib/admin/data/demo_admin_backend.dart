import '../../core/errors.dart';
import '../../data/demo/demo_companies.dart';
import '../../data/demo/demo_jobs.dart';
import '../../data/demo/demo_seed.dart';
import '../../models/models.dart';
import 'admin_backend.dart';

/// In-memory admin backend for demo mode and tests. Seeded from the demo
/// data; mirrors the database rules (role levels, last-owner protection,
/// activity log for every change). Resets when the app restarts.
class DemoAdminBackend implements AdminBackend {
  DemoAdminBackend({this.role = AdminRole.owner, String? myUserId, String? myEmail})
      : myUserId = myUserId ?? demoUserId,
        myEmail = myEmail ?? demoEmail {
    final now = DateTime.now();
    final pendingCompany = Company(
      id: 'c-pending',
      name: 'Waterloo Builders Ltd',
      industry: Industry.engineering,
      location: 'Waterloo',
      about: 'Construction firm registering to hire site staff.',
      size: '11–50 employees',
      founded: 2021,
      website: '',
      brandColor: 0xFF8A5A2B,
      status: CompanyStatus.pending,
      email: 'hr@waterloo-builders.example',
      phone: '+232 77 000 222',
      address: 'Main Motor Road, Waterloo',
    );
    _companies.addAll([
      for (final c in demoCompanies) AdminCompany(company: c, members: 1, jobCount: 0, createdAt: now.subtract(const Duration(days: 120))),
      AdminCompany(company: pendingCompany, members: 1, createdAt: now.subtract(const Duration(days: 1))),
    ]);
    final byId = {for (final c in [...demoCompanies, pendingCompany]) c.id: c};
    _jobs.addAll(buildDemoJobs(now).map((j) => j.withCompany(byId[j.companyId])));
    _jobs.add(Job(
      id: 'j-pending',
      title: 'Site Foreman',
      companyId: pendingCompany.id,
      location: 'Waterloo',
      employmentType: EmploymentType.contract,
      workMode: WorkMode.onsite,
      industry: Industry.engineering,
      experienceLevel: ExperienceLevel.mid,
      salaryMin: 5000,
      salaryMax: 7000,
      postedAt: now.subtract(const Duration(hours: 20)),
      deadline: now.add(const Duration(days: 20)),
      about: 'Lead a building crew.',
      description: 'Supervise daily site work for residential projects.',
      responsibilities: const ['Supervise crew'],
      requirements: const ['3 years site experience'],
      preferred: const [],
      skills: const ['Construction'],
      benefits: const [],
      status: JobStatus.pending,
      company: pendingCompany,
    ));
    final user = buildDemoUser(now);
    _users.addAll([
      AdminUser(
        id: user.id,
        email: user.email,
        name: user.fullName,
        role: 'seeker',
        createdAt: now.subtract(const Duration(days: 60)),
        lastSeenAt: now,
        headline: user.headline,
        location: user.location,
        phone: user.phone,
        profileData: user.toJson(),
      ),
      AdminUser(id: 'u-2', email: 'mohamed.bangura@example.com', name: 'Mohamed Bangura', role: 'seeker', createdAt: now.subtract(const Duration(days: 3))),
      AdminUser(id: 'u-3', email: 'hr@waterloo-builders.example', name: 'Isatu Conteh', role: 'employer', createdAt: now.subtract(const Duration(days: 1))),
    ]);
    _apps.addAll(buildDemoApplications(now, user).map((a) => a.copyWith(job: () => _jobs.where((j) => j.id == a.jobId).firstOrNull)));
    _reports.add(Report(
      id: 'r-1',
      targetType: ReportTarget.job,
      targetId: 'j-pending',
      targetLabel: 'Site Foreman',
      reason: 'Asks for payment or fees',
      details: 'They asked me to pay SLE 200 for a uniform before the interview.',
      status: ReportStatus.open,
      reporterId: 'u-2',
      createdAt: now.subtract(const Duration(hours: 5)),
    ));
    _team.add(AdminMember(userId: this.myUserId, role: role, createdAt: now.subtract(const Duration(days: 30)), email: this.myEmail, name: user.fullName));
    for (final j in _jobs.where((j) => j.status == JobStatus.published)) {
      _invoiceFor(j, at: j.postedAt);
    }
    // A couple of sample invoices further along, so every state shows.
    if (_invoices.length >= 2) {
      final paid = _invoices[_invoices.length - 1];
      _invoices[_invoices.length - 1] = paid.copyWith(
        unitPrice: 500,
        status: InvoiceStatus.paid,
        issueDate: () => now.subtract(const Duration(days: 20)),
        dueDate: () => now.subtract(const Duration(days: 6)),
        paidAt: () => now.subtract(const Duration(days: 10)),
        paymentMethod: 'Orange Money',
        paymentReference: 'OM-48213',
      );
      final issued = _invoices[_invoices.length - 2];
      _invoices[_invoices.length - 2] = issued.copyWith(
        unitPrice: 500,
        status: InvoiceStatus.issued,
        issueDate: () => now.subtract(const Duration(days: 3)),
        dueDate: () => now.add(const Duration(days: 11)),
      );
    }
    _pages.addAll(const [
      SitePage(slug: 'help', title: 'Help & FAQs'),
      SitePage(slug: 'privacy', title: 'Privacy Policy'),
      SitePage(slug: 'terms', title: 'Terms of Use'),
    ]);
  }

  AdminRole role;
  final String myUserId;
  final String myEmail;

  final _companies = <AdminCompany>[];
  final _jobs = <Job>[];
  final _users = <AdminUser>[];
  final _apps = <JobApplication>[];
  final _reports = <Report>[];
  final _announcements = <Announcement>[];
  final _pages = <SitePage>[];
  final _team = <AdminMember>[];
  final _invoices = <Invoice>[];
  final log = <AuditEntry>[];
  PlatformSettings _settings = const PlatformSettings();
  var _seq = 0;
  var _invoiceSeq = 0;

  /// Draft invoice for a job going live, unless it already has an open one
  /// (as the database trigger does).
  Invoice? _invoiceFor(Job j, {DateTime? at}) {
    if (_invoices.any((i) => i.jobId == j.id && i.status != InvoiceStatus.voided)) return null;
    final c = j.company;
    final created = at ?? DateTime.now();
    final inv = Invoice(
      id: 'inv-${++_invoiceSeq}',
      number: 'VSL-${created.year}-${'$_invoiceSeq'.padLeft(5, '0')}',
      createdAt: created,
      jobId: j.id,
      companyId: j.companyId,
      jobTitle: j.title,
      billToName: c?.name ?? j.companyName,
      billToEmail: c?.email ?? '',
      billToAddress: [c?.address ?? '', c?.location ?? ''].where((s) => s.isNotEmpty).join(', '),
    );
    _invoices.insert(0, inv);
    return inv;
  }

  void _publishedNow(Job j) {
    final inv = _invoiceFor(j);
    if (inv != null) _log('insert', 'invoices', inv.id, inv.number, {'job_title': j.title});
  }

  void _need(AdminRole r) {
    if (!role.can(r)) throw AuthException('Your admin role (${role.label}) can\'t do that.');
  }

  void _log(String action, String type, String id, String label, [Map<String, dynamic> details = const {}]) {
    log.insert(0, AuditEntry(
      id: '${++_seq}',
      actorEmail: myEmail,
      action: action,
      targetType: type,
      targetId: id,
      details: {...details, 'label': label},
      createdAt: DateTime.now(),
    ));
  }

  Job _jobWith(Job j, {JobStatus? status, bool? featured, String? reviewNote}) => Job(
        id: j.id,
        title: j.title,
        companyId: j.companyId,
        location: j.location,
        employmentType: j.employmentType,
        workMode: j.workMode,
        industry: j.industry,
        experienceLevel: j.experienceLevel,
        salaryMin: j.salaryMin,
        salaryMax: j.salaryMax,
        postedAt: j.postedAt,
        deadline: j.deadline,
        about: j.about,
        description: j.description,
        responsibilities: j.responsibilities,
        requirements: j.requirements,
        preferred: j.preferred,
        skills: j.skills,
        benefits: j.benefits,
        applicants: j.applicants,
        featured: featured ?? j.featured,
        company: j.company,
        status: status ?? j.status,
        views: j.views,
        reviewNote: reviewNote ?? j.reviewNote,
        advertUrl: j.advertUrl,
      );

  Company _companyWith(Company c, {CompanyStatus? status, bool? verified}) => Company(
        id: c.id,
        name: c.name,
        industry: c.industry,
        location: c.location,
        about: c.about,
        size: c.size,
        founded: c.founded,
        website: c.website,
        brandColor: c.brandColor,
        verified: verified ?? c.verified,
        status: status ?? c.status,
        email: c.email,
        phone: c.phone,
        address: c.address,
        ownerId: c.ownerId,
        logoUrl: c.logoUrl,
      );

  @override
  Future<AdminRole?> myRole() async => _team.where((m) => m.userId == myUserId).firstOrNull?.role;

  @override
  Future<Map<String, dynamic>> analytics() async => {
        'generated_at': DateTime.now().toIso8601String(),
        'seekers': {'total': 120, 'new_7d': 14, 'new_30d': 60, 'active_7d': 22, 'active_30d': 70, 'returned_after_1d': 30, 'returned_after_7d': 18},
        'funnel': {'signed_up': 120, 'basics': 70, 'cv': 35, 'applied': 25, 'shortlisted': 8, 'interviewed': 4, 'hired': 1},
        'profile': {'cv': 35, 'skills': 20, 'experience': 22, 'education': 30, 'headline': 70, 'location': 80, 'phone': 75, 'photo': 15,
          'discoverable': 6, 'job_alert': 9, 'job_emails': 118, 'push': 64},
        'weekly': [
          for (var i = 0; i < 12; i++)
            {'week': DateTime.now().subtract(Duration(days: 7 * (11 - i))).toIso8601String().substring(0, 10), 'seekers': 4 + i, 'returned_1d': i ~/ 3,
              'employers': i % 3, 'jobs': i % 4, 'applications': 2 + i},
        ],
        'districts': [
          {'district': 'Freetown', 'seekers': 50, 'live_jobs': 4, 'applications': 30},
          {'district': 'Bo', 'seekers': 30, 'live_jobs': 2, 'applications': 12},
          {'district': 'Kenema', 'seekers': 12, 'live_jobs': 0, 'applications': 0},
        ],
        'industries': [
          {'industry': 'technology', 'jobs': 4, 'live_jobs': 3, 'views': 400, 'applications': 30},
          {'industry': 'healthcare', 'jobs': 2, 'live_jobs': 2, 'views': 150, 'applications': 10},
        ],
        'jobs': [
          {'id': 'j1', 'title': 'Flutter Mobile Developer', 'company': 'Sample company', 'location': 'Freetown', 'status': 'published', 'days_left': 12,
            'views': 210, 'external': false, 'apply_clicks': 0, 'external_applied': 0, 'applicants': 14, 'unanswered': 3, 'salary': true, 'matching': 9},
          {'id': 'j2', 'title': 'Registered Nurse', 'company': 'Sample clinic', 'location': 'Bo', 'status': 'published', 'days_left': -2,
            'views': 90, 'external': true, 'apply_clicks': 25, 'external_applied': 4, 'applicants': 0, 'unanswered': 0, 'salary': false, 'matching': 5},
        ],
        'job_totals': {'live': 2, 'expired_still_live': 1, 'closing_7d': 0, 'no_salary': 1, 'pending_review': 0, 'views': 300, 'in_app_views': 210,
          'in_app_applications': 14, 'external_views': 90, 'external_clicks': 25, 'external_applied': 4},
        'applications': {'total': 40, 'by_status': {'applied': 10, 'viewed': 12, 'shortlisted': 6, 'rejected': 10, 'hired': 2}, 'untouched_7d': 3,
          'median_first_reply_hours': 9.5, 'replied': 20, 'saved_not_applied': 11, 'messages_30d': 25},
        'employers': {'accounts': 12, 'companies': 6, 'no_company': 5, 'with_jobs': 4, 'with_live_jobs': 2, 'active_7d': 3, 'list': [
          {'name': 'Sample company', 'status': 'approved', 'jobs': 3, 'live_jobs': 1, 'applicants': 20, 'unanswered': 3,
            'last_seen': DateTime.now().toIso8601String(), 'created_at': DateTime.now().toIso8601String()},
        ]},
        'notifications': {'sent_30d': 300, 'unread_30d': 90, 'push_devices': {'android': 50, 'ios': 8, 'web': 6}},
        'emails': {'sent_7d': 40, 'failed_7d': 0, 'sent_30d': 200, 'failed_30d': 12, 'last_sent': DateTime.now().toIso8601String(), 'waiting': 0,
          'unsubscribed': 2, 'employer_reports_last': null},
        'revenue': {'by_status': {'paid': {'count': 6, 'total': 0}}, 'free_postings': 6, 'paid_total': 0, 'unpaid_total': 0, 'draft_total': 0},
        'referrals': {'signedUp': 2},
        'market': {
          'mami_koker': {
            'rules_accepted': 40, 'rules_accepted_7d': 6, 'alerts_on': 110, 'alerts_sent_30d': 80,
            'tasks': {'total': 12, 'new_7d': 3, 'new_30d': 12, 'open': 5, 'assigned': 2, 'done': 3, 'cancelled': 2, 'removed': 0, 'with_offers': 8,
              'open_no_offers': 2, 'open_no_offers_3d': 1, 'clients': 9, 'with_files': 4, 'with_budget': 10, 'open_budget_total': 25000,
              'median_budget': 1500, 'median_hours_to_done': 30},
            'offers': {'total': 20, 'new_7d': 5, 'sent': 9, 'accepted': 5, 'declined': 4, 'withdrawn': 2, 'workers': 11, 'median_price': 1200, 'accepted_value': 7000},
            'median_hours_to_first_offer': 4.5,
            'services': {'total': 15, 'active': 13, 'paused': 2, 'removed': 0, 'new_7d': 4, 'workers': 12, 'with_price': 8, 'with_files': 5},
            'chats': {'threads': 18, 'new_7d': 6, 'about_tasks': 10, 'about_services': 8, 'two_way': 12, 'active_7d': 7},
            'messages': {'total': 140, 'last_7d': 40, 'last_30d': 140, 'senders': 25, 'photos': 12, 'voice_notes': 6, 'pdfs': 2},
            'reviews': {'total': 4, 'average': 4.5, 'low': 0},
            'reports': {'open': 1, 'resolved': 2},
            'categories': [
              {'category': 'Plumbing', 'tasks': 4, 'open_tasks': 2, 'done': 1, 'offers': 7, 'services': 3},
              {'category': 'Electrical', 'tasks': 3, 'open_tasks': 1, 'done': 1, 'offers': 6, 'services': 4},
            ],
            'places': [{'place': 'Freetown', 'tasks': 8, 'services': 9}, {'place': 'Bo', 'tasks': 4, 'services': 4}],
            'recent_tasks': [
              {'title': 'Fix a leaking pipe', 'category': 'Plumbing', 'status': 'open', 'client_name': 'Sample client', 'budget_sle': 800,
                'offers_count': 2, 'location': 'Freetown', 'created_at': DateTime.now().toIso8601String()},
            ],
            'recent_services': [
              {'title': 'House wiring', 'category': 'Electrical', 'status': 'active', 'worker_name': 'Sample worker', 'price_sle': 500,
                'price_unit': 'job', 'location': 'Bo', 'chats': 3, 'created_at': DateTime.now().toIso8601String()},
            ],
          },
          'tenders': {
            'alerts_on': 110, 'alerts_sent_30d': 220, 'total': 4, 'new_7d': 1, 'new_30d': 4, 'pending': 1, 'live': 2, 'closed': 1,
            'closing_7d': 1, 'rejected': 0, 'removed': 0, 'from_employers': 2, 'from_admins': 2, 'issuers': 3, 'with_document': 2,
            'by_category': {'goods': 2, 'services': 2},
            'invoices': {'count': 2, 'free': 2, 'paid_total': 0, 'unpaid_total': 0},
            'list': [
              {'title': 'Supply of office furniture', 'issuer': 'Sample NGO', 'category': 'goods', 'status': 'published',
                'deadline': DateTime.now().add(const Duration(days: 10)).toIso8601String(), 'created_at': DateTime.now().toIso8601String(),
                'poster_name': 'Sample', 'company': 'Sample NGO', 'has_document': true},
            ],
          },
          'weekly': [
            for (var i = 0; i < 12; i++)
              {'week': DateTime.now().subtract(Duration(days: 7 * (11 - i))).toIso8601String().substring(0, 10), 'tasks': i % 3, 'offers': i % 4,
                'done': i % 2, 'services': i % 3, 'messages': 3 * i, 'tenders': i % 2},
          ],
        },
      };

  @override
  Future<AdminStats> stats() async {
    final now = DateTime.now();
    List<({DateTime day, int count})> series(Iterable<DateTime> dates) {
      final start = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 29));
      final counts = List<int>.filled(30, 0);
      for (final d in dates) {
        final i = DateTime(d.year, d.month, d.day).difference(start).inDays;
        if (i >= 0 && i < 30) counts[i]++;
      }
      return [for (var i = 0; i < 30; i++) (day: start.add(Duration(days: i)), count: counts[i])];
    }

    List<CountPoint> top(Iterable<String> keys) {
      final m = <String, int>{};
      for (final k in keys) {
        m[k] = (m[k] ?? 0) + 1;
      }
      final l = m.entries.map((e) => CountPoint(e.key, e.value)).toList()..sort((a, b) => b.count.compareTo(a.count));
      return l.take(8).toList();
    }

    final live = _jobs.where((j) => j.status == JobStatus.published);
    return AdminStats(
      usersTotal: _users.length,
      seekers: _users.where((u) => u.role != 'employer').length,
      employers: _users.where((u) => u.role == 'employer').length,
      suspended: _users.where((u) => u.suspended).length,
      newUsers7d: _users.where((u) => now.difference(u.createdAt).inDays < 7).length,
      companiesTotal: _companies.length,
      companiesPending: _companies.where((c) => c.company.status == CompanyStatus.pending).length,
      jobsTotal: _jobs.length,
      jobsLive: live.where((j) => !j.isClosed).length,
      jobsPending: _jobs.where((j) => j.status == JobStatus.pending).length,
      applicationsTotal: _apps.length,
      applications7d: _apps.where((a) => now.difference(a.submittedAt).inDays < 7).length,
      hires: _apps.where((a) => a.status == ApplicationStatus.hired).length,
      reportsOpen: _reports.where((r) => r.status.isOpen).length,
      jobViews: _jobs.fold(0, (s, j) => s + j.views),
      signups30d: series(_users.map((u) => u.createdAt)),
      applications30d: series(_apps.map((a) => a.submittedAt)),
      jobs30d: series(_jobs.map((j) => j.postedAt)),
      byStatus: {for (final s in ApplicationStatus.values) s.name: _apps.where((a) => a.status == s).length},
      topIndustries: top(live.map((j) => j.industry.label)),
      topLocations: top(live.map((j) => j.location)),
      topCompanies: top(_apps.map((a) => a.job?.companyName ?? '')),
      activeUsers7d: _users.where((u) => u.lastSeenAt != null && now.difference(u.lastSeenAt!).inDays < 7).length,
      companiesApproved: _companies.where((c) => c.company.status == CompanyStatus.approved).length,
      companiesRejected: _companies.where((c) => c.company.status == CompanyStatus.rejected).length,
      companiesSuspended: _companies.where((c) => c.company.status == CompanyStatus.suspended).length,
      companiesVerified: _companies.where((c) => c.company.verified).length,
      jobsDraft: _jobs.where((j) => j.status == JobStatus.draft).length,
      jobsClosed: _jobs.where((j) => j.status == JobStatus.closed || (j.status == JobStatus.published && j.isClosed)).length,
      jobsClosing7d: live.where((j) => !j.isClosed && j.deadline.difference(now).inDays < 7).length,
      jobsFeatured: live.where((j) => j.featured).length,
      avgSalary: () {
        final s = live.where((j) => j.salaryMin != null || j.salaryMax != null).map((j) => ((j.salaryMin ?? j.salaryMax!) + (j.salaryMax ?? j.salaryMin!)) / 2).toList();
        return s.isEmpty ? 0 : (s.reduce((a, b) => a + b) / s.length).round();
      }(),
      hires30d: _apps.where((a) => a.status == ApplicationStatus.hired && now.difference(a.updatedAt).inDays < 30).length,
      reportsTotal: _reports.length,
      avgResponseDays: () {
        final waits = [
          for (final a in _apps)
            if (a.history.where((e) => e.status != ApplicationStatus.applied && e.status != ApplicationStatus.withdrawn).firstOrNull case final e?)
              e.at.difference(a.submittedAt).inHours / 24,
        ];
        return waits.isEmpty ? null : waits.reduce((a, b) => a + b) / waits.length;
      }(),
      byEmploymentType: top(live.map((j) => j.employmentType.label)),
      byWorkMode: top(live.map((j) => j.workMode.label)),
      byExperience: top(live.map((j) => j.experienceLevel.label)),
      seekerLocations: top(_users.where((u) => u.role != 'employer').map((u) => u.location.isEmpty ? 'Not set' : u.location)),
      reportsByReason: top(_reports.map((r) => r.reason)),
    );
  }

  @override
  Future<List<Job>> jobs() async => List.of(_jobs);

  @override
  Future<void> setJobStatus(String jobId, JobStatus status, {String note = ''}) async {
    _need(AdminRole.moderator);
    final i = _jobs.indexWhere((j) => j.id == jobId);
    final was = _jobs[i].status;
    final reviewNote = switch (status) { JobStatus.declined || JobStatus.rejected => note, JobStatus.published => '', _ => null };
    _jobs[i] = _jobWith(_jobs[i], status: status, reviewNote: reviewNote);
    _log('update', 'jobs', jobId, _jobs[i].title, {'status': status.name, if (note.isNotEmpty) 'review_note': note});
    if (status == JobStatus.published && was != JobStatus.published) _publishedNow(_jobs[i]);
  }

  @override
  Future<void> setJobFeatured(String jobId, bool featured) async {
    _need(AdminRole.moderator);
    final i = _jobs.indexWhere((j) => j.id == jobId);
    _jobs[i] = _jobWith(_jobs[i], featured: featured);
    _log('update', 'jobs', jobId, _jobs[i].title, {'featured': featured});
  }

  @override
  Future<void> deleteJob(String jobId) async {
    _need(AdminRole.moderator);
    final j = _jobs.firstWhere((j) => j.id == jobId);
    _jobs.remove(j);
    _log('delete', 'jobs', jobId, j.title);
  }

  @override
  Future<List<AdminCompany>> companies() async => [
        for (final c in _companies)
          AdminCompany(company: c.company, members: c.members, createdAt: c.createdAt, jobCount: _jobs.where((j) => j.companyId == c.company.id).length),
      ];

  @override
  Future<void> setCompanyStatus(String companyId, CompanyStatus status) async {
    _need(AdminRole.moderator);
    final i = _companies.indexWhere((c) => c.company.id == companyId);
    final c = _companies[i];
    // The check mark is separate: see setCompanyVerified.
    _companies[i] = AdminCompany(company: _companyWith(c.company, status: status), members: c.members, createdAt: c.createdAt);
    // With job review off, approval publishes the company's waiting jobs (as the database does).
    if (status == CompanyStatus.approved && !_settings.requireJobApproval) {
      for (var k = 0; k < _jobs.length; k++) {
        if (_jobs[k].companyId == companyId && _jobs[k].status == JobStatus.pending) _jobs[k] = _jobWith(_jobs[k], status: JobStatus.published);
      }
    }
    _log('update', 'companies', companyId, c.company.name, {'status': status.name});
    if (status == CompanyStatus.approved) {
      for (final j in _jobs.where((j) => j.companyId == companyId && j.status == JobStatus.published).toList()) {
        _publishedNow(j);
      }
    }
  }

  @override
  Future<void> setCompanyVerified(String companyId, bool verified) async {
    _need(AdminRole.moderator);
    final i = _companies.indexWhere((c) => c.company.id == companyId);
    final c = _companies[i];
    _companies[i] = AdminCompany(company: _companyWith(c.company, verified: verified), members: c.members, createdAt: c.createdAt);
    _log('update', 'companies', companyId, c.company.name, {'verified': verified});
  }

  @override
  Future<List<AdminUser>> users() async => List.of(_users);

  @override
  Future<void> setUserSuspended(String userId, bool suspended, {String? reason}) async {
    _need(AdminRole.admin);
    final i = _users.indexWhere((u) => u.id == userId);
    _users[i] = _users[i].copyWith(suspended: suspended, suspendedReason: () => suspended ? reason : null);
    _log('update', 'profiles', userId, _users[i].name, {'suspended': suspended});
  }

  @override
  Future<void> deleteUser(String userId) async {
    _need(AdminRole.admin);
    if (userId == myUserId) throw const ValidationException('Use Delete account to remove your own account.');
    final u = _users.firstWhere((u) => u.id == userId);
    _users.remove(u);
    _apps.removeWhere((a) => a.userId == userId);
    _log('delete', 'users', userId, u.email);
  }

  @override
  Future<UserLoginInfo?> userLogin(String userId) async {
    _need(AdminRole.admin);
    final u = _users.where((u) => u.id == userId).firstOrNull;
    if (u == null) return null;
    _log('view', 'users', userId, u.email, {'viewed': 'sign-in details'});
    final google = u.email.endsWith('@gmail.com');
    return UserLoginInfo(
      email: u.email,
      phone: u.phone,
      providers: [google ? 'google' : 'email'],
      createdAt: u.createdAt,
      lastSignInAt: u.lastSeenAt,
      emailConfirmedAt: u.createdAt,
      identities: [(provider: google ? 'google' : 'email', email: u.email, createdAt: u.createdAt, lastSignInAt: u.lastSeenAt)],
      sessions: [
        if (u.lastSeenAt != null)
          (
            createdAt: u.lastSeenAt,
            lastActiveAt: u.lastSeenAt,
            userAgent: 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
            ip: '',
          ),
      ],
      companies: [
        for (final c in _companies.where((c) => c.company.email == u.email))
          (id: c.company.id, name: c.company.name, role: 'owner', status: c.company.status.name),
      ],
      adminRole: _team.where((m) => m.userId == userId).firstOrNull?.role,
      applications: _apps.where((a) => a.userId == userId).length,
    );
  }

  @override
  Future<List<JobApplication>> applications() async => List.of(_apps);

  @override
  Future<String> documentUrl(String storagePath) async =>
      throw const ValidationException('Files in demo mode stay on the applicant\'s device and can\'t be opened.');

  @override
  Future<List<Report>> reports() async => List.of(_reports);

  @override
  Future<void> updateReport(String reportId, ReportStatus status, {String note = ''}) async {
    _need(AdminRole.moderator);
    final i = _reports.indexWhere((r) => r.id == reportId);
    _reports[i] = _reports[i].copyWith(status: status, adminNote: note);
    _log('update', 'reports', reportId, _reports[i].targetLabel, {'status': status.name});
  }

  @override
  Future<List<Announcement>> announcements() async => List.of(_announcements);

  @override
  Future<void> saveAnnouncement(Announcement a) async {
    _need(AdminRole.admin);
    final saved = a.id.isEmpty
        ? Announcement(
            id: 'a-${++_seq}',
            title: a.title,
            body: a.body,
            audience: a.audience,
            level: a.level,
            active: a.active,
            startsAt: a.startsAt,
            endsAt: a.endsAt,
            createdAt: DateTime.now(),
          )
        : a;
    _announcements.removeWhere((x) => x.id == saved.id);
    _announcements.insert(0, saved);
    _log(a.id.isEmpty ? 'insert' : 'update', 'announcements', saved.id, saved.title);
  }

  @override
  Future<void> deleteAnnouncement(String id) async {
    _need(AdminRole.admin);
    final a = _announcements.firstWhere((x) => x.id == id);
    _announcements.remove(a);
    _log('delete', 'announcements', id, a.title);
  }

  @override
  Future<List<SitePage>> pages() async => List.of(_pages);

  @override
  Future<void> savePage(String slug, String title, String body) async {
    _need(AdminRole.admin);
    _pages.removeWhere((p) => p.slug == slug);
    _pages.add(SitePage(slug: slug, title: title, body: body, updatedAt: DateTime.now()));
    _pages.sort((a, b) => a.slug.compareTo(b.slug));
    _log('update', 'site_pages', slug, title);
  }

  @override
  Future<PlatformSettings> settings() async => _settings;

  @override
  Future<void> saveSettings(PlatformSettings s) async {
    _need(AdminRole.admin);
    _settings = s;
    _log('update', 'platform_settings', 'settings', 'Platform settings', {
      'require_company_approval': s.requireCompanyApproval,
      'require_job_approval': s.requireJobApproval,
      'maintenance': s.maintenanceEnabled,
    });
  }

  @override
  Future<List<AdminMember>> team() async => List.of(_team);

  @override
  Future<void> addMember(String email, AdminRole role) async {
    _need(AdminRole.owner);
    final u = _users.where((u) => u.email.toLowerCase() == email.trim().toLowerCase()).firstOrNull;
    if (u == null) throw const ValidationException('No account uses that email. Ask them to sign up first.');
    _team.removeWhere((m) => m.userId == u.id);
    _team.add(AdminMember(userId: u.id, role: role, createdAt: DateTime.now(), email: u.email, name: u.name));
    _log('insert', 'admins', u.id, u.email, {'role': role.name});
  }

  void _keepOwner(String changingUserId) {
    final otherOwners = _team.where((m) => m.role == AdminRole.owner && m.userId != changingUserId);
    final isOwner = _team.any((m) => m.userId == changingUserId && m.role == AdminRole.owner);
    if (isOwner && otherOwners.isEmpty) throw const ValidationException('There must always be at least one owner.');
  }

  @override
  Future<void> setMemberRole(String userId, AdminRole role) async {
    _need(AdminRole.owner);
    if (role != AdminRole.owner) _keepOwner(userId);
    final i = _team.indexWhere((m) => m.userId == userId);
    final m = _team[i];
    _team[i] = AdminMember(userId: m.userId, role: role, createdAt: m.createdAt, email: m.email, name: m.name);
    if (userId == myUserId) this.role = role;
    _log('update', 'admins', userId, m.email, {'role': role.name});
  }

  @override
  Future<void> removeMember(String userId) async {
    _need(AdminRole.owner);
    _keepOwner(userId);
    final m = _team.firstWhere((m) => m.userId == userId);
    _team.remove(m);
    _log('delete', 'admins', userId, m.email);
  }

  @override
  Future<List<Invoice>> invoices() async => List.of(_invoices);

  @override
  Future<void> saveInvoice(Invoice invoice) async {
    _need(AdminRole.admin);
    final i = _invoices.indexWhere((x) => x.id == invoice.id);
    final old = _invoices[i];
    // Same date rules as the database trigger.
    var inv = invoice;
    final today = DateTime.now();
    if (inv.status == InvoiceStatus.issued && inv.issueDate == null) inv = inv.copyWith(issueDate: () => DateTime(today.year, today.month, today.day));
    if (inv.status == InvoiceStatus.issued && inv.dueDate == null) inv = inv.copyWith(dueDate: () => inv.issueDate!.add(const Duration(days: 14)));
    if (inv.status == InvoiceStatus.paid && inv.paidAt == null) inv = inv.copyWith(paidAt: () => today);
    if (inv.status != InvoiceStatus.paid) inv = inv.copyWith(paidAt: () => null);
    _invoices[i] = inv;
    _log('update', 'invoices', inv.id, inv.number, {
      if (old.status != inv.status) 'status': inv.status.dbName,
      if (old.unitPrice != inv.unitPrice) 'unit_price': inv.unitPrice,
      if (old.total != inv.total) 'total': inv.total,
    });
  }

  @override
  Future<void> deleteInvoice(String id) async {
    _need(AdminRole.admin);
    final inv = _invoices.firstWhere((x) => x.id == id);
    _invoices.remove(inv);
    _log('delete', 'invoices', id, inv.number);
  }

  @override
  Future<List<AuditEntry>> activity({int limit = 300}) async => log.take(limit).toList();
}
