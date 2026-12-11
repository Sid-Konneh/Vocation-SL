import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/models.dart';
import '../../providers/ai_match_providers.dart';
import '../../providers/core_providers.dart';
import '../../providers/hiring_providers.dart';
import '../../providers/job_providers.dart';
import '../../providers/session_providers.dart';
import '../../providers/user_data_providers.dart';
import '../../services/job_source.dart';
import '../../widgets/common.dart';
import '../../widgets/company_logo.dart';
import '../../widgets/job_advert.dart';
import '../../widgets/job_card.dart';
import '../../widgets/skeletons.dart';
import '../../widgets/states.dart';

/// A job opened from a link (email, share, QR code) is the first page, so there
/// is nothing to go back to: show a back button to the jobs list instead.
Widget? _backToJobs(BuildContext context) => Navigator.of(context).canPop()
    ? null
    : IconButton(
        tooltip: 'All jobs',
        icon: const BackButtonIcon(),
        onPressed: () => context.go('/jobs'),
      );

class JobDetailsScreen extends ConsumerWidget {
  const JobDetailsScreen({super.key, required this.jobId});
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Idempotent: records whether this job came from a link (first page on screen).
    JobSource.noteOpened(jobId, firstPage: !Navigator.of(context).canPop());
    final async = ref.watch(jobDetailProvider(jobId));
    // The phone's back button also goes to the jobs list instead of closing the app.
    return PopScope(
      canPop: Navigator.of(context).canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/jobs');
      },
      child: async.when(
        loading: () => Scaffold(appBar: AppBar(leading: _backToJobs(context)), body: const SingleChildScrollView(child: JobDetailSkeleton())),
        error: (e, _) => Scaffold(
          appBar: AppBar(leading: _backToJobs(context)),
          body: ErrorState(error: e, onRetry: () => ref.invalidate(jobDetailProvider(jobId))),
        ),
        data: (loaded) => _JobDetailsView(
          job: loaded.data,
          offline: loaded.isOfflineCopy,
          syncedAt: loaded.syncedAt,
          onRefresh: () => ref.read(jobDetailProvider(jobId).notifier).refresh(),
        ),
      ),
    );
  }
}

