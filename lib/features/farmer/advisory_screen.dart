import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/harvest_sync_engine.dart';
import '../../core/logic/recommendation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/record_breakdown.dart';
import 'market_outlook_tab.dart';
import 'suitability_screen.dart';

/// Farmer advisory: crop recommendations (single + intercropping) and harvest
/// synchronization alerts. Implements study Objective 1.
class AdvisoryScreen extends ConsumerWidget {
  const AdvisoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Advisory'),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Recommendations'),
              Tab(text: 'Market Outlook'),
              Tab(text: 'Land Suitability'),
              Tab(text: 'Harvest Sync'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _RecommendationsTab(),
            const MarketOutlookTab(),
            const SuitabilityScreen(),
            _HarvestSyncTab(),
          ],
        ),
      ),
    );
  }
}

class _RecommendationsTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recs = ref.watch(recommendationsProvider);
    final intercrops = ref.watch(intercropProvider);
    final season = Season.forMonth(DateTime.now().month);

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(allDeclarationsProvider),
      child: AsyncValueView(
        value: recs,
        onRetry: () => ref.invalidate(recommendationsProvider),
        data: (list) {
          final barangay = list
              .map((r) => r.suitability?.barangay)
              .firstWhere((b) => b != null, orElse: () => null);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.tips_and_updates,
                        color: AppColors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Ranked for the current ${season.label} using land suitability, '
                        'seasonal fit, market saturation, and projected profit.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SectionTitle('All crops, best first'),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'All ${list.length} crops tracked by AgriSense'
                  '${barangay != null ? ' for Brgy. $barangay' : ''}. '
                  'Yield and net income are what to expect on this land at '
                  'current prices.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              for (var i = 0; i < list.length; i++)
                _RecommendationCard(rec: list[i], rank: i + 1),
              const SizedBox(height: 8),
              _SectionTitle('Intercropping (mix-and-match)'),
              intercrops.maybeWhen(
                orElse: () => const SizedBox.shrink(),
                data: (pairs) {
                  if (pairs.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('No strong intercropping pairs right now.'),
                    );
                  }
                  return Column(
                      children: [for (final p in pairs) _IntercropCard(pair: p)]);
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          text,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
      );
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.rec, required this.rank});
  final CropRecommendation rec;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _ScoreBadge(score: rec.score),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('#$rank  ${rec.crop.name}',
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800)),
                      Text(
                          rec.isHighlyRecommended
                              ? '${rec.crop.category} • Recommended'
                              : rec.crop.category,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                _SaturationChip(rec: rec),
              ],
            ),
            const SizedBox(height: 12),
            _SignalBars(rec: rec),
            const SizedBox(height: 10),
            Text(rec.rationale,
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _Pill(
                    icon: Icons.payments,
                    label: rec.localNetPerHa >= 0
                        ? '≈ ${Fmt.pesoCompact(rec.localNetPerHa)}/ha net'
                        : '≈ ${Fmt.pesoCompact(-rec.localNetPerHa)}/ha loss'),
                _Pill(
                    icon: Icons.scale,
                    label:
                        '≈ ${(rec.expectedYieldPerHa / 1000).toStringAsFixed(1)} t/ha'),
                _Pill(
                  icon: Icons.sell_outlined,
                  label:
                      '₱${rec.baselinePricePerKg.toStringAsFixed(2)}/kg reference',
                ),
                _Pill(
                    icon: Icons.schedule,
                    label: '${rec.crop.growthDurationDays}-day cycle'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The crop's municipal saturation level — or "Not rated" when no demand is
/// on record — opening the plantings and demand records behind it.
class _SaturationChip extends ConsumerWidget {
  const _SaturationChip({required this.rec});
  final CropRecommendation rec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = rec.saturation.level;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => openSaturationBreakdown(
        context,
        cropId: rec.crop.id,
        identity: FarmerIdentity.anonymous,
        viewerFarmerId: ref.read(farmerContextProvider)?.id,
      ),
      child: level == null
          ? const NotRatedChip()
          : StatusChip.saturation(level, dense: true),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});
  final double score;
  @override
  Widget build(BuildContext context) {
    final color = score >= 0.7
        ? AppColors.success
        : score >= 0.5
            ? AppColors.riskModerate
            : AppColors.danger;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 2),
      ),
      alignment: Alignment.center,
      child: Text('${(score * 100).round()}',
          style: TextStyle(
              fontWeight: FontWeight.w800, fontSize: 18, color: color)),
    );
  }
}

