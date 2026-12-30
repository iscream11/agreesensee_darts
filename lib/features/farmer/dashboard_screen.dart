import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/record_scope.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/record_breakdown.dart';
import 'crop_calendar_screen.dart';
import 'notifications_screen.dart';
import 'declaration_detail_screen.dart';
import 'declaration_form_screen.dart';
import 'logbook_form_screen.dart';
import 'production_report_sheet.dart';

/// Farmer home: a glanceable summary of declarations, a financial snapshot, the
/// nearest harvest, and the highest-risk saturation alert.
class FarmerDashboardScreen extends ConsumerWidget {
  const FarmerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(farmerContextProvider);
    final declarations = ref.watch(declarationsProvider);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(declarationsProvider);
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(farmerExpensesProvider);
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Good day,',
                      style: Theme.of(context).textTheme.bodySmall),
                  Row(
                    children: [
                      Flexible(
                        child: Text(profile?.fullName ?? 'Farmer',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w800)),
                      ),
                      if (profile != null && profile.isVerified) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.verified,
                            size: 16, color: AppColors.info),
                      ],
                    ],
                  ),
                  if (profile?.username != null)
                    Text('@${profile!.username}',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant)),
                ],
              ),
              actions: [
                if (!ref.watch(isActingForFarmerProvider)) const AlertBell(),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: CircleAvatar(
                    backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                    child: Text(profile?.initials ?? 'F',
                        style: const TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                child: AsyncValueView(
                  value: declarations,
                  onRetry: () => ref.invalidate(declarationsProvider),
                  data: (list) => _DashboardBody(declarations: list),
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        // Every tab in FarmerShell's IndexedStack stays mounted simultaneously,
        // so an untagged FAB collides with any other untagged FAB in a sibling
        // tab the instant a Hero flight is computed (any Navigator.push) —
        // Flutter throws "multiple heroes share the same tag" and aborts the
        // frame, which cascades into a wall of unrelated layout exceptions and
        // a blank screen. Every FAB in a shell needs its own tag.
        heroTag: 'dashboard-declare-fab',
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const DeclarationFormScreen()),
        ),
        icon: const Icon(Icons.add),
        label: const Text('New planting'),
      ),
    );
  }
}

class _DashboardBody extends ConsumerWidget {
  const _DashboardBody({required this.declarations});
  final List<CropDeclaration> declarations;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(farmerContextProvider)?.id;
    // The farmer's standing plantings — the same rule every portal counts
    // standing supply with. Tiles below are all totals of this one list.
    final scope = DeclarationScope.standing(
      farmerIds: me == null ? null : {me},
      farmerGroup: 'your farm',
    );
    final standing = scope.tally(declarations);
    final active = standing.declarations;
    final harvested = const DeclarationScope(
      statuses: {DeclarationStatus.harvested},
    ).select(declarations).length;
    // Revenue only from plantings with a projected price on record; the rest
    // are named in the caption rather than priced at a guess.
    final priced = active.where((d) => d.projectedRevenue != null).toList();
    final unpriced = active.length - priced.length;
    final projectedRevenue = priced.fold<double>(
      0,
      (s, d) => s + d.projectedRevenue!,
    );

    // Nearest harvest still ahead (the list is sorted by harvest date). A
    // planting past its date is not "next" — it is overdue, and has its own
    // card asking the farmer to close it.
    final now = DateTime.now();
    final overdue = active.where((d) => d.isHarvestOverdue(now)).toList();
    final nextHarvest =
        active.where((d) => !d.isHarvestOverdue(now)).firstOrNull;

    void openStanding(String title) => openDeclarationBreakdown(
          context,
          title: title,
          scope: scope,
          identity: FarmerIdentity.anonymous,
          viewerFarmerId: me,
        );

