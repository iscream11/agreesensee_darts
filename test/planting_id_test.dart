import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/repositories/entity_repositories.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Planting IDs and cycle numbers are issued by the database (migration 008).
/// The app only carries them: it never sends one for a new planting, keeps
/// them through edits and the offline cache, and can look a planting up by its
/// Planting ID. The database side is covered by migration 008's own checks.
void main() {
  CropDeclaration planting({
    required String id,
    String cropId = 'okra',
    String farmId = 'farm-1',
    String? plantingId,
    int? cycleNumber,
    DateTime? plantedOn,
  }) =>
      CropDeclaration(
        id: id,
        farmerId: 'farmer-1',
        farmId: farmId,
        cropId: cropId,
        variety: 'Smooth Green',
        areaHa: 0.5,
        plantingDate: plantedOn ?? DateTime(2026, 3, 1),
        expectedHarvestDate: DateTime(2026, 4, 25),
        expectedYieldKg: 3300,
        barangay: 'Poblacion',
        status: DeclarationStatus.active,
        plantingId: plantingId,
        cycleNumber: cycleNumber,
      );

  group('CropDeclaration', () {
    test('a new planting sends no Planting ID or cycle — the database issues them',
        () {
      final map = planting(id: 'd1').toMap();
      expect(map.containsKey('planting_id'), isFalse);
      expect(map.containsKey('cycle_number'), isFalse);
    });

    test('reads the Planting ID and cycle the server returns', () {
      final saved = CropDeclaration.fromMap({
        ...planting(id: 'd1').toMap(),
        'planting_id': 'PLT-2026-000004',
        'cycle_number': 3,
      });
      expect(saved.plantingId, 'PLT-2026-000004');
      expect(saved.cycleNumber, 3);
    });

    test('accepts the cycle number as a string or a double', () {
      final base = planting(id: 'd1').toMap();
      expect(CropDeclaration.fromMap({...base, 'cycle_number': '2'}).cycleNumber, 2);
      expect(CropDeclaration.fromMap({...base, 'cycle_number': 2.0}).cycleNumber, 2);
    });

    test('a database without migration 008 still loads', () {
      final legacy = CropDeclaration.fromMap(planting(id: 'd1').toMap());
      expect(legacy.plantingId, isNull);
      expect(legacy.cycleNumber, isNull);
    });

    test('an edit keeps the Planting ID and cycle', () {
      final edited = planting(
              id: 'd1', plantingId: 'PLT-2026-000004', cycleNumber: 3)
          .copyWith(areaHa: 0.7, status: DeclarationStatus.harvested);
      expect(edited.plantingId, 'PLT-2026-000004');
      expect(edited.cycleNumber, 3);
      expect(edited.areaHa, 0.7);
    });

    test('survives the offline cache round trip', () {
      final p = planting(id: 'd1', plantingId: 'PLT-2026-000004', cycleNumber: 3);
      expect(CropDeclaration.fromMap(p.toMap()), p);
    });
  });

  group('DeclarationRepository', () {
    late DeclarationRepository repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final cache = LocalCache(await SharedPreferences.getInstance());
      repo = DeclarationRepository(client: null, cache: cache);
      await repo.save(planting(
          id: 'okra-2',
          plantingId: 'PLT-2026-000003',
          cycleNumber: 2,
          plantedOn: DateTime(2026, 3, 1)));
      await repo.save(planting(
          id: 'okra-1',
          plantingId: 'PLT-2025-000001',
          cycleNumber: 1,
          plantedOn: DateTime(2025, 10, 1)));
      await repo.save(planting(
          id: 'eggplant-1',
          cropId: 'eggplant',
          plantingId: 'PLT-2026-000002',
          cycleNumber: 1));
      await repo.save(planting(
          id: 'okra-other-farm',
          farmId: 'farm-2',
          plantingId: 'PLT-2026-000005',
          cycleNumber: 1));
    });

    test('finds a planting by its Planting ID', () async {
      expect((await repo.byPlantingId('PLT-2026-000003'))?.id, 'okra-2');
      expect((await repo.byPlantingId(' plt-2026-000003 '))?.id, 'okra-2');
      expect(await repo.byPlantingId('PLT-2026-999999'), isNull);
    });

    test('lists every cycle of one crop on one farm, first cycle first',
        () async {
      final cycles = await repo.cycleHistory(
          farmerId: 'farmer-1', farmId: 'farm-1', cropId: 'okra');
      expect(cycles.map((d) => d.plantingId),
          ['PLT-2025-000001', 'PLT-2026-000003']);
      expect(cycles.map((d) => d.cropId).toSet(), {'okra'});
    });
  });
}
