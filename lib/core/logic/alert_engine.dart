import '../../models/calamity_report.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/planned_activity.dart';
import '../constants/app_constants.dart';
import '../utils/formatters.dart';
import 'calamity_review.dart';
import 'harvest_sync_engine.dart';
import 'saturation_engine.dart';

/// What an alert is about. The UI chooses the icon, so this engine stays free of
/// Flutter and testable as plain Dart.
enum AlertKind {
  tasksOverdue,
  tasksToday,
  oversupply,
  harvestCongestion,
  calamityUpdate,
}

enum AlertSeverity { info, warning, critical }

/// One thing the farmer should know about.
class AppAlert {
  const AppAlert({
    required this.id,
    required this.kind,
    required this.severity,
    required this.title,
    required this.body,
    required this.at,
    this.notifyNow = true,
  });

  /// Stable across rebuilds, so "already read" and "already notified" can be
  /// remembered. Changes when the situation does (a new month, a new status).
  final String id;
  final AlertKind kind;
  final AlertSeverity severity;
  final String title;
  final String body;

  /// When it became relevant — the order of the notification list.
  final DateTime at;

  /// Whether to also push it to the system tray when it first appears. False
  /// for crop-calendar tasks: those are delivered on schedule by the OS, even
  /// with the app closed (see `NotificationService.syncCalendar`).
  final bool notifyNow;
}

/// Turns the farmer's records into [AppAlert]s. Pure: the same records give the
/// same alerts, which is what lets the app remember which it has already shown.
///
/// * **Crop calendar** — tasks overdue, and tasks due today.
/// * **Oversupply** — a crop the farmer has growing whose Market Saturation
///   Index over the coming window is *High Risk*.
/// * **Harvest congestion** — the week the farmer's own crop is expected to be
///   harvested has crowded harvests (the staggering advice comes with it).
/// * **Calamity reports** — a technician or the MAO moved the farmer's report.
class AlertEngine {
  const AlertEngine._();

