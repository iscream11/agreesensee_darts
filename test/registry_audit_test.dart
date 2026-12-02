import 'package:agrisense/core/logic/registry_audit.dart';
import 'package:agrisense/models/bagsakan.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/farm.dart';
import 'package:agrisense/models/production_report.dart';
import 'package:agrisense/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// [RegistryAudit] is the one calculation behind the Technician dashboard and
/// the MAO overview. These tests pin down that its totals are plain counts and
/// sums of the records given, and that broken or contradictory records are
/// reported rather than repaired or estimated.
void main() {
  const tech = Profile(
    id: 'tech',
    firstName: 'Tess',
    lastName: 'Teknisyan',
    role: UserRole.technician,
  );

  Profile farmer(
    String id, {
    String? rsbsa,
    AccountVerification v = AccountVerification.unverified,
    String? verifiedBy,
    DateTime? verifiedAt,
    String? barangay = 'Igpaho',
  }) =>
      Profile(
        id: id,
        firstName: 'F',
        lastName: id,
        role: UserRole.farmer,
        barangay: barangay,
        rsbsaNumber: rsbsa,
        verification: v,
        verifiedBy: verifiedBy,
        verifiedAt: verifiedAt,
      );

  CropDeclaration decl(
    String id, {
    required String farmerId,
    required String farmId,
    double areaHa = 0.5,
    double yieldKg = 5000,
    String barangay = 'Igpaho',
    DeclarationStatus status = DeclarationStatus.active,
    String? recordedBy,
    String? bagsakanId,
  }) =>
      CropDeclaration(
        id: id,
        farmerId: farmerId,
        farmId: farmId,
        cropId: 'okra',
        variety: 'Not recorded',
        areaHa: areaHa,
        plantingDate: DateTime(2026, 6, 1),
        expectedHarvestDate: DateTime(2026, 8, 1),
        expectedYieldKg: yieldKg,
        barangay: barangay,
        status: status,
        recordedBy: recordedBy,
        bagsakanId: bagsakanId,
      );

  const hub = Bagsakan(
    id: 'hub',
    name: 'Hub',
    barangay: 'Igpaho',
    cropDemandTons: {'okra': 10},
  );

  RegistrySummary audit({
    List<Profile> farmers = const [],
    List<Farm> farms = const [],
    List<CropDeclaration> declarations = const [],
    List<ProductionReport> reports = const [],
    List<Bagsakan> bagsakans = const [hub],
  }) =>
      RegistryAudit.summarize(
        farmers: farmers,
        staff: const [tech],
        farms: farms,
        declarations: declarations,
        reports: reports,
        bagsakans: bagsakans,
      );

  test('totals are exact counts and sums of the records given', () {
    final verifiedOn = DateTime(2026, 5, 1);
    final s = audit(
      farmers: [
        farmer('a',
            rsbsa: '99-99-99-001-000001',
            v: AccountVerification.verified,
            verifiedBy: 'tech',
            verifiedAt: verifiedOn),
        farmer('b', rsbsa: '99-99-99-001-000002',
            v: AccountVerification.pending),
        farmer('c'),
      ],
      farms: const [
        Farm(id: 'fa', ownerId: 'a', barangay: 'Igpaho', totalAreaHa: 1.25),
        Farm(id: 'fb', ownerId: 'b', barangay: 'Igpaho', totalAreaHa: 0.75),
      ],
      declarations: [
        decl('d1', farmerId: 'a', farmId: 'fa', areaHa: 0.5, yieldKg: 4000),
        decl('d2',
            farmerId: 'b',
            farmId: 'fb',
            areaHa: 0.25,
            yieldKg: 1000,
            recordedBy: 'tech'),
        decl('d3',
            farmerId: 'a',
            farmId: 'fa',
            status: DeclarationStatus.harvested,
            recordedBy: 'tech'),
      ],
      reports: [
        ProductionReport(
          id: 'r1',
          declarationId: 'd3',
          farmerId: 'a',
          actualYieldKg: 3200,
          actualPricePerKg: 30,
          harvestedOn: DateTime(2026, 8, 2),
          bagsakanId: 'hub',
          recordedBy: 'tech',
        ),
      ],
    );

    expect(s.farmerCount, 3);
    expect(s.verification(AccountVerification.verified), 1);
    expect(s.verification(AccountVerification.pending), 1);
    expect(s.verification(AccountVerification.unverified), 1);
    expect(s.farmersWithRsbsa, 2);
    expect(s.farmersWithoutFarm, 1);
    expect(s.farmCount, 2);
    expect(s.farmAreaHa, closeTo(2.0, 1e-9));
    expect(s.declarationCount, 3);
    expect(s.activeDeclarations, 2);
    expect(s.status(DeclarationStatus.harvested), 1);
    expect(s.activeAreaHa, closeTo(0.75, 1e-9));
    expect(s.activeExpectedYieldKg, closeTo(5000, 1e-9));
    expect(s.declarationsEncodedByStaff, 2);
    expect(s.harvestReportCount, 1);
    expect(s.harvestedKg, closeTo(3200, 1e-9));
    expect(s.harvestReportsByStaff, 1);
    expect(s.bagsakanDeliveryCount, 1);
    expect(s.bagsakanDeliveredKg, closeTo(3200, 1e-9));

    final igpaho = s.byBarangay.singleWhere((b) => b.barangay == 'Igpaho');
    expect(igpaho.farmers, 3);
    expect(igpaho.verifiedFarmers, 1);
    expect(igpaho.activePlantings, 2);

    // Farmer c has no farm: reported, not invented.
    expect(
      s.issuesForFarmer('c').map((i) => i.kind),
      contains(IssueKind.farmerWithoutFarm),
    );
    expect(s.issuesForFarmer('a'), isEmpty);
    expect(s.issuesForFarmer('b'), isEmpty);
  });

  test('a farmer with no barangay is grouped as not recorded, not assigned',
      () {
    final s = audit(farmers: [farmer('x', barangay: null)]);
    expect(s.byBarangay.single.barangay, BarangayRollup.unrecorded);
    expect(
      s.issuesForFarmer('x').map((i) => i.kind),
      contains(IssueKind.missingField),
    );
  });

  test('verification without evidence or without a decider is flagged', () {
    final s = audit(farmers: [
      farmer('noNumber', v: AccountVerification.verified),
      farmer('noDecider',
          rsbsa: '99-99-99-001-000003', v: AccountVerification.verified),
      farmer('stranger',
          rsbsa: '99-99-99-001-000004',
          v: AccountVerification.verified,
          verifiedBy: 'nobody',
          verifiedAt: DateTime(2026, 1, 1)),
    ]);
    expect(
      s.issuesForFarmer('noNumber').any((i) =>
          i.kind == IssueKind.verificationRecord &&
          i.severity == IssueSeverity.error),
      isTrue,
    );
    expect(
      s.issuesForFarmer('noDecider')
          .any((i) => i.kind == IssueKind.verificationRecord),
      isTrue,
    );
    expect(
      s.issuesForFarmer('stranger')
          .any((i) => i.kind == IssueKind.unknownAccount),
      isTrue,
    );
  });

  test('a duplicated RSBSA number is flagged on every holder', () {
    final s = audit(farmers: [
      farmer('one', rsbsa: '99-99-99-001-000005'),
      farmer('two', rsbsa: '999999001000005'),
    ]);
    for (final id in ['one', 'two']) {
      expect(
        s.issuesForFarmer(id).any((i) => i.kind == IssueKind.duplicateRsbsa),
        isTrue,
        reason: id,
      );
    }
  });

  test('broken references and contradictions are reported', () {
    final s = audit(
      farmers: [farmer('a'), farmer('b')],
      farms: const [
        Farm(id: 'fa', ownerId: 'a', barangay: 'Igpaho', totalAreaHa: 1),
        Farm(id: 'fb', ownerId: 'b', barangay: 'Bacan', totalAreaHa: 1),
        Farm(id: 'orphan', ownerId: 'ghost', barangay: 'Male', totalAreaHa: 1),
      ],
      declarations: [
        // Filed under a, but on b's farm, with b's farm in another barangay.
        decl('wrongFarm', farmerId: 'a', farmId: 'fb'),
        // Encoded by an account that is not staff.
        decl('byStranger', farmerId: 'a', farmId: 'fa', recordedBy: 'who'),
        // Planting for a farmer that does not exist.
        decl('noFarmer', farmerId: 'ghost', farmId: 'orphan'),
        // Planted area larger than the farm.
        decl('tooBig', farmerId: 'b', farmId: 'fb', areaHa: 3,
            barangay: 'Bacan'),
        // Harvested, no report.
        decl('noReport',
            farmerId: 'a',
            farmId: 'fa',
            status: DeclarationStatus.harvested),
      ],
      reports: [
        // Sold to a trader yet linked to a bagsakan.
        ProductionReport(
          id: 'contradiction',
          declarationId: 'wrongFarm',
          farmerId: 'a',
          actualYieldKg: 100,
          actualPricePerKg: 30,
          harvestedOn: DateTime(2026, 8, 1),
          soldToChannel: SalesChannel.trader,
          bagsakanId: 'hub',
        ),
        // Sold to a bagsakan without naming it.
        ProductionReport(
          id: 'unnamedHub',
          declarationId: 'byStranger',
          farmerId: 'a',
          actualYieldKg: 100,
          actualPricePerKg: 30,
          harvestedOn: DateTime(2026, 8, 1),
        ),
        // Report filed under a different farmer than its planting.
        ProductionReport(
          id: 'otherFarmer',
          declarationId: 'tooBig',
          farmerId: 'a',
          actualYieldKg: 100,
          actualPricePerKg: 30,
          harvestedOn: DateTime(2026, 8, 1),
          soldToChannel: SalesChannel.trader,
        ),
      ],
    );

    Set<IssueKind> kindsFor(String recordId) => s.issues
        .where((i) => i.recordId == recordId)
        .map((i) => i.kind)
        .toSet();

    expect(kindsFor('orphan'), contains(IssueKind.orphanRecord));
    expect(kindsFor('wrongFarm'), contains(IssueKind.relationshipMismatch));
    expect(kindsFor('byStranger'), contains(IssueKind.unknownAccount));
    expect(kindsFor('noFarmer'), contains(IssueKind.orphanRecord));
    expect(kindsFor('fb'), contains(IssueKind.invalidValue));
    expect(kindsFor('noReport'), contains(IssueKind.missingRecord));
    expect(kindsFor('contradiction'), contains(IssueKind.relationshipMismatch));
    expect(kindsFor('unnamedHub'), contains(IssueKind.missingField));
    expect(kindsFor('otherFarmer'), contains(IssueKind.relationshipMismatch));

    // Errors sort first.
    expect(s.issues.first.severity, IssueSeverity.error);
  });

  test('a bagsakan with no recorded demand is reported, not estimated', () {
    final s = audit(bagsakans: const [
      Bagsakan(id: 'empty', name: 'Empty hub', barangay: 'Igpaho'),
    ]);
    final issue = s.issues.singleWhere((i) => i.recordId == 'empty');
    expect(issue.kind, IssueKind.missingField);
    expect(issue.severity, IssueSeverity.warning);
  });
}
