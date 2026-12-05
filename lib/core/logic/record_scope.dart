import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../constants/app_constants.dart';
import '../utils/formatters.dart';
import 'saturation_engine.dart' show SaturationWindow;

/// The counting rules behind every dashboard and report figure.
///
/// A figure such as "Ampalaya: 5 farmers" is computed by applying a *scope*
/// to the records, and the list that opens when the figure is tapped applies
/// the **same scope object** to the same records. The number and the records
/// under it therefore come from one rule and cannot drift apart: change the
/// rule and both change together.
///
/// Nothing in this file estimates or fills in a value. A record that is
/// missing is not counted, and a field that is blank is grouped under an
/// explicit "not recorded" key instead of being assigned one.
class RecordKeys {
  const RecordKeys._();

  /// The group a blank barangay is counted under.
  static const unrecordedBarangay = 'Barangay not recorded';

  /// The barangay a record is grouped under: its own value, trimmed, or
  /// [unrecordedBarangay] when the field is blank.
  static String barangay(String? value) {
    final v = value?.trim() ?? '';
    return v.isEmpty ? unrecordedBarangay : v;
  }
}

// ── Crop declarations ────────────────────────────────────────────────────────

/// Which crop declarations a figure counts.
///
/// Every criterion that is null is not applied. The defaults of
/// [DeclarationScope.standing] are the app-wide rule for *standing supply*:
/// declarations whose status is Growing (active). Harvested declarations have
/// left the field and cancelled ones never reached it, so neither is standing
/// supply; both are reported as "not counted" instead of disappearing.
class DeclarationScope {
  const DeclarationScope({
    this.statuses,
    this.cropId,
    this.barangay,
    this.harvestWindow,
    this.farmerIds,
    this.farmerGroup,
    this.encodedByStaffOnly = false,
  });

  /// Standing plantings (status Growing), optionally narrowed further.
  const DeclarationScope.standing({
    this.cropId,
    this.barangay,
    this.harvestWindow,
    this.farmerIds,
    this.farmerGroup,
  })  : statuses = standingStatuses,
        encodedByStaffOnly = false;

  /// The statuses that count as standing supply.
  static const Set<DeclarationStatus> standingStatuses = {
    DeclarationStatus.active,
  };

  /// Statuses counted; null counts every status.
  final Set<DeclarationStatus>? statuses;

  final String? cropId;

  /// Matched against the declaration's own barangay field, grouped by
  /// [RecordKeys.barangay].
  final String? barangay;

  /// Expected harvest date inside this window (both ends inclusive, by day).
  final SaturationWindow? harvestWindow;

  /// Only these farmers' declarations (e.g. one cooperative's members).
  final Set<String>? farmerIds;

  /// How [farmerIds] is described to the reader, e.g. "members of …".
  final String? farmerGroup;

  /// Only declarations a technician / MAO / BAW encoded for the farmer.
  final bool encodedByStaffOnly;

  /// The criteria that say *which records the figure is about* — everything
  /// except status and harvest date, which are the rules that exclude some
  /// of those records from the count.
  bool _matchesSubject(CropDeclaration d) {
    if (cropId != null && d.cropId != cropId) return false;
    if (barangay != null && RecordKeys.barangay(d.barangay) != barangay) {
      return false;
    }
    if (farmerIds != null && !farmerIds!.contains(d.farmerId)) return false;
    if (encodedByStaffOnly && d.recordedBy == null) return false;
    return true;
  }

  bool _matchesStatus(CropDeclaration d) =>
      statuses == null || statuses!.contains(d.status);

  bool _matchesWindow(CropDeclaration d) =>
      harvestWindow == null || harvestWindow!.contains(d.expectedHarvestDate);

  /// Whether [d] is counted.
  bool includes(CropDeclaration d) =>
      _matchesSubject(d) && _matchesStatus(d) && _matchesWindow(d);

  /// The counted declarations, earliest expected harvest first.
  List<CropDeclaration> select(Iterable<CropDeclaration> all) =>
      [for (final d in all) if (includes(d)) d]..sort(compareByHarvest);

  /// The counted declarations and their totals.
  DeclarationTally tally(Iterable<CropDeclaration> all) =>
      DeclarationTally(select(all));

