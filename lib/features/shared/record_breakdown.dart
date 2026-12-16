import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/record_scope.dart';
import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/cooperative.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../../providers/data_providers.dart';
import 'bagsakan_supply_widgets.dart' show OpenFarmer, supplyLevelColor;
import 'registry_widgets.dart';

/// Drill-downs: the records behind a dashboard figure.
///
/// Each screen takes the *scope* the figure was counted with
/// (`record_scope.dart`) and lists exactly what that scope selects from the
/// same records, with the counting rules and what they leave out printed above
/// the list. A figure and its drill-down therefore always agree.
///
/// Loading, failed and empty reads each have their own state; nothing is
/// shown in place of a record that has not loaded or does not exist.

/// How farmers are identified in a drill-down, by portal.
enum FarmerIdentity {
  /// Technician / MAO: names, RSBSA numbers and verification status.
  registry,

  /// Cooperative: names and barangays, without RSBSA details.
  named,

  /// Farmer portal: other farmers are "Farmer 1", "Farmer 2"…; the viewer
  /// is "You". Barangay, area and dates are still shown.
  anonymous,
}

// ── Navigation ───────────────────────────────────────────────────────────────

Future<void> openDeclarationBreakdown(
  BuildContext context, {
  required String title,
  required DeclarationScope scope,
  FarmerIdentity identity = FarmerIdentity.registry,
  String? viewerFarmerId,
  OpenFarmer? onOpenFarmer,
  bool showProjectedRevenue = false,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeclarationBreakdownScreen(
          title: title,
          scope: scope,
          identity: identity,
          viewerFarmerId: viewerFarmerId,
          onOpenFarmer: onOpenFarmer,
          showProjectedRevenue: showProjectedRevenue,
        ),
      ),
    );

Future<void> openSaturationBreakdown(
  BuildContext context, {
  required String cropId,
  FarmerIdentity identity = FarmerIdentity.registry,
  String? viewerFarmerId,
  OpenFarmer? onOpenFarmer,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SaturationBreakdownScreen(
          cropId: cropId,
          identity: identity,
          viewerFarmerId: viewerFarmerId,
          onOpenFarmer: onOpenFarmer,
        ),
      ),
    );

Future<void> openSaturationList(
  BuildContext context, {
  required SaturationListKind kind,
  FarmerIdentity identity = FarmerIdentity.registry,
  String? viewerFarmerId,
  OpenFarmer? onOpenFarmer,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SaturationListScreen(
          kind: kind,
          identity: identity,
          viewerFarmerId: viewerFarmerId,
          onOpenFarmer: onOpenFarmer,
        ),
      ),
    );

Future<void> openFarmerBreakdown(
  BuildContext context, {
  required String title,
  required FarmerScope scope,
  FarmerIdentity identity = FarmerIdentity.registry,
  OpenFarmer? onOpenFarmer,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FarmerBreakdownScreen(
          title: title,
          scope: scope,
          identity: identity,
          onOpenFarmer: onOpenFarmer,
        ),
      ),
    );

Future<void> openFarmBreakdown(
  BuildContext context, {
  required String title,
  required FarmScope scope,
  OpenFarmer? onOpenFarmer,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FarmBreakdownScreen(
          title: title,
          scope: scope,
          onOpenFarmer: onOpenFarmer,
        ),
      ),
    );

Future<void> openHarvestReportBreakdown(
  BuildContext context, {
  required String title,
  required HarvestReportScope scope,
  OpenFarmer? onOpenFarmer,
}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HarvestReportBreakdownScreen(
          title: title,
          scope: scope,
          onOpenFarmer: onOpenFarmer,
        ),
      ),
    );

// ── Crop declarations ────────────────────────────────────────────────────────

/// The declarations a [DeclarationScope] counts, grouped by farmer.
class DeclarationBreakdownScreen extends ConsumerWidget {
  const DeclarationBreakdownScreen({
    super.key,
    required this.title,
    required this.scope,
    this.identity = FarmerIdentity.registry,
    this.viewerFarmerId,
    this.onOpenFarmer,
    this.showProjectedRevenue = false,
  });

  final String title;
  final DeclarationScope scope;
  final FarmerIdentity identity;
  final String? viewerFarmerId;
  final OpenFarmer? onOpenFarmer;

