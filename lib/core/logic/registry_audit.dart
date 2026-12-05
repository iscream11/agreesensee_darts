import '../../core/constants/app_constants.dart';
import '../../core/utils/rsbsa.dart';
import 'record_scope.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';

/// The single source for every farmer-registry total and integrity check.
///
/// The Technician portal and the MAO/Admin portal both render this object,
/// computed from the same repository reads, so the two can never disagree on
/// how many farmers are verified, how much land is planted, or which records
/// are broken. Nothing here estimates or fills in a value: a missing record is
/// counted as missing and reported as a [RegistryIssue].
class RegistryAudit {
  const RegistryAudit._();

  /// [yieldCeilingKgPerHa] is the highest yield per hectare the crop dataset
  /// records for each crop (crop id → kg/ha); a planting expecting more is
  /// flagged. [singleFarmerCycleKg] is the per-farmer, per-crop, per-cycle
  /// volume at or above which a record is flagged for confirmation.
  static RegistrySummary summarize({
    required List<Profile> farmers,
    required List<Profile> staff,
    required List<Farm> farms,
    required List<CropDeclaration> declarations,
    required List<ProductionReport> reports,
    required List<Bagsakan> bagsakans,
    Map<String, double> yieldCeilingKgPerHa = const {},
    double singleFarmerCycleKg = AppConstants.singleFarmerCycleReviewKg,
  }) {
    final farmerById = {for (final f in farmers) f.id: f};
    final staffById = {for (final s in staff) s.id: s};
    final farmById = {for (final f in farms) f.id: f};
    final declById = {for (final d in declarations) d.id: d};
    final bagsakanIds = {for (final b in bagsakans) b.id};
    final issues = <RegistryIssue>[];

    // ── Farmers ────────────────────────────────────────────────────────────
    // Every total below is the size of a scope's selection (record_scope.dart)
    // — the same scope the drill-down behind the figure lists.
    final byVerification = {
      for (final v in AccountVerification.values)
        v: FarmerScope(verification: v).select(farmers).length,
    };

    final farmsByOwner = <String, List<Farm>>{};
    for (final f in farms) {
      farmsByOwner.putIfAbsent(f.ownerId, () => []).add(f);
    }

    final rsbsaHolders = <String, List<Profile>>{};
    for (final f in farmers) {
      final digits = Rsbsa.normalize(f.rsbsaNumber);
      if (digits.isEmpty) continue;
      rsbsaHolders.putIfAbsent(digits, () => []).add(f);
    }

    for (final f in farmers) {
      if (!farmsByOwner.containsKey(f.id)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.farmerWithoutFarm,
          message: '${_name(f)} has no farm parcel on record.',
          farmerId: f.id,
        ));
      }
      if ((f.barangay ?? '').trim().isEmpty) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.missingField,
          message: '${_name(f)} has no barangay on record.',
          farmerId: f.id,
        ));
      }
      if (f.rsbsaNumber != null && !Rsbsa.isValid(f.rsbsaNumber)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.invalidRsbsa,
          message: '${_name(f)} has a malformed RSBSA number '
              '"${f.rsbsaNumber}".',
          farmerId: f.id,
        ));
      }
      if (f.verification == AccountVerification.verified) {
        if (f.rsbsaNumber == null) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.error,
            kind: IssueKind.verificationRecord,
            message: '${_name(f)} is marked verified but has no RSBSA '
                'number to verify against.',
            farmerId: f.id,
          ));
        }
        if (f.verifiedBy == null || f.verifiedAt == null) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.warning,
            kind: IssueKind.verificationRecord,
            message: '${_name(f)} is marked verified, but '
                '${f.verifiedBy == null ? 'who verified it' : 'when'} is not '
                'recorded.',
            farmerId: f.id,
          ));
        } else if (!staffById.containsKey(f.verifiedBy)) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.warning,
            kind: IssueKind.unknownAccount,
            message: '${_name(f)} was verified by account ${f.verifiedBy}, '
                'which is not a technician, MAO, or BAW account on record.',
            farmerId: f.id,
          ));
        }
      }
    }

    for (final entry in rsbsaHolders.entries) {
      if (entry.value.length < 2) continue;
      for (final f in entry.value) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.duplicateRsbsa,
          message: 'RSBSA ${Rsbsa.format(entry.key)} is shared by '
              '${entry.value.length} accounts '
              '(${entry.value.map(_name).join(', ')}).',
          farmerId: f.id,
        ));
      }
    }

    // ── Farms ──────────────────────────────────────────────────────────────
    for (final farm in farms) {
      if (!farmerById.containsKey(farm.ownerId)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.orphanRecord,
          message: 'Farm in Brgy. ${farm.barangay} '
              '(${_ha(farm.totalAreaHa)}) belongs to account ${farm.ownerId}, '
              'which is not a farmer on record.',
          recordId: farm.id,
        ));
      }
      if (farm.totalAreaHa <= 0) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.missingField,
          message: 'Farm in Brgy. ${farm.barangay} has no area recorded.',
          farmerId: farm.ownerId,
          recordId: farm.id,
        ));
      }
    }

    // ── Declarations ───────────────────────────────────────────────────────
    final byStatus = {
      for (final s in DeclarationStatus.values)
        s: DeclarationScope(statuses: {s}).select(declarations).length,
    };
    final standingTally =
        const DeclarationScope.standing().tally(declarations);
    final activeAreaByFarm = <String, double>{};
    for (final d in standingTally.declarations) {
      activeAreaByFarm[d.farmId] = (activeAreaByFarm[d.farmId] ?? 0) + d.areaHa;
    }
    final encodedByStaff = const DeclarationScope(encodedByStaffOnly: true)
        .select(declarations)
        .length;

    for (final d in declarations) {
      if (d.recordedBy != null) {
        if (!staffById.containsKey(d.recordedBy)) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.warning,
            kind: IssueKind.unknownAccount,
            message: '${d.cropName} planting (${_ha(d.areaHa)}) was encoded '
                'by account ${d.recordedBy}, which is not a technician, MAO, '
                'or BAW account on record.',
            farmerId: d.farmerId,
            recordId: d.id,
          ));
        }
      }

      final farmer = farmerById[d.farmerId];
      if (farmer == null) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.orphanRecord,
          message: '${d.cropName} planting in Brgy. ${d.barangay} '
              '(${_ha(d.areaHa)}) references farmer account ${d.farmerId}, '
              'which does not exist.',
          recordId: d.id,
        ));
      }
      final farm = farmById[d.farmId];
      if (farm == null) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.orphanRecord,
          message: '${d.cropName} planting of '
              '${farmer != null ? _name(farmer) : d.farmerId} references farm '
              '${d.farmId}, which does not exist.',
          farmerId: farmer?.id,
          recordId: d.id,
        ));
      } else {
        if (farm.ownerId != d.farmerId) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.error,
            kind: IssueKind.relationshipMismatch,
            message: '${d.cropName} planting is filed under '
                '${farmer != null ? _name(farmer) : d.farmerId}, but its farm '
                'belongs to ${farmerById[farm.ownerId] != null ? _name(farmerById[farm.ownerId]!) : farm.ownerId}.',
            farmerId: d.farmerId,
            recordId: d.id,
          ));
        }
        if (farm.barangay != d.barangay) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.warning,
            kind: IssueKind.relationshipMismatch,
            message: '${d.cropName} planting says Brgy. ${d.barangay} but its '
                'farm is in Brgy. ${farm.barangay}.',
            farmerId: d.farmerId,
            recordId: d.id,
          ));
        }
      }
      if (d.bagsakanId != null && !bagsakanIds.contains(d.bagsakanId)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.orphanRecord,
          message: '${d.cropName} planting names bagsakan ${d.bagsakanId}, '
              'which is not registered.',
          farmerId: d.farmerId,
          recordId: d.id,
        ));
      }
      if (d.expectedHarvestDate.isBefore(d.plantingDate)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.invalidValue,
          message: '${d.cropName} planting is due for harvest before it was '
              'planted.',
          farmerId: d.farmerId,
          recordId: d.id,
        ));
      }
    }

    // ── Volumes to verify ─────────────────────────────────────────────────
    // Flagged for a technician to confirm, never altered: the record may be
    // right, but these are the figures a mistyped area produces, and they
    // flow straight into every bagsakan's expected supply.
    final standing = <(String, String), List<CropDeclaration>>{};
    for (final d in declarations) {
      if (d.status.isActive) {
        standing.putIfAbsent((d.farmerId, d.cropId), () => []).add(d);
      }
    }
    for (final MapEntry(key: (farmerId, _), value: list) in standing.entries) {
      final kg = list.fold<double>(0, (s, d) => s + d.expectedYieldKg);
      if (kg < singleFarmerCycleKg) continue;
      final area = list.fold<double>(0, (s, d) => s + d.areaHa);
      final owner = farmerById[farmerId];
      final who = owner != null ? _name(owner) : 'Account $farmerId';
      final crop = list.first.cropName;
      issues.add(RegistryIssue(
        severity: IssueSeverity.warning,
        kind: IssueKind.volumeToVerify,
        message: '${list.length == 1 ? '$who\'s $crop planting expects' : '$who has ${list.length} standing $crop plantings expecting'} '
            '${_kg(kg)} from ${_ha(area)} this cycle — at or above the '
            '${_kg(singleFarmerCycleKg)} one farmer is expected to harvest of '
            'a crop. Confirm the planted area (1 ha = 10,000 m²).',
        farmerId: farmerId,
        recordId: list.length == 1 ? list.single.id : null,
      ));
    }
    for (final d in declarations) {
      if (d.status == DeclarationStatus.cancelled || d.areaHa <= 0) continue;
      final ceiling = yieldCeilingKgPerHa[d.cropId];
      if (ceiling == null || ceiling <= 0) continue;
      final perHa = d.expectedYieldKg / d.areaHa;
      if (perHa <= ceiling * (1 + 1e-6)) continue;
      issues.add(RegistryIssue(
        severity: IssueSeverity.warning,
        kind: IssueKind.volumeToVerify,
        message: '${d.cropName} planting expects ${_kg(d.expectedYieldKg)} '
            'from ${_ha(d.areaHa)} (${_tPerHa(perHa)}) — above the highest '
            'yield the crop dataset records (${_tPerHa(ceiling)}).',
        farmerId: d.farmerId,
        recordId: d.id,
      ));
    }

    for (final entry in activeAreaByFarm.entries) {
      final farm = farmById[entry.key];
      if (farm == null || farm.totalAreaHa <= 0) continue;
      if (entry.value > farm.totalAreaHa + 1e-9) {
        final owner = farmerById[farm.ownerId];
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.invalidValue,
          message: 'Active plantings on '
              '${owner != null ? '${_name(owner)}\'s' : 'a'} farm in Brgy. '
              '${farm.barangay} total ${_ha(entry.value)}, more than its '
              '${_ha(farm.totalAreaHa)}.',
          farmerId: farm.ownerId,
          recordId: farm.id,
        ));
      }
    }

    // ── Production reports ────────────────────────────────────────────────
    var harvestedKg = 0.0;
    var bagsakanDeliveries = 0;
    var bagsakanDeliveredKg = 0.0;
    var reportsByStaff = 0;
    final reportedDecls = <String>{};
    for (final r in reports) {
      harvestedKg += r.actualYieldKg;
      reportedDecls.add(r.declarationId);
      if (r.recordedBy != null) reportsByStaff++;
      if (r.soldToChannel == SalesChannel.bagsakan) {
        bagsakanDeliveries++;
        bagsakanDeliveredKg += r.actualYieldKg;
        if (r.bagsakanId == null) {
          issues.add(RegistryIssue(
            severity: IssueSeverity.info,
            kind: IssueKind.missingField,
            message: 'A harvest sold to a bagsakan '
                '(${_kg(r.actualYieldKg)}, ${_date(r.harvestedOn)}) does not '
                'say which bagsakan.',
            farmerId: r.farmerId,
            recordId: r.id,
          ));
        }
      } else if (r.bagsakanId != null) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.relationshipMismatch,
          message: 'A harvest recorded as sold via '
              '"${r.soldToChannel.label}" is also linked to a bagsakan — the '
              'two contradict each other.',
          farmerId: r.farmerId,
          recordId: r.id,
        ));
      }
      if (r.bagsakanId != null && !bagsakanIds.contains(r.bagsakanId)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.orphanRecord,
          message: 'A harvest names bagsakan ${r.bagsakanId}, which is not '
              'registered.',
          farmerId: r.farmerId,
          recordId: r.id,
        ));
      }
      final decl = declById[r.declarationId];
      if (decl == null) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.orphanRecord,
          message: 'A harvest report (${_kg(r.actualYieldKg)}, '
              '${_date(r.harvestedOn)}) references planting '
              '${r.declarationId}, which does not exist.',
          farmerId: r.farmerId,
          recordId: r.id,
        ));
      } else if (decl.farmerId != r.farmerId) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.relationshipMismatch,
          message: 'A ${decl.cropName} harvest report is filed under a '
              'different farmer from its planting.',
          farmerId: r.farmerId,
          recordId: r.id,
        ));
      }
      if (r.actualYieldKg >= singleFarmerCycleKg) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.volumeToVerify,
          message: 'A harvest report records ${_kg(r.actualYieldKg)}'
              '${decl != null ? ' of ${decl.cropName}' : ''} from one farmer '
              'in one cycle (${_date(r.harvestedOn)}) — at or above the '
              '${_kg(singleFarmerCycleKg)} expected. Confirm the quantity.',
          farmerId: r.farmerId,
          recordId: r.id,
        ));
      }
      if (!farmerById.containsKey(r.farmerId)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.error,
          kind: IssueKind.orphanRecord,
          message: 'A harvest report references farmer account '
              '${r.farmerId}, which does not exist.',
          recordId: r.id,
        ));
      }
    }

    for (final d in declarations) {
      if (d.status == DeclarationStatus.harvested &&
          !reportedDecls.contains(d.id)) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.info,
          kind: IssueKind.missingRecord,
          message: '${d.cropName} planting is marked harvested but has no '
              'harvest report — its actual yield is unknown.',
          farmerId: d.farmerId,
          recordId: d.id,
        ));
      }
    }

    // ── Bagsakans ─────────────────────────────────────────────────────────
    for (final b in bagsakans) {
      final missing = b.cropsWithoutRecordedDemand;
      if (missing.length == CropCatalog.crops.length) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.warning,
          kind: IssueKind.missingField,
          message: '${b.name} has no crop demand recorded, so its supply vs. '
              'demand cannot be assessed.',
          recordId: b.id,
        ));
      } else if (missing.isNotEmpty) {
        issues.add(RegistryIssue(
          severity: IssueSeverity.info,
          kind: IssueKind.missingField,
          message: '${b.name} has no demand recorded for '
              '${missing.map(CropCatalog.nameFor).join(', ')}.',
          recordId: b.id,
        ));
      }
    }

    // ── Per-barangay rollup ───────────────────────────────────────────────
    // Each record is counted under its own barangay field
    // ([RecordKeys.barangay]); every cell is one scope's selection, so the
    // drill-down for a cell lists exactly what it counts.
    final barangayKeys = <String>{
      for (final f in farmers) RecordKeys.barangay(f.barangay),
      for (final f in farms) RecordKeys.barangay(f.barangay),
      for (final d in standingTally.declarations)
        RecordKeys.barangay(d.barangay),
    };
    final barangayRows = [
      for (final b in barangayKeys)
        BarangayRollup.count(b, farmers, farms, declarations),
    ]..sort((a, b) {
        final byFarmers = b.farmers.compareTo(a.farmers);
        return byFarmers != 0 ? byFarmers : a.barangay.compareTo(b.barangay);
      });

    // The harvest totals above are a loop over every report; they must equal
    // the scopes the drill-downs list.
    assert(reports.length == const HarvestReportScope().select(reports).length);
    assert(bagsakanDeliveries ==
        const HarvestReportScope(channel: SalesChannel.bagsakan)
            .select(reports)
            .length);

    issues.sort((a, b) => a.severity.index.compareTo(b.severity.index));

    return RegistrySummary(
      farmerCount: const FarmerScope().select(farmers).length,
      farmersByVerification: byVerification,
      farmersWithRsbsa:
          farmers.where((f) => (f.rsbsaNumber ?? '').isNotEmpty).length,
      farmersWithoutFarm:
          const FarmerScope(hasFarm: false).select(farmers, farms: farms).length,
      farmCount: const FarmScope().select(farms).length,
      farmAreaHa: const FarmScope().areaHa(farms),
      declarationCount: const DeclarationScope().select(declarations).length,
      declarationsByStatus: byStatus,
      activeAreaHa: standingTally.areaHa,
      activeExpectedYieldKg: standingTally.expectedYieldKg,
      activeFarmerCount: standingTally.farmerCount,
      declarationsEncodedByStaff: encodedByStaff,
      harvestReportCount: reports.length,
      harvestedKg: harvestedKg,
      harvestReportsByStaff: reportsByStaff,
      bagsakanDeliveryCount: bagsakanDeliveries,
      bagsakanDeliveredKg: bagsakanDeliveredKg,
      bagsakanCount: bagsakans.length,
      byBarangay: barangayRows,
      issues: issues,
    );
  }

  static String _name(Profile p) =>
      p.hasName ? p.fullName : 'Account ${p.id}';
  static String _ha(double v) =>
      '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2)} ha';
  static String _kg(double v) => '${v.toStringAsFixed(0)} kg';
  static String _tPerHa(double kgPerHa) =>
      '${(kgPerHa / 1000).toStringAsFixed(1)} t/ha';
  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// Totals and integrity findings over the farmer registry.
