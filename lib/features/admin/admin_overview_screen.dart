import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/registry_audit.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/bagsakan_supply_widgets.dart';
import '../shared/registry_widgets.dart';
import 'admin_farmer_detail_screen.dart';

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
              RegistryMetricGrid(summary: s, columns: wide ? 4 : 2),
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
                  onOpenFarmer: (context, farmer) => Navigator.of(context)
                      .push(MaterialPageRoute<void>(
                    builder: (_) =>
                        AdminFarmerDetailScreen(farmerId: farmer.id),
                  )),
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
              leading: StatusChip.account(v, dense: true),
              count: s.verification(v),
              total: s.farmerCount,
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
              leading: StatusChip.declaration(st, dense: true),
              count: s.status(st),
              total: s.declarationCount,
            ),
          const Divider(),
          Text(
            'Active: ${Fmt.area(s.activeAreaHa)} planted, '
            '${Fmt.tons(s.activeExpectedYieldKg / 1000)} expected.',
            style: Theme.of(context).textTheme.bodySmall,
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

class _CountRow extends StatelessWidget {
  const _CountRow(
      {required this.leading, required this.count, required this.total});
  final Widget leading;
  final int count;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          leading,
          const Spacer(),
          Text('$count',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          SizedBox(
            width: 56,
            child: Text(
              total == 0 ? '—' : Fmt.percent(count / total, decimals: 0),
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _BarangayTable extends StatelessWidget {
  const _BarangayTable({required this.rows});
  final List<BarangayRollup> rows;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'By barangay',
      subtitle: 'Counted from each record\'s own barangay field',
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
                  DataColumn(label: Text('Active plantings'), numeric: true),
                  DataColumn(label: Text('Active area'), numeric: true),
                  DataColumn(label: Text('Expected'), numeric: true),
                ],
                rows: [
                  for (final r in rows)
                    DataRow(cells: [
                      DataCell(Text(r.barangay)),
                      DataCell(Text('${r.farmers}')),
                      DataCell(Text('${r.verifiedFarmers}')),
                      DataCell(Text('${r.farms}')),
                      DataCell(Text(Fmt.area(r.farmAreaHa))),
                      DataCell(Text('${r.activePlantings}')),
                      DataCell(Text(Fmt.area(r.activeAreaHa))),
                      DataCell(Text(Fmt.tons(r.activeExpectedYieldKg / 1000))),
                    ]),
                ],
              ),
            ),
    );
  }
}
