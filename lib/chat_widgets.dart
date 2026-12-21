import 'package:flutter/material.dart';
import 'app_theme.dart';

enum ChatReceipt { sent, delivered, read }

class ChatRow extends StatelessWidget {
  final String title, specialty, preview, time;
  final int unread;
  final VoidCallback onTap;
  const ChatRow({
    super.key,
    required this.title,
    required this.specialty,
    required this.preview,
    required this.time,
    required this.unread,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final active = unread > 0;
    return Material(
      color: c.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            children: [
              ChatAvatar(title),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.titleMedium?.copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (specialty.isNotEmpty)
                      Text(
                        specialty,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodyMedium?.copyWith(
                          color: c.primary,
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.bodyMedium?.copyWith(
                        fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                        color: active ? c.onSurface : c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 78),
                child: Column(
                  children: [
                    Text(
                      time,
                      style: t.textTheme.labelMedium?.copyWith(
                        color: active ? c.primary : c.onSurfaceVariant,
                      ),
                    ),
                    if (active)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Badge(
                          backgroundColor: c.primary,
                          textColor: c.onPrimary,
                          largeSize: 23,
                          label: Text(
                            unread > 99 ? '99+' : '$unread',
                            semanticsLabel: '$unread unread updates',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChatBubble extends StatelessWidget {
  final bool mine;
  final String time;
  final ChatReceipt? receipt;
  final Widget child;
  const ChatBubble({
    super.key,
    required this.mine,
    required this.time,
    required this.child,
    this.receipt,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final color = mine ? AppColors.ink : c.onSurface;
    final meta = mine ? AppColors.ink : c.onSurfaceVariant;
    const round = Radius.circular(19), tip = Radius.circular(5);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width * .8)
              .clamp(0, 500)
              .toDouble(),
        ),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
        decoration: BoxDecoration(
          color: mine ? AppColors.brand : c.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
          borderRadius: BorderRadius.only(
            topLeft: round,
            topRight: round,
            bottomLeft: mine ? round : tip,
            bottomRight: mine ? tip : round,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            DefaultTextStyle.merge(
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 16,
                color: color,
              ),
              child: child,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  time,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    color: meta,
                  ),
                ),
                if (mine && receipt != null)
                  Icon(
                    receipt == ChatReceipt.sent
                        ? Icons.done_rounded
                        : Icons.done_all_rounded,
                    semanticLabel: receipt!.name,
                    size: 18,
                    color: meta,
                  ),
                if (mine && receipt == ChatReceipt.read)
                  Text(
                    'Read',
                    style: theme.textTheme.labelSmall?.copyWith(color: meta),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String chatInitials(String name) {
  final parts = name
      .trim()
      .replaceFirst(RegExp(r'^dr\.?\s+', caseSensitive: false), '')
      .split(RegExp(r'\s+'));
  if (parts.first.isEmpty) return '?';
  return (parts.first.characters.first +
          (parts.length > 1 ? parts.last.characters.first : ''))
      .toUpperCase();
}

class ChatAvatar extends StatelessWidget {
  final String name;
  final double radius;
  const ChatAvatar(this.name, {super.key, this.radius = 25});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.brand.withValues(alpha: .24),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: FittedBox(
          child: Text(
            chatInitials(name),
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
              fontSize: 17,
            ),
          ),
        ),
      ),
    ),
  );
}

enum InboxFilter { all, unread, closed }

bool matchesChat(
  Map<String, dynamic> data,
  InboxFilter filter,
  String query, {
  bool doctor = false,
}) {
  final term = query.trim().toLowerCase();
  if (filter == InboxFilter.unread &&
      (data[doctor ? 'doctorUnread' : 'patientUnread'] as num? ?? 0) <= 0)
    return false;
  if (filter == InboxFilter.closed &&
      !const {
        'completed',
        'declined',
        'cancelled',
        'expired',
        'refund_requested',
      }.contains(data['status']))
    return false;
  return term.isEmpty ||
      [
        'doctorName',
        'doctorSpecialty',
        'systemOfMedicine',
      ].any((k) => (data[k] ?? '').toString().toLowerCase().contains(term));
}
