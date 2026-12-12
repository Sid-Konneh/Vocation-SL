import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../models/models.dart';
import '../../providers/market_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/alerts_bell.dart';
import '../../widgets/states.dart';

/// The Mami-Koker rules, shown once before a user posts, offers or messages.
const gigRules = [
  'You are 18 or older.',
  'Vocation SL does not handle payments. Agree the price and how you will pay (Orange Money, bank or cash) with the other person in the chat.',
  'Never pay a "registration", "processing" or any other fee to get work. Report anyone who asks.',
  'For work at a home or in person, meet somewhere safe first and tell someone where you are going.',
  'Be honest and respectful. No illegal work. We remove posts and accounts that break these rules.',
];

/// Makes sure the user has accepted the Mami-Koker rules. Returns false if they decline.
Future<bool> ensureGigTerms(BuildContext context, WidgetRef ref) async {
  try {
    final s = await ref.read(marketSettingsProvider.future);
    if (s.acceptedGigTerms) return true;
  } catch (_) {
    // Ask anyway; the server checks again.
  }
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Mami-Koker rules'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, r) in gigRules.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i + 1}. ', style: const TextStyle(fontWeight: FontWeight.w700)),
                Expanded(child: Text(r)),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('I agree')),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await ref.read(marketBackendProvider).acceptGigTerms();
    ref.invalidate(marketSettingsProvider);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

IconData gigIcon(String category) => switch (category) {
      'CV writing' => Icons.description_outlined,
      'Typing and data entry' => Icons.keyboard_outlined,
      'Graphic design' => Icons.brush_outlined,
      'Photography and video' => Icons.photo_camera_outlined,
      'Translation' => Icons.translate_rounded,
      'Tutoring and lessons' => Icons.school_outlined,
      'Survey and data collection' => Icons.fact_check_outlined,
      'Computer help' => Icons.computer_rounded,
      'Electrical' => Icons.electrical_services_rounded,
      'Plumbing' => Icons.plumbing_rounded,
      'Tailoring' => Icons.checkroom_rounded,
      'Phone repair' => Icons.phone_android_rounded,
      'Carpentry' => Icons.carpenter_rounded,
      'Masonry and building' => Icons.foundation_rounded,
      'Painting' => Icons.format_paint_outlined,
      'Welding' => Icons.hardware_outlined,
      'Mechanic' => Icons.car_repair_rounded,
      'AC and fridge repair' => Icons.ac_unit_rounded,
      'Hair and beauty' => Icons.content_cut_rounded,
      'Cleaning' => Icons.cleaning_services_outlined,
      'Laundry' => Icons.local_laundry_service_outlined,
      'Cooking and catering' => Icons.restaurant_rounded,
      'Delivery and errands' => Icons.delivery_dining_rounded,
      'Driving' => Icons.directions_car_outlined,
      'Moving help' => Icons.local_shipping_outlined,
      'Event help' => Icons.celebration_outlined,
      'Gardening' => Icons.yard_outlined,
      _ => Icons.handshake_outlined,
    };

/// Category picker grouped as in [gigCategoryGroups].
class GigCategoryField extends StatelessWidget {
  const GigCategoryField({super.key, required this.value, required this.onChanged});
  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Kind of work *'),
        validator: (v) => v == null ? 'Choose the kind of work' : null,
        items: [
          for (final e in gigCategoryGroups.entries) ...[
            DropdownMenuItem<String>(
              enabled: false,
              value: '__${e.key}',
              child: Text(e.key.toUpperCase(),
                  style: context.text.labelSmall?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1)),
            ),
            for (final c in e.value)
              DropdownMenuItem<String>(
                value: c,
                child: Row(children: [Icon(gigIcon(c), size: 18), const SizedBox(width: 10), Flexible(child: Text(c, overflow: TextOverflow.ellipsis))]),
              ),
          ],
        ],
        onChanged: (v) {
          if (v != null && !v.startsWith('__')) onChanged(v);
        },
      );
}

/// Mami-Koker: post paid tasks, offer your skills, and hire people near you.
class MamiKokerScreen extends ConsumerStatefulWidget {
  const MamiKokerScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  ConsumerState<MamiKokerScreen> createState() => _MamiKokerScreenState();
}

