import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/models.dart';
import '../../providers/market_providers.dart';
import '../../providers/session_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/states.dart';
import 'attachments.dart';
import 'mami_koker_screen.dart';
import 'task_screens.dart';

// ---------------------------------------------------------------------------
// Offer or edit a service
// ---------------------------------------------------------------------------

class GigServiceFormScreen extends ConsumerStatefulWidget {
  const GigServiceFormScreen({super.key, this.serviceId});
  final String? serviceId;

  @override
  ConsumerState<GigServiceFormScreen> createState() => _GigServiceFormScreenState();
}

class _GigServiceFormScreenState extends ConsumerState<GigServiceFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  String? _category;
  GigPriceUnit _unit = GigPriceUnit.job;
  String _location = '';
  bool _remote = false;
  GigServiceStatus _status = GigServiceStatus.active;
  List<GigAttachment> _files = const [];
  bool _loading = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.serviceId != null) {
      _loading = true;
      unawaited(ref.read(marketBackendProvider).service(widget.serviceId!).then((s) {
        if (!mounted) return;
        setState(() {
          _title.text = s.title;
          _description.text = s.description;
          _price.text = s.price?.toString() ?? '';
          _category = gigCategories.contains(s.category) ? s.category : 'Other';
          _unit = s.unit;
          _location = s.location;
          _remote = s.remote;
          _status = s.status == GigServiceStatus.paused ? GigServiceStatus.paused : GigServiceStatus.active;
          _files = s.attachments;
          _loading = false;
        });
      }, onError: (Object e) {
        if (mounted) {
          setState(() => _loading = false);
          showError(context, e);
        }
      }));
    } else {
      _location = ref.read(profileProvider).value?.data.location ?? '';
      if (!sierraLeoneLocations.contains(_location)) _location = '';
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_location.isEmpty && !_remote) {
      showSnack(context, 'Choose where you work, or tick "I can work remotely".', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final s = await ref.read(marketBackendProvider).saveService(GigService(
            id: widget.serviceId ?? '',
            workerId: '',
            title: _title.text,
            category: _category!,
            description: _description.text,
            price: int.tryParse(_price.text),
            unit: _unit,
            location: _location,
            remote: _remote,
            status: _status,
            attachments: _files,
          ));
      refreshGigs(ref);
      ref.invalidate(gigServiceProvider(s.id));
      if (!mounted) return;
      showSnack(context, widget.serviceId == null ? 'Service listed. You\'ll get alerts for tasks in ${s.category}.' : 'Service saved');
      context.pushReplacement('/mami-koker/service/${s.id}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.serviceId == null ? 'Offer a service' : 'Edit service')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Form(
                key: _form,
                child: ResponsiveCenter(
                  maxWidth: AppSpacing.maxReadingWidth,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
                    children: [
                      Text('Tell people what you do. You\'ll also get an alert whenever someone posts a task in your kind of work.',
                          style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _title,
                        maxLength: 120,
                        decoration: const InputDecoration(labelText: 'Your service *', hintText: 'e.g. House wiring and electrical repairs'),
                        validator: (v) => (v ?? '').trim().length < 5 ? 'Write at least 5 characters' : null,
                      ),
                      const SizedBox(height: 8),
                      GigCategoryField(value: _category, onChanged: (v) => setState(() => _category = v)),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _description,
                        minLines: 4,
                        maxLines: 10,
                        maxLength: 3000,
                        decoration: const InputDecoration(labelText: 'About your work *', hintText: 'Your experience, what you can do, your tools, when you are available'),
                        validator: (v) => (v ?? '').trim().length < 20 ? 'Add a little more detail (at least 20 characters)' : null,
                      ),
                      const SizedBox(height: 8),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: TextFormField(
                            controller: _price,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            decoration: const InputDecoration(labelText: 'Starting price', prefixText: 'SLE ', hintText: 'Optional'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<GigPriceUnit>(
                            initialValue: _unit,
                            decoration: const InputDecoration(labelText: 'Per'),
                            items: [for (final u in GigPriceUnit.values) DropdownMenuItem(value: u, child: Text(u.label))],
                            onChanged: (v) => setState(() => _unit = v ?? _unit),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: sierraLeoneLocations.contains(_location) ? _location : null,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Where you work'),
                        items: [for (final l in sierraLeoneLocations) DropdownMenuItem(value: l, child: Text(l))],
                        onChanged: (v) => setState(() => _location = v ?? ''),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _remote,
                        onChanged: (v) => setState(() => _remote = v ?? false),
                        title: const Text('I can work remotely'),
                      ),
                      const SizedBox(height: 8),
                      GigAttachmentEditor(files: _files, onChanged: (f) => setState(() => _files = f), label: 'Add photos of your work, a PDF or a voice note'),
                      if (widget.serviceId != null)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Show this service'),
                          subtitle: const Text('Turn off to pause it, e.g. when you are busy'),
                          value: _status == GigServiceStatus.active,
                          onChanged: (v) => setState(() => _status = v ? GigServiceStatus.active : GigServiceStatus.paused),
                        ),
                      const SizedBox(height: 20),
                      PrimaryButton(label: widget.serviceId == null ? 'List my service' : 'Save', icon: Icons.check_rounded, loading: _saving, onPressed: _save),
                    ],
                  ),
                ),
              ),
      );
}

