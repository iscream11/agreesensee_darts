import '../../models/crop_declaration.dart';
import '../../models/enums.dart' show SaturationLevel;
import '../constants/app_constants.dart';
import '../utils/formatters.dart';
import 'record_scope.dart';
import 'saturation_engine.dart'
    show DemandFigure, SaturationEngine, SaturationWindow;

/// The recorded demand for a crop over one harvest week. Every screen builds
/// it the same way ([DemandFigure.resolve]), so a week is judged against the
/// same demand records the saturation ratings use.
typedef WeeklyDemand = DemandFigure Function(
    String cropId, SaturationWindow week);

/// The standing plantings of one crop expected to harvest in one ISO week
/// (Monday–Sunday), and their totals.
///
/// Every figure is derived from [supply], which holds exactly the
/// declarations [scope] counts, so "5 farmers" here is the number of distinct
/// farmers in the list a drill-down shows.
class HarvestPeak {
  HarvestPeak({
    required this.cropId,
    required DateTime weekStart,
    required List<CropDeclaration> declarations,
    this.threshold = AppConstants.harvestCongestionThreshold,
    this.weekDemand,
  })  : weekStart = DateTime(weekStart.year, weekStart.month, weekStart.day),
        supply = DeclarationTally(declarations);

  final String cropId;
  final DateTime weekStart;
  final DeclarationTally supply;

  /// Farmers in one week at or above which the week is congested.
  final int threshold;

  /// The demand recorded for [cropId] over this week, when known. Null leaves
  /// the farmer count as the only test.
  final DemandFigure? weekDemand;

  /// Monday to Sunday of this week.
  SaturationWindow get week => SaturationWindow.week(weekStart);

  /// The counting rule: standing plantings of [cropId] harvesting this week.
  DeclarationScope get scope =>
      DeclarationScope.standing(cropId: cropId, harvestWindow: week);

  String get weekLabel => Fmt.isoWeekLabel(weekStart);

  /// The week as shown to people, e.g. "Feb 8–14".
  String get weekRangeLabel => Fmt.weekRange(week.start);

  /// Distinct farmers harvesting this crop this week.
  int get farmerCount => supply.farmerCount;

  double get volumeTons => supply.expectedYieldTons;

  /// Recorded demand for the week in tons, or null when none is on record.
  double? get weekDemandTons {
    final d = weekDemand;
    return d != null && d.isRecorded && d.tons > 0 ? d.tons : null;
  }

  /// This week's expected harvest divided by the week's recorded demand.
  double? get demandIndex {
    final demand = weekDemandTons;
    return demand == null ? null : volumeTons / demand;
  }

  /// True when more is due to harvest this week than the recorded demand for
  /// the week, by the same bands as the saturation ratings.
  bool get exceedsRecordedDemand {
    final i = demandIndex;
    return i != null &&
        SaturationEngine.levelForIndex(i) == SaturationLevel.high;
  }

  /// True when the farmers harvesting this crop this week meet the congestion
  /// threshold, or the week's harvest is more than its recorded demand
  /// (risk of simultaneous market dumping).
  bool get isCongested => farmerCount >= threshold || exceedsRecordedDemand;

  /// Why the week is congested, in words; empty when it is not.
  String get congestionReason {
    final reasons = <String>[
      if (farmerCount >= threshold) '$farmerCount farmers harvest it together',
      if (exceedsRecordedDemand)
        '${Fmt.tons(volumeTons)} is due against ${Fmt.tons(weekDemandTons!)} '
            'of recorded demand for the week',
    ];
    return reasons.join('; ');
  }

  /// Whether the week ended before [day].
  bool endedBefore(DateTime day) =>
      week.end.isBefore(DateTime(day.year, day.month, day.day));

  String get cropName => CropCatalog.nameFor(cropId);
}

/// A staggering recommendation to resolve a congested harvest window
/// (Phase 9 — Harvest Synchronization).
class SyncSuggestion {
  const SyncSuggestion({
    required this.peak,
    required this.suggestedShiftDays,
    required this.alternativeCropIds,
    required this.message,
  });

  final HarvestPeak peak;

  /// Days to delay/advance planting to move out of the congested window.
  final int suggestedShiftDays;
  final List<String> alternativeCropIds;
  final String message;
}

/// Harvest synchronization logic: detect congested harvest peaks and propose
/// staggering / intercropping / alternative-crop mitigations.
///
/// Implements Objective 1's "automated harvest timelines to mitigate the risk
/// of local oversupply" and feeds the cooperative supply-chain dashboard
/// (Objective 3).
class HarvestSyncEngine {
  const HarvestSyncEngine._();

