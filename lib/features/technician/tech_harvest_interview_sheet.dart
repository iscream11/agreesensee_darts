import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/bagsakan.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';
import '../../providers/data_providers.dart';
import 'tech_bagsakan_screen.dart';

/// Sheet for a Technician or MAO to record a farmer's past harvest and where
/// it was sold ("Gn Bagsak" / "Last nga anihan") from an interview.
///
/// Every field starts empty and must be answered: the crop, area, volume,
/// price, date, and where it went. Nothing is pre-filled with a typical value,
/// and no farm or bagsakan is assumed — if the farmer has no farm on record,
/// the technician records its actual size and location first.
Future<void> showRecordPastHarvestSheet(
  BuildContext context,
  WidgetRef ref, {
  required Profile farmer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RecordHarvestInterviewSheet(farmer: farmer),
  );
}

class _RecordHarvestInterviewSheet extends ConsumerStatefulWidget {
  const _RecordHarvestInterviewSheet({required this.farmer});
  final Profile farmer;

  @override
  ConsumerState<_RecordHarvestInterviewSheet> createState() =>
      _RecordHarvestInterviewSheetState();
}

class _RecordHarvestInterviewSheetState
    extends ConsumerState<_RecordHarvestInterviewSheet> {
  final _formKey = GlobalKey<FormState>();
  final _area = TextEditingController();
  final _yieldKg = TextEditingController();
  final _price = TextEditingController();
  final _buyer = TextEditingController();
  final _notes = TextEditingController();

  // Only used when the farmer has no farm on record.
  final _newFarmArea = TextEditingController();
  String? _newFarmBarangay;

  String? _farmId;
  String? _cropId;
  SalesChannel? _channel;
  String? _bagsakanId;
  DateTime? _harvestDate;
  bool _saving = false;
  bool _dateMissing = false;

  @override
  void initState() {
    super.initState();
    _newFarmBarangay = widget.farmer.barangay != null &&
            AppConstants.barangays.contains(widget.farmer.barangay)
        ? widget.farmer.barangay
        : null;
  }

  @override
  void dispose() {
    _area.dispose();
    _yieldKg.dispose();
    _price.dispose();
    _buyer.dispose();
    _notes.dispose();
    _newFarmArea.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) =>
      double.parse(c.text.trim().replaceAll(',', ''));

  Future<void> _save(List<Farm> farms) async {
    final valid = _formKey.currentState!.validate();
    setState(() => _dateMissing = _harvestDate == null);
    if (!valid || _harvestDate == null) return;

    setState(() => _saving = true);
    try {
      final actions = ref.read(appActionsProvider);
      final Farm farm;
      if (farms.isEmpty) {
        farm = await actions.saveFarm(Farm(
          id: IdGen.uuid(),
          ownerId: widget.farmer.id,
          barangay: _newFarmBarangay!,
          totalAreaHa: _num(_newFarmArea),
          createdAt: DateTime.now(),
        ));
      } else {
        farm = farms.firstWhere((f) => f.id == _farmId);
      }

      await actions.recordPastHarvestForFarmer(
        farmer: widget.farmer,
        farm: farm,
        cropId: _cropId!,
        areaHa: _num(_area),
        actualYieldKg: _num(_yieldKg),
        actualPricePerKg: _num(_price),
        harvestedOn: _harvestDate!,
        channel: _channel!,
        bagsakanId: _channel == SalesChannel.bagsakan ? _bagsakanId : null,
        buyerName: _channel == SalesChannel.bagsakan ||
                _buyer.text.trim().isEmpty
            ? null
            : _buyer.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      );

      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Recorded ${CropCatalog.nameFor(_cropId!)} harvest '
                'for ${widget.farmer.fullName}.'),
          ),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Could not save harvest record: $e'),
              backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    final farmsAsync = ref.watch(farmsForFarmerProvider(widget.farmer.id));
    final farms = farmsAsync.valueOrNull;

    if (farms == null) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (farms.length == 1) _farmId ??= farms.first.id;
    Farm? selectedFarm;
    for (final f in farms) {
      if (f.id == _farmId) selectedFarm = f;
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Record Harvest & Drop-off (Gn Bagsak)',
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                'Farmer: ${widget.farmer.fullName} '
                '(Brgy. ${widget.farmer.barangay ?? 'not recorded'}). Enter '
                'what the farmer reports; leave nothing to guesswork.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),

              // ── Farm ──
              if (farms.isEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.riskModerate.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'This farmer has no farm on record. Record the farm the '
                    'harvest came from first.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: AppTextField(
                        label: 'Farm area (ha)',
                        controller: _newFarmArea,
                        prefixIcon: Icons.crop_landscape,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        validator: (v) =>
                            Validators.positiveNumber(v, field: 'Farm area'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppDropdown<String>(
                        label: 'Farm barangay',
                        value: _newFarmBarangay,
                        items: AppConstants.barangays,
                        itemLabel: (b) => b,
                        validator: (v) =>
                            v == null ? 'Choose the barangay' : null,
                        onChanged: (v) =>
                            setState(() => _newFarmBarangay = v),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ] else if (farms.length > 1) ...[
                AppDropdown<String>(
                  label: 'Farm',
                  value: _farmId,
                  prefixIcon: Icons.landscape_outlined,
                  items: farms.map((f) => f.id).toList(),
                  itemLabel: (id) => farms.firstWhere((f) => f.id == id).label,
                  validator: (v) => v == null ? 'Choose the farm' : null,
                  onChanged: (v) => setState(() => _farmId = v),
                ),
                const SizedBox(height: 12),
              ] else
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('Farm: ${farms.first.label}',
                      style: theme.textTheme.labelLarge),
                ),

              // ── Crop & volumes ──
              AppDropdown<String>(
                label: 'Harvested crop',
                value: _cropId,
                prefixIcon: Icons.eco,
                items: CropCatalog.crops.map((c) => c.id).toList(),
                itemLabel: CropCatalog.nameFor,
                validator: (v) => v == null ? 'Choose the crop' : null,
                onChanged: (v) => setState(() => _cropId = v),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Area harvested (ha)',
                      controller: _area,
                      prefixIcon: Icons.crop_landscape,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: AppTextField.decimal,
                      validator: (v) {
                        final e = Validators.positiveNumber(v, field: 'Area');
                        if (e != null) return e;
                        final limit = selectedFarm?.totalAreaHa ??
                            double.tryParse(_newFarmArea.text.trim());
                        final area =
                            double.parse(v!.trim().replaceAll(',', ''));
                        if (limit != null && limit > 0 && area > limit) {
                          return 'More than the farm (${Fmt.area(limit)})';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Volume harvested (kg)',
                      controller: _yieldKg,
                      prefixIcon: Icons.scale,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: AppTextField.decimal,
                      validator: (v) =>
                          Validators.positiveNumber(v, field: 'Volume'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Price received (₱/kg)',
                controller: _price,
                prefixIcon: Icons.sell_outlined,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: AppTextField.decimal,
                validator: (v) => Validators.positiveNumber(v, field: 'Price'),
              ),
              const SizedBox(height: 12),
              AppDateField(
                label: 'Harvest / drop-off date',
                value: _harvestDate,
                lastDate: DateTime.now(),
                onChanged: (d) => setState(() {
                  _harvestDate = d;
                  _dateMissing = false;
                }),
              ),
              if (_dateMissing)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text('Enter the harvest date',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.error)),
                ),
              const SizedBox(height: 12),

              // ── Where it went ──
              SalesChannelFields(
                channel: _channel,
                bagsakanId: _bagsakanId,
                bagsakans: bagsakans,
                buyer: _buyer,
                onChannel: (v) => setState(() => _channel = v),
                onBagsakan: (v) => setState(() => _bagsakanId = v),
                onAddBagsakan: () async {
                  final added = await showBagsakanFormSheet(context, ref);
                  if (added != null && mounted) {
                    setState(() => _bagsakanId = added.id);
                  }
                },
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Interview notes (optional)',
                controller: _notes,
                maxLines: 2,
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : () => _save(farms),
                icon: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check),
                label: const Text('Save Harvest Record'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sales-channel picker shared by the harvest and registration sheets: the
/// channel is always chosen explicitly, and a bagsakan is required only when
/// the harvest went to one.
class SalesChannelFields extends StatelessWidget {
  const SalesChannelFields({
    super.key,
    required this.channel,
    required this.bagsakanId,
    required this.bagsakans,
    required this.buyer,
    required this.onChannel,
    required this.onBagsakan,
    required this.onAddBagsakan,
  });

  final SalesChannel? channel;
  final String? bagsakanId;
  final List<Bagsakan> bagsakans;
  final TextEditingController buyer;
  final ValueChanged<SalesChannel?> onChannel;
  final ValueChanged<String?> onBagsakan;
  final VoidCallback onAddBagsakan;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppDropdown<SalesChannel>(
          label: 'Where was it sold?',
          value: channel,
          prefixIcon: Icons.alt_route,
          items: SalesChannel.values,
          itemLabel: (c) => c.label,
          validator: (v) => v == null ? 'Choose where it went' : null,
          onChanged: onChannel,
        ),
        if (channel == SalesChannel.bagsakan) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: bagsakans.isEmpty
                    ? const Text('No bagsakan registered yet — tap + to add '
                        'the one the farmer named.')
                    : AppDropdown<String>(
                        // Rebuilt when a new bagsakan is added so the
                        // selection shown is the selection saved.
                        key: ValueKey('bagsakan-$bagsakanId'),
                        label: 'Which bagsakan?',
                        value: bagsakanId,
                        prefixIcon: Icons.storefront,
                        items: [for (final b in bagsakans) b.id],
                        itemLabel: (id) => bagsakans
                            .firstWhere((b) => b.id == id)
                            .name,
                        validator: (v) =>
                            v == null ? 'Choose the bagsakan' : null,
                        onChanged: onBagsakan,
                      ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Add the bagsakan the farmer named',
                icon: const Icon(Icons.add_business),
                onPressed: onAddBagsakan,
              ),
            ],
          ),
        ] else if (channel != null &&
            channel != SalesChannel.ownConsumption) ...[
          const SizedBox(height: 12),
          AppTextField(
            label: 'Buyer name (optional)',
            controller: buyer,
            prefixIcon: Icons.person_outline,
          ),
        ],
      ],
    );
  }
}

