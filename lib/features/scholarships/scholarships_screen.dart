import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../admin/admin_providers.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/models.dart';
import '../../providers/core_providers.dart';
import '../../providers/scholarship_providers.dart';
import '../../widgets/alerts_bell.dart';
import '../../widgets/common.dart';
import '../../widgets/states.dart';

IconData scholarshipIcon(ScholarshipLevel l) => switch (l) {
      ScholarshipLevel.secondary => Icons.backpack_outlined,
      ScholarshipLevel.certificate => Icons.workspace_premium_outlined,
      ScholarshipLevel.undergraduate => Icons.school_outlined,
      ScholarshipLevel.masters || ScholarshipLevel.phd => Icons.history_edu_rounded,
      ScholarshipLevel.shortCourse => Icons.menu_book_rounded,
      ScholarshipLevel.other => Icons.card_giftcard_rounded,
    };

String scholarshipLink(String id) => '${AppConfig.appUrl}/#/scholarships/$id';

/// Live scholarships for students and school leavers.
class ScholarshipsScreen extends ConsumerStatefulWidget {
  const ScholarshipsScreen({super.key});

  @override
  ConsumerState<ScholarshipsScreen> createState() => _ScholarshipsScreenState();
}

class _ScholarshipsScreenState extends ConsumerState<ScholarshipsScreen> {
  ScholarshipLevel? _level;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(scholarshipsProvider);
    final canPost = ref.watch(scholarshipSettingsProvider).value?.canPost ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scholarships'),
        actions: [
          if (canPost)
            IconButton(tooltip: 'My scholarships', icon: const Icon(Icons.folder_open_outlined), onPressed: () => context.push('/scholarships/mine')),
          const AlertsBell(),
        ],
      ),
      floatingActionButton: canPost
          ? FloatingActionButton.extended(
              onPressed: () => context.push('/scholarships/new'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Post a scholarship'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(scholarshipsProvider);
          await ref.read(scholarshipsProvider.future);
        },
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 100),
            children: [
              Text(
                'Scholarships and funded courses for students in Sierra Leone, at home and abroad. '
                'You apply directly to the organisation offering the scholarship.',
                style: context.text.bodyMedium?.copyWith(color: context.palette.muted),
              ),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search scholarships, subjects or countries'),
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  ChoiceChip(label: const Text('All'), selected: _level == null, onSelected: (_) => setState(() => _level = null)),
                  for (final l in ScholarshipLevel.values) ...[
                    const SizedBox(width: 8),
                    ChoiceChip(
                      avatar: Icon(scholarshipIcon(l), size: 16),
                      label: Text(l.label),
                      selected: _level == l,
                      onSelected: (_) => setState(() => _level = _level == l ? null : l),
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: 12),
              const _ScamNotice(),
              const SizedBox(height: 12),
              async.when(
                loading: () => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
                error: (e, _) => ErrorState(error: e, compact: true, onRetry: () => ref.invalidate(scholarshipsProvider)),
                data: (all) {
                  final list = all.where((s) {
                    if (_level != null && s.level != _level) return false;
                    if (_query.isEmpty) return true;
                    return '${s.title} ${s.provider} ${s.studyLocation} ${s.fields} ${s.level.label}'.toLowerCase().contains(_query);
                  }).toList();
                  if (list.isEmpty) {
                    return EmptyState(
                      icon: Icons.school_rounded,
                      title: all.isEmpty ? 'No scholarships yet' : 'No scholarships match',
                      message: all.isEmpty
                          ? 'New scholarships will appear here, and you\'ll get an alert for each one.'
                          : 'Try another search or level.',
                    );
                  }
                  return Column(children: [for (final s in list) ScholarshipCard(scholarship: s)]);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScamNotice extends StatelessWidget {
  const _ScamNotice();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.shield_outlined, color: AppColors.warning, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Vocation SL never charges for scholarships. Never pay anyone who promises to "secure" a scholarship for you. '
              'Check the details on the organisation\'s official website before you apply.',
              style: context.text.bodySmall,
            ),
          ),
        ]),
      );
}

