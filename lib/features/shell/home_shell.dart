import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../admin/admin_providers.dart';
import '../../core/platform/app_layout.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/user_data_providers.dart';
import '../../widgets/vocation_logo.dart';
import '../../models/models.dart';
import '../auth/role_choice_screen.dart';
import '../onboarding/onboarding_screen.dart';
import '../profile/sign_out.dart';

class _Dest {
  const _Dest(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

// Branch order must match the router.
const _destinations = [
  _Dest('Jobs', Icons.search_rounded, Icons.manage_search_rounded),
  _Dest('My jobs', Icons.work_outline_rounded, Icons.work_rounded),
  _Dest('Mami-Koker', Icons.handshake_outlined, Icons.handshake_rounded),
  _Dest('Scholarships', Icons.school_outlined, Icons.school_rounded),
  _Dest('Profile', Icons.person_outline_rounded, Icons.person_rounded),
  _Dest('Tenders', Icons.gavel_outlined, Icons.gavel_rounded),
];

/// The phone bar shows the first five branches; Tenders (branch 5) opens
/// from the Tenders card on Jobs and Profile and keeps Jobs highlighted.
const _phoneBranches = 5;

/// Web sidebar order (branch numbers): Tenders sits under Scholarships.
const _sidebarOrder = [0, 1, 2, 3, 5, 4];

/// Bottom navigation on phones, a navigation rail on tablets and desktop.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.shell});
  final StatefulNavigationShell shell;

  void _go(int i) => shell.goBranch(i, initialLocation: i == shell.currentIndex);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    maybeShowOnboarding(context, ref, UserRole.seeker);
    // Applications with an employer message the person hasn't read yet. (It
    // used to count every message ever received, so the badge never cleared.)
    final unreadFor = {
      for (final n in ref.watch(notificationsProvider).value?.data ?? const <AppNotification>[])
        if (!n.read && n.type == NotificationType.message && n.applicationId != null) n.applicationId!,
    };
    final activeApps = ref.watch(applicationsProvider).value?.data.where((a) => a.status.isActive && unreadFor.contains(a.id)).length ?? 0;

    Widget icon(int i, bool selected) {
      final d = _destinations[i];
      final base = Icon(selected ? d.selectedIcon : d.icon);
      final count = i == 1 ? activeApps : 0;
      if (count == 0) return base;
      return Badge(label: Text(count > 99 ? '99+' : '$count'), backgroundColor: AppColors.danger, child: base);
    }

    String semantic(int i) {
      final d = _destinations[i];
      if (i == 1) return activeApps > 0 ? 'My jobs, $activeApps applications with employer messages' : 'My jobs';
      return d.label;
    }

    if (AppLayout.useSidebar) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(selected: shell.currentIndex, onSelect: _go, iconFor: icon, semanticFor: semantic),
            const VerticalDivider(width: 1),
            Expanded(child: shell),
          ],
        ),
      );
    }

    return Scaffold(
      body: shell,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.palette.border)),
        ),
        // Large phone text sizes would wrap the labels onto two lines.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.1,
          child: NavigationBar(
          selectedIndex: shell.currentIndex < _phoneBranches ? shell.currentIndex : 0,
          onDestinationSelected: _go,
          destinations: [
            for (var i = 0; i < _phoneBranches; i++)
              NavigationDestination(icon: icon(i, false), selectedIcon: icon(i, true), label: _destinations[i].label, tooltip: semantic(i)),
          ],
        ),
        ),
      ),
    );
  }
}

/// Desktop/tablet sidebar: icon and label side by side, About and Sign out at the bottom.
class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.selected, required this.onSelect, required this.iconFor, required this.semanticFor});
  final int selected;
  final void Function(int) onSelect;
  final Widget Function(int index, bool selected) iconFor;
  final String Function(int index) semanticFor;


  @override
  Widget build(BuildContext context, WidgetRef ref) => SizedBox(
    width: AppLayout.compactSidebar(context) ? 76 : 248,
    child: SafeArea(
      right: false,
      // Scrolls on short windows so the bottom items (Sign out) stay reachable.
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      child: Align(
                        alignment: AppLayout.compactSidebar(context) ? Alignment.center : Alignment.centerLeft,
                        child: AppLayout.compactSidebar(context) ? const VocationMark(size: 34) : const VocationLogo(size: 34),
                      ),
                    ),
                    for (final i in _sidebarOrder)
                      _SidebarItem(
                        icon: iconFor(i, i == selected),
                        label: _destinations[i].label,
                        semantics: semanticFor(i),
                        selected: i == selected,
                        onTap: () => onSelect(i),
                      ),
                    const Spacer(),
                    const Divider(),
                    const SizedBox(height: 8),
                    if (ref.watch(adminRoleProvider).value != null)
                      _SidebarItem(
                        icon: const Icon(Icons.admin_panel_settings_outlined),
                        label: 'Admin dashboard',
                        semantics: 'Admin dashboard',
                        onTap: () => context.go('/admin'),
                      ),
                    _SidebarItem(
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: 'Switch to employer',
                      semantics: 'Switch to employer',
                      onTap: () => switchRole(context, ref, UserRole.employer),
                    ),
                    _SidebarItem(
                      icon: const _SidebarBell(),
                      label: 'Alerts',
                      semantics: 'Alerts',
                      onTap: () => context.push('/alerts'),
                    ),
                    _SidebarItem(
                      icon: const Icon(Icons.lightbulb_outline_rounded),
                      label: 'Career tips',
                      semantics: 'Career tips',
                      onTap: () => context.push('/pages/career-tips'),
                    ),
                    _SidebarItem(
                      icon: const Icon(Icons.handshake_outlined),
                      label: 'Refer an employer',
                      semantics: 'Refer an employer',
                      onTap: () => context.push('/refer'),
                    ),
                    _SidebarItem(
                      icon: const Icon(Icons.info_outline_rounded),
                      label: 'About',
                      semantics: 'About Vocation SL',
                      onTap: () => context.push('/about'),
                    ),
                    _SidebarItem(
                      icon: const Icon(Icons.logout_rounded),
                      label: 'Sign out',
                      semantics: 'Sign out',
                      onTap: () => confirmAndSignOut(context, ref),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({required this.icon, required this.label, required this.semantics, required this.onTap, this.selected = false});
  final Widget icon;
  final String label;
  final String semantics;
  final VoidCallback onTap;
  final bool selected;

  Widget _compact(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Tooltip(
          message: label,
          child: Semantics(
            button: true,
            selected: selected,
            label: semantics,
            excludeSemantics: true,
            child: Material(
              color: selected ? context.colors.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 48,
                  child: Center(
                    child: IconTheme(data: IconThemeData(color: selected ? context.colors.primary : context.palette.muted, size: 24), child: icon),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (AppLayout.compactSidebar(context)) return _compact(context);
    final fg = selected ? context.colors.onPrimaryContainer : context.colors.onSurface;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: semantics,
        excludeSemantics: true,
        child: Material(
          color: selected ? context.colors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  IconTheme(
                    data: IconThemeData(color: selected ? context.colors.primary : context.palette.muted, size: 24),
                    child: icon,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleSmall?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sidebar's Alerts icon, with the unread count.
class _SidebarBell extends ConsumerWidget {
  const _SidebarBell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    const icon = Icon(Icons.notifications_none_rounded);
    if (unread == 0) return icon;
    return Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: AppColors.danger, child: icon);
  }
}
