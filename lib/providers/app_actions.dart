import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/logic/crop_calendar_engine.dart';
import '../core/utils/id_gen.dart';
import '../models/bagsakan.dart';
import '../models/calamity_report.dart';
import '../models/cooperative.dart';
import '../models/crop_declaration.dart';
import '../models/demand_signal.dart';
import '../models/enums.dart';
import '../models/expense.dart';
import '../models/farm.dart';
import '../models/logbook_entry.dart';
import '../models/planned_activity.dart';
import '../models/production_report.dart';
import '../models/profile.dart';
import 'auth_controller.dart';
import 'core_providers.dart';
import 'data_providers.dart';

/// Centralized write surface for the UI. Each method performs the repository
/// mutation and then invalidates exactly the providers whose data changed —
/// derived analytics (saturation, harvest sync, recommendations) refresh
/// automatically because they `watch` [allDeclarationsProvider].
class AppActions {
  AppActions(this.ref);
  final Ref ref;

  // ── Farms ────────────────────────────────────────────────────────────────
  Future<Farm> saveFarm(Farm farm) async {
    final saved = await ref.read(farmRepositoryProvider).save(farm);
    ref.invalidate(farmsProvider);
    ref.invalidate(allFarmsProvider);
    ref.invalidate(farmsForFarmerProvider(farm.ownerId));
    return saved;
  }

  // ── Declarations ───────────────────────────────────────────────────────────

  /// Save a declaration and (re)generate its crop calendar.
  ///
  /// The schedule is derived from the crop's agronomic protocol and the actual
  /// planting date, so the farmer gets a dated plan the moment they declare —
  /// rather than having to know when to fertilise, irrigate, and spray. On
  /// edit, operations the farmer has already acted on are preserved.
  ///
  /// The declaration itself always saves independently of the calendar: a
  /// failure generating the schedule must never make the crop disappear. But a
  /// failure here is not nothing either — it means the farmer opens the
  /// calendar tab to find it empty with no idea why. [calendarError] carries
  /// that failure back to the caller (non-null on failure) so the UI can say so,
  /// instead of the crop simply not being scheduled with zero explanation.
  Future<({CropDeclaration declaration, Object? calendarError})>
      saveDeclaration(
    CropDeclaration declaration, {
    bool regenerateCalendar = true,
  }) async {
    final saved =
        await ref.read(declarationRepositoryProvider).save(declaration);

    Object? calendarError;
    if (regenerateCalendar) {
      try {
        final agronomy = ref.read(agronomyDatasetProvider);
        final repo = ref.read(plannedActivityRepositoryProvider);
        final existing = await repo.forDeclaration(saved.id);
        final plan = existing.isEmpty
            ? CropCalendarEngine.plan(declaration: saved, agronomy: agronomy)
            : CropCalendarEngine.reschedule(
                declaration: saved,
                agronomy: agronomy,
                existing: existing,
              );
        // Replace the pending half of the plan; settled operations are re-saved
        // unchanged by `reschedule`, so a clean sweep is safe.
        await repo.removeForDeclaration(saved.id);
        await repo.saveAll(plan);
        ref.invalidate(plannedActivitiesProvider);
        ref.invalidate(plannedForDeclarationProvider(saved.id));
      } on Object catch (e) {
        // Not rethrown: the crop is recorded either way. Reported to the
        // caller instead so it can tell the farmer, rather than the schedule
        // just quietly never appearing.
        calendarError = e;
      }
    }

    ref.invalidate(declarationsProvider);
    ref.invalidate(allDeclarationsProvider);
    ref.invalidate(declarationsForFarmerProvider(saved.farmerId));
    ref.invalidate(expectedBagsakanInfoForFarmerProvider(saved.farmerId));
    ref.invalidate(bagsakanSaturationProvider);
    return (declaration: saved, calendarError: calendarError);
  }

  Future<void> deleteDeclaration(String id) async {
    await ref.read(plannedActivityRepositoryProvider).removeForDeclaration(id);
    await ref.read(declarationRepositoryProvider).remove(id);
    ref.invalidate(declarationsProvider);
    ref.invalidate(allDeclarationsProvider);
    ref.invalidate(plannedActivitiesProvider);
    ref.invalidate(bagsakanSaturationProvider);
  }

  // ── Expenses ───────────────────────────────────────────────────────────────
  Future<void> saveExpense(Expense expense) async {
    await ref.read(expenseRepositoryProvider).save(expense);
    _refreshLedger(expense.declarationId);
  }

