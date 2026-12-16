import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/harvest_sync_engine.dart';
import '../../core/logic/record_scope.dart';
import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/heatmap_grid.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../providers/data_providers.dart';
import '../shared/record_breakdown.dart';
import '../shared/registry_widgets.dart';

/// The declarations and the saturation results computed from them, loaded
/// together so the chart, the index card and the table describe the same
/// records.
final supplyProjectionDataProvider = FutureProvider.autoDispose<
    ({
      List<CropDeclaration> declarations,
      List<SaturationResult> saturation
    })>((ref) async {
  final declarations = await ref.watch(allDeclarationsProvider.future);
  final saturation = await ref.watch(saturationProvider.future);
  return (declarations: declarations, saturation: saturation);
});

/// Forward-looking supply projection (Objective 3): a weekly harvest-volume
/// time series per crop plotted against the demand cooperatives recorded,
/// plus the full saturation table the cooperative uses to anticipate gluts.
///
/// Every figure opens the declarations (and demand records) it is counted
/// from. A crop with no demand on record is shown as not rated.
class SupplyProjectionScreen extends ConsumerStatefulWidget {
  const SupplyProjectionScreen({super.key});

  @override
  ConsumerState<SupplyProjectionScreen> createState() =>
      _SupplyProjectionScreenState();
}

