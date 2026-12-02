import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../farmer/declaration_form_screen.dart';
import '../shared/farmer_verification_actions.dart';
import '../shared/registry_widgets.dart';
import 'tech_bagsakan_screen.dart';
import 'tech_farmers_screen.dart';

/// Technician / MAO home dashboard on mobile: field-interview actions,
/// real-time "What is safe to plant now" advisory across Bagsakan hubs, and
/// summary metrics of farmer plantings ("gn tanom") and deliveries ("gn bagsak").
class TechDashboardScreen extends ConsumerWidget {
  const TechDashboardScreen({super.key, this.onNavigateTab});

  final ValueChanged<int>? onNavigateTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final summariesAsync = ref.watch(bagsakanSaturationProvider);
    final registryAsync = ref.watch(registrySummaryProvider);
    final farmers = ref.watch(allFarmersProvider).valueOrNull ?? const [];

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(allFarmersProvider);
          ref.invalidate(allStaffProvider);
          ref.invalidate(allFarmsProvider);
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(allProductionReportsProvider);
          ref.invalidate(bagsakansProvider);
          ref.invalidate(bagsakanSaturationProvider);
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${profile?.role.label ?? 'Technician'} Mobile Portal',
                      style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    profile?.fullName ?? 'Agricultural Technician',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: CircleAvatar(
                    backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                    child: Text(
                      profile?.initials ?? 'T',
                      style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AsyncValueView(
                      value: registryAsync,
                      onRetry: () => ref.invalidate(registrySummaryProvider),
                      data: (s) => RegistryMetricGrid(summary: s),
                    ),
                    const SizedBox(height: 16),
                    if (registryAsync.valueOrNull != null) ...[
                      _PendingVerificationCard(farmers: farmers),
                      RegistryIssuesCard(
                          summary: registryAsync.valueOrNull!, limit: 4),
                      const SizedBox(height: 16),
                    ],
                    _FieldQuickActionsCard(
                      farmers: farmers,
                      onNavigateTab: onNavigateTab,
                    ),
                    const SizedBox(height: 16),
                    AsyncValueView(
                      value: summariesAsync,
                      onRetry: () => ref.invalidate(bagsakanSaturationProvider),
                      data: (summaries) =>
                          _PlantingClearanceCard(summaries: summaries),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldQuickActionsCard extends ConsumerWidget {
  const _FieldQuickActionsCard({
    required this.farmers,
    this.onNavigateTab,
  });

  final List<Profile> farmers;
  final ValueChanged<int>? onNavigateTab;

  Future<Profile?> _pickFarmer(BuildContext context, String title) {
    return showModalBottomSheet<Profile>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(title,
              style: Theme.of(ctx)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final f in farmers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppColors.primary.withValues(alpha: 0.12),
                child: Text(f.initials,
                    style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700)),
              ),
              title: Text(f.fullName,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Brgy. ${f.barangay ?? '—'}'
                  '${f.rsbsaNumber != null ? ' • RSBSA ${Rsbsa.displayLabel(f.rsbsaNumber!)}' : ''}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(ctx).pop(f),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compactFilled = FilledButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    );
    final compactOutlined = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );

    return SectionCard(
      title: 'Technician Field Actions',
      subtitle: 'Encode farmer interviews, plantings, and bagsakan drop-offs',
      icon: Icons.assignment_turned_in_outlined,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton.icon(
            style: compactFilled,
            onPressed: () => showRegisterFarmerInterviewSheet(context, ref),
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: const Text('Register Farmer (Interview)'),
          ),
          FilledButton.tonalIcon(
            style: compactFilled,
            onPressed: () => showBagsakanFormSheet(context, ref),
            icon: const Icon(Icons.add_business, size: 18),
            label: const Text('Add Bagsakan'),
          ),
          OutlinedButton.icon(
            style: compactOutlined,
            onPressed: () async {
              if (farmers.isEmpty) {
                await showRegisterFarmerInterviewSheet(context, ref);
                return;
              }
              final picked = await _pickFarmer(
                  context, 'Select farmer to record planting (Gn Tanom)');
              if (picked != null && context.mounted) {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        DeclarationFormScreen(targetFarmer: picked),
                  ),
                );
              }
            },
            icon: const Icon(Icons.grass, size: 18),
            label: const Text('Record Gn Tanom'),
          ),
          OutlinedButton.icon(
            style: compactOutlined,
            onPressed: () async {
              if (farmers.isEmpty) {
                await showRegisterFarmerInterviewSheet(context, ref);
                return;
              }
              final picked = await _pickFarmer(
                  context, 'Select farmer to record harvest (Gn Bagsak)');
              if (picked != null && context.mounted) {
                await showRecordPastHarvestSheet(context, ref, farmer: picked);
              }
            },
            icon: const Icon(Icons.local_shipping_outlined, size: 18),
            label: const Text('Record Gn Bagsak'),
          ),
        ],
      ),
    );
  }
}

