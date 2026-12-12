import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/section_card.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../farmer/declaration_form_screen.dart';
import '../shared/bagsakan_supply_widgets.dart';
import '../shared/calamity_review_screen.dart';
import '../shared/farmer_verification_actions.dart';
import '../shared/registry_widgets.dart';
import 'tech_bagsakan_screen.dart';
import 'tech_farmer_workspace_screen.dart';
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
          ref.invalidate(allCalamitiesProvider);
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
                    const CalamityInboxCard(),
                    const SizedBox(height: 16),
                    AsyncValueView(
                      value: registryAsync,
                      onRetry: () => ref.invalidate(registrySummaryProvider),
                      data: (s) => RegistryMetricGrid(
                        summary: s,
                        onOpenFarmer: openFarmerWorkspace,
                      ),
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
                      // The same card, from the same records, as the MAO
                      // overview; each figure opens the farmers behind it.
                      data: (summaries) => BagsakanSupplyAdvisoryCard(
                        summaries: summaries,
                        onOpenFarmer: openFarmerWorkspace,
                      ),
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
              subtitle: Text('Brgy. ${f.barangay ?? '—'} • '
                  '${farmerReferenceLine(f)}'),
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
                      '${farmerReferenceLine(f)} • Brgy. '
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
