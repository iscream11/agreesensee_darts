import 'package:agrisense/core/logic/harvest_sync_engine.dart';
import 'package:agrisense/core/logic/saturation_engine.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Monday 8 Feb 2027, inside the week of the harvests below.
  final harvestDay = DateTime(2027, 2, 10);
  final from = DateTime(2026, 12, 16);

  CropDeclaration planting(
    String id,
    String farmer, {
    double kg = 7750,
    String crop = 'ampalaya',
  }) => CropDeclaration(
    id: id,
    farmerId: farmer,
    farmId: 'farm-$farmer',
    cropId: crop,
    variety: 'Lowland',
    areaHa: 1,
    plantingDate: DateTime(2026, 11, 20),
    expectedHarvestDate: harvestDay,
    expectedYieldKg: kg,
    barangay: 'Igpaho',
    status: DeclarationStatus.active,
  );

  // Three hubs recording 10 + 18 + 14 = 42 t of Ampalaya per 90 days, as in
  // the live data: 42 / 90 * 7 = 3.27 t a week.
  final hubs = [
    Bagsakan(
      id: 'a',
      name: 'A',
      barangay: 'Zone I',
      cropDemandTons: const {'ampalaya': 10},
    ),
    Bagsakan(
      id: 'b',
      name: 'B',
      barangay: 'Zone I',
      cropDemandTons: const {'ampalaya': 18},
    ),
    Bagsakan(
      id: 'c',
      name: 'C',
      barangay: 'Zone I',
      cropDemandTons: const {'ampalaya': 14},
    ),
  ];

  DemandFigure weekly(String cropId, SaturationWindow week) =>
      DemandFigure.resolve(
        cropId: cropId,
        signals: const [],
        bagsakans: hubs,
        window: week,
      );

  test('two farmers are congested when their harvest is far above the '
      'recorded demand for the week', () {
    final decls = [planting('1', 'f1'), planting('2', 'f2')]; // 15.5 t
    final peaks = HarvestSyncEngine.peaks(
      decls,
      from: from,
      demandForWeek: weekly,
    );
    expect(peaks, hasLength(1));
    final p = peaks.single;
    expect(p.farmerCount, 2);
    expect(p.weekDemandTons, closeTo(42 / 90 * 7, 1e-9));
    expect(p.demandIndex, closeTo(15.5 / (42 / 90 * 7), 1e-9));
    expect(p.exceedsRecordedDemand, isTrue);
    expect(p.isCongested, isTrue);
    expect(p.congestionReason, contains('recorded demand for the week'));
    expect(p.congestionReason, isNot(contains('together')));
  });

  test('the same harvest is not congested when no demand is on record', () {
    final decls = [planting('1', 'f1'), planting('2', 'f2')];
    final peaks = HarvestSyncEngine.peaks(decls, from: from);
    expect(peaks.single.isCongested, isFalse);
    expect(peaks.single.weekDemandTons, isNull);
    expect(peaks.single.congestionReason, isEmpty);
  });

  test('a small harvest within the week\'s demand is not congested', () {
    final decls = [planting('1', 'f1', kg: 2000)]; // 2 t < 3.27 t
    final p = HarvestSyncEngine.peaks(
      decls,
      from: from,
      demandForWeek: weekly,
    ).single;
    expect(p.exceedsRecordedDemand, isFalse);
    expect(p.isCongested, isFalse);
  });

  test('the farmer count still congests a week on its own', () {
    final decls = [for (var i = 0; i < 5; i++) planting('$i', 'f$i', kg: 100)];
    final p = HarvestSyncEngine.peaks(
      decls,
      from: from,
      demandForWeek: weekly,
    ).single;
    expect(p.exceedsRecordedDemand, isFalse);
    expect(p.isCongested, isTrue);
    expect(p.congestionReason, contains('5 farmers harvest it together'));
  });

  test('a congested week produces a staggering suggestion that says why', () {
    final decls = [planting('1', 'f1'), planting('2', 'f2')];
    final s = HarvestSyncEngine.suggestions(
      decls,
      from: from,
      demandForWeek: weekly,
    );
    expect(s, hasLength(1));
    expect(s.single.message, contains('recorded demand for the week'));
    expect(HarvestSyncEngine.suggestions(decls, from: from), isEmpty);
  });

  test('the weekly chart series carries the same demand', () {
    final decls = [planting('1', 'f1'), planting('2', 'f2')];
    final series = HarvestSyncEngine.projectionForCrop(
      decls,
      'ampalaya',
      weeks: 12,
      demandForWeek: weekly,
    );
    expect(series.every((p) => p.weekDemandTons != null), isTrue);
  });
}