  /// Monday of the ISO week containing [date].
  static DateTime weekStart(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    return d.subtract(Duration(days: d.weekday - 1));
  }

  /// Bucket standing declarations ([DeclarationScope.standing]) by crop ×
  /// harvest week and flag congestion.
  ///
  /// With [from], weeks that ended before that day are left out: a harvest
  /// week already past cannot be staggered, and is not "upcoming".
  static List<HarvestPeak> peaks(
    List<CropDeclaration> declarations, {
    int threshold = AppConstants.harvestCongestionThreshold,
    DateTime? from,
    WeeklyDemand? demandForWeek,
  }) {
    const standing = DeclarationScope.standing();
    final buckets = <(String, DateTime), List<CropDeclaration>>{};
    for (final d in declarations) {
      if (!standing.includes(d)) continue;
      buckets
          .putIfAbsent((d.cropId, weekStart(d.expectedHarvestDate)), () => [])
          .add(d);
    }

    final result = <HarvestPeak>[
      for (final MapEntry(key: (cropId, ws), value: group) in buckets.entries)
        HarvestPeak(
          cropId: cropId,
          weekStart: ws,
          declarations: group..sort(DeclarationScope.compareByHarvest),
          threshold: threshold,
          weekDemand: demandForWeek?.call(cropId, SaturationWindow.week(ws)),
        ),
    ];
    if (from != null) result.removeWhere((p) => p.endedBefore(from));

    result.sort((a, b) {
      final byWeek = a.weekStart.compareTo(b.weekStart);
      return byWeek != 0 ? byWeek : a.cropName.compareTo(b.cropName);
    });
    return result;
  }

  /// Produce staggering suggestions for the congested peaks only — upcoming
  /// weeks (from [from], default today) only.
  static List<SyncSuggestion> suggestions(
    List<CropDeclaration> declarations, {
    int threshold = AppConstants.harvestCongestionThreshold,
    DateTime? from,
    WeeklyDemand? demandForWeek,
  }) {
    final congested = peaks(declarations,
            threshold: threshold,
            from: from ?? DateTime.now(),
            demandForWeek: demandForWeek)
        .where((p) => p.isCongested);
    return congested.map((peak) {
      final crop = CropCatalog.byIdOrFirst(peak.cropId);
      // Shift by roughly a fifth of the growth cycle (min 7 days) to spread the
      // window without missing the season.
      final shift = (crop.growthDurationDays * 0.2).round().clamp(7, 30);
      return SyncSuggestion(
        peak: peak,
        suggestedShiftDays: shift,
        alternativeCropIds: crop.companions,
        message:
            '${peak.cropName} harvests in the week of ${peak.weekRangeLabel}: '
            '${peak.congestionReason}. '
            'Stagger planting by ~$shift days, intercrop, or shift to '
            '${crop.companions.map(CropCatalog.nameFor).join(' / ')} to avoid '
            'simultaneous market dumping.',
      );
    }).toList();
  }

  /// Weekly supply projection for one crop over the next [weeks] ISO weeks —
  /// the time series the cooperative dashboard charts (Objective 3).
  static List<HarvestPeak> projectionForCrop(
    List<CropDeclaration> declarations,
    String cropId, {
    int weeks = 12,
    WeeklyDemand? demandForWeek,
  }) {
    final all = peaks(declarations, demandForWeek: demandForWeek)
        .where((p) => p.cropId == cropId)
        .toList();
    final today = weekStart(DateTime.now());
    final series = <HarvestPeak>[];
    for (var i = 0; i < weeks; i++) {
      final ws = DateTime(today.year, today.month, today.day + i * 7);
      final match = all.where((p) => _sameWeek(p.weekStart, ws)).toList();
      series.add(match.isNotEmpty
          ? match.first
          : HarvestPeak(
              cropId: cropId,
              weekStart: ws,
              declarations: const [],
              weekDemand: demandForWeek?.call(cropId, SaturationWindow.week(ws)),
            ));
    }
    return series;
  }

  /// The weeks [projectionForCrop] plots, as one window: Monday of this week
  /// to the Sunday [weeks] weeks later.
  static SaturationWindow projectionWindow({int weeks = 12, DateTime? from}) {
    final ws = weekStart(from ?? DateTime.now());
    return SaturationWindow(ws, DateTime(ws.year, ws.month, ws.day + weeks * 7 - 1));
  }

  static bool _sameWeek(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}
