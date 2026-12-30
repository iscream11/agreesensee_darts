import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/harvest_sync_engine.dart';
import '../../core/logic/record_scope.dart';
import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/crop_declaration.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/record_breakdown.dart';
import '../shared/registry_widgets.dart';

/// Everything the dashboard's figures are counted from, loaded together so
/// the tiles never mix fresh and stale records.
class CoopDashboardData {
  const CoopDashboardData({
    required this.declarations,
    required this.saturation,
    required this.members,
    required this.window,
  });

  final List<CropDeclaration> declarations;
  final List<SaturationResult> saturation;

  /// Null when the signed-in account has no cooperative record.
  final CooperativeMembers? members;
  final SaturationWindow window;

  /// Standing plantings, all barangays, expected to harvest in [window] —
  /// the same rule each crop's supply in [saturation] is summed with.
  DeclarationScope get supplyScope =>
      DeclarationScope.standing(harvestWindow: window);

  /// The member accounts' standing plantings (any harvest date).
  DeclarationScope? get memberScope {
    final m = members;
    if (m == null) return null;
    return DeclarationScope.standing(
      farmerIds: m.memberIds,
      farmerGroup: m.groupLabel,
    );
  }

  List<SaturationResult> get rated =>
      saturation.where((r) => r.isRated).toList();

  List<SaturationResult> get highRisk =>
      saturation.where((r) => SaturationListKind.highRisk.includes(r)).toList();

  List<SaturationResult> get withSurplus =>
      saturation.where((r) => SaturationListKind.surplus.includes(r)).toList();

  List<SaturationResult> get notRated =>
      saturation.where((r) => SaturationListKind.notRated.includes(r)).toList();

  double get surplusTons =>
      withSurplus.fold<double>(0, (s, r) => s + r.surplusTons!);
}

final coopDashboardDataProvider = FutureProvider.autoDispose<CoopDashboardData>(
  (ref) async {
    final declarations = await ref.watch(allDeclarationsProvider.future);
    final saturation = await ref.watch(saturationProvider.future);
    final members = await ref.watch(cooperativeMembersProvider.future);
    return CoopDashboardData(
      declarations: declarations,
      saturation: saturation,
      members: members,
      window: ref.watch(saturationWindowProvider),
    );
  },
);

/// Cooperative overview: the expected harvest, member participation and the
/// oversupply alerts across the municipality. Every figure opens the records
/// it is counted from.
class CoopDashboardScreen extends ConsumerWidget {
  const CoopDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final coopAsync = ref.watch(cooperativeProvider);
    final dataAsync = ref.watch(coopDashboardDataProvider);

