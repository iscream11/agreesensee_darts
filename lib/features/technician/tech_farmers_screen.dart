import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/async_value_view.dart';
import '../../core/widgets/common_widgets.dart';
import '../../core/widgets/form_fields.dart';
import '../../core/widgets/status_chip.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/farm.dart';
import '../../models/production_report.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';
import '../../providers/data_providers.dart';
import '../../repositories/auth_repository.dart';
import '../farmer/declaration_detail_screen.dart';
import '../farmer/declaration_form_screen.dart';
import '../farmer/production_report_sheet.dart';
import 'tech_bagsakan_screen.dart';
import 'tech_farmer_workspace_screen.dart';

/// Technician / MAO farmer directory and field-recording screen.
///
/// Supports:
/// 1. Registering a farmer account + farm + last harvest drop-off ("last nga
///    anihan, diin tana nag bagsak") directly from a field interview.
/// 2. Recording what a farmer planted ("gn tanom") with live bagsakan supply vs.
///    demand warnings.
/// 3. Recording what a farmer harvested and delivered ("gn bagsak") to a
///    bagsakan (both current standing crops and past harvests from interviews).
class TechFarmersScreen extends ConsumerStatefulWidget {
  const TechFarmersScreen({super.key});

  @override
  ConsumerState<TechFarmersScreen> createState() => _TechFarmersScreenState();
}

class _TechFarmersScreenState extends ConsumerState<TechFarmersScreen> {
  String _search = '';
  String? _barangayFilter;

