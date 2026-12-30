import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logic/available_yield.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/bagsakan.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';
import '../../providers/data_providers.dart';
import '../../repositories/synced_repository.dart';

/// Opens [bagsakan]'s own sale form.
///
/// With [farmerId] the form is for that farmer (a farmer recording their own
/// sale, or a technician inside a farmer's workspace). Without it, a technician
/// picks the farmer first. Returns the kilograms recorded, or null if the form
/// was closed without recording.
Future<double?> showBagsakanSaleSheet(
  BuildContext context, {
  required Bagsakan bagsakan,
  String? farmerId,
}) {
  return showModalBottomSheet<double>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => BagsakanSaleSheet(bagsakan: bagsakan, farmerId: farmerId),
  );
}

/// A bagsakan's form for recording what a farmer sold there.
///
/// It lists every crop with the farmer's available yield in kilograms. Ticking
/// a crop asks for the kilograms sold; submitting records the sale and deducts
/// it from the available yield, which every other bagsakan's form reads too.
class BagsakanSaleSheet extends ConsumerStatefulWidget {
  const BagsakanSaleSheet({super.key, required this.bagsakan, this.farmerId});

  final Bagsakan bagsakan;
  final String? farmerId;

  @override
  ConsumerState<BagsakanSaleSheet> createState() => _BagsakanSaleSheetState();
}

class _BagsakanSaleSheetState extends ConsumerState<BagsakanSaleSheet> {
  final _formKey = GlobalKey<FormState>();
  final _checked = <String>{};
  final _controllers = <String, TextEditingController>{};

  /// One id per submission of this form, so a retry after a dropped connection
  /// returns the first recording instead of deducting twice.
  String _saleGroupId = IdGen.uuid();
  String? _farmerId;
  DateTime _soldOn = DateTime.now();
  bool _saving = false;

