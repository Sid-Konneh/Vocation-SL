import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../employer/widgets.dart';
import '../../models/models.dart';
import '../../providers/market_providers.dart';
import '../../widgets/common.dart';
import '../admin_shell.dart';

Future<String?> _askReason(BuildContext context, String title, String hint) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 440, child: TextField(controller: c, maxLines: 3, decoration: InputDecoration(hintText: hint))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
      ],
    ),
  );
}

/// Tenders: approve ones sent in by organisations, post new ones, take down.
class AdminTendersScreen extends ConsumerStatefulWidget {
  const AdminTendersScreen({super.key});

  @override
  ConsumerState<AdminTendersScreen> createState() => _AdminTendersScreenState();
}

class _AdminTendersScreenState extends ConsumerState<AdminTendersScreen> {
  TenderStatus? _filter = TenderStatus.pending;

  Future<void> _set(Tender t, TenderStatus status) async {
    String note = '';
    if (status == TenderStatus.rejected || status == TenderStatus.removed) {
      final n = await _askReason(context, status == TenderStatus.rejected ? 'Not approved' : 'Remove tender', 'Reason shown to the poster (optional)');
      if (n == null) return;
      note = n;
    }
    try {
      await ref.read(marketBackendProvider).reviewTender(t.id, status, note: note);
      ref.invalidate(adminTendersProvider);
      ref.invalidate(tendersProvider);
      if (mounted) showSnack(context, status == TenderStatus.published ? 'Tender published. Alerts are on their way.' : 'Tender updated');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(adminTendersProvider);
    final canEdit = adminCan(ref, AdminRole.moderator);
    return EmployerPage(
      title: 'Tenders',
      subtitle: 'Check tenders before they go live. Look for an official source and a real organisation; never allow fees paid to individuals.',
      onRefresh: () async => ref.invalidate(adminTendersProvider),
      actions: [
        if (canEdit)
          FilledButton.icon(onPressed: () => context.push('/tenders/new'), icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Post a tender')),
      ],
      children: [
        AdminAsync<List<Tender>>(
          value: async,
          onRetry: () => ref.invalidate(adminTendersProvider),
          builder: (all) {
            final list = all.where((t) => _filter == null || t.status == _filter).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                ChoiceChip(label: Text('All (${all.length})'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
                for (final s in TenderStatus.values)
                  ChoiceChip(
                    label: Text('${s.label} (${all.where((t) => t.status == s).length})'),
                    selected: _filter == s,
                    onSelected: (_) => setState(() => _filter = s),
                  ),
              ]),
              const SizedBox(height: 12),
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing here.')),
              for (final t in list)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(t.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                        TagChip(t.status.label, dense: true, color: t.status == TenderStatus.published ? AppColors.success : null),
                      ]),
                      Text('${t.issuer} · ${t.category.label}${t.location.isEmpty ? '' : ' · ${t.location}'}',
                          style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                      Text('Closes ${Fmt.dateTime(t.deadline)} · posted by ${t.posterName.isEmpty ? 'unknown' : t.posterName}'
                          '${t.createdAt == null ? '' : ' ${Fmt.ago(t.createdAt!)}'}',
                          style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                      if (t.reviewNote.isNotEmpty) Text('Note: ${t.reviewNote}', style: context.text.bodySmall),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        OutlinedButton(onPressed: () => context.push('/tenders/${t.id}'), child: const Text('Open')),
                        if (canEdit && t.status != TenderStatus.published)
                          FilledButton(onPressed: () => _set(t, TenderStatus.published), child: const Text('Publish')),
                        if (canEdit && t.status == TenderStatus.pending)
                          OutlinedButton(onPressed: () => _set(t, TenderStatus.rejected), child: const Text('Not approved')),
                        if (canEdit && t.status == TenderStatus.published)
                          OutlinedButton(onPressed: () => _set(t, TenderStatus.removed), child: const Text('Remove')),
                      ]),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ],
    );
  }
}

/// Mami-Koker moderation: reports first, then every task and service.
class AdminMamiKokerScreen extends ConsumerStatefulWidget {
  const AdminMamiKokerScreen({super.key});

  @override
  ConsumerState<AdminMamiKokerScreen> createState() => _AdminMamiKokerScreenState();
}

class _AdminMamiKokerScreenState extends ConsumerState<AdminMamiKokerScreen> {
  int _view = 0;

  void _refresh() {
    ref.invalidate(adminGigReportsProvider);
    ref.invalidate(adminGigTasksProvider);
    ref.invalidate(adminGigServicesProvider);
  }

  Future<void> _remove(GigReportKind kind, String id, String title) async {
    final reason = await _askReason(context, 'Remove "$title"?', 'Reason sent to the person who posted it (optional)');
    if (reason == null) return;
    try {
      await ref.read(marketBackendProvider).adminRemove(kind, id, reason: reason);
      _refresh();
      if (mounted) showSnack(context, 'Removed');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String? _openTarget(GigReport r) => switch (r.kind) {
        GigReportKind.task => '/mami-koker/task/${r.targetId}',
        GigReportKind.service => '/mami-koker/service/${r.targetId}',
        GigReportKind.user => '/mami-koker/user/${r.targetId}',
        GigReportKind.thread => '/mami-koker/chat/${r.targetId}',
      };

  @override
  Widget build(BuildContext context) {
    final canEdit = adminCan(ref, AdminRole.moderator);
    final reports = ref.watch(adminGigReportsProvider);
    final tasks = ref.watch(adminGigTasksProvider);
    final services = ref.watch(adminGigServicesProvider);
    final openReports = reports.value?.where((r) => r.open).length ?? 0;
    return EmployerPage(
      title: 'Mami-Koker',
      subtitle: 'Tasks and services between users. Remove anything that asks for fees up front, looks fake, or is illegal.',
      onRefresh: () async => _refresh(),
      children: [
        StatGrid(children: [
          StatTile(label: 'Open reports', value: '$openReports', icon: Icons.flag_rounded, onTap: () => setState(() => _view = 0)),
          StatTile(
            label: 'Tasks',
            value: '${tasks.value?.length ?? '…'}',
            detail: '${tasks.value?.where((t) => t.status == GigTaskStatus.open).length ?? 0} taking offers · '
                '${tasks.value?.where((t) => t.status == GigTaskStatus.done).length ?? 0} done',
            icon: Icons.assignment_outlined,
            onTap: () => setState(() => _view = 1),
          ),
          StatTile(
            label: 'Services',
            value: '${services.value?.where((s) => s.status == GigServiceStatus.active).length ?? '…'}',
            detail: 'Active',
            icon: Icons.storefront_outlined,
            onTap: () => setState(() => _view = 2),
          ),
        ]),
        const SizedBox(height: 16),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Reports')),
            ButtonSegment(value: 1, label: Text('Tasks')),
            ButtonSegment(value: 2, label: Text('Services')),
          ],
          selected: {_view},
          onSelectionChanged: (s) => setState(() => _view = s.first),
        ),
        const SizedBox(height: 12),
        if (_view == 0)
          AdminAsync<List<GigReport>>(
            value: reports,
            onRetry: _refresh,
            builder: (list) => list.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('No reports.'))
                : Column(children: [
                    for (final r in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: Icon(Icons.flag_rounded, color: r.open ? AppColors.danger : context.palette.muted),
                          title: Text('${r.kind.name}: ${r.title}'),
                          subtitle: Text('${r.reason}\n${Fmt.ago(r.createdAt)}${r.open ? '' : ' · resolved'}'),
                          isThreeLine: true,
                          trailing: Wrap(spacing: 4, children: [
                            IconButton(tooltip: 'Open', icon: const Icon(Icons.open_in_new_rounded), onPressed: () => context.push(_openTarget(r)!)),
                            if (canEdit && r.open && (r.kind == GigReportKind.task || r.kind == GigReportKind.service))
                              IconButton(tooltip: 'Remove the post', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _remove(r.kind, r.targetId, r.title)),
                            if (canEdit && r.open)
                              IconButton(
                                tooltip: 'Mark resolved',
                                icon: const Icon(Icons.check_rounded),
                                onPressed: () async {
                                  try {
                                    await ref.read(marketBackendProvider).resolveReport(r.id);
                                    _refresh();
                                  } catch (e) {
                                    if (context.mounted) showError(context, e);
                                  }
                                },
                              ),
                          ]),
                        ),
                      ),
                  ]),
          ),
        if (_view == 1)
          AdminAsync<List<GigTask>>(
            value: tasks,
            onRetry: _refresh,
            builder: (list) => list.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('No tasks yet.'))
                : Column(children: [
                    for (final t in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          title: Text(t.title),
                          subtitle: Text('${t.clientName} · ${t.category} · ${t.place} · ${gigMoney(t.budget)}\n'
                              '${t.status.label} · ${t.offersCount} offers · ${Fmt.ago(t.createdAt)}'),
                          isThreeLine: true,
                          onTap: () => context.push('/mami-koker/task/${t.id}'),
                          trailing: canEdit && t.status != GigTaskStatus.removed
                              ? IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _remove(GigReportKind.task, t.id, t.title))
                              : null,
                        ),
                      ),
                  ]),
          ),
        if (_view == 2)
          AdminAsync<List<GigService>>(
            value: services,
            onRetry: _refresh,
            builder: (list) => list.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('No services yet.'))
                : Column(children: [
                    for (final s in list)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          title: Text(s.title),
                          subtitle: Text('${s.workerName} · ${s.category} · ${s.place} · ${s.priceLabel}\n${s.status.label}'),
                          isThreeLine: true,
                          onTap: () => context.push('/mami-koker/service/${s.id}'),
                          trailing: canEdit && s.status != GigServiceStatus.removed
                              ? IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _remove(GigReportKind.service, s.id, s.title))
                              : null,
                        ),
                      ),
                  ]),
          ),
      ],
    );
  }
}
