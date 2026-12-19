import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../employer/widgets.dart';
import '../../models/models.dart';
import '../../providers/scholarship_providers.dart';
import '../../widgets/common.dart';
import '../admin_shell.dart';

/// Scholarships: approve ones sent in by organisations, post new ones, take down.
class AdminScholarshipsScreen extends ConsumerStatefulWidget {
  const AdminScholarshipsScreen({super.key});

  @override
  ConsumerState<AdminScholarshipsScreen> createState() => _AdminScholarshipsScreenState();
}

class _AdminScholarshipsScreenState extends ConsumerState<AdminScholarshipsScreen> {
  ScholarshipStatus? _filter = ScholarshipStatus.pending;

  Future<String?> _askReason(String title) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 440, child: TextField(controller: c, maxLines: 3, decoration: const InputDecoration(hintText: 'Reason shown to the poster (optional)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _set(Scholarship s, ScholarshipStatus status) async {
    String note = '';
    if (status == ScholarshipStatus.rejected || status == ScholarshipStatus.removed) {
      final n = await _askReason(status == ScholarshipStatus.rejected ? 'Not approved' : 'Remove scholarship');
      if (n == null) return;
      note = n;
    }
    try {
      await ref.read(scholarshipBackendProvider).review(s.id, status, note: note);
      ref.invalidate(adminScholarshipsProvider);
      ref.invalidate(scholarshipsProvider);
      if (mounted) showSnack(context, status == ScholarshipStatus.published ? 'Scholarship published. Alerts are on their way.' : 'Scholarship updated');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(adminScholarshipsProvider);
    final canEdit = adminCan(ref, AdminRole.moderator);
    return EmployerPage(
      title: 'Scholarships',
      subtitle: 'Check scholarships before they go live. Look for an official source and a real organisation; never allow fees paid to individuals.',
      onRefresh: () async => ref.invalidate(adminScholarshipsProvider),
      actions: [
        if (canEdit)
          FilledButton.icon(onPressed: () => context.push('/scholarships/new'), icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Post a scholarship')),
      ],
      children: [
        AdminAsync<List<Scholarship>>(
          value: async,
          onRetry: () => ref.invalidate(adminScholarshipsProvider),
          builder: (all) {
            final list = all.where((s) => _filter == null || s.status == _filter).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                ChoiceChip(label: Text('All (${all.length})'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
                for (final st in ScholarshipStatus.values)
                  ChoiceChip(
                    label: Text('${st.label} (${all.where((s) => s.status == st).length})'),
                    selected: _filter == st,
                    onSelected: (_) => setState(() => _filter = st),
                  ),
              ]),
              const SizedBox(height: 12),
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Nothing here.')),
              for (final s in list)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(s.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                        TagChip(s.status.label, dense: true, color: s.status == ScholarshipStatus.published ? AppColors.success : null),
                      ]),
                      Text('${s.provider} · ${s.level.label} · ${s.funding.label}${s.studyLocation.isEmpty ? '' : ' · ${s.studyLocation}'}',
                          style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
                      Text('Closes ${Fmt.dateTime(s.deadline)} · posted by ${s.posterName.isEmpty ? 'unknown' : s.posterName}'
                          '${s.createdAt == null ? '' : ' ${Fmt.ago(s.createdAt!)}'}',
                          style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                      if (s.reviewNote.isNotEmpty) Text('Note: ${s.reviewNote}', style: context.text.bodySmall),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        OutlinedButton(onPressed: () => context.push('/scholarships/${s.id}'), child: const Text('Open')),
                        if (canEdit && s.status != ScholarshipStatus.published)
                          FilledButton(onPressed: () => _set(s, ScholarshipStatus.published), child: const Text('Publish')),
                        if (canEdit && s.status == ScholarshipStatus.pending)
                          OutlinedButton(onPressed: () => _set(s, ScholarshipStatus.rejected), child: const Text('Not approved')),
                        if (canEdit && s.status == ScholarshipStatus.published)
                          OutlinedButton(onPressed: () => _set(s, ScholarshipStatus.removed), child: const Text('Remove')),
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