class _JobDetailsView extends ConsumerWidget {
  const _JobDetailsView({required this.job, required this.offline, required this.syncedAt, required this.onRefresh});
  final Job job;
  final bool offline;
  final DateTime? syncedAt;
  final Future<void> Function() onRefresh;

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final copied = await ref.read(shareServiceProvider).shareJob(job);
    if (copied && context.mounted) showSnack(context, 'Job details copied to clipboard');
  }

  Future<void> _report(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<(String, String)>(context: context, builder: (_) => const _ReportDialog());
    if (result == null || !context.mounted) return;
    try {
      await ref.read(backendProvider).submitReport(
            type: ReportTarget.job,
            targetId: job.id,
            targetLabel: '${job.title} · ${job.companyName}',
            reason: result.$1,
            details: result.$2,
          );
      if (context.mounted) showSnack(context, 'Thanks. Our team will review this job.');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final application = ref.watch(applicationForJobProvider(job.id));
    final user = ref.watch(profileProvider).value?.data;
    final userSkills = user?.skills.map((s) => s.toLowerCase()).toSet() ?? const <String>{};
    final matched = job.skills.where((s) => userSkills.contains(s.toLowerCase())).length;
    final muted = context.palette.muted;
    final c = job.company;

    final body = RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 8, AppSpacing.gutter, 32),
        children: [
          if (offline) CacheNotice(syncedAt: syncedAt, onRetry: onRefresh),
          Align(alignment: Alignment.centerLeft, child: CompanyLogo(company: c, size: 68)),
          const SizedBox(height: 16),
          Semantics(header: true, child: Text(job.title, style: context.text.headlineSmall)),
          const SizedBox(height: 6),
          InkWell(
            onTap: () => context.push('/company/${job.companyId}'),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Flexible(
                  child: Text(job.companyName,
                      style: context.text.titleMedium?.copyWith(decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                ),
                if (c?.verified ?? false) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.verified_rounded, size: 18, color: context.colors.primary, semanticLabel: 'Verified employer'),
                ],
              ]),
            ),
          ),
          const SizedBox(height: 4),
          Text(
              '${job.location}, Sierra Leone · ${Fmt.posted(job.postedAt)}'
              '${job.appliesExternally ? '' : ' · ${job.applicants} applicant${job.applicants == 1 ? '' : 's'}'}',
              style: context.text.bodyMedium?.copyWith(color: muted)),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            TagChip(job.employmentType.label, icon: Icons.work_outline_rounded),
            TagChip(job.workMode.label, icon: job.workMode == WorkMode.onsite ? Icons.apartment_rounded : Icons.wifi_rounded),
            TagChip(job.experienceLevel.label, icon: Icons.trending_up_rounded),
            TagChip(job.industry.label, icon: Icons.category_outlined),
          ]),
          if (application == null) _Signals(job: job),
          const SizedBox(height: 20),
          _KeyFacts(job: job),
          if (application != null) ...[
            const SizedBox(height: 16),
            _AppliedBanner(application: application),
          ],
          if (user != null && job.skills.isNotEmpty) ...[
            const SizedBox(height: 16),
            _SkillMatch(matched: matched, total: job.skills.length),
          ],
          if (user != null)
            Builder(builder: (context) {
              final m = JobMatch.of(job, user, ai: ref.watch(aiJobMatchesProvider).value?[job.id]);
              if (!m.isGood || m.reasons.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Card(
                  color: context.colors.primaryContainer,
                  child: ListTile(
                    leading: Icon(Icons.thumb_up_alt_outlined, color: context.colors.onPrimaryContainer),
                    title: Text('A good match for you', style: TextStyle(color: context.colors.onPrimaryContainer, fontWeight: FontWeight.w600)),
                    subtitle: Text(m.reasons.join(' · '), style: TextStyle(color: context.colors.onPrimaryContainer)),
                  ),
                ),
              );
            }),
          if (job.hasAdvert) _Section('Job advert', child: JobAdvertView(url: job.advertUrl)),
          if (job.about.trim().isNotEmpty)
            _Section('About the job', child: Text(job.about, style: context.text.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
          if (job.description.trim().isNotEmpty) _Section('Description', child: Text(job.description, style: context.text.bodyLarge)),
          if (job.responsibilities.isNotEmpty) _Section('Responsibilities', child: BulletList(job.responsibilities)),
          if (job.requirements.isNotEmpty)
            _Section('Eligibility & requirements', child: BulletList(job.requirements, icon: Icons.check_circle_outline_rounded)),
          if (job.preferred.isNotEmpty)
            _Section('Preferred qualifications', child: BulletList(job.preferred, icon: Icons.add_circle_outline_rounded)),
          if (job.skills.isNotEmpty)
            _Section(
              'Skills',
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in job.skills)
                  userSkills.contains(s.toLowerCase())
                      ? TagChip(s, icon: Icons.check_rounded, color: context.colors.onPrimaryContainer, background: context.colors.primaryContainer)
                      : TagChip(s),
              ]),
            ),
          if (job.benefits.isNotEmpty) _Section('Benefits', child: BulletList(job.benefits, icon: Icons.card_giftcard_rounded)),
          if (job.appliesExternally)
            _Section(
              'How to apply',
              child: BulletList([
                job.appliesByEmail ? 'Apply by email to ${job.applyHost}' : 'Apply on the employer\'s website: ${job.applyHost}',
                'Genuine employers never ask you to pay to apply. Report the job if they do.',
              ], icon: job.appliesByEmail ? Icons.email_outlined : Icons.open_in_new_rounded),
            )
          else
          _Section(
            'How to apply',
            child: BulletList([
              'Your CV as a PDF',
              'A cover letter as a PDF',
              if (job.documentsRequested)
                'Supporting documents (optional, up to ${SupportingDocument.maxPerApplication} PDFs)'
                    '${job.documentsNote.trim().isEmpty ? '' : ': ${job.documentsNote.trim()}'}',
            ], icon: Icons.attach_file_rounded),
          ),
          _Section(
            'Salary, location & deadline',
            child: Column(children: [
              InfoRow(icon: Icons.payments_outlined, label: 'Salary', value: Fmt.salary(job)),
              InfoRow(icon: Icons.place_outlined, label: 'Location', value: '${job.location}, Sierra Leone · ${job.workMode.label}'),
              InfoRow(
                icon: Icons.event_outlined,
                label: 'Application deadline',
                value: '${Fmt.date(job.deadline)} · ${Fmt.deadline(job.deadline)}',
              ),
            ]),
          ),
          if (c != null) _Section('About the company', child: _CompanyCard(company: c)),
          _SimilarJobs(jobId: job.id),
          const SizedBox(height: 8),
          Text('Job ID: ${job.id.toUpperCase()}', style: context.text.bodySmall?.copyWith(color: muted)),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        leading: _backToJobs(context),
        actions: [
          IconButton(tooltip: 'Share job', onPressed: () => _share(context, ref), icon: const Icon(Icons.ios_share_rounded)),
          SaveJobButton(job: job),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (_) => _report(context, ref),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'report', child: ListTile(leading: Icon(Icons.flag_outlined), title: Text('Report this job'), contentPadding: EdgeInsets.zero)),
            ],
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: AppSpacing.maxReadingWidth), child: body),
      ),
      bottomNavigationBar: _ApplyBar(job: job, application: application),
    );
  }
}

