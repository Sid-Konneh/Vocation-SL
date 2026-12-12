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

final _digits = FilteringTextInputFormatter.digitsOnly;

/// Asks why something should be reviewed, then files a report.
Future<void> reportGig(BuildContext context, WidgetRef ref, GigReportKind kind, String id, String title) async {
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Report to Vocation SL'),
      content: TextField(
        controller: reason,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(hintText: 'What is wrong? e.g. asked me to pay a fee, fake, rude, illegal work'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Send report')),
      ],
    ),
  );
  if (ok != true || reason.text.trim().length < 3) return;
  try {
    await ref.read(marketBackendProvider).report(kind, id, title, reason.text);
    if (context.mounted) showSnack(context, 'Thank you. Our team will look at it.');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Rate the other person once a task is done.
Future<void> rateGig(BuildContext context, WidgetRef ref, GigTask task, String otherName) async {
  var rating = 5;
  final comment = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('Rate $otherName'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                tooltip: '$i out of 5',
                icon: Icon(i <= rating ? Icons.star_rounded : Icons.star_outline_rounded, color: AppColors.warning, size: 32),
                onPressed: () => set(() => rating = i),
              ),
          ]),
          TextField(controller: comment, maxLines: 3, maxLength: 500, decoration: const InputDecoration(hintText: 'A few words about how it went (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Send rating')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  try {
    await ref.read(marketBackendProvider).review(task.id, rating, comment.text);
    ref.invalidate(gigTaskReviewsProvider(task.id));
    if (context.mounted) showSnack(context, 'Rating sent');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Opens the chat between the client and a worker on a task.
Future<void> openTaskChat(BuildContext context, WidgetRef ref, String taskId, String workerId) async {
  try {
    final th = await ref.read(marketBackendProvider).threadForTask(taskId, workerId);
    if (!context.mounted) return;
    if (th == null) {
      showSnack(context, 'The chat isn\'t ready yet. Pull down to refresh and try again.', error: true);
      return;
    }
    context.push('/mami-koker/chat/${th.id}');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// ---------------------------------------------------------------------------
// Post a task
// ---------------------------------------------------------------------------

class GigTaskFormScreen extends ConsumerStatefulWidget {
  const GigTaskFormScreen({super.key});

  @override
  ConsumerState<GigTaskFormScreen> createState() => _GigTaskFormScreenState();
}

class _GigTaskFormScreenState extends ConsumerState<GigTaskFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _budget = TextEditingController();
  String? _category;
  String _location = '';
  bool _remote = false;
  DateTime? _neededBy;
  List<GigAttachment> _files = const [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _location = ref.read(profileProvider).value?.data.location ?? '';
    if (!sierraLeoneLocations.contains(_location)) _location = '';
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _budget.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (!_remote && _location.isEmpty) {
      showSnack(context, 'Choose where the work is, or tick "Can be done remotely".', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final t = await ref.read(marketBackendProvider).postTask(GigTask(
            id: '',
            clientId: '',
            title: _title.text,
            category: _category!,
            description: _description.text,
            createdAt: DateTime.now(),
            budget: int.tryParse(_budget.text),
            location: _location,
            remote: _remote,
            neededBy: _neededBy,
            attachments: _files,
          ));
      refreshGigs(ref);
      if (!mounted) return;
      showSnack(context, 'Task posted. People who do this work will be alerted.');
      context.pushReplacement('/mami-koker/task/${t.id}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Post a task')),
        body: Form(
          key: _form,
          child: ResponsiveCenter(
            maxWidth: AppSpacing.maxReadingWidth,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
              children: [
                Text('Describe the work. People who do it will send you offers with their price.',
                    style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _title,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'What do you need done? *', hintText: 'e.g. Fix a leaking kitchen tap'),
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
                  decoration: const InputDecoration(labelText: 'Details *', hintText: 'What exactly, how much, any materials, when'),
                  validator: (v) => (v ?? '').trim().length < 20 ? 'Add a little more detail (at least 20 characters)' : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _budget,
                  keyboardType: TextInputType.number,
                  inputFormatters: [_digits],
                  decoration: const InputDecoration(labelText: 'Your budget (SLE)', hintText: 'Leave empty to ask for offers', prefixText: 'SLE '),
                  validator: (v) => (v ?? '').isEmpty || (int.tryParse(v!) ?? 0) > 0 ? null : 'Enter an amount, or leave it empty',
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _remote,
                  onChanged: (v) => setState(() => _remote = v ?? false),
                  title: const Text('Can be done remotely'),
                  subtitle: const Text('e.g. typing, design or translation'),
                ),
                if (!_remote)
                  DropdownButtonFormField<String>(
                    initialValue: _location.isEmpty ? null : _location,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Where is the work? *'),
                    items: [for (final l in sierraLeoneLocations) DropdownMenuItem(value: l, child: Text(l))],
                    onChanged: (v) => setState(() => _location = v ?? ''),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_rounded),
                  title: Text(_neededBy == null ? 'Needed by (optional)' : 'Needed by ${Fmt.date(_neededBy!)}'),
                  trailing: _neededBy == null
                      ? const Icon(Icons.edit_calendar_rounded)
                      : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _neededBy = null)),
                  onTap: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(context: context, initialDate: now.add(const Duration(days: 3)), firstDate: now, lastDate: now.add(const Duration(days: 180)));
                    if (d != null) setState(() => _neededBy = d);
                  },
                ),
                const SizedBox(height: 8),
                GigAttachmentEditor(files: _files, onChanged: (f) => setState(() => _files = f), label: 'Add a photo, PDF or voice note'),
                const SizedBox(height: 12),
                Text('Don\'t put your phone number here. You can share it in the chat with the person you choose.',
                    style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 20),
                PrimaryButton(label: 'Post task', icon: Icons.send_rounded, loading: _saving, onPressed: _save),
              ],
            ),
          ),
        ),
      );
}

