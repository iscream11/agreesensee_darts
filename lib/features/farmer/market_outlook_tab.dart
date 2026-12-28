import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/bagsakan.dart';
import '../../models/enums.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/record_breakdown.dart';

/// Advisory → Market Outlook.
///
/// Two views of supply against demand, both computed live from the records in
/// the system — active crop declarations, recorded harvest deliveries, the
/// bagsakan demand technicians recorded, and cooperative/municipal demand:
///
/// 1. **Your expected bagsakan** — the trading post this farmer is expected to
///    deliver to, and every crop's projected supply vs. that bagsakan's demand.
/// 2. **Oversupply watch** — the same question municipality-wide, every crop.
///
/// Nothing is shown that the records do not support: a farmer with no
/// delivery, interview or declaration naming a bagsakan is told so, rather than
/// being assigned one.
class MarketOutlookTab extends ConsumerWidget {
  const MarketOutlookTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(allDeclarationsProvider);
        ref.invalidate(allProductionReportsProvider);
        ref.invalidate(bagsakansProvider);
        ref.invalidate(allDemandSignalsProvider);
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _ExpectedBagsakanSection(),
          SizedBox(height: 16),
          _OversupplyWatchSection(),
        ],
      ),
    );
  }
}

// ── 1. Expected bagsakan ─────────────────────────────────────────────────────

class _ExpectedBagsakanSection extends ConsumerStatefulWidget {
  const _ExpectedBagsakanSection();

  @override
  ConsumerState<_ExpectedBagsakanSection> createState() =>
      _ExpectedBagsakanSectionState();
}

class _ExpectedBagsakanSectionState
    extends ConsumerState<_ExpectedBagsakanSection> {
  /// A bagsakan the farmer chose to look at instead of their expected one.
  String? _viewingId;

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(farmerContextProvider);
    if (profile == null) return const SizedBox.shrink();
    final infoAsync = ref.watch(expectedBagsakanInfoForFarmerProvider(profile.id));
    final summariesAsync = ref.watch(bagsakanSaturationProvider);

    return AsyncValueView(
      value: summariesAsync,
      onRetry: () => ref.invalidate(bagsakanSaturationProvider),
      data: (summaries) {
        if (summaries.isEmpty) {
          return const SectionCard(
            title: 'Your Expected Bagsakan',
            icon: Icons.storefront,
            child: Text('No bagsakan (trading post) has been registered yet. '
                'Your technician registers them from farmer interviews.'),
          );
        }
        final info = infoAsync.valueOrNull;
        final shownId = _viewingId ?? info?.bagsakanId;
        BagsakanSaturationSummary? summary;
        for (final s in summaries) {
          if (s.bagsakan.id == shownId) summary = s;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BagsakanPicker(
              bagsakans: [for (final s in summaries) s.bagsakan],
              selectedId: shownId,
              expectedId: info?.bagsakanId,
              onSelected: (id) => setState(() => _viewingId = id),
            ),
            const SizedBox(height: 10),
            if (summary == null)
              _NoExpectedBagsakan(loading: infoAsync.isLoading)
            else
              _BagsakanOutlookCard(
                summary: summary,
                basis: summary.bagsakan.id == info?.bagsakanId ? info : null,
              ),
          ],
        );
      },
    );
  }
}

class _BagsakanPicker extends StatelessWidget {
  const _BagsakanPicker({
    required this.bagsakans,
    required this.selectedId,
    required this.expectedId,
    required this.onSelected,
  });

  final List<Bagsakan> bagsakans;
  final String? selectedId;
  final String? expectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final b in bagsakans)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: b.id == expectedId
                    ? const Icon(Icons.star, size: 16)
                    : null,
                label: Text(b.name),
                selected: b.id == selectedId,
                onSelected: (_) => onSelected(b.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _NoExpectedBagsakan extends StatelessWidget {
  const _NoExpectedBagsakan({required this.loading});
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return const SectionCard(
      title: 'Your Expected Bagsakan',
      icon: Icons.storefront,
      child: Text(
        'No drop-off point is on record for you yet. It is set from where you '
        'delivered your last harvest, your technician\'s interview, or the '
        'bagsakan named on your crop declaration. Choose a bagsakan above to '
        'see its outlook.',
      ),
    );
  }
}

