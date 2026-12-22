import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/form_fields.dart';
import '../../core/widgets/metric_tile.dart';
import '../../core/widgets/section_card.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/bagsakan.dart';
import '../../models/enums.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';
import '../shared/bagsakan_sale_sheet.dart';
import '../shared/bagsakan_supply_widgets.dart';
import 'tech_farmer_workspace_screen.dart';

/// Technician / MAO screen for managing Bagsakan (trading post) hubs and
/// inspecting per-bagsakan Demand vs. Farmer Supply + Recorded Deliveries.
///
/// Only Technicians and MAO staff can register or edit a Bagsakan based on
/// farmer interviews, preventing free-text duplicates and ensuring accurate
/// aggregation across cropping cycles.
class TechBagsakanScreen extends ConsumerStatefulWidget {
  const TechBagsakanScreen({super.key});

  @override
  ConsumerState<TechBagsakanScreen> createState() => _TechBagsakanScreenState();
}

class _TechBagsakanScreenState extends ConsumerState<TechBagsakanScreen> {
  String? _selectedCropFilter;

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(bagsakanSaturationProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bagsakan Demand vs. Supply'),
        actions: [
          IconButton(
            tooltip: 'Add Bagsakan',
            icon: const Icon(Icons.add_business_outlined),
            onPressed: () => showBagsakanFormSheet(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'tech-bagsakan-fab',
        onPressed: () => showBagsakanFormSheet(context, ref),
        icon: const Icon(Icons.add_business),
        label: const Text('Add Bagsakan'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(bagsakansProvider);
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(allProductionReportsProvider);
          ref.invalidate(bagsakanSaturationProvider);
        },
        child: AsyncValueView(
          value: summariesAsync,
          onRetry: () => ref.invalidate(bagsakanSaturationProvider),
          data: (summaries) {
            if (summaries.isEmpty) {
              return EmptyState(
                icon: Icons.storefront_outlined,
                title: 'No Bagsakan hubs registered yet',
                message:
                    'Add a Bagsakan based on your farmer interviews (e.g. where '
                    'farmers delivered during their last harvest) to compare '
                    'market demand against farmer supply.',
                actionLabel: 'Add first Bagsakan',
                onAction: () => showBagsakanFormSheet(context, ref),
              );
            }

            final totalExpected = summaries.fold<double>(
              0,
              (s, b) => s + b.totalExpectedSupplyTons,
            );
            final totalDemand = summaries.fold<double>(
              0,
              (s, b) => s + b.totalDemandTons,
            );
            final totalDelivered = summaries.fold<double>(
              0,
              (s, b) => s + b.totalDeliveredTons,
            );

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                MetricGrid(
                  columns: 3,
                  children: [
                    MetricTile(
                      label: 'Expected supply',
                      value: Fmt.weightTons(totalExpected),
                      icon: Icons.agriculture,
                      color: AppColors.primary,
                      caption: 'next 90d cycle',
                    ),
                    MetricTile(
                      label: 'Bagsakan demand',
                      value: Fmt.weightTons(totalDemand),
                      icon: Icons.storefront,
                      color: AppColors.info,
                      caption: 'recorded • ${summaries.length} trading posts',
                    ),
                    MetricTile(
                      label: 'Recorded bagsak',
                      value: Fmt.weightTons(totalDelivered),
                      icon: Icons.local_shipping_outlined,
                      color: AppColors.secondary,
                      caption: 'actual deliveries',
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _CropFilterBar(
                  selectedCropId: _selectedCropFilter,
                  onSelected: (cropId) =>
                      setState(() => _selectedCropFilter = cropId),
                ),
                const SizedBox(height: 12),
                for (final summary in summaries) ...[
                  _BagsakanSummaryCard(
                    summary: summary,
                    cropFilter: _selectedCropFilter,
                    onEdit: () => showBagsakanFormSheet(
                      context,
                      ref,
                      existing: summary.bagsakan,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CropFilterBar extends StatelessWidget {
  const _CropFilterBar({
    required this.selectedCropId,
    required this.onSelected,
  });

  final String? selectedCropId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: const Text('All Crops'),
              selected: selectedCropId == null,
              onSelected: (_) => onSelected(null),
            ),
          ),
          for (final crop in CropCatalog.crops)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(crop.name),
                selected: selectedCropId == crop.id,
                onSelected: (_) =>
                    onSelected(selectedCropId == crop.id ? null : crop.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _BagsakanSummaryCard extends StatelessWidget {
  const _BagsakanSummaryCard({
    required this.summary,
    required this.onEdit,
    this.cropFilter,
  });

  final BagsakanSaturationSummary summary;
  final String? cropFilter;
  final VoidCallback onEdit;

  Color _colorFor(SaturationLevel level) => switch (level) {
    SaturationLevel.low => AppColors.success,
    SaturationLevel.moderate => AppColors.riskModerate,
    SaturationLevel.high => AppColors.riskHigh,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = summary.bagsakan;
    final rows = cropFilter == null
        ? summary.byCrop
        : summary.byCrop.where((c) => c.cropId == cropFilter).toList();

    final lowCrops = summary.lowSupplyCrops;
    final highCrops = summary.oversuppliedCrops;

    return SectionCard(
      title: b.name,
      subtitle:
          'Brgy. ${b.barangay}'
          '${b.contactPerson != null ? ' • ${b.contactPerson}' : ''}',
      icon: Icons.storefront,
      trailing: IconButton(
        tooltip: 'Edit Bagsakan & Demand',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.edit_outlined, size: 18),
        onPressed: onEdit,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (summary.hasRecordedDemand)
                  StatusChip.saturation(summary.overallLevel, dense: true),
                Text(
                  summary.hasRecordedDemand
                      ? '${Fmt.weightTons(summary.comparableSupplyTons)} expected / '
                            '${Fmt.weightTons(summary.totalDemandTons)} recorded demand'
                      : 'No demand recorded yet — edit to add it',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          // Advisory banner for what can still be planted without oversupplying
          if (lowCrops.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.success.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.check_circle,
                    size: 16,
                    color: AppColors.success,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Okay magtanom subong (low supply vs. demand): '
                      '${lowCrops.map((c) => '${c.cropName} (${Fmt.weightTons(c.remainingDemandTons)} needed)').join(', ')}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.success,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (highCrops.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: AppColors.riskHigh.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.riskHigh.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: AppColors.riskHigh,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Possible oversupply next harvest: '
                      '${highCrops.map((c) => '${c.cropName} (${Fmt.weightTons(c.expectedSupplyTons)} / ${Fmt.weightTons(c.demandTons)})').join(', ')}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.riskHigh,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          for (final c in rows)
            // Each crop opens the farmers and records its figures add up from.
            InkWell(
              key: ValueKey('bagsakan-crop-row-${b.id}-${c.cropId}'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => openBagsakanSupply(
                context,
                bagsakanId: b.id,
                cropId: c.cropId,
                onOpenFarmer: openFarmerWorkspace,
              ),
              child: !c.demandRecorded
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${c.cropName} '
                              '(${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'} expected)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Text(
                            '${Fmt.weightTons(c.expectedSupplyTons)} / demand not recorded'
                            '${c.deliveredSupplyTons > 0 ? ' • bagsak ${Fmt.weightTons(c.deliveredSupplyTons)}' : ''}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${c.cropName} '
                                  '(${c.farmerCount} farmer${c.farmerCount == 1 ? '' : 's'} expected)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${Fmt.weightTons(c.expectedSupplyTons)} / ${Fmt.weightTons(c.demandTons)} demand',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _colorFor(c.level),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          RatioBar(
                            value: (c.index / 1.5).clamp(0.0, 1.0),
                            color: _colorFor(c.level),
                            height: 8,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 8,
                            runSpacing: 2,
                            children: [
                              Text(
                                c.level == SaturationLevel.low
                                    ? 'Low supply — ${Fmt.weightTons(c.remainingDemandTons)} demand open'
                                    : c.level == SaturationLevel.high
                                    ? 'Oversupply risk (+${Fmt.weightTons(c.surplusTons)} surplus)'
                                    : 'Near demand balance (${(c.index * 100).round()}%)',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: _colorFor(c.level),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'Recorded bagsak: ${Fmt.weightTons(c.deliveredSupplyTons)}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
            ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: ValueKey('bagsakan-records-${b.id}'),
                onPressed: () => openBagsakanSupply(
                  context,
                  bagsakanId: b.id,
                  cropId: cropFilter,
                  onOpenFarmer: openFarmerWorkspace,
                ),
                icon: const Icon(Icons.groups_outlined, size: 18),
                label: Text(
                  'View ${summary.farmerCount} farmer'
                  '${summary.farmerCount == 1 ? '' : 's'} & records',
                ),
              ),
              // This bagsakan's own sale form: deducts from the farmer's
              // available yield, which every bagsakan shares.
              TextButton.icon(
                key: ValueKey('bagsakan-record-sale-${b.id}'),
                onPressed: () => showBagsakanSaleSheet(context, bagsakan: b),
                icon: const Icon(Icons.point_of_sale_outlined, size: 18),
                label: const Text('Record farmer sale'),
              ),
            ],
          ),
          if (b.notes != null && b.notes!.isNotEmpty) ...[
            const Divider(height: 18),
            Text(
              b.notes!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Opens the sheet for a Technician or MAO to add or edit a [Bagsakan] based on
/// farmer interviews (including per-crop demand capacity).
Future<Bagsakan?> showBagsakanFormSheet(
  BuildContext context,
  WidgetRef ref, {
  Bagsakan? existing,
}) {
  return showModalBottomSheet<Bagsakan>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _BagsakanFormSheet(existing: existing),
  );
}

class _BagsakanFormSheet extends ConsumerStatefulWidget {
  const _BagsakanFormSheet({this.existing});
  final Bagsakan? existing;

  @override
  ConsumerState<_BagsakanFormSheet> createState() => _BagsakanFormSheetState();
}

class _BagsakanFormSheetState extends ConsumerState<_BagsakanFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _contactPerson;
  late final TextEditingController _contactNumber;
  late final TextEditingController _notes;
  late final Map<String, TextEditingController> _cropControllers;
  String? _barangay;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _contactPerson = TextEditingController(text: e?.contactPerson ?? '');
    _contactNumber = TextEditingController(text: e?.contactNumber ?? '');
    _notes = TextEditingController(text: e?.notes ?? '');
    _barangay = e?.barangay;

    // Only figures a technician actually recorded are shown; a blank field
    // means "not recorded" and is saved as such, never as a default.
    _cropControllers = {
      for (final crop in CropCatalog.crops)
        crop.id: TextEditingController(
          text: e != null && e.hasRecordedDemandFor(crop.id)
              ? _trimTons(e.cropDemandTons[crop.id]!)
              : '',
        ),
    };
  }

  static String _trimTons(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  String? _validateDemand(String? v, String cropName) {
    final s = (v ?? '').trim().replaceAll(',', '');
    if (s.isEmpty) return null; // not recorded
    final n = double.tryParse(s);
    if (n == null) return 'Enter a number or leave blank';
    if (n < 0) return '$cropName demand cannot be negative';
    return null;
  }

  @override
  void dispose() {
    _name.dispose();
    _contactPerson.dispose();
    _contactNumber.dispose();
    _notes.dispose();
    for (final c in _cropControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final cropDemand = <String, double>{};
      var totalCapacity = 0.0;
      for (final entry in _cropControllers.entries) {
        final tons =
            double.tryParse(entry.value.text.replaceAll(',', '')) ?? 0.0;
        if (tons > 0) {
          cropDemand[entry.key] = tons;
          totalCapacity += tons;
        }
      }
      // Capacity is the sum of what was recorded; with nothing recorded it is
      // 0 (unknown), not a made-up default.
      final currentProfile = ref.read(currentProfileProvider);
      final bagsakan = Bagsakan(
        id: widget.existing?.id ?? IdGen.uuid(),
        name: _name.text.trim(),
        barangay: _barangay!,
        contactPerson: _contactPerson.text.trim().isEmpty
            ? null
            : _contactPerson.text.trim(),
        contactNumber: _contactNumber.text.trim().isEmpty
            ? null
            : _contactNumber.text.trim(),
        capacityTons: totalCapacity,
        cropDemandTons: cropDemand,
        createdBy: widget.existing?.createdBy ?? currentProfile?.id,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        createdAt: widget.existing?.createdAt ?? DateTime.now(),
      );

      final saved = await ref.read(appActionsProvider).saveBagsakan(bagsakan);
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not save Bagsakan: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.existing == null
                    ? 'Add Bagsakan (from Farmer Interview)'
                    : 'Edit Bagsakan & Crop Demand',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Only Technicians and MAO can register a Bagsakan so farmer '
                'drop-offs aggregate cleanly.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              AppTextField(
                label: 'Bagsakan / Trading Post Name',
                controller: _name,
                prefixIcon: Icons.storefront,
                hint: 'e.g. Tubungan Municipal Bagsakan, Leon Bagsakan',
                validator: (v) =>
                    Validators.required(v, field: 'Bagsakan name'),
              ),
              const SizedBox(height: 12),
              AppDropdown<String>(
                label: 'Barangay / Location',
                value: _barangay,
                prefixIcon: Icons.location_on_outlined,
                // A stored location outside the barangay list (e.g. a hub in a
                // neighbouring town) is kept as-is rather than overwritten.
                items: [
                  ...AppConstants.barangays,
                  if (_barangay != null &&
                      !AppConstants.barangays.contains(_barangay))
                    _barangay!,
                ],
                itemLabel: (b) => b,
                validator: (v) => v == null ? 'Choose the location' : null,
                onChanged: (v) => setState(() => _barangay = v),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Contact person (optional)',
                      controller: _contactPerson,
                      prefixIcon: Icons.person_outline,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Contact number (optional)',
                      controller: _contactNumber,
                      prefixIcon: Icons.phone_outlined,
                      keyboardType: TextInputType.phone,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '90-Day Demand Capacity per Crop (Metric Tons)',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'Tons of each crop this bagsakan absorbs per cropping cycle, as '
                'reported in the interview. Leave a crop blank if it was not '
                'reported — it will show as "demand not recorded".',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, constraints) {
                  final maxW = constraints.maxWidth;
                  final colW = maxW > 280 ? (maxW - 10) / 2 : maxW;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final crop in CropCatalog.crops)
                        SizedBox(
                          width: colW,
                          child: AppTextField(
                            label: '${crop.name} (tons)',
                            controller: _cropControllers[crop.id],
                            prefixIcon: Icons.scale,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            inputFormatters: AppTextField.decimal,
                            hint: 'Not recorded',
                            validator: (v) => _validateDemand(v, crop.name),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Interview / market notes (optional)',
                controller: _notes,
                maxLines: 2,
                hint:
                    'e.g. Market days Tuesday & Friday; absorbs upland vegetables',
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  widget.existing == null
                      ? 'Register Bagsakan'
                      : 'Save Changes',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
