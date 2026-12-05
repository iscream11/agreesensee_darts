import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/logic/crop_calendar_engine.dart';
import '../../core/logic/recommendation_engine.dart';
import '../../core/logic/saturation_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/id_gen.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../data/agronomy_dataset.dart';
import '../../models/bagsakan.dart';
import '../../models/crop_declaration.dart';
import '../../models/enums.dart';
import '../../models/farm.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';
import '../../providers/auth_controller.dart';
import '../../providers/core_providers.dart';
import '../../providers/data_providers.dart';
import '../../repositories/synced_repository.dart';
import '../shared/registry_widgets.dart';
import 'widgets/pre_declaration_risk_panel.dart';

/// Create or edit a crop declaration.
///
/// Two things changed here on the adviser's instruction. The farmer is no
/// longer asked to type an expected yield or a projected price — figures they
/// cannot know, which the app then presented back as analysis. Both are now
/// derived from the calibrated dataset and the barangay's suitability, and
/// shown read-only in the risk panel. And with the MAO approval chain removed,
/// the risk panel is the only thing standing between a farmer and planting into
/// a glut, so it sits directly under the crop picker and updates live.
class DeclarationFormScreen extends ConsumerStatefulWidget {
  const DeclarationFormScreen({
    super.key,
    this.existing,
    this.targetFarmer,
  });

  final CropDeclaration? existing;

  /// When non-null, a Technician / MAO is encoding this crop declaration on
  /// behalf of [targetFarmer].
  final Profile? targetFarmer;

  @override
  ConsumerState<DeclarationFormScreen> createState() =>
      _DeclarationFormScreenState();
}

/// Where the selected bagsakan came from, so the form can say so.
enum _BagsakanSource {
  /// Stored on the declaration being edited.
  saved,

  /// Pre-filled from the farmer's records (last delivery, interview, or
  /// latest declaration).
  record,

  /// Picked on this form.
  chosen,
}