class _BagsakanOutlookCard extends StatelessWidget {
  const _BagsakanOutlookCard({required this.summary, required this.basis});

  final BagsakanSaturationSummary summary;

  /// Why this is the farmer's expected bagsakan; null when they are browsing
  /// a different one.
  final ExpectedBagsakan? basis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = summary.window.days;
    final low = summary.lowSupplyCrops;
    final high = summary.oversuppliedCrops;
    final rows = [...summary.byCrop]
      ..sort((a, b) => b.index.compareTo(a.index));
    final unrecorded = summary.cropsWithoutDemand;

    return SectionCard(
      title: basis != null ? 'Your Expected Bagsakan' : 'Bagsakan Outlook',
      subtitle:
          '${summary.bagsakan.name} • Brgy. ${summary.bagsakan.barangay}',
      icon: Icons.storefront,
      trailing: summary.hasRecordedDemand
          ? StatusChip.saturation(summary.overallLevel, dense: true)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            basis != null
                ? '${basis!.basis.label}'
                    '${basis!.since != null ? ' (${Fmt.date(basis!.since)})' : ''}. '
                    'Next $days days, from crops declared to harvest in that '
                    'time:'
                : 'Next $days days, from crops declared to harvest in that '
                    'time:',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: MetricTile(
                  label: 'Expected supply',
                  value: Fmt.weightTons(summary.totalExpectedSupplyTons),
                  icon: Icons.agriculture,
                  color: AppColors.primary,
                  caption: 'from standing crops',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MetricTile(
                  label: 'Bagsakan demand',
                  value: summary.hasRecordedDemand
                      ? Fmt.weightTons(summary.totalDemandTons)
                      : 'Not recorded',
                  icon: Icons.inventory_2_outlined,
                  color: AppColors.info,
                  caption: '${Fmt.weightTons(summary.totalDeliveredTons)} delivered '
                      'in the last $days days',
                ),
              ),
            ],
          ),
          if (low.isNotEmpty) ...[
            const SizedBox(height: 10),
            _Line(
              icon: Icons.check_circle,
              color: AppColors.success,
              text: 'Room to plant: ${low.map((c) => '${c.cropName} '
                  '(${Fmt.weightTons(c.remainingDemandTons)} open)').join(', ')}',
            ),
          ],
          if (high.isNotEmpty) ...[
            const SizedBox(height: 6),
            _Line(
              icon: Icons.warning_amber_rounded,
              color: AppColors.riskHigh,
              text: 'Oversupply risk: ${high.map((c) => '${c.cropName} '
                  '(${Fmt.weightTons(c.surplusTons)} over)').join(', ')}',
            ),
          ],
          const Divider(height: 24),
          for (final c in rows)
            _CropSupplyRow(
              key: ValueKey('outlook-crop-${c.cropId}'),
              cell: c,
              bagsakanId: summary.bagsakan.id,
            ),
          if (unrecorded.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'No demand has been recorded at this bagsakan for '
                '${unrecorded.map((c) => c.cropName).join(', ')}, so their '
                'supply cannot be compared. Ask your technician to record it.',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _CropSupplyRow extends ConsumerWidget {
  const _CropSupplyRow({
    super.key,
    required this.cell,
    required this.bagsakanId,
  });
  final BagsakanCropSupply cell;
  final String bagsakanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final noDemand = !cell.demandRecorded;
    final color =
        noDemand ? theme.colorScheme.outline : _levelColor(cell.level);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BagsakanCropBreakdownScreen(
            bagsakanId: bagsakanId,
            cropId: cell.cropId,
            viewerFarmerId: ref.read(farmerContextProvider)?.id,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    cell.cropName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  noDemand
                      ? '${Fmt.weightTons(cell.expectedSupplyTons)} / demand not recorded'
                      : '${Fmt.weightTons(cell.expectedSupplyTons)} / '
                          '${Fmt.weightTons(cell.demandTons)}',
                  style: theme.textTheme.labelMedium,
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  child: Text(
                    noDemand ? '—' : '${(cell.index * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            RatioBar(
              value: noDemand ? 0 : (cell.index / 2).clamp(0.0, 1.0),
              color: color,
              height: 6,
            ),
            if (cell.farmerCount > 0 || cell.deliveredSupplyTons > 0)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  [
                    if (cell.farmerCount > 0)
                      '${cell.farmerCount} farmer${cell.farmerCount == 1 ? '' : 's'} '
                          'harvesting',
                    if (cell.deliveredSupplyTons > 0)
                      '${Fmt.weightTons(cell.deliveredSupplyTons)} delivered last cycle',
                  ].join(' • '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── 2. Municipal oversupply watch ────────────────────────────────────────────

class _OversupplyWatchSection extends ConsumerWidget {
  const _OversupplyWatchSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saturation = ref.watch(saturationProvider);
    final theme = Theme.of(context);

    return AsyncValueView(
      value: saturation,
      onRetry: () => ref.invalidate(saturationProvider),
      data: (results) {
        if (results.isEmpty) return const SizedBox.shrink();
        // Sorted rated-first, highest index first (SaturationResult.byRisk).
        final worst = results.first;
        final days = worst.window.days;
        final high =
            results.where((r) => r.level == SaturationLevel.high).toList();
        final unrated = results.where((r) => !r.isRated).toList();
        final viewerId = ref.watch(farmerContextProvider)?.id;

        return SectionCard(
          title: 'Oversupply watch',
          subtitle: 'Whole municipality • next $days days • tap a crop for '
              'its records',
          icon: Icons.warning_amber,
          trailing: worst.level == null
              ? const NotRatedChip()
              : StatusChip.saturation(worst.level!, dense: true),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                [
                  if (high.isNotEmpty)
                    '${high.map((r) => r.cropName).join(', ')} '
                        '${high.length == 1 ? 'is' : 'are'} expected to exceed '
                        'recorded demand. Consider a crop with room in the '
                        'market.'
                  else if (unrated.length < results.length)
                    'No rated crop is oversupplied across Tubungan right now.',
                  if (unrated.isNotEmpty)
                    '${unrated.length} crop${unrated.length == 1 ? ' is' : 's are'} '
                        'not rated: no demand is on record for '
                        '${unrated.length == 1 ? 'it' : 'them'}.',
                ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              for (final r in results)
                _MunicipalRow(
                  key: ValueKey('outlook-municipal-${r.cropId}'),
                  result: r,
                  onTap: () => openSaturationBreakdown(
                    context,
                    cropId: r.cropId,
                    identity: FarmerIdentity.anonymous,
                    viewerFarmerId: viewerId,
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                'Supply = expected yield of standing (Growing) declarations '
                'harvesting in the next $days days. Index = supply ÷ demand '
                'recorded by cooperatives; above '
                '${(SaturationEngine.highFloor * 100).round()}% is high risk.',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MunicipalRow extends StatelessWidget {
  const _MunicipalRow({super.key, required this.result, required this.onTap});
  final SaturationResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = result;
    final index = r.index;
    final level = r.level;
    final color = level == null ? AppColors.notRated : _levelColor(level);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r.cropName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                // Shrinks onto a second line rather than pushing the row past
                // the edge of a narrow (320dp) phone.
                Flexible(
                  flex: 2,
                  child: Text(
                    r.isRated
                        ? '${Fmt.weightTons(r.expectedSupplyTons)} / '
                            '${Fmt.weightTons(r.demandTons)}'
                        : '${Fmt.weightTons(r.expectedSupplyTons)} / '
                            'demand not recorded',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  child: Text(
                    index == null ? '—' : '${(index * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontSize: 12,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
            const SizedBox(height: 4),
            RatioBar(
              value: index == null ? 0 : (index / 2).clamp(0.0, 1.0),
              color: color,
              height: 6,
            ),
            const SizedBox(height: 3),
            Text(
              '${r.farmerCount} farmer${r.farmerCount == 1 ? '' : 's'} • '
              '${r.contributingDeclarations} standing declaration'
              '${r.contributingDeclarations == 1 ? '' : 's'} • demand: '
              '${r.demand.provenance}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Shared ───────────────────────────────────────────────────────────────────

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
          ),
        ),
      ],
    );
  }
}

Color _levelColor(SaturationLevel level) => switch (level) {
      SaturationLevel.high => AppColors.riskHigh,
      SaturationLevel.moderate => AppColors.riskModerate,
      SaturationLevel.low => AppColors.riskLow,
    };