class ScholarshipCard extends StatelessWidget {
  const ScholarshipCard({super.key, required this.scholarship, this.showStatus = false});
  final Scholarship scholarship;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final s = scholarship;
    final soon = s.isOpen && Fmt.deadlineSoon(s.deadline);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: () => context.push('/scholarships/${s.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: context.colors.primaryContainer, borderRadius: BorderRadius.circular(12)),
              child: Icon(scholarshipIcon(s.level), color: context.colors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(s.provider, style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  TagChip(s.level.label, dense: true),
                  TagChip(s.funding.label, dense: true, color: s.funding == ScholarshipFunding.full ? AppColors.success : null),
                  if (s.studyLocation.isNotEmpty) TagChip(s.studyLocation, icon: Icons.place_outlined, dense: true),
                  TagChip(
                    s.status == ScholarshipStatus.published ? Fmt.deadline(s.deadline) : s.status.label,
                    icon: Icons.schedule_rounded,
                    dense: true,
                    color: soon || !s.isOpen ? AppColors.danger : null,
                  ),
                  if (showStatus && s.status == ScholarshipStatus.published) const TagChip('Live', dense: true, color: AppColors.success),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One scholarship: who can apply, what it pays for and how to apply.
class ScholarshipDetailsScreen extends ConsumerWidget {
  const ScholarshipDetailsScreen({super.key, required this.scholarshipId});
  final String scholarshipId;

  Future<void> _open(BuildContext context, String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) showSnack(context, 'Couldn\'t open it. The link is: $url', error: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(scholarshipProvider(scholarshipId));
    return Scaffold(
      appBar: AppBar(title: const Text('Scholarship'), actions: [
        if (async.hasValue)
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: () async {
              final s = async.value!;
              final text = 'Scholarship: ${s.title} (${s.provider}). Closes ${Fmt.date(s.deadline)}. See it on Vocation SL: ${scholarshipLink(s.id)}';
              final copied = await ref.read(shareServiceProvider).shareText(text, subject: s.title);
              if (copied && context.mounted) showSnack(context, 'Copied. Paste it into WhatsApp, SMS or email.');
            },
          ),
      ]),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(scholarshipProvider(scholarshipId))),
        data: (s) => ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
            children: [
              if (s.status != ScholarshipStatus.published)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    color: AppColors.warning.withValues(alpha: 0.10),
                    child: ListTile(
                      leading: const Icon(Icons.hourglass_top_rounded, color: AppColors.warning),
                      title: Text(s.status.label),
                      subtitle: Text(s.status == ScholarshipStatus.pending
                          ? 'The Vocation SL team checks scholarships from organisations before they go live.'
                          : (s.reviewNote.isEmpty ? 'This scholarship is not shown to others.' : s.reviewNote)),
                    ),
                  ),
                ),
              Text('${s.level.label} · ${s.funding.label}'.toUpperCase(),
                  style: context.text.labelMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1)),
              const SizedBox(height: 4),
              Text(s.title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(s.provider, style: context.text.titleMedium?.copyWith(color: context.palette.muted)),
              const SizedBox(height: 12),
              InfoRow(icon: Icons.event_busy_rounded, label: 'Closing date', value: '${Fmt.dateTime(s.deadline)} · ${Fmt.deadline(s.deadline)}'),
              if (s.studyLocation.isNotEmpty) InfoRow(icon: Icons.place_outlined, label: 'Where you study', value: s.studyLocation),
              if (s.fields.isNotEmpty) InfoRow(icon: Icons.menu_book_rounded, label: 'Subjects', value: s.fields),
              if (s.award.isNotEmpty) InfoRow(icon: Icons.payments_outlined, label: 'What it covers', value: s.award),
              if (s.summary.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(s.summary, style: context.text.bodyLarge),
              ],
              if (s.eligibility.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Who can apply', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                BulletList(s.eligibility),
              ],
              if (s.description.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Details', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                SelectableText(s.description, style: context.text.bodyMedium),
              ],
              if (s.documentsRequired.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Documents you need', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                BulletList(s.documentsRequired),
              ],
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('How to apply', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    if (s.howToApply.isNotEmpty) ...[const SizedBox(height: 6), SelectableText(s.howToApply)],
                    if (s.applyEmail.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: SelectableText(s.applyEmail, style: context.text.titleSmall?.copyWith(color: context.colors.primary))),
                        IconButton(
                          tooltip: 'Copy email',
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: s.applyEmail));
                            if (context.mounted) showSnack(context, 'Email copied');
                          },
                        ),
                      ]),
                    ],
                    const SizedBox(height: 10),
                    if (s.documentUrl.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton.icon(
                          onPressed: () => _open(context, s.documentUrl),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Open the scholarship notice'),
                        ),
                      ),
                    if (s.applyUrl.isNotEmpty)
                      PrimaryButton(label: 'Apply on their website', icon: Icons.open_in_new_rounded, onPressed: () => _open(context, s.applyUrl))
                    else if (s.applyEmail.isNotEmpty)
                      PrimaryButton(
                        label: 'Email your application',
                        icon: Icons.email_outlined,
                        onPressed: () => _open(context, 'mailto:${s.applyEmail}?subject=${Uri.encodeComponent('Application: ${s.title}')}'),
                      ),
                  ]),
                ),
              ),
              const SizedBox(height: 16),
              const _ScamNotice(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scholarships the signed-in user posted, with their approval status.
class MyScholarshipsScreen extends ConsumerWidget {
  const MyScholarshipsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(myScholarshipsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('My scholarships')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(myScholarshipsProvider);
          await ref.read(myScholarshipsProvider.future);
        },
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: mine.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(myScholarshipsProvider)),
            data: (list) => list.isEmpty
                ? ListView(children: [
                    EmptyState(
                      icon: Icons.school_rounded,
                      title: 'You haven\'t posted a scholarship',
                      message: 'Post your organisation\'s scholarships here. We check each one before it goes live.',
                      action: 'Post a scholarship',
                      onAction: () => context.push('/scholarships/new'),
                    ),
                  ])
                : ListView(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
                    children: [for (final s in list) ScholarshipCard(scholarship: s, showStatus: true)],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Posts a scholarship. Admins can publish at once; organisations wait for approval.
class ScholarshipFormScreen extends ConsumerStatefulWidget {
  const ScholarshipFormScreen({super.key});

  @override
  ConsumerState<ScholarshipFormScreen> createState() => _ScholarshipFormScreenState();
}

class _ScholarshipFormScreenState extends ConsumerState<ScholarshipFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _provider = TextEditingController();
  final _award = TextEditingController();
  final _where = TextEditingController();
  final _fields = TextEditingController();
  final _summary = TextEditingController();
  final _description = TextEditingController();
  final _eligibility = TextEditingController();
  final _documents = TextEditingController();
  final _how = TextEditingController();
  final _email = TextEditingController();
  final _url = TextEditingController();
  ScholarshipLevel _level = ScholarshipLevel.undergraduate;
  ScholarshipFunding _funding = ScholarshipFunding.full;
  DateTime? _deadline;
  String _documentUrl = '';
  String _documentName = '';
  bool _uploading = false;
  bool _saving = false;
  bool _publish = true;

  @override
  void dispose() {
    for (final c in [_title, _provider, _award, _where, _fields, _summary, _description, _eligibility, _documents, _how, _email, _url]) {
      c.dispose();
    }
    super.dispose();
  }

  static List<String> _lines(String text) =>
      text.split('\n').map((s) => s.replaceFirst(RegExp(r'^[-•*\s]+'), '').trim()).where((s) => s.isNotEmpty).toList();

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _deadline ?? now.add(const Duration(days: 30)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 730)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: _deadline == null ? const TimeOfDay(hour: 23, minute: 59) : TimeOfDay.fromDateTime(_deadline!));
    setState(() => _deadline = DateTime(d.year, d.month, d.day, t?.hour ?? 23, t?.minute ?? 59));
  }

  Future<void> _upload() async {
    try {
      final f = await ref.read(fileServiceProvider).pickDocument();
      if (f == null) return;
      setState(() => _uploading = true);
      final url = await ref.read(scholarshipBackendProvider).uploadDocument(f.bytes, f.name);
      setState(() {
        _documentUrl = url;
        _documentName = f.name;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save(bool isAdmin) async {
    if (!_form.currentState!.validate()) return;
    if (_deadline == null) {
      showSnack(context, 'Choose the closing date.', error: true);
      return;
    }
    if (_email.text.trim().isEmpty && _url.text.trim().isEmpty && _how.text.trim().isEmpty) {
      showSnack(context, 'Say how students apply: an email, a link, or instructions.', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final s = await ref.read(scholarshipBackendProvider).submit(
            Scholarship(
              id: '',
              title: _title.text,
              provider: _provider.text,
              level: _level,
              funding: _funding,
              award: _award.text,
              studyLocation: _where.text,
              fields: _fields.text,
              summary: _summary.text,
              description: _description.text,
              eligibility: _lines(_eligibility.text),
              documentsRequired: _lines(_documents.text),
              howToApply: _how.text,
              applyEmail: _email.text,
              applyUrl: _url.text,
              documentUrl: _documentUrl,
              deadline: _deadline!,
            ),
            publish: isAdmin && _publish,
          );
      ref.invalidate(scholarshipsProvider);
      ref.invalidate(myScholarshipsProvider);
      ref.invalidate(adminScholarshipsProvider);
      if (!mounted) return;
      showSnack(context, s.status == ScholarshipStatus.published ? 'Scholarship published' : 'Scholarship sent. We\'ll check it and let you know when it\'s live.');
      context.pushReplacement('/scholarships/${s.id}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(String? v, {int min = 3}) => (v ?? '').trim().length < min ? 'Required' : null;

  /// What the organisation will be billed, shown before they post.
  static String _priceNote(ScholarshipSettings? s) {
    const checked = 'The Vocation SL team checks each scholarship before it goes live.';
    if (s == null) return checked;
    if (s.free) {
      final left = s.freePostsLeft > 0 ? ' Launch offer: ${s.freePostsLeft} free posts left (jobs, tenders and scholarships together).' : '';
      return '$checked This scholarship is free for ${s.company}.$left';
    }
    return '$checked A scholarship is billed like a job post: ${s.company} gets an invoice for '
        'SLE ${_thousands(s.price.round())} + GST when it goes live.';
  }

  static String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(adminRoleProvider).value;
    final isAdmin = role != null && role.level >= 2;
    final settings = ref.watch(scholarshipSettingsProvider).value;
    final blocked = !isAdmin && settings != null && !settings.canPost;
    return Scaffold(
      appBar: AppBar(title: const Text('Post a scholarship')),
      body: Form(
        key: _form,
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
            children: [
              Text(
                isAdmin
                    ? 'You are an admin: this scholarship can go live straight away.'
                    : blocked
                        ? 'Only organisations can post scholarships. Create your employer account first.'
                        : _priceNote(settings),
                style: context.text.bodyMedium?.copyWith(color: context.palette.muted),
              ),
              const SizedBox(height: 16),
              TextFormField(controller: _title, decoration: const InputDecoration(labelText: 'Scholarship name *', hintText: 'e.g. Undergraduate Scholarship 2027'), validator: (v) => _required(v, min: 5)),
              const SizedBox(height: 12),
              TextFormField(controller: _provider, decoration: const InputDecoration(labelText: 'Organisation offering it *'), validator: _required),
              const SizedBox(height: 12),
              DropdownButtonFormField<ScholarshipLevel>(
                initialValue: _level,
                decoration: const InputDecoration(labelText: 'Level of study *'),
                items: [for (final l in ScholarshipLevel.values) DropdownMenuItem(value: l, child: Text(l.label))],
                onChanged: (v) => setState(() => _level = v ?? _level),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ScholarshipFunding>(
                initialValue: _funding,
                decoration: const InputDecoration(labelText: 'Funding *'),
                items: [for (final f in ScholarshipFunding.values) DropdownMenuItem(value: f, child: Text(f.label))],
                onChanged: (v) => setState(() => _funding = v ?? _funding),
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _award, decoration: const InputDecoration(labelText: 'What it covers', hintText: 'e.g. Tuition, books and a monthly allowance')),
              const SizedBox(height: 12),
              TextFormField(controller: _where, decoration: const InputDecoration(labelText: 'Where students study', hintText: 'e.g. Sierra Leone, United Kingdom, Online')),
              const SizedBox(height: 12),
              TextFormField(controller: _fields, decoration: const InputDecoration(labelText: 'Subjects', hintText: 'e.g. Any subject, or Nursing and Public Health')),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_busy_rounded),
                title: Text(_deadline == null ? 'Closing date *' : 'Closes ${Fmt.dateTime(_deadline!)}'),
                trailing: const Icon(Icons.edit_calendar_rounded),
                onTap: _pickDeadline,
              ),
              const SizedBox(height: 8),
              TextFormField(controller: _summary, maxLines: 3, decoration: const InputDecoration(labelText: 'Short summary', hintText: 'Who it is for and what it offers')),
              const SizedBox(height: 12),
              TextFormField(
                controller: _eligibility,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Who can apply (one per line)', hintText: 'Sierra Leonean citizen\nWASSCE with 5 credits\nAged 17 to 25'),
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _description, minLines: 4, maxLines: 12, decoration: const InputDecoration(labelText: 'Details', hintText: 'Selection process, duration, conditions')),
              const SizedBox(height: 12),
              TextFormField(
                controller: _documents,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Documents applicants need (one per line)', hintText: 'WASSCE results\nBirth certificate or ID\nRecommendation letter'),
              ),
              const SizedBox(height: 20),
              Text('How students apply', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              TextFormField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Link to apply online', hintText: 'https://'),
                validator: (v) => (v ?? '').trim().isEmpty || RegExp(r'^https?://\S+\.\S+').hasMatch(v!.trim()) ? null : 'Start the link with https://',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email for applications'),
                validator: (v) => (v ?? '').trim().isEmpty || RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v!.trim()) ? null : 'Enter a valid email',
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _how, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Other instructions', hintText: 'e.g. Collect a form at our office at ...')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _uploading ? null : _upload,
                icon: _uploading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_documentUrl.isEmpty ? Icons.upload_file_rounded : Icons.check_circle_rounded),
                label: Text(_documentUrl.isEmpty ? 'Attach the scholarship notice (PDF)' : _documentName),
              ),
              if (isAdmin) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Publish now'),
                  subtitle: const Text('Alerts go to everyone with scholarship alerts on'),
                  value: _publish,
                  onChanged: (v) => setState(() => _publish = v),
                ),
              ],
              const SizedBox(height: 20),
              PrimaryButton(
                label: isAdmin && _publish ? 'Publish scholarship' : 'Send for approval',
                icon: Icons.send_rounded,
                loading: _saving,
                onPressed: blocked ? null : () => _save(isAdmin),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