class RegistrySummary {
  const RegistrySummary({
    required this.farmerCount,
    required this.farmersByVerification,
    required this.farmersWithRsbsa,
    required this.farmersWithoutFarm,
    required this.farmCount,
    required this.farmAreaHa,
    required this.declarationCount,
    required this.declarationsByStatus,
    required this.activeAreaHa,
    required this.activeExpectedYieldKg,
    required this.activeFarmerCount,
    required this.declarationsEncodedByStaff,
    required this.harvestReportCount,
    required this.harvestedKg,
    required this.harvestReportsByStaff,
    required this.bagsakanDeliveryCount,
    required this.bagsakanDeliveredKg,
    required this.bagsakanCount,
    required this.byBarangay,
    required this.issues,
  });

  final int farmerCount;
  final Map<AccountVerification, int> farmersByVerification;
  final int farmersWithRsbsa;
  final int farmersWithoutFarm;
  final int farmCount;
  final double farmAreaHa;
  final int declarationCount;
  final Map<DeclarationStatus, int> declarationsByStatus;

  /// Area and expected yield of *active* (standing) declarations — the
  /// totals of `DeclarationScope.standing()`.
  final double activeAreaHa;
  final double activeExpectedYieldKg;

  /// Distinct farmers with at least one standing declaration.
  final int activeFarmerCount;

