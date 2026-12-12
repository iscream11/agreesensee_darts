import 'package:agrisense/core/logic/alert_engine.dart';
import 'package:agrisense/core/logic/harvest_sync_engine.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/models/calamity_report.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/planned_activity.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the farmer is told, and when: the rules behind the bell and behind the
/// reminders scheduled on the phone.
void main() {
  final now = DateTime(2026, 7, 10, 9);
  final today = DateTime(2026, 7, 10);

  PlannedActivity task(String id, DateTime on,
          {PlannedActivityStatus status = PlannedActivityStatus.pending,
          String decl = 'd1',
          String title = 'Apply fertilizer'}) =>
      PlannedActivity(
        id: id,
        declarationId: decl,
        farmerId: 'f1',
        activity: ActivityType.fertilizing,
        title: title,
        scheduledOn: on,
        daysAfterPlanting: 10,
        status: status,
      );

  CropDeclaration planting(String id,
          {String farmer = 'f1',
          String crop = 'ampalaya',
          DateTime? harvest}) =>
      CropDeclaration(
        id: id,
        farmerId: farmer,
        farmId: 'farm-$farmer',
        cropId: crop,
        variety: 'Galaxy',
        areaHa: 1,
        plantingDate: DateTime(2026, 6, 1),
        expectedHarvestDate: harvest ?? DateTime(2026, 8, 5),
        expectedYieldKg: 12000,
        barangay: 'Igpaho',
        status: DeclarationStatus.active,
      );

  List<AppAlert> build({
    List<PlannedActivity> planned = const [],
    List<CropDeclaration> mine = const [],
    List<SaturationResult> saturation = const [],
    List<SyncSuggestion> congestion = const [],
    List<CalamityReport> calamities = const [],
  }) =>
      AlertEngine.build(
        now: now,
        farmerId: 'f1',
        planned: planned,
        myDeclarations: mine,
        saturation: saturation,
        congestion: congestion,
        calamities: calamities,
      );

  group('crop calendar', () {
    test('overdue and due-today tasks each become one alert, not one per task',
        () {
      final alerts = build(mine: [
        planting('d1')
      ], planned: [
        task('a', DateTime(2026, 7, 7)),
        task('b', DateTime(2026, 7, 8)),
        task('c', today),
        task('d', DateTime(2026, 7, 20)),
        task('e', DateTime(2026, 7, 1), status: PlannedActivityStatus.done),
      ]);
      final overdue =
          alerts.singleWhere((a) => a.kind == AlertKind.tasksOverdue);
      final due = alerts.singleWhere((a) => a.kind == AlertKind.tasksToday);
      expect(overdue.title, '2 farm tasks are overdue');
      expect(overdue.body, contains('Ampalaya'));
      expect(due.title, '1 farm task is due today');
      // The phone delivers these on schedule; the app must not also push them.
      expect(overdue.notifyNow, isFalse);
      expect(due.notifyNow, isFalse);
    });

    test('nothing scheduled means no task alerts', () {
      expect(build(planned: [task('d', DateTime(2026, 7, 20))]), isEmpty);
    });

    test('reminders: one per day with tasks, within the horizon, pending only',
        () {
      final reminders = AlertEngine.remindersFor(
        [
          task('a', DateTime(2026, 7, 12), title: 'Irrigate'),
          task('b', DateTime(2026, 7, 12), title: 'Weed'),
          task('c', DateTime(2026, 7, 15)),
          task('past', DateTime(2026, 7, 1)),
          task('done', DateTime(2026, 7, 13),
              status: PlannedActivityStatus.done),
          task('far', DateTime(2026, 12, 1)),
        ],
        {'d1': 'Ampalaya'},
        now: now,
      );
      expect(reminders.map((r) => r.day),
          [DateTime(2026, 7, 12), DateTime(2026, 7, 15)]);
      expect(reminders.first.count, 2);
      expect(reminders.first.summary, contains('Irrigate — Ampalaya'));
    });

    test('a long day is summarised, not listed in full', () {
      final reminders = AlertEngine.remindersFor(
        [for (var i = 0; i < 5; i++) task('t$i', DateTime(2026, 7, 12), title: 'Job $i')],
        const {},
        now: now,
      );
      expect(reminders.single.summary, endsWith('and 2 more'));
    });
  });

  group('oversupply', () {
    SaturationResult result(
        {required double supplyKg, required double demandTons}) {
      final declarations = [
        planting('d1', harvest: now.add(const Duration(days: 20))).copyWith(
            expectedYieldKg: supplyKg),
      ];
      return SaturationEngine.forCrop(
        cropId: 'ampalaya',
        declarations: declarations,
        window: SaturationWindow(today, today.add(const Duration(days: 90))),
        demand: DemandFigure(
          tons: demandTons,
          source: DemandSource.cooperative,
          contributorCount: 1,
        ),
      );
    }

    test('warns a farmer growing a crop whose index is high', () {
      final r = result(supplyKg: 30000, demandTons: 10);
      expect(r.level, SaturationLevel.high);
      final alerts =
          build(mine: [planting('d1', harvest: now.add(const Duration(days: 20)))], saturation: [r]);
      final a = alerts.singleWhere((a) => a.kind == AlertKind.oversupply);
      expect(a.title, 'Oversupply risk: Ampalaya');
      expect(a.severity, AlertSeverity.warning);
      expect(a.notifyNow, isTrue);
      // Re-announced at most once a month.
      expect(a.id, 'oversupply:ampalaya:2026-7');
    });

    test('says nothing to a farmer who is not growing that crop', () {
      final r = result(supplyKg: 30000, demandTons: 10);
      expect(
          build(mine: [planting('d2', crop: 'okra')], saturation: [r])
              .where((a) => a.kind == AlertKind.oversupply),
          isEmpty);
    });

    test('says nothing when supply is within demand', () {
      final r = result(supplyKg: 5000, demandTons: 20);
      expect(r.level, SaturationLevel.low);
      expect(
          build(mine: [planting('d1', harvest: now.add(const Duration(days: 20)))], saturation: [r])
              .where((a) => a.kind == AlertKind.oversupply),
          isEmpty);
    });
  });

  group('calamity report decisions', () {
    CalamityReport report(VerificationStatus s,
            {String farmer = 'f1', String? note}) =>
        CalamityReport(
          id: 'c1',
          farmerId: farmer,
          barangay: 'Igpaho',
          type: CalamityType.typhoon,
          occurredOn: DateTime(2026, 7, 1),
          affectedAreaHa: 0.3,
          lossPercent: 35,
          status: s,
          verifierNote: note,
          verifiedAt: DateTime(2026, 7, 9),
        );

    test('a decision on the farmer\'s report is an alert; the note comes along',
        () {
      final alerts = build(calamities: [
        report(VerificationStatus.declined, note: 'Photos show a different field')
      ]);
      final a = alerts.single;
      expect(a.kind, AlertKind.calamityUpdate);
      expect(a.title, 'Your typhoon report: Declined');
      expect(a.body, contains('Photos show a different field'));
      expect(a.severity, AlertSeverity.warning);
      // A new status is a new alert id, so it is announced again.
      expect(a.id, 'calamity:c1:declined');
      expect(build(calamities: [report(VerificationStatus.verified)]).single.id,
          'calamity:c1:verified');
    });

    test('a report still "submitted" is not news, nor is someone else\'s', () {
      expect(build(calamities: [report(VerificationStatus.submitted)]), isEmpty);
      expect(
          build(calamities: [
            report(VerificationStatus.verified, farmer: 'someone-else')
          ]),
          isEmpty);
    });
  });

  test('warnings come before information', () {
    final alerts = build(mine: [
      planting('d1')
    ], planned: [
      task('a', DateTime(2026, 7, 8)),
      task('b', today),
    ]);
    expect(alerts.map((a) => a.kind),
        [AlertKind.tasksOverdue, AlertKind.tasksToday]);
  });
}