// ---------------------------------------------------------------------------
// Task details
// ---------------------------------------------------------------------------

class GigTaskDetailsScreen extends ConsumerWidget {
  const GigTaskDetailsScreen({super.key, required this.taskId});
  final String taskId;

  Future<void> _run(BuildContext context, WidgetRef ref, Future<void> Function() action, String done) async {
    try {
      await action();
      refreshGigs(ref);
      if (context.mounted) showSnack(context, done);
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _sendOffer(BuildContext context, WidgetRef ref, GigTask task) async {
    if (!await ensureGigTerms(context, ref) || !context.mounted) return;
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _OfferSheet(task: task),
    );
    if (sent == true) {
      refreshGigs(ref);
      if (context.mounted) showSnack(context, 'Offer sent. You can chat with the client in My activity.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gigTaskProvider(taskId));
    final me = ref.watch(marketBackendProvider).currentUserId ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Task'), actions: [
        if (async.hasValue && async.value!.clientId != me)
          IconButton(
            tooltip: 'Report',
            icon: const Icon(Icons.flag_outlined),
            onPressed: () => reportGig(context, ref, GigReportKind.task, taskId, async.value!.title),
          ),
      ]),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(error: e, onRetry: () => ref.invalidate(gigTaskProvider(taskId))),
        data: (t) {
          final isClient = t.clientId == me;
          final offers = ref.watch(gigOffersProvider(taskId));
          final reviews = ref.watch(gigTaskReviewsProvider(taskId)).value ?? const <GigReview>[];
          final myReview = reviews.where((r) => r.fromId == me).firstOrNull;
          return RefreshIndicator(
            onRefresh: () async {
              refreshGigs(ref);
              await ref.read(gigTaskProvider(taskId).future);
            },
            child: ResponsiveCenter(
              maxWidth: AppSpacing.maxReadingWidth,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 40),
                children: [
                  Row(children: [
                    Icon(gigIcon(t.category), color: context.colors.primary, size: 18),
                    const SizedBox(width: 6),
                    Text(t.category.toUpperCase(),
                        style: context.text.labelMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1)),
                    const Spacer(),
                    TagChip(t.status.label, dense: true, color: t.status == GigTaskStatus.done ? AppColors.success : null),
                  ]),
                  const SizedBox(height: 6),
                  Text(t.title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(gigMoney(t.budget), style: context.text.titleLarge?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  InfoRow(icon: t.remote ? Icons.wifi_rounded : Icons.place_outlined, label: 'Where', value: t.place),
                  if (t.neededBy != null) InfoRow(icon: Icons.event_rounded, label: 'Needed by', value: Fmt.date(t.neededBy!)),
                  InkWell(
                    onTap: () => context.push('/mami-koker/user/${t.clientId}'),
                    child: InfoRow(icon: Icons.person_outline_rounded, label: 'Posted by', value: '${isClient ? 'You' : t.clientName} · ${Fmt.ago(t.createdAt)}'),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(t.description, style: context.text.bodyLarge),
                  if (t.attachments.isNotEmpty) ...[const SizedBox(height: 12), GigAttachmentList(files: t.attachments)],
                  const SizedBox(height: 20),
                  if (isClient)
                    _ClientPanel(task: t, offers: offers, run: (a, d) => _run(context, ref, a, d))
                  else
                    _WorkerPanel(task: t, me: me, offers: offers, onOffer: () => _sendOffer(context, ref, t), run: (a, d) => _run(context, ref, a, d)),
                  if (t.status == GigTaskStatus.done && (isClient || t.workerId == me)) ...[
                    const SizedBox(height: 16),
                    if (myReview == null)
                      PrimaryButton(
                        label: isClient ? 'Rate the worker' : 'Rate the client',
                        icon: Icons.star_rounded,
                        onPressed: () => rateGig(
                          context,
                          ref,
                          t,
                          isClient ? (offers.value?.where((o) => o.workerId == t.workerId).firstOrNull?.workerName ?? 'the worker') : t.clientName,
                        ),
                      )
                    else
                      Text('You rated ${myReview.rating} out of 5. Thank you.', style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                  ],
                  const SizedBox(height: 24),
                  Text('Vocation SL does not handle payments. Agree the price and how you will pay in the chat, and never pay a fee to get work.',
                      style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ClientPanel extends ConsumerWidget {
  const _ClientPanel({required this.task, required this.offers, required this.run});
  final GigTask task;
  final AsyncValue<List<GigOffer>> offers;
  final Future<void> Function(Future<void> Function() action, String done) run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backend = ref.read(marketBackendProvider);
    final t = task;
    final chosen = offers.value?.where((o) => o.status == GigOfferStatus.accepted).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (t.status == GigTaskStatus.assigned && chosen != null) ...[
        Text('Your worker', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        _OfferCard(offer: chosen),
        const SizedBox(height: 8),
        PrimaryButton(label: 'Message ${chosen.workerName}', icon: Icons.chat_outlined, onPressed: () => openTaskChat(context, ref, t.id, chosen.workerId)),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () async {
            if (await confirmDialog(context, title: 'Mark as done?', message: 'Do this when the work is finished. You can then rate each other.', confirmLabel: 'Mark done')) {
              await run(() => backend.setTaskStatus(t.id, GigTaskStatus.done), 'Task marked done');
            }
          },
          icon: const Icon(Icons.task_alt_rounded),
          label: const Text('Mark as done'),
        ),
        TextButton(
          onPressed: () async {
            if (await confirmDialog(context, title: 'Reopen for offers?', message: 'Use this if ${chosen.workerName} can\'t do the work. They will be told.', confirmLabel: 'Reopen')) {
              await run(() => backend.setTaskStatus(t.id, GigTaskStatus.open), 'Task reopened for offers');
            }
          },
          child: const Text('Worker can\'t do it? Reopen for offers'),
        ),
      ],
      if (t.status == GigTaskStatus.open) ...[
        Text('Offers', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        offers.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorState(error: e, compact: true, onRetry: () => ref.invalidate(gigOffersProvider(t.id))),
          data: (list) {
            final live = list.where((o) => o.status == GigOfferStatus.sent).toList();
            if (live.isEmpty) {
              return Text('No offers yet. People who do this work have been alerted.',
                  style: context.text.bodyMedium?.copyWith(color: context.palette.muted));
            }
            return Column(children: [
              for (final o in live)
                _OfferCard(
                  offer: o,
                  actions: [
                    TextButton(onPressed: () => openTaskChat(context, ref, t.id, o.workerId), child: const Text('Message')),
                    TextButton(onPressed: () => run(() => backend.declineOffer(o.id), 'Offer declined'), child: const Text('Decline')),
                    FilledButton(
                      onPressed: () async {
                        if (await confirmDialog(context,
                            title: 'Choose ${o.workerName}?',
                            message: 'Other offers will be declined. Agree the details and payment with ${o.workerName} in the chat.',
                            confirmLabel: 'Choose')) {
                          await run(() => backend.acceptOffer(o.id), 'You chose ${o.workerName}');
                        }
                      },
                      child: const Text('Choose'),
                    ),
                  ],
                ),
            ]);
          },
        ),
      ],
      if (t.status == GigTaskStatus.open || t.status == GigTaskStatus.assigned) ...[
        const SizedBox(height: 12),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          onPressed: () async {
            if (await confirmDialog(context, title: 'Cancel this task?', message: 'It will be taken down and can\'t be reopened.', confirmLabel: 'Cancel task', destructive: true)) {
              await run(() => backend.setTaskStatus(t.id, GigTaskStatus.cancelled), 'Task cancelled');
            }
          },
          icon: const Icon(Icons.cancel_outlined),
          label: const Text('Cancel task'),
        ),
      ],
    ]);
  }
}

class _WorkerPanel extends ConsumerWidget {
  const _WorkerPanel({required this.task, required this.me, required this.offers, required this.onOffer, required this.run});
  final GigTask task;
  final String me;
  final AsyncValue<List<GigOffer>> offers;
  final VoidCallback onOffer;
  final Future<void> Function(Future<void> Function() action, String done) run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = task;
    final mine = offers.value?.where((o) => o.workerId == me).firstOrNull;
    if (offers.isLoading && !offers.hasValue) return const Center(child: CircularProgressIndicator());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (mine != null) ...[
        Text(t.workerId == me ? 'You were chosen for this task' : 'Your offer',
            style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: t.workerId == me ? AppColors.success : null)),
        const SizedBox(height: 8),
        _OfferCard(offer: mine),
        const SizedBox(height: 8),
        PrimaryButton(label: 'Message ${t.clientName}', icon: Icons.chat_outlined, onPressed: () => openTaskChat(context, ref, t.id, me)),
        if (mine.status == GigOfferStatus.sent)
          TextButton(
            onPressed: () => run(() => ref.read(marketBackendProvider).withdrawOffer(mine.id), 'Offer withdrawn'),
            child: const Text('Withdraw my offer'),
          ),
      ] else if (t.status == GigTaskStatus.open)
        PrimaryButton(label: 'Send an offer', icon: Icons.local_offer_outlined, onPressed: onOffer)
      else
        Text('This task is no longer taking offers.', style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
    ]);
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer, this.actions = const []});
  final GigOffer offer;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final o = offer;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: InkWell(
                onTap: () => context.push('/mami-koker/user/${o.workerId}'),
                child: Text(o.workerName, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
              ),
            ),
            Text(gigMoney(o.price), style: context.text.titleMedium?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 2),
          Text(
            [if (o.days != null) '${o.days} day${o.days == 1 ? '' : 's'}', Fmt.ago(o.createdAt), if (o.status != GigOfferStatus.sent) o.status.label].join(' · '),
            style: context.text.bodySmall?.copyWith(color: context.palette.muted),
          ),
          const SizedBox(height: 8),
          Text(o.message),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
          ],
        ]),
      ),
    );
  }
}

