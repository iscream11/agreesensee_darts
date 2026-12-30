import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants/app_constants.dart';
import '../core/logic/available_yield.dart';
import '../core/logic/calamity_review.dart';
import '../core/logic/harvest_submission.dart';
import '../core/logic/crop_calendar_engine.dart';
import '../core/media/photo_service.dart';
import '../core/utils/id_gen.dart';
import '../models/bagsakan.dart';
import '../models/bagsakan_sale.dart';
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
    // Upload any new farm photos first; one that cannot go yet (no signal) stays
    // on the phone and is retried by [syncPendingPhotos].
    final photos = await ref
        .read(photoServiceProvider)
        .persist(farm.photoUrls, folder: 'farms/${farm.ownerId}/${farm.id}');
    final saved = await ref
        .read(farmRepositoryProvider)
        .save(farm.copyWith(photoUrls: photos));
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
        // Replace only the pending half of the plan. Deleting a done operation,
        // even to re-save it, makes the database drop its logbook entry's link
        // to it (`on delete set null`).
        for (final a in existing.where((a) => a.isPending)) {
          await repo.remove(a.id);
        }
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

  /// Ends a planting as [status] (harvested or cancelled) and skips the crop
  /// calendar work still pending on it, so a finished crop stops asking for
  /// land preparation it will never get. Skipped, not deleted: each one can be
  /// restored from the calendar, and work already done keeps its logbook entry.
  Future<void> closePlanting(
    CropDeclaration declaration,
    DeclarationStatus status, {
    String? bagsakanId,
  }) async {
    assert(status != DeclarationStatus.active);
    await saveDeclaration(
      declaration.copyWith(
        status: status,
        bagsakanId: bagsakanId ?? declaration.bagsakanId,
      ),
      regenerateCalendar: false,
    );
    final repo = ref.read(plannedActivityRepositoryProvider);
    final pending = (await repo.forDeclaration(declaration.id))
        .where((a) => a.isPending)
        .map((a) => a.copyWith(status: PlannedActivityStatus.skipped))
        .toList();
    if (pending.isNotEmpty) await repo.saveAll(pending);
    _refreshCalendar(declaration.id);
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

  /// Saves several expenses (one per ticked category) and refreshes the ledger
  /// once. Rows are upserted by id, so saving the same list again after a
  /// partial failure fills in what is missing without repeating what went
  /// through. Stops at the first failure and rethrows it.
  Future<void> saveExpenses(List<Expense> expenses) async {
    if (expenses.isEmpty) return;
    final repo = ref.read(expenseRepositoryProvider);
    try {
      for (final expense in expenses) {
        await repo.save(expense);
      }
    } finally {
      for (final id in {for (final x in expenses) x.declarationId}) {
        _refreshLedger(id);
      }
    }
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
      _refreshLogbook();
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
  /// a cost that was never recorded. It is written without its link: the
  /// database refuses a link to an entry that does not exist yet, so it gets it
  /// once the entry is saved. If a later write fails, the earlier ones are rolled
  /// back rather than orphaned.
  ///
  /// [requireServer] is as for `SyncedRepository.save`.
  Future<LogbookEntry> saveActivityWithCost(
    LogbookEntry entry, {
    Expense? expense,
    bool requireServer = false,
  }) async {
    final logRepo = ref.read(logbookRepositoryProvider);

    if (expense == null) {
      final saved = await logRepo.save(entry, requireServer: requireServer);
      _refreshLogbook();
      return saved;
    }

    final expenseRepo = ref.read(expenseRepositoryProvider);
    final savedExpense =
        await expenseRepo.save(expense, requireServer: requireServer);

    LogbookEntry? saved;
    try {
      saved = await logRepo.save(
        entry.copyWith(expenseId: savedExpense.id, cost: savedExpense.amount),
        requireServer: requireServer,
      );
      await expenseRepo.save(
        savedExpense.copyWith(logbookEntryId: saved.id),
        requireServer: requireServer,
      );
      return saved;
    } on Object {
      // Roll back so the ledger never carries a cost with no activity behind it.
      if (saved != null) await logRepo.remove(saved.id);
      await expenseRepo.remove(savedExpense.id);
      rethrow;
    } finally {
      _refreshLogbook();
      _refreshLedger(savedExpense.declarationId);
    }
  }

  /// Delete a logbook entry together with the expense it created. If it came
  /// from the crop calendar, that operation goes back to not done.
  Future<void> deleteActivityWithCost(LogbookEntry entry) async {
    final planned =
        await ref.read(plannedActivityRepositoryProvider).forFarmer(entry.farmerId);
    for (final a in planned) {
      if (a.isDone &&
          (a.logbookEntryId == entry.id || entry.plannedActivityId == a.id)) {
        return _reopen(a, entry);
      }
    }
    await _removeEntry(entry);
  }

  Future<void> _removeEntry(
    LogbookEntry entry, {
    bool requireServer = false,
  }) async {
    if (entry.expenseId != null) {
      final expenseRepo = ref.read(expenseRepositoryProvider);
      final all = await expenseRepo.forFarmer(entry.farmerId);
      for (final e in all) {
        if (e.id == entry.expenseId) {
          await expenseRepo.remove(e.id, requireServer: requireServer);
          _refreshLedger(e.declarationId);
          break;
        }
      }
    }
    await ref
        .read(logbookRepositoryProvider)
        .remove(entry.id, requireServer: requireServer);
    _refreshLogbook();
  }

  // ── Crop calendar ─────────────────────────────────────────────────────────

  /// Operations being ticked or unticked right now, so a double tap is ignored.
  final _settling = <String>{};

  /// The stored copy of [planned], which may have changed since it was shown.
  Future<PlannedActivity> _stored(PlannedActivity planned) async {
    final all = await ref
        .read(plannedActivityRepositoryProvider)
        .forDeclaration(planned.declarationId);
    for (final a in all) {
      if (a.id == planned.id) return a;
    }
    throw const CalendarChangedException();
  }

  /// The logbook entry that records [planned] as done, if there is one.
  Future<LogbookEntry?> logbookEntryFor(PlannedActivity planned) async {
    final entries =
        await ref.read(logbookRepositoryProvider).forFarmer(planned.farmerId);
    for (final e in entries) {
      if (e.id == planned.logbookEntryId || e.plannedActivityId == planned.id) {
        return e;
      }
    }
    return null;
  }

  /// Marks [planned] as done with the logbook entry that [writeEntry] saves.
  ///
  /// Returns false, and writes nothing, if it is already done or is being saved:
  /// one operation has one logbook entry. If the calendar cannot be updated, the
  /// entry is taken back, so the two never disagree. The MAO has to see both, so
  /// neither is kept on this device alone.
  ///
  /// [writeEntry] is given the entry an earlier try left behind, if its
  /// connection dropped half-way. It returns what it saved and how to undo that.
  Future<bool> _complete(
    PlannedActivity planned,
    Future<({LogbookEntry entry, Future<void> Function() undo})> Function(
            LogbookEntry? leftover)
        writeEntry,
  ) async {
    if (!_settling.add(planned.id)) return false;
    try {
      final current = await _stored(planned);
      if (current.isDone) return false;

      final written = await writeEntry(await logbookEntryFor(current));
      try {
        await ref.read(plannedActivityRepositoryProvider).save(
              current.copyWith(
                status: PlannedActivityStatus.done,
                logbookEntryId: written.entry.id,
                completedOn: written.entry.performedOn,
              ),
              requireServer: true,
            );
      } on Object {
        await written.undo();
        rethrow;
      }
      return true;
    } finally {
      _settling.remove(planned.id);
      _refreshCalendar(planned.declarationId);
    }
  }

  /// Mark a scheduled operation as done by logging what was actually performed,
  /// with the cost if one was incurred. False if it was done already.
  Future<bool> completePlannedActivity({
    required PlannedActivity planned,
    required LogbookEntry entry,
    Expense? expense,
  }) =>
      _complete(planned, (leftover) async {
        // Filled in again, so it replaces what the first try left.
        if (leftover != null) await _removeEntry(leftover, requireServer: true);
        final saved = await saveActivityWithCost(
          entry.copyWith(plannedActivityId: planned.id),
          expense: expense,
          requireServer: true,
        );
        return (entry: saved, undo: () => _removeEntry(saved));
      });

  /// Tick a scheduled operation as done on [doneOn]. False if it was done
  /// already.
  ///
  /// The entry says only what the tick says: which activity, for which crop, and
  /// when. The recommended input and rate are advice, not a record of what was
  /// used, so they are left out.
  Future<bool> tickPlannedActivity(PlannedActivity planned, DateTime doneOn) {
    final now = DateTime.now();
    if (doneOn.isAfter(now)) {
      throw ArgumentError.value(doneOn, 'doneOn', 'is in the future');
    }
    final day = DateTime(doneOn.year, doneOn.month, doneOn.day);
    return _complete(planned, (leftover) async {
      final saved = await saveActivityWithCost(
        // What an earlier try left may hold details and a cost. A tick has none
        // to put in their place, so it only corrects the date.
        leftover?.copyWith(performedOn: day, plannedActivityId: planned.id) ??
            LogbookEntry(
              id: IdGen.uuid(),
              farmerId: planned.farmerId,
              declarationId: planned.declarationId,
              activity: planned.activity,
              title: planned.title,
              performedOn: day,
              plannedActivityId: planned.id,
              createdAt: now,
            ),
        requireServer: true,
      );
      return (
        entry: saved,
        undo: () => leftover == null
            ? _removeEntry(saved)
            : saveActivityWithCost(leftover),
      );
    });
  }

  /// Untick a done operation: it is pending again, and its logbook entry (with
  /// any cost recorded on it) is removed.
  Future<void> untickPlannedActivity(PlannedActivity planned) async {
    final current = await _stored(planned);
    if (!current.isDone) return _refreshCalendar(planned.declarationId);
    await _reopen(current, await logbookEntryFor(current));
  }

  /// Puts [planned] back to pending and removes [entry]; if the entry cannot be
  /// removed, [planned] stays done.
  Future<void> _reopen(PlannedActivity planned, LogbookEntry? entry) async {
    if (!_settling.add(planned.id)) return;
    final repo = ref.read(plannedActivityRepositoryProvider);
    try {
      await repo.save(
        planned.copyWith(
          status: PlannedActivityStatus.pending,
          clearCompletion: true,
        ),
        requireServer: true,
      );
      if (entry == null) return;
      try {
        await _removeEntry(entry, requireServer: true);
      } on Object {
        await repo.save(planned);
        rethrow;
      }
    } finally {
      _settling.remove(planned.id);
      _refreshCalendar(planned.declarationId);
    }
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
    final photos = await ref.read(photoServiceProvider).persist(
        report.photoUrls,
        folder: 'calamity/${report.farmerId}/${report.id}');
    await ref
        .read(calamityRepositoryProvider)
        .save(report.copyWith(photoUrls: photos));
    ref.invalidate(calamityProvider);
    ref.invalidate(allCalamitiesProvider);
  }

  /// Uploads photos that were taken without a connection for the farmer whose
  /// records are open, and saves the resulting URLs. Returns how many photos are
  /// still waiting. Cheap when there is nothing to do, so it is safe to call
  /// whenever connectivity returns.
  Future<int> syncPendingPhotos() async {
    final farmer = ref.read(farmerContextProvider);
    if (farmer == null || ref.read(isDemoModeProvider)) return 0;
    final photos = ref.read(photoServiceProvider);
    var remaining = 0;

    final calamityRepo = ref.read(calamityRepositoryProvider);
    var calamityChanged = false;
    for (final r in await calamityRepo.forFarmer(farmer.id)) {
      if (!PhotoRef.anyPending(r.photoUrls)) continue;
      final uploaded = await photos.persist(r.photoUrls,
          folder: 'calamity/${r.farmerId}/${r.id}');
      remaining += uploaded.where((u) => !PhotoRef.isRemote(u)).length;
      if (uploaded.join('|') != r.photoUrls.join('|')) {
        await calamityRepo.save(r.copyWith(photoUrls: uploaded));
        calamityChanged = true;
      }
    }

    final farmRepo = ref.read(farmRepositoryProvider);
    var farmChanged = false;
    for (final f in await farmRepo.forOwner(farmer.id)) {
      if (!PhotoRef.anyPending(f.photoUrls)) continue;
      final uploaded = await photos.persist(f.photoUrls,
          folder: 'farms/${f.ownerId}/${f.id}');
      remaining += uploaded.where((u) => !PhotoRef.isRemote(u)).length;
      if (uploaded.join('|') != f.photoUrls.join('|')) {
        await farmRepo.save(f.copyWith(photoUrls: uploaded));
        farmChanged = true;
      }
    }

    if (calamityChanged) {
      ref.invalidate(calamityProvider);
      ref.invalidate(allCalamitiesProvider);
    }
    if (farmChanged) {
      ref.invalidate(farmsProvider);
      ref.invalidate(allFarmsProvider);
    }
    return remaining;
  }

  /// A technician, BAW or MAO moves [report] to [next], with a [note] the farmer
  /// can read. Enforces [CalamityReview.allowedNext], requires a reason for a
  /// decline, and stamps who decided and when. The change is only reported as
  /// saved once the server has it: another portal has to see it.
  Future<CalamityReport> reviewCalamity(
    CalamityReport report,
    VerificationStatus next, {
    String? note,
  }) async {
    final reviewer = _requireStaff();
    if (!CalamityReview.allowedNext(reviewer.role, report.status)
        .contains(next)) {
      throw StateError('A ${reviewer.role.label} cannot move a report from '
          '${report.status.label} to ${next.label}.');
    }
    final trimmed = note?.trim();
    final hasNote = trimmed != null && trimmed.isNotEmpty;
    if (CalamityReview.requiresNote(next) && !hasNote) {
      throw ArgumentError(
          'Say why the report is declined — the farmer will read it.');
    }
    final saved = await ref.read(calamityRepositoryProvider).save(
          report.copyWith(
            status: next,
            verifierNote: hasNote ? trimmed : report.verifierNote,
            verifiedBy: reviewer.id,
            verifiedAt: DateTime.now(),
          ),
          requireServer: !ref.read(isDemoModeProvider),
        );
    ref.invalidate(allCalamitiesProvider);
    ref.invalidate(calamityProvider);
    return saved;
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

  // ── Bagsakan sales (deducted from the farmer's available yield) ──────────

  /// Records what [farmerId] sold at [bagsakanId] and deducts it from their
  /// available yield, all or nothing. [quantities] maps crop id to kilograms.
  ///
  /// Live, the database function checks the stock at that moment and writes
  /// every row in one transaction; [saleGroupId] makes a retried submission
  /// return the first one instead of selling twice. In offline demo mode the
  /// same check runs here against the device store. Throws [SaleRejected] for
  /// a quantity the stock does not allow.
  Future<List<BagsakanSale>> recordBagsakanSales({
    required String saleGroupId,
    required String farmerId,
    required String bagsakanId,
    required DateTime soldOn,
    required Map<String, SaleLine> quantities,
  }) async {
    final repo = ref.read(bagsakanSaleRepositoryProvider);
    final current = ref.read(currentProfileProvider);
    final recordedBy =
        current != null && current.id != farmerId ? current.id : null;

    final List<BagsakanSale> rows;
    if (repo.isDemo) {
      final existing = await repo.forFarmer(farmerId);
      final already =
          existing.where((s) => s.saleGroupId == saleGroupId).toList();
      if (already.isNotEmpty) {
        rows = already;
      } else {
        final stock = AvailableYield.from(
          farmerId: farmerId,
          reports: await ref.read(productionRepositoryProvider).forFarmer(farmerId),
          declarations:
              await ref.read(declarationRepositoryProvider).forFarmer(farmerId),
          sales: existing,
        );
        rows = stock.allocate(
          saleGroupId: saleGroupId,
          bagsakanId: bagsakanId,
          soldOn: soldOn,
          quantities: quantities,
          recordedBy: recordedBy,
          newId: IdGen.uuid,
        );
        await repo.storeLocally(rows);
      }
    } else {
      rows = await repo.recordLive(
        saleGroupId: saleGroupId,
        farmerId: farmerId,
        bagsakanId: bagsakanId,
        soldOn: soldOn,
        quantities: quantities,
        recordedBy: recordedBy,
      );
    }
    ref.invalidate(bagsakanSalesForFarmerProvider(farmerId));
    ref.invalidate(bagsakanSalesAtProvider(bagsakanId));
    ref.invalidate(availableYieldProvider(farmerId));
    ref.invalidate(allBagsakanSalesProvider);
    ref.invalidate(bagsakanSaturationProvider);
    for (final id in {for (final r in rows) r.declarationId}) {
      ref.invalidate(salesForDeclarationProvider(id));
    }
    return rows;
  }

  /// Records a harvest and everything sold from it, all or nothing: the harvest
  /// report for each planting that has none yet (its yield and loss, entered
  /// once), then every sale with its own quantity, price, outlet and date.
  ///
  /// Live, the `record_harvest` function does it in one transaction and checks
  /// sold + lost against the yield at that moment; [saleGroupId] makes a retry
  /// return the first recording instead of selling again. In offline demo mode
  /// the same rules run here against the device store. Throws [SaleRejected]
  /// for anything the rules refuse.
  Future<List<BagsakanSale>> recordHarvest({
    required String saleGroupId,
    required HarvestSubmission submission,
  }) async {
    final problem = submission.problem(DateTime.now());
    if (problem != null) throw SaleRejected(problem);

    final repo = ref.read(bagsakanSaleRepositoryProvider);
    final current = ref.read(currentProfileProvider);
    final recordedBy =
        current != null && current.id != submission.farmerId ? current.id : null;
    final farmerId = submission.farmerId;

    final List<BagsakanSale> rows;
    if (repo.isDemo) {
      final existing = await repo.forFarmer(farmerId);
      final already =
          existing.where((s) => s.saleGroupId == saleGroupId).toList();
      if (already.isNotEmpty) {
        rows = already;
      } else {
        final outcome = submission.build(
          saleGroupId: saleGroupId,
          newId: IdGen.uuid,
          recordedBy: recordedBy,
        );
        for (final r in outcome.reports) {
          await ref.read(productionRepositoryProvider).save(r);
        }
        for (final d in outcome.declarations) {
          await ref.read(declarationRepositoryProvider).save(d);
        }
        await repo.storeLocally(outcome.sales);
        rows = outcome.sales;
      }
    } else {
      rows = await repo.recordHarvestLive(
        saleGroupId: saleGroupId,
        farmerId: farmerId,
        harvestDate: submission.harvestDate,
        lines: submission.toRpcLines(),
        notes: submission.notes,
        recordedBy: recordedBy,
      );
    }
    // The harvest makes the remaining calendar work moot, as closePlanting does.
    final plans = ref.read(plannedActivityRepositoryProvider);
    for (final l in submission.lines) {
      final pending = (await plans.forDeclaration(l.declaration.id))
          .where((a) => a.isPending)
          .map((a) => a.copyWith(status: PlannedActivityStatus.skipped))
          .toList();
      if (pending.isNotEmpty) await plans.saveAll(pending);
      _refreshCalendar(l.declaration.id);
    }
    _refreshHarvest(farmerId, [for (final l in submission.lines) l.declaration]);
    return rows;
  }

  void _refreshHarvest(String farmerId, List<CropDeclaration> declarations) {
    ref.invalidate(productionReportsProvider);
    ref.invalidate(allProductionReportsProvider);
    ref.invalidate(productionForFarmerProvider(farmerId));
    ref.invalidate(declarationsForFarmerProvider(farmerId));
    ref.invalidate(allDeclarationsProvider);
    ref.invalidate(allBagsakanSalesProvider);
    ref.invalidate(bagsakanSalesForFarmerProvider(farmerId));
    ref.invalidate(availableYieldProvider(farmerId));
    ref.invalidate(expectedBagsakanInfoForFarmerProvider(farmerId));
    ref.invalidate(bagsakanSaturationProvider);
    for (final d in declarations) {
      ref.invalidate(productionForDeclarationProvider(d.id));
      ref.invalidate(salesForDeclarationProvider(d.id));
      ref.invalidate(expensesForDeclarationProvider(d.id));
    }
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

    // The interview's harvest is also one sale of what was left after losses,
    // so it counts everywhere sales do (the farmer's stock, the bagsakan's
    // deliveries, revenue). On a database without migration 011 the report
    // stands alone and that migration turns it into a sale later.
    final soldKg = actualYieldKg - lossKg;
    if (soldKg > 0 && actualPricePerKg > 0) {
      try {
        await recordHarvest(
          saleGroupId: IdGen.uuid(),
          submission: HarvestSubmission(
            farmerId: farmer.id,
            harvestDate: harvestedOn,
            lines: [
              HarvestLine(
                declaration: declaration,
                existingReport: report,
                sales: [
                  SaleDraft(
                    quantityKg: soldKg,
                    pricePerKg: actualPricePerKg,
                    channel: channel,
                    bagsakanId: bagsakanId,
                    buyerName: report.buyerName,
                    soldOn: harvestedOn,
                  ),
                ],
              ),
            ],
          ),
        );
      } on SaleRejected catch (e) {
        if (!e.message.contains('missing the harvest sales update')) rethrow;
      }
    }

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

  void _refreshLogbook() {
    ref.invalidate(logbookProvider);
    ref.invalidate(farmLogProvider);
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

/// The operation was removed from the calendar after it was shown, for example
/// because the crop was deleted or its planting date changed.
class CalendarChangedException implements Exception {
  const CalendarChangedException();

  @override
  String toString() =>
      'this activity is no longer on the calendar. Refresh and try again.';
}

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