class _MamiKokerScreenState extends ConsumerState<MamiKokerScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 3, vsync: this, initialIndex: widget.initialTab.clamp(0, 2));
  String? _category;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  bool _matches(String title, String category, String place, String desc) {
    if (_category != null && category != _category) return false;
    if (_query.isEmpty) return true;
    return '$title $category $place $desc'.toLowerCase().contains(_query);
  }

  Future<void> _newTask() async {
    if (await ensureGigTerms(context, ref) && mounted) context.push('/mami-koker/task/new');
  }

  Future<void> _newService() async {
    if (await ensureGigTerms(context, ref) && mounted) context.push('/mami-koker/service/new');
  }

  Widget _filters() => Column(children: [
        TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search: plumber, CV, Bo, tailoring…'),
          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            ChoiceChip(label: const Text('All'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
            for (final c in gigCategories) ...[
              const SizedBox(width: 8),
              ChoiceChip(
                avatar: Icon(gigIcon(c), size: 16),
                label: Text(c),
                selected: _category == c,
                onSelected: (_) => setState(() => _category = _category == c ? null : c),
              ),
            ],
          ]),
        ),
        const SizedBox(height: 12),
      ]);

  @override
  Widget build(BuildContext context) {
    final tab = _tabs.index;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mami-Koker'),
        actions: [
          IconButton(tooltip: 'Rules and safety', icon: const Icon(Icons.shield_outlined), onPressed: () => _showRules(context)),
          const AlertsBell(),
        ],
        bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Tasks'), Tab(text: 'Services'), Tab(text: 'My activity')]),
      ),
      floatingActionButton: tab == 2
          ? null
          : FloatingActionButton.extended(
              onPressed: tab == 0 ? _newTask : _newService,
              icon: const Icon(Icons.add_rounded),
              label: Text(tab == 0 ? 'Post a task' : 'Offer a service'),
            ),
      body: TabBarView(controller: _tabs, children: [
        _TaskList(filters: _filters(), matches: _matches),
        _ServiceList(filters: _filters(), matches: _matches),
        const _MyActivity(),
      ]),
    );
  }

  void _showRules(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('How Mami-Koker works', style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              const Text('Anyone can post a paid task or offer a service. Workers send offers, the client picks one, '
                  'and you agree the details in the chat. When the work is finished, the client marks it done and you rate each other.'),
              const SizedBox(height: 16),
              Text('Rules', style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              BulletList(gigRules),
            ]),
          ),
        ),
      );
}

class _Intro extends StatelessWidget {
  const _Intro(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text, style: context.text.bodyMedium?.copyWith(color: context.palette.muted)),
      );
}