  /// Declarations about the same subject (crop, barangay, farmers) that the
  /// status or harvest-date rule leaves out — so a reader can see what the
  /// figure does *not* include, and why.
  DeclarationExclusions excluded(Iterable<CropDeclaration> all) {
    final byStatus = <DeclarationStatus, int>{};
    var outsideWindow = 0;
    for (final d in all) {
      if (!_matchesSubject(d)) continue;
      if (!_matchesStatus(d)) {
        byStatus[d.status] = (byStatus[d.status] ?? 0) + 1;
      } else if (!_matchesWindow(d)) {
        outsideWindow++;
      }
    }
    return DeclarationExclusions(
      byStatus: byStatus,
      outsideWindow: outsideWindow,
      window: harvestWindow,
    );
  }

  /// The rules, in words, as the drill-down prints them.
  List<String> describe() => [
        if (statuses == null)
          'Every status (Growing, Harvested and Cancelled)'
        else
          'Status: ${statuses!.map((s) => s.label).join(' or ')}',
        if (cropId != null) 'Crop: ${CropCatalog.nameFor(cropId!)}',
        if (barangay != null) 'Barangay on the declaration: $barangay',
        if (harvestWindow != null)
          'Expected harvest ${Fmt.date(harvestWindow!.start)} – '
              '${Fmt.date(harvestWindow!.end)} (both days included)',
        if (farmerIds != null)
          'Farmers: ${farmerGroup ?? '${farmerIds!.length} selected accounts'}',
        if (encodedByStaffOnly)
          'Encoded by a technician, MAO or BAW on the farmer\'s behalf',
      ];

  static int compareByHarvest(CropDeclaration a, CropDeclaration b) {
    final byDate = a.expectedHarvestDate.compareTo(b.expectedHarvestDate);
    return byDate != 0 ? byDate : a.id.compareTo(b.id);
  }
}

/// The declarations a [DeclarationScope] counts, and every total over them.
///
/// Totals are computed from [declarations] and nothing else, so a list of
/// [declarations] always adds up to the figures. "Farmers" and "farms" are
/// *distinct* accounts and parcels; "declarations" counts records — one farmer
/// with two ampalaya plots is 1 farmer and 2 declarations.
class DeclarationTally {
  DeclarationTally(List<CropDeclaration> declarations)
      : declarations = List.unmodifiable(declarations);

  static final DeclarationTally empty = DeclarationTally(const []);

  final List<CropDeclaration> declarations;

  int get declarationCount => declarations.length;
  bool get isEmpty => declarations.isEmpty;

  late final Set<String> farmerIds = {for (final d in declarations) d.farmerId};
  int get farmerCount => farmerIds.length;

  late final Set<String> farmIds = {for (final d in declarations) d.farmId};
  int get farmCount => farmIds.length;

  late final double areaHa =
      declarations.fold<double>(0, (s, d) => s + d.areaHa);

  late final double expectedYieldKg =
      declarations.fold<double>(0, (s, d) => s + d.expectedYieldKg);

  double get expectedYieldTons => expectedYieldKg / 1000.0;

  /// Declarations grouped by farmer, in order of each farmer's earliest
  /// expected harvest.
  late final Map<String, List<CropDeclaration>> byFarmer = () {
    final map = <String, List<CropDeclaration>>{};
    for (final d in declarations) {
      map.putIfAbsent(d.farmerId, () => []).add(d);
    }
    return map;
  }();
}

/// What a [DeclarationScope] leaves out of a figure about the same subject.
class DeclarationExclusions {
  const DeclarationExclusions({
    required this.byStatus,
    required this.outsideWindow,
    this.window,
  });

  final Map<DeclarationStatus, int> byStatus;

  /// Declarations with a counted status whose expected harvest is outside
  /// the window.
  final int outsideWindow;
  final SaturationWindow? window;

  int get total => byStatus.values.fold<int>(0, (s, n) => s + n) + outsideWindow;
  bool get isEmpty => total == 0;

  /// "2 Harvested", "1 Cancelled", "3 harvesting outside …".
  List<String> describe() => [
        for (final s in DeclarationStatus.values)
          if ((byStatus[s] ?? 0) > 0)
            '${byStatus[s]} ${s.label} '
                'declaration${byStatus[s] == 1 ? '' : 's'}',
        if (outsideWindow > 0)
          '$outsideWindow declaration${outsideWindow == 1 ? '' : 's'} '
              'expected to harvest outside '
              '${Fmt.date(window?.start)} – ${Fmt.date(window?.end)}',
      ];
}

// ── Farmers ──────────────────────────────────────────────────────────────────

