import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/data_providers.dart';
import 'registry_widgets.dart';

/// Opens a portal's own view of a farmer: the MAO's read-only record, or the
/// technician's workspace for acting on the farmer's behalf.
typedef OpenFarmer = void Function(BuildContext context, Profile farmer);

Color supplyLevelColor(SaturationLevel level) => switch (level) {
      SaturationLevel.low => AppColors.success,
      SaturationLevel.moderate => AppColors.riskModerate,
      SaturationLevel.high => AppColors.riskHigh,
    };

/// "Ampalaya: 6.48 t / 4.5 t (10 farmers)" — one crop at one bagsakan.
String bagsakanCropLabel(BagsakanCropSupply c) =>
    '${c.cropName}: ${Fmt.weightTons(c.expectedSupplyTons)} / '
    '${Fmt.weightTons(c.demandTons)} '
    '(${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'})';

/// Pushes [BagsakanSupplyDetailScreen] for [bagsakanId], with [cropId]'s
/// breakdown opened first.
void openBagsakanSupply(
  BuildContext context, {
  required String bagsakanId,
  String? cropId,
  OpenFarmer? onOpenFarmer,
}) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => BagsakanSupplyDetailScreen(
      bagsakanId: bagsakanId,
      initialCropId: cropId,
      onOpenFarmer: onOpenFarmer,
    ),
  ));
}

// ── Advisory card (Technician dashboard + MAO overview) ──────────────────────

/// Which crops are safe to plant now without oversupplying the bagsakans.
///
/// The same widget, fed by the same [bagsakanSaturationProvider], on the
/// Technician dashboard and the MAO overview, so both portals show identical
/// figures. Every bagsakan and every crop opens [BagsakanSupplyDetailScreen],
/// which lists the plantings and harvests each figure is summed from.
class BagsakanSupplyAdvisoryCard extends ConsumerWidget {
  const BagsakanSupplyAdvisoryCard({
    super.key,
    required this.summaries,
    this.onOpenFarmer,
  });

  final List<BagsakanSaturationSummary> summaries;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (summaries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final w = summaries.first.window;
    final unrouted = ref.watch(unroutedSupplyProvider).valueOrNull ??
        const <CropDeclaration>[];

    return SectionCard(
      title: 'Bagsakan Supply vs. Demand Advisory',
      subtitle:
          'Which crops are safe to plant now without oversupplying the bagsakans',
      icon: Icons.insights,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in summaries)
            _BagsakanAdvisoryBlock(summary: s, onOpenFarmer: onOpenFarmer),
          if (unrouted.isNotEmpty)
            _UnroutedNote(declarations: unrouted, onOpenFarmer: onOpenFarmer),
          Text(
            'Expected supply = active plantings expected to harvest '
            '${Fmt.dateShort(w.start)} – ${Fmt.dateShort(w.end)}. Past '
            'deliveries = harvests recorded as sold to the bagsakan in the '
            '${w.days} days before. Tap a bagsakan or crop to see the farmers '
            'and records behind each figure.',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }
}

class _BagsakanAdvisoryBlock extends StatelessWidget {
  const _BagsakanAdvisoryBlock({required this.summary, this.onOpenFarmer});

  final BagsakanSaturationSummary summary;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summary;
    void open([String? cropId]) => openBagsakanSupply(
          context,
          bagsakanId: s.bagsakan.id,
          cropId: cropId,
          onOpenFarmer: onOpenFarmer,
        );
    final notRated =
        s.cropsWithoutDemand.where((c) => c.expectedSupplyTons > 0).toList();