  Future<void> deleteExpense(Expense expense) async {
    await ref.read(expenseRepositoryProvider).remove(expense.id);
    // Unlink the originating activity so the logbook stops claiming a cost that
    // no longer exists in the ledger. Scoped to the owning farmer rather than
    // scanning every entry in the municipality.
    if (expense.logbookEntryId != null) {
      final logRepo = ref.read(logbookRepositoryProvider);
      final entries = await logRepo.forFarmer(expense.farmerId);
      for (final e in entries) {
        if (e.id == expense.logbookEntryId) {
          await logRepo.save(e.copyWith(clearCostLink: true));
          break;
        }
      }
      ref.invalidate(logbookProvider);
    }
    _refreshLedger(expense.declarationId);
  }

  // ── Logbook ───────────────────────────────────────────────────────────────

  /// Record a farm activity and, when it cost money, the expense it incurred —
  /// as one operation.
  ///
  /// Logging an activity and recording its cost used to be two separate forms,
  /// and a cost typed into the logbook never reached the P&L at all. A farmer
  /// either entered it twice or their ROI was quietly wrong. Now one entry
  /// produces both records, linked in both directions.
  ///
  /// The expense is written first so a failure leaves no logbook entry claiming
  /// a cost that was never recorded; if the entry write then fails, the expense
  /// is rolled back rather than orphaned in the ledger.
  Future<LogbookEntry> saveActivityWithCost(
    LogbookEntry entry, {
    Expense? expense,
  }) async {
    final logRepo = ref.read(logbookRepositoryProvider);

    if (expense == null) {
      final saved = await logRepo.save(entry);
      ref.invalidate(logbookProvider);
      return saved;
    }

    final expenseRepo = ref.read(expenseRepositoryProvider);
    final savedExpense = await expenseRepo.save(
      expense.copyWith(logbookEntryId: entry.id),
    );

    try {
      final saved = await logRepo.save(
        entry.copyWith(expenseId: savedExpense.id, cost: savedExpense.amount),
      );
      ref.invalidate(logbookProvider);
      _refreshLedger(savedExpense.declarationId);
      return saved;
    } on Object {
      // Roll back so the ledger never carries a cost with no activity behind it.
      await expenseRepo.remove(savedExpense.id);
      _refreshLedger(savedExpense.declarationId);
      rethrow;
    }
  }

  /// Delete a logbook entry together with the expense it created.
  Future<void> deleteActivityWithCost(LogbookEntry entry) async {
    if (entry.expenseId != null) {
      final expenseRepo = ref.read(expenseRepositoryProvider);
      final all = await expenseRepo.forFarmer(entry.farmerId);
      for (final e in all) {
        if (e.id == entry.expenseId) {
          await expenseRepo.remove(e.id);
          _refreshLedger(e.declarationId);
          break;
        }
      }
    }
    await ref.read(logbookRepositoryProvider).remove(entry.id);
    ref.invalidate(logbookProvider);
  }

  // ── Crop calendar ─────────────────────────────────────────────────────────

  /// Mark a scheduled operation as done by logging what was actually performed,
  /// with the cost if one was incurred.
  Future<void> completePlannedActivity({
    required PlannedActivity planned,
    required LogbookEntry entry,
    Expense? expense,
  }) async {
    final saved = await saveActivityWithCost(
      entry.copyWith(plannedActivityId: planned.id),
      expense: expense,
    );
    await ref.read(plannedActivityRepositoryProvider).save(
          planned.copyWith(
            status: PlannedActivityStatus.done,
            logbookEntryId: saved.id,
            completedOn: entry.performedOn,
          ),
        );
    _refreshCalendar(planned.declarationId);
  }

  /// Dismiss a scheduled operation the farmer does not intend to perform.
  Future<void> skipPlannedActivity(PlannedActivity planned) async {
    await ref
        .read(plannedActivityRepositoryProvider)
        .save(planned.copyWith(status: PlannedActivityStatus.skipped));
    _refreshCalendar(planned.declarationId);
  }

  /// Restore a skipped operation to the schedule.
  Future<void> restorePlannedActivity(PlannedActivity planned) async {
    await ref
        .read(plannedActivityRepositoryProvider)
        .save(planned.copyWith(status: PlannedActivityStatus.pending));
    _refreshCalendar(planned.declarationId);
  }