  /// Declarations a technician / MAO / BAW encoded on a farmer's behalf.
  final int declarationsEncodedByStaff;

  /// Every post-harvest report, whatever channel the harvest was sold through.
  final int harvestReportCount;
  final double harvestedKg;
  final int harvestReportsByStaff;

  /// The subset of [harvestReportCount] sold to a bagsakan.
  final int bagsakanDeliveryCount;
  final double bagsakanDeliveredKg;
  final int bagsakanCount;

  final List<BarangayRollup> byBarangay;
  final List<RegistryIssue> issues;

  int verification(AccountVerification v) => farmersByVerification[v] ?? 0;
  int status(DeclarationStatus s) => declarationsByStatus[s] ?? 0;

  int get activeDeclarations => status(DeclarationStatus.active);

  int countIssues(IssueSeverity s) =>
      issues.where((i) => i.severity == s).length;

  List<RegistryIssue> issuesForFarmer(String farmerId) =>
      issues.where((i) => i.farmerId == farmerId).toList();
}

/// Per-barangay counts. Records with no barangay recorded are grouped under
/// [unrecorded] rather than being assigned one.
///
/// Every column is the selection of one of the scopes below, so tapping a
/// cell can list exactly the records it counts.
class BarangayRollup {
  const BarangayRollup({
    required this.barangay,
    required this.farmers,
    required this.verifiedFarmers,
    required this.farms,
    required this.farmAreaHa,
    required this.activePlantings,
    required this.activeFarmers,
    required this.activeAreaHa,
    required this.activeExpectedYieldKg,
  });