    if (declarations.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 60),
        child: EmptyState(
          icon: Icons.eco,
          title: 'No plantings yet',
          message:
              'Add what you plan to plant so AgriSense can forecast supply, '
              'check market saturation, and recommend the best strategy.',
          actionLabel: 'Add your first planting',
          onAction: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const DeclarationFormScreen())),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // KPI grid.
        MetricGrid(
          columns: 2,
          children: [
            MetricTile(
              key: const ValueKey('farmer-tile-growing'),
              // Overdue plantings are still standing, but they are not
              // "growing now" — say so beside the count instead of hiding it.
              label: overdue.isEmpty ? 'Growing now' : 'On schedule',
              value: '${active.length - overdue.length}',
              icon: Icons.eco,
              caption: overdue.isNotEmpty
                  ? '${overdue.length} overdue • $harvested harvested'
                  : harvested > 0
                      ? '$harvested harvested on record'
                      : 'none harvested yet',
              onTap: () => openStanding('Your standing plantings'),
            ),
            MetricTile(
              key: const ValueKey('farmer-tile-area'),
              label: 'Planted area',
              value: Fmt.area(standing.areaHa),
              icon: Icons.crop_landscape,
              color: AppColors.secondary,
              caption: 'of standing plantings',
              onTap: () => openStanding('Your standing plantings'),
            ),
            MetricTile(
              key: const ValueKey('farmer-tile-revenue'),
              label: 'Projected revenue',
              value: priced.isEmpty
                  ? 'No price on record'
                  : Fmt.pesoCompact(projectedRevenue),
              icon: Icons.payments,
              color: AppColors.tertiary,
              caption: active.isEmpty
                  ? 'no standing planting'
                  : unpriced == 0
                      ? 'expected yield × projected price'
                      : '$unpriced of ${active.length} without a price — '
                          'not counted',
              onTap: () => openDeclarationBreakdown(
                context,
                title: 'Projected revenue',
                scope: scope,
                identity: FarmerIdentity.anonymous,
                viewerFarmerId: me,
                showProjectedRevenue: true,
              ),
            ),
            MetricTile(
              key: const ValueKey('farmer-tile-next-harvest'),
              label: 'Next harvest',
              value: nextHarvest == null
                  ? '—'
                  : Fmt.relativeDays(nextHarvest.expectedHarvestDate),
              icon: Icons.event,
              color: AppColors.info,
              caption: nextHarvest == null
                  ? overdue.isEmpty
                      ? 'no standing planting'
                      : '${overdue.length} overdue, see below'
                  : '${nextHarvest.cropName} • '
                      '${Fmt.dateShort(nextHarvest.expectedHarvestDate)}',
              onTap: nextHarvest == null
                  ? null
                  : () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => DeclarationDetailScreen(
                            declarationId: nextHarvest.id,
                          ),
                        ),
                      ),
            ),
          ],
        ),
        if (overdue.isNotEmpty) ...[
          const SizedBox(height: 16),
          _OverdueHarvests(overdue: overdue),
        ],
        const SizedBox(height: 16),
        _DueActivities(),
        const SizedBox(height: 16),
        // Plantings already listed under "Harvest overdue" are not repeated.
        _ActiveDeclarations(
          active: active
              .where((d) => !d.isHarvestOverdue(now))
              .take(3)
              .toList(),
        ),
        const SizedBox(height: 16),
        _TechnicianCard(),
      ],
    );
  }
}

class _ActiveDeclarations extends StatelessWidget {
  const _ActiveDeclarations({required this.active});
  final List<CropDeclaration> active;

  @override
  Widget build(BuildContext context) {
    if (active.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      title: 'Your plantings',
      icon: Icons.eco,
      child: Column(
        children: [
          for (final d in active)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor:
                    AppColors.primary.withValues(alpha: 0.12),
                child: const Icon(Icons.spa, color: AppColors.primary),
              ),
              title: Text('${d.cropName} • ${d.variety}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                  '${Fmt.area(d.areaHa)} • harvest ${Fmt.dateShort(d.expectedHarvestDate)}'),
              trailing: StatusChip.declaration(d.status, dense: true),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => DeclarationDetailScreen(declarationId: d.id))),
            ),
        ],
      ),
    );
  }
}

/// Plantings still marked growing after their expected harvest date. Each one
/// stays open — counted as standing, its calendar asking for work — until the
/// farmer records the harvest or says the crop was not harvested.
class _OverdueHarvests extends ConsumerWidget {
  const _OverdueHarvests({required this.overdue});
  final List<CropDeclaration> overdue;