  // ── Calamity reports ────────────────────────────────────────────────────────
  Future<void> saveCalamity(CalamityReport report) async {
    await ref.read(calamityRepositoryProvider).save(report);
    ref.invalidate(calamityProvider);
  }

  // ── Production reports (post-harvest P&L & bagsakan delivery tracking) ────
  Future<void> saveProductionReport(ProductionReport report) async {
    await ref.read(productionRepositoryProvider).save(report);
    ref.invalidate(productionReportsProvider);
    ref.invalidate(allProductionReportsProvider);
    ref.invalidate(productionForFarmerProvider(report.farmerId));
    ref.invalidate(productionForDeclarationProvider(report.declarationId));
    ref.invalidate(expectedBagsakanInfoForFarmerProvider(report.farmerId));
    ref.invalidate(bagsakanSaturationProvider);
  }

  // ── Bagsakans (Technician / MAO only) ────────────────────────────────────
  Future<Bagsakan> saveBagsakan(Bagsakan bagsakan) async {
    // Bagsakans are registered from technician interviews; a farmer or
    // cooperative account cannot add or change one.
    _requireStaff();
    final saved = await ref.read(bagsakanRepositoryProvider).save(bagsakan);
    ref.invalidate(bagsakansProvider);
    ref.invalidate(bagsakanSaturationProvider);
    return saved;
  }

  Future<void> deleteBagsakan(String id) async {
    _requireStaff();
    await ref.read(bagsakanRepositoryProvider).remove(id);
    ref.invalidate(bagsakansProvider);
    ref.invalidate(bagsakanSaturationProvider);
  }

  // ── Technician field registration & past-harvest interview ────────────────

  /// Registers a farmer account, creates their primary farm parcel, and
  /// optionally records their last harvest ("last nga anihan, diin tana nag
  /// bagsak") so the bagsakan supply history and the farmer's expected
  /// next-cropping drop-off point are populated immediately.
  ///
  /// Every value saved is one the technician entered: nothing is defaulted.
  /// A last harvest is recorded only when its crop, area, volume, price and
  /// date were all given.
  Future<Profile> registerFarmerFromInterview({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String barangay,
    required String farmBarangay,
    required double farmAreaHa,
    String? middleName,
    String? username,
    String? contactNumber,
    String? rsbsaNumber,
    bool rsbsaConfirmed = false,
    String? cooperativeId,
    String? soilType,
    String? defaultBagsakanId,
    LastHarvestInput? lastHarvest,
  }) async {
    final staff = _requireStaff();

    final farmer = await ref
        .read(authRepositoryProvider)
        .registerFarmerByTechnician(
          email: email,
          password: password,
          firstName: firstName,
          lastName: lastName,
          middleName: middleName,
          username: username,
          contactNumber: contactNumber,
          barangay: barangay,
          cooperativeId: cooperativeId,
          rsbsaNumber: rsbsaNumber,
          rsbsaConfirmed: rsbsaConfirmed,
          // The usual bagsakan the farmer named wins; only when they named
          // none is it taken from where their last harvest actually went.
          defaultBagsakanId: defaultBagsakanId ?? lastHarvest?.bagsakanId,
          recordedById: staff.id,
        );

    final farm = await saveFarm(
      Farm(
        id: IdGen.uuid(),
        ownerId: farmer.id,
        barangay: farmBarangay,
        totalAreaHa: farmAreaHa,
        soilType: (soilType ?? '').trim().isEmpty ? null : soilType!.trim(),
        previousCrops:
            lastHarvest != null ? [lastHarvest.cropId] : const [],
        createdAt: DateTime.now(),
      ),
    );

    if (lastHarvest != null) {
      await recordPastHarvestForFarmer(
        farmer: farmer,
        farm: farm,
        cropId: lastHarvest.cropId,
        areaHa: lastHarvest.areaHa,
        actualYieldKg: lastHarvest.yieldKg,
        actualPricePerKg: lastHarvest.pricePerKg,
        harvestedOn: lastHarvest.harvestedOn,
        bagsakanId: lastHarvest.bagsakanId,
        channel: lastHarvest.channel,
        buyerName: lastHarvest.buyerName,
        notes: lastHarvest.notes,
        // Keep the usual bagsakan the technician recorded, if any.
        updateUsualBagsakan: defaultBagsakanId == null,
      );
    }

    _refreshRegistry(farmer.id);
    return farmer;
  }