/// Which farmer accounts a figure counts. Farmer accounts are distinct
/// profiles, so a count over this scope is a count of distinct farmers.
class FarmerScope {
  const FarmerScope({
    this.verification,
    this.barangay,
    this.cooperativeId,
    this.cooperativeName,
    this.hasFarm,
  });

  final AccountVerification? verification;

  /// The barangay on the farmer's profile, grouped by [RecordKeys.barangay].
  final String? barangay;

  /// Members of this cooperative (profiles whose `cooperative_id` is it).
  final String? cooperativeId;
  final String? cooperativeName;

  /// True: only farmers who own at least one farm on record; false: only
  /// farmers who own none. Needs the farms passed to [select].
  final bool? hasFarm;

  bool includes(Profile p, {Set<String> farmOwnerIds = const {}}) {
    if (verification != null && p.verification != verification) return false;
    if (barangay != null && RecordKeys.barangay(p.barangay) != barangay) {
      return false;
    }
    if (cooperativeId != null && p.cooperativeId != cooperativeId) return false;
    if (hasFarm != null && farmOwnerIds.contains(p.id) != hasFarm) return false;
    return true;
  }

  /// The counted farmer accounts, sorted by formal name.
  List<Profile> select(
    Iterable<Profile> farmers, {
    Iterable<Farm> farms = const [],
  }) {
    final owners = {for (final f in farms) f.ownerId};
    return [
      for (final p in farmers)
        if (includes(p, farmOwnerIds: owners)) p,
    ]..sort((a, b) {
        final byName = a.formalName.compareTo(b.formalName);
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
  }

  List<String> describe() => [
        'Farmer accounts (each counted once)',
        if (verification != null) 'Verification: ${verification!.label}',
        if (barangay != null) 'Barangay on the farmer\'s profile: $barangay',
        if (cooperativeId != null)
          'Members of ${cooperativeName ?? 'the cooperative'} '
              '(the cooperative recorded on the farmer\'s account)',
        if (hasFarm == true) 'Owns at least one farm on record',
        if (hasFarm == false) 'Owns no farm on record',
      ];
}

// ── Farms ────────────────────────────────────────────────────────────────────

/// Which farm parcels a figure counts.
class FarmScope {
  const FarmScope({this.barangay, this.ownerIds});

  /// The barangay on the farm record, grouped by [RecordKeys.barangay].
  final String? barangay;
  final Set<String>? ownerIds;

  bool includes(Farm f) {
    if (barangay != null && RecordKeys.barangay(f.barangay) != barangay) {
      return false;
    }
    if (ownerIds != null && !ownerIds!.contains(f.ownerId)) return false;
    return true;
  }

  List<Farm> select(Iterable<Farm> farms) => [
        for (final f in farms)
          if (includes(f)) f,
      ]..sort((a, b) {
          final byBarangay = a.barangay.compareTo(b.barangay);
          return byBarangay != 0 ? byBarangay : a.id.compareTo(b.id);
        });

  double areaHa(Iterable<Farm> farms) =>
      select(farms).fold<double>(0, (s, f) => s + f.totalAreaHa);

  List<String> describe() => [
        'Farm parcels on record',
        if (barangay != null) 'Barangay on the farm record: $barangay',
        if (ownerIds != null) 'Owned by ${ownerIds!.length} selected accounts',
      ];
}

// ── Harvest reports ──────────────────────────────────────────────────────────

/// Which post-harvest reports a figure counts.
class HarvestReportScope {
  const HarvestReportScope({this.channel, this.farmerIds});

  /// Only harvests sold through this channel.
  final SalesChannel? channel;
  final Set<String>? farmerIds;

  bool includes(ProductionReport r) {
    if (channel != null && r.soldToChannel != channel) return false;
    if (farmerIds != null && !farmerIds!.contains(r.farmerId)) return false;
    return true;
  }

  /// The counted reports, latest harvest first.
  List<ProductionReport> select(Iterable<ProductionReport> reports) => [
        for (final r in reports)
          if (includes(r)) r,
      ]..sort((a, b) {
          final byDate = b.harvestedOn.compareTo(a.harvestedOn);
          return byDate != 0 ? byDate : a.id.compareTo(b.id);
        });

  double harvestedKg(Iterable<ProductionReport> reports) =>
      select(reports).fold<double>(0, (s, r) => s + r.actualYieldKg);

  List<String> describe() => [
        'Post-harvest reports, whatever crop and season',
        if (channel != null) 'Sold to: ${channel!.label}',
        if (farmerIds != null) 'From ${farmerIds!.length} selected farmers',
      ];
}
