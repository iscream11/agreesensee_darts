import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/logic/recommendation_engine.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/models/enums.dart';
import 'package:flutter_test/flutter_test.dart';

/// Guards the advisory's numbers against data drift.
///
/// The bundled `crop_agronomics.json` once lagged the generator by a release:
/// every crop's yield was stale (eggplant read 8 t/ha instead of 18), which
/// silently skewed the profit ranking and every expected-yield figure the
/// advisory showed. These checks tie the three copies of the crop data — the
/// generated JSON the app loads, the CSV appendix, and the offline catalog —
/// together, and check the advisory covers every crop.
void main() {
  List<Map<String, dynamic>> json(String name) =>
      (jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();

  List<Map<String, String>> csv(String name) {
    final lines = File('datasets/$name.csv')
        .readAsLinesSync()
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final header = lines.first.split(',');
    return [
      for (final l in lines.skip(1))
        {for (var i = 0; i < header.length; i++) header[i]: l.split(',')[i]},
    ];
  }

  final market = MarketDataset.fromJson(
    agronomics: json('crop_agronomics'),
    costs: json('production_costs'),
    prices: json('market_prices_monthly'),
    demand: json('demand_baselines'),
  );

  test('every catalog crop has a full calibration', () {
    for (final crop in CropCatalog.crops) {
      final cal = market.forCrop(crop.id);
      expect(cal, isNotNull, reason: '${crop.id} missing from dataset');
      expect(cal!.meanYieldKgPerHa, greaterThan(0), reason: crop.id);
      expect(cal.totalCostPerHa, greaterThan(0), reason: crop.id);
      expect(cal.baselinePricePerKg, greaterThan(0), reason: crop.id);
      expect(cal.annualDemandTons, greaterThan(0), reason: crop.id);
    }
    expect(market.calibrations.keys.toSet(),
        CropCatalog.crops.map((c) => c.id).toSet());
  });

  test('bundled JSON matches the CSV appendix', () {
    for (final row in csv('crop_agronomics')) {
      final cal = market.forCrop(row['crop_id']!)!;
      expect(cal.meanYieldKgPerHa,
          closeTo(double.parse(row['yield_mean_t_ha']!) * 1000, 0.01),
          reason: '${row['crop_id']} yield: JSON stale — run '
              'dart run tool/generate_datasets.dart');
      expect(cal.minYieldKgPerHa,
          closeTo(double.parse(row['yield_min_t_ha']!) * 1000, 0.01));
      expect(cal.maxYieldKgPerHa,
          closeTo(double.parse(row['yield_max_t_ha']!) * 1000, 0.01));
      expect(cal.growthDurationDays, int.parse(row['growth_days']!));
    }
    for (final row in csv('production_costs')) {
      expect(market.forCrop(row['crop_id']!)!.totalCostPerHa,
          closeTo(double.parse(row['total_per_ha']!), 0.01));
    }
  });

  test('offline catalog mirrors the calibrated dataset', () {
    for (final crop in CropCatalog.crops) {
      final cal = market.forCrop(crop.id)!;
      expect(crop.baselineYieldPerHa, closeTo(cal.meanYieldKgPerHa, 0.01),
          reason: '${crop.id} yield');
      expect(crop.baselinePricePerKg, closeTo(cal.baselinePricePerKg, 0.01),
          reason: '${crop.id} price');
      expect(crop.baselineCostPerHa, closeTo(cal.totalCostPerHa, 0.01),
          reason: '${crop.id} cost');
      expect(crop.landSuitabilityScore, closeTo(cal.landSuitability, 0.01),
          reason: '${crop.id} suitability');
      expect(crop.growthDurationDays, cal.growthDurationDays,
          reason: '${crop.id} growth days');
      expect(crop.projectedDemandTons, closeTo(cal.annualDemandTons, 0.01),
          reason: '${crop.id} demand');
      for (final s in Season.values) {
        expect(crop.suitsSeason(s), cal.suitsSeason(s),
            reason: '${crop.id} season ${s.label}');
      }
    }
  });

  test('advisory ranks every crop, with consistent figures', () {
    final recs = RecommendationEngine.recommend(
      farm: null,
      allDeclarations: const [],
      season: Season.dry,
      barangay: AppConstants.barangays.first,
      calibration: market.calibrations,
      agronomy: AgronomyDataset.empty,
    );
    expect(recs.map((r) => r.crop.id).toSet(),
        CropCatalog.crops.map((c) => c.id).toSet());
    for (var i = 1; i < recs.length; i++) {
      expect(recs[i - 1].score, greaterThanOrEqualTo(recs[i].score));
    }
    for (final r in recs) {
      final cal = market.forCrop(r.crop.id)!;
      expect(r.costPerHa, cal.totalCostPerHa);
      expect(r.baselinePricePerKg, cal.baselinePricePerKg);
      expect(r.expectedYieldPerHa,
          closeTo(cal.meanYieldKgPerHa * r.suitabilityScore, 0.01));
      expect(r.suitsSeason, cal.suitsSeason(Season.dry));
      // The rationale must not contradict the season bar.
      expect(r.rationale.startsWith('Off-season'), !r.suitsSeason,
          reason: r.crop.id);
    }
  });
}
