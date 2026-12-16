import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/logic/crop_calendar_engine.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  late AgronomyDataset agronomy;

  setUp(() {
    agronomy = AgronomyDataset.fromJson(
      varieties: asset('crop_varieties'),
      stages: asset('crop_growth_stages'),
      schedule: asset('crop_activity_schedule'),
      suitability: asset('barangay_suitability'),
    );
  });

  List<String> namesFor(String cropId) =>
      agronomy.varietiesFor(cropId).map((v) => v.name).toList();

  test('crops grown in lowland and highland offer both', () {
    for (final crop in ['ampalaya', 'string_beans', 'squash']) {
      expect(namesFor(crop), ['Lowland', 'Highland'], reason: crop);
    }
  });

  test('crops grown primarily in lowland offer Lowland only', () {
    for (final crop in ['okra', 'eggplant']) {
      expect(namesFor(crop), ['Lowland'], reason: crop);
    }
  });

  test('crops outside the classification table keep their cultivars', () {
    expect(namesFor('tomato'), contains('Diamante Max'));
    expect(namesFor('corn'), contains('Sweet Grande'));
    expect(namesFor('pechay'), contains('Black Behi'));
  });

  test(
    'a classification matures on the crop baseline, so harvest dates agree',
    () {
      final planting = DateTime(2026, 3, 1);
      final baseline = {
        'ampalaya': 70,
        'string_beans': 60,
        'squash': 85,
        'okra': 55,
        'eggplant': 80,
      };
      baseline.forEach((crop, days) {
        for (final v in agronomy.varietiesFor(crop)) {
          expect(v.maturityDays, days, reason: '$crop ${v.name}');
          expect(
            CropCalendarEngine.harvestDateFor(
              cropId: crop,
              plantingDate: planting,
              agronomy: agronomy,
              variety: v.name,
              fallbackGrowthDays: days,
            ),
            planting.add(Duration(days: days)),
            reason: '$crop ${v.name}',
          );
        }
      });
    },
  );
}