    return Container(
      key: ValueKey('bagsakan-advisory-${s.bagsakan.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.storefront,
                        size: 18, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.bagsakan.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                    ),
                    // With no demand on record there is nothing to rate supply
                    // against, so no level is shown (an index of 0 would
                    // otherwise read as "Low" — safe to plant).
                    if (s.hasRecordedDemand)
                      StatusChip.saturation(s.overallLevel, dense: true),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  s.hasRecordedDemand
                      ? 'Expected supply of crops with recorded demand: '
                          '${Fmt.weightTons(s.comparableSupplyTons)} vs demand '
                          '${Fmt.weightTons(s.totalDemandTons)} • Recorded past '
                          'deliveries: ${Fmt.weightTons(s.totalDeliveredTons)}'
                      : 'No demand recorded at this bagsakan, so supply cannot '
                          'be rated. Expected supply: '
                          '${Fmt.weightTons(s.totalExpectedSupplyTons)} • '
                          'Recorded past deliveries: '
                          '${Fmt.weightTons(s.totalDeliveredTons)}',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                if (s.hasRecordedDemand && notRated.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Not rated (no demand recorded): '
                    '${notRated.map((c) => '${c.cropName} ${Fmt.weightTons(c.expectedSupplyTons)}').join(', ')}',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
                ],
                _CropChipGroup(
                  label: '✓ Okay magtanom subong (Low supply / Open demand):',
                  color: AppColors.success,
                  crops: s.lowSupplyCrops,
                  onTap: open,
                ),
                _CropChipGroup(
                  label: '≈ Near balance (Coordinate before planting more):',
                  color: AppColors.riskModerate,
                  crops: s.moderateCrops,
                  onTap: open,
                ),
                _CropChipGroup(
                  label: '⚠ Oversupply watch (Advise alternative crop):',
                  color: AppColors.riskHigh,
                  crops: s.oversuppliedCrops,
                  onTap: open,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.groups_outlined,
                        size: 15, color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${s.farmerCount} farmer${s.farmerCount == 1 ? '' : 's'} '
                        'expected to deliver • View farmers & records',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right,
                        size: 18, color: theme.colorScheme.primary),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CropChipGroup extends StatelessWidget {
  const _CropChipGroup({
    required this.label,
    required this.color,
    required this.crops,
    required this.onTap,
  });

  final String label;
  final Color color;
  final List<BagsakanCropSupply> crops;
  final void Function(String cropId) onTap;

  @override
  Widget build(BuildContext context) {
    if (crops.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final c in crops)
                ActionChip(
                  key: ValueKey('supply-chip-${c.bagsakanId}-${c.cropId}'),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: color.withValues(alpha: 0.10),
                  side: BorderSide(color: color.withValues(alpha: 0.3)),
                  onPressed: () => onTap(c.cropId),
                  label: Text(
                    bagsakanCropLabel(c),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Supply that exists but is counted at no bagsakan.
class _UnroutedNote extends StatelessWidget {
  const _UnroutedNote({required this.declarations, this.onOpenFarmer});

  final List<CropDeclaration> declarations;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kg = declarations.fold<double>(0, (s, d) => s + d.expectedYieldKg);
    final n = declarations.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        key: const ValueKey('unrouted-supply-note'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => _UnroutedSupplyScreen(onOpenFarmer: onOpenFarmer),
        )),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.help_outline, size: 16, color: AppColors.info),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$n planting${n == 1 ? '' : 's'} (${Fmt.weightKg(kg)}) '
                  'harvesting in this window ${n == 1 ? 'is' : 'are'} counted '
                  'at no bagsakan: no declaration, delivery or interview on '
                  'record says where ${n == 1 ? 'it goes' : 'they go'}.',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: AppColors.info),
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: AppColors.info),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Drill-down ────────────────────────────────────────────────────────────────

/// Every planting and harvest behind one bagsakan's supply figures.
///
/// Reads the same [bagsakanSaturationProvider] result as the advisory cards,
/// and lists the records each total is summed from — so the farmers, areas
/// and kilograms shown here always add up to the figure on the card.
class BagsakanSupplyDetailScreen extends ConsumerWidget {
  const BagsakanSupplyDetailScreen({
    super.key,
    required this.bagsakanId,
    this.initialCropId,
    this.onOpenFarmer,
  });

  final String bagsakanId;

  /// The crop to list first, opened.
  final String? initialCropId;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summariesAsync = ref.watch(bagsakanSaturationProvider);
    final people = _People(
      farmers: {
        for (final f in ref.watch(allFarmersProvider).valueOrNull ??
            const <Profile>[])
          f.id: f,
      },
      staff: {
        for (final s in ref.watch(allStaffProvider).valueOrNull ??
            const <Profile>[])
          s.id: s,
      },
    );
    BagsakanSaturationSummary? find(List<BagsakanSaturationSummary> all) {
      for (final s in all) {
        if (s.bagsakan.id == bagsakanId) return s;
      }
      return null;
    }

    final title = find(summariesAsync.valueOrNull ?? const [])?.bagsakan.name;

    return Scaffold(
      appBar: AppBar(title: Text(title ?? 'Bagsakan supply')),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: summariesAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (summaries) {
            final s = find(summaries);
            if (s == null) {
              return ListView(
                children: const [
                  EmptyState(
                    icon: Icons.storefront_outlined,
                    title: 'Bagsakan not found',
                    message: 'It is no longer registered. Pull to refresh.',
                  ),
                ],
              );
            }
            final crops = [...s.byCrop];
            final first = crops.indexWhere((c) => c.cropId == initialCropId);
            if (first > 0) crops.insert(0, crops.removeAt(first));

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                _SupplyHeader(summary: s),
                const SizedBox(height: 12),
                for (final c in crops)
                  _CropBreakdown(
                    key: ValueKey('crop-breakdown-${c.cropId}'),
                    cell: c,
                    window: s.window,
                    people: people,
                    onOpenFarmer: onOpenFarmer,
                    initiallyExpanded: c.cropId == initialCropId,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _People {
  const _People({required this.farmers, required this.staff});
  final Map<String, Profile> farmers;
  final Map<String, Profile> staff;

  String farmerName(String id) =>
      farmers[id]?.fullName ?? 'Unknown farmer account ($id)';

  String recorder(String? recordedBy, {required String byFarmer}) =>
      recordedBy == null
          ? byFarmer
          : 'Encoded by '
              '${staff[recordedBy]?.fullName ?? 'unknown account $recordedBy'}';
}

class _SupplyHeader extends StatelessWidget {
  const _SupplyHeader({required this.summary});
  final BagsakanSaturationSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summary;
    final b = s.bagsakan;
    final w = s.window;
    final plantings =
        s.byCrop.fold<int>(0, (n, c) => n + c.contributions.length);
    final unrated = s.totalExpectedSupplyTons - s.comparableSupplyTons;

    return SectionCard(
      title: 'Supply vs. demand',
      subtitle: 'Brgy. ${b.barangay}'
          '${b.contactPerson != null ? ' • ${b.contactPerson}' : ''}',
      icon: Icons.storefront,
      trailing: s.hasRecordedDemand
          ? StatusChip.saturation(s.overallLevel, dense: true)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MetricGrid(
            columns: 3,
            minTileWidth: 96,
            children: [
              MetricTile(
                label: 'Expected supply',
                value: Fmt.weightTons(s.hasRecordedDemand
                    ? s.comparableSupplyTons
                    : s.totalExpectedSupplyTons),
                icon: Icons.agriculture,
                color: AppColors.primary,
                caption: '${s.farmerCount} farmer${s.farmerCount == 1 ? '' : 's'}'
                    ' • $plantings planting${plantings == 1 ? '' : 's'}',
              ),
              MetricTile(
                label: 'Recorded demand',
                value: Fmt.weightTons(s.totalDemandTons),
                icon: Icons.inventory_2_outlined,
                color: AppColors.info,
                caption: 'for these ${w.days} days',
              ),
              MetricTile(
                label: 'Past deliveries',
                value: Fmt.weightTons(s.totalDeliveredTons),
                icon: Icons.local_shipping_outlined,
                color: AppColors.secondary,
                caption: '${s.recordedDeliveryCount} harvest '
                    'report${s.recordedDeliveryCount == 1 ? '' : 's'}',
              ),
            ],
          ),
          if (s.hasRecordedDemand && unrated > 1e-9) ...[
            const SizedBox(height: 8),
            Text(
              'Plus ${Fmt.weightTons(unrated)} of crops with no demand recorded '
              'here, which cannot be rated.',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.outline),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            'How these figures are counted',
            style: theme.textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '• Expected supply: each active planting expected to harvest '
            '${Fmt.date(w.start)} – ${Fmt.date(w.end)}, counted at the bagsakan '
            'named on its declaration, or — if none is named — where the farmer '
            'last delivered or the technician recorded they usually deliver.\n'
            '• Expected yield: what the declaration records (planted area × '
            'the crop dataset\'s yield per hectare when it was declared).\n'
            '• Past deliveries: harvests recorded as sold to this bagsakan '
            '${Fmt.date(s.pastCycleStart)} – '
            '${Fmt.date(w.start.subtract(const Duration(days: 1)))}.\n'
            '• Demand: what the technician recorded for this bagsakan per 90 '
            'days, scaled to this window.',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _CropBreakdown extends StatelessWidget {
  const _CropBreakdown({
    super.key,
    required this.cell,
    required this.window,
    required this.people,
    required this.initiallyExpanded,
    this.onOpenFarmer,
  });

  final BagsakanCropSupply cell;
  final SaturationWindow window;
  final _People people;
  final bool initiallyExpanded;
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = cell;
    final color =
        c.demandRecorded ? supplyLevelColor(c.level) : theme.colorScheme.outline;
    final plantings = c.contributions.length;
    final expectedKg =
        c.contributions.fold<double>(0, (s, x) => s + x.expectedYieldKg);
    final deliveredKg =
        c.deliveries.fold<double>(0, (s, d) => s + d.report.actualYieldKg);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: Row(
          children: [
            Expanded(
              child: Text(c.cropName,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            if (c.demandRecorded)
              StatusChip.saturation(c.level, dense: true)
            else
              Text('Not rated',
                  style: theme.textTheme.labelSmall?.copyWith(color: color)),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 2),
            Text(
              c.demandRecorded
                  ? '${Fmt.weightTons(c.expectedSupplyTons)} expected / '
                      '${Fmt.weightTons(c.demandTons)} demand '
                      '(${(c.index * 100).round()}%)'
                  : '${Fmt.weightTons(c.expectedSupplyTons)} expected • '
                      'demand not recorded',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w700),
            ),
            Text(
              '${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'} • '
              '$plantings planting${plantings == 1 ? '' : 's'}'
              '${c.deliveries.isNotEmpty ? ' • ${Fmt.weightTons(c.deliveredSupplyTons)} delivered last cycle' : ''}',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
        children: [
          _SectionLabel(
              'Expected harvests counted here ($plantings)'),
          if (plantings == 0)
            _Muted('No active ${c.cropName} planting is expected to harvest '
                'here between ${Fmt.dateShort(window.start)} and '
                '${Fmt.dateShort(window.end)}.')
          else ...[
            for (final x in c.contributions)
              _RecordRow(
                key: ValueKey('supply-row-${x.declaration.id}'),
                farmer: people.farmers[x.farmerId],
                farmerName: people.farmerName(x.farmerId),
                amountKg: x.expectedYieldKg,
                lines: [
                  '${_area(x.declaration.areaHa)} • harvest '
                      '${Fmt.date(x.declaration.expectedHarvestDate)} • '
                      'Brgy. ${x.declaration.barangay}',
                  _rsbsaLine(people.farmers[x.farmerId]),
                  'Counted here: ${x.routing.label}'
                      '${x.routingSince != null ? ' (${Fmt.date(x.routingSince)})' : ''}',
                  people.recorder(x.declaration.recordedBy,
                      byFarmer: 'Declared by the farmer'),
                ],
                onOpenFarmer: onOpenFarmer,
              ),
            _TotalRow(
              label: 'Total from ${c.farmerCount} '
                  'farmer${c.farmerCount == 1 ? '' : 's'}',
              kg: expectedKg,
            ),
          ],
          const SizedBox(height: 8),
          _SectionLabel(
              'Delivered in the ${window.days} days before (${c.deliveries.length})'),
          if (c.deliveries.isEmpty)
            _Muted('No ${c.cropName} harvest is recorded as sold here in that '
                'period.')
          else ...[
            for (final d in c.deliveries)
              _RecordRow(
                key: ValueKey('delivery-row-${d.report.id}'),
                farmer: people.farmers[d.report.farmerId],
                farmerName: people.farmerName(d.report.farmerId),
                amountKg: d.report.actualYieldKg,
                lines: [
                  'Harvested ${Fmt.date(d.report.harvestedOn)} • '
                      '${Fmt.peso(d.report.actualPricePerKg)}/kg • from '
                      '${_area(d.declaration.areaHa)}',
                  'Counted here: ${d.attribution.label}',
                  people.recorder(d.report.recordedBy,
                      byFarmer: 'Reported by the farmer'),
                ],
                onOpenFarmer: onOpenFarmer,
              ),
            _TotalRow(label: 'Total delivered', kg: deliveredKg),
          ],
          if (c.outsideWindow.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SectionLabel('Bound here but harvesting outside this window — '
                'not counted (${c.outsideWindow.length})'),
            for (final x in c.outsideWindow)
              _RecordRow(
                key: ValueKey('later-row-${x.declaration.id}'),
                farmer: people.farmers[x.farmerId],
                farmerName: people.farmerName(x.farmerId),
                amountKg: x.expectedYieldKg,
                muted: true,
                lines: [
                  '${_area(x.declaration.areaHa)} • harvest '
                      '${Fmt.date(x.declaration.expectedHarvestDate)}',
                  'Bound here: ${x.routing.label}',
                ],
                onOpenFarmer: onOpenFarmer,
              ),
          ],
        ],
      ),
    );
  }
}

String _area(double ha) =>
    '${Fmt.area(ha)} (${Fmt.integer((ha * 10000).round())} m²)';

String _rsbsaLine(Profile? farmer) {
  final number = farmer?.rsbsaNumber;
  return number == null || number.isEmpty
      ? 'RSBSA number not on record'
      : 'RSBSA ${Rsbsa.displayLabel(number)} • ${farmer!.verification.label}';
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Text(
        text,
        style: Theme.of(context)
            .textTheme
            .labelMedium
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text,
          style: theme.textTheme.labelSmall
              ?.copyWith(color: theme.colorScheme.outline)),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({required this.label, required this.kg});
  final String label;
  final double kg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: theme.textTheme.labelMedium
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          Text(
            '${Fmt.integer(kg.round())} kg'
            '${kg >= 1000 ? ' = ${Fmt.weightKg(kg)}' : ''}',
            style: theme.textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// One farmer's planting or harvest, with what makes it count here.
class _RecordRow extends StatelessWidget {
  const _RecordRow({
    super.key,
    required this.farmer,
    required this.farmerName,
    required this.amountKg,
    required this.lines,
    this.onOpenFarmer,
    this.muted = false,
  });

  final Profile? farmer;
  final String farmerName;
  final double amountKg;
  final List<String> lines;
  final OpenFarmer? onOpenFarmer;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = farmer;
    final open = onOpenFarmer;
    final tone = muted ? theme.colorScheme.outline : null;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: f == null || open == null ? null : () => open(context, f),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 15,
              backgroundColor: AppColors.primary.withValues(alpha: 0.12),
              child: Text(
                f?.initials ?? '?',
                style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    farmerName,
                    style: TextStyle(fontWeight: FontWeight.w700, color: tone),
                  ),
                  for (final line in lines)
                    Text(line,
                        style: theme.textTheme.labelSmall?.copyWith(
                            color: tone ?? theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${Fmt.integer(amountKg.round())} kg',
              style: TextStyle(fontWeight: FontWeight.w800, color: tone),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plantings harvesting in the window that no record places at a bagsakan.
class _UnroutedSupplyScreen extends ConsumerWidget {
  const _UnroutedSupplyScreen({this.onOpenFarmer});
  final OpenFarmer? onOpenFarmer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listAsync = ref.watch(unroutedSupplyProvider);
    final people = _People(
      farmers: {
        for (final f in ref.watch(allFarmersProvider).valueOrNull ??
            const <Profile>[])
          f.id: f,
      },
      staff: {
        for (final s in ref.watch(allStaffProvider).valueOrNull ??
            const <Profile>[])
          s.id: s,
      },
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Supply at no bagsakan')),
      body: AsyncValueView(
        value: listAsync,
        onRetry: () => ref.invalidate(unroutedSupplyProvider),
        data: (list) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Text(
              'These plantings harvest within the advisory window, but no '
              'declaration, recorded delivery or technician interview says '
              'which bagsakan they go to, so no bagsakan counts them. Record '
              'the farmer\'s bagsakan to include them.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (list.isEmpty)
              const EmptyState(
                icon: Icons.check_circle_outline,
                title: 'Every planting is placed',
                message: 'All supply in the window is counted at a bagsakan.',
              )
            else
              for (final d in list)
                _RecordRow(
                  farmer: people.farmers[d.farmerId],
                  farmerName: people.farmerName(d.farmerId),
                  amountKg: d.expectedYieldKg,
                  lines: [
                    '${d.cropName} • ${_area(d.areaHa)} • harvest '
                        '${Fmt.date(d.expectedHarvestDate)}',
                    'Brgy. ${d.barangay} • '
                        '${people.recorder(d.recordedBy, byFarmer: 'Declared by the farmer')}',
                  ],
                  onOpenFarmer: onOpenFarmer,
                ),
          ],
        ),
      ),
    );
  }
}
