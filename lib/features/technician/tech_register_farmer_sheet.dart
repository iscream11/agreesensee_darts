import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/provisional_reference.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../models/rsbsa_record.dart';
import '../../providers/app_actions.dart';
import '../../providers/core_providers.dart';
import '../../providers/data_providers.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/rsbsa_repository.dart';
import '../shared/record_fill.dart';
import '../shared/rsbsa_suggestions.dart';
import 'tech_bagsakan_screen.dart';
import 'tech_farmer_workspace_screen.dart';
import 'tech_harvest_interview_sheet.dart';

/// Modal sheet allowing a Technician or MAO to register a farmer account and
/// capture their interview data.
///
/// Every field starts empty unless it was filled from the RSBSA record the
/// technician looked up, and each pre-filled field says where its value came
/// from. Verification follows the evidence: a confirmed RSBSA number makes the
/// account verified, an unconfirmed one leaves it pending, and no number
/// leaves it unverified, with a provisional reference.
Future<Profile?> showRegisterFarmerInterviewSheet(
  BuildContext context,
  WidgetRef ref,
) {
  return showModalBottomSheet<Profile>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const RegisterFarmerInterviewSheet(),
  );
}

class RegisterFarmerInterviewSheet extends ConsumerStatefulWidget {
  const RegisterFarmerInterviewSheet({super.key});

  @override
  ConsumerState<RegisterFarmerInterviewSheet> createState() =>
      _RegisterFarmerInterviewSheetState();
}