/// "Be an early applicant" and "Responsive employer": real counts only.
class _Signals extends ConsumerWidget {
  const _Signals({required this.job});
  final Job job;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final momentum = JobSignals.momentum(job);
    // Reply speed only means something when people apply in the app.
    final speed = job.appliesExternally ? null : ref.watch(replySpeedProvider(job.companyId)).value;
    final responsive = speed != null && JobSignals.isResponsive(speed);
    if (momentum == null && !responsive) return const SizedBox.shrink();
    final green = context.colors.onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        if (momentum != null)
          TagChip(momentum, icon: Icons.bolt_rounded, color: AppColors.warning, background: AppColors.warning.withValues(alpha: 0.12)),
        if (responsive)
          Tooltip(
            message: '${speed.replied} of ${speed.applications} applicants heard back in the last 6 months.',
            child: TagChip('Responsive employer · ${JobSignals.responsiveLabel(speed)}',
                icon: Icons.mark_chat_read_outlined, color: green, background: context.colors.primaryContainer),
          ),
      ]),
    );
  }
}

class _KeyFacts extends StatelessWidget {
  const _KeyFacts({required this.job});
  final Job job;

  @override
  Widget build(BuildContext context) {
    final soon = Fmt.deadlineSoon(job.deadline);
    Widget fact(String label, String value, {Color? color}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: context.text.labelMedium?.copyWith(color: context.palette.muted)),
            const SizedBox(height: 4),
            Text(value, style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: color)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        border: Border.all(color: context.palette.border),
      ),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          fact('Salary', Fmt.salary(job, short: true)),
          fact('Deadline', Fmt.deadline(job.deadline), color: job.isClosed ? AppColors.danger : (soon ? AppColors.warning : null)),
        ]),
        const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Divider()),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          fact('Job type', job.employmentType.label),
          fact('Experience', job.experienceLevel.label),
        ]),
      ]),
    );
  }
}