  /// Counts the records of [barangay] (a [RecordKeys.barangay] key).
  factory BarangayRollup.count(
    String barangay,
    List<Profile> farmers,
    List<Farm> farms,
    List<CropDeclaration> declarations,
  ) {
    final standing = standingScope(barangay).tally(declarations);
    return BarangayRollup(
      barangay: barangay,
      farmers: farmerScope(barangay).select(farmers).length,
      verifiedFarmers: verifiedScope(barangay).select(farmers).length,
      farms: farmScope(barangay).select(farms).length,
      farmAreaHa: farmScope(barangay).areaHa(farms),
      activePlantings: standing.declarationCount,
      activeFarmers: standing.farmerCount,
      activeAreaHa: standing.areaHa,
      activeExpectedYieldKg: standing.expectedYieldKg,
    );
  }

  static const unrecorded = RecordKeys.unrecordedBarangay;

  /// Farmers whose profile names [barangay].
  static FarmerScope farmerScope(String barangay) =>
      FarmerScope(barangay: barangay);

  /// Verified farmers whose profile names [barangay].
  static FarmerScope verifiedScope(String barangay) => FarmerScope(
      barangay: barangay, verification: AccountVerification.verified);

  /// Farms recorded in [barangay].
  static FarmScope farmScope(String barangay) => FarmScope(barangay: barangay);

