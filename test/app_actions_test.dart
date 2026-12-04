import 'dart:convert';
import 'dart:io';

import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/logic/financial_engine.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/expense.dart';
import 'package:agrisense/models/logbook_entry.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/auth_controller.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Drives the real repositories against an in-memory store in demo mode, so
/// these exercise the actual write path rather than a stand-in.
///
/// The headline behaviour under test is the activity/cost merge: a cost typed
/// into the logbook used to never reach the P&L, because the financial engine
/// only ever summed `Expense` rows. One save must now produce both records,
/// linked in both directions, and deleting either must not orphan the other.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late AppActions actions;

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

  setUp(() async {
    // Empty credentials force demo mode, so repositories treat the local cache
    // as the system of record.
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      agronomyDatasetProvider.overrideWithValue(loadAgronomy()),
    ]);
    actions = container.read(appActionsProvider);
  });

  tearDown(() => container.dispose());

  CropDeclaration declaration({String id = 'decl-1', String cropId = 'tomato'}) =>
      CropDeclaration(
        id: id,
        farmerId: 'farmer-1',
        farmId: 'farm-1',
        cropId: cropId,
        variety: 'Diamante Max',
        areaHa: 1,
        plantingDate: DateTime(2026, 6, 1),
        expectedHarvestDate: DateTime(2026, 8, 15),
        expectedYieldKg: 20000,
        barangay: 'Igpaho',
        status: DeclarationStatus.active,
      );

  LogbookEntry entry({String id = 'log-1', double? cost}) => LogbookEntry(
        id: id,
        farmerId: 'farmer-1',
        activity: ActivityType.fertilizing,
        title: 'Basal fertilizer application',
        performedOn: DateTime(2026, 6, 1),
        declarationId: 'decl-1',
        cost: cost,
      );

  Expense expense({String id = 'exp-1', double amount = 6400}) => Expense(
        id: id,
        declarationId: 'decl-1',
        farmerId: 'farmer-1',
        category: ExpenseCategory.fertilizer,
        description: 'Basal fertilizer application',
        amount: amount,
        incurredOn: DateTime(2026, 6, 1),
      );

  group('Activity + cost are one record', () {
    test('saving an activity with a cost writes both, linked both ways',
        () async {
      final saved = await actions.saveActivityWithCost(
        entry(cost: 6400),
        expense: expense(),
      );

      final logs = await container
          .read(logbookRepositoryProvider)
          .forFarmer('farmer-1');
      final expenses = await container
          .read(expenseRepositoryProvider)
          .forDeclaration('decl-1');

      expect(logs, hasLength(1));
      expect(expenses, hasLength(1));

      // Linked in both directions.
      expect(saved.expenseId, expenses.single.id);
      expect(logs.single.expenseId, expenses.single.id);
      expect(expenses.single.logbookEntryId, saved.id);
      expect(expenses.single.fromActivity, isTrue);

      // And the amount agrees, so the ledger cannot drift from the logbook.
      expect(logs.single.cost, 6400);
      expect(expenses.single.amount, 6400);
    });

    test('the cost actually reaches the P&L', () async {
      await actions.saveActivityWithCost(entry(cost: 6400), expense: expense());

      final expenses = await container
          .read(expenseRepositoryProvider)
          .forDeclaration('decl-1');

      // The regression that started all this: FinancialEngine only ever sums
      // Expense rows, so a logbook-only cost was invisible here.
      expect(FinancialEngine.totalOf(expenses), 6400);
    });

    test('an activity with no cost writes no expense', () async {
      await actions.saveActivityWithCost(entry());

      final logs = await container
          .read(logbookRepositoryProvider)
          .forFarmer('farmer-1');
      final expenses = await container
          .read(expenseRepositoryProvider)
          .forDeclaration('decl-1');

      expect(logs, hasLength(1));
      expect(logs.single.expenseId, isNull);
      expect(expenses, isEmpty);
    });

    test('deleting the activity removes its expense too', () async {
      final saved = await actions.saveActivityWithCost(
        entry(cost: 6400),
        expense: expense(),
      );

      await actions.deleteActivityWithCost(saved);

      expect(
        await container.read(logbookRepositoryProvider).forFarmer('farmer-1'),
        isEmpty,
      );
      expect(
        await container
            .read(expenseRepositoryProvider)
            .forDeclaration('decl-1'),
        isEmpty,
      );
    });

    test('deleting the expense unlinks the activity rather than orphaning it',
        () async {
      await actions.saveActivityWithCost(entry(cost: 6400), expense: expense());
      final stored = (await container
              .read(expenseRepositoryProvider)
              .forDeclaration('decl-1'))
          .single;

      await actions.deleteExpense(stored);

      final logs = await container
          .read(logbookRepositoryProvider)
          .forFarmer('farmer-1');

      // The activity survives — it still happened — but no longer claims a cost
      // that has left the ledger.
      expect(logs, hasLength(1));
      expect(logs.single.expenseId, isNull);
      expect(logs.single.cost, isNull);
      expect(logs.single.hasCost, isFalse);
    });
  });

  group('Declaring a crop builds its calendar', () {
    test('saving a declaration generates scheduled activities', () async {
      await actions.saveDeclaration(declaration());

      final planned = await container
          .read(plannedActivityRepositoryProvider)
          .forDeclaration('decl-1');

      expect(planned, isNotEmpty);
      expect(planned.every((a) => a.isPending), isTrue);
      // Tomato is nursery-raised, so seedbed work precedes the planting date.
      expect(planned.any((a) => a.daysAfterPlanting < 0), isTrue);
    });

    test('confirming a scheduled activity logs it and captures the cost',
        () async {
      await actions.saveDeclaration(declaration());
      final planned = await container
          .read(plannedActivityRepositoryProvider)
          .forDeclaration('decl-1');
      final target =
          planned.firstWhere((a) => a.activity == ActivityType.fertilizing);

      await actions.completePlannedActivity(
        planned: target,
        entry: entry(cost: 6400),
        expense: expense(),
      );

      final after = await container
          .read(plannedActivityRepositoryProvider)
          .forDeclaration('decl-1');
      final done = after.firstWhere((a) => a.id == target.id);

      expect(done.status, PlannedActivityStatus.done);
      expect(done.logbookEntryId, isNotNull);

      // And the cost still landed in the ledger.
      final expenses = await container
          .read(expenseRepositoryProvider)
          .forDeclaration('decl-1');
      expect(FinancialEngine.totalOf(expenses), 6400);
    });

    test('deleting a declaration clears its calendar', () async {
      await actions.saveDeclaration(declaration());
      expect(
        await container
            .read(plannedActivityRepositoryProvider)
            .forDeclaration('decl-1'),
        isNotEmpty,
      );

      await actions.deleteDeclaration('decl-1');

      expect(
        await container
            .read(plannedActivityRepositoryProvider)
            .forDeclaration('decl-1'),
        isEmpty,
      );
    });

    test('editing the planting date reschedules pending work only', () async {
      await actions.saveDeclaration(declaration());
      final planned = await container
          .read(plannedActivityRepositoryProvider)
          .forDeclaration('decl-1');
      final target =
          planned.firstWhere((a) => a.activity == ActivityType.fertilizing);

      await actions.skipPlannedActivity(target);

      final moved = declaration().copyWith(
        plantingDate: DateTime(2026, 7, 1),
      );
      await actions.saveDeclaration(moved);

      final after = await container
          .read(plannedActivityRepositoryProvider)
          .forDeclaration('decl-1');

      // The settled item keeps its status and original date; history is not
      // rewritten under the farmer.
      final settled = after.firstWhere((a) => a.id == target.id);
      expect(settled.status, PlannedActivityStatus.skipped);
      expect(settled.scheduledOn, target.scheduledOn);

      // Everything still pending moved with the new planting date.
      final pending = after.where((a) => a.isPending).toList();
      expect(pending, isNotEmpty);
      expect(
        pending.any((a) => a.scheduledOn.isAfter(DateTime(2026, 6, 20))),
        isTrue,
      );
    });
  });

  group('Technician interview registration', () {
    // A staff account in an otherwise empty store, so every count below is
    // produced by the records these tests create — nothing else.
    const tech = Profile(
      id: 'tech-1',
      firstName: 'Tess',
      lastName: 'Teknisyan',
      role: UserRole.technician,
      email: 'tech-1@test.local',
      barangay: 'Igpaho',
      verification: AccountVerification.verified,
    );

    Future<void> signInAs(Profile staff) async {
      await container
          .read(localCacheProvider)
          .writeList('profiles', [staff.toMap()]);
      // Let the startup session restore finish before signing in.
      container.read(authControllerProvider);
      await Future<void>.delayed(Duration.zero);
      await container
          .read(authControllerProvider.notifier)
          .signIn(email: staff.email!, password: 'not-checked-in-demo-mode');
      expect(container.read(currentProfileProvider)?.id, staff.id);
    }

    Future<void> twoBagsakans() async {
      await actions.saveBagsakan(const Bagsakan(
        id: 'bag-1',
        name: 'Hub One',
        barangay: 'Zone I (Poblacion)',
        cropDemandTons: {'okra': 12, 'tomato': 15},
      ));
      await actions.saveBagsakan(const Bagsakan(
        id: 'bag-2',
        name: 'Hub Two',
        barangay: 'Igpaho',
        cropDemandTons: {'okra': 8},
      ));
    }

    test('only a signed-in staff account can register a farmer', () async {
      await expectLater(
        actions.registerFarmerFromInterview(
          firstName: 'No',
          lastName: 'Session',
          email: 'nosession@test.local',
          password: 'secret123',
          barangay: 'Igpaho',
          farmBarangay: 'Igpaho',
          farmAreaHa: 1,
        ),
        throwsStateError,
      );
    });

    test(
        'a confirmed synthetic RSBSA number is saved verified by the signed-in '
        'technician, with farm, last harvest and usual bagsakan as entered',
        () async {
      await signInAs(tech);
      await twoBagsakans();
      final harvestedOn = DateTime.now().subtract(const Duration(days: 30));

      final farmer = await actions.registerFarmerFromInterview(
        firstName: 'Ana',
        middleName: 'Santos',
        lastName: 'Halimbawa',
        email: 'ana.halimbawa@test.local',
        password: 'secret123',
        contactNumber: '0900 000 0001',
        rsbsaNumber: '99-99-99-001-000001',
        rsbsaConfirmed: true,
        barangay: 'Igpaho',
        farmBarangay: 'Adgao',
        farmAreaHa: 1.25,
        // The farmer says they usually deliver to Hub Two, but the last
        // harvest went to Hub One. Both answers must be kept as given.
        defaultBagsakanId: 'bag-2',
        lastHarvest: LastHarvestInput(
          cropId: 'okra',
          // A smallholder's plot. A tonne or more from one crop would be
          // flagged by the record checks asserted at the end.
          areaHa: 0.05,
          yieldKg: 350,
          pricePerKg: 36,
          harvestedOn: harvestedOn,
          channel: SalesChannel.bagsakan,
          bagsakanId: 'bag-1',
        ),
      );

      expect(farmer.verification, AccountVerification.verified);
      expect(farmer.verifiedBy, tech.id);
      expect(farmer.verifiedAt, isNotNull);
      expect(farmer.rsbsaNumber, '99-99-99-001-000001');
      expect(farmer.defaultBagsakanId, 'bag-2');
      expect(farmer.cooperativeId, isNull,
          reason: 'no cooperative was chosen, so none is assigned');

      final farms = (await container.read(allFarmsProvider.future))
          .where((f) => f.ownerId == farmer.id)
          .toList();
      expect(farms, hasLength(1));
      expect(farms.single.barangay, 'Adgao',
          reason: 'the parcel barangay, not the residence');
      expect(farms.single.totalAreaHa, 1.25);
      expect(farms.single.soilType, isNull,
          reason: 'soil was not recorded, so none is invented');

      final decls = (await container.read(allDeclarationsProvider.future))
          .where((d) => d.farmerId == farmer.id)
          .toList();
      expect(decls, hasLength(1));
      expect(decls.single.status, DeclarationStatus.harvested);
      expect(decls.single.recordedBy, tech.id);
      expect(decls.single.farmId, farms.single.id);
      expect(decls.single.barangay, 'Adgao');
      expect(decls.single.variety, 'Not recorded');

      final reports =
          (await container.read(allProductionReportsProvider.future))
              .where((r) => r.farmerId == farmer.id)
              .toList();
      expect(reports, hasLength(1));
      expect(reports.single.declarationId, decls.single.id);
      expect(reports.single.soldToChannel, SalesChannel.bagsakan);
      expect(reports.single.bagsakanId, 'bag-1');
      expect(reports.single.recordedBy, tech.id);

      // The saved profile still says Hub Two: recording the last harvest did
      // not overwrite the usual bagsakan the technician entered.
      final stored = (await container.read(allFarmersProvider.future))
          .singleWhere((f) => f.id == farmer.id);
      expect(stored.defaultBagsakanId, 'bag-2');

      final summaries =
          await container.read(bagsakanSaturationProvider.future);
      final hubOne = summaries.singleWhere((s) => s.bagsakan.id == 'bag-1');
      expect(hubOne.forCrop('okra')!.deliveredSupplyTons, closeTo(0.35, 1e-6));

      // The shared summary behind both the Technician dashboard and the MAO
      // overview counts exactly these records and finds nothing wrong with
      // this farmer.
      final summary = await container.read(registrySummaryProvider.future);
      expect(summary.farmerCount, 1);
      expect(summary.verification(AccountVerification.verified), 1);
      expect(summary.farmersWithRsbsa, 1);
      expect(summary.farmCount, 1);
      expect(summary.farmAreaHa, closeTo(1.25, 1e-9));
      expect(summary.declarationCount, 1);
      expect(summary.declarationsEncodedByStaff, 1);
      expect(summary.harvestReportCount, 1);
      expect(summary.harvestedKg, closeTo(350, 1e-9));
      expect(summary.harvestReportsByStaff, 1);
      expect(summary.bagsakanDeliveryCount, 1);
      expect(summary.issuesForFarmer(farmer.id), isEmpty);
    });

    test('verification follows the evidence: unchecked number is pending, '
        'no number is unverified', () async {
      await signInAs(tech);
      final pending = await actions.registerFarmerFromInterview(
        firstName: 'Benjie',
        lastName: 'Pagsubok',
        email: 'benjie@test.local',
        password: 'secret123',
        rsbsaNumber: '99-99-99-001-000002',
        barangay: 'Male',
        farmBarangay: 'Male',
        farmAreaHa: 0.8,
      );
      final none = await actions.registerFarmerFromInterview(
        firstName: 'Walang',
        lastName: 'Numero',
        email: 'walang@test.local',
        password: 'secret123',
        barangay: 'Bacan',
        farmBarangay: 'Bacan',
        farmAreaHa: 0.4,
      );
      expect(pending.verification, AccountVerification.pending);
      expect(pending.verifiedBy, isNull);
      expect(none.verification, AccountVerification.unverified);
      expect(none.verifiedBy, isNull);
      expect(pending.provisionalReference, isNull);
      expect(none.provisionalReference, 'PROV-000001');

      // Nobody can verify an account that has no RSBSA number: a provisional
      // reference does not count as one.
      await expectLater(
        actions.setFarmerVerification(none, AccountVerification.verified),
        throwsStateError,
      );
      final unchanged = (await container.read(allFarmersProvider.future))
          .singleWhere((f) => f.id == none.id);
      expect(unchanged.verification, AccountVerification.unverified);
      expect(unchanged.provisionalReference, 'PROV-000001');

      // Verifying the pending one records who decided and when, and the
      // shared counts move with it.
      final verified = await actions.setFarmerVerification(
          pending, AccountVerification.verified);
      expect(verified.verifiedBy, tech.id);
      expect(verified.verifiedAt, isNotNull);
      final summary = await container.read(registrySummaryProvider.future);
      expect(summary.farmerCount, 2);
      expect(summary.verification(AccountVerification.verified), 1);
      expect(summary.verification(AccountVerification.unverified), 1);
      expect(summary.verification(AccountVerification.pending), 0);
    });

    test('contradictory or unknown harvest details are refused, not changed',
        () async {
      await signInAs(tech);
      await twoBagsakans();
      final farmer = await actions.registerFarmerFromInterview(
        firstName: 'Carmela',
        lastName: 'Sampol',
        email: 'carmela@test.local',
        password: 'secret123',
        barangay: 'Bacan',
        farmBarangay: 'Bacan',
        farmAreaHa: 1,
      );
      final farm = (await container.read(allFarmsProvider.future))
          .singleWhere((f) => f.ownerId == farmer.id);
      final day = DateTime.now().subtract(const Duration(days: 10));

      // A hub named for a sale to a trader contradicts the channel.
      await expectLater(
        actions.recordPastHarvestForFarmer(
          farmer: farmer,
          farm: farm,
          cropId: 'okra',
          areaHa: 0.5,
          actualYieldKg: 1000,
          actualPricePerKg: 30,
          harvestedOn: day,
          channel: SalesChannel.trader,
          bagsakanId: 'bag-1',
        ),
        throwsArgumentError,
      );
      // An unknown crop is not replaced by another crop.
      await expectLater(
        actions.recordPastHarvestForFarmer(
          farmer: farmer,
          farm: farm,
          cropId: 'not-a-crop',
          areaHa: 0.5,
          actualYieldKg: 1000,
          actualPricePerKg: 30,
          harvestedOn: day,
          channel: SalesChannel.trader,
        ),
        throwsArgumentError,
      );
      // A bagsakan delivery must say which bagsakan.
      await expectLater(
        actions.recordPastHarvestForFarmer(
          farmer: farmer,
          farm: farm,
          cropId: 'okra',
          areaHa: 0.5,
          actualYieldKg: 1000,
          actualPricePerKg: 30,
          harvestedOn: day,
        ),
        throwsArgumentError,
      );
      final reports =
          await container.read(allProductionReportsProvider.future);
      expect(reports.where((r) => r.farmerId == farmer.id), isEmpty);
    });
  });
}