class _SkillMatch extends StatelessWidget {
  const _SkillMatch({required this.matched, required this.total});
  final int matched;
  final int total;

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : matched / total;
    final strong = ratio >= 0.5;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: context.palette.accentTint, borderRadius: BorderRadius.circular(AppSpacing.radius)),
      child: Row(children: [
        SizedBox(
          width: 42,
          height: 42,
          child: Stack(alignment: Alignment.center, children: [
            CircularProgressIndicator(value: ratio, strokeWidth: 4, backgroundColor: context.palette.border),
            Text('$matched/$total', style: context.text.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            strong ? 'Strong match: you have $matched of the $total skills listed.' : 'You have $matched of the $total skills listed. Highlight related experience in your cover letter.',
            style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }
}

class _AppliedBanner extends StatelessWidget {
  const _AppliedBanner({required this.application});
  final JobApplication application;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          onTap: () => context.push('/application/${application.id}'),
          leading: Icon(StatusChip.iconFor(application.status), color: StatusChip.colorFor(application.status)),
          title: Text(application.pendingSync ? 'Application waiting to send' : 'You applied ${Fmt.ago(application.submittedAt).toLowerCase()}'),
          subtitle: Text('Status: ${application.status.label}'),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      );
}

class _Section extends StatelessWidget {
  const _Section(this.title, {required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 28),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Divider(),
          const SizedBox(height: 24),
          Semantics(header: true, child: Text(title, style: context.text.titleLarge)),
          const SizedBox(height: 14),
          child,
        ]),
      );
}

class _CompanyCard extends StatelessWidget {
  const _CompanyCard({required this.company});
  final Company company;

  @override
  Widget build(BuildContext context) => Card(
        child: InkWell(
          onTap: () => context.push('/company/${company.id}'),
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CompanyLogo(company: company, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(company.name, style: context.text.titleMedium),
                    Text('${company.industry.label} · ${company.location}', style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                  ]),
                ),
              ]),
              const SizedBox(height: 12),
              Text(company.about, maxLines: 4, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                TagChip(company.size, icon: Icons.groups_outlined),
                TagChip('Founded ${company.founded}', icon: Icons.history_edu_outlined),
                TagChip(company.website, icon: Icons.language_rounded),
              ]),
              const SizedBox(height: 12),
              Text('View company and all jobs', style: context.text.labelLarge?.copyWith(decoration: TextDecoration.underline)),
            ]),
          ),
        ),
      );
}

class _ApplyBar extends ConsumerWidget {
  const _ApplyBar({required this.job, required this.application});
  final Job job;
  final JobApplication? application;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Widget action;
    if (application != null) {
      action = OutlinedButton.icon(
        onPressed: () => context.push('/application/${application!.id}'),
        icon: const Icon(Icons.track_changes_rounded),
        label: const Text('View application'),
      );
    } else if (!job.acceptsApplications) {
      action = const FilledButton(onPressed: null, child: Text('Applications closed'));
    } else if (job.appliesExternally) {
      action = FilledButton.icon(
        onPressed: () => openExternalApply(
          context,
          job,
          onContinue: () => ref.read(backendProvider).recordApplyClick(job.id),
          onAnswer: ref.read(sessionProvider) == null ? null : (a) => ref.read(backendProvider).recordExternalApplyAnswer(job.id, a),
        ),
        icon: Icon(job.appliesByEmail ? Icons.email_outlined : Icons.open_in_new_rounded, size: 20),
        label: Text(job.appliesByEmail ? 'Apply by email' : 'Apply on website', overflow: TextOverflow.ellipsis),
      );
    } else {
      action = FilledButton.icon(
        onPressed: () => context.push('/job/${job.id}/apply'),
        icon: const Icon(Icons.send_rounded, size: 20),
        label: const Text('Apply now'),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.palette.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 12, AppSpacing.gutter, 12),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(Fmt.salary(job, short: true), style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(Fmt.deadline(job.deadline), style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
              ]),
            ),
            const SizedBox(width: 12),
            SizedBox(width: 190, child: action),
          ]),
        ),
      ),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog();

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? _reason;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Report this job'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Genuine employers never ask job seekers to pay fees. Tell us what\'s wrong and our team will check it.'),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _reason,
                onChanged: (v) => setState(() => _reason = v),
                child: Column(children: [
                  for (final r in reportReasons) RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true, value: r, title: Text(r)),
                ]),
              ),
              TextField(controller: _details, minLines: 2, maxLines: 4, maxLength: 500, decoration: const InputDecoration(labelText: 'Details (optional)')),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: _reason == null ? null : () => Navigator.pop(context, (_reason!, _details.text.trim())),
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            child: const Text('Send report'),
          ),
        ],
      );
}