  /// Standing declarations recorded in [barangay].
  static DeclarationScope standingScope(String barangay) =>
      DeclarationScope.standing(barangay: barangay);

  final String barangay;
  final int farmers;
  final int verifiedFarmers;
  final int farms;
  final double farmAreaHa;

  /// Standing declarations (records), and the distinct farmers behind them.
  final int activePlantings;
  final int activeFarmers;
  final double activeAreaHa;
  final double activeExpectedYieldKg;
}

enum IssueSeverity {
  error('Error'),
  warning('Warning'),
  info('Missing data');

  const IssueSeverity(this.label);
  final String label;
}

enum IssueKind {
  orphanRecord('Broken reference'),
  relationshipMismatch('Records disagree'),
  duplicateRsbsa('Duplicate RSBSA number'),
  invalidRsbsa('Invalid RSBSA number'),
  verificationRecord('Verification record'),
  unknownAccount('Unknown recording account'),
  farmerWithoutFarm('Farmer without a farm'),
  missingField('Missing information'),
  missingRecord('Missing record'),
  invalidValue('Impossible value'),
  volumeToVerify('Volume to verify');

  const IssueKind(this.label);
  final String label;
}

/// One integrity finding, pointing at the farmer and/or record it concerns.
class RegistryIssue {
  const RegistryIssue({
    required this.severity,
    required this.kind,
    required this.message,
    this.farmerId,
    this.recordId,
  });

  final IssueSeverity severity;
  final IssueKind kind;
  final String message;
  final String? farmerId;
  final String? recordId;
}
