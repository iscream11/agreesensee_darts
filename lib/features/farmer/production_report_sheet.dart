import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../providers/data_providers.dart';

/// Opens the modal sheet to record post-harvest results for a declaration,
/// which marks it harvested and unlocks the realized P&L.
Future<void> showProductionReportSheet(
  BuildContext context,
  WidgetRef ref,
  CropDeclaration declaration,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ProductionReportSheet(declaration: declaration),
  );
}

class _ProductionReportSheet extends ConsumerStatefulWidget {
  const _ProductionReportSheet({required this.declaration});
  final CropDeclaration declaration;

  @override
  ConsumerState<_ProductionReportSheet> createState() =>
      _ProductionReportSheetState();
}

class _ProductionReportSheetState
    extends ConsumerState<_ProductionReportSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _yield;
  late final TextEditingController _price;
  final _loss = TextEditingController(text: '0');
  final _buyer = TextEditingController();
  final _notes = TextEditingController();
  DateTime _date = DateTime.now();
  SalesChannel _channel = SalesChannel.bagsakan;
  String? _bagsakanId;
  bool _bagsakanInitialized = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Pre-fill with the declaration's projections as a starting point. With
    // no projected price on record the price is left blank for the farmer to
    // enter — a catalog price must never be saved as an actual sale price.
    _yield = TextEditingController(
        text: widget.declaration.expectedYieldKg.toStringAsFixed(0));
    final price = widget.declaration.projectedPricePerKg;
    _price = TextEditingController(
        text: price == null ? '' : price.toStringAsFixed(0));
    _bagsakanId = widget.declaration.bagsakanId;
    _bagsakanInitialized = _bagsakanId != null;
  }

  @override
  void dispose() {
    _yield.dispose();
    _price.dispose();
    _loss.dispose();
    _buyer.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final d = widget.declaration;
    final currentUser = ref.read(currentProfileProvider);
    final isTechnicianRecording =
        currentUser != null && currentUser.id != d.farmerId;
    final bagsakans = ref.read(bagsakansProvider).valueOrNull ?? const [];
    final resolvedBagsakanId =
        _channel == SalesChannel.bagsakan ? _bagsakanId : null;
    Bagsakan? selectedBagsakan;
    if (resolvedBagsakanId != null) {
      for (final b in bagsakans) {
        if (b.id == resolvedBagsakanId) {
          selectedBagsakan = b;
          break;
        }
      }
    }
    final resolvedBuyerName = _channel == SalesChannel.bagsakan &&
            selectedBagsakan != null
        ? selectedBagsakan.name
        : (_buyer.text.trim().isEmpty ? null : _buyer.text.trim());

    final report = ProductionReport(
      id: IdGen.uuid(),
      declarationId: d.id,
      farmerId: d.farmerId,
      actualYieldKg: double.parse(_yield.text.replaceAll(',', '')),
      actualPricePerKg: double.parse(_price.text.replaceAll(',', '')),
      harvestedOn: _date,
      lossKg: double.tryParse(_loss.text.replaceAll(',', '')) ?? 0,
      soldToChannel: _channel,
      buyerName: resolvedBuyerName,
      bagsakanId: resolvedBagsakanId,
      recordedBy: isTechnicianRecording ? currentUser.id : null,
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      createdAt: DateTime.now(),
    );
    final actions = ref.read(appActionsProvider);
    await actions.saveProductionReport(report);
    // Mark the declaration as harvested and preserve the bagsakan it went to.
    await actions.saveDeclaration(
      d.copyWith(
        status: DeclarationStatus.harvested,
        bagsakanId: resolvedBagsakanId ?? d.bagsakanId,
      ),
      regenerateCalendar: false,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    if (!_bagsakanInitialized) {
      final inferred = ref
          .watch(expectedBagsakanForFarmerProvider(widget.declaration.farmerId))
          .valueOrNull;
      if (inferred != null) {
        _bagsakanId = inferred;
        _bagsakanInitialized = true;
      } else if (bagsakans.isNotEmpty && _bagsakanId == null) {
        _bagsakanId = bagsakans.first.id;
      }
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
              Text('Record harvest & drop-off (Gn Bagsak)',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 16),
              AppTextField(
                label: 'Actual yield (kg)',
                controller: _yield,
                prefixIcon: Icons.scale,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: AppTextField.decimal,
                validator: (v) => Validators.positiveNumber(v, field: 'Yield'),
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Actual selling price (₱/kg)',
                controller: _price,
                prefixIcon: Icons.sell_outlined,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: AppTextField.decimal,
                validator: (v) => Validators.positiveNumber(v, field: 'Price'),
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Loss / rejects (kg)',
                controller: _loss,
                prefixIcon: Icons.remove_circle_outline,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: AppTextField.decimal,
                validator: (v) =>
                    Validators.nonNegativeNumber(v, field: 'Loss'),
              ),
              const SizedBox(height: 12),
              AppDateField(
                label: 'Harvest date',
                value: _date,
                lastDate: DateTime.now(),
                onChanged: (d) => setState(() => _date = d),
              ),
              const SizedBox(height: 12),

              // Where the harvest went. Without this the municipality can see
              // what was planted but not where the supply ended up — the gap
              // behind "ay diin nagkadto ang supply?".
              AppDropdown<SalesChannel>(
                label: 'Where did you drop off / sell it?',
                value: _channel,
                prefixIcon: Icons.local_shipping_outlined,
                items: SalesChannel.values,
                itemLabel: (c) => c.label,
                onChanged: (c) => setState(() => _channel = c ?? _channel),
              ),
              const SizedBox(height: 12),
              if (_channel == SalesChannel.bagsakan && bagsakans.isNotEmpty) ...[
                AppDropdown<String>(
                  label: 'Which Bagsakan? (next cycle will default here)',
                  value: bagsakans.any((b) => b.id == _bagsakanId)
                      ? _bagsakanId
                      : bagsakans.first.id,
                  prefixIcon: Icons.storefront,
                  items: bagsakans.map((b) => b.id).toList(),
                  itemLabel: (id) {
                    final b = bagsakans.firstWhere((e) => e.id == id);
                    return '${b.name} (${b.barangay})';
                  },
                  onChanged: (v) => setState(() {
                    _bagsakanId = v;
                    _bagsakanInitialized = true;
                  }),
                ),
                const SizedBox(height: 6),
                Text(
                  'Bagsakan hubs are registered by your Agricultural Technician. '
                  'Recording your drop-off updates this bagsakan\'s supply vs. '
                  'demand and sets your expected drop-off for the next cropping period.',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ] else
                AppTextField(
                  label: 'Buyer name (optional)',
                  controller: _buyer,
                  prefixIcon: Icons.person_outline,
                  hint: 'Trader, cooperative, or business name',
                ),
              if (_channel.leavesMunicipality) ...[
                const SizedBox(height: 8),
                const _LeakageNotice(),
              ],
              const SizedBox(height: 12),
              AppTextField(
                label: 'Notes (optional)',
                controller: _notes,
                maxLines: 2,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check),
                label: const Text('Save & compute P&L'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown when produce leaves the municipality's monitored supply chain, so the
/// farmer understands why the app asks and that the answer is not a judgement.
class _LeakageNotice extends StatelessWidget {
  const _LeakageNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.route_outlined,
              size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Recording this helps the municipality understand why local '
              'supply sometimes falls short even in a good harvest. Selling '
              'outside Tubungan is your decision — this is only tracking.',
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }
}
