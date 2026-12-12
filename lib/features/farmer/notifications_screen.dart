import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/alert_engine.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../providers/alert_providers.dart';
import '../../providers/data_providers.dart';
import 'crop_calendar_screen.dart';

IconData _iconFor(AlertKind kind) => switch (kind) {
      AlertKind.tasksOverdue => Icons.event_busy,
      AlertKind.tasksToday => Icons.event_available,
      AlertKind.oversupply => Icons.trending_up,
      AlertKind.harvestCongestion => Icons.date_range,
      AlertKind.calamityUpdate => Icons.report_problem_outlined,
    };

Color _colorFor(AlertSeverity s) => switch (s) {
      AlertSeverity.critical => AppColors.danger,
      AlertSeverity.warning => AppColors.warning,
      AlertSeverity.info => AppColors.info,
    };

/// The bell in the dashboard header: opens [NotificationsScreen], with a badge
/// counting the alerts not yet read.
class AlertBell extends ConsumerWidget {
  const AlertBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadAlertCountProvider);
    return IconButton(
      key: const ValueKey('alert-bell'),
      tooltip: unread == 0 ? 'Alerts' : '$unread new alerts',
      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const NotificationsScreen())),
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 9 ? '9+' : '$unread'),
        child: const Icon(Icons.notifications_outlined),
      ),
    );
  }
}

/// Every current alert — overdue and due farm tasks, oversupply and crowded
/// harvest warnings, and decisions on calamity reports — plus the switch that
/// controls whether they are also pushed to the phone.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(alertsProvider);
    final read = ref.watch(readAlertsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Alerts'),
        actions: [
          TextButton(
            onPressed: () => ref
                .read(readAlertsProvider.notifier)
                .markRead((alerts.valueOrNull ?? const []).map((a) => a.id)),
            child: const Text('Mark all read'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(plannedActivitiesProvider);
          ref.invalidate(calamityProvider);
          await ref.read(alertsProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const _ReminderSettings(),
            const SizedBox(height: 12),
            AsyncValueView(
              value: alerts,
              onRetry: () => ref.invalidate(alertsProvider),
              data: (list) {
                if (list.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: EmptyState(
                      icon: Icons.notifications_none,
                      title: "You're all caught up",
                      message: 'Overdue farm tasks, oversupply warnings and '
                          'decisions on your reports will show up here.',
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final a in list)
                      _AlertTile(
                        alert: a,
                        unread: !read.contains(a.id),
                        onTap: () {
                          ref.read(readAlertsProvider.notifier).markRead([a.id]);
                          if (a.kind == AlertKind.tasksOverdue ||
                              a.kind == AlertKind.tasksToday) {
                            Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => const CropCalendarScreen()));
                          }
                        },
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile(
      {required this.alert, required this.unread, required this.onTap});

  final AppAlert alert;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _colorFor(alert.severity);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: 0.12),
                child: Icon(_iconFor(alert.kind), color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(alert.title,
                              style: TextStyle(
                                  fontWeight: unread
                                      ? FontWeight.w800
                                      : FontWeight.w600)),
                        ),
                        if (unread)
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                                color: color, shape: BoxShape.circle),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(alert.body, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 6),
                    Text(Fmt.relativeDays(alert.at),
                        style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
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

class _ReminderSettings extends ConsumerStatefulWidget {
  const _ReminderSettings();

  @override
  ConsumerState<_ReminderSettings> createState() => _ReminderSettingsState();
}

class _ReminderSettingsState extends ConsumerState<_ReminderSettings> {
  bool? _permitted;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final ok = await ref.read(notificationServiceProvider).isPermitted();
    if (mounted) setState(() => _permitted = ok);
  }

  @override
  Widget build(BuildContext context) {
    if (!NotificationService.supported) {
      return const SizedBox.shrink();
    }
    final enabled = ref.watch(remindersEnabledProvider);
    final theme = Theme.of(context);
    final blocked = enabled && _permitted == false;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const ValueKey('reminders-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Phone reminders',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text(
                  'A notification at 7 am on days you have farm tasks, and at '
                  '6 pm the evening before — even when the app is closed.'),
              value: enabled,
              onChanged: (v) async {
                await ref.read(remindersEnabledProvider.notifier).set(v);
                if (v) {
                  await ref.read(notificationServiceProvider).requestPermission();
                }
                await _check();
              },
            ),
            if (blocked) ...[
              const SizedBox(height: 4),
              Text(
                'Notifications are blocked for AgriSense on this phone, so '
                'reminders cannot be shown.',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AppColors.danger),
              ),
              TextButton(
                onPressed: () async {
                  await ref.read(notificationServiceProvider).openSettings();
                },
                child: const Text('Open phone settings'),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Oversupply and harvest warnings are checked each time you open '
              'the app and appear below.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