  /// Adds the projected revenue of the counted plantings — expected yield ×
  /// the projected price on each record — and how many have no price.
  final bool showProjectedRevenue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = _declarationSource(
      ref,
      identity,
      scope: scope,
      viewerFarmerId: viewerFarmerId,
    );
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: data,
          onRetry: () => invalidateRegistry(ref),
          data: (source) {
            final tally = scope.tally(source.declarations);
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                DeclarationTallyCard(
                  tally: tally,
                  counted: scope.describe(),
                  notCounted: scope.excluded(source.declarations).describe(),
                  extra: [
                    if (showProjectedRevenue) ...[
                      const SizedBox(height: 8),
                      _RevenueLine(tally: tally),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                DeclarationGroups(
                  tally: tally,
                  snapshot: source.snapshot,
                  identity: identity,
                  viewerFarmerId: viewerFarmerId,
                  onOpenFarmer: onOpenFarmer,
                  emptyMessage: 'No declaration on record matches these '
                      'rules.',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The records a declaration drill-down needs: the declarations, and — when
/// farmers are identified — everything that resolves their names and links.
class _DeclarationSource {
  const _DeclarationSource(this.declarations, this.snapshot);
  final List<CropDeclaration> declarations;
  final RecordsSnapshot? snapshot;
}

AsyncValue<_DeclarationSource> _declarationSource(
  WidgetRef ref,
  FarmerIdentity identity, {
  DeclarationScope? scope,
  String? viewerFarmerId,
}) {
  final ids = scope?.farmerIds;
  if (identity == FarmerIdentity.anonymous &&
      viewerFarmerId != null &&
      ids != null &&
      ids.length == 1 &&
      ids.first == viewerFarmerId) {
    // The farmer's own plantings: read from the same list their dashboard
    // counts from.
    return ref
        .watch(declarationsProvider)
        .whenData((d) => _DeclarationSource(d, null));
  }
  if (identity == FarmerIdentity.anonymous) {
    // A farmer's view needs no other farmer's account.
    return ref
        .watch(allDeclarationsProvider)
        .whenData((d) => _DeclarationSource(d, null));
  }
  return ref
      .watch(recordsSnapshotProvider)
      .whenData((s) => _DeclarationSource(s.declarations, s));
}

/// Totals of a [DeclarationTally] with the rules it was counted by.
class DeclarationTallyCard extends StatelessWidget {
  const DeclarationTallyCard({
    super.key,
    required this.tally,
    required this.counted,
    required this.notCounted,
    this.title = 'What this figure counts',
    this.extra = const [],
  });

  final DeclarationTally tally;
  final List<String> counted;
  final List<String> notCounted;
  final String title;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    final n = tally.farmerCount;
    final m = tally.declarationCount;
    return SectionCard(
      title: title,
      icon: Icons.fact_check_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MetricGrid(
            columns: 3,
            minTileWidth: 96,
            children: [
              MetricTile(
                key: const ValueKey('breakdown-farmers'),
                label: 'Farmers (distinct)',
                value: '$n',
                color: AppColors.primary,
              ),
              MetricTile(
                key: const ValueKey('breakdown-declarations'),
                label: 'Declarations',
                value: '$m',
                color: AppColors.secondary,
                caption:
                    '${tally.farmCount} farm${tally.farmCount == 1 ? '' : 's'}',
              ),
              MetricTile(
                key: const ValueKey('breakdown-yield'),
                label: 'Expected yield',
                value: Fmt.weightKg(tally.expectedYieldKg),
                color: AppColors.info,
                caption: '${Fmt.area(tally.areaHa)} planted',
              ),
            ],
          ),
          const SizedBox(height: 10),
          RulesText(counted: counted, notCounted: notCounted),
          ...extra,
        ],
      ),
    );
  }
}

/// Projected revenue of a tally: only plantings with a projected price on
/// record are priced; the others are counted out by name, not guessed.
class _RevenueLine extends StatelessWidget {
  const _RevenueLine({required this.tally});
  final DeclarationTally tally;

  @override
  Widget build(BuildContext context) {
    final priced = [
      for (final d in tally.declarations)
        if (d.projectedRevenue != null) d,
    ];
    final unpriced = tally.declarationCount - priced.length;
    final total = priced.fold<double>(0, (s, d) => s + d.projectedRevenue!);
    return Text(
      priced.isEmpty
          ? 'Projected revenue: none of these plantings has a projected '
              'price on record, so no revenue is projected.'
          : 'Projected revenue: ${Fmt.peso(total)} — expected yield × '
              'projected price of ${priced.length} '
              'planting${priced.length == 1 ? '' : 's'}'
              '${unpriced == 0 ? '.' : '; $unpriced without a price on record '
                  '${unpriced == 1 ? 'is' : 'are'} not counted.'}',
      key: const ValueKey('breakdown-revenue'),
      style: Theme.of(
        context,
      ).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
    );
  }
}

/// "Counted: …" and "Not counted: …" as bullet lists.
class RulesText extends StatelessWidget {
  const RulesText({super.key, required this.counted, required this.notCounted});

  final List<String> counted;
  final List<String> notCounted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final head = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w800,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Counted', style: head),
        for (final c in counted) Text('• $c', style: style),
        const SizedBox(height: 6),
        Text('Not counted', style: head),
        if (notCounted.isEmpty)
          Text('• No other record on file matches.', style: style)
        else
          for (final c in notCounted) Text('• $c', style: style),
      ],
    );
  }
}

/// Declarations grouped under their farmer, with a total line that adds up
/// to the figures in the [DeclarationTallyCard] above it.
class DeclarationGroups extends StatelessWidget {
  const DeclarationGroups({
    super.key,
    required this.tally,
    required this.identity,
    this.snapshot,
    this.viewerFarmerId,
    this.onOpenFarmer,
    this.emptyMessage = 'Nothing on record.',
  });

