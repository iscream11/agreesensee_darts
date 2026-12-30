import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/available_yield.dart';
import '../../core/logic/harvest_submission.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/bagsakan.dart';
import '../../models/bagsakan_sale.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/production_report.dart';
import '../../providers/app_actions.dart';
import '../../providers/data_providers.dart';
import '../../repositories/synced_repository.dart';

/// Opens the harvest form from a planting: its crop is already ticked.
Future<void> showProductionReportSheet(
  BuildContext context,
  WidgetRef ref,
  CropDeclaration declaration,
) => showHarvestSalesSheet(
  context,
  farmerId: declaration.farmerId,
  initialDeclaration: declaration,
);

/// Opens the harvest form for [farmerId] with every crop to choose from.
Future<void> showHarvestSalesSheet(
  BuildContext context, {
  required String farmerId,
  CropDeclaration? initialDeclaration,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => HarvestSalesSheet(
      farmerId: farmerId,
      initialDeclaration: initialDeclaration,
    ),
  );
}

/// The crops the form offers, in the order the panel lists them.
const _cropOrder = [
  'ampalaya',
  'eggplant',
  'okra',
  'string_beans',
  'tomato',
  'corn',
  'squash',
  'pechay',
];

/// Record harvest & drop-off (Gn Bagsak): one block per crop, each with the
/// yield and loss entered once and any number of sales — own quantity, price,
/// outlet and date — that come off that yield.
class HarvestSalesSheet extends ConsumerWidget {
  const HarvestSalesSheet({
    super.key,
    required this.farmerId,
    this.initialDeclaration,
  });

  final String farmerId;
  final CropDeclaration? initialDeclaration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final decls = ref.watch(declarationsForFarmerProvider(farmerId));
    final reports = ref.watch(productionForFarmerProvider(farmerId));
    final sales = ref.watch(bagsakanSalesForFarmerProvider(farmerId));
    final bagsakans = ref.watch(bagsakansProvider);
    final expected = ref.watch(expectedBagsakanForFarmerProvider(farmerId));