  @override
  Widget build(BuildContext context) {
    final farmersAsync = ref.watch(allFarmersProvider);
    final declarations =
        ref.watch(allDeclarationsProvider).valueOrNull ?? const [];
    final reports =
        ref.watch(allProductionReportsProvider).valueOrNull ?? const [];
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    final bagsakanById = {for (final b in bagsakans) b.id: b};

    return Scaffold(
      appBar: AppBar(
        title: const Text('Farmers & Field Recording'),
        actions: [
          IconButton(
            tooltip: 'Register Farmer (Interview)',
            icon: const Icon(Icons.person_add_alt_1),
            onPressed: () => showRegisterFarmerInterviewSheet(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'tech-register-farmer-fab',
        onPressed: () => showRegisterFarmerInterviewSheet(context, ref),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Register Farmer'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(allFarmersProvider);
          ref.invalidate(allDeclarationsProvider);
          ref.invalidate(allProductionReportsProvider);
          ref.invalidate(bagsakansProvider);
        },
        child: AsyncValueView(
          value: farmersAsync,
          onRetry: () => ref.invalidate(allFarmersProvider),
          data: (farmers) {
            final filtered = farmers.where((f) {
              if (_barangayFilter != null && f.barangay != _barangayFilter) {
                return false;
              }
              if (_search.trim().isEmpty) return true;
              final q = _search.toLowerCase().trim();
              return f.fullName.toLowerCase().contains(q) ||
                  (f.rsbsaNumber ?? '').toLowerCase().contains(q) ||
                  (f.barangay ?? '').toLowerCase().contains(q);
            }).toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Search farmer name, RSBSA, or barangay...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('All (${farmers.length})'),
                          selected: _barangayFilter == null,
                          onSelected: (_) =>
                              setState(() => _barangayFilter = null),
                        ),
                      ),
                      for (final b in AppConstants.barangays)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(b),
                            selected: _barangayFilter == b,
                            onSelected: (_) => setState(() =>
                                _barangayFilter = _barangayFilter == b ? null : b),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (filtered.isEmpty)
                  EmptyState(
                    icon: Icons.people_outline,
                    title: 'No matching farmers',
                    message:
                        'Register a farmer from your field interview to start '
                        'recording their planted crops and bagsakan deliveries.',
                    actionLabel: 'Register Farmer',
                    onAction: () =>
                        showRegisterFarmerInterviewSheet(context, ref),
                  )
                else
                  for (final farmer in filtered)
                    _FarmerRosterCard(
                      farmer: farmer,
                      declarations: declarations
                          .where((d) => d.farmerId == farmer.id)
                          .toList(),
                      reports: reports
                          .where((r) => r.farmerId == farmer.id)
                          .toList(),
                      bagsakanById: bagsakanById,
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _FarmerRosterCard extends ConsumerWidget {
  const _FarmerRosterCard({
    required this.farmer,
    required this.declarations,
    required this.reports,
    required this.bagsakanById,
  });

  final Profile farmer;
  final List<CropDeclaration> declarations;
  final List<ProductionReport> reports;
  final Map<String, Bagsakan> bagsakanById;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final activeDecls = declarations.where((d) => d.status.isActive).toList();
    final expectedBagsakanId =
        ref.watch(expectedBagsakanForFarmerProvider(farmer.id)).valueOrNull ??
            farmer.defaultBagsakanId;
    final expectedBagsakan =
        expectedBagsakanId != null ? bagsakanById[expectedBagsakanId] : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: AppColors.primary.withValues(alpha: 0.14),
                  child: Text(
                    farmer.initials,
                    style: const TextStyle(
                        color: AppColors.primary, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              farmer.fullName,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                          if (farmer.isVerified) ...[
                            const SizedBox(width: 5),
                            const Icon(Icons.verified,
                                size: 15, color: AppColors.info),
                          ],
                        ],
                      ),
                      Text(
                        'Brgy. ${farmer.barangay ?? '—'}'
                        '${farmer.rsbsaNumber != null ? ' • RSBSA ${farmer.rsbsaNumber}' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.storefront_outlined,
                    size: 15, color: AppColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    expectedBagsakan != null
                        ? 'Expected drop-off: ${expectedBagsakan.name}'
                        : 'Expected drop-off: Not recorded yet',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${activeDecls.length} growing • ${reports.length} harvested',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (activeDecls.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in activeDecls)
                    ActionChip(
                      avatar: const Icon(Icons.eco,
                          size: 14, color: AppColors.primary),
                      label: Text(
                        '${d.cropName} (${Fmt.area(d.areaHa)}) • Record Harvest',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () =>
                          showProductionReportSheet(context, ref, d),
                    ),
                ],
              ),
            ],
            const Divider(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => openFarmerWorkspace(context, farmer),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Manage as Farmer'),
                ),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          DeclarationFormScreen(targetFarmer: farmer),
                    ),
                  ),
                  icon: const Icon(Icons.grass, size: 16),
                  label: const Text('Record Gn Tanom'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  onPressed: () =>
                      showRecordPastHarvestSheet(context, ref, farmer: farmer),
                  icon: const Icon(Icons.local_shipping_outlined, size: 16),
                  label: const Text('Record Gn Bagsak'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                  ),
                  onPressed: () => _showFarmerHistoryModal(
                    context,
                    farmer: farmer,
                    declarations: declarations,
                    reports: reports,
                    bagsakanById: bagsakanById,
                  ),
                  icon: const Icon(Icons.history, size: 16),
                  label: const Text('Records'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

void _showFarmerHistoryModal(
  BuildContext context, {
  required Profile farmer,
  required List<CropDeclaration> declarations,
  required List<ProductionReport> reports,
  required Map<String, Bagsakan> bagsakanById,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final reportByDeclId = {for (final r in reports) r.declarationId: r};
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text(
              '${farmer.fullName} — Plantings & Bagsakan History',
              style: Theme.of(ctx)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Brgy. ${farmer.barangay ?? '—'} •Tap any record to view full details or compute P&L.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (declarations.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No planting or harvest records yet.'),
              )
            else
              for (final d in declarations)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: d.status.isActive
                          ? AppColors.primary.withValues(alpha: 0.12)
                          : AppColors.secondary.withValues(alpha: 0.12),
                      child: Icon(
                        d.status.icon,
                        color: d.status.isActive
                            ? AppColors.primary
                            : AppColors.secondary,
                      ),
                    ),
                    title: Text('${d.cropName} (${d.variety}) • ${Fmt.area(d.areaHa)}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Builder(builder: (_) {
                      final rep = reportByDeclId[d.id];
                      final bName = (rep?.bagsakanId != null
                              ? bagsakanById[rep!.bagsakanId!]?.name
                              : null) ??
                          (d.bagsakanId != null
                              ? bagsakanById[d.bagsakanId!]?.name
                              : null) ??
                          rep?.buyerName;
                      if (rep != null) {
                        return Text(
                          'Harvested ${Fmt.weightKg(rep.actualYieldKg)} on ${Fmt.dateShort(rep.harvestedOn)}'
                          '${bName != null ? ' • Gn bagsak: $bName' : ''}',
                        );
                      }
                      return Text(
                        'Expected harvest ${Fmt.dateShort(d.expectedHarvestDate)} (${Fmt.weightKg(d.expectedYieldKg)})'
                        '${bName != null ? ' • Expected bagsakan: $bName' : ''}',
                      );
                    }),
                    trailing: StatusChip.declaration(d.status, dense: true),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              DeclarationDetailScreen(declarationId: d.id),
                        ),
                      );
                    },
                  ),
                ),
          ],
        ),
      );
    },
  );
}