  final DeclarationTally tally;
  final RecordsSnapshot? snapshot;
  final FarmerIdentity identity;
  final String? viewerFarmerId;
  final OpenFarmer? onOpenFarmer;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (tally.isEmpty) {
      return EmptyState(
        icon: Icons.grass,
        title: 'No declarations',
        message: emptyMessage,
      );
    }
    final names = _FarmerNames(
      order: tally.byFarmer.keys.toList(),
      snapshot: snapshot,
      identity: identity,
      viewerFarmerId: viewerFarmerId,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in tally.byFarmer.entries)
          _FarmerDeclarationsCard(
            key: ValueKey('breakdown-farmer-${entry.key}'),
            farmerId: entry.key,
            declarations: entry.value,
            names: names,
            snapshot: snapshot,
            identity: identity,
            onOpenFarmer: onOpenFarmer,
          ),
        _TotalLine(
          key: const ValueKey('breakdown-total'),
          label: 'Total: ${tally.farmerCount} '
              'farmer${tally.farmerCount == 1 ? '' : 's'}, '
              '${tally.declarationCount} '
              'declaration${tally.declarationCount == 1 ? '' : 's'}',
          value: _kg(tally.expectedYieldKg),
        ),
      ],
    );
  }
}

/// Resolves how each farmer is named under [FarmerIdentity].
class _FarmerNames {
  _FarmerNames({
    required List<String> order,
    required this.snapshot,
    required this.identity,
    required this.viewerFarmerId,
  }) : _number = {
          for (final id in order.where((id) => id != viewerFarmerId)) id: 0,
        } {
    var i = 0;
    for (final id in _number.keys) {
      _number[id] = ++i;
    }
  }

  final RecordsSnapshot? snapshot;
  final FarmerIdentity identity;
  final String? viewerFarmerId;
  final Map<String, int> _number;

  Profile? profile(String id) =>
      identity == FarmerIdentity.anonymous ? null : snapshot?.farmerById[id];

  String name(String id) {
    if (id == viewerFarmerId) return 'You';
    if (identity == FarmerIdentity.anonymous) return 'Farmer ${_number[id]}';
    return snapshot?.farmerById[id]?.fullName ??
        'Farmer account not found ($id)';
  }
}

class _FarmerDeclarationsCard extends StatelessWidget {
  const _FarmerDeclarationsCard({
    super.key,
    required this.farmerId,
    required this.declarations,
    required this.names,
    required this.snapshot,
    required this.identity,
    this.onOpenFarmer,
  });

  final String farmerId;
  final List<CropDeclaration> declarations;
  final _FarmerNames names;
  final RecordsSnapshot? snapshot;
  final FarmerIdentity identity;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = names.profile(farmerId);
    final missing = identity != FarmerIdentity.anonymous && profile == null;
    final kg = declarations.fold<double>(0, (s, d) => s + d.expectedYieldKg);
    final open = onOpenFarmer;
    final subtitle = <String>[
      if (identity == FarmerIdentity.registry && profile != null)
        '${farmerReferenceLine(profile)} • ${profile.verification.label}',
      if (profile != null)
        'Profile barangay: ${RecordKeys.barangay(profile.barangay)}',
      '${declarations.length} declaration${declarations.length == 1 ? '' : 's'}'
          ' • ${_kg(kg)} expected',
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            onTap: profile == null || open == null
                ? null
                : () => open(context, profile),
            leading: CircleAvatar(
              backgroundColor: (missing ? AppColors.danger : AppColors.primary)
                  .withValues(alpha: 0.12),
              child: Text(
                profile?.initials ??
                    (farmerId == names.viewerFarmerId ? 'Me' : '#'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: missing ? AppColors.danger : AppColors.primary,
                ),
              ),
            ),
            title: Text(
              names.name(farmerId),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: missing ? AppColors.danger : null,
              ),
            ),
            subtitle: Text(
              subtitle.join('\n'),
              style: theme.textTheme.labelSmall,
            ),
            isThreeLine: subtitle.length > 1,
            trailing: profile != null && open != null
                ? const Icon(Icons.chevron_right)
                : null,
          ),
          const Divider(height: 1),
          for (final d in declarations)
            _DeclarationRow(
              key: ValueKey('breakdown-decl-${d.id}'),
              declaration: d,
              snapshot: snapshot,
              identity: identity,
              isOwn: farmerId == names.viewerFarmerId,
            ),
        ],
      ),
    );
  }
}

class _DeclarationRow extends StatelessWidget {
  const _DeclarationRow({
    super.key,
    required this.declaration,
    required this.snapshot,
    required this.identity,
    this.isOwn = false,
  });

  final CropDeclaration declaration;
  final RecordsSnapshot? snapshot;
  final FarmerIdentity identity;