  /// Confirms or rejects a farmer's residency (RSBSA) verification, recording
  /// who decided and when. Technicians and MAO staff only.
  Future<Profile> setFarmerVerification(
      Profile farmer, AccountVerification status) async {
    final staff = _requireStaff();
    if (status == AccountVerification.verified && farmer.rsbsaNumber == null) {
      throw StateError(
          'A farmer without an RSBSA number cannot be marked verified — '
          'record their RSBSA number first.');
    }
    final updated = await ref.read(authRepositoryProvider).setVerification(
          farmer: farmer,
          status: status,
          decidedById: staff.id,
        );
    _refreshRegistry(farmer.id);
    return updated;
  }

  /// The signed-in technician / MAO / BAW. Field records must name a real
  /// recording account; there is no placeholder id.
  Profile _requireStaff() {
    final p = ref.read(currentProfileProvider);
    const staffRoles = {UserRole.technician, UserRole.mao, UserRole.baw};
    if (p == null || !staffRoles.contains(p.role)) {
      throw StateError(
          'Only a signed-in technician, MAO, or BAW account can do this.');
    }
    return p;
  }

  void _refreshRegistry(String farmerId) {
    ref.invalidate(allFarmersProvider);
    ref.invalidate(allStaffProvider);
    ref.invalidate(allFarmsProvider);
    ref.invalidate(farmsForFarmerProvider(farmerId));
    ref.invalidate(expectedBagsakanInfoForFarmerProvider(farmerId));
    ref.invalidate(bagsakanSaturationProvider);
  }

  /// Records a completed past harvest ("last nga anihan") and its bagsakan
  /// delivery on behalf of a farmer during a technician interview.
  Future<ProductionReport> recordPastHarvestForFarmer({
    required Profile farmer,
    required Farm farm,
    required String cropId,
    required double areaHa,
    required double actualYieldKg,
    required double actualPricePerKg,
    required DateTime harvestedOn,
    String? bagsakanId,
    SalesChannel channel = SalesChannel.bagsakan,
    String? buyerName,
    double lossKg = 0,
    String? notes,
    bool updateUsualBagsakan = true,
  }) async {
    final tech = _requireStaff();
    if (farm.ownerId != farmer.id) {
      throw StateError('That farm belongs to a different farmer.');
    }
    if (bagsakanId == null && channel == SalesChannel.bagsakan) {
      throw ArgumentError(
          'Choose which bagsakan the harvest went to, or another sales channel.');
    }
    if (bagsakanId != null && channel != SalesChannel.bagsakan) {
      // A hub on a non-bagsakan sale contradicts the report's own channel;
      // refuse it rather than silently changing either value.
      throw ArgumentError(
          'A bagsakan can only be named for a harvest sold through the '
          'bagsakan channel.');
    }
    // An unknown crop is an error, never quietly replaced by another crop's
    // growth period.
    final crop = CropCatalog.byId(cropId);
    if (crop == null) {
      throw ArgumentError('Unknown crop "$cropId".');
    }
    final bagsakans = await ref.read(bagsakansProvider.future);
    Bagsakan? matchedBagsakan;
    if (bagsakanId != null) {
      for (final b in bagsakans) {
        if (b.id == bagsakanId) {
          matchedBagsakan = b;
          break;
        }
      }
    }

    if (bagsakanId != null && matchedBagsakan == null) {
      throw ArgumentError('Bagsakan $bagsakanId is not registered.');
    }

    final declId = IdGen.uuid();
    // The interview captures when the crop was harvested, not when it was
    // planted. The table requires a planting date, so it is back-dated by the
    // crop's growth period — and the record says so in its notes.
    final plantingDate =
        harvestedOn.subtract(Duration(days: crop.growthDurationDays));
    const derivedNote = 'Planting date derived from the harvest date and the '
        'crop\'s growth period (not reported). Variety not reported.';
    final declaration = CropDeclaration(
      id: declId,
      farmerId: farmer.id,
      farmId: farm.id,
      cropId: cropId,
      variety: 'Not recorded',
      areaHa: areaHa,
      plantingDate: plantingDate,
      expectedHarvestDate: harvestedOn,
      expectedYieldKg: actualYieldKg,
      projectedPricePerKg: actualPricePerKg,
      barangay: farm.barangay,
      status: DeclarationStatus.harvested,
      bagsakanId: bagsakanId,
      recordedBy: tech.id,
      notes: [
        'Past harvest recorded by ${tech.fullName} (${tech.role.label}) from '
            'a farmer interview.',
        derivedNote,
        if ((notes ?? '').trim().isNotEmpty) notes!.trim(),
      ].join(' '),
      createdAt: plantingDate,
      updatedAt: harvestedOn,
    );
    await saveDeclaration(declaration, regenerateCalendar: false);

    final report = ProductionReport(
      id: IdGen.uuid(),
      declarationId: declId,
      farmerId: farmer.id,
      actualYieldKg: actualYieldKg,
      actualPricePerKg: actualPricePerKg,
      harvestedOn: harvestedOn,
      lossKg: lossKg,
      soldToChannel: channel,
      buyerName: matchedBagsakan?.name ?? buyerName,
      bagsakanId: bagsakanId,
      recordedBy: tech.id,
      notes: notes,
      createdAt: DateTime.now(),
    );
    await saveProductionReport(report);

    // Update the farmer's usual bagsakan so next cropping period defaults
    // here — only when this is their most recent delivery on record (so
    // back-filling an older harvest does not overwrite a newer one) and the
    // caller has not been given an explicit usual bagsakan to keep.
    if (updateUsualBagsakan &&
        bagsakanId != null &&
        farmer.defaultBagsakanId != bagsakanId) {
      final history = await ref
          .read(productionRepositoryProvider)
          .forFarmer(farmer.id);
      final newer = history.any((r) =>
          r.id != report.id &&
          r.bagsakanId != null &&
          r.harvestedOn.isAfter(harvestedOn));
      if (!newer) {
        await ref
            .read(authRepositoryProvider)
            .updateProfile(farmer.copyWith(defaultBagsakanId: bagsakanId));
        ref.invalidate(allFarmersProvider);
      }
    }

    return report;
  }