/// Jobs with an external application link: confirm, then open the employer's
/// site, or a new email when the employer takes applications by email.
///
/// With [onAnswer] (signed-in job seekers), asks "Did you apply?" when they come
/// back to the app and passes on 'applied', 'not_yet' or 'no'.
Future<void> openExternalApply(BuildContext context, Job job,
    {Future<void> Function()? onContinue, Future<void> Function(String answer)? onAnswer}) async {
  final email = job.appliesByEmail;
  final go = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      icon: Icon(email ? Icons.email_outlined : Icons.open_in_new_rounded),
      title: Text(email ? 'Apply by email' : 'Apply on the employer\'s website'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(email ? '${job.companyName} takes applications by email. Your email app will open with a new message to:' : '${job.companyName} takes applications on its own website:'),
        const SizedBox(height: 8),
        SelectableText(job.applyHost, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        const Text('A genuine employer will never ask you to pay to apply. If they do, come back and report the job.'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton.icon(
            onPressed: () => Navigator.pop(d, true),
            icon: Icon(email ? Icons.email_outlined : Icons.open_in_new_rounded, size: 18),
            label: Text(email ? 'Write email' : 'Continue')),
      ],
    ),
  );
  if (go != true) return;
  await onContinue?.call();
  // Listen before leaving the app, so the return is never missed.
  final back = onAnswer == null ? null : _waitForReturn();
  final ok = await launchUrl(job.applyUri, mode: LaunchMode.externalApplication);
  if (!ok) {
    back?.cancel();
    if (context.mounted) {
      showSnack(context, email ? 'Couldn\'t open your email app. Send your application to ${job.applyHost}' : 'Couldn\'t open the link. It is: ${job.applyUrl}', error: true);
    }
    return;
  }
  if (back == null || !await back.returned || !context.mounted) return;
  final answer = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (s) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Did you apply?', style: s.text.titleLarge),
          const SizedBox(height: 6),
          Text(
            '${job.title} at ${job.companyName}. Your answer helps us show employers that Vocation SL brings them applicants. '
            'We only share the total, never your name.',
            style: s.text.bodyMedium?.copyWith(color: s.palette.muted),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: () => Navigator.pop(s, 'applied'), icon: const Icon(Icons.check_rounded), label: const Text('Yes, I applied')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => Navigator.pop(s, 'not_yet'), child: const Text('Not yet, I will later')),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(s, 'no'), child: const Text('No, I decided not to')),
        ]),
      ),
    ),
  );
  if (answer == null) return;
  await onAnswer!(answer);
  if (context.mounted) {
    showSnack(context, switch (answer) {
      'applied' => 'Good luck! Keep an eye on your email and phone for a reply from ${job.companyName}.',
      'not_yet' => 'No problem. The deadline is ${Fmt.date(job.deadline)}.',
      _ => 'Thanks for letting us know.',
    });
  }
}

/// Completes `returned` with true when the person comes back to the app after
/// leaving it (another app, browser tab or email app), or false if they don't
/// within an hour or [cancel] is called.
({Future<bool> returned, void Function() cancel}) _waitForReturn() {
  final done = Completer<bool>();
  var left = false;
  late final AppLifecycleListener listener;
  void finish(bool v) {
    if (!done.isCompleted) done.complete(v);
    listener.dispose();
  }

  listener = AppLifecycleListener(
    onInactive: () => left = true,
    onHide: () => left = true,
    onPause: () => left = true,
    onResume: () {
      // Give the screen a moment to settle before asking.
      if (left) Future.delayed(const Duration(milliseconds: 600), () => finish(true));
    },
  );
  Future.delayed(const Duration(hours: 1), () => finish(false));
  return (returned: done.future, cancel: () => finish(false));
}
/// Open jobs like this one, so job seekers can keep browsing.
class _SimilarJobs extends ConsumerWidget {
  const _SimilarJobs({required this.jobId});
  final String jobId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(similarJobsProvider(jobId)).value ?? const <Job>[];
    if (jobs.isEmpty) return const SizedBox.shrink();
    return _Section(
      'Similar jobs',
      child: Column(children: [
        for (final j in jobs)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: JobCard(
              job: j,
              onTap: () {
                JobSource.note(j.id, ApplicationSource.app);
                context.push('/job/${j.id}');
              },
            ),
          ),
      ]),
    );
  }
}