  /// The viewer's own planting: its price is theirs to see in any portal.
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = declaration;
    final s = snapshot;
    final farm = s?.farmById[d.farmId];
    final showPrice = identity != FarmerIdentity.anonymous || isOwn;
    final lines = <String>[
      '${_area(d.areaHa)} planted'
          '${d.variety.trim().isEmpty ? '' : ' • ${d.variety}'}',
      'Planted ${Fmt.date(d.plantingDate)} • expected harvest '
          '${Fmt.date(d.expectedHarvestDate)}',
      'Barangay on the declaration: ${RecordKeys.barangay(d.barangay)}',
      if (identity != FarmerIdentity.anonymous)
        farm == null
            ? 'Farm record not found (${d.farmId})'
            : 'Farm: Brgy. ${RecordKeys.barangay(farm.barangay)} • '
                '${Fmt.area(farm.totalAreaHa)} parcel',
      if (identity != FarmerIdentity.anonymous) _bagsakanLine(d, s),
      if (showPrice)
        d.projectedPricePerKg == null
            ? 'No projected price on record'
            : 'Projected price at declaration: '
                '${Fmt.peso(d.projectedPricePerKg!)}/kg → '
                '${Fmt.peso(d.projectedRevenue!)} projected revenue',
      if (identity == FarmerIdentity.registry)
        d.recordedBy == null
            ? 'Declared by the farmer'
            : 'Encoded by '
                '${s?.staffById[d.recordedBy]?.fullName ?? 'unknown account ${d.recordedBy}'}',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        d.cropName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusChip.declaration(d.status, dense: true),
                  ],
                ),
                const SizedBox(height: 2),
                for (final line in lines)
                  Text(
                    line,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: line.contains('not found')
                          ? AppColors.danger
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _kg(d.expectedYieldKg),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  static String _bagsakanLine(CropDeclaration d, RecordsSnapshot? s) {
    final id = d.bagsakanId;
    if (id == null) return 'No bagsakan named on the declaration';
    final b = s?.bagsakanById[id];
    return b == null
        ? 'Bagsakan $id is not registered'
        : 'Bagsakan named: ${b.name}';
  }
}

// ── Market saturation ────────────────────────────────────────────────────────

/// One crop's municipal Saturation Index: the declarations its supply is
/// summed from and the cooperative demand records its demand is summed from.
class SaturationBreakdownScreen extends ConsumerWidget {
  const SaturationBreakdownScreen({
    super.key,
    required this.cropId,
    this.identity = FarmerIdentity.registry,
    this.viewerFarmerId,
    this.onOpenFarmer,
  });

