import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/record_scope.dart';
import '../../core/logic/registry_audit.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/bagsakan_supply_widgets.dart';
import '../shared/calamity_review_screen.dart';
import '../shared/record_breakdown.dart';
import '../shared/registry_widgets.dart';
import 'admin_farmer_detail_screen.dart';

/// The MAO's view of a farmer opened from any list on this screen.
void _openFarmer(BuildContext context, Profile farmer) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AdminFarmerDetailScreen(farmerId: farmer.id),
      ),
    );

/// MAO overview: registry totals, verification and planting status
/// breakdowns, the per-barangay rollup, and integrity findings — all from
/// [registrySummaryProvider], the same computation the Technician dashboard
/// shows.
class AdminOverviewScreen extends ConsumerWidget {
  const AdminOverviewScreen({super.key, this.onOpenTab});

  final ValueChanged<int>? onOpenTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    final summaryAsync = ref.watch(registrySummaryProvider);
    final supplyAsync = ref.watch(bagsakanSaturationProvider);
    final wide = MediaQuery.sizeOf(context).width >= 840;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Municipal Agriculture Office',
                style: Theme.of(context).textTheme.bodySmall),
            Text(profile?.fullName ?? 'MAO Administrator',
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: summaryAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (s) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const DataSourceNote(),
              const SizedBox(height: 12),
              const CalamityInboxCard(),
              const SizedBox(height: 12),
              RegistryMetricGrid(
                summary: s,
                columns: wide ? 4 : 2,
                onOpenFarmer: _openFarmer,
              ),
              const SizedBox(height: 16),
              _Breakdowns(summary: s, wide: wide),
              const SizedBox(height: 16),
              // Identical to the Technician dashboard's card (same widget,
              // same provider); every bagsakan and crop opens the farmers,
              // plantings and deliveries its figures are summed from.
              AsyncValueView(
                value: supplyAsync,
                onRetry: () => invalidateRegistry(ref),
                data: (summaries) => BagsakanSupplyAdvisoryCard(
                  summaries: summaries,
                  onOpenFarmer: _openFarmer,
                ),
              ),
              const SizedBox(height: 16),
              _BarangayTable(rows: s.byBarangay),
              const SizedBox(height: 16),
              RegistryIssuesCard(summary: s, limit: 6),
            ],
          ),
        ),
      ),
    );
  }
}