  /// After a refused submit, re-check each quantity as it is corrected.
  bool _triedSubmit = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _farmerId = widget.farmerId;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String cropId) =>
      _controllers.putIfAbsent(cropId, TextEditingController.new);

  TextEditingController _priceFor(String cropId) =>
      _controllerFor('price:$cropId');

  double? _price(String cropId) =>
      double.tryParse(_priceFor(cropId).text.replaceAll(',', '').trim());

  double? _quantity(String cropId) =>
      double.tryParse(_controllerFor(cropId).text.replaceAll(',', '').trim());

  void _selectFarmer(String? id) {
    setState(() {
      _farmerId = id;
      _checked.clear();
      for (final c in _controllers.values) {
        c.clear();
      }
      _error = null;
      _saleGroupId = IdGen.uuid();
    });
  }

  void _toggle(String cropId, bool on) {
    setState(() {
      _error = null;
      if (on) {
        _checked.add(cropId);
      } else {
        _checked.remove(cropId);
        _controllerFor(cropId).clear();
        _priceFor(cropId).clear();
      }
    });
  }

  Future<void> _submit(AvailableYield stock) async {
    final farmerId = _farmerId;
    if (farmerId == null) return;
    if (_checked.isEmpty) {
      setState(() => _error = 'Tick at least one crop that was sold.');
      return;
    }
    if (!_formKey.currentState!.validate()) {
      setState(() => _triedSubmit = true);
      return;
    }

    final quantities = {
      for (final cropId in stock.allCrops.map((c) => c.cropId))
        if (_checked.contains(cropId))
          cropId: SaleLine(
            kg: _quantity(cropId)!,
            pricePerKg: _price(cropId) ?? 0,
          ),
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rows = await ref
          .read(appActionsProvider)
          .recordBagsakanSales(
            saleGroupId: _saleGroupId,
            farmerId: farmerId,
            bagsakanId: widget.bagsakan.id,
            soldOn: _soldOn,
            quantities: quantities,
          );
      final total = rows.fold<double>(0, (s, r) => s + r.quantityKg);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Recorded ${_kg(total)} sold at ${widget.bagsakan.name}. '
            'Available yield updated.',
          ),
        ),
      );
      Navigator.of(context).pop(total);
    } on SaleRejected catch (e) {
      // The stock changed since the form opened (another bagsakan recorded a
      // sale): show the fresh figures and let the user correct the quantity.
      if (!mounted) return;
      ref.invalidate(availableYieldProvider(farmerId));
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ServerUnconfirmedException
            ? 'The sale was not recorded: $e'
            : writeErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final b = widget.bagsakan;
    final farmerId = _farmerId;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          autovalidateMode: _triedSubmit
              ? AutovalidateMode.onUserInteraction
              : AutovalidateMode.disabled,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Record sale at ${b.name}',
                key: const ValueKey('bagsakan-sale-title'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Brgy. ${b.barangay} • Tick each crop sold here and enter the '
                'kilograms. They are deducted from the farmer\'s available '
                'yield, which every bagsakan\'s form shares.',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              if (widget.farmerId == null) ...[
                _FarmerPicker(value: farmerId, onChanged: _selectFarmer),
                const SizedBox(height: 12),
              ],
              AppDateField(
                label: 'Sale date',
                value: _soldOn,
                lastDate: DateTime.now(),
                onChanged: (d) => setState(() => _soldOn = d),
              ),
              const SizedBox(height: 16),
              if (farmerId == null)
                Text(
                  'Choose the farmer to see their available yield.',
                  style: theme.textTheme.bodySmall,
                )
              else
                ref
                    .watch(availableYieldProvider(farmerId))
                    .when(
                      loading: () => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (e, _) => Text(
                        'Could not load the yield: $e',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      data: (stock) => _StockForm(
                        stock: stock,
                        checked: _checked,
                        controllerFor: _controllerFor,
                        priceControllerFor: _priceFor,
                        quantityOf: _quantity,
                        onToggle: _toggle,
                        onEdited: () => setState(() => _error = null),
                        error: _error,
                        saving: _saving,
                        onSubmit: () => _submit(stock),
                      ),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FarmerPicker extends ConsumerWidget {
  const _FarmerPicker({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final farmers = [...?ref.watch(allFarmersProvider).valueOrNull]
      ..sort((a, b) => a.fullName.compareTo(b.fullName));
    final byId = <String, Profile>{for (final f in farmers) f.id: f};
    return AppDropdown<String>(
      key: const ValueKey('bagsakan-sale-farmer'),
      label: 'Farmer who sold',
      value: byId.containsKey(value) ? value : null,
      prefixIcon: Icons.person_outline,
      items: farmers.map((f) => f.id).toList(),
      itemLabel: (id) {
        final f = byId[id]!;
        return f.barangay == null || f.barangay!.isEmpty
            ? f.fullName
            : '${f.fullName} (${f.barangay})';
      },
      onChanged: onChanged,
      validator: (v) => v == null ? 'Choose the farmer' : null,
    );
  }
}

class _StockForm extends StatelessWidget {
  const _StockForm({
    required this.stock,
    required this.checked,
    required this.controllerFor,
    required this.priceControllerFor,
    required this.quantityOf,
    required this.onToggle,
    required this.onEdited,
    required this.error,
    required this.saving,
    required this.onSubmit,
  });

  final AvailableYield stock;
  final Set<String> checked;
  final TextEditingController Function(String cropId) controllerFor;
  final TextEditingController Function(String cropId) priceControllerFor;
  final double? Function(String cropId) quantityOf;
  final void Function(String cropId, bool on) onToggle;
  final VoidCallback onEdited;
  final String? error;
  final bool saving;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final crops = stock.allCrops;
    final anyStock = crops.any((c) => c.availableKg > 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Available yield (kg)',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Harvested yield minus losses and everything already sold at any '
          'bagsakan.',
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        if (!anyStock)
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Nothing is available to sell. Stock comes from recorded '
              'harvests: record a harvest first, then its yield shows here.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final c in crops)
          _CropLine(
            stock: c,
            checked: checked.contains(c.cropId),
            controller: controllerFor(c.cropId),
            priceController: priceControllerFor(c.cropId),
            quantity: quantityOf(c.cropId),
            validator: (_) => stock.problemWith(c.cropId, quantityOf(c.cropId)),
            onToggle: (on) => onToggle(c.cropId, on),
            onEdited: onEdited,
          ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('bagsakan-sale-error'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.riskHigh.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.riskHigh.withValues(alpha: 0.3),
              ),
            ),
            child: Text(
              error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.riskHigh,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const ValueKey('bagsakan-sale-submit'),
          onPressed: saving || !anyStock ? null : onSubmit,
          icon: saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.check),
          label: const Text('Record sale & deduct'),
        ),
      ],
    );
  }
}

class _CropLine extends StatelessWidget {
  const _CropLine({
    required this.stock,
    required this.checked,
    required this.controller,
    required this.priceController,
    required this.quantity,
    required this.validator,
    required this.onToggle,
    required this.onEdited,
  });

  final CropStock stock;
  final bool checked;
  final TextEditingController controller;
  final TextEditingController priceController;
  final double? quantity;
  final String? Function(String?) validator;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdited;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = stock.availableKg;
    final canSell = available > 0;
    final status = canSell
        ? '${_kg(available)} available'
        : stock.harvestedKg > 0
        ? 'All sold (${_kg(stock.harvestedKg)} harvested)'
        : 'No harvest recorded';
    final left = quantity == null ? null : available - quantity!;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            key: ValueKey('sale-check-${stock.cropId}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: checked,
            onChanged: canSell ? (v) => onToggle(v ?? false) : null,
            title: Text(
              stock.cropName,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            secondary: Text(
              status,
              key: ValueKey('sale-available-${stock.cropId}'),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: canSell
                    ? AppColors.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (checked)
            Padding(
              padding: const EdgeInsets.only(left: 40, bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTextField(
                    key: ValueKey('sale-qty-${stock.cropId}'),
                    label: 'Quantity sold (kg)',
                    controller: controller,
                    prefixIcon: Icons.scale,
                    suffixText: 'kg',
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: AppTextField.decimal,
                    validator: validator,
                    onChanged: (_) => onEdited(),
                    helperText: left != null && left >= 0
                        ? 'After this sale: ${_kg(left)} left'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  AppTextField(
                    key: ValueKey('sale-price-${stock.cropId}'),
                    label: 'Selling price (₱/kg)',
                    controller: priceController,
                    prefixIcon: Icons.sell_outlined,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: AppTextField.decimal,
                    validator: (v) =>
                        Validators.positiveNumber(v, field: 'Price'),
                    onChanged: (_) => onEdited(),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Kilograms as entered on the form — always kg, never converted to tonnes.
String _kg(double kg) => '${Fmt.number(kg)} kg';