class _DeclarationFormScreenState extends ConsumerState<DeclarationFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _area = TextEditingController();
  final _notes = TextEditingController();

  /// Whole-farm area, asked only when a technician encodes for a farmer who
  /// has no farm on record — never assumed from the plot.
  final _farmArea = TextEditingController();

  String _cropId = CropCatalog.crops.first.id;
  String? _variety;
  DateTime _plantingDate = DateTime.now();
  String? _barangay;

  /// Null means "not decided": the harvest is then counted at no bagsakan
  /// rather than at one nobody named.
  String? _bagsakanId;
  _BagsakanSource? _bagsakanSource;
  bool _bagsakanInitialized = false;
  final Set<String> _companions = {};
  bool _submitting = false;

  bool get _isEdit => widget.existing != null;

  Profile? get _effectiveFarmer =>
      widget.targetFarmer ?? ref.read(farmerContextProvider);

  AgronomyDataset get _agronomy => ref.read(agronomyDatasetProvider);

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _cropId = e.cropId;
      _variety = e.variety;
      _area.text = e.areaHa.toString();
      _notes.text = e.notes ?? '';
      _plantingDate = e.plantingDate;
      _barangay = e.barangay;
      _bagsakanId = e.bagsakanId;
      _bagsakanSource = e.bagsakanId != null ? _BagsakanSource.saved : null;
      _bagsakanInitialized = e.bagsakanId != null;
      _companions.addAll(e.companionCropIds);
    } else {
      // The bagsakan is pre-filled in build() once the farmer's records
      // resolve (see expectedBagsakanInfoForFarmerProvider), with its basis.
      _barangay = _effectiveFarmer?.barangay;
      _variety = _defaultVarietyFor(_cropId);
    }
  }

  String? _defaultVarietyFor(String cropId) {
    final list = ref.read(agronomyDatasetProvider).varietiesFor(cropId);
    return list.isEmpty ? null : list.first.name;
  }

  @override
  void dispose() {
    _area.dispose();
    _notes.dispose();
    _farmArea.dispose();
    super.dispose();
  }

  double get _areaValue => double.tryParse(_area.text.replaceAll(',', '')) ?? 0;

  /// The bagsakan to store: the one selected, if it is registered. While the
  /// list has not loaded, the selection is kept rather than dropped.
  String? _bagsakanForSave() {
    final id = _bagsakanId;
    if (id == null) return null;
    final registered = ref.read(bagsakansProvider).valueOrNull;
    if (registered == null) return id;
    return registered.any((b) => b.id == id) ? id : null;
  }

  /// Expected kg of this crop from the farmer's *other* standing plantings —
  /// one cycle's supply together with this one.
  double _otherStandingKg(List<CropDeclaration> farmerDeclarations) =>
      farmerDeclarations
          .where((d) =>
              d.status.isActive &&
              d.cropId == _cropId &&
              d.id != widget.existing?.id)
          .fold<double>(0, (s, d) => s + d.expectedYieldKg);

  /// The expected yield this declaration will be saved with.
  double _plantingKg(DeclarationRisk? risk) =>
      risk?.expectedYieldKg ?? _fallbackYield();

  /// Asks for a second look when this planting — with the farmer's other
  /// standing plantings of the crop — reaches the volume one farmer is
  /// expected to harvest of a crop in a cycle
  /// ([AppConstants.singleFarmerCycleReviewKg]). The MAO's record checks flag
  /// the same figure; this gives whoever is typing it the chance to fix a
  /// mistyped area first. A warning only — the record is theirs to save.
  Future<bool> _confirmVolume(Profile farmer, DeclarationRisk? risk) async {
    const limit = AppConstants.singleFarmerCycleReviewKg;
    final kg = _plantingKg(risk);
    final others = _otherStandingKg(
        await ref.read(declarationsForFarmerProvider(farmer.id).future));
    if (!mounted) return false;
    if (kg + others < limit) return true;

    final crop = CropCatalog.nameFor(_cropId);
    final self = ref.read(currentProfileProvider)?.id == farmer.id;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.scale_outlined,
            color: AppColors.riskModerate, size: 32),
        title: const Text('Check the planted area'),
        content: Text(
          '${_areaLabel(_areaValue)} of $crop is expected to give '
          '${Fmt.weightKg(kg)}'
          '${others > 0 ? ', and ${self ? 'you already have' : '${farmer.fullName} already has'} '
              '${Fmt.weightKg(others)} of $crop growing — '
              '${Fmt.weightKg(kg + others)} this cycle' : ''}. '
          'One farmer is expected to harvest less than ${Fmt.weightKg(limit)} '
          'of a crop per cycle, so the MAO will see this record flagged for '
          'verification.\n\n1 ha = 10,000 m² — a 700 m² plot is 0.07 ha.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Fix the area'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('The area is right'),
          ),
        ],
      ),
    );
    return proceed == true;
  }

  /// Harvest date derived from the selected variety's maturity period.
  DateTime get _harvestDate => CropCalendarEngine.harvestDateFor(
        cropId: _cropId,
        plantingDate: _plantingDate,
        agronomy: _agronomy,
        variety: _variety,
        fallbackGrowthDays: CropCatalog.byIdOrFirst(_cropId).growthDurationDays,
      );

  /// Seedbed date for nursery-raised crops — null when direct-seeded.
  DateTime? get _sowingDate => CropCalendarEngine.sowingDateFor(
        cropId: _cropId,
        plantingDate: _plantingDate,
        agronomy: _agronomy,
      );

  /// Hectares still available on the farm after existing active declarations.
  double _availableArea(Farm farm, double committed) {
    // When editing, the declaration's own area is not a competing claim.
    final own = _isEdit && widget.existing!.farmId == farm.id
        ? widget.existing!.areaHa
        : 0.0;
    return farm.totalAreaHa - committed + own;
  }

  Future<void> _submit(DeclarationRisk? risk) async {
    if (!_formKey.currentState!.validate()) return;
    if (_barangay == null) {
      _toast('Please select a barangay');
      return;
    }
    if (_variety == null) {
      _toast('Please select a variety');
      return;
    }
    final signedIn = ref.read(currentProfileProvider);
    final farmer = widget.targetFarmer ?? ref.read(farmerContextProvider);
    if (farmer == null) return;

    // Resolve the farm first, but write nothing until every check and
    // confirmation has passed.
    Farm? farm;
    double? newFarmHa;
    if (widget.targetFarmer != null) {
      final farms =
          await ref.read(farmsForFarmerProvider(farmer.id).future);
      if (farms.isNotEmpty) {
        farm = farms.first;
      } else {
        // The interviewed farmer has no farm on record. Its area is what the
        // technician entered; its soil type is left blank, not guessed.
        newFarmHa = double.tryParse(_farmArea.text.replaceAll(',', ''));
        if (newFarmHa == null || newFarmHa <= 0) {
          _toast('Enter ${farmer.fullName}\'s total farm area first.');
          return;
        }
        if (newFarmHa + 1e-9 < _areaValue) {
          _toast('The farm cannot be smaller than the area being planted.');
          return;
        }
      }
    } else {
      farm = await ref.read(primaryFarmProvider.future);
      if (farm == null) {
        _toast('Set up your farm profile first (Account tab).');
        return;
      }
    }

    // Warn — never block. The farmer decides what to plant on their own land.
    if (risk != null && risk.isHigh && mounted) {
      final proceed = await _confirmHighRisk(risk);
      if (proceed != true) return;
    }
    if (!await _confirmVolume(farmer, risk)) return;
    if (!mounted) return;

    setState(() => _submitting = true);
    try {
      farm ??= await ref.read(appActionsProvider).saveFarm(
            Farm(
              id: IdGen.uuid(),
              ownerId: farmer.id,
              barangay: _barangay!,
              totalAreaHa: newFarmHa!,
              createdAt: DateTime.now(),
            ),
          );
      final base = widget.existing;
      final isTechnicianRecording =
          signedIn != null && signedIn.id != farmer.id;
      final declaration = CropDeclaration(
        id: base?.id ?? IdGen.uuid(),
        farmerId: farmer.id,
        farmId: farm.id,
        cropId: _cropId,
        variety: _variety!,
        areaHa: _areaValue,
        plantingDate: _plantingDate,
        seedlingSowingDate: _sowingDate,
        expectedHarvestDate: _harvestDate,
        // System-derived, not farmer-entered.
        expectedYieldKg: _plantingKg(risk),
        projectedPricePerKg: risk?.projectedPricePerKg ??
            CropCatalog.byIdOrFirst(_cropId).baselinePricePerKg,
        riskAtDeclaration: risk?.verdict.wire,
        barangay: _barangay!,
        status: base?.status ?? DeclarationStatus.active,
        companionCropIds: _companions.toList(),
        bagsakanId: _bagsakanForSave(),
        recordedBy: isTechnicianRecording ? signedIn.id : base?.recordedBy,
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        createdAt: base?.createdAt ?? DateTime.now(),
        updatedAt: DateTime.now(),
      );
      final result =
          await ref.read(appActionsProvider).saveDeclaration(declaration);
      if (mounted) {
        Navigator.of(context).pop();
        final calendarError = result.calendarError;
        if (calendarError == null) {
          _toast(_isEdit
              ? 'Declaration updated — crop calendar rescheduled'
              : 'Crop declared — your activity calendar is ready');
        } else {
          // The declaration saved; the schedule did not. Say so specifically —
          // an empty calendar tab with no explanation reads as broken, not as
          // "nothing was declared."
          final drift = calendarError is RepositoryWriteException &&
              calendarError.looksLikeSchemaDrift;
          _toast(drift
              ? 'Crop declared. Its activity calendar needs a pending '
                  'database update — apply '
                  'supabase/migrations/002_adviser_revisions.sql, then edit '
                  'this declaration to build it.'
              // Include the raw cause rather than a generic "could not be
              // built" — without it, a failure here is nearly impossible to
              // diagnose from the field with no log access.
              : 'Crop declared, but its activity calendar could not be '
                  'built: $calendarError');
        }
      }
    } on RepositoryWriteException catch (e) {
      // The server refused the write, so nothing was saved. Say so plainly and
      // stay on the form rather than closing it over a crop that does not exist.
      _toast(e.userMessage);
    } on Object catch (e) {
      _toast('Could not save: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  double _fallbackYield() {
    final cal = ref.read(calibrationProvider)[_cropId];
    final perHa =
        cal?.meanYieldKgPerHa ?? CropCatalog.byIdOrFirst(_cropId).baselineYieldPerHa;
    return perHa * _areaValue;
  }

  Future<bool?> _confirmHighRisk(DeclarationRisk risk) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber, color: AppColors.riskHigh, size: 32),
        title: const Text('This looks high risk'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final reason in risk.reasons.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('• '),
                    Expanded(child: Text(reason)),
                  ],
                ),
              ),
            if (risk.alternatives.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('Better options right now:',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              for (final alt in risk.alternatives)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                      '${alt.crop.name} — ${alt.saturation.level?.label.toLowerCase() ?? 'not rated (no demand on record)'}, '
                      '${alt.scorePercent}% match'),
                ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Choose another crop'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Declare anyway'),
          ),
        ],
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Where the selected bagsakan came from — or, with none selected, that
  /// nothing is assumed and what the records say, if anything.
  String _bagsakanNote(
    ExpectedBagsakan? expected, {
    required List<Bagsakan> bagsakans,
    required bool forOther,
  }) {
    String? nameOf(String? id) {
      for (final b in bagsakans) {
        if (b.id == id) return b.name;
      }
      return null;
    }

    String basis(ExpectedBagsakan e) {
      final since = e.since == null ? '' : ' (${Fmt.date(e.since)})';
      return switch (e.basis) {
        ExpectedBagsakanBasis.lastDelivery => forOther
            ? 'where the farmer delivered their last harvest$since'
            : 'where you delivered your last harvest$since',
        ExpectedBagsakanBasis.interview => forOther
            ? 'the bagsakan recorded at the farmer\'s interview'
            : 'the bagsakan your technician recorded for you',
        ExpectedBagsakanBasis.declaration => forOther
            ? 'the bagsakan on the farmer\'s latest declaration$since'
            : 'the bagsakan on your latest declaration$since',
      };
    }

    if (_bagsakanId != null && nameOf(_bagsakanId) == null) {
      return 'The bagsakan saved on this declaration is no longer registered. '
          'Choose one, or leave it as "Not decided yet" — the harvest is then '
          'counted at no bagsakan.';
    }
    const counted =
        'so this harvest is counted in that bagsakan\'s expected supply.';
    return switch (_bagsakanSource) {
      _BagsakanSource.saved => 'As saved on this declaration, $counted',
      _BagsakanSource.record =>
        expected != null && expected.bagsakanId == _bagsakanId
            ? 'Pre-filled from ${basis(expected)}, $counted Change it if '
                'this harvest goes elsewhere.'
            : 'Pre-filled from the farmer\'s records, $counted',
      _BagsakanSource.chosen => 'Chosen on this form, $counted',
      null => expected == null || nameOf(expected.bagsakanId) == null
          ? 'Nothing on record says where '
              '${forOther ? 'this farmer delivers' : 'you deliver'}, so no '
              'bagsakan is assumed: until one is chosen, this harvest is '
              'counted at no bagsakan.'
          : 'Not decided — this harvest is counted at no bagsakan. On record: '
              '${nameOf(expected.bagsakanId)}, from ${basis(expected)}.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final agronomy = ref.watch(agronomyDatasetProvider);
    final varieties = agronomy.varietiesFor(_cropId);
    final companionOptions = CropCatalog.crops.where((c) => c.id != _cropId);
    final farmer = widget.targetFarmer ?? ref.watch(farmerContextProvider);
    // The banner shows whenever someone other than the farmer is encoding —
    // from the roster's quick action or from inside the farmer's workspace.
    final signedIn = ref.watch(currentProfileProvider);
    final encodingFor = farmer != null && signedIn != null &&
            signedIn.id != farmer.id
        ? farmer
        : null;
    final farmAsync = widget.targetFarmer != null
        ? ref
            .watch(farmsForFarmerProvider(widget.targetFarmer!.id))
            .whenData((list) => list.isEmpty ? null : list.first)
        : ref.watch(primaryFarmProvider);

    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    final bagsakanSummaries =
        ref.watch(bagsakanSaturationProvider).valueOrNull ?? const [];
    // Where the farmer's records say they deliver, and on what evidence.
    // Pre-fills the bagsakan once; with nothing on record it stays "not
    // decided" — never the first bagsakan in the list, which would add this
    // harvest to a trading post nobody named.
    final expectedBagsakan = farmer == null
        ? null
        : ref
            .watch(expectedBagsakanInfoForFarmerProvider(farmer.id))
            .valueOrNull;
    if (!_bagsakanInitialized && expectedBagsakan != null) {
      _bagsakanId = expectedBagsakan.bagsakanId;
      _bagsakanSource = _BagsakanSource.record;
      _bagsakanInitialized = true;
    }
    final shownBagsakanId =
        bagsakans.any((b) => b.id == _bagsakanId) ? _bagsakanId! : '';
    // The farmer's own plantings, for the volume check under the area field.
    final farmerDeclarations = farmer == null
        ? const <CropDeclaration>[]
        : ref.watch(declarationsForFarmerProvider(farmer.id)).valueOrNull ??
            const <CropDeclaration>[];

    BagsakanSaturationSummary? selectedBagsakanSummary;
    if (_bagsakanId != null) {
      for (final s in bagsakanSummaries) {
        if (s.bagsakan.id == _bagsakanId) {
          selectedBagsakanSummary = s;
          break;
        }
      }
    }

    // Current municipal saturation per crop, so the picker can flag which crops
    // are already oversupplied before the farmer commits to one.
    final saturationByCrop = <String, SaturationResult>{
      for (final r in ref.watch(saturationProvider).valueOrNull ?? const [])
        r.cropId: r,
    };

    // Live risk assessment for whatever is currently selected in the form.
    final barangay = _barangay;
    final risk = barangay == null || _areaValue <= 0
        ? null
        : ref.watch(recommendationsForBarangayProvider(barangay)).maybeWhen(
              orElse: () => null,
              data: (ranked) => ranked.isEmpty
                  ? null
                  : RecommendationEngine.assess(
                      cropId: _cropId,
                      areaHa: _areaValue,
                      barangay: barangay,
                      plantingDate: _plantingDate,
                      ranked: ranked,
                      calibration: ref.watch(calibrationProvider)[_cropId],
                    ),
            );

    // What the entered area means as a harvest, for the note under the field.
    final volume = _PlantingVolume(
      cropName: CropCatalog.nameFor(_cropId),
      plantingKg: _areaValue > 0 ? _plantingKg(risk) : 0,
      otherStandingKg: _otherStandingKg(farmerDeclarations),
    );
    Widget areaField({double? availableHa, double? totalHa}) => _AreaField(
          controller: _area,
          onChanged: _refresh,
          availableHa: availableHa,
          totalHa: totalHa,
          volume: volume,
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit
            ? 'Edit Declaration'
            : encodingFor != null
                ? 'Declare Crop • ${encodingFor.fullName}'
                : 'Declare a Crop'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (encodingFor != null) ...[
              _TechnicianEncodingBanner(farmer: encodingFor),
              const SizedBox(height: 14),
            ],
            if (bagsakans.isNotEmpty) ...[
              AppDropdown<String>(
                // Keyed on the value: the field reads its value only when
                // created, and the pre-fill can arrive after the first frame.
                key: ValueKey('declaration-bagsakan-$shownBagsakanId'),
                label: 'Expected Bagsakan (next harvest drop-off)',
                value: shownBagsakanId,
                prefixIcon: Icons.storefront_outlined,
                items: ['', ...bagsakans.map((b) => b.id)],
                itemLabel: (id) {
                  if (id.isEmpty) return 'Not decided yet';
                  final b = bagsakans.firstWhere((e) => e.id == id);
                  return '${b.name} (${b.barangay})';
                },
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _bagsakanId = v.isEmpty ? null : v;
                    _bagsakanSource =
                        v.isEmpty ? null : _BagsakanSource.chosen;
                    _bagsakanInitialized = true;
                  });
                },
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                      _bagsakanId == null
                          ? Icons.help_outline
                          : Icons.history,
                      size: 13,
                      color: AppColors.primary),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      _bagsakanNote(
                        expectedBagsakan,
                        bagsakans: bagsakans,
                        forOther: encodingFor != null,
                      ),
                      key: const ValueKey('declaration-bagsakan-note'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (selectedBagsakanSummary != null) ...[
                _BagsakanCropOutlookCard(
                  summary: selectedBagsakanSummary,
                  cropId: _cropId,
                  plantingKg: _areaValue > 0 ? _plantingKg(risk) : 0,
                  harvestDate: _harvestDate,
                  existing: widget.existing,
                ),
                const SizedBox(height: 14),
              ],
            ],
            AppDropdown<String>(
              label: 'Crop',
              value: _cropId,
              prefixIcon: Icons.eco,
              items: CropCatalog.crops.map((c) => c.id).toList(),
              itemLabel: CropCatalog.nameFor,
              itemTrailing: (id) =>
                  _SaturationBadge(result: saturationByCrop[id]),
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _cropId = v;
                  _companions.remove(v);
                  _variety = _defaultVarietyFor(v);
                });
              },
            ),
            const SizedBox(height: 6),
            _SaturationLegend(hasData: saturationByCrop.isNotEmpty),
            const SizedBox(height: 14),

            // Variety is a bounded choice, not free text — twelve spellings of
            // the same variety cannot be aggregated for analysis.
            if (varieties.isEmpty)
              AppTextField(
                label: 'Variety',
                initialValue: _variety,
                prefixIcon: Icons.label_outline,
                validator: (v) => Validators.required(v, field: 'Variety'),
                onChanged: (v) => _variety = v.trim(),
              )
            else
              AppDropdown<String>(
                label: 'Variety',
                value: varieties.any((x) => x.name == _variety) ? _variety : null,
                prefixIcon: Icons.label_outline,
                items: varieties.map((x) => x.name).toList(),
                itemLabel: (name) {
                  final v = agronomy.variety(_cropId, name);
                  return v == null
                      ? name
                      : '$name • ${v.maturityDays}d';
                },
                validator: (v) => v == null ? 'Select a variety' : null,
                onChanged: (v) => setState(() => _variety = v),
              ),
            if (_variety != null && varieties.isNotEmpty) ...[
              const SizedBox(height: 6),
              _VarietyNote(
                  notes: agronomy.variety(_cropId, _variety!)?.notes ?? ''),
            ],
            const SizedBox(height: 14),

            // Area validated against the land the farmer actually has, and
            // shown as square metres and kilograms.
            farmAsync.maybeWhen(
              orElse: areaField,
              data: (farm) {
                if (farm == null) {
                  final target = widget.targetFarmer;
                  if (target == null) return areaField();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      areaField(),
                      const SizedBox(height: 14),
                      AppTextField(
                        key: const ValueKey('declaration-farm-area'),
                        label: 'Total farm area (ha)',
                        controller: _farmArea,
                        prefixIcon: Icons.landscape_outlined,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        helperText: '${target.fullName} has no farm on record. '
                            'Enter the whole farm, not only this plot; soil '
                            'type is left blank.',
                        validator: (v) {
                          final base =
                              Validators.positiveNumber(v, field: 'Farm area');
                          if (base != null) return base;
                          final ha =
                              double.tryParse(v!.replaceAll(',', '')) ?? 0;
                          return ha + 1e-9 < _areaValue
                              ? 'The farm cannot be smaller than the '
                                  '${Fmt.area(_areaValue)} being planted'
                              : null;
                        },
                      ),
                    ],
                  );
                }
                return ref.watch(committedAreaProvider(farm.id)).maybeWhen(
                      orElse: areaField,
                      data: (committed) => areaField(
                        availableHa: _availableArea(farm, committed),
                        totalHa: farm.totalAreaHa,
                      ),
                    );
              },
            ),
            const SizedBox(height: 14),
            AppDropdown<String>(
              label: 'Barangay',
              value: _barangay,
              prefixIcon: Icons.location_on_outlined,
              items: AppConstants.barangays,
              itemLabel: (b) => b,
              validator: (v) => v == null ? 'Select a barangay' : null,
              onChanged: (v) => setState(() => _barangay = v),
            ),
            const SizedBox(height: 16),

            // The live guardrail.
            PreDeclarationRiskPanel(risk: risk, areaHa: _areaValue),
            const SizedBox(height: 16),

            AppDateField(
              label: agronomy.usesSeedlings(_cropId)
                  ? 'Transplanting date'
                  : 'Sowing date',
              value: _plantingDate,
              onChanged: (d) => setState(() => _plantingDate = d),
            ),
            const SizedBox(height: 10),
            _CycleSummary(
              cropId: _cropId,
              sowingDate: _sowingDate,
              plantingDate: _plantingDate,
              harvestDate: _harvestDate,
              agronomy: agronomy,
            ),
            const SizedBox(height: 18),
            _IntercropPicker(
              options: companionOptions.map((c) => c.id).toList(),
              selected: _companions,
              onToggle: (id) => setState(() {
                _companions.contains(id)
                    ? _companions.remove(id)
                    : _companions.add(id);
              }),
            ),
            const SizedBox(height: 14),
            AppTextField(
              label: 'Notes (optional)',
              controller: _notes,
              hint: 'Anything worth remembering about this planting',
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _submitting ? null : () => _submit(risk),
              icon: _submitting
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check),
              label: Text(_isEdit ? 'Save Changes' : 'Declare Crop'),
            ),
            const SizedBox(height: 8),
            Text(
              'Declaring records what you are planting so the municipality can '
              'track supply. It is not an application — nobody has to approve it.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  void _refresh() => setState(() {});
}