  Future<void> _notHarvested(
      BuildContext context, WidgetRef ref, CropDeclaration d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.block, color: AppColors.warning),
        title: Text('${d.cropName} was not harvested?'),
        content: const Text(
          'The planting is closed as cancelled and its remaining calendar '
          'work is skipped. It stops counting toward expected supply. If the '
          'crop was lost to a calamity, report it under Activity ▸ Incidents '
          'as well.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Close planting'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref
        .read(appActionsProvider)
        .closePlanting(d, DeclarationStatus.cancelled);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${d.cropName} closed as not harvested.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return SectionCard(
      key: const ValueKey('farmer-overdue-harvests'),
      title: 'Harvest overdue',
      subtitle: 'Past the expected harvest date, still marked growing',
      icon: Icons.history_toggle_off,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final d in overdue) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppColors.warning.withValues(alpha: 0.14),
                child: const Icon(Icons.agriculture, color: AppColors.warning),
              ),
              title: Text('${d.cropName} • ${d.variety}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                  '${Fmt.area(d.areaHa)} • harvest was due '
                  '${Fmt.dateShort(d.expectedHarvestDate)} '
                  '(${Fmt.relativeDays(d.expectedHarvestDate)})'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      DeclarationDetailScreen(declarationId: d.id))),
            ),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    onPressed: () =>
                        showProductionReportSheet(context, ref, d),
                    child: const Text('Record harvest', maxLines: 1),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => _notHarvested(context, ref, d),
                    child: const Text('Not harvested', maxLines: 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Text(
            'Until you close them, these plantings keep counting as growing '
            'and their unticked calendar work stays open.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// What the crop calendar says needs doing today, or is already overdue.
///
/// This is the payoff of scheduling activities in advance: the farmer opens the
/// app and sees the next operation, instead of having to remember the protocol
/// for every crop they planted.
class _DueActivities extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dueAsync = ref.watch(dueActivitiesProvider);
    final upcomingAsync = ref.watch(upcomingActivitiesProvider);

    return dueAsync.maybeWhen(
      orElse: () => const SizedBox.shrink(),
      data: (due) {
        final upcoming = upcomingAsync.valueOrNull ?? const [];
        if (due.isEmpty && upcoming.isEmpty) return const SizedBox.shrink();

        final isDue = due.isNotEmpty;
        final show = (isDue ? due : upcoming).take(3).toList();

        return SectionCard(
          title: isDue ? 'Needs doing now' : 'Coming up this week',
          icon: isDue ? Icons.notification_important : Icons.event_available,
          trailing: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const CropCalendarScreen())),
            child: const Text('Calendar'),
          ),
          child: Column(
            children: [
              for (final a in show)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor:
                        (a.isOverdue() ? AppColors.warning : AppColors.primary)
                            .withValues(alpha: 0.12),
                    child: Icon(a.activity.icon,
                        size: 16,
                        color: a.isOverdue()
                            ? AppColors.warning
                            : AppColors.primary),
                  ),
                  title: Text(a.title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 14)),
                  subtitle: Text(a.isOverdue()
                      ? 'Was due ${Fmt.relativeDays(a.scheduledOn)}'
                      : Fmt.relativeDays(a.scheduledOn)),
                  trailing: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => LogbookFormScreen(planned: a)),
                    ),
                    child: const Text('Log'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The technician assigned to the farmer's barangay.
///
/// With declarations no longer routed through an approval chain, the technician
/// is an advisory contact rather than a gatekeeper — so the useful thing to
/// show a farmer is simply how to reach them.
class _TechnicianCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assignment = ref.watch(myTechnicianProvider);
    final barangay = ref.watch(farmerContextProvider)?.barangay;
    final theme = Theme.of(context);

    return assignment.maybeWhen(
      orElse: () => const SizedBox.shrink(),
      data: (a) {
        if (a == null) {
          return SectionCard(
            title: 'Barangay technician',
            icon: Icons.support_agent,
            child: Text(
              barangay == null
                  ? 'No technician assigned yet.'
                  : 'No technician is assigned to Brgy. $barangay yet. Your '
                      'cooperative can tell you who covers your area.',
              style: theme.textTheme.bodySmall,
            ),
          );
        }
        return SectionCard(
          title: 'Your barangay technician',
          icon: Icons.support_agent,
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: AppColors.info.withValues(alpha: 0.14),
                child: const Icon(Icons.person, color: AppColors.info),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.displayName,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                    Text('${a.role.label} • Brgy. ${a.barangay}',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (a.contactNumber != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Icon(Icons.phone, size: 16, color: AppColors.success),
                    const SizedBox(height: 2),
                    Text(a.contactNumber!,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

