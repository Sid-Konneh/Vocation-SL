import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../providers/user_data_providers.dart';

/// The alerts bell at the top of the main pages, with the unread count.
class AlertsBell extends ConsumerWidget {
  const AlertsBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    final icon = Icon(unread > 0 ? Icons.notifications_rounded : Icons.notifications_none_rounded);
    return IconButton(
      tooltip: unread > 0 ? 'Alerts, $unread unread' : 'Alerts',
      onPressed: () => context.push('/alerts'),
      icon: unread == 0 ? icon : Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: AppColors.danger, child: icon),
    );
  }
}

/// The alerts icon with the unread count, for menus and sidebars.
class AlertsBellIcon extends ConsumerWidget {
  const AlertsBellIcon({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadCountProvider);
    const icon = Icon(Icons.notifications_none_rounded);
    if (unread == 0) return icon;
    return Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: AppColors.danger, child: icon);
  }
}