  static List<AppAlert> build({
    required DateTime now,
    required String farmerId,
    required List<PlannedActivity> planned,
    required List<CropDeclaration> myDeclarations,
    required List<SaturationResult> saturation,
    required List<SyncSuggestion> congestion,
    required List<CalamityReport> calamities,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final alerts = <AppAlert>[];
    final cropNameOf = {for (final d in myDeclarations) d.id: d.cropName};

    // ── Crop calendar ───────────────────────────────────────────────────────
    final pending = planned.where((a) => a.isPending).toList()
      ..sort((a, b) => a.scheduledOn.compareTo(b.scheduledOn));
    final overdue = pending.where((a) => a.isOverdue(now)).toList();
    final dueToday = pending.where((a) => a.isDueOn(today)).toList();

    String describe(PlannedActivity a) {
      final crop = cropNameOf[a.declarationId];
      return crop == null ? a.title : '${a.title} ($crop)';
    }

    String listOf(List<PlannedActivity> items) {
      final shown = items.take(3).map(describe).join(', ');
      final more = items.length > 3 ? ' and ${items.length - 3} more' : '';
      return '$shown$more';
    }

    if (overdue.isNotEmpty) {
      alerts.add(AppAlert(
        id: 'tasks-overdue:${_ymd(today)}:${overdue.length}',
        kind: AlertKind.tasksOverdue,
        severity: AlertSeverity.warning,
        title: overdue.length == 1
            ? '1 farm task is overdue'
            : '${overdue.length} farm tasks are overdue',
        body: '${listOf(overdue)}. Do them, or mark them skipped, on the '
            'crop calendar.',
        at: overdue.first.scheduledOn,
        notifyNow: false,
      ));
    }
    if (dueToday.isNotEmpty) {
      alerts.add(AppAlert(
        id: 'tasks-today:${_ymd(today)}:${dueToday.length}',
        kind: AlertKind.tasksToday,
        severity: AlertSeverity.info,
        title: dueToday.length == 1
            ? '1 farm task is due today'
            : '${dueToday.length} farm tasks are due today',
        body: listOf(dueToday),
        at: today,
        notifyNow: false,
      ));
    }

    // ── Oversupply on the farmer's own crops ────────────────────────────────
    final seenCrops = <String>{};
    for (final r in saturation) {
      if (r.level != SaturationLevel.high) continue;
      final mine = myDeclarations.where(r.scope.includes).toList();
      if (mine.isEmpty || !seenCrops.add(r.cropId)) continue;
      final harvest = mine.map((d) => d.expectedHarvestDate).reduce(
          (a, b) => a.isBefore(b) ? a : b);
      alerts.add(AppAlert(
        id: 'oversupply:${r.cropId}:${today.year}-${today.month}',
        kind: AlertKind.oversupply,
        severity: AlertSeverity.warning,
        title: 'Oversupply risk: ${r.cropName}',
        body: 'Farmers across the municipality expect ${Fmt.tons(r.expectedSupplyTons)} '
            'of ${r.cropName} against ${Fmt.tons(r.demandTons)} of recorded '
            'demand (index ${r.index!.toStringAsFixed(2)}). Yours harvests '
            'around ${Fmt.dateShort(harvest)} — prices may fall. Open Advisory '
            'for other crops, or talk to your cooperative about a buyer.',
        at: today,
      ));
    }

    // ── Harvest congestion on the farmer's own harvest week ─────────────────
    final seenPeaks = <String>{};
    for (final s in congestion) {
      final mine = myDeclarations.where((d) =>
          d.cropId == s.peak.cropId &&
          s.peak.scope.includes(d)).toList();
      if (mine.isEmpty) continue;
      final key = '${s.peak.cropId}:${_ymd(s.peak.weekStart)}';
      if (!seenPeaks.add(key)) continue;
      alerts.add(AppAlert(
        id: 'congestion:$key',
        kind: AlertKind.harvestCongestion,
        severity: AlertSeverity.warning,
        title: 'Crowded harvest week: ${s.peak.cropName}',
        body: s.message,
        at: today,
      ));
    }

    // ── Calamity report decisions ───────────────────────────────────────────
    for (final r in calamities) {
      if (r.farmerId != farmerId) continue;
      if (r.status == VerificationStatus.submitted) continue;
      final declined = r.status == VerificationStatus.declined;
      alerts.add(AppAlert(
        id: 'calamity:${r.id}:${r.status.wire}',
        kind: AlertKind.calamityUpdate,
        severity: declined ? AlertSeverity.warning : AlertSeverity.info,
        title: 'Your ${r.type.label.toLowerCase()} report: ${r.status.label}',
        body: [
          CalamityReview.explain(r.status),
          if (r.verifierNote != null) 'Note: ${r.verifierNote}',
        ].join(' '),
        at: r.verifiedAt ?? r.createdAt ?? r.occurredOn,
      ));
    }

    alerts.sort((a, b) {
      final bySeverity = b.severity.index.compareTo(a.severity.index);
      return bySeverity != 0 ? bySeverity : b.at.compareTo(a.at);
    });
    return alerts;
  }

  static String _ymd(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  /// One calendar-day reminder: [count] operations on [day].
  static List<CalendarReminder> remindersFor(
    List<PlannedActivity> planned,
    Map<String, String> cropNameByDeclaration, {
    required DateTime now,
    int horizonDays = AppConstants.reminderHorizonDays,
    int maxDays = 28,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final limit = today.add(Duration(days: horizonDays));
    final byDay = <DateTime, List<PlannedActivity>>{};
    for (final a in planned) {
      if (!a.isPending) continue;
      final day =
          DateTime(a.scheduledOn.year, a.scheduledOn.month, a.scheduledOn.day);
      if (day.isBefore(today) || day.isAfter(limit)) continue;
      byDay.putIfAbsent(day, () => []).add(a);
    }
    final days = byDay.keys.toList()..sort();
    return [
      for (final day in days.take(maxDays))
        CalendarReminder(
          day: day,
          titles: [
            for (final a in byDay[day]!)
              cropNameByDeclaration[a.declarationId] == null
                  ? a.title
                  : '${a.title} — ${cropNameByDeclaration[a.declarationId]}',
          ],
        ),
    ];
  }
}

/// The operations scheduled for one day, as one reminder.
class CalendarReminder {
  const CalendarReminder({required this.day, required this.titles});
  final DateTime day;
  final List<String> titles;

  int get count => titles.length;

  String get summary {
    final shown = titles.take(3).join(', ');
    return count > 3 ? '$shown and ${count - 3} more' : shown;
  }
}