class _TaskList extends ConsumerWidget {
  const _TaskList({required this.filters, required this.matches});
  final Widget filters;
  final bool Function(String, String, String, String) matches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(openTasksProvider);
    final me = ref.watch(marketBackendProvider).currentUserId;
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(openTasksProvider);
        await ref.read(openTasksProvider.future);
      },
      child: ResponsiveCenter(
        maxWidth: AppSpacing.maxReadingWidth,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 12, AppSpacing.gutter, 100),
          children: [
            const _Intro('Paid tasks posted by people and businesses. Send an offer with your price; the client chooses.'),
            const _AlertsSwitch(),
            const SizedBox(height: 10),
            filters,
            tasks.when(
              loading: () => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
              error: (e, _) => ErrorState(error: e, compact: true, onRetry: () => ref.invalidate(openTasksProvider)),
              data: (all) {
                final list = all.where((t) => matches(t.title, t.category, t.place, t.description)).toList();
                if (list.isEmpty) {
                  return EmptyState(
                    icon: Icons.handshake_outlined,
                    title: all.isEmpty ? 'No tasks yet' : 'No tasks match',
                    message: all.isEmpty ? 'Need something done? Post the first task.' : 'Try another search or kind of work.',
                  );
                }
                return Column(children: [for (final t in list) GigTaskCard(task: t, mine: t.clientId == me)]);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AlertsSwitch extends ConsumerWidget {
  const _AlertsSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(marketSettingsProvider).value?.gigAlerts ?? false;
    return Card(
      child: SwitchListTile(
        dense: true,
        secondary: Icon(on ? Icons.notifications_active_rounded : Icons.notifications_none_rounded, color: context.colors.primary),
        title: const Text('Alert me for every new task'),
        subtitle: const Text('If you offer a service, you already get alerts for that kind of work'),
        value: on,
        onChanged: (v) async {
          try {
            await ref.read(marketBackendProvider).setAlerts(gigs: v);
            ref.invalidate(marketSettingsProvider);
          } catch (e) {
            if (context.mounted) showError(context, e);
          }
        },
      ),
    );
  }
}

class _ServiceList extends ConsumerWidget {
  const _ServiceList({required this.filters, required this.matches});
  final Widget filters;
  final bool Function(String, String, String, String) matches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(gigServicesProvider);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(gigServicesProvider);
        await ref.read(gigServicesProvider.future);
      },
      child: ResponsiveCenter(
        maxWidth: AppSpacing.maxReadingWidth,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 12, AppSpacing.gutter, 100),
          children: [
            const _Intro('People offering their skills: trades, repairs, office work and more. Message them to agree a price.'),
            filters,
            services.when(
              loading: () => const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
              error: (e, _) => ErrorState(error: e, compact: true, onRetry: () => ref.invalidate(gigServicesProvider)),
              data: (all) {
                final list = all.where((s) => matches(s.title, s.category, s.place, s.description)).toList();
                if (list.isEmpty) {
                  return EmptyState(
                    icon: Icons.construction_rounded,
                    title: all.isEmpty ? 'No services yet' : 'No services match',
                    message: all.isEmpty ? 'Have a skill? Offer it so people can hire you.' : 'Try another search or kind of work.',
                  );
                }
                return Column(children: [for (final s in list) GigServiceCard(service: s)]);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MyActivity extends ConsumerWidget {
  const _MyActivity();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(marketBackendProvider).currentUserId ?? '';
    final threads = ref.watch(gigThreadsProvider);
    final tasks = ref.watch(myTasksProvider);
    final offers = ref.watch(myOffersProvider);
    final services = ref.watch(myServicesProvider);

    Widget section<T>(String title, AsyncValue<List<T>> v, Widget Function(T) item, String empty, void Function() retry) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.only(top: 20, bottom: 8), child: SectionHeader(title)),
            v.when(
              loading: () => const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
              error: (e, _) => ErrorState(error: e, compact: true, onRetry: retry),
              data: (list) => list.isEmpty
                  ? Text(empty, style: context.text.bodyMedium?.copyWith(color: context.palette.muted))
                  : Column(children: [for (final x in list) item(x)]),
            ),
          ],
        );

    return RefreshIndicator(
      onRefresh: () async {
        refreshGigs(ref);
        await ref.read(gigThreadsProvider.future);
      },
      child: ResponsiveCenter(
        maxWidth: AppSpacing.maxReadingWidth,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, 0, AppSpacing.gutter, 40),
          children: [
            section<GigThread>('Messages', threads, (t) => _ThreadTile(thread: t, me: me), 'Chats with clients and workers appear here.', () => ref.invalidate(gigThreadsProvider)),
            section<GigTask>('Tasks I posted', tasks, (t) => GigTaskCard(task: t, mine: true, showStatus: true), 'You haven\'t posted a task.', () => ref.invalidate(myTasksProvider)),
            section<GigOffer>('Offers I sent', offers, (o) => _OfferTile(offer: o), 'You haven\'t sent an offer.', () => ref.invalidate(myOffersProvider)),
            section<GigService>('My services', services, (s) => GigServiceCard(service: s, showStatus: true), 'You don\'t offer a service yet.', () => ref.invalidate(myServicesProvider)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => context.push('/mami-koker/user/$me'),
              icon: const Icon(Icons.star_outline_rounded),
              label: const Text('My ratings and public page'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThreadTile extends StatelessWidget {
  const _ThreadTile({required this.thread, required this.me});
  final GigThread thread;
  final String me;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: CircleAvatar(child: Text(_initial(thread.otherName(me)))),
          title: Text(thread.otherName(me), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${thread.title}\n${thread.lastMessage}', maxLines: 2, overflow: TextOverflow.ellipsis),
          isThreeLine: true,
          trailing: Text(Fmt.ago(thread.lastMessageAt), style: context.text.labelSmall?.copyWith(color: context.palette.muted)),
          onTap: () => context.push('/mami-koker/chat/${thread.id}'),
        ),
      );
}

String _initial(String name) => name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();

class _OfferTile extends StatelessWidget {
  const _OfferTile({required this.offer});
  final GigOffer offer;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: const Icon(Icons.local_offer_outlined),
          title: Text(gigMoney(offer.price)),
          subtitle: Text(offer.message, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: TagChip(offer.status.label, dense: true, color: offer.status == GigOfferStatus.accepted ? AppColors.success : null),
          onTap: () => context.push('/mami-koker/task/${offer.taskId}'),
        ),
      );
}

class GigTaskCard extends StatelessWidget {
  const GigTaskCard({super.key, required this.task, this.mine = false, this.showStatus = false});
  final GigTask task;
  final bool mine;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final t = task;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: () => context.push('/mami-koker/task/${t.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: context.colors.primaryContainer, borderRadius: BorderRadius.circular(12)),
              child: Icon(gigIcon(t.category), color: context.colors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(t.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  const SizedBox(width: 8),
                  Text(gigMoney(t.budget), style: context.text.titleSmall?.copyWith(color: context.colors.primary, fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: 2),
                Text('${mine ? 'You' : t.clientName} · ${Fmt.ago(t.createdAt)}', style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  TagChip(t.category, dense: true),
                  TagChip(t.place, icon: t.remote ? Icons.wifi_rounded : Icons.place_outlined, dense: true),
                  if (t.neededBy != null) TagChip('By ${Fmt.dateShort(t.neededBy!)}', icon: Icons.schedule_rounded, dense: true),
                  TagChip('${t.offersCount} offer${t.offersCount == 1 ? '' : 's'}', icon: Icons.local_offer_outlined, dense: true),
                  if (showStatus) TagChip(t.status.label, dense: true, color: t.status == GigTaskStatus.done ? AppColors.success : null),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class GigServiceCard extends StatelessWidget {
  const GigServiceCard({super.key, required this.service, this.showStatus = false});
  final GigService service;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final s = service;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: () => context.push('/mami-koker/service/${s.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 22, child: Icon(gigIcon(s.category))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(s.workerName, style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  TagChip(s.category, dense: true),
                  TagChip(s.place, icon: Icons.place_outlined, dense: true),
                  TagChip(s.priceLabel, dense: true, color: context.colors.primary),
                  if (showStatus) TagChip(s.status.label, dense: true),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
