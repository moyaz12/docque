import 'package:flutter/material.dart';

/// Shared spacing and surfaces; all text retains the device's scaling settings.
class AppPageBody extends StatelessWidget {
  final Widget child;
  const AppPageBody({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.topCenter,
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 680), child: child));
}
class AppSectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const AppSectionCard({super.key, required this.child, this.padding = const EdgeInsets.all(20)});
  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero,
    child: Padding(padding: padding, child: child));
}
class AppInfoRow extends StatelessWidget {
  final IconData icon;
  final String title, value;
  const AppInfoRow({super.key, required this.icon, required this.title, required this.value});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 3), Text(value, style: Theme.of(context).textTheme.bodyMedium),
      ])),
    ]));
}
class AppNotice extends StatelessWidget {
  final String text;
  final bool error;
  const AppNotice({super.key, required this.text, this.error = false});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(width: double.infinity, padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: error ? scheme.errorContainer : scheme.primaryContainer.withValues(alpha: .22),
        borderRadius: BorderRadius.circular(16)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(error ? Icons.error_outline : Icons.info_outline, size: 19,
          color: error ? scheme.onErrorContainer : scheme.primary),
        const SizedBox(width: 10), Expanded(child: Text(text,
          style: TextStyle(fontSize: 13, height: 1.45, color: error ? scheme.onErrorContainer : scheme.onSurface))),
      ]));
  }
}
class AppActionBar extends StatelessWidget {
  final Widget child;
  const AppActionBar({super.key, required this.child});
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface,
      border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
    child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: child)))));
}

class AppEmptyState extends StatelessWidget {
  final IconData icon;
  final String title, message;
  const AppEmptyState({super.key, required this.icon, required this.title, required this.message});
  @override
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(
    padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(radius: 30, backgroundColor: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .3),
        child: Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary)),
      const SizedBox(height: 16), Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8), Text(message, textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ])));
}

/// Light-blue brand headers keep navy text even when the body uses dark mode.
class AppBrandHeader extends StatelessWidget {
  final Widget child;
  const AppBrandHeader({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(data: theme.copyWith(
      textTheme: theme.textTheme.apply(bodyColor: const Color(0xFF153544), displayColor: const Color(0xFF153544)),
      colorScheme: theme.colorScheme.copyWith(onSurface: const Color(0xFF153544),
        onSurfaceVariant: const Color(0xFF546E7A), primary: const Color(0xFF17647A))),
      child: DefaultTextStyle.merge(style: const TextStyle(color: Color(0xFF153544)),
        child: IconTheme.merge(data: const IconThemeData(color: Color(0xFF153544)), child: child)));
  }
}