/// Sheet for a Technician or MAO to record a farmer's harvest / bagsakan
/// drop-off ("Gn Bagsak" or "Last nga Anihan" from interview).
///
/// If the farmer has an active declaration, the technician can pick it or log
/// a standalone past harvest from the last season.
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
  final _area = TextEditingController(text: '0.5');
  final _yieldKg = TextEditingController(text: '3500');
  final _price = TextEditingController(text: '40');
  final _notes = TextEditingController();

  String _cropId = CropCatalog.crops.first.id;
  String? _bagsakanId;
  DateTime _harvestDate = DateTime.now().subtract(const Duration(days: 14));
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _bagsakanId = widget.farmer.defaultBagsakanId;
  }

  @override
  void dispose() {
    _area.dispose();
    _yieldKg.dispose();
    _price.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final actions = ref.read(appActionsProvider);
      final farms =
          await ref.read(farmsForFarmerProvider(widget.farmer.id).future);
      final areaHa = double.parse(_area.text.replaceAll(',', ''));
      final farm = farms.isNotEmpty
          ? farms.first
          : await actions.saveFarm(
              Farm(
                id: IdGen.uuid(),
                ownerId: widget.farmer.id,
                barangay:
                    widget.farmer.barangay ?? AppConstants.barangays.first,
                totalAreaHa: (areaHa * 1.5).clamp(0.5, 50.0),
                soilType: 'Clay loam',
                createdAt: DateTime.now(),
              ),
            );

      await actions.recordPastHarvestForFarmer(
        farmer: widget.farmer,
        farm: farm,
        cropId: _cropId,
        areaHa: areaHa,
        actualYieldKg: double.parse(_yieldKg.text.replaceAll(',', '')),
        actualPricePerKg: double.parse(_price.text.replaceAll(',', '')),
        harvestedOn: _harvestDate,
        bagsakanId: _bagsakanId,
        notes: _notes.text.trim().isEmpty
            ? 'Recorded by technician from farmer interview.'
            : _notes.text.trim(),
      );

      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Recorded harvest & bagsakan delivery for ${widget.farmer.fullName}.'),
          ),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save harvest record: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    if (_bagsakanId == null && bagsakans.isNotEmpty) {
      _bagsakanId = bagsakans.first.id;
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
              Text(
                'Record Harvest & Drop-off (Gn Bagsak)',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Farmer: ${widget.farmer.fullName} (Brgy. ${widget.farmer.barangay ?? '—'}). '
                'Records where the farmer delivered produce and sets their '
                'expected bagsakan for the next cropping period.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: bagsakans.isEmpty
                        ? const Text('No Bagsakan registered yet.')
                        : AppDropdown<String>(
                            label: 'Diin nag-bagsak? (Bagsakan Hub)',
                            value: bagsakans.any((b) => b.id == _bagsakanId)
                                ? _bagsakanId
                                : bagsakans.first.id,
                            prefixIcon: Icons.storefront,
                            items: bagsakans.map((b) => b.id).toList(),
                            itemLabel: (id) => bagsakans
                                .firstWhere((b) => b.id == id)
                                .name,
                            onChanged: (v) =>
                                setState(() => _bagsakanId = v),
                          ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Add new Bagsakan from interview',
                    icon: const Icon(Icons.add_business),
                    onPressed: () async {
                      final added =
                          await showBagsakanFormSheet(context, ref);
                      if (added != null && mounted) {
                        setState(() => _bagsakanId = added.id);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppDropdown<String>(
                label: 'Harvested Crop',
                value: _cropId,
                prefixIcon: Icons.eco,
                items: CropCatalog.crops.map((c) => c.id).toList(),
                itemLabel: CropCatalog.nameFor,
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _cropId = v;
                    _price.text = CropCatalog.byIdOrFirst(v)
                        .baselinePricePerKg
                        .toStringAsFixed(0);
                  });
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Area (ha)',
                      controller: _area,
                      prefixIcon: Icons.crop_landscape,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: AppTextField.decimal,
                      validator: (v) =>
                          Validators.positiveNumber(v, field: 'Area'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Yield (kg)',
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
                label: 'Selling price (₱/kg)',
                controller: _price,
                prefixIcon: Icons.sell_outlined,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: AppTextField.decimal,
                validator: (v) =>
                    Validators.positiveNumber(v, field: 'Price'),
              ),
              const SizedBox(height: 12),
              AppDateField(
                label: 'Harvest / drop-off date',
                value: _harvestDate,
                lastDate: DateTime.now(),
                onChanged: (d) => setState(() => _harvestDate = d),
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: 'Interview notes (optional)',
                controller: _notes,
                maxLines: 2,
                hint: 'e.g. Last cropping harvest delivered every Friday',
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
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

/// Modal sheet allowing a Technician or MAO to register a farmer account and
/// capture their interview data (including last harvest crop & bagsakan).
Future<Profile?> showRegisterFarmerInterviewSheet(
  BuildContext context,
  WidgetRef ref,
) {
  return showModalBottomSheet<Profile>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _RegisterFarmerInterviewSheet(),
  );
}

class _RegisterFarmerInterviewSheet extends ConsumerStatefulWidget {
  const _RegisterFarmerInterviewSheet();

  @override
  ConsumerState<_RegisterFarmerInterviewSheet> createState() =>
      _RegisterFarmerInterviewSheetState();
}

class _RegisterFarmerInterviewSheetState
    extends ConsumerState<_RegisterFarmerInterviewSheet> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _middleName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController(text: 'AgriSense123!');
  final _contact = TextEditingController();
  final _rsbsa = TextEditingController();
  final _farmArea = TextEditingController(text: '1.0');

  // Optional last-harvest interview fields ("sa last nga anihan, diin tana nag bagsak")
  bool _includeLastHarvest = true;
  String _lastCropId = CropCatalog.crops.first.id;
  final _lastYieldKg = TextEditingController(text: '3200');
  final _lastPricePerKg = TextEditingController(text: '40');
  DateTime _lastHarvestDate =
      DateTime.now().subtract(const Duration(days: 25));

  String _barangay = AppConstants.barangays.first;
  String? _bagsakanId;
  bool _saving = false;

  @override
  void dispose() {
    _firstName.dispose();
    _middleName.dispose();
    _lastName.dispose();
    _email.dispose();
    _password.dispose();
    _contact.dispose();
    _rsbsa.dispose();
    _farmArea.dispose();
    _lastYieldKg.dispose();
    _lastPricePerKg.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final farmer = await ref
          .read(appActionsProvider)
          .registerFarmerFromInterview(
            firstName: _firstName.text.trim(),
            middleName: _middleName.text.trim(),
            lastName: _lastName.text.trim(),
            email: _email.text.trim(),
            password: _password.text,
            contactNumber: _contact.text.trim(),
            rsbsaNumber: _rsbsa.text.trim(),
            barangay: _barangay,
            farmAreaHa: double.parse(_farmArea.text.replaceAll(',', '')),
            defaultBagsakanId: _bagsakanId,
            lastHarvestCropId: _includeLastHarvest ? _lastCropId : null,
            lastHarvestYieldKg: _includeLastHarvest
                ? double.tryParse(_lastYieldKg.text.replaceAll(',', ''))
                : null,
            lastHarvestPricePerKg: _includeLastHarvest
                ? double.tryParse(_lastPricePerKg.text.replaceAll(',', ''))
                : null,
            lastHarvestDate: _includeLastHarvest ? _lastHarvestDate : null,
            lastHarvestBagsakanId: _bagsakanId,
          );
      if (mounted) {
        Navigator.of(context).pop(farmer);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Registered ${farmer.fullName} (Verified) & recorded bagsakan profile.'),
          ),
        );
      }
    } on AuthFailure catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e.message), backgroundColor: AppColors.danger),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not register farmer: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    if (_bagsakanId == null && bagsakans.isNotEmpty) {
      _bagsakanId = bagsakans.first.id;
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
              Text(
                'Register Farmer Account (Technician Interview)',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Creates a verified farmer account, sets up their farm parcel, '
                'and records where they delivered their last harvest.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'First name',
                      controller: _firstName,
                      prefixIcon: Icons.person_outline,
                      validator: (v) =>
                          Validators.required(v, field: 'First name'),
                      onChanged: (v) {
                        if (_email.text.isEmpty ||
                            _email.text.endsWith('@agrisense.ph')) {
                          final fn = _firstName.text
                              .trim()
                              .toLowerCase()
                              .replaceAll(RegExp(r'\s+'), '');
                          final ln = _lastName.text
                              .trim()
                              .toLowerCase()
                              .replaceAll(RegExp(r'\s+'), '');
                          if (fn.isNotEmpty) {
                            _email.text =
                                '$fn${ln.isNotEmpty ? '.$ln' : ''}@agrisense.ph';
                          }
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Last name',
                      controller: _lastName,
                      validator: (v) =>
                          Validators.required(v, field: 'Last name'),
                      onChanged: (v) {
                        if (_email.text.isEmpty ||
                            _email.text.endsWith('@agrisense.ph')) {
                          final fn = _firstName.text
                              .trim()
                              .toLowerCase()
                              .replaceAll(RegExp(r'\s+'), '');
                          final ln = _lastName.text
                              .trim()
                              .toLowerCase()
                              .replaceAll(RegExp(r'\s+'), '');
                          if (fn.isNotEmpty && ln.isNotEmpty) {
                            _email.text = '$fn.$ln@agrisense.ph';
                          }
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Middle name (optional)',
                      controller: _middleName,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'RSBSA Number',
                      controller: _rsbsa,
                      prefixIcon: Icons.badge_outlined,
                      hint: '06-30-79-...',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Login Email',
                      controller: _email,
                      prefixIcon: Icons.email_outlined,
                      keyboardType: TextInputType.emailAddress,
                      validator: Validators.email,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Initial Password',
                      controller: _password,
                      prefixIcon: Icons.lock_outline,
                      validator: Validators.password,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AppDropdown<String>(
                label: 'Barangay',
                value: _barangay,
                prefixIcon: Icons.location_on_outlined,
                items: AppConstants.barangays,
                itemLabel: (b) => b,
                onChanged: (v) => setState(() => _barangay = v ?? _barangay),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: AppTextField(
                      label: 'Farm Area (ha)',
                      controller: _farmArea,
                      prefixIcon: Icons.crop_landscape,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: AppTextField.decimal,
                      validator: (v) =>
                          Validators.positiveNumber(v, field: 'Farm area'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      label: 'Contact (optional)',
                      controller: _contact,
                      prefixIcon: Icons.phone_outlined,
                      keyboardType: TextInputType.phone,
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              Row(
                children: [
                  const Icon(Icons.storefront,
                      size: 18, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Interview: Last Harvest & Bagsakan Drop-off',
                      style: theme.textTheme.labelLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: bagsakans.isEmpty
                        ? const Text('Tap + to add a Bagsakan.')
                        : AppDropdown<String>(
                            label: 'Where does this farmer drop off? (Bagsakan)',
                            value: bagsakans.any((b) => b.id == _bagsakanId)
                                ? _bagsakanId
                                : bagsakans.first.id,
                            prefixIcon: Icons.storefront_outlined,
                            items: bagsakans.map((b) => b.id).toList(),
                            itemLabel: (id) => bagsakans
                                .firstWhere((b) => b.id == id)
                                .name,
                            onChanged: (v) =>
                                setState(() => _bagsakanId = v),
                          ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Add new Bagsakan from interview',
                    icon: const Icon(Icons.add_business),
                    onPressed: () async {
                      final added =
                          await showBagsakanFormSheet(context, ref);
                      if (added != null && mounted) {
                        setState(() => _bagsakanId = added.id);
                      }
                    },
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Record last harvest ("Last nga anihan, diin nag-bagsak")',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                value: _includeLastHarvest,
                onChanged: (v) => setState(() => _includeLastHarvest = v),
              ),
              if (_includeLastHarvest) ...[
                AppDropdown<String>(
                  label: 'Last Harvested Crop',
                  value: _lastCropId,
                  prefixIcon: Icons.eco,
                  items: CropCatalog.crops.map((c) => c.id).toList(),
                  itemLabel: CropCatalog.nameFor,
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _lastCropId = v;
                      _lastPricePerKg.text = CropCatalog.byIdOrFirst(v)
                          .baselinePricePerKg
                          .toStringAsFixed(0);
                    });
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppTextField(
                        label: 'Volume delivered (kg)',
                        controller: _lastYieldKg,
                        prefixIcon: Icons.scale,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        validator: (v) =>
                            Validators.positiveNumber(v, field: 'Volume'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppTextField(
                        label: 'Price received (₱/kg)',
                        controller: _lastPricePerKg,
                        prefixIcon: Icons.sell_outlined,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        validator: (v) =>
                            Validators.positiveNumber(v, field: 'Price'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                AppDateField(
                  label: 'Last harvest date',
                  value: _lastHarvestDate,
                  lastDate: DateTime.now(),
                  onChanged: (d) => setState(() => _lastHarvestDate = d),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _saving ? null : _submit,
                icon: _saving
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.how_to_reg),
                label: const Text('Register Farmer'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