class _SignalBars extends StatelessWidget {
  const _SignalBars({required this.rec});
  final CropRecommendation rec;
  @override
  Widget build(BuildContext context) {
    // A null score is a signal that could not be measured (no demand on
    // record): its bar stays empty and says so instead of showing a number.
    // [text] replaces the percentage when the figure shown is not the fill.
    Widget bar(String label, double? value, Color color, {String? text}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: 78,
                child: Text(label, style: const TextStyle(fontSize: 11)),
              ),
              Expanded(
                child: RatioBar(value: value ?? 0, color: color, height: 7),
              ),
              const SizedBox(width: 8),
              Text(
                text ??
                    (value == null ? 'Not rated' : '${(value * 100).round()}%'),
                style:
                    const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        );
    return Column(
      children: [
        bar('Suitability', rec.suitabilityScore, AppColors.primary),
        bar('Season', rec.seasonScore, AppColors.secondary),
        // The crop's actual saturation, supply ÷ recorded demand: the same
        // figure and colour as the rating chip, the picker and the hub cards.
        // (rec.saturationScore, its inverse, still feeds the overall score.)
        bar(
          'Saturation',
          rec.saturation.index?.clamp(0.0, 1.0).toDouble(),
          switch (rec.saturation.level) {
            SaturationLevel.high => AppColors.riskHigh,
            SaturationLevel.moderate => AppColors.riskModerate,
            SaturationLevel.low => AppColors.riskLow,
            null => AppColors.notRated,
          },
          text: rec.saturation.index == null
              ? null
              : '${(rec.saturation.index! * 100).round()}%',
        ),
        bar('Profitability', rec.profitabilityScore, AppColors.tertiary),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11)),
      ]),
    );
  }
}

class _IntercropCard extends StatelessWidget {
  const _IntercropCard({required this.pair});
  final IntercropRecommendation pair;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.grass, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${pair.primary.name} + ${pair.companion.name}',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                _ScoreBadge(score: pair.combinedScore),
              ],
            ),
            const SizedBox(height: 8),
            Text(pair.rationale,
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

// ── Harvest synchronization tab ──────────────────────────────────────────────

class _HarvestSyncTab extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peaks = ref.watch(harvestPeaksProvider);
    final suggestions = ref.watch(harvestSuggestionsProvider);
    final viewerId = ref.watch(farmerContextProvider)?.id;
    const threshold = AppConstants.harvestCongestionThreshold;

    void open(HarvestPeak p) => openDeclarationBreakdown(
          context,
          title: '${p.cropName} harvests, ${p.weekRangeLabel}',
          scope: p.scope,
          identity: FarmerIdentity.anonymous,
          viewerFarmerId: viewerId,
        );

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(allDeclarationsProvider),
      child: AsyncValueView(
        value: peaks,
        onRetry: () => ref.invalidate(harvestPeaksProvider),
        data: (peakList) {
          final congested = peakList.where((p) => p.isCongested).toList();
          final withHarvest = peakList.where((p) => !p.supply.isEmpty).toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SectionCard(
                title: 'Harvest synchronization',
                subtitle: 'Avoid simultaneous market dumping',
                icon: Icons.sync,
                child: Text(
                  congested.isEmpty
                      ? 'No upcoming week is congested: none has $threshold or '
                          'more farmers harvesting the same crop, and none '
                          'harvests more than the demand recorded for the week '
                          '(all barangays).'
                      : '${congested.length == 1 ? '1 upcoming week is' : '${congested.length} upcoming weeks are'} congested: '
                          '$threshold or more farmers harvesting the same crop, '
                          'or more due than the demand recorded for the week. '
                          'Staggering your planting can protect prices.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              const SizedBox(height: 12),
              AsyncValueView(
                value: suggestions,
                onRetry: () => ref.invalidate(harvestSuggestionsProvider),
                loading: const SizedBox.shrink(),
                data: (list) => Column(
                  children: [
                    for (final s in list)
                      _SuggestionCard(s: s, onTap: () => open(s.peak)),
                  ],
                ),
              ),
              _SectionTitle('Upcoming harvest peaks'),
              for (final p in withHarvest)
                _PeakTile(
                  key: ValueKey(
                    'peak-${p.cropId}-${p.weekStart.toIso8601String()}',
                  ),
                  peak: p,
                  onTap: () => open(p),
                ),
              if (withHarvest.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'No standing planting is expected to harvest '
                    'from this week on.',
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.s, required this.onTap});
  final SyncSuggestion s;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: AppColors.riskHigh.withValues(alpha: 0.06),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: AppColors.riskHigh.withValues(alpha: 0.4)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber, color: AppColors.riskHigh),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${s.peak.cropName} • week of ${s.peak.weekRangeLabel}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.message,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _PeakTile extends StatelessWidget {
  const _PeakTile({super.key, required this.peak, required this.onTap});
  final HarvestPeak peak;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = peak.isCongested ? AppColors.riskHigh : AppColors.success;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          child: Icon(peak.isCongested ? Icons.priority_high : Icons.event,
              color: color),
        ),
        title: Text('${peak.cropName} • ${Fmt.tons(peak.volumeTons)}',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          'Week of ${Fmt.dateShort(peak.weekStart)} • ${peak.farmerCount} '
          'farmer${peak.farmerCount == 1 ? '' : 's'} • '
          '${peak.supply.declarationCount} '
          'planting${peak.supply.declarationCount == 1 ? '' : 's'}'
          '${peak.weekDemandTons == null ? '' : ' • weekly demand ${Fmt.tons(peak.weekDemandTons!)}'}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (peak.isCongested)
              const StatusChip(
                label: 'Congested',
                color: AppColors.riskHigh,
                dense: true,
              ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}
