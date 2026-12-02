import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/registry_audit.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/data_providers.dart';
import '../shared/registry_widgets.dart';
import 'admin_farmer_detail_screen.dart';

/// Farmer registry for the MAO: every farmer account, with verification
/// status, RSBSA number, farm and planting counts read from the same records
/// the Technician roster shows.
class AdminFarmersScreen extends ConsumerStatefulWidget {
  const AdminFarmersScreen({super.key});

  @override
  ConsumerState<AdminFarmersScreen> createState() => _AdminFarmersScreenState();
}

class _AdminFarmersScreenState extends ConsumerState<AdminFarmersScreen> {
  String _query = '';
  AccountVerification? _verification;
  String? _barangay;

  @override
  Widget build(BuildContext context) {
    final farmersAsync = ref.watch(allFarmersProvider);
    final farms = ref.watch(allFarmsProvider).valueOrNull ?? const [];
    final declarations =
        ref.watch(allDeclarationsProvider).valueOrNull ?? const [];
    final reports =
        ref.watch(allProductionReportsProvider).valueOrNull ?? const [];
    final issues =
        ref.watch(registrySummaryProvider).valueOrNull?.issues ?? const [];

    return Scaffold(
      appBar: AppBar(title: const Text('Farmer Registry')),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: farmersAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (farmers) {
            final q = _query.trim().toLowerCase();
            final qDigits = Rsbsa.normalize(q);
            final shown = farmers.where((f) {
              if (_verification != null && f.verification != _verification) {
                return false;
              }
              if (_barangay != null && f.barangay != _barangay) return false;
              if (q.isEmpty) return true;
              return f.fullName.toLowerCase().contains(q) ||
                  (qDigits.isNotEmpty &&
                      Rsbsa.normalize(f.rsbsaNumber).contains(qDigits)) ||
                  (f.email ?? '').toLowerCase().contains(q);
            }).toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('admin-farmer-search'),
                  decoration: const InputDecoration(
                    hintText: 'Search name, RSBSA number, or login ID',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final v in AccountVerification.values)
                      FilterChip(
                        label: Text('${v.label} '
                            '(${farmers.where((f) => f.verification == v).length})'),
                        selected: _verification == v,
                        onSelected: (_) => setState(() =>
                            _verification = _verification == v ? null : v),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                DropdownButton<String?>(
                  value: _barangay,
                  hint: const Text('All barangays'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String?>(
                        value: null, child: Text('All barangays')),
                    for (final b in AppConstants.barangays)
                      DropdownMenuItem<String?>(value: b, child: Text(b)),
                  ],
                  onChanged: (v) => setState(() => _barangay = v),
                ),
                const SizedBox(height: 6),
                Text('Showing ${shown.length} of ${farmers.length} farmers',
                    style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                if (shown.isEmpty)
                  const EmptyState(
                    icon: Icons.person_search,
                    title: 'No farmers match',
                    message: 'Clear the filters or search for another name.',
                  )
                else
                  for (final f in shown)
                    _FarmerRow(
                      farmer: f,
                      farmCount: farms.where((x) => x.ownerId == f.id).length,
                      activePlantings: declarations
                          .where((d) => d.farmerId == f.id && d.status.isActive)
                          .length,
                      harvestReports:
                          reports.where((r) => r.farmerId == f.id).length,
                      issueCount:
                          issues.where((i) => i.farmerId == f.id).length,
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FarmerRow extends StatelessWidget {
  const _FarmerRow({
    required this.farmer,
    required this.farmCount,
    required this.activePlantings,
    required this.harvestReports,
    required this.issueCount,
  });

  final Profile farmer;
  final int farmCount;
  final int activePlantings;
  final int harvestReports;
  final int issueCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        key: ValueKey('admin-farmer-${farmer.id}'),
        title: Text(farmer.formalName,
            style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${farmer.rsbsaNumber != null ? 'RSBSA ${Rsbsa.displayLabel(farmer.rsbsaNumber!)}' : 'No RSBSA number'}'
          ' • Brgy. ${farmer.barangay ?? 'not recorded'}\n'
          '$farmCount farm${farmCount == 1 ? '' : 's'} • '
          '$activePlantings active planting${activePlantings == 1 ? '' : 's'} • '
          '$harvestReports harvest report${harvestReports == 1 ? '' : 's'}'
          '${farmer.createdAt != null ? ' • since ${Fmt.dateShort(farmer.createdAt)}' : ''}',
          style: theme.textTheme.bodySmall,
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            StatusChip.account(farmer.verification, dense: true),
            if (issueCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('$issueCount issue${issueCount == 1 ? '' : 's'}',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: issueColor(IssueSeverity.warning))),
              ),
          ],
        ),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AdminFarmerDetailScreen(farmerId: farmer.id))),
      ),
    );
  }
}
