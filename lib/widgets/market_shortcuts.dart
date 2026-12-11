import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';

/// Two cards that open Tenders and Mami-Koker, for job seekers and employers.
class MarketShortcuts extends StatelessWidget {
  const MarketShortcuts({super.key});

  @override
  Widget build(BuildContext context) {
    const cards = [
      _Shortcut(
        icon: Icons.handshake_rounded,
        title: 'Mami-Koker',
        text: 'Post a paid task or offer your skills: trades, repairs, typing, design and more',
        path: '/mami-koker',
      ),
      _Shortcut(
        icon: Icons.gavel_rounded,
        title: 'Tenders',
        text: 'Supply, works, services and consultancy opportunities for businesses',
        path: '/tenders',
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 560
          ? const IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _Card(cards: cards, i: 0)),
                SizedBox(width: 12),
                Expanded(child: _Card(cards: cards, i: 1)),
              ]),
            )
          : const Column(children: [_Card(cards: cards, i: 0), SizedBox(height: 10), _Card(cards: cards, i: 1)]),
    );
  }
}

class _Shortcut {
  const _Shortcut({required this.icon, required this.title, required this.text, required this.path});
  final IconData icon;
  final String title;
  final String text;
  final String path;
}

class _Card extends StatelessWidget {
  const _Card({required this.cards, required this.i});
  final List<_Shortcut> cards;
  final int i;

  @override
  Widget build(BuildContext context) {
    final c = cards[i];
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: () => context.push(c.path),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: context.colors.primaryContainer, borderRadius: BorderRadius.circular(12)),
              child: Icon(c.icon, color: context.colors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(c.text, style: context.text.bodySmall?.copyWith(color: context.palette.muted)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
    );
  }
}
