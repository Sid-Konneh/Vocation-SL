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
import '../../providers/market_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/alerts_bell.dart';
import '../../widgets/states.dart';

IconData tenderIcon(TenderCategory c) => switch (c) {
      TenderCategory.goods => Icons.inventory_2_outlined,
      TenderCategory.works => Icons.construction_rounded,
      TenderCategory.services => Icons.handyman_outlined,
      TenderCategory.consultancy => Icons.lightbulb_outline_rounded,
    };

String tenderLink(String id) => '${AppConfig.appUrl}/#/tenders/$id';

/// Live tenders: procurement notices from NGOs, companies and government.
class TendersScreen extends ConsumerStatefulWidget {
  const TendersScreen({super.key});

  @override
  ConsumerState<TendersScreen> createState() => _TendersScreenState();
}

class _TendersScreenState extends ConsumerState<TendersScreen> {
  TenderCategory? _category;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final tenders = ref.watch(tendersProvider);
    final canPost = ref.watch(marketSettingsProvider).value?.canPostTender ?? false;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tenders'),
        actions: [
          if (canPost)
            IconButton(tooltip: 'My tenders', icon: const Icon(Icons.folder_open_outlined), onPressed: () => context.push('/tenders/mine')),
          const AlertsBell(),
        ],
      ),
      floatingActionButton: canPost
          ? FloatingActionButton.extended(
              onPressed: () => context.push('/tenders/new'),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Post a tender'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(tendersProvider);
          await ref.read(tendersProvider.future);
        },
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 100),
            children: [
              Text(
                'Supply, works, services and consultancy opportunities for businesses and consultants in Sierra Leone. '
                'Bids go straight to the organisation that issued the tender.',
                style: context.text.bodyMedium?.copyWith(color: context.palette.muted),
              ),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search tenders or organisations'),
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  ChoiceChip(label: const Text('All'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
                  for (final c in TenderCategory.values) ...[
                    const SizedBox(width: 8),
                    ChoiceChip(
                      avatar: Icon(tenderIcon(c), size: 16),
                      label: Text(c.label),
                      selected: _category == c,
                      onSelected: (_) => setState(() => _category = _category == c ? null : c),
                    ),
                  ],
                ]),
              ),
              const SizedBox(height: 12),
              const _ScamNotice(),
              const SizedBox(height: 12),
              tenders.when(
                loading: () => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
                error: (e, _) => ErrorState(error: e, compact: true, onRetry: () => ref.invalidate(tendersProvider)),
                data: (all) {
                  final list = all.where((t) {
                    if (_category != null && t.category != _category) return false;
                    if (_query.isEmpty) return true;
                    return '${t.title} ${t.issuer} ${t.location} ${t.reference}'.toLowerCase().contains(_query);
                  }).toList();
                  if (list.isEmpty) {
                    return EmptyState(
                      icon: Icons.gavel_rounded,
                      title: all.isEmpty ? 'No tenders yet' : 'No tenders match',
                      message: all.isEmpty
                          ? 'New tenders will appear here, and you\'ll get an alert for each one.'
                          : 'Try another search or category.',
                    );
                  }
                  return Column(children: [for (final t in list) TenderCard(tender: t)]);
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
              'Vocation SL never charges to see a tender. Pay tender fees only to the issuing organisation, '
              'following the instructions in its official tender document.',
              style: context.text.bodySmall,
            ),
          ),
        ]),
      );
}