class _OfferSheet extends ConsumerStatefulWidget {
  const _OfferSheet({required this.task});
  final GigTask task;

  @override
  ConsumerState<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends ConsumerState<_OfferSheet> {
  final _form = GlobalKey<FormState>();
  late final _price = TextEditingController(text: widget.task.budget?.toString() ?? '');
  final _days = TextEditingController();
  final _message = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _price.dispose();
    _days.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref.read(marketBackendProvider).sendOffer(widget.task.id, int.parse(_price.text), int.tryParse(_days.text), _message.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Send an offer', style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(widget.task.title, style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 16),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: TextFormField(
                      controller: _price,
                      keyboardType: TextInputType.number,
                      inputFormatters: [_digits],
                      decoration: const InputDecoration(labelText: 'Your price *', prefixText: 'SLE '),
                      validator: (v) => (int.tryParse(v ?? '') ?? 0) > 0 ? null : 'Enter your price',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _days,
                      keyboardType: TextInputType.number,
                      inputFormatters: [_digits],
                      decoration: const InputDecoration(labelText: 'Days to finish'),
                      validator: (v) => (v ?? '').isEmpty || ((int.tryParse(v!) ?? 0) >= 1 && int.parse(v) <= 365) ? null : '1 to 365',
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _message,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: 1500,
                  decoration: const InputDecoration(labelText: 'Message to the client *', hintText: 'Your experience with this work and how you would do it'),
                  validator: (v) => (v ?? '').trim().length < 10 ? 'Write at least 10 characters' : null,
                ),
                const SizedBox(height: 12),
                PrimaryButton(label: 'Send offer', icon: Icons.send_rounded, loading: _saving, onPressed: _send),
              ]),
            ),
          ),
        ),
      );
}