  final String cropId;
  final FarmerIdentity identity;
  final String? viewerFarmerId;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final resultAsync = ref.watch(saturationForCropProvider(cropId));
    final source = _declarationSource(ref, identity);
    final coops =
        ref.watch(allCooperativesProvider).valueOrNull ?? const <Cooperative>[];
    void retry() {
      invalidateRegistry(ref);
      ref.invalidate(allDemandSignalsProvider);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('${CropCatalog.nameFor(cropId)} supply vs. demand'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => retry(),
        child: AsyncValueView(
          value: resultAsync,
          onRetry: retry,
          data: (result) {
            if (result == null) {
              return ListView(
                children: const [
                  EmptyState(
                    icon: Icons.search_off,
                    title: 'Crop not found',
                    message: 'No declaration or demand record names this crop.',
                  ),
                ],
              );
            }
            return AsyncValueView(
              value: source,
              onRetry: retry,
              data: (src) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  const DataSourceNote(),
                  const SizedBox(height: 10),
                  _SaturationHeader(result: result),
                  const SizedBox(height: 12),
                  _DemandRecordsCard(result: result, cooperatives: coops),
                  const SizedBox(height: 12),
                  DeclarationTallyCard(
                    title: 'Expected supply: the declarations counted',
                    tally: result.supply,
                    counted: result.scope.describe(),
                    notCounted:
                        result.scope.excluded(src.declarations).describe(),
                  ),
                  const SizedBox(height: 12),
                  DeclarationGroups(
                    tally: result.supply,
                    snapshot: src.snapshot,
                    identity: identity,
                    viewerFarmerId: viewerFarmerId,
                    onOpenFarmer: onOpenFarmer,
                    emptyMessage: 'No standing ${result.cropName} planting is '
                        'expected to harvest between '
                        '${Fmt.date(result.window.start)} and '
                        '${Fmt.date(result.window.end)}.',
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SaturationHeader extends StatelessWidget {
  const _SaturationHeader({required this.result});
  final SaturationResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = result;
    final level = r.level;
    return SectionCard(
      title: 'Saturation index',
      subtitle: 'Next ${r.window.days} days: ${Fmt.date(r.window.start)} – '
          '${Fmt.date(r.window.end)}',
      icon: Icons.balance,
      trailing: level == null
          ? const NotRatedChip()
          : StatusChip.saturation(level, dense: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MetricGrid(
            columns: 3,
            minTileWidth: 96,
            children: [
              MetricTile(
                label: 'Expected supply',
                value: Fmt.weightTons(r.expectedSupplyTons),
                color: AppColors.primary,
                caption:
                    '${r.farmerCount} farmer${r.farmerCount == 1 ? '' : 's'}'
                    ' • ${r.contributingDeclarations} decl.',
              ),
              MetricTile(
                label: 'Recorded demand',
                value: r.demand.isRecorded
                    ? Fmt.weightTons(r.demandTons)
                    : 'Not recorded',
                color: AppColors.info,
                caption: r.demand.source == DemandSource.bagsakan
                    ? r.demand.provenance
                    : '${r.demand.shares.length} demand '
                        'record${r.demand.shares.length == 1 ? '' : 's'}',
              ),
              MetricTile(
                label: 'Supply ÷ demand',
                value: r.index == null
                    ? 'Not rated'
                    : '${(r.index! * 100).round()}%',
                color: level == null
                    ? theme.colorScheme.outline
                    : supplyLevelColor(level),
                caption: r.surplusTons == null
                    ? 'no demand to compare'
                    : r.surplusTons! > 0
                        ? '${Fmt.weightTons(r.surplusTons!)} over'
                        : 'within demand',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            r.isRated
                ? 'Index = expected supply ÷ recorded demand. Below '
                    '${(SaturationEngine.lowCeiling * 100).round()}% is low '
                    'risk, above ${(SaturationEngine.highFloor * 100).round()}% '
                    'is high risk.'
                : 'No cooperative has recorded demand for ${r.cropName} in '
                    'this period, so supply cannot be rated. No estimate is '
                    'used in its place.',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DemandRecordsCard extends StatelessWidget {
  const _DemandRecordsCard({required this.result, required this.cooperatives});
  final SaturationResult result;
  final List<Cooperative> cooperatives;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shares = result.demand.shares;
    final coopName = {for (final c in cooperatives) c.id: c.name};
    final w = result.window;
    return SectionCard(
      title: 'Recorded demand: the records counted',
      subtitle: 'Cooperative commitments whose period overlaps the window',
      icon: Icons.inventory_2_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RulesText(
            counted: [
              'Demand records (demand_signals) for ${result.cropName} whose '
                  'period overlaps ${Fmt.date(w.start)} – ${Fmt.date(w.end)}',
              'Each is pro-rated: committed tons × days inside the window ÷ '
                  'days in its period (both ends counted)',
            ],
            notCounted: const [
              'Demand records for other crops or periods outside the window',
              'Planning baselines and catalog figures — they are not records',
            ],
          ),
          const SizedBox(height: 8),
          if (shares.isEmpty && result.demand.source == DemandSource.bagsakan)
            Text(
              'No cooperative declared demand for ${result.cropName} in this '
              'period, so the demand each bagsakan recorded is counted: '
              '${Fmt.weightTons(result.demandTons)} from '
              '${result.demand.contributorCount} '
              'bagsakan${result.demand.contributorCount == 1 ? '' : 's'} '
              '(each hub records per 90 days, scaled to the ${w.days}-day '
              'window).',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            )
          else if (shares.isEmpty)
            Text(
              'No demand is on record for ${result.cropName} in this period.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            )
          else ...[
            for (final s in shares)
              Padding(
                key: ValueKey('breakdown-demand-${s.signal.id}'),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            coopName[s.signal.cooperativeId] ??
                                'Cooperative account not found '
                                    '(${s.signal.cooperativeId})',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${s.signal.buyerName ?? 'Buyer not named'} • '
                            '${s.signal.buyerType.label}',
                            style: theme.textTheme.labelSmall,
                          ),
                          Text(
                            '${Fmt.weightTons(s.signal.demandTons)} over '
                            '${Fmt.date(s.signal.periodStart)} – '
                            '${Fmt.date(s.signal.periodEnd)} '
                            '(${s.signal.durationDays} days); '
                            '${s.overlapDays} of those days are in the window',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      Fmt.weightTons(s.countedTons),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
            _TotalLine(
              label: 'Recorded demand from ${result.demand.contributorCount} '
                  'cooperative${result.demand.contributorCount == 1 ? '' : 's'}',
              value: Fmt.weightTons(result.demandTons),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Not rated" — shown wherever a risk level would be, when there is no
/// recorded demand to rate supply against.
class NotRatedChip extends StatelessWidget {
  const NotRatedChip({super.key});

  @override
  Widget build(BuildContext context) => StatusChip(
        label: 'Not rated',
        color: Theme.of(context).colorScheme.outline,
        dense: true,
      );
}

/// Which crops a [SaturationListScreen] lists.
enum SaturationListKind {
  highRisk(
    'High-risk crops',
    'Crops whose expected supply in the window is above '
        '115% of the demand cooperatives recorded.',
  ),
  surplus(
    'Projected surplus',
    'Crops whose expected supply in the window exceeds recorded demand. '
        'Surplus = expected supply − recorded demand.',
  ),
  notRated(
    'Crops not rated',
    'Crops with no demand on record for the window. Their supply cannot be '
        'rated, and any surplus in them is unknown.',
  );

  const SaturationListKind(this.title, this.rule);
  final String title;
  final String rule;

  bool includes(SaturationResult r) => switch (this) {
        SaturationListKind.highRisk => r.level == SaturationLevel.high,
        SaturationListKind.surplus => (r.surplusTons ?? 0) > 0,
        SaturationListKind.notRated => !r.isRated,
      };
}

/// The crops behind a count such as "2 high-risk crops" or a total such as
/// "Projected surplus 3.2 t"; each opens its [SaturationBreakdownScreen].
class SaturationListScreen extends ConsumerWidget {
  const SaturationListScreen({
    super.key,
    required this.kind,
    this.identity = FarmerIdentity.registry,
    this.viewerFarmerId,
    this.onOpenFarmer,
  });

  final SaturationListKind kind;
  final FarmerIdentity identity;
  final String? viewerFarmerId;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(saturationProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(kind.title)),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(saturationProvider),
        child: AsyncValueView(
          value: async,
          onRetry: () => ref.invalidate(saturationProvider),
          data: (all) {
            final rows = all.where(kind.includes).toList();
            final surplus = rows.fold<double>(
              0,
              (s, r) => s + (r.surplusTons ?? 0),
            );
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 8),
                Text(kind.rule, style: theme.textTheme.bodySmall),
                if (all.isNotEmpty)
                  Text(
                    'Window: ${Fmt.date(all.first.window.start)} – '
                    '${Fmt.date(all.first.window.end)}.',
                    style: theme.textTheme.bodySmall,
                  ),
                const SizedBox(height: 10),
                if (rows.isEmpty)
                  const EmptyState(
                    icon: Icons.check_circle_outline,
                    title: 'No crop matches',
                    message: 'Nothing on record meets this rule right now.',
                  )
                else ...[
                  for (final r in rows)
                    SaturationResultTile(
                      key: ValueKey('saturation-row-${r.cropId}'),
                      result: r,
                      onTap: () => openSaturationBreakdown(
                        context,
                        cropId: r.cropId,
                        identity: identity,
                        viewerFarmerId: viewerFarmerId,
                        onOpenFarmer: onOpenFarmer,
                      ),
                    ),
                  _TotalLine(
                    label: '${rows.length} crop${rows.length == 1 ? '' : 's'}',
                    value: kind == SaturationListKind.notRated
                        ? Fmt.weightTons(
                            rows.fold<double>(
                              0,
                              (s, r) => s + r.expectedSupplyTons,
                            ),
                          )
                        : '${Fmt.weightTons(surplus)} over demand',
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One crop's supply, recorded demand, ratio and level — or "not rated".
class SaturationResultTile extends StatelessWidget {
  const SaturationResultTile({super.key, required this.result, this.onTap});
  final SaturationResult result;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = result;
    final level = r.level;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        title: Text(
          r.cropName,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          [
            r.isRated
                ? '${Fmt.weightTons(r.expectedSupplyTons)} expected / '
                    '${Fmt.weightTons(r.demandTons)} recorded demand '
                    '(${(r.index! * 100).round()}%)'
                : '${Fmt.weightTons(r.expectedSupplyTons)} expected • '
                    'no demand on record',
            '${r.farmerCount} farmer${r.farmerCount == 1 ? '' : 's'} • '
                '${r.contributingDeclarations} '
                'declaration${r.contributingDeclarations == 1 ? '' : 's'}'
                '${(r.surplusTons ?? 0) > 0 ? ' • ${Fmt.weightTons(r.surplusTons!)} over' : ''}',
          ].join('\n'),
          style: theme.textTheme.labelSmall,
        ),
        isThreeLine: true,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            level == null
                ? const NotRatedChip()
                : StatusChip.saturation(level, dense: true),
            if (onTap != null) const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

// ── Bagsakan supply (farmer portal) ──────────────────────────────────────────

/// The plantings counted in one crop's expected supply at one bagsakan, with
/// farmers anonymised — the farmer portal's view of "N farmers harvesting".
/// Staff portals use `BagsakanSupplyDetailScreen`, which names them.
class BagsakanCropBreakdownScreen extends ConsumerWidget {
  const BagsakanCropBreakdownScreen({
    super.key,
    required this.bagsakanId,
    required this.cropId,
    this.viewerFarmerId,
  });

  final String bagsakanId;
  final String cropId;
  final String? viewerFarmerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(bagsakanSaturationProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text('${CropCatalog.nameFor(cropId)} at the bagsakan'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: async,
          onRetry: () => invalidateRegistry(ref),
          data: (summaries) {
            BagsakanSaturationSummary? summary;
            for (final s in summaries) {
              if (s.bagsakan.id == bagsakanId) summary = s;
            }
            final cell = summary?.forCrop(cropId);
            if (summary == null || cell == null) {
              return ListView(
                children: const [
                  EmptyState(
                    icon: Icons.storefront_outlined,
                    title: 'Not found',
                    message: 'This bagsakan or crop is no longer on record. '
                        'Pull to refresh.',
                  ),
                ],
              );
            }
            final w = summary.window;
            final tally = DeclarationTally([
              for (final c in cell.contributions) c.declaration,
            ]);
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                DeclarationTallyCard(
                  title: '${summary.bagsakan.name}: expected supply',
                  tally: tally,
                  counted: [
                    'Status: ${DeclarationStatus.active.label}',
                    'Crop: ${cell.cropName}',
                    'Expected harvest ${Fmt.date(w.start)} – ${Fmt.date(w.end)}',
                    'Counted at this bagsakan: the one named on the '
                        'declaration; if none, where the farmer last '
                        'delivered, the one the technician recorded, or the '
                        'one on their latest declaration',
                  ],
                  notCounted: [
                    if (cell.outsideWindow.isNotEmpty)
                      '${cell.outsideWindow.length} planting'
                          '${cell.outsideWindow.length == 1 ? '' : 's'} bound '
                          'here but expected to harvest outside the window',
                    'Harvested and cancelled declarations',
                  ],
                  extra: [
                    const SizedBox(height: 8),
                    Text(
                      cell.demandRecorded
                          ? 'Recorded demand here: '
                              '${Fmt.weightTons(cell.demandTons)} for these '
                              '${w.days} days.'
                          : 'No demand is recorded at this bagsakan for '
                              '${cell.cropName}, so this supply is not rated.',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DeclarationGroups(
                  tally: tally,
                  identity: FarmerIdentity.anonymous,
                  viewerFarmerId: viewerFarmerId,
                  emptyMessage: 'No standing ${cell.cropName} planting is '
                      'expected to be delivered here in this window.',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ── Farmers ──────────────────────────────────────────────────────────────────

/// The farmer accounts a [FarmerScope] counts.
class FarmerBreakdownScreen extends ConsumerWidget {
  const FarmerBreakdownScreen({
    super.key,
    required this.title,
    required this.scope,
    this.identity = FarmerIdentity.registry,
    this.onOpenFarmer,
  });

  final String title;
  final FarmerScope scope;
  final FarmerIdentity identity;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recordsSnapshotProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: async,
          onRetry: () => invalidateRegistry(ref),
          data: (snap) {
            final farmers = scope.select(snap.farmers, farms: snap.farms);
            final farmsByOwner = <String, List<Farm>>{};
            for (final f in snap.farms) {
              farmsByOwner.putIfAbsent(f.ownerId, () => []).add(f);
            }
            final standing = const DeclarationScope.standing().tally(
              snap.declarations,
            );
            final open = onOpenFarmer;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                SectionCard(
                  title: 'What this figure counts',
                  icon: Icons.fact_check_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MetricTile(
                        key: const ValueKey('breakdown-farmer-total'),
                        label: 'Farmer accounts',
                        value: '${farmers.length}',
                        color: AppColors.primary,
                      ),
                      const SizedBox(height: 10),
                      RulesText(
                        counted: scope.describe(),
                        notCounted: [
                          '${snap.farmers.length - farmers.length} other '
                              'farmer account'
                              '${snap.farmers.length - farmers.length == 1 ? '' : 's'} '
                              'on record',
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (farmers.isEmpty)
                  const EmptyState(
                    icon: Icons.groups_outlined,
                    title: 'No farmers',
                    message: 'No farmer account on record matches these rules.',
                  )
                else
                  for (final f in farmers)
                    Card(
                      key: ValueKey('breakdown-farmer-row-${f.id}'),
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        onTap: open == null ? null : () => open(context, f),
                        leading: CircleAvatar(
                          backgroundColor: AppColors.primary.withValues(
                            alpha: 0.12,
                          ),
                          child: Text(
                            f.initials,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                        title: Text(
                          f.fullName,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          [
                            if (identity == FarmerIdentity.registry)
                              '${farmerReferenceLine(f)} • '
                                  '${f.verification.label}',
                            'Brgy. ${RecordKeys.barangay(f.barangay)}',
                            _farmsLine(farmsByOwner[f.id] ?? const []),
                            '${standing.byFarmer[f.id]?.length ?? 0} standing '
                                'declaration'
                                '${(standing.byFarmer[f.id]?.length ?? 0) == 1 ? '' : 's'}',
                          ].join('\n'),
                          style: theme.textTheme.labelSmall,
                        ),
                        isThreeLine: true,
                        trailing: open == null
                            ? null
                            : const Icon(Icons.chevron_right),
                      ),
                    ),
                if (farmers.isNotEmpty)
                  _TotalLine(
                    key: const ValueKey('breakdown-total'),
                    label: 'Total',
                    value: '${farmers.length} farmer'
                        '${farmers.length == 1 ? '' : 's'}',
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static String _farmsLine(List<Farm> farms) => farms.isEmpty
      ? 'No farm on record'
      : '${farms.length} farm${farms.length == 1 ? '' : 's'} • '
          '${Fmt.area(farms.fold<double>(0, (s, f) => s + f.totalAreaHa))}';
}

// ── Farms ────────────────────────────────────────────────────────────────────

/// The farm parcels a [FarmScope] counts.
class FarmBreakdownScreen extends ConsumerWidget {
  const FarmBreakdownScreen({
    super.key,
    required this.title,
    required this.scope,
    this.onOpenFarmer,
  });

  final String title;
  final FarmScope scope;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recordsSnapshotProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: async,
          onRetry: () => invalidateRegistry(ref),
          data: (snap) {
            final farms = scope.select(snap.farms);
            final area = farms.fold<double>(0, (s, f) => s + f.totalAreaHa);
            final standing = const DeclarationScope.standing().tally(
              snap.declarations,
            );
            final standingByFarm = <String, List<CropDeclaration>>{};
            for (final d in standing.declarations) {
              standingByFarm.putIfAbsent(d.farmId, () => []).add(d);
            }
            final open = onOpenFarmer;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                SectionCard(
                  title: 'What this figure counts',
                  icon: Icons.fact_check_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MetricGrid(
                        columns: 2,
                        minTileWidth: 120,
                        children: [
                          MetricTile(
                            key: const ValueKey('breakdown-farm-total'),
                            label: 'Farms',
                            value: '${farms.length}',
                            color: AppColors.secondary,
                          ),
                          MetricTile(
                            label: 'Total farm area',
                            value: Fmt.area(area),
                            color: AppColors.secondary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      RulesText(
                        counted: scope.describe(),
                        notCounted: [
                          '${snap.farms.length - farms.length} other farm'
                              '${snap.farms.length - farms.length == 1 ? '' : 's'} '
                              'on record',
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (farms.isEmpty)
                  const EmptyState(
                    icon: Icons.landscape_outlined,
                    title: 'No farms',
                    message: 'No farm on record matches these rules.',
                  )
                else
                  for (final f in farms)
                    Card(
                      key: ValueKey('breakdown-farm-${f.id}'),
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        onTap: snap.farmerById[f.ownerId] == null ||
                                open == null
                            ? null
                            : () => open(context, snap.farmerById[f.ownerId]!),
                        title: Text(
                          '${Fmt.area(f.totalAreaHa)} • Brgy. '
                          '${RecordKeys.barangay(f.barangay)}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          [
                            snap.farmerById[f.ownerId]?.fullName ??
                                'Owner account not found (${f.ownerId})',
                            'Soil: ${f.soilType ?? 'not recorded'}',
                            _standingLine(standingByFarm[f.id] ?? const []),
                          ].join('\n'),
                          style: theme.textTheme.labelSmall,
                        ),
                        isThreeLine: true,
                      ),
                    ),
                if (farms.isNotEmpty)
                  _TotalLine(
                    key: const ValueKey('breakdown-total'),
                    label:
                        '${farms.length} farm${farms.length == 1 ? '' : 's'}',
                    value: Fmt.area(area),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  static String _standingLine(List<CropDeclaration> d) => d.isEmpty
      ? 'No standing planting'
      : '${d.length} standing planting${d.length == 1 ? '' : 's'} • '
          '${Fmt.area(d.fold<double>(0, (s, x) => s + x.areaHa))}';
}

// ── Harvest reports ──────────────────────────────────────────────────────────

/// The post-harvest reports a [HarvestReportScope] counts.
class HarvestReportBreakdownScreen extends ConsumerWidget {
  const HarvestReportBreakdownScreen({
    super.key,
    required this.title,
    required this.scope,
    this.onOpenFarmer,
  });

  final String title;
  final HarvestReportScope scope;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recordsSnapshotProvider);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: async,
          onRetry: () => invalidateRegistry(ref),
          data: (snap) {
            final reports = scope.select(snap.reports);
            final kg = reports.fold<double>(0, (s, r) => s + r.actualYieldKg);
            final open = onOpenFarmer;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                SectionCard(
                  title: 'What this figure counts',
                  icon: Icons.fact_check_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MetricGrid(
                        columns: 2,
                        minTileWidth: 120,
                        children: [
                          MetricTile(
                            key: const ValueKey('breakdown-report-total'),
                            label: 'Harvest reports',
                            value: '${reports.length}',
                            color: AppColors.tertiary,
                          ),
                          MetricTile(
                            label: 'Harvested',
                            value: Fmt.weightKg(kg),
                            color: AppColors.tertiary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      RulesText(
                        counted: scope.describe(),
                        notCounted: [
                          '${snap.reports.length - reports.length} other '
                              'report'
                              '${snap.reports.length - reports.length == 1 ? '' : 's'} '
                              'on record',
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (reports.isEmpty)
                  const EmptyState(
                    icon: Icons.local_shipping_outlined,
                    title: 'No harvest reports',
                    message: 'No harvest report on record matches these rules.',
                  )
                else
                  for (final r in reports)
                    _ReportRow(
                      key: ValueKey('breakdown-report-${r.id}'),
                      report: r,
                      snapshot: snap,
                      onOpenFarmer: open,
                    ),
                if (reports.isNotEmpty)
                  _TotalLine(
                    key: const ValueKey('breakdown-total'),
                    label: '${reports.length} '
                        'report${reports.length == 1 ? '' : 's'}',
                    value: _kg(kg),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ReportRow extends StatelessWidget {
  const _ReportRow({
    super.key,
    required this.report,
    required this.snapshot,
    this.onOpenFarmer,
  });

  final ProductionReport report;
  final RecordsSnapshot snapshot;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = report;
    final farmer = snapshot.farmerById[r.farmerId];
    final decl = snapshot.declarationById[r.declarationId];
    final bagsakan =
        r.bagsakanId == null ? null : snapshot.bagsakanById[r.bagsakanId];
    final open = onOpenFarmer;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap:
            farmer == null || open == null ? null : () => open(context, farmer),
        title: Text(
          farmer?.fullName ?? 'Farmer account not found (${r.farmerId})',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          [
            decl == null
                ? 'Planting record not found (${r.declarationId})'
                : '${decl.cropName} • from ${_area(decl.areaHa)}',
            'Harvested ${Fmt.date(r.harvestedOn)} • '
                '${Fmt.peso(r.actualPricePerKg)}/kg',
            'Sold to: ${r.soldToChannel.label}'
                '${bagsakan != null ? ' (${bagsakan.name})' : r.bagsakanId != null ? ' (bagsakan ${r.bagsakanId} not registered)' : ''}'
                '${r.buyerName != null && bagsakan == null ? ' • ${r.buyerName}' : ''}',
            r.recordedBy == null
                ? 'Reported by the farmer'
                : 'Encoded by '
                    '${snapshot.staffById[r.recordedBy]?.fullName ?? 'unknown account ${r.recordedBy}'}',
          ].join('\n'),
          style: theme.textTheme.labelSmall,
        ),
        isThreeLine: true,
        trailing: Text(
          _kg(r.actualYieldKg),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
    );
  }
}

// ── Shared ───────────────────────────────────────────────────────────────────

class _TotalLine extends StatelessWidget {
  const _TotalLine({super.key, required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w800,
    );
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerColor, width: 2)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

String _area(double ha) =>
    '${Fmt.area(ha)} (${Fmt.integer((ha * 10000).round())} m²)';

String _kg(double kg) => '${Fmt.integer(kg.round())} kg';
