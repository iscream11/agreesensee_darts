import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A planting still marked growing months after its expected harvest used to
/// show as the "next harvest" ("161 days ago") and flood "Needs doing now" with
/// land preparation from before it was planted. These pin the fix: such a
/// planting is overdue, its calendar stays out of the due list, and closing it
/// retires its pending work without touching work already done.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late AppActions actions;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  AgronomyDataset loadAgronomy() {
    List<dynamic> asset(String name) =>
        jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;
    return AgronomyDataset.fromJson(
      varieties: asset('crop_varieties'),
      stages: asset('crop_growth_stages'),
      schedule: asset('crop_activity_schedule'),
      suitability: asset('barangay_suitability'),
    );
  }

  const farmer = Profile(
    id: 'farmer-1',
    firstName: 'Juan',
    lastName: 'Dela Cruz',
    role: UserRole.farmer,
    email: 'farmer-1@test.local',
    barangay: 'Igpaho',
  );

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      agronomyDatasetProvider.overrideWithValue(loadAgronomy()),
    ]);
    container.read(actingFarmerProvider.notifier).state = farmer;
    actions = container.read(appActionsProvider);
  });

  tearDown(() => container.dispose());

  CropDeclaration planting(String id, {required int harvestInDays}) {
    final harvest = today.add(Duration(days: harvestInDays));
    return CropDeclaration(
      id: id,
      farmerId: farmer.id,
      farmId: 'farm-1',
      cropId: 'ampalaya',
      variety: 'Galaxy',
      areaHa: 0.5,
      plantingDate: harvest.subtract(const Duration(days: 70)),
      expectedHarvestDate: harvest,
      expectedYieldKg: 6000,
      barangay: 'Igpaho',
      status: DeclarationStatus.active,
    );
  }

  group('isHarvestOverdue', () {
    test('only a growing planting past its harvest day is overdue', () {
      expect(planting('a', harvestInDays: -1).isHarvestOverdue(now), isTrue);
      expect(planting('b', harvestInDays: 0).isHarvestOverdue(now), isFalse,
          reason: 'harvest day itself is not overdue yet');
      expect(planting('c', harvestInDays: 5).isHarvestOverdue(now), isFalse);
      expect(
        planting('d', harvestInDays: -30)
            .copyWith(status: DeclarationStatus.harvested)
            .isHarvestOverdue(now),
        isFalse,
      );
    });
  });

  test('an overdue planting stays out of "needs doing now"', () async {
    await actions.saveDeclaration(planting('late', harvestInDays: -160));
    await actions.saveDeclaration(planting('ontime', harvestInDays: 40));

    final all = await container.read(plannedActivitiesProvider.future);
    final lateOverdue = all.where((a) =>
        a.declarationId == 'late' && a.isPending && a.scheduledOn.isBefore(today));
    expect(lateOverdue, isNotEmpty,
        reason: 'the late planting really has months of unticked work');

    final due = await container.read(dueActivitiesProvider.future);
    expect(due, isNotEmpty);
    expect(due.map((a) => a.declarationId).toSet(), {'ontime'});

    final upcoming = await container.read(upcomingActivitiesProvider.future);
    expect(upcoming.where((a) => a.declarationId == 'late'), isEmpty);
  });

  test('closing a planting skips pending work and keeps done work', () async {
    final saved =
        (await actions.saveDeclaration(planting('late', harvestInDays: -160)))
            .declaration;
    final before = await container.read(plannedActivitiesProvider.future);
    final first = before.firstWhere((a) => a.declarationId == 'late');
    await actions.tickPlannedActivity(first, first.scheduledOn);

    await actions.closePlanting(saved, DeclarationStatus.cancelled);

    final declarations = await container.read(declarationsProvider.future);
    expect(declarations.single.status, DeclarationStatus.cancelled);

    final after = (await container.read(plannedActivitiesProvider.future))
        .where((a) => a.declarationId == 'late')
        .toList();
    expect(after.where((a) => a.isPending), isEmpty);
    expect(after.firstWhere((a) => a.id == first.id).status,
        PlannedActivityStatus.done,
        reason: 'work already done keeps its record');
    expect(after.where((a) => a.status == PlannedActivityStatus.skipped).length,
        after.length - 1);
  });
}