/// "0.07 ha (700 m²)" — hectares as entered, with the square metres a
/// smallholder plot is usually measured in.
String _areaLabel(double ha) =>
    '${Fmt.area(ha)} (${Fmt.integer((ha * 10000).round())} m²)';

/// What an entered area means as a harvest.
class _PlantingVolume {
  const _PlantingVolume({
    required this.cropName,
    required this.plantingKg,
    required this.otherStandingKg,
  });

  final String cropName;

  /// This planting's expected yield, as it would be saved.
  final double plantingKg;

  /// The farmer's other standing plantings of the same crop.
  final double otherStandingKg;

  double get cycleKg => plantingKg + otherStandingKg;

  /// At or above what one farmer is expected to harvest of a crop per cycle.
  bool get toVerify => cycleKg >= AppConstants.singleFarmerCycleReviewKg;
}

/// Area input that knows how much land is left to plant, and says what the
/// entered area comes to in square metres and kilograms.
class _AreaField extends StatelessWidget {
  const _AreaField({
    required this.controller,
    required this.onChanged,
    this.availableHa,
    this.totalHa,
    this.volume,
  });

  final TextEditingController controller;
  final VoidCallback onChanged;
  final double? availableHa;
  final double? totalHa;
  final _PlantingVolume? volume;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = availableHa;
    final entered = double.tryParse(controller.text.replaceAll(',', '')) ?? 0;
    final v = volume;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppTextField(
          label: 'Area to plant (ha)',
          controller: controller,
          prefixIcon: Icons.crop_landscape,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: AppTextField.decimal,
          validator: (v) {
            final base = Validators.positiveNumber(v, field: 'Area');
            if (base != null) return base;
            if (available == null) return null;
            final entered = double.tryParse(v!.replaceAll(',', '')) ?? 0;
            if (entered > available + 0.0001) {
              return available <= 0
                  ? 'All of your land is already planted. Harvest or cancel a '
                      'declaration first.'
                  : 'You only have ${Fmt.area(available)} left to plant';
            }
            return null;
          },
          onChanged: (_) => onChanged(),
        ),
        if (available != null && totalHa != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.landscape_outlined,
                  size: 13, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                '${Fmt.area(available.clamp(0, double.infinity))} available '
                'of ${Fmt.area(totalHa!)}',
                style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
        if (v != null && entered > 0 && v.plantingKg > 0) ...[
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                v.toVerify ? Icons.warning_amber_rounded : Icons.scale_outlined,
                size: 13,
                color: v.toVerify
                    ? AppColors.riskModerate
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '${_areaLabel(entered)} • about ${Fmt.weightKg(v.plantingKg)} '
                  'of ${v.cropName} expected'
                  '${v.otherStandingKg > 0 ? ' (+ ${Fmt.weightKg(v.otherStandingKg)} already growing)' : ''}'
                  '${v.toVerify ? '. One farmer usually harvests less than ${Fmt.weightKg(AppConstants.singleFarmerCycleReviewKg)} of a crop per cycle — check the area: 1 ha = 10,000 m².' : ''}',
                  key: const ValueKey('declaration-area-volume'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: v.toVerify
                        ? AppColors.riskModerate
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: v.toVerify ? FontWeight.w700 : null,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _VarietyNote extends StatelessWidget {
  const _VarietyNote({required this.notes});
  final String notes;

  @override
  Widget build(BuildContext context) {
    if (notes.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(Icons.info_outline,
            size: 13, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 5),
        Expanded(
          child: Text(notes,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
      ],
    );
  }
}

/// The growth cycle from seedbed to harvest — the "planting cycle halin sa
/// seedlings" view. A single flat growth-duration number could not show this.
class _CycleSummary extends StatelessWidget {
  const _CycleSummary({
    required this.cropId,
    required this.sowingDate,
    required this.plantingDate,
    required this.harvestDate,
    required this.agronomy,
  });

  final String cropId;
  final DateTime? sowingDate;
  final DateTime plantingDate;
  final DateTime harvestDate;
  final AgronomyDataset agronomy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nursery = agronomy.nurseryDaysFor(cropId);
    final totalDays = harvestDate.difference(sowingDate ?? plantingDate).inDays;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.timeline, size: 17, color: AppColors.info),
              const SizedBox(width: 8),
              Text('Growth cycle • $totalDays days total',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          if (sowingDate != null)
            _Step(
              icon: Icons.spa_outlined,
              label: 'Sow in seedbed',
              value: '${Fmt.date(sowingDate)} • $nursery days in nursery',
            ),
          _Step(
            icon: sowingDate != null ? Icons.agriculture : Icons.grass,
            label: sowingDate != null ? 'Transplant to field' : 'Direct sow',
            value: Fmt.date(plantingDate),
          ),
          _Step(
            icon: Icons.shopping_basket_outlined,
            label: 'First harvest',
            value: Fmt.date(harvestDate),
            isLast: true,
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.icon,
    required this.label,
    required this.value,
    this.isLast = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          SizedBox(
            width: 116,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text(value,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

/// Multi-select chips for intercropping companions (mix-and-match strategy).
class _IntercropPicker extends StatelessWidget {
  const _IntercropPicker({
    required this.options,
    required this.selected,
    required this.onToggle,
  });
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Intercropping companions (optional)',
            style: theme.textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        Text('Mix-and-match crops planted alongside to spread market risk.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final id in options)
              FilterChip(
                label: Text(CropCatalog.nameFor(id)),
                selected: selected.contains(id),
                onSelected: (_) => onToggle(id),
              ),
          ],
        ),
      ],
    );
  }
}

/// A compact market-saturation badge shown against a crop in the picker, so the
/// farmer sees which crops are already oversupplied before choosing one. Low-risk
/// crops carry only a dot (the common, unremarkable case); crops near or over
/// demand are called out by name, and so are crops that cannot be rated
/// because no demand is on record — a missing figure is not "open".
class _SaturationBadge extends StatelessWidget {
  const _SaturationBadge({required this.result});

  final SaturationResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    if (r == null) return const SizedBox.shrink();

    final color = switch (r.level) {
      SaturationLevel.high => AppColors.riskHigh,
      SaturationLevel.moderate => AppColors.riskModerate,
      SaturationLevel.low => AppColors.riskLow,
      null => AppColors.notRated,
    };
    final label = switch (r.level) {
      SaturationLevel.high => 'Oversupplied',
      SaturationLevel.moderate => 'Near limit',
      SaturationLevel.low => null,
      null => 'Not rated',
    };

    final dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
    if (label == null) return dot;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot,
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

/// One-line colour key decoding the saturation dots in the crop picker.
class _SaturationLegend extends StatelessWidget {
  const _SaturationLegend({required this.hasData});

  final bool hasData;

  @override
  Widget build(BuildContext context) {
    if (!hasData) return const SizedBox.shrink();
    final theme = Theme.of(context);

    Widget item(Color c, String t) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: c, shape: BoxShape.circle),
            ),
            const SizedBox(width: 4),
            Text(t,
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        );

    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Local market:',
            style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700)),
        item(AppColors.riskLow, 'Open'),
        item(AppColors.riskModerate, 'Near limit'),
        item(AppColors.riskHigh, 'Oversupplied'),
        item(AppColors.notRated, 'Not rated: no demand on record'),
      ],
    );
  }
}