class _SupplyProjectionScreenState
    extends ConsumerState<SupplyProjectionScreen> {
  static const _weeks = 12;
  String _cropId = CropCatalog.crops.first.id;

  void _refresh() {
    ref.invalidate(allDeclarationsProvider);
    ref.invalidate(allDemandSignalsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final dataAsync = ref.watch(supplyProjectionDataProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Supply Projection')),
      body: RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: AsyncValueView(
          value: dataAsync,
          onRetry: _refresh,
          data: (data) {
            final cropIds = <String>[
              ...CropCatalog.crops.map((c) => c.id),
              for (final r in data.saturation)
                if (!CropCatalog.crops.any((c) => c.id == r.cropId)) r.cropId,
            ];
            SaturationResult? selected;
            for (final r in data.saturation) {
              if (r.cropId == _cropId) selected = r;
            }
            final projection = HarvestSyncEngine.projectionForCrop(
              data.declarations,
              _cropId,
              weeks: _weeks,
              demandForWeek: ref.watch(weeklyDemandProvider).valueOrNull,
            );

            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const DataSourceNote(),
                const SizedBox(height: 10),
                _CropSelector(
                  cropIds: cropIds,
                  value: _cropId,
                  onChanged: (v) => setState(() => _cropId = v),
                ),
                const SizedBox(height: 16),
                _HarvestCurveCard(
                  cropId: _cropId,
                  projection: projection,
                  declarations: data.declarations,
                  selected: selected,
                ),
                const SizedBox(height: 12),
                if (selected != null) ...[
                  _SaturationDetailCard(result: selected),
                  const SizedBox(height: 12),
                ],
                _SaturationTable(results: data.saturation),
                const SizedBox(height: 12),
                const _MonthlyHeatmap(),
                const SizedBox(height: 12),
                const _BarangayHeatmap(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CropSelector extends StatelessWidget {
  const _CropSelector({
    required this.cropIds,
    required this.value,
    required this.onChanged,
  });
  final List<String> cropIds;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final id in cropIds)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(CropCatalog.nameFor(id)),
                selected: id == value,
                onSelected: (_) => onChanged(id),
              ),
            ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 4,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

/// Weekly expected harvest for one crop, the recorded-demand reference, and
/// the weeks with harvests listed underneath — each opening its plantings.
class _HarvestCurveCard extends StatelessWidget {
  const _HarvestCurveCard({
    required this.cropId,
    required this.projection,
    required this.declarations,
    required this.selected,
  });

  final String cropId;
  final List<HarvestPeak> projection;
  final List<CropDeclaration> declarations;
  final SaturationResult? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = CropCatalog.nameFor(cropId);
    final window = HarvestSyncEngine.projectionWindow(
      weeks: _SupplyProjectionScreenState._weeks,
    );
    final scope = DeclarationScope.standing(
      cropId: cropId,
      harvestWindow: window,
    );
    final tally = scope.tally(declarations);
    final r = selected;
    // The recorded demand for the saturation window, spread evenly over its
    // days and shown per week. Only drawn when demand is on record.
    final weeklyDemand =
        r != null && r.isRated ? r.demandTons * 7 / r.window.days : null;
    final weeksWithHarvest =
        projection.where((p) => !p.supply.isEmpty).toList();

    return SectionCard(
      title:
          '$name — ${_SupplyProjectionScreenState._weeks}-week harvest curve',
      subtitle: 'Expected harvest per week (standing plantings) vs. recorded '
          'demand',
      icon: Icons.stacked_line_chart,
      trailing: r?.level == null
          ? const NotRatedChip()
          : StatusChip.saturation(r!.level!, dense: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tally.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No standing $name planting is expected to harvest between '
                '${Fmt.date(window.start)} and ${Fmt.date(window.end)}.',
                style: theme.textTheme.bodySmall,
              ),
            )
          else
            SupplyLineChart(series: projection, demandTons: weeklyDemand),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 16,
            runSpacing: 4,
            children: [
              const _Legend(color: AppColors.primary, label: 'Weekly supply'),
              if (weeklyDemand != null)
                const _Legend(
                  color: AppColors.riskHigh,
                  label: 'Recorded demand, weekly average',
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            weeklyDemand == null
                ? 'No demand is on record for $name, so there is no demand '
                    'line. Nothing is estimated in its place.'
                : 'Demand line = ${Fmt.tons(r!.demandTons)} recorded for '
                    '${r.window.days} days ÷ ${r.window.days} × 7 = '
                    '${Fmt.tons(weeklyDemand)} a week.',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('projection-view-plantings'),
            onPressed: () => openDeclarationBreakdown(
              context,
              title: '$name harvests, ${Fmt.dateShort(window.start)} – '
                  '${Fmt.dateShort(window.end)}',
              scope: scope,
              identity: FarmerIdentity.named,
            ),
            icon: const Icon(Icons.list_alt, size: 18),
            label: Text(
              'View the ${tally.declarationCount} '
              'planting${tally.declarationCount == 1 ? '' : 's'} '
              '(${tally.farmerCount} '
              'farmer${tally.farmerCount == 1 ? '' : 's'})',
            ),
          ),
          if (weeksWithHarvest.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final p in weeksWithHarvest)
              ListTile(
                key: ValueKey(
                  'projection-week-${p.weekStart.toIso8601String()}',
                ),
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  p.isCongested ? Icons.event_busy : Icons.event_available,
                  color: p.isCongested ? AppColors.riskHigh : AppColors.primary,
                ),
                title: Text(
                  '${p.weekLabel}: ${Fmt.dateShort(p.week.start)} – '
                  '${Fmt.dateShort(p.week.end)}',
                ),
                subtitle: Text(
                  '${Fmt.tons(p.volumeTons)} • '
                  '${p.farmerCount} farmer${p.farmerCount == 1 ? '' : 's'}'
                  '${p.isCongested ? ' • congested' : ''}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openDeclarationBreakdown(
                  context,
                  title: '$name harvests, ${p.weekLabel}',
                  scope: p.scope,
                  identity: FarmerIdentity.named,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SaturationDetailCard extends StatelessWidget {
  const _SaturationDetailCard({required this.result});
  final SaturationResult result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final level = r.level;
    final index = r.index;
    final color = level == null ? AppColors.notRated : _saturationColor(level);
    final theme = Theme.of(context);
    return SectionCard(
      title: 'Market saturation index',
      subtitle: 'Next ${r.window.days} days • tap for the records',
      icon: Icons.balance,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openSaturationBreakdown(
        context,
        cropId: r.cropId,
        identity: FarmerIdentity.named,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                index == null ? 'Not rated' : index.toStringAsFixed(2),
                style: TextStyle(
                  fontSize: index == null ? 24 : 34,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  index == null
                      ? 'Expected supply ${Fmt.tons(r.expectedSupplyTons)} from '
                          '${r.farmerCount} farmer${r.farmerCount == 1 ? '' : 's'}. '
                          'No cooperative has recorded demand for '
                          '${r.cropName} in this period, so it is not rated.'
                      : 'Supply ${Fmt.tons(r.expectedSupplyTons)} ÷ recorded '
                          'demand ${Fmt.tons(r.demandTons)}. '
                          '${(r.surplusTons ?? 0) > 0 ? 'Projected surplus ${Fmt.tons(r.surplusTons!)} — plan buy-back or alternative markets.' : 'Supply is within recorded demand.'}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
          if (index != null) ...[
            const SizedBox(height: 10),
            RatioBar(value: index / 2, color: color, height: 12),
          ],
        ],
      ),
    );
  }
}

/// Colour for a saturation band — shared by the table and both heat maps.
Color _saturationColor(SaturationLevel level) => switch (level) {
      SaturationLevel.low => AppColors.riskLow,
      SaturationLevel.moderate => AppColors.riskModerate,
      SaturationLevel.high => AppColors.riskHigh,
    };

/// The full saturation picture as a real table: supply, the recorded demand
/// it is divided by, the index, and how many farmers and plantings the
/// supply comes from. Tapping a row opens those records.
class _SaturationTable extends StatefulWidget {
  const _SaturationTable({required this.results});
  final List<SaturationResult> results;

  @override
  State<_SaturationTable> createState() => _SaturationTableState();
}

class _SaturationTableState extends State<_SaturationTable> {
  int _sortColumn = 3; // index
  bool _ascending = false;

  /// Unrated crops sort after rated ones whichever way the column runs.
  static int _compareNullable(double? a, double? b, bool ascending) {
    if (a == null && b == null) return 0;
    if (a == null) return ascending ? 1 : -1;
    if (b == null) return ascending ? -1 : 1;
    return a.compareTo(b);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [...widget.results];
    rows.sort((a, b) {
      final cmp = switch (_sortColumn) {
        0 => a.cropName.compareTo(b.cropName),
        1 => a.expectedSupplyTons.compareTo(b.expectedSupplyTons),
        2 => _compareNullable(
            a.demand.isRecorded ? a.demandTons : null,
            b.demand.isRecorded ? b.demandTons : null,
            _ascending,
          ),
        4 => a.farmerCount.compareTo(b.farmerCount),
        5 => a.contributingDeclarations.compareTo(b.contributingDeclarations),
        _ => _compareNullable(a.index, b.index, _ascending),
      };
      return _ascending ? cmp : -cmp;
    });

    void onSort(int column, bool ascending) => setState(() {
          _sortColumn = column;
          _ascending = ascending;
        });

    return SectionCard(
      title: 'All crops — saturation overview',
      subtitle: 'Expected supply ÷ recorded demand, next '
          '${widget.results.isEmpty ? SaturationEngine.defaultWindowDays : widget.results.first.window.days} '
          'days. Tap a row for its records.',
      icon: Icons.table_rows,
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          sortColumnIndex: _sortColumn,
          sortAscending: _ascending,
          showCheckboxColumn: false,
          headingRowHeight: 40,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 52,
          columnSpacing: 22,
          columns: [
            DataColumn(label: const Text('Crop'), onSort: onSort),
            DataColumn(
              label: const Text('Supply'),
              numeric: true,
              onSort: onSort,
            ),
            DataColumn(
              label: const Text('Demand'),
              numeric: true,
              onSort: onSort,
            ),
            DataColumn(
              label: const Text('Index'),
              numeric: true,
              onSort: onSort,
            ),
            DataColumn(
              label: const Text('Farmers'),
              numeric: true,
              tooltip: 'Distinct farmers with a counted planting',
              onSort: onSort,
            ),
            DataColumn(
              label: const Text('Plantings'),
              numeric: true,
              tooltip: 'Crop declarations counted',
              onSort: onSort,
            ),
            const DataColumn(label: Text('Risk')),
          ],
          rows: [
            for (final r in rows)
              DataRow(
                key: ValueKey('saturation-table-${r.cropId}'),
                onSelectChanged: (_) => openSaturationBreakdown(
                  context,
                  cropId: r.cropId,
                  identity: FarmerIdentity.named,
                ),
                cells: [
                  DataCell(
                    Text(
                      r.cropName,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  DataCell(Text(Fmt.tons(r.expectedSupplyTons))),
                  DataCell(
                    Tooltip(
                      message: r.demand.provenance,
                      child: Text(
                        r.demand.isRecorded
                            ? Fmt.tons(r.demandTons)
                            : 'Not recorded',
                        style: r.demand.isRecorded
                            ? null
                            : TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontStyle: FontStyle.italic,
                              ),
                      ),
                    ),
                  ),
                  DataCell(
                    Text(
                      r.index == null ? '—' : r.index!.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: r.level == null
                            ? AppColors.notRated
                            : _saturationColor(r.level!),
                      ),
                    ),
                  ),
                  DataCell(Text('${r.farmerCount}')),
                  DataCell(Text('${r.contributingDeclarations}')),
                  DataCell(
                    r.level == null
                        ? const NotRatedChip()
                        : StatusChip.saturation(r.level!, dense: true),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Crop × month saturation — where a glut is building, and when.
///
/// A single index for "right now" hides the shape of the problem: five farmers
/// harvesting in the same week is a very different situation from the same
/// tonnage spread over a quarter. Each cell opens that month's plantings.
class _MonthlyHeatmap extends ConsumerWidget {
  const _MonthlyHeatmap();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final matrixAsync = ref.watch(saturationMatrixProvider);

    return SectionCard(
      title: 'Saturation by month',
      subtitle: 'Expected supply ÷ demand recorded for each month, next 12 '
          'months. Tap a cell for its plantings.',
      icon: Icons.calendar_view_month,
      child: AsyncValueView(
        value: matrixAsync,
        onRetry: () => ref.invalidate(saturationMatrixProvider),
        loading: const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (matrix) {
          if (matrix.isEmpty) {
            return const Text('No crops or months to show.');
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HeatmapGrid(
                rowLabels: [
                  for (final id in matrix.cropIds) CropCatalog.nameFor(id),
                ],
                columnLabels: [
                  for (final m in matrix.months) Fmt.monthShort(m),
                ],
                cellWidth: 50,
                cellBuilder: (r, c) {
                  final cell = matrix.at(matrix.cropIds[r], matrix.months[c]);
                  if (cell == null) return null;
                  final name = CropCatalog.nameFor(cell.cropId);
                  final month = Fmt.monthShort(DateTime(cell.year, cell.month));
                  final level = cell.level;
                  if (level == null) {
                    return HeatmapCell(
                      value: cell.supplyTons,
                      color: cell.supplyTons <= 0
                          ? Colors.blueGrey
                          : AppColors.notRated,
                      label: cell.supplyTons <= 0 ? '—' : 'n/r',
                      tooltip: '$name $month: ${Fmt.tons(cell.supplyTons)} '
                          'supply; no demand on record (not rated)',
                    );
                  }
                  return HeatmapCell(
                    value: cell.index!,
                    color: _saturationColor(level),
                    label: cell.index!.toStringAsFixed(1),
                    tooltip: '$name $month: ${Fmt.tons(cell.supplyTons)} '
                        'supply vs ${Fmt.tons(cell.demandTons)} recorded '
                        'demand',
                  );
                },
                onCellTap: (r, c) {
                  final cell = matrix.at(matrix.cropIds[r], matrix.months[c]);
                  if (cell == null) return;
                  openDeclarationBreakdown(
                    context,
                    title: '${CropCatalog.nameFor(cell.cropId)} harvests, '
                        '${Fmt.monthYear(cell.monthWindow.start)}',
                    scope: cell.scope,
                    identity: FarmerIdentity.named,
                  );
                },
              ),
              const SizedBox(height: 12),
              HeatmapLegend(
                entries: [
                  for (final l in SaturationLevel.values)
                    (label: l.label, color: _saturationColor(l)),
                  (
                    label: 'n/r: no demand on record',
                    color: AppColors.notRated,
                  ),
                  (label: '—: no supply, no demand', color: Colors.blueGrey),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Crop × barangay planted volume — where planting is concentrated. Each
/// cell is `DeclarationScope.standing(cropId:, barangay:)`'s expected yield
/// and opens exactly those plantings.
class _BarangayHeatmap extends ConsumerWidget {
  const _BarangayHeatmap();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supplyAsync = ref.watch(supplyByBarangayProvider);

    return SectionCard(
      title: 'Planting concentration',
      subtitle: 'Expected harvest (tons) of standing plantings by barangay, '
          'any harvest date. Tap a cell for its plantings.',
      icon: Icons.map_outlined,
      child: AsyncValueView(
        value: supplyAsync,
        onRetry: () => ref.invalidate(supplyByBarangayProvider),
        loading: const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (byBarangay) {
          if (byBarangay.isEmpty) {
            return const EmptyState(
              icon: Icons.map_outlined,
              title: 'No standing plantings',
              message: 'No crop declaration with status Growing is on record.',
            );
          }

          final barangays = byBarangay.keys.toList()..sort();
          final cropIds = <String>{
            ...CropCatalog.crops.map((c) => c.id),
            for (final row in byBarangay.values) ...row.keys,
          }.toList();

          // Scale colour intensity against the single heaviest concentration.
          var peak = 0.0;
          for (final row in byBarangay.values) {
            for (final v in row.values) {
              if (v > peak) peak = v;
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HeatmapGrid(
                rowLabels: barangays,
                columnLabels: [
                  for (final id in cropIds) CropCatalog.nameFor(id),
                ],
                cellBuilder: (r, c) {
                  final tons = byBarangay[barangays[r]]?[cropIds[c]] ?? 0;
                  if (tons <= 0) return null;
                  final share = peak <= 0 ? 0.0 : tons / peak;
                  return HeatmapCell(
                    value: tons,
                    color: share > 0.66
                        ? AppColors.riskHigh
                        : share > 0.33
                            ? AppColors.riskModerate
                            : AppColors.riskLow,
                    label: Fmt.number(tons),
                    tooltip: '${CropCatalog.nameFor(cropIds[c])} in '
                        '${barangays[r]}: ${Fmt.tons(tons)} expected',
                  );
                },
                onCellTap: (r, c) {
                  final tons = byBarangay[barangays[r]]?[cropIds[c]] ?? 0;
                  if (tons <= 0) return;
                  openDeclarationBreakdown(
                    context,
                    title: '${CropCatalog.nameFor(cropIds[c])} in '
                        '${barangays[r]}',
                    scope: DeclarationScope.standing(
                      cropId: cropIds[c],
                      barangay: barangays[r],
                    ),
                    identity: FarmerIdentity.named,
                  );
                },
              ),
              const SizedBox(height: 12),
              HeatmapLegend(
                entries: [
                  (label: 'Light', color: AppColors.riskLow),
                  (label: 'Moderate', color: AppColors.riskModerate),
                  (label: 'Heavy', color: AppColors.riskHigh),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
