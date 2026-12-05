import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/record_scope.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/enums.dart';
import '../../providers/data_providers.dart';
import '../farmer/declaration_detail_screen.dart';
import '../shared/registry_widgets.dart';
import 'admin_farmer_detail_screen.dart';

/// Every crop declaration in the municipality, filterable by status,
/// barangay, and crop. The totals at the top are summed over exactly the rows
/// listed below them.
class AdminPlantingsScreen extends ConsumerStatefulWidget {
  const AdminPlantingsScreen({super.key});

  @override
  ConsumerState<AdminPlantingsScreen> createState() =>
      _AdminPlantingsScreenState();
}

class _AdminPlantingsScreenState extends ConsumerState<AdminPlantingsScreen> {
  DeclarationStatus? _status = DeclarationStatus.active;
  String? _barangay;
  String? _cropId;
  bool _staffOnly = false;

  @override
  Widget build(BuildContext context) {
    // Declarations, farmer and staff accounts arrive together, so a name is
    // never shown as "unknown" just because its account has not loaded yet.
    final snapshotAsync = ref.watch(recordsSnapshotProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Crop Declarations')),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: snapshotAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (snap) {
            final all = snap.declarations;
            final farmerById = snap.farmerById;
            final staffById = snap.staffById;
            // The same scope type every dashboard counts with, so a filter
            // here selects exactly what a figure with these rules counts.
            final scope = DeclarationScope(
              statuses: _status == null ? null : {_status!},
              barangay: _barangay,
              cropId: _cropId,
              encodedByStaffOnly: _staffOnly,
            );
            final tally = scope.tally(all);
            final rows = tally.declarations;
            final barangays = <String>{
              ...AppConstants.barangays,
              for (final d in all) RecordKeys.barangay(d.barangay),
            }.toList()
              ..sort();
            final cropIds = <String>{
              ...CropCatalog.crops.map((c) => c.id),
              for (final d in all) d.cropId,
            }.toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: Text('All (${all.length})'),
                      selected: _status == null,
                      onSelected: (_) => setState(() => _status = null),
                    ),
                    for (final s in DeclarationStatus.values)
                      ChoiceChip(
                        label: Text('${s.label} '
                            '(${all.where((d) => d.status == s).length})'),
                        selected: _status == s,
                        onSelected: (_) => setState(() => _status = s),
                      ),
                    FilterChip(
                      label: const Text('Encoded by staff'),
                      selected: _staffOnly,
                      onSelected: (v) => setState(() => _staffOnly = v),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButton<String?>(
                        value: _barangay,
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('All barangays'),
                          ),
                          for (final b in barangays)
                            DropdownMenuItem<String?>(value: b, child: Text(b)),
                        ],
                        onChanged: (v) => setState(() => _barangay = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButton<String?>(
                        value: _cropId,
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('All crops'),
                          ),
                          for (final id in cropIds)
                            DropdownMenuItem<String?>(
                              value: id,
                              child: Text(CropCatalog.nameFor(id)),
                            ),
                        ],
                        onChanged: (v) => setState(() => _cropId = v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                MetricGrid(
                  columns: 3,
                  children: [
                    MetricTile(
                      key: const ValueKey('plantings-count'),
                      label: 'Declarations',
                      value: '${tally.declarationCount}',
                      caption: '${tally.farmerCount} distinct '
                          'farmer${tally.farmerCount == 1 ? '' : 's'}',
                    ),
                    MetricTile(label: 'Area', value: Fmt.area(tally.areaHa)),
                    MetricTile(
                      label: 'Expected yield',
                      value: Fmt.tons(tally.expectedYieldTons),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (rows.isEmpty)
                  const EmptyState(
                    icon: Icons.grass,
                    title: 'No declarations match',
                    message: 'Change the filters to see more records.',
                  )
                else
                  for (final d in rows)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(
                            '${d.cropName} • ${Fmt.area(d.areaHa)} • '
                            '${Fmt.weightKg(d.expectedYieldKg)}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          '${farmerById[d.farmerId]?.fullName ?? 'Unknown farmer account (${d.farmerId})'}'
                          ' • Brgy. ${RecordKeys.barangay(d.barangay)}\n'
                          'Harvest ${Fmt.dateShort(d.expectedHarvestDate)} • '
                          '${d.recordedBy == null ? 'Entered by farmer' : 'Encoded by ${staffById[d.recordedBy]?.fullName ?? 'unknown account ${d.recordedBy}'}'}',
                          style: theme.textTheme.bodySmall,
                        ),
                        isThreeLine: true,
                        trailing: StatusChip.declaration(d.status, dense: true),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => farmerById.containsKey(d.farmerId)
                                ? AdminFarmerDetailScreen(farmerId: d.farmerId)
                                : DeclarationDetailScreen(declarationId: d.id),
                          ),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}