class _Breakdowns extends StatelessWidget {
  const _Breakdowns({required this.summary, required this.wide});
  final RegistrySummary summary;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final verification = SectionCard(
      title: 'Farmer verification',
      subtitle: '${s.farmersWithRsbsa} of ${s.farmerCount} have an RSBSA '
          'number on record',
      icon: Icons.verified_user_outlined,
      child: Column(
        children: [
          for (final v in AccountVerification.values)
            _CountRow(
              key: ValueKey('overview-verification-${v.name}'),
              leading: StatusChip.account(v, dense: true),
              count: s.verification(v),
              total: s.farmerCount,
              onTap: () => openFarmerBreakdown(
                context,
                title: 'Farmers: ${v.label}',
                scope: FarmerScope(verification: v),
                onOpenFarmer: _openFarmer,
              ),
            ),
        ],
      ),
    );
    final plantings = SectionCard(
      title: 'Crop declarations',
      subtitle: '${s.declarationCount} on record • '
          '${s.declarationsEncodedByStaff} encoded by technician/MAO staff',
      icon: Icons.grass,
      child: Column(
        children: [
          for (final st in DeclarationStatus.values)
            _CountRow(
              key: ValueKey('overview-status-${st.wire}'),
              leading: StatusChip.declaration(st, dense: true),
              count: s.status(st),
              total: s.declarationCount,
              onTap: () => openDeclarationBreakdown(
                context,
                title: 'Declarations: ${st.label}',
                scope: DeclarationScope(statuses: {st}),
                onOpenFarmer: _openFarmer,
              ),
            ),
          _CountRow(
            key: const ValueKey('overview-encoded-by-staff'),
            leading: Text(
              'Encoded by staff',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            count: s.declarationsEncodedByStaff,
            total: s.declarationCount,
            onTap: () => openDeclarationBreakdown(
              context,
              title: 'Declarations encoded by staff',
              scope: const DeclarationScope(encodedByStaffOnly: true),
              onOpenFarmer: _openFarmer,
            ),
          ),
          const Divider(),
          InkWell(
            onTap: () => openDeclarationBreakdown(
              context,
              title: 'Active plantings',
              scope: const DeclarationScope.standing(),
              onOpenFarmer: _openFarmer,
            ),
            child: Text(
              'Active: ${s.activeFarmerCount} '
              'farmer${s.activeFarmerCount == 1 ? '' : 's'}, '
              '${Fmt.area(s.activeAreaHa)} planted, '
              '${Fmt.tons(s.activeExpectedYieldKg / 1000)} expected ›',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
    if (!wide) {
      return Column(children: [verification, const SizedBox(height: 16), plantings]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: verification),
        const SizedBox(width: 16),
        Expanded(child: plantings),
      ],
    );
  }
}

/// A count with its share of [total], opening the records it counts.
class _CountRow extends StatelessWidget {
  const _CountRow({
    super.key,
    required this.leading,
    required this.count,
    required this.total,
    required this.onTap,
  });
  final Widget leading;
  final int count;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            // A long status chip ("Verification Rejected") scales down on a
            // narrow phone instead of pushing the count off the edge.
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: leading,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text('$count', style: const TextStyle(fontWeight: FontWeight.w800)),
            SizedBox(
              width: 56,
              child: Text(
                total == 0 ? '—' : Fmt.percent(count / total, decimals: 0),
                textAlign: TextAlign.right,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }
}

class _BarangayTable extends StatelessWidget {
  const _BarangayTable({required this.rows});
  final List<BarangayRollup> rows;

  @override
  Widget build(BuildContext context) {
    // Each number opens the records it counts, with the same scope
    // BarangayRollup.count used to count them.
    DataCell cell(String text, VoidCallback onTap) =>
        DataCell(Text(text), onTap: onTap);
    return SectionCard(
      title: 'By barangay',
      subtitle: 'Counted from each record\'s own barangay field. Tap a '
          'number for its records.',
      icon: Icons.map_outlined,
      child: rows.isEmpty
          ? const Text('No records yet.')
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 40,
                columnSpacing: 20,
                columns: const [
                  DataColumn(label: Text('Barangay')),
                  DataColumn(label: Text('Farmers'), numeric: true),
                  DataColumn(label: Text('Verified'), numeric: true),
                  DataColumn(label: Text('Farms'), numeric: true),
                  DataColumn(label: Text('Farm area'), numeric: true),
                  DataColumn(
                    label: Text('Planting farmers'),
                    numeric: true,
                    tooltip: 'Distinct farmers with an active planting '
                        'declared in this barangay',
                  ),
                  DataColumn(label: Text('Active plantings'), numeric: true),
                  DataColumn(label: Text('Active area'), numeric: true),
                  DataColumn(label: Text('Expected'), numeric: true),
                ],
                rows: [
                  for (final r in rows)
                    DataRow(
                      key: ValueKey('barangay-row-${r.barangay}'),
                      cells: [
                        DataCell(Text(r.barangay)),
                        cell(
                          '${r.farmers}',
                          () => openFarmerBreakdown(
                            context,
                            title: 'Farmers in ${r.barangay}',
                            scope: BarangayRollup.farmerScope(r.barangay),
                            onOpenFarmer: _openFarmer,
                          ),
                        ),
                        cell(
                          '${r.verifiedFarmers}',
                          () => openFarmerBreakdown(
                            context,
                            title: 'Verified farmers in ${r.barangay}',
                            scope: BarangayRollup.verifiedScope(r.barangay),
                            onOpenFarmer: _openFarmer,
                          ),
                        ),
                        cell(
                          '${r.farms}',
                          () => openFarmBreakdown(
                            context,
                            title: 'Farms in ${r.barangay}',
                            scope: BarangayRollup.farmScope(r.barangay),
                            onOpenFarmer: _openFarmer,
                          ),
                        ),
                        cell(
                          Fmt.area(r.farmAreaHa),
                          () => openFarmBreakdown(
                            context,
                            title: 'Farms in ${r.barangay}',
                            scope: BarangayRollup.farmScope(r.barangay),
                            onOpenFarmer: _openFarmer,
                          ),
                        ),
                        for (final text in [
                          '${r.activeFarmers}',
                          '${r.activePlantings}',
                          Fmt.area(r.activeAreaHa),
                          Fmt.tons(r.activeExpectedYieldKg / 1000),
                        ])
                          cell(
                            text,
                            () => openDeclarationBreakdown(
                              context,
                              title: 'Active plantings in ${r.barangay}',
                              scope: BarangayRollup.standingScope(r.barangay),
                              onOpenFarmer: _openFarmer,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}