class TenderCard extends StatelessWidget {
  const TenderCard({super.key, required this.tender, this.showStatus = false});
  final Tender tender;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final t = tender;
    final soon = t.isOpen && Fmt.deadlineSoon(t.deadline);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: () => context.push('/tenders/${t.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: context.colors.primaryContainer, borderRadius: BorderRadius.circular(12)),
              child: Icon(tenderIcon(t.category), color: context.colors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(t.issuer, style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  TagChip(t.category.label, dense: true),
                  if (t.location.isNotEmpty) TagChip(t.location, icon: Icons.place_outlined, dense: true),
                  TagChip(
                    t.status == TenderStatus.published ? Fmt.deadline(t.deadline) : t.status.label,
                    icon: Icons.schedule_rounded,
                    dense: true,
                    color: soon || !t.isOpen ? AppColors.danger : null,
                  ),
                  if (showStatus && t.status == TenderStatus.published) const TagChip('Live', dense: true, color: AppColors.success),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One tender: what is wanted, the documents bidders need and how to submit.
class TenderDetailsScreen extends ConsumerWidget {
  const TenderDetailsScreen({super.key, required this.tenderId});
  final String tenderId;

  Future<void> _open(BuildContext context, String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) showSnack(context, 'Couldn\'t open it. The link is: $url', error: true);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(tenderProvider(tenderId));
    return Scaffold(
      appBar: AppBar(title: const Text('Tender'), actions: [
        if (async.hasValue)
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: () async {
              final t = async.value!;
              final text = 'Tender: ${t.title} (${t.issuer}). Closes ${Fmt.date(t.deadline)}. See it on Vocation SL: ${tenderLink(t.id)}';
              final copied = await ref.read(shareServiceProvider).shareText(text, subject: t.title);
              if (copied && context.mounted) showSnack(context, 'Copied. Paste it into WhatsApp, SMS or email.');
            },
          ),
      ]),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(tenderProvider(tenderId))),
        data: (t) => ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
            children: [
              if (t.status != TenderStatus.published)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    color: AppColors.warning.withValues(alpha: 0.10),
                    child: ListTile(
                      leading: const Icon(Icons.hourglass_top_rounded, color: AppColors.warning),
                      title: Text(t.status.label),
                      subtitle: Text(t.status == TenderStatus.pending
                          ? 'The Vocation SL team checks every tender before it goes live.'
                          : (t.reviewNote.isEmpty ? 'This tender is not shown to others.' : t.reviewNote)),
                    ),
                  ),
                ),
              Text(t.category.label.toUpperCase(),
                  style: context.text.labelMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1)),
              const SizedBox(height: 4),
              Text(t.title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(t.issuer, style: context.text.titleMedium?.copyWith(color: context.palette.muted)),
              const SizedBox(height: 12),
              InfoRow(icon: Icons.event_busy_rounded, label: 'Closing date', value: '${Fmt.dateTime(t.deadline)} · ${Fmt.deadline(t.deadline)}'),
              if (t.reference.isNotEmpty) InfoRow(icon: Icons.tag_rounded, label: 'Reference', value: t.reference),
              if (t.location.isNotEmpty) InfoRow(icon: Icons.place_outlined, label: 'Location', value: t.location),
              if (t.clarificationDeadline != null)
                InfoRow(icon: Icons.help_outline_rounded, label: 'Questions by', value: Fmt.dateTime(t.clarificationDeadline!)),
              if (t.siteVisit.isNotEmpty) InfoRow(icon: Icons.directions_walk_rounded, label: 'Site visit', value: t.siteVisit),
              if (t.summary.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(t.summary, style: context.text.bodyLarge),
              ],
              if (t.description.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Details', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                SelectableText(t.description, style: context.text.bodyMedium),
              ],
              if (t.documentsRequired.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Documents bidders need', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                BulletList(t.documentsRequired),
              ],
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('How to submit', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    if (t.howToSubmit.isNotEmpty) ...[const SizedBox(height: 6), SelectableText(t.howToSubmit)],
                    if (t.submitEmail.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: SelectableText(t.submitEmail, style: context.text.titleSmall?.copyWith(color: context.colors.primary))),
                        IconButton(
                          tooltip: 'Copy email',
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: t.submitEmail));
                            if (context.mounted) showSnack(context, 'Email copied');
                          },
                        ),
                      ]),
                    ],
                    const SizedBox(height: 10),
                    if (t.documentUrl.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton.icon(
                          onPressed: () => _open(context, t.documentUrl),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('Open the tender document'),
                        ),
                      ),
                    if (t.submitUrl.isNotEmpty)
                      PrimaryButton(label: 'Open the bid link', icon: Icons.open_in_new_rounded, onPressed: () => _open(context, t.submitUrl))
                    else if (t.submitEmail.isNotEmpty)
                      PrimaryButton(
                        label: 'Email your bid',
                        icon: Icons.email_outlined,
                        onPressed: () => _open(context, 'mailto:${t.submitEmail}?subject=${Uri.encodeComponent('${t.reference.isEmpty ? '' : '${t.reference} - '}${t.title}')}'),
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

/// Tenders the signed-in user posted, with their approval status.
class MyTendersScreen extends ConsumerWidget {
  const MyTendersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(myTendersProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('My tenders')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(myTendersProvider);
          await ref.read(myTendersProvider.future);
        },
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: mine.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(myTendersProvider)),
            data: (list) => list.isEmpty
                ? ListView(children: [
                    EmptyState(
                      icon: Icons.gavel_rounded,
                      title: 'You haven\'t posted a tender',
                      message: 'Post your organisation\'s tenders here. We check each one before it goes live.',
                      action: 'Post a tender',
                      onAction: () => context.push('/tenders/new'),
                    ),
                  ])
                : ListView(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
                    children: [for (final t in list) TenderCard(tender: t, showStatus: true)],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Posts a tender. Admins can publish at once; others wait for approval.
class TenderFormScreen extends ConsumerStatefulWidget {
  const TenderFormScreen({super.key});

  @override
  ConsumerState<TenderFormScreen> createState() => _TenderFormScreenState();
}

class _TenderFormScreenState extends ConsumerState<TenderFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _issuer = TextEditingController();
  final _reference = TextEditingController();
  final _summary = TextEditingController();
  final _description = TextEditingController();
  final _documents = TextEditingController();
  final _how = TextEditingController();
  final _email = TextEditingController();
  final _url = TextEditingController();
  final _siteVisit = TextEditingController();
  TenderCategory _category = TenderCategory.goods;
  String _location = '';
  DateTime? _deadline;
  DateTime? _questionsBy;
  String _documentUrl = '';
  String _documentName = '';
  bool _uploading = false;
  bool _saving = false;
  bool _publish = true;

  @override
  void dispose() {
    for (final c in [_title, _issuer, _reference, _summary, _description, _documents, _how, _email, _url, _siteVisit]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<DateTime?> _pickDateTime(DateTime? initial) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial ?? now.add(const Duration(days: 14)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (d == null || !mounted) return null;
    final t = await showTimePicker(context: context, initialTime: initial == null ? const TimeOfDay(hour: 17, minute: 0) : TimeOfDay.fromDateTime(initial));
    return DateTime(d.year, d.month, d.day, t?.hour ?? 17, t?.minute ?? 0);
  }

  Future<void> _upload() async {
    try {
      final f = await ref.read(fileServiceProvider).pickDocument();
      if (f == null) return;
      setState(() => _uploading = true);
      final url = await ref.read(marketBackendProvider).uploadTenderDocument(f.bytes, f.name);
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
      showSnack(context, 'Say how bidders submit: an email, a link, or where to deliver the bid.', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final t = await ref.read(marketBackendProvider).submitTender(
            Tender(
              id: '',
              title: _title.text,
              issuer: _issuer.text,
              reference: _reference.text,
              category: _category,
              location: _location,
              summary: _summary.text,
              description: _description.text,
              documentsRequired: _documents.text.split('\n').map((s) => s.replaceFirst(RegExp(r'^[-•*\s]+'), '').trim()).where((s) => s.isNotEmpty).toList(),
              howToSubmit: _how.text,
              submitEmail: _email.text,
              submitUrl: _url.text,
              documentUrl: _documentUrl,
              deadline: _deadline!,
              clarificationDeadline: _questionsBy,
              siteVisit: _siteVisit.text,
            ),
            publish: isAdmin && _publish,
          );
      ref.invalidate(tendersProvider);
      ref.invalidate(myTendersProvider);
      if (!mounted) return;
      showSnack(context, t.status == TenderStatus.published ? 'Tender published' : 'Tender sent. We\'ll check it and let you know when it\'s live.');
      context.pushReplacement('/tenders/${t.id}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// What the employer will be billed, shown before they post.
  static String _priceNote(MarketSettings? s) {
    const checked = 'The Vocation SL team checks each tender before it goes live.';
    if (s == null) return checked;
    if (s.tenderFree) {
      final left = s.freePostsLeft > 0 ? ' Launch offer: ${s.freePostsLeft} free posts left (jobs, tenders and scholarships together).' : '';
      return '$checked This tender is free for ${s.tenderCompany}.$left';
    }
    return '$checked A tender is billed like a job post: ${s.tenderCompany} gets an invoice for '
        '${gigMoney(s.tenderPrice.round())} + GST when it goes live.';
  }

  String? _required(String? v, {int min = 3}) => (v ?? '').trim().length < min ? 'Required' : null;

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(adminRoleProvider).value;
    final isAdmin = role != null && role.level >= 2;
    final settings = ref.watch(marketSettingsProvider).value;
    return Scaffold(
      appBar: AppBar(title: const Text('Post a tender')),
      body: Form(
        key: _form,
        child: ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
            children: [
              Text(
                isAdmin
                    ? 'You are an admin: this tender can go live straight away, with no invoice.'
                    : settings != null && !settings.canPostTender
                        ? 'Only employers can post tenders. Create your employer account first.'
                        : _priceNote(settings),
                style: context.text.bodyMedium?.copyWith(color: context.palette.muted),
              ),
              const SizedBox(height: 16),
              TextFormField(controller: _title, decoration: const InputDecoration(labelText: 'Tender title *', hintText: 'e.g. Supply of office furniture'), validator: (v) => _required(v, min: 5)),
              const SizedBox(height: 12),
              TextFormField(controller: _issuer, decoration: const InputDecoration(labelText: 'Organisation issuing the tender *'), validator: _required),
              const SizedBox(height: 12),
              DropdownButtonFormField<TenderCategory>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category *'),
                items: [for (final c in TenderCategory.values) DropdownMenuItem(value: c, child: Text('${c.label} · ${c.hint}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _category = v ?? _category),
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _reference, decoration: const InputDecoration(labelText: 'Reference number')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _location.isEmpty ? null : _location,
                decoration: const InputDecoration(labelText: 'Location'),
                items: [
                  const DropdownMenuItem(value: 'Nationwide', child: Text('Nationwide')),
                  for (final l in sierraLeoneLocations) DropdownMenuItem(value: l, child: Text(l)),
                ],
                onChanged: (v) => setState(() => _location = v ?? ''),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_busy_rounded),
                title: Text(_deadline == null ? 'Closing date and time *' : 'Closes ${Fmt.dateTime(_deadline!)}'),
                trailing: const Icon(Icons.edit_calendar_rounded),
                onTap: () async {
                  final d = await _pickDateTime(_deadline);
                  if (d != null) setState(() => _deadline = d);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.help_outline_rounded),
                title: Text(_questionsBy == null ? 'Deadline for questions (optional)' : 'Questions by ${Fmt.dateTime(_questionsBy!)}'),
                trailing: const Icon(Icons.edit_calendar_rounded),
                onTap: () async {
                  final d = await _pickDateTime(_questionsBy);
                  if (d != null) setState(() => _questionsBy = d);
                },
              ),
              const SizedBox(height: 8),
              TextFormField(controller: _summary, maxLines: 3, decoration: const InputDecoration(labelText: 'Short summary', hintText: 'What is being bought or done')),
              const SizedBox(height: 12),
              TextFormField(controller: _description, minLines: 4, maxLines: 12, decoration: const InputDecoration(labelText: 'Details', hintText: 'Lots, quantities, specifications, eligibility')),
              const SizedBox(height: 12),
              TextFormField(
                controller: _documents,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Documents bidders need (one per line)', hintText: 'Business registration\nNRA tax clearance\nNASSIT clearance'),
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _siteVisit, decoration: const InputDecoration(labelText: 'Site visit or pre-bid meeting (optional)')),
              const SizedBox(height: 20),
              Text('How bidders submit', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email for bids'),
                validator: (v) => (v ?? '').trim().isEmpty || RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v!.trim()) ? null : 'Enter a valid email',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Link to bid online', hintText: 'https://'),
                validator: (v) => (v ?? '').trim().isEmpty || RegExp(r'^https?://\S+\.\S+').hasMatch(v!.trim()) ? null : 'Start the link with https://',
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _how, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Other instructions', hintText: 'e.g. Sealed bids to our office at ...')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _uploading ? null : _upload,
                icon: _uploading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_documentUrl.isEmpty ? Icons.upload_file_rounded : Icons.check_circle_rounded),
                label: Text(_documentUrl.isEmpty ? 'Attach the tender document (PDF)' : _documentName),
              ),
              if (isAdmin) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Publish now'),
                  subtitle: const Text('Alerts go to everyone with tender alerts on'),
                  value: _publish,
                  onChanged: (v) => setState(() => _publish = v),
                ),
              ],
              const SizedBox(height: 20),
              PrimaryButton(
                label: isAdmin && _publish ? 'Publish tender' : 'Send for approval',
                icon: Icons.send_rounded,
                loading: _saving,
                onPressed: !isAdmin && settings != null && !settings.canPostTender ? null : () => _save(isAdmin),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