    void refresh() {
      invalidateRegistry(ref);
      ref.invalidate(allDemandSignalsProvider);
      ref.invalidate(cooperativeProvider);
    }

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async => refresh(),
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cooperative Portal',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  coopAsync.maybeWhen(
                    orElse: () => Text(
                      profile?.fullName ?? 'Cooperative',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    data: (coop) => Text(
                      coop?.name ?? 'Cooperative',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: AsyncValueView(
                  value: dataAsync,
                  onRetry: refresh,
                  loading: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  data: (data) => _DashboardBody(data: data),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.data});
  final CoopDashboardData data;

  @override
  Widget build(BuildContext context) {
    final w = data.window;
    final supply = data.supplyScope.tally(data.declarations);
    final members = data.members;
    final memberScope = data.memberScope;
    final memberSupply = memberScope?.tally(data.declarations);
    final highRisk = data.highRisk;
    final notRated = data.notRated;
    final withSurplus = data.withSurplus;
    final noneRated = data.rated.isEmpty;
    final windowLabel = '${Fmt.dateShort(w.start)} – ${Fmt.dateShort(w.end)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MetricGrid(
          columns: 2,
          children: [
            MetricTile(
              key: const ValueKey('coop-tile-supply'),
              label: 'Expected harvest, next ${w.days} days',
              value: Fmt.tons(supply.expectedYieldTons),
              icon: Icons.inventory_2,
              caption: '${_n(supply.farmerCount, 'farmer')} • '
                  '${_n(supply.declarationCount, 'declaration')}, '
                  'all barangays',
              onTap: () => openDeclarationBreakdown(
                context,
                title: 'Expected harvest, $windowLabel',
                scope: data.supplyScope,
                identity: FarmerIdentity.named,
              ),
            ),
            if (members == null || memberSupply == null || memberScope == null)
              const MetricTile(
                key: ValueKey('coop-tile-members'),
                label: 'Members with standing crops',
                value: '—',
                icon: Icons.groups,
                color: AppColors.secondary,
                caption: 'No cooperative record for this account',
              )
            else
              MetricTile(
                key: const ValueKey('coop-tile-members'),
                label: 'Members with standing crops',
                value: '${memberSupply.farmerCount}',
                icon: Icons.groups,
                color: AppColors.secondary,
                caption: [
                  'of ${_n(members.members.length, 'member account')}',
                  if (members.recordedCountMismatch != null)
                    'record says ${members.recordedCountMismatch}',
                ].join(' • '),
                onTap: () => openDeclarationBreakdown(
                  context,
                  title: 'Member plantings',
                  scope: memberScope,
                  identity: FarmerIdentity.named,
                ),
              ),
            MetricTile(
              key: const ValueKey('coop-tile-high-risk'),
              label: 'High-risk crops',
              value: noneRated ? 'Not rated' : '${highRisk.length}',
              icon: Icons.warning_amber,
              color: noneRated
                  ? AppColors.notRated
                  : highRisk.isEmpty
                      ? AppColors.success
                      : AppColors.riskHigh,
              caption: notRated.isEmpty
                  ? 'supply over 115% of recorded demand'
                  : '${_n(notRated.length, 'crop')} not rated (no demand '
                      'on record)',
              onTap: () => openSaturationList(
                context,
                kind: SaturationListKind.highRisk,
                identity: FarmerIdentity.named,
              ),
            ),
            MetricTile(
              key: const ValueKey('coop-tile-surplus'),
              label: 'Projected surplus',
              value: noneRated ? 'Not rated' : Fmt.tons(data.surplusTons),
              icon: Icons.trending_up,
              color: noneRated
                  ? AppColors.notRated
                  : withSurplus.isEmpty
                      ? AppColors.success
                      : AppColors.tertiary,
              caption: noneRated
                  ? 'no demand on record to compare'
                  : (withSurplus.isEmpty
                          ? 'every rated crop is within recorded demand'
                          : 'over recorded demand in '
                              '${_n(withSurplus.length, 'crop')}') +
                      (notRated.isEmpty ? '' : '; unrated crops excluded'),
              onTap: () => openSaturationList(
                context,
                kind: SaturationListKind.surplus,
                identity: FarmerIdentity.named,
              ),
            ),
          ],
        ),
        if (members != null && members.recordedCountMismatch != null) ...[
          const SizedBox(height: 8),
          _MemberCountNote(members: members),
        ],
        const SizedBox(height: 16),
        if (highRisk.isNotEmpty) ...[
          SectionCard(
            title: 'Oversupply alerts',
            subtitle: 'Coordinate mitigation before harvest — tap a crop '
                'for its records',
            icon: Icons.notifications_active,
            child: Column(
              children: [
                for (final r in highRisk)
                  _AlertRow(
                    key: ValueKey('coop-alert-${r.cropId}'),
                    result: r,
                    onTap: () => openSaturationBreakdown(
                      context,
                      cropId: r.cropId,
                      identity: FarmerIdentity.named,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (notRated.isNotEmpty) ...[
          _NotRatedCard(count: notRated.length),
          const SizedBox(height: 16),
        ],
        const _CongestionCard(),
      ],
    );
  }
}

String _n(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

class _MemberCountNote extends StatelessWidget {
  const _MemberCountNote({required this.members});
  final CooperativeMembers members;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => openFarmerBreakdown(
        context,
        title: 'Member accounts',
        scope: members.scope,
        identity: FarmerIdentity.named,
      ),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 18, color: AppColors.warning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'The cooperative record lists '
                '${members.recordedCountMismatch} members, but '
                '${_n(members.members.length, 'farmer account')} name this '
                'cooperative. Figures here use the accounts. Tap to see them.',
                style: theme.textTheme.labelSmall,
              ),
            ),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({super.key, required this.result, required this.onTap});
  final SaturationResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final level = r.level;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            const Icon(Icons.priority_high, color: AppColors.riskHigh),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.cropName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Expected ${Fmt.tons(r.expectedSupplyTons)} vs recorded '
                    'demand ${Fmt.tons(r.demandTons)}'
                    '${r.surplusTons == null ? '' : ' • surplus ${Fmt.tons(r.surplusTons!)}'}'
                    '\n${_n(r.farmerCount, 'farmer')} • '
                    '${_n(r.contributingDeclarations, 'declaration')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (level == null)
              const NotRatedChip()
            else
              StatusChip.saturation(level, dense: true),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

class _NotRatedCard extends StatelessWidget {
  const _NotRatedCard({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      key: const ValueKey('coop-not-rated'),
      title: '${_n(count, 'crop')} not rated',
      subtitle: 'No demand on record for the next '
          '${SaturationEngine.defaultWindowDays} days',
      icon: Icons.help_outline,
      onTap: () => openSaturationList(
        context,
        kind: SaturationListKind.notRated,
        identity: FarmerIdentity.named,
      ),
      trailing: const Icon(Icons.chevron_right),
      child: Text(
        'Their oversupply risk cannot be judged until a cooperative records '
        'buyer demand for them (Demand tab). No estimate is used instead.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _CongestionCard extends ConsumerWidget {
  const _CongestionCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suggestions = ref.watch(harvestSuggestionsProvider);
    final theme = Theme.of(context);
    return SectionCard(
      title: 'Harvest congestion',
      subtitle: 'Weeks where ${AppConstants.harvestCongestionThreshold} or '
          'more farmers harvest the same crop, or more is due than the '
          'week\'s recorded demand (all barangays)',
      icon: Icons.sync_problem,
      child: AsyncValueView(
        value: suggestions,
        onRetry: () => ref.invalidate(harvestSuggestionsProvider),
        loading: const Padding(
          padding: EdgeInsets.all(12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (list) {
          if (list.isEmpty) {
            return Row(
              children: [
                const Icon(Icons.check_circle, color: AppColors.success),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No upcoming week is congested: none has '
                    '${AppConstants.harvestCongestionThreshold} or more farmers '
                    'harvesting the same crop, and none harvests more than '
                    'its recorded weekly demand.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [
              for (final s in list)
                _CongestionRow(
                  key: ValueKey(
                    'coop-peak-${s.peak.cropId}-${s.peak.weekStart.toIso8601String()}',
                  ),
                  suggestion: s,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CongestionRow extends StatelessWidget {
  const _CongestionRow({super.key, required this.suggestion});
  final SyncSuggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final p = suggestion.peak;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => openDeclarationBreakdown(
        context,
        title: '${p.cropName} harvests, ${p.weekRangeLabel}',
        scope: p.scope,
        identity: FarmerIdentity.named,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.event_busy, color: AppColors.riskHigh, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${p.cropName}: ${_n(p.farmerCount, 'farmer')} • '
                '${Fmt.tons(p.volumeTons)} in the week of ${p.weekRangeLabel}. '
                'Consider staggering ~${suggestion.suggestedShiftDays} days or '
                'routing surplus to buy-back.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}