    final loading =
        decls.isLoading ||
        reports.isLoading ||
        sales.isLoading ||
        bagsakans.isLoading ||
        expected.isLoading;
    final failed = [
      decls,
      reports,
      sales,
      bagsakans,
    ].where((a) => a.hasError).firstOrNull;
    if (failed != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text('Could not load your harvests: ${failed.error}'),
      );
    }
    if (loading) {
      return const Padding(
        padding: EdgeInsets.all(48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return _HarvestForm(
      farmerId: farmerId,
      initialDeclaration: initialDeclaration,
      declarations: decls.value ?? const [],
      reports: reports.value ?? const [],
      sales: sales.value ?? const [],
      bagsakans: bagsakans.value ?? const [],
      expectedBagsakanId: expected.valueOrNull,
    );
  }
}

/// One sale as typed.
class _SaleEntry {
  _SaleEntry({
    required this.soldOn,
    this.bagsakanId,
  });

  final key = UniqueKey();
  final quantity = TextEditingController();
  final price = TextEditingController();
  final buyer = TextEditingController();
  DateTime soldOn;
  SalesChannel channel = SalesChannel.bagsakan;
  String? bagsakanId;

  void dispose() {
    quantity.dispose();
    price.dispose();
    buyer.dispose();
  }
}

/// One crop block as typed.
class _CropEntry {
  _CropEntry(this.cropId, this.candidates);

  final String cropId;
  final List<CropDeclaration> candidates;
  final yieldKg = TextEditingController();
  final lossKg = TextEditingController();
  final sales = <_SaleEntry>[];
  bool checked = false;
  String? declarationId;

  void dispose() {
    yieldKg.dispose();
    lossKg.dispose();
    for (final s in sales) {
      s.dispose();
    }
  }
}

double? _num(TextEditingController c) =>
    double.tryParse(c.text.replaceAll(',', '').trim());

/// Whole pesos without centavos ("₱2,325"), with them when there are some.
String _peso(double amount) {
  final cents = (amount * 100).round();
  return cents % 100 == 0
      ? Fmt.peso(amount).replaceAll('.00', '')
      : Fmt.peso(amount);
}

String _kg(double kg) => '${Fmt.number(kg)} kg';

class _HarvestForm extends ConsumerStatefulWidget {
  const _HarvestForm({
    required this.farmerId,
    required this.initialDeclaration,
    required this.declarations,
    required this.reports,
    required this.sales,
    required this.bagsakans,
    required this.expectedBagsakanId,
  });

  final String farmerId;
  final CropDeclaration? initialDeclaration;
  final List<CropDeclaration> declarations;
  final List<ProductionReport> reports;
  final List<BagsakanSale> sales;
  final List<Bagsakan> bagsakans;
  final String? expectedBagsakanId;

  @override
  ConsumerState<_HarvestForm> createState() => _HarvestFormState();
}

class _HarvestFormState extends ConsumerState<_HarvestForm> {
  final _formKey = GlobalKey<FormState>();
  final _notes = TextEditingController();
  late final Map<String, _CropEntry> _crops;

  /// One id per form, so sending the same submission again returns the first
  /// recording instead of selling twice.
  final _saleGroupId = IdGen.uuid();
  DateTime _harvestDate = DateTime.now();
  bool _saving = false;
  String? _error;

  /// A harvested planting can still take sales while it has stock; one with no
  /// harvest report can be harvested now.
  late final Map<String, ProductionReport> _reportByDecl = {
    for (final r in widget.reports) r.declarationId: r,
  };

  double _soldFrom(String declarationId) => widget.sales
      .where((s) => s.declarationId == declarationId)
      .fold(0.0, (t, s) => t + s.quantityKg);

  @override
  void initState() {
    super.initState();
    _crops = {
      for (final id in _cropOrder)
        id: _CropEntry(id, [
          for (final d in widget.declarations)
            if (d.cropId == id && d.status != DeclarationStatus.cancelled)
              if (_reportByDecl[d.id] == null ||
                  (_reportByDecl[d.id]!.actualYieldKg -
                          _reportByDecl[d.id]!.lossKg -
                          _soldFrom(d.id)) >
                      1e-6)
                d,
        ]),
    };
    final start = widget.initialDeclaration;
    if (start != null) {
      final entry = _crops[start.cropId];
      if (entry != null) {
        _check(entry, true, preferred: start.id);
      }
    }
  }

  @override
  void dispose() {
    _notes.dispose();
    for (final c in _crops.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The bagsakan a new sale starts at: where this farmer is expected to
  /// deliver, else the one named on the planting — never an arbitrary one.
  String? _defaultBagsakan(_CropEntry entry) {
    final valid = {for (final b in widget.bagsakans) b.id};
    final fromPlanting = entry.candidates
        .where((d) => d.id == entry.declarationId)
        .map((d) => d.bagsakanId)
        .firstOrNull;
    for (final id in [widget.expectedBagsakanId, fromPlanting]) {
      if (id != null && valid.contains(id)) return id;
    }
    return null;
  }

  void _check(_CropEntry entry, bool on, {String? preferred}) {
    setState(() {
      _error = null;
      entry.checked = on;
      if (on) {
        entry.declarationId =
            preferred ??
            entry.declarationId ??
            (entry.candidates.isEmpty ? null : entry.candidates.first.id);
        if (entry.sales.isEmpty) _addSale(entry);
      } else {
        for (final s in entry.sales) {
          s.dispose();
        }
        entry.sales.clear();
        entry.yieldKg.clear();
        entry.lossKg.clear();
      }
    });
  }

  void _addSale(_CropEntry entry) {
    entry.sales.add(
      _SaleEntry(soldOn: DateTime.now(), bagsakanId: _defaultBagsakan(entry)),
    );
  }

  CropDeclaration? _declarationOf(_CropEntry e) =>
      e.candidates.where((d) => d.id == e.declarationId).firstOrNull;

  /// What the form currently holds, ready to check and save.
  List<HarvestLine> get _lines => [
    for (final e in _crops.values)
      if (e.checked && _declarationOf(e) != null)
        HarvestLine(
          declaration: _declarationOf(e)!,
          existingReport: _reportByDecl[e.declarationId],
          previousSales: widget.sales
              .where((s) => s.declarationId == e.declarationId)
              .toList(),
          yieldKg: _num(e.yieldKg),
          lossKg: _num(e.lossKg) ?? 0,
          sales: [
            for (final s in e.sales)
              SaleDraft(
                quantityKg: _num(s.quantity),
                pricePerKg: _num(s.price),
                channel: s.channel,
                bagsakanId: s.bagsakanId,
                buyerName: s.buyer.text,
                soldOn: s.soldOn,
              ),
          ],
        ),
  ];

  HarvestSubmission get _submission => HarvestSubmission(
    farmerId: widget.farmerId,
    harvestDate: _harvestDate,
    notes: _notes.text,
    lines: _lines,
  );

  Future<void> _save() async {
    final submission = _submission;
    if (submission.problem(DateTime.now()) != null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(appActionsProvider)
          .recordHarvest(saleGroupId: _saleGroupId, submission: submission);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Harvest recorded: ${_peso(submission.totalSales)} in sales.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is SaleRejected
            ? e.message
            : e is ServerUnconfirmedException
            ? 'Nothing was confirmed saved: $e'
            : writeErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final submission = _submission;
    final canSave =
        !_saving &&
        submission.lines.isNotEmpty &&
        submission.problem(DateTime.now()) == null;
    final leaks = _crops.values.any(
      (e) => e.checked && e.sales.any((s) => s.channel.leavesMunicipality),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Record harvest & drop-off (Gn Bagsak)',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Tick each crop you harvested. Enter its yield once, then every '
              'sale from it. Sales and losses come off the yield.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final e in _crops.values) _cropBlock(context, e),
                    const SizedBox(height: 8),
                    AppDateField(
                      label: 'Harvest date',
                      value: _harvestDate,
                      lastDate: DateTime.now(),
                      onChanged: (d) => setState(() => _harvestDate = d),
                    ),
                    if (leaks) ...[
                      const SizedBox(height: 8),
                      const _LeakageNotice(),
                    ],
                    const SizedBox(height: 12),
                    AppTextField(
                      label: 'Notes (optional)',
                      controller: _notes,
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const ValueKey('harvest-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'Total sales',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  _peso(submission.totalSales),
                  key: const ValueKey('harvest-total'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const ValueKey('harvest-save'),
              onPressed: canSave ? _save : null,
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
              label: const Text('Save & compute P&L'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cropBlock(BuildContext context, _CropEntry e) {
    final theme = Theme.of(context);
    final name = CropCatalog.nameFor(e.cropId);
    final canHarvest = e.candidates.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          key: ValueKey('harvest-check-${e.cropId}'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          value: e.checked,
          onChanged: canHarvest ? (v) => _check(e, v ?? false) : null,
          title: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          secondary: canHarvest
              ? null
              : Text(
                  'No planting to harvest',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
        ),
        if (e.checked) _cropFields(context, e),
      ],
    );
  }

  Widget _cropFields(BuildContext context, _CropEntry e) {
    final theme = Theme.of(context);
    final decl = _declarationOf(e);
    final report = _reportByDecl[e.declarationId];
    final line = _lines
        .where((l) => l.declaration.id == e.declarationId)
        .firstOrNull;

    String plantingLabel(CropDeclaration d) {
      final r = _reportByDecl[d.id];
      final left = r == null
          ? null
          : r.actualYieldKg - r.lossKg - _soldFrom(d.id);
      return '${d.plantingId ?? 'Planting'} • ${Fmt.dateShort(d.plantingDate)}'
          ' • ${Fmt.area(d.areaHa)}'
          '${left == null ? '' : ' • ${_kg(left)} left'}';
    }

    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (e.candidates.length > 1)
            AppDropdown<String>(
              key: ValueKey('harvest-planting-${e.cropId}'),
              label: 'Which planting?',
              value: e.declarationId,
              prefixIcon: Icons.grass,
              items: [for (final d in e.candidates) d.id],
              itemLabel: (id) =>
                  plantingLabel(e.candidates.firstWhere((d) => d.id == id)),
              onChanged: (id) => setState(() {
                e.declarationId = id;
                _error = null;
              }),
            )
          else if (decl != null)
            Text(
              plantingLabel(decl),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: 12),
          if (report != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Harvest already recorded: ${_kg(report.actualYieldKg)} yield'
                '${report.lossKg > 0 ? ', ${_kg(report.lossKg)} lost' : ''}'
                ', ${_kg(_soldFrom(e.declarationId!))} sold. Add the next sale below.',
                key: ValueKey('harvest-existing-${e.cropId}'),
                style: theme.textTheme.bodySmall,
              ),
            )
          else ...[
            AppTextField(
              key: ValueKey('harvest-yield-${e.cropId}'),
              label: 'Actual yield (kg)',
              controller: e.yieldKg,
              prefixIcon: Icons.scale,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: AppTextField.decimal,
              validator: (v) => Validators.positiveNumber(v, field: 'Yield'),
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            AppTextField(
              key: ValueKey('harvest-loss-${e.cropId}'),
              label: 'Loss / rejects (kg)',
              controller: e.lossKg,
              prefixIcon: Icons.remove_circle_outline,
              hint: '0',
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: AppTextField.decimal,
              validator: (v) => (v ?? '').trim().isEmpty
                  ? null
                  : Validators.nonNegativeNumber(v, field: 'Loss'),
              onChanged: (_) => setState(() => _error = null),
            ),
          ],
          for (var i = 0; i < e.sales.length; i++) ...[
            const SizedBox(height: 16),
            _saleBlock(context, e, i),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('harvest-add-sale-${e.cropId}'),
              onPressed: () => setState(() {
                _addSale(e);
                _error = null;
              }),
              icon: const Icon(Icons.add),
              label: const Text('Add another sale'),
            ),
          ),
          if (line != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      line.remainingKg < -1e-6
                          ? 'Over by ${_kg(-line.remainingKg)}'
                          : 'Remaining: ${_kg(line.remainingKg)}',
                      key: ValueKey('harvest-remaining-${e.cropId}'),
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: line.remainingKg < -1e-6
                            ? AppColors.riskHigh
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  Text(
                    'Sales: ${_peso(line.salesAmount)}',
                    key: ValueKey('harvest-crop-sales-${e.cropId}'),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _saleBlock(BuildContext context, _CropEntry e, int i) {
    final theme = Theme.of(context);
    final s = e.sales[i];
    final id = e.cropId;
    final amount = (_num(s.quantity) ?? 0) * (_num(s.price) ?? 0);
    return Container(
      key: s.key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                e.sales.length > 1 ? 'Sale ${i + 1}' : 'Sale',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (i > 0)
                IconButton(
                  key: ValueKey('harvest-remove-sale-$id-$i'),
                  tooltip: 'Remove this sale',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() {
                    e.sales.removeAt(i).dispose();
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          AppTextField(
            key: ValueKey('harvest-qty-$id-$i'),
            label: 'Quantity sold (kg)',
            controller: s.quantity,
            prefixIcon: Icons.scale,
            suffixText: 'kg',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: AppTextField.decimal,
            validator: (v) => Validators.positiveNumber(v, field: 'Quantity'),
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
          AppTextField(
            key: ValueKey('harvest-price-$id-$i'),
            label: 'Actual selling price (₱/kg)',
            controller: s.price,
            prefixIcon: Icons.sell_outlined,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: AppTextField.decimal,
            validator: (v) => Validators.positiveNumber(v, field: 'Price'),
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: 12),
          AppDropdown<SalesChannel>(
            key: ValueKey('harvest-channel-$id-$i'),
            label: 'Where did you drop off / sell it?',
            value: s.channel,
            prefixIcon: Icons.local_shipping_outlined,
            items: SalesChannel.values,
            itemLabel: (c) => c.label,
            onChanged: (c) => setState(() {
              s.channel = c ?? s.channel;
              _error = null;
            }),
          ),
          const SizedBox(height: 12),
          if (s.channel == SalesChannel.bagsakan)
            widget.bagsakans.isEmpty
                ? Text(
                    'No bagsakan is registered yet. Your agricultural '
                    'technician registers them.',
                    style: theme.textTheme.bodySmall,
                  )
                : AppDropdown<String>(
                    key: ValueKey('harvest-hub-$id-$i'),
                    label: 'Which Bagsakan? (next cycle will default here)',
                    value: widget.bagsakans.any((b) => b.id == s.bagsakanId)
                        ? s.bagsakanId
                        : null,
                    prefixIcon: Icons.storefront,
                    items: [for (final b in widget.bagsakans) b.id],
                    itemLabel: (bid) {
                      final b = widget.bagsakans.firstWhere((x) => x.id == bid);
                      return '${b.name} (${b.barangay})';
                    },
                    onChanged: (v) => setState(() {
                      s.bagsakanId = v;
                      _error = null;
                    }),
                    validator: (v) => v == null ? 'Choose the bagsakan' : null,
                  )
          else
            AppTextField(
              label: 'Buyer name (optional)',
              controller: s.buyer,
              prefixIcon: Icons.person_outline,
              hint: 'Trader, cooperative, or business name',
            ),
          const SizedBox(height: 12),
          AppDateField(
            key: ValueKey('harvest-date-$id-$i'),
            label: 'Date sold',
            value: s.soldOn,
            lastDate: DateTime.now(),
            onChanged: (d) => setState(() => s.soldOn = d),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Sales amount: ${_peso(amount)}',
              key: ValueKey('harvest-amount-$id-$i'),
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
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
          Icon(
            Icons.route_outlined,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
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