/// Shows at a glance which crops have low supply vs. bagsakan demand ("okay
/// lang magtanom subong ka certain nga crop kay gamay palang man sanda kag
/// indi pa ma oversupply ang mga bagsakan") vs. which crops are oversupplied.
class _PlantingClearanceCard extends StatelessWidget {
  const _PlantingClearanceCard({required this.summaries});
  final List<BagsakanSaturationSummary> summaries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (summaries.isEmpty) return const SizedBox.shrink();

    return SectionCard(
      title: 'Bagsakan Supply vs. Demand Advisory',
      subtitle:
          'Which crops are safe to plant now without oversupplying the bagsakans',
      icon: Icons.insights,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in summaries) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(14),
              ),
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
                      // With no demand on record there is nothing to rate
                      // supply against, so no level is shown (an index of 0
                      // would otherwise read as "Low" — safe to plant).
                      if (s.hasRecordedDemand)
                        StatusChip.saturation(s.overallLevel, dense: true),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.hasRecordedDemand
                        ? 'Expected supply of crops with recorded demand: '
                            '${Fmt.tons(s.comparableSupplyTons)} vs demand '
                            '${Fmt.tons(s.totalDemandTons)} • Recorded past '
                            'deliveries: ${Fmt.tons(s.totalDeliveredTons)}'
                        : 'No demand recorded at this bagsakan, so supply '
                            'cannot be rated. Expected supply: '
                            '${Fmt.tons(s.totalExpectedSupplyTons)} • Recorded '
                            'past deliveries: '
                            '${Fmt.tons(s.totalDeliveredTons)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                  if (s.hasRecordedDemand &&
                      s.cropsWithoutDemand
                          .any((c) => c.expectedSupplyTons > 0)) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Not rated (no demand recorded): '
                      '${s.cropsWithoutDemand.where((c) => c.expectedSupplyTons > 0).map((c) => '${c.cropName} ${Fmt.tons(c.expectedSupplyTons)}').join(', ')}',
                      style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.outline),
                    ),
                  ],
                  if (s.lowSupplyCrops.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '✓ Okay magtanom subong (Low supply / Open demand):',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.success,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final c in s.lowSupplyCrops)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor:
                                AppColors.success.withValues(alpha: 0.10),
                            side: BorderSide(
                                color:
                                    AppColors.success.withValues(alpha: 0.3)),
                            label: Text(
                              '${c.cropName}: ${Fmt.tons(c.expectedSupplyTons)} / ${Fmt.tons(c.demandTons)} '
                              '(${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'})',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.success,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (s.oversuppliedCrops.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '⚠ Oversupply watch (Advise alternative crop):',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.riskHigh,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final c in s.oversuppliedCrops)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            backgroundColor:
                                AppColors.riskHigh.withValues(alpha: 0.10),
                            side: BorderSide(
                                color:
                                    AppColors.riskHigh.withValues(alpha: 0.3)),
                            label: Text(
                              '${c.cropName}: ${Fmt.tons(c.expectedSupplyTons)} / ${Fmt.tons(c.demandTons)} '
                              '(${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'})',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.riskHigh,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Farmers who gave an RSBSA number that nobody has confirmed yet.
class _PendingVerificationCard extends StatelessWidget {
  const _PendingVerificationCard({required this.farmers});
  final List<Profile> farmers;

  @override
  Widget build(BuildContext context) {
    final pending = farmers
        .where((f) => f.verification == AccountVerification.pending)
        .toList();
    if (pending.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SectionCard(
        title: 'Awaiting RSBSA verification (${pending.length})',
        subtitle: 'Check each number against the registry or the farmer\'s '
            'RSBSA ID',
        icon: Icons.hourglass_top,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final f in pending.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.fullName,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      'RSBSA ${f.rsbsaNumber == null ? 'not given' : Rsbsa.displayLabel(f.rsbsaNumber!)} • Brgy. '
                      '${f.barangay ?? 'not recorded'} • registered '
                      '${f.createdAt != null ? Fmt.dateShort(f.createdAt) : '(date not recorded)'}',
                      style: theme.textTheme.labelSmall,
                    ),
                    FarmerVerificationActions(farmer: f),
                  ],
                ),
              ),
            if (pending.length > 5)
              Text('${pending.length - 5} more in the Farmers tab '
                  '(filter: Pending Verification).',
                  style: theme.textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}