class _RegisterFarmerInterviewSheetState
    extends ConsumerState<RegisterFarmerInterviewSheet> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _middleName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _contact = TextEditingController();
  final _rsbsa = TextEditingController();
  final _farmArea = TextEditingController();

  String? _barangay;
  String? _farmBarangay;
  String? _usualBagsakanId;

  /// Cooperative the farmer says they belong to; null = not recorded.
  String? _cooperativeId;
  bool _rsbsaCardChecked = false;
  bool _saving = false;

  // Last harvest ("sa last nga anihan, diin tana nag bagsak") — optional, and
  // when included every field is required.
  bool _includeLastHarvest = false;
  String? _lastCropId;
  final _lastArea = TextEditingController();
  final _lastYieldKg = TextEditingController();
  final _lastPricePerKg = TextEditingController();
  final _lastBuyer = TextEditingController();
  DateTime? _lastHarvestDate;
  SalesChannel? _lastChannel;
  String? _lastBagsakanId;
  bool _lastDateMissing = false;

  // ── RSBSA search ──
  bool _searching = false;

  /// Outcome of the last search; tied to [_lookupDigits] and discarded as soon
  /// as the number in the search box changes.
  _TechRsbsaOutcome? _outcome;
  String? _lookupDigits;

  /// The registry record the form was filled from, used to label fields.
  RsbsaRecord? _filledFrom;

  /// What [_filledFrom] put in the form, so it can be taken back.
  final _fills = RecordFills();

  /// Bumped whenever a lookup changes dropdown values programmatically, so the
  /// dropdowns rebuild showing the value that will actually be saved.
  int _fillGeneration = 0;

  bool get _registryMatch =>
      _filledFrom != null && Rsbsa.normalize(_rsbsa.text) == _lookupDigits;

  @override
  void dispose() {
    for (final c in [
      _firstName,
      _middleName,
      _lastName,
      _email,
      _password,
      _contact,
      _rsbsa,
      _farmArea,
      _lastArea,
      _lastYieldKg,
      _lastPricePerKg,
      _lastBuyer,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onRsbsaChanged(String value) {
    setState(() {
      _rsbsaCardChecked = false;
      if (_lookupDigits != null && Rsbsa.normalize(value) != _lookupDigits) {
        _clearLookup();
      }
    });
  }

  /// A number picked from the drop-down is searched for straight away.
  void _pickSuggestion(String number) {
    _rsbsa.text = number;
    _onRsbsaChanged(number);
    _searchRsbsa();
  }

  /// Forgets the last search and takes back the details copied from it: they
  /// belong to that number and must not be saved under another, or under none.
  /// Fields the technician has edited since keep what was typed.
  void _clearLookup() {
    final loginId = _email.text;
    if (_fills.undo()) {
      _fillGeneration++;
      // Still there if a name was edited after the fill, because it was then
      // rebuilt from both names. Rebuild it from the names that are left.
      if (_email.text == loginId) _deriveLoginId();
    }
    _outcome = null;
    _lookupDigits = null;
    _filledFrom = null;
  }

  /// Looks the number up: first among AgriSense accounts (so an existing
  /// farmer is opened rather than registered twice), then in the RSBSA
  /// registry, auto-filling the form on an exact match.
  Future<void> _searchRsbsa() async {
    FocusScope.of(context).unfocus();
    final number = _rsbsa.text;
    final error = number.trim().isEmpty
        ? 'Enter the RSBSA number to search for. If the farmer has none, leave '
            'it blank and fill in their details.'
        : Validators.rsbsa(number);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: AppColors.danger),
      );
      return;
    }
    final digits = Rsbsa.normalize(number);
    setState(() {
      _searching = true;
      _clearLookup();
    });

    _TechRsbsaOutcome outcome;
    // Technicians already see the whole farmer roster, so showing who holds
    // the number here exposes nothing new.
    final farmers = await ref.read(allFarmersProvider.future);
    Profile? existing;
    for (final f in farmers) {
      if (Rsbsa.normalize(f.rsbsaNumber) == digits) {
        existing = f;
        break;
      }
    }
    if (existing != null) {
      outcome = _TechRsbsaOutcome.existing(existing);
    } else {
      final result = await ref.read(rsbsaRepositoryProvider).lookup(number);
      outcome = _TechRsbsaOutcome.lookup(result);
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _outcome = outcome;
      _lookupDigits = digits;
      _rsbsa.text = Rsbsa.format(number);
      if (outcome.result case RsbsaFound(:final record)) _fillFrom(record);
    });
    _formKey.currentState?.validate();
  }

  void _fillFrom(RsbsaRecord r) {
    _filledFrom = r;
    _fillGeneration++;
    _fills.text(_firstName, r.firstName);
    _fills.text(_middleName, r.middleName ?? '');
    _fills.text(_lastName, r.lastNameWithExtension);
    _fills.text(_contact, r.contactNumber ?? '');
    // Residence and parcel barangays are each filled only from their own
    // field; one that is missing or not in the municipality's list is left
    // empty for the technician to ask.
    _fills.add<String?>(
        read: () => _barangay,
        write: (v) => _barangay = v,
        value: RsbsaRepository.matchBarangay(r.barangay));
    _fills.add<String?>(
        read: () => _farmBarangay,
        write: (v) => _farmBarangay = v,
        value: RsbsaRepository.matchBarangay(r.farmBarangay));
    _fills.text(
        _farmArea,
        (r.farmAreaHa != null && r.farmAreaHa! > 0)
            ? _trim(r.farmAreaHa!)
            : '');
    if (_email.text.isEmpty || _email.text.endsWith('@agrisense.ph')) {
      _fills.text(_email, _loginEmail(r.firstName, r.lastName));
    }
  }

  /// The typed area in the form a record is filled in with, so 2.0 and 2
  /// both read as the recorded 2.
  static String _areaAsRecorded(String text) {
    final v = double.tryParse(text.replaceAll(',', '').trim());
    return v == null ? text : _trim(v);
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  static String _slug(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// A login identifier derived from the name. It is an AgriSense sign-in
  /// handle, not the farmer's own e-mail address, and is labelled as such.
  static String _loginEmail(String first, String last) {
    final f = _slug(first);
    final l = _slug(last);
    if (f.isEmpty) return '';
    return '$f${l.isEmpty ? '' : '.$l'}@agrisense.ph';
  }

  void _onNameChanged() {
    if (_filledFrom != null) setState(() {});
    _deriveLoginId();
  }

  /// Keeps the login ID in step with the names, unless the technician typed an
  /// address of their own.
  void _deriveLoginId() {
    if (_email.text.isEmpty || _email.text.endsWith('@agrisense.ph')) {
      _email.text = _loginEmail(_firstName.text, _lastName.text);
    }
  }

  /// "From RSBSA" / "Not on RSBSA record" note under a pre-filled field.
  String? _note(String current, String? fromRecord) {
    if (_filledFrom == null) return null;
    final source = _filledFrom!.isSynthetic ? 'synthetic test record' : 'RSBSA record';
    if (fromRecord == null || fromRecord.trim().isEmpty) {
      return 'Not on $source — ask the farmer';
    }
    return current.trim() == fromRecord.trim() ? 'From $source' : 'Edited';
  }

  AccountVerification get _resultingVerification =>
      AuthRepository.verificationForInterview(
        rsbsaNumber: _rsbsa.text.trim().isEmpty ? null : _rsbsa.text,
        rsbsaConfirmed: _registryMatch || _rsbsaCardChecked,
      );

  double _num(TextEditingController c) =>
      double.parse(c.text.trim().replaceAll(',', ''));

  Future<void> _submit() async {
    final valid = _formKey.currentState!.validate();
    setState(() =>
        _lastDateMissing = _includeLastHarvest && _lastHarvestDate == null);
    if (!valid || _lastDateMissing) return;

    setState(() => _saving = true);
    try {
      final rsbsa =
          _rsbsa.text.trim().isEmpty ? null : Rsbsa.format(_rsbsa.text);
      final farmer = await ref
          .read(appActionsProvider)
          .registerFarmerFromInterview(
            firstName: _firstName.text.trim(),
            middleName: _middleName.text.trim(),
            lastName: _lastName.text.trim(),
            email: _email.text.trim(),
            password: _password.text,
            contactNumber: _contact.text.trim(),
            rsbsaNumber: rsbsa,
            rsbsaConfirmed: _registryMatch || _rsbsaCardChecked,
            barangay: _barangay!,
            farmBarangay: _farmBarangay!,
            farmAreaHa: _num(_farmArea),
            cooperativeId: _cooperativeId,
            defaultBagsakanId: _usualBagsakanId,
            lastHarvest: !_includeLastHarvest
                ? null
                : LastHarvestInput(
                    cropId: _lastCropId!,
                    areaHa: _num(_lastArea),
                    yieldKg: _num(_lastYieldKg),
                    pricePerKg: _num(_lastPricePerKg),
                    harvestedOn: _lastHarvestDate!,
                    channel: _lastChannel!,
                    bagsakanId: _lastChannel == SalesChannel.bagsakan
                        ? _lastBagsakanId
                        : null,
                    buyerName: _lastChannel == SalesChannel.bagsakan ||
                            _lastBuyer.text.trim().isEmpty
                        ? null
                        : _lastBuyer.text.trim(),
                  ),
          );
      if (mounted) {
        final reference = farmer.provisionalReference;
        Navigator.of(context).pop(farmer);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            // Longer with a reference: it has to be read out to the farmer.
            duration: Duration(seconds: reference == null ? 4 : 10),
            content: Text('Registered ${farmer.fullName} — '
                '${farmer.verification.label}.'
                '${reference == null ? '' : ' '
                    '${ProvisionalReference.describe(reference)}.'}'),
          ),
        );
      }
    } on AuthFailure catch (e) {
      _fail(e.message);
    } on Object catch (e) {
      _fail('Could not register farmer: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.danger),
    );
  }

  /// Cooperative membership as the farmer states it, picked from the
  /// cooperatives on record. Stays "Not recorded" unless the technician picks
  /// one — membership is never assumed.
  Widget _buildCooperativeField() {
    final coops = ref.watch(allCooperativesProvider).valueOrNull ?? const [];
    if (coops.isEmpty) return const SizedBox.shrink();
    final names = {for (final c in coops) c.id: c.name};
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: AppDropdown<String?>(
        key: const ValueKey('tech-cooperative'),
        label: 'Cooperative / association (optional)',
        value: _cooperativeId,
        prefixIcon: Icons.groups_outlined,
        items: [null, ...coops.map((c) => c.id)],
        itemLabel: (id) => id == null ? 'Not recorded' : names[id] ?? id,
        onChanged: (v) => setState(() => _cooperativeId = v),
      ),
    );
  }

  Widget _buildRsbsaSearch(ThemeData theme) {
    final outcome = _outcome;
    final number = Rsbsa.format(_rsbsa.text);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.manage_search,
                  size: 18, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Search RSBSA number',
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Fills in the farmer\'s details from the RSBSA registry, or finds '
            'them if they already have an account.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  key: const ValueKey('tech-rsbsa-field'),
                  controller: _rsbsa,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.search,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9\- ]')),
                    LengthLimitingTextInputFormatter(24),
                  ],
                  decoration: const InputDecoration(
                    hintText: 'RR-PP-MM-BBB-SSSSSS',
                    prefixIcon: Icon(Icons.badge_outlined),
                    isDense: true,
                  ),
                  onChanged: _onRsbsaChanged,
                  onFieldSubmitted: (_) => _searchRsbsa(),
                  validator: (v) {
                    final format = Validators.rsbsa(v, optional: true);
                    if (format != null) return format;
                    if (Rsbsa.normalize(v) == _lookupDigits &&
                        _outcome?.existing != null) {
                      return 'Already registered — open the farmer instead';
                    }
                    if (!Rsbsa.syntheticAllowed && Rsbsa.isSyntheticTest(v)) {
                      return 'Synthetic test numbers are not accepted here';
                    }
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('tech-rsbsa-search'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: _searching ? null : _searchRsbsa,
                icon: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.search, size: 18),
                label: const Text('Search'),
              ),
            ],
          ),
          RsbsaSuggestions(
            numbers:
                ref.watch(rsbsaRepositoryProvider).suggestions(_rsbsa.text),
            onPick: _pickSuggestion,
          ),
          if (outcome != null) ...[
            const SizedBox(height: 10),
            if (outcome.existing != null)
              _RsbsaNotice(
                icon: Icons.person_search,
                color: AppColors.info,
                title: 'Already registered: ${outcome.existing!.fullName}',
                message: 'Brgy. ${outcome.existing!.barangay ?? 'not recorded'}'
                    ' • RSBSA $number • ${outcome.existing!.verification.label}. '
                    'Open this farmer instead of creating a second account.',
                action: FilledButton.tonalIcon(
                  onPressed: () {
                    final navContext = Navigator.of(context).context;
                    final farmer = outcome.existing!;
                    Navigator.of(context).pop();
                    openFarmerWorkspace(navContext, farmer);
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open farmer'),
                ),
              )
            else
              switch (outcome.result!) {
                RsbsaFound(:final record) when record.isSynthetic =>
                  _RsbsaNotice(
                    icon: Icons.science_outlined,
                    color: AppColors.tertiary,
                    title: Rsbsa.syntheticLabel,
                    message: 'Fictional test record ${record.fullName}, filled '
                        'in below for testing the lookup. It is not an MAO or '
                        'government RSBSA record.',
                  ),
                RsbsaFound(:final record) => _RsbsaNotice(
                    icon: Icons.task_alt,
                    color: AppColors.success,
                    title: 'Found in RSBSA registry: ${record.fullName}',
                    message: 'Details filled in below. Confirm them with the '
                        'farmer and complete anything marked "not on RSBSA '
                        'record".',
                  ),
                RsbsaNotFound() => _RsbsaNotice(
                    icon: Icons.search_off,
                    color: AppColors.riskModerate,
                    title: 'No RSBSA record found for $number',
                    message: 'Check the number on the farmer\'s RSBSA ID, or '
                        'fill in their details manually.',
                  ),
                RsbsaAlreadyRegistered() => _RsbsaNotice(
                    icon: Icons.person_off_outlined,
                    color: AppColors.danger,
                    title: 'This RSBSA number already has an account',
                    message: 'Pull down to refresh the farmer list and search '
                        'the roster for this farmer.',
                  ),
                RsbsaSourceUnavailable(:final reason) => _RsbsaNotice(
                    icon: Icons.cloud_off_outlined,
                    color: AppColors.riskModerate,
                    title: 'RSBSA registry unavailable',
                    message: reason,
                  ),
              },
          ],
        ],
      ),
    );
  }

  Widget _verificationPreview(ThemeData theme) {
    final hasNumber = _rsbsa.text.trim().isNotEmpty;
    final status = _resultingVerification;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasNumber && !_registryMatch)
          CheckboxListTile(
            key: const ValueKey('tech-rsbsa-card-checked'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _rsbsaCardChecked,
            onChanged: (v) => setState(() => _rsbsaCardChecked = v ?? false),
            title: const Text(
                'I checked this number against the farmer\'s RSBSA ID / '
                'enrollment stub'),
          ),
        Row(
          children: [
            Icon(status.icon, size: 16, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                switch (status) {
                  AccountVerification.verified => _registryMatch
                      ? 'Will be saved as Verified (RSBSA number matched the '
                          '${_filledFrom!.isSynthetic ? 'synthetic test ' : ''}'
                          'registry).'
                      : 'Will be saved as Verified (RSBSA ID checked by you).',
                  AccountVerification.pending =>
                    'Will be saved as Pending verification — the RSBSA '
                        'number has not been confirmed.',
                  _ => 'Will be saved as Unverified — no RSBSA number. A '
                      'provisional reference (PROV- and six digits) will be '
                      'issued; it is not an RSBSA number.',
                },
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final bagsakans = ref.watch(bagsakansProvider).valueOrNull ?? const [];
    final barangayUnmatched = _filledFrom != null && _barangay == null;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 16),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Register Farmer Account (Technician Interview)',
                  style: theme.textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                'Creates the farmer\'s account and farm parcel from what the '
                'farmer tells you. Leave optional fields blank if not given.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              _buildRsbsaSearch(theme),
              const SizedBox(height: 8),
              _verificationPreview(theme),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppTextField(
                      key: const ValueKey('tech-first-name'),
                      label: 'First name',
                      textCapitalization: TextCapitalization.words,
                      controller: _firstName,
                      prefixIcon: Icons.person_outline,
                      helperText:
                          _note(_firstName.text, _filledFrom?.firstName),
                      validator: (v) =>
                          Validators.required(v, field: 'First name'),
                      onChanged: (_) => _onNameChanged(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      key: const ValueKey('tech-last-name'),
                      label: 'Last name',
                      textCapitalization: TextCapitalization.words,
                      controller: _lastName,
                      helperText: _note(
                          _lastName.text, _filledFrom?.lastNameWithExtension),
                      validator: (v) =>
                          Validators.required(v, field: 'Last name'),
                      onChanged: (_) => _onNameChanged(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AppTextField(
                key: const ValueKey('tech-middle-name'),
                label: 'Middle name (optional)',
                textCapitalization: TextCapitalization.words,
                controller: _middleName,
                prefixIcon: Icons.person_outline,
                helperText: _filledFrom == null
                    ? null
                    : _note(_middleName.text, _filledFrom!.middleName),
                onChanged: (_) {
                  if (_filledFrom != null) setState(() {});
                },
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: AppTextField(
                      key: const ValueKey('tech-email'),
                      label: 'Login ID (e-mail format)',
                      controller: _email,
                      prefixIcon: Icons.email_outlined,
                      keyboardType: TextInputType.emailAddress,
                      helperText: 'Sign-in handle, not the farmer\'s e-mail',
                      validator: Validators.email,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      key: const ValueKey('tech-password'),
                      label: 'Initial password',
                      controller: _password,
                      prefixIcon: Icons.lock_outline,
                      helperText: 'Give this to the farmer',
                      validator: Validators.password,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AppDropdown<String>(
                key: ValueKey('tech-barangay-$_fillGeneration'),
                label: 'Barangay of residence',
                value: _barangay,
                prefixIcon: Icons.location_on_outlined,
                items: AppConstants.barangays,
                itemLabel: (b) => b,
                validator: (v) => v == null ? 'Choose the barangay' : null,
                onChanged: (v) => setState(() => _barangay = v),
              ),
              if (barangayUnmatched)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text(
                    _filledFrom!.barangay == null
                        ? 'Barangay of residence not on the record — ask the '
                            'farmer'
                        : 'Barangay on the record ("${_filledFrom!.barangay}") '
                            'is not in the municipality\'s list — ask the '
                            'farmer',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: AppColors.riskModerate),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: FarmAreaField(
                      key: const ValueKey('tech-farm-area'),
                      label: 'Farm area (ha)',
                      controller: _farmArea,
                      prefixIcon: null,
                      helperText: _filledFrom == null
                          ? null
                          : _note(
                              _areaAsRecorded(_farmArea.text),
                              _filledFrom!.farmAreaHa == null
                                  ? null
                                  : _trim(_filledFrom!.farmAreaHa!)),
                      validator: (v) =>
                          Validators.positiveNumber(v, field: 'Farm area'),
                      onChanged: (_) {
                        if (_filledFrom != null) setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppTextField(
                      key: const ValueKey('tech-contact'),
                      label: 'Contact (optional)',
                      controller: _contact,
                      prefixIcon: Icons.phone_outlined,
                      keyboardType: TextInputType.phone,
                      helperText:
                          _note(_contact.text, _filledFrom?.contactNumber),
                      onChanged: (_) {
                        if (_filledFrom != null) setState(() {});
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AppDropdown<String>(
                key: ValueKey('tech-farm-barangay-$_fillGeneration'),
                label: 'Farm parcel barangay',
                value: _farmBarangay,
                prefixIcon: Icons.landscape_outlined,
                items: AppConstants.barangays,
                itemLabel: (b) => b,
                validator: (v) =>
                    v == null ? 'Choose where the farm is' : null,
                onChanged: (v) => setState(() => _farmBarangay = v),
              ),
              if (_filledFrom != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text(
                    _filledFrom!.farmBarangay == null
                        ? 'Farm barangay not on the record — ask the farmer'
                        : RsbsaRepository.matchBarangay(
                                    _filledFrom!.farmBarangay) ==
                                null
                            ? 'Farm barangay on the record '
                                '("${_filledFrom!.farmBarangay}") is not in '
                                'the list — ask the farmer'
                            : 'From the record',
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: _filledFrom!.farmBarangay == null ||
                                RsbsaRepository.matchBarangay(
                                        _filledFrom!.farmBarangay) ==
                                    null
                            ? AppColors.riskModerate
                            : theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              _buildCooperativeField(),
              const Divider(height: 24),
              Text('Interview: usual drop-off & last harvest',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: bagsakans.isEmpty
                        ? const Text('No bagsakan registered yet.')
                        : AppDropdown<String>(
                            key: ValueKey('tech-usual-$_usualBagsakanId'),
                            label: 'Usual bagsakan (optional)',
                            value: _usualBagsakanId,
                            prefixIcon: Icons.storefront_outlined,
                            items: bagsakans.map((b) => b.id).toList(),
                            itemLabel: (id) =>
                                bagsakans.firstWhere((b) => b.id == id).name,
                            onChanged: (v) =>
                                setState(() => _usualBagsakanId = v),
                          ),
                  ),
                  if (_usualBagsakanId != null)
                    IconButton(
                      tooltip: 'Clear — not recorded',
                      icon: const Icon(Icons.clear),
                      onPressed: () =>
                          setState(() => _usualBagsakanId = null),
                    ),
                  const SizedBox(width: 4),
                  IconButton.filledTonal(
                    tooltip: 'Add the bagsakan the farmer named',
                    icon: const Icon(Icons.add_business),
                    onPressed: () async {
                      final added = await showBagsakanFormSheet(context, ref);
                      if (added != null && mounted) {
                        setState(() => _usualBagsakanId = added.id);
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
                  label: 'Last harvested crop',
                  value: _lastCropId,
                  prefixIcon: Icons.eco,
                  items: CropCatalog.crops.map((c) => c.id).toList(),
                  itemLabel: CropCatalog.nameFor,
                  validator: (v) => v == null ? 'Choose the crop' : null,
                  onChanged: (v) => setState(() => _lastCropId = v),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: AppTextField(
                        label: 'Area (ha)',
                        controller: _lastArea,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        validator: (v) {
                          final e = Validators.positiveNumber(v, field: 'Area');
                          if (e != null) return e;
                          final farm = double.tryParse(
                              _farmArea.text.trim().replaceAll(',', ''));
                          final a = double.parse(v!.trim().replaceAll(',', ''));
                          if (farm != null && a > farm) {
                            return 'More than the farm area';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppTextField(
                        label: 'Volume (kg)',
                        controller: _lastYieldKg,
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
                        label: 'Price (₱/kg)',
                        controller: _lastPricePerKg,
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
                  onChanged: (d) => setState(() {
                    _lastHarvestDate = d;
                    _lastDateMissing = false;
                  }),
                ),
                if (_lastDateMissing)
                  Padding(
                    padding: const EdgeInsets.only(left: 12, top: 4),
                    child: Text('Enter the harvest date',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.error)),
                  ),
                const SizedBox(height: 10),
                SalesChannelFields(
                  channel: _lastChannel,
                  bagsakanId: _lastBagsakanId,
                  bagsakans: bagsakans,
                  buyer: _lastBuyer,
                  onChannel: (v) => setState(() => _lastChannel = v),
                  onBagsakan: (v) => setState(() => _lastBagsakanId = v),
                  onAddBagsakan: () async {
                    final added = await showBagsakanFormSheet(context, ref);
                    if (added != null && mounted) {
                      setState(() => _lastBagsakanId = added.id);
                    }
                  },
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                key: const ValueKey('tech-register-submit'),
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

/// Result of a technician's RSBSA search: either an existing AgriSense
/// farmer holding the number, or the registry lookup result.
class _TechRsbsaOutcome {
  const _TechRsbsaOutcome.existing(Profile this.existing) : result = null;
  const _TechRsbsaOutcome.lookup(RsbsaLookupResult this.result)
      : existing = null;

  final Profile? existing;
  final RsbsaLookupResult? result;
}

class _RsbsaNotice extends StatelessWidget {
  const _RsbsaNotice({
    required this.icon,
    required this.color,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(message, style: theme.textTheme.bodySmall),
                if (action != null) ...[
                  const SizedBox(height: 8),
                  action!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
