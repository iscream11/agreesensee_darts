import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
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
    final declAsync = ref.watch(allDeclarationsProvider);
    final farmers = ref.watch(allFarmersProvider).valueOrNull ?? const [];
    final staff = ref.watch(allStaffProvider).valueOrNull ?? const [];
    final farmerById = {for (final f in farmers) f.id: f};
    final staffById = {for (final s in staff) s.id: s};
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Crop Declarations')),
      body: RefreshIndicator(
        onRefresh: () async => invalidateRegistry(ref),
        child: AsyncValueView(
          value: declAsync,
          onRetry: () => invalidateRegistry(ref),
          data: (all) {
            final rows = all.where((d) {
              if (_status != null && d.status != _status) return false;
              if (_barangay != null && d.barangay != _barangay) return false;
              if (_cropId != null && d.cropId != _cropId) return false;
              if (_staffOnly && d.recordedBy == null) return false;
              return true;
            }).toList()
              ..sort((a, b) =>
                  a.expectedHarvestDate.compareTo(b.expectedHarvestDate));
            final area = rows.fold<double>(0, (s, d) => s + d.areaHa);
            final yieldKg =
                rows.fold<double>(0, (s, d) => s + d.expectedYieldKg);
            final farmerCount = rows.map((d) => d.farmerId).toSet().length;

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
                              value: null, child: Text('All barangays')),
                          for (final b in AppConstants.barangays)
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
                              value: null, child: Text('All crops')),
                          for (final c in CropCatalog.crops)
                            DropdownMenuItem<String?>(
                                value: c.id, child: Text(c.name)),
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
                        label: 'Declarations',
                        value: '${rows.length}',
                        caption: '$farmerCount farmer accounts'),
                    MetricTile(label: 'Area', value: Fmt.area(area)),
                    MetricTile(
                        label: 'Expected yield',
                        value: Fmt.tons(yieldKg / 1000)),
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
                          ' • Brgy. ${d.barangay}\n'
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