// ---------------------------------------------------------------------------
// Service details
// ---------------------------------------------------------------------------

class GigServiceDetailsScreen extends ConsumerWidget {
  const GigServiceDetailsScreen({super.key, required this.serviceId});
  final String serviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gigServiceProvider(serviceId));
    final me = ref.watch(marketBackendProvider).currentUserId ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Service'), actions: [
        if (async.hasValue && async.value!.workerId == me)
          IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => context.push('/mami-koker/service/$serviceId/edit'))
        else if (async.hasValue)
          IconButton(
            tooltip: 'Report',
            icon: const Icon(Icons.flag_outlined),
            onPressed: () => reportGig(context, ref, GigReportKind.service, serviceId, async.value!.title),
          ),
      ]),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(gigServiceProvider(serviceId))),
        data: (s) => ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
            children: [
              Row(children: [
                Icon(gigIcon(s.category), color: context.colors.primary, size: 18),
                const SizedBox(width: 6),
                Text(s.category.toUpperCase(),
                    style: context.text.labelMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1)),
                if (s.status != GigServiceStatus.active) ...[const Spacer(), TagChip(s.status.label, dense: true)],
              ]),
              const SizedBox(height: 6),
              Text(s.title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(s.priceLabel, style: context.text.titleMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              InfoRow(icon: Icons.place_outlined, label: 'Works in', value: s.place),
              const SizedBox(height: 12),
              SelectableText(s.description, style: context.text.bodyLarge),
              if (s.attachments.isNotEmpty) ...[const SizedBox(height: 12), GigAttachmentList(files: s.attachments)],
              const SizedBox(height: 20),
              _PersonCard(userId: s.workerId),
              const SizedBox(height: 16),
              if (s.workerId != me && s.status == GigServiceStatus.active)
                PrimaryButton(
                  label: 'Message ${s.workerName}',
                  icon: Icons.chat_outlined,
                  onPressed: () async {
                    if (!await ensureGigTerms(context, ref)) return;
                    try {
                      final id = await ref.read(marketBackendProvider).contactService(s.id);
                      ref.invalidate(gigThreadsProvider);
                      if (context.mounted) context.push('/mami-koker/chat/$id');
                    } catch (e) {
                      if (context.mounted) showError(context, e);
                    }
                  },
                ),
              const SizedBox(height: 16),
              Text('Vocation SL does not handle payments. Agree the price in the chat, and pay only for work you have agreed.',
                  style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

String _stars(double? r) => r == null ? 'No ratings yet' : '★ ${r.toStringAsFixed(1)}';

class _PersonCard extends ConsumerWidget {
  const _PersonCard({required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(gigUserSummaryProvider(userId)).value;
    return Card(
      child: ListTile(
        leading: CircleAvatar(child: Text((s?.name ?? '?').trim().isEmpty ? '?' : s!.name.trim()[0].toUpperCase())),
        title: Text(s?.name ?? '…'),
        subtitle: Text(s == null ? '' : '${_stars(s.rating)}${s.reviews > 0 ? ' (${s.reviews})' : ''} · ${s.doneAsWorker} task${s.doneAsWorker == 1 ? '' : 's'} done'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push('/mami-koker/user/$userId'),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// A person's public Mami-Koker page
// ---------------------------------------------------------------------------

class GigUserScreen extends ConsumerWidget {
  const GigUserScreen({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(gigUserSummaryProvider(userId));
    final services = ref.watch(gigUserServicesProvider(userId)).value ?? const <GigService>[];
    final reviews = ref.watch(gigUserReviewsProvider(userId)).value ?? const <GigReview>[];
    final me = ref.watch(marketBackendProvider).currentUserId;
    return Scaffold(
      appBar: AppBar(title: const Text('Mami-Koker profile'), actions: [
        if (userId != me && summary.hasValue)
          IconButton(
            tooltip: 'Report',
            icon: const Icon(Icons.flag_outlined),
            onPressed: () => reportGig(context, ref, GigReportKind.user, userId, summary.value!.name),
          ),
      ]),
      body: summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(gigUserSummaryProvider(userId))),
        data: (s) => ResponsiveCenter(
          maxWidth: AppSpacing.maxReadingWidth,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 12, AppSpacing.gutter, 40),
            children: [
              Row(children: [
                CircleAvatar(radius: 30, child: Text(s.name.trim().isEmpty ? '?' : s.name.trim()[0].toUpperCase(), style: context.text.headlineSmall)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.name, style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    if (s.headline.isNotEmpty) Text(s.headline, style: context.text.bodyMedium),
                    if (s.location.isNotEmpty) Text(s.location, style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                  ]),
                ),
              ]),
              const SizedBox(height: 16),
              Row(children: [
                _Stat(_stars(s.rating), '${s.reviews} rating${s.reviews == 1 ? '' : 's'}'),
                _Stat('${s.doneAsWorker}', 'tasks done'),
                _Stat('${s.doneAsClient}', 'tasks hired'),
              ]),
              if (s.memberSince != null) ...[
                const SizedBox(height: 8),
                Text('On Vocation SL since ${Fmt.date(s.memberSince!)}', style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
              ],
              if (services.isNotEmpty) ...[
                const Padding(padding: EdgeInsets.only(top: 24, bottom: 8), child: SectionHeader('Services')),
                for (final x in services) GigServiceCard(service: x),
              ],
              const Padding(padding: EdgeInsets.only(top: 24, bottom: 8), child: SectionHeader('Ratings')),
              if (reviews.isEmpty)
                Text('No ratings yet.', style: context.text.bodyMedium?.copyWith(color: context.palette.muted))
              else
                for (final r in reviews)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text('${'★' * r.rating}${'☆' * (5 - r.rating)}', style: const TextStyle(color: AppColors.warning)),
                      subtitle: Text([if (r.comment.isNotEmpty) r.comment, '${r.fromName} · ${Fmt.date(r.createdAt)}'].join('\n')),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            child: Column(children: [
              Text(value, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w800), textAlign: TextAlign.center),
              Text(label, style: context.text.bodySmall?.copyWith(color: context.palette.muted), textAlign: TextAlign.center),
            ]),
          ),
        ),
      );
}

// ---------------------------------------------------------------------------
// Chat
// ---------------------------------------------------------------------------

class GigChatScreen extends ConsumerStatefulWidget {
  const GigChatScreen({super.key, required this.threadId});
  final String threadId;

  @override
  ConsumerState<GigChatScreen> createState() => _GigChatScreenState();
}

class _GigChatScreenState extends ConsumerState<GigChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  Timer? _poll;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    // New messages arrive every few seconds while the chat is open.
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => ref.invalidate(gigMessagesProvider(widget.threadId)));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _attach() async {
    if (_sending) return;
    final a = await addGigAttachment(context, ref);
    if (a == null || !mounted) return;
    setState(() => _sending = true);
    try {
      await ref.read(marketBackendProvider).sendMessage(widget.threadId, _text.text.trim(), attachments: [a]);
      _text.clear();
      ref.invalidate(gigMessagesProvider(widget.threadId));
      ref.invalidate(gigThreadsProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await ref.read(marketBackendProvider).sendMessage(widget.threadId, body);
      _text.clear();
      ref.invalidate(gigMessagesProvider(widget.threadId));
      ref.invalidate(gigThreadsProvider);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final thread = ref.watch(gigThreadProvider(widget.threadId));
    final messages = ref.watch(gigMessagesProvider(widget.threadId));
    final me = ref.watch(marketBackendProvider).currentUserId ?? '';
    final t = thread.value;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t?.otherName(me) ?? 'Chat'),
          if (t != null) Text(t.title, style: context.text.bodySmall, overflow: TextOverflow.ellipsis),
        ]),
        actions: [
          if (t?.taskId != null)
            IconButton(tooltip: 'Open the task', icon: const Icon(Icons.assignment_outlined), onPressed: () => context.push('/mami-koker/task/${t!.taskId}')),
          if (t?.serviceId != null)
            IconButton(tooltip: 'Open the service', icon: const Icon(Icons.storefront_outlined), onPressed: () => context.push('/mami-koker/service/${t!.serviceId}')),
          if (t != null)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'profile') context.push('/mami-koker/user/${t.otherId(me)}');
                if (v == 'report') reportGig(context, ref, GigReportKind.thread, t.id, 'Chat with ${t.otherName(me)}');
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'profile', child: Text('See their profile')),
                PopupMenuItem(value: 'report', child: Text('Report this chat')),
              ],
            ),
        ],
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: AppColors.warning.withValues(alpha: 0.10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text('Agree the price and payment here. Never pay a fee to get work.', style: context.text.bodySmall, textAlign: TextAlign.center),
        ),
        Expanded(
          child: messages.when(
            skipLoadingOnRefresh: true,
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(gigMessagesProvider(widget.threadId))),
            data: (list) => list.isEmpty
                ? const EmptyState(icon: Icons.chat_outlined, title: 'Say hello', message: 'Introduce yourself and agree the details of the work.')
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.all(16),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final m = list[list.length - 1 - i];
                      final mine = m.senderId == me;
                      return Align(
                        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: mine ? context.colors.primaryContainer : context.palette.surface,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              if (m.attachments.isNotEmpty) GigAttachmentList(files: m.attachments, compact: true),
                              if (m.attachments.isNotEmpty && m.body.isNotEmpty) const SizedBox(height: 6),
                              if (m.body.isNotEmpty) SelectableText(m.body),
                              const SizedBox(height: 4),
                              Text(Fmt.ago(m.createdAt), style: context.text.labelSmall?.copyWith(color: context.palette.muted)),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Row(children: [
              IconButton(tooltip: 'Add a photo, PDF or voice note', onPressed: _sending ? null : _attach, icon: const Icon(Icons.attach_file_rounded)),
              Expanded(
                child: TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 2000,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'Write a message', counterText: ''),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: _sending ? null : _send,
                icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