  // ── Market channels (cooperative) ──────────────────────────────────────────
  Future<void> saveMarketChannel(MarketChannel channel) async {
    await ref.read(marketChannelRepositoryProvider).save(channel);
    ref.invalidate(marketChannelsProvider);
  }

  Future<void> deleteMarketChannel(String id) async {
    await ref.read(marketChannelRepositoryProvider).remove(id);
    ref.invalidate(marketChannelsProvider);
  }

  // ── Demand signals (cooperative) ──────────────────────────────────────────

  /// Record demand a cooperative commits to absorbing. This moves the
  /// saturation denominator off a hardcoded constant and onto a figure someone
  /// on the ground is accountable for.
  Future<void> saveDemandSignal(DemandSignal signal) async {
    await ref.read(demandSignalRepositoryProvider).save(signal);
    _refreshDemand();
  }

  Future<void> deleteDemandSignal(String id) async {
    await ref.read(demandSignalRepositoryProvider).remove(id);
    _refreshDemand();
  }

  // ── Invalidation helpers ──────────────────────────────────────────────────

  void _refreshLedger(String declarationId) {
    ref.invalidate(expensesForDeclarationProvider(declarationId));
    ref.invalidate(farmerExpensesProvider);
  }

  void _refreshCalendar(String declarationId) {
    ref.invalidate(plannedActivitiesProvider);
    ref.invalidate(plannedForDeclarationProvider(declarationId));
    ref.invalidate(dueActivitiesProvider);
    ref.invalidate(upcomingActivitiesProvider);
  }

  void _refreshDemand() {
    ref.invalidate(myDemandSignalsProvider);
    ref.invalidate(allDemandSignalsProvider);
    ref.invalidate(demandFiguresProvider);
    ref.invalidate(saturationProvider);
  }
}

final appActionsProvider = Provider<AppActions>((ref) => AppActions(ref));

/// A past harvest captured during a technician interview. All fields are
/// required except the bagsakan / buyer, which depend on [channel].
class LastHarvestInput {
  const LastHarvestInput({
    required this.cropId,
    required this.areaHa,
    required this.yieldKg,
    required this.pricePerKg,
    required this.harvestedOn,
    required this.channel,
    this.bagsakanId,
    this.buyerName,
    this.notes,
  });

  final String cropId;
  final double areaHa;
  final double yieldKg;
  final double pricePerKg;
  final DateTime harvestedOn;
  final SalesChannel channel;
  final String? bagsakanId;
  final String? buyerName;
  final String? notes;
}