/// Banner shown when a Technician or MAO is encoding a planting record on
/// behalf of a farmer.
class _TechnicianEncodingBanner extends StatelessWidget {
  const _TechnicianEncodingBanner({required this.farmer});
  final Profile farmer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.assignment_ind, color: AppColors.primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Encoding on behalf of ${farmer.fullName}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13)),
                Text(
                  'Brgy. ${farmer.barangay ?? '—'} • '
                  '${farmerReferenceLine(farmer)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Live per-bagsakan supply vs. demand card for the currently selected crop.
/// Answers: "Okay lang bala magtanom subong ka certain nga crop kay gamay
/// palang man sanda kag indi pa ma oversupply ang bagsakan?"
class _BagsakanCropOutlookCard extends StatelessWidget {
  const _BagsakanCropOutlookCard({
    required this.summary,
    required this.cropId,
    required this.plantingKg,
    required this.harvestDate,
    this.existing,
  });

  final BagsakanSaturationSummary summary;
  final String cropId;

  /// This planting's expected yield as it would be saved (0 before an area
  /// is entered).
  final double plantingKg;
  final DateTime harvestDate;

  /// The declaration being edited. If the bagsakan already counts it, its
  /// old figure is replaced rather than added a second time.
  final CropDeclaration? existing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cell = summary.forCrop(cropId);
    if (cell == null) return const SizedBox.shrink();

    final w = summary.window;
    final others = [
      for (final x in cell.contributions)
        if (x.declaration.id != existing?.id) x,
    ];
    final othersKg = others.fold<double>(0, (s, x) => s + x.expectedYieldKg);
    final otherFarmers = others.map((x) => x.farmerId).toSet().length;
    // Only a harvest inside the window competes with the supply counted in
    // it; a later one is outside the figure, as the engine counts it.
    final inWindow = w.contains(harvestDate);
    final withThisKg = othersKg + (inWindow && plantingKg > 0 ? plantingKg : 0);
    final demandKg = cell.demandTons * 1000;
    final rated = cell.demandRecorded && demandKg > 0;
    final projectedIndex = rated ? withThisKg / demandKg : 0.0;
    final level = SaturationEngine.levelForIndex(projectedIndex);
    final percent = (projectedIndex * 100).round();

    final color = !rated
        ? theme.colorScheme.outline
        : switch (level) {
            SaturationLevel.low => AppColors.success,
            SaturationLevel.moderate => AppColors.riskModerate,
            SaturationLevel.high => AppColors.riskHigh,
          };

    final headline = !rated
        ? 'No ${cell.cropName} demand is recorded at ${summary.bagsakan.name}, '
            'so supply here cannot be rated'
        : switch (level) {
            SaturationLevel.low =>
              'Low supply vs. demand — Good to plant ($percent% of bagsakan demand)',
            SaturationLevel.moderate =>
              'Near demand balance at ${summary.bagsakan.name} ($percent%)',
            SaturationLevel.high =>
              'Possible oversupply at ${summary.bagsakan.name} ($percent% of demand)',
          };

    return Container(
      key: const ValueKey('declaration-bagsakan-outlook'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                rated && level == SaturationLevel.high
                    ? Icons.warning_amber_rounded
                    : Icons.storefront,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${summary.bagsakan.name} • ${cell.cropName}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            headline,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: color),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text(
                'Already expected: ${Fmt.weightKg(othersKg)} from '
                '$otherFarmers farmer${otherFarmers == 1 ? '' : 's'}',
                style: theme.textTheme.labelSmall,
              ),
              if (inWindow && plantingKg > 0)
                Text(
                  'With this planting: ${Fmt.weightKg(withThisKg)}',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              Text(
                rated
                    ? 'Bagsakan demand: ${Fmt.weightKg(demandKg)}'
                    : 'Bagsakan demand: not recorded',
                style: theme.textTheme.labelSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (cell.deliveredSupplyTons > 0)
                Text(
                  'Past deliveries recorded: '
                  '${Fmt.weightTons(cell.deliveredSupplyTons)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            inWindow
                ? 'Harvests expected ${Fmt.dateShort(w.start)} – '
                    '${Fmt.dateShort(w.end)}, against what the bagsakan takes '
                    'in those ${w.days} days.'
                : 'This harvest (${Fmt.dateShort(harvestDate)}) falls outside '
                    '${Fmt.dateShort(w.start)} – ${Fmt.dateShort(w.end)}, so '
                    'it is not added to the supply above.',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
          if (rated &&
              summary.lowSupplyCrops.isNotEmpty &&
              level == SaturationLevel.high) ...[
            const SizedBox(height: 8),
            Text(
              'Open demand at this bagsakan: '
              '${summary.lowSupplyCrops.take(4).map((c) => c.cropName).join(', ')}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.success,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
