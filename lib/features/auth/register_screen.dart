import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/provisional_reference.dart';
import '../../core/utils/rsbsa.dart';
import '../../core/utils/validators.dart';
import '../../core/widgets/form_fields.dart';
import '../../models/enums.dart';
import '../../models/rsbsa_record.dart';
import '../../providers/auth_controller.dart';
import '../../providers/core_providers.dart';
import '../../providers/data_providers.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/rsbsa_repository.dart';
import '../shared/record_fill.dart';
import '../shared/rsbsa_suggestions.dart';
import 'post_signup_advisory_screen.dart';

/// New-account registration.
///
/// The name is captured in parts (not one "full name" box) so it can be matched
/// against the MAO's RSBSA roster, and farmers supply their RSBSA number and
/// barangay so residency can be **confirmed by a cooperative officer** rather
/// than merely asserted by whoever is filling in the form.
///
/// Farmers already enrolled in the MAO's RSBSA registry can look their record
/// up by number and have the form pre-filled. Pre-filled values stay editable,
/// gaps are flagged for the farmer to complete, and every farmer reviews and
/// confirms their details before the account is created.
///
/// A farmer without an RSBSA number leaves it blank. The account stays
/// unverified and gets a provisional reference, shown after registration and on
/// the Account tab.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _middleName = TextEditingController();
  final _lastName = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _contact = TextEditingController();
  final _rsbsa = TextEditingController();
  final _farmArea = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();

  UserRole _role = UserRole.farmer;
  String? _barangay;
  String? _farmBarangay;

  /// The cooperative the account belongs to — only ever the one the person
  /// picked. Null means none was chosen; nobody is attached by default.
  String? _cooperativeId;
  bool _submitting = false;

  // ── RSBSA lookup state ──
  bool _searching = false;

  /// The result of the last lookup, valid only while the number in the field
  /// still matches [_lookupDigits]. Editing the number discards it.
  RsbsaLookupResult? _lookup;
  String? _lookupDigits;

  /// The registry record whose details the farmer chose to use. Kept only in
  /// memory for this screen, to label pre-filled fields and the review.
  RsbsaRecord? _applied;

  /// What [_applied] put in the form, so it can be taken back.
  final _fills = RecordFills();

  bool get _isFarmer => _role == UserRole.farmer;

  @override
  void dispose() {
    _firstName.dispose();
    _middleName.dispose();
    _lastName.dispose();
    _username.dispose();
    _email.dispose();
    _contact.dispose();
    _rsbsa.dispose();
    _farmArea.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  // ── RSBSA lookup ─────────────────────────────────────────────────────────

  void _onRsbsaChanged(String value) {
    // Always rebuilt: what the form says about verification depends on whether
    // there is a number.
    setState(() {
      // A result (and any record applied from it) belongs to one exact number.
      // Once the number changes it no longer applies, so drop it rather than
      // leave another number's details on screen.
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

  /// Forgets the last lookup and takes back the details copied from it. Fields
  /// the farmer has edited since keep what they typed.
  void _clearLookup() {
    _fills.undo();
    _lookup = null;
    _lookupDigits = null;
    _applied = null;
  }

  Future<void> _searchRsbsa() async {
    FocusScope.of(context).unfocus();
    final number = _rsbsa.text;
    final error = number.trim().isEmpty
        ? 'Enter the RSBSA number to search for. If you do not have one, '
            'leave it blank and fill in your details below.'
        : Validators.rsbsa(number);
    if (error != null) {
      _showError(error);
      return;
    }
    setState(() {
      _searching = true;
      _clearLookup();
    });
    final result = await ref.read(rsbsaRepositoryProvider).lookup(number);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _lookup = result;
      _lookupDigits = Rsbsa.normalize(number);
      // Show the number in its canonical form once it has been checked.
      _rsbsa.text = Rsbsa.format(number);
    });
    // Re-run validation so an "already registered" number is flagged inline.
    if (result is RsbsaAlreadyRegistered) _formKey.currentState?.validate();
  }

  /// Copies the record's details into the form. Only fields the record has
  /// are written; anything it lacks keeps what the farmer typed.
  void _applyRecord(RsbsaRecord r) {
    setState(() {
      _applied = r;
      _fills.text(_firstName, r.firstName);
      if (r.middleName != null) _fills.text(_middleName, r.middleName!);
      _fills.text(_lastName, r.lastNameWithExtension);
      if (r.contactNumber != null) _fills.text(_contact, r.contactNumber!);
      // A barangay is copied only when the record's value is one of this
      // municipality's barangays. The farm location comes from the record's
      // own farm-parcel barangay — never from the residence.
      final brgy = RsbsaRepository.matchBarangay(r.barangay);
      if (brgy != null) {
        _fills.add<String?>(
            read: () => _barangay, write: (v) => _barangay = v, value: brgy);
      }
      final farmBrgy = RsbsaRepository.matchBarangay(r.farmBarangay);
      if (farmBrgy != null) {
        _fills.add<String?>(
            read: () => _farmBarangay,
            write: (v) => _farmBarangay = v,
            value: farmBrgy);
      }
      if (r.farmAreaHa != null && r.farmAreaHa! > 0) {
        _fills.text(_farmArea, _trimNum(r.farmAreaHa!));
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.isSynthetic
            ? 'Details filled in from a SYNTHETIC TEST record (development '
                'data, not an MAO record). Check each field before continuing.'
            : 'Details filled in from your RSBSA record. Please check '
                'each one and correct anything that has changed.'),
      ),
    );
  }

  void _rejectRecord() {
    setState(_clearLookup);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Record not used. Check the number on your RSBSA card. '
            'If you do not have one, clear the number. Then fill in your '
            'details below.'),
      ),
    );
  }

  /// Helper line under a field: where its value came from, or that the RSBSA
  /// record had nothing for it.
  String? _provenance(String current, String? fromRecord) {
    final r = _applied;
    if (r == null) return null;
    final source =
        r.isSynthetic ? 'the synthetic test record' : 'your RSBSA record';
    if (fromRecord == null || fromRecord.trim().isEmpty) {
      return 'Not on $source — please fill in';
    }
    return current.trim() == fromRecord.trim()
        ? 'From $source'
        : 'Changed from $source';
  }

  /// [_provenance] for a barangay dropdown, which can only hold one of the
  /// municipality's barangays. A record value outside that list is quoted as
  /// written so the farmer can pick the right one — it is not dropped silently
  /// and no other barangay is put in its place.
  String? _barangayProvenance(String? current, String? recordValue) {
    final r = _applied;
    if (r == null) return null;
    final raw = recordValue?.trim();
    if (raw != null &&
        raw.isNotEmpty &&
        RsbsaRepository.matchBarangay(raw) == null) {
      final source = r.isSynthetic
          ? 'The synthetic test record'
          : 'Your RSBSA record';
      return '$source lists "$raw", which is not one of this '
          'municipality\'s barangays — select the correct one';
    }
    return _provenance(current ?? '', RsbsaRepository.matchBarangay(raw));
  }

  static String _trimNum(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';

  // ── Submit ──────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_barangay == null) {
      _showError('Please select your barangay.');
      return;
    }
    if (!_isFarmer && _cooperativeId == null) {
      _showError('Select the cooperative you represent.');
      return;
    }
    if (_isFarmer) {
      final confirmed = await _confirmReview();
      if (confirmed != true || !mounted) return;
    }
    setState(() => _submitting = true);
    // Held before the request: the router replaces this screen once the account
    // exists, and what is said about it must still be shown.
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Membership is whatever was picked on the form. An account is never
      // attached to a cooperative the person did not choose.
      final cooperativeId = _cooperativeId;
      final barangay = _barangay!;

      final profile = await ref.read(authControllerProvider.notifier).signUp(
            email: _email.text.trim(),
            password: _password.text,
            firstName: _firstName.text.trim(),
            lastName: _lastName.text.trim(),
            middleName: _middleName.text.trim().isEmpty
                ? null
                : _middleName.text.trim(),
            username: _username.text.trim(),
            role: _role,
            contactNumber: _contact.text.trim(),
            barangay: barangay,
            cooperativeId: cooperativeId,
            rsbsaNumber: !_isFarmer || _rsbsa.text.trim().isEmpty
                ? null
                : Rsbsa.format(_rsbsa.text),
            farmAreaHa: _isFarmer ? _farmAreaValue : null,
            farmBarangay: _isFarmer && _farmAreaValue != null ? _farmBarangay : null,
          );

      final reference = profile.provisionalReference;
      if (reference != null) {
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 10),
            content: Text('Account created. '
                '${ProvisionalReference.describe(reference)}. You can find it '
                'again in your Account tab.'),
          ),
        );
      }

      // Land farmers on advice for their barangay rather than an empty
      // dashboard — the first thing they need is what is worth planting.
      if (mounted && _isFarmer) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PostSignupAdvisoryScreen(barangay: barangay),
          ),
        );
      }
    } on AuthFailure catch (e) {
      messenger.showSnackBar(_errorBar(e.message));
    } on Object catch (e) {
      messenger.showSnackBar(_errorBar('Registration failed: $e'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  bool get _hasRsbsa => _rsbsa.text.trim().isNotEmpty;

  double? get _farmAreaValue {
    final v = double.tryParse(_farmArea.text.replaceAll(',', '').trim());
    return (v == null || v <= 0) ? null : v;
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(_errorBar(message));
  }

  static SnackBar _errorBar(String message) =>
      SnackBar(content: Text(message), backgroundColor: AppColors.danger);

  /// Final review before the account is created. Shows every detail that will
  /// be saved and, when an RSBSA record was used, which values came from it,
  /// which the farmer changed, and which they added.
  Future<bool?> _confirmReview() {
    final r = _applied;
    final middle = _middleName.text.trim();
    final rows = <_ReviewRow>[
      _ReviewRow(
        'RSBSA number',
        _hasRsbsa
            ? Rsbsa.format(_rsbsa.text)
            : 'None. You will get a provisional reference, which is not an '
                'RSBSA number.',
        r?.rsbsaNumber,
      ),
      _ReviewRow('First name', _firstName.text.trim(), r?.firstName),
      _ReviewRow('Middle name', middle.isEmpty ? '—' : middle, r?.middleName),
      _ReviewRow('Last name', _lastName.text.trim(), r?.lastNameWithExtension),
      _ReviewRow('Contact number', _contact.text.trim(), r?.contactNumber),
      _ReviewRow('Barangay', _barangay ?? '—',
          RsbsaRepository.matchBarangay(r?.barangay)),
      _ReviewRow(
        'Farm area',
        _farmAreaValue == null ? '—' : '${_trimNum(_farmAreaValue!)} ha',
        r?.farmAreaHa == null ? null : '${_trimNum(r!.farmAreaHa!)} ha',
      ),
      _ReviewRow(
        'Farm location',
        _farmAreaValue == null ? '—' : (_farmBarangay ?? '—'),
        RsbsaRepository.matchBarangay(r?.farmBarangay),
      ),
      _ReviewRow('Cooperative', _cooperativeName ?? 'None', null,
          fromRegistry: false),
      _ReviewRow('Username', _username.text.trim(), null,
          fromRegistry: false),
      _ReviewRow('Email', _email.text.trim().toLowerCase(), null,
          fromRegistry: false),
    ];

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.fact_check_outlined, color: AppColors.primary),
        title: const Text('Review your details'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r == null
                      ? 'Make sure everything is correct before creating your '
                          'account.'
                      : r.isSynthetic
                          ? 'These details came from a SYNTHETIC TEST record '
                              '— development data, not an MAO RSBSA record. '
                              'Check everything before creating the account.'
                          : 'Your details were filled in from the MAO RSBSA '
                              'registry. Make sure everything is correct and '
                              'up to date before creating your account.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                for (final row in rows)
                  _ReviewLine(
                    row: row,
                    showSource: r != null,
                    synthetic: r?.isSynthetic ?? false,
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Edit details'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm & create account'),
          ),
        ],
      ),
    );
  }

  /// Name of the picked cooperative, from the list on record.
  String? get _cooperativeName {
    final id = _cooperativeId;
    if (id == null) return null;
    final coops = ref.read(allCooperativesProvider).valueOrNull ?? const [];
    for (final c in coops) {
      if (c.id == id) return c.name;
    }
    return null;
  }

  /// Cooperative membership. Optional for farmers ("None" is a real answer);
  /// required for cooperative officers, whose portal shows their
  /// cooperative's members. The list is read from the cooperatives table.
  Widget _buildCooperativePicker(BuildContext context) {
    final coopsAsync = ref.watch(allCooperativesProvider);
    return coopsAsync.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => _LookupMessage(
        icon: Icons.cloud_off_outlined,
        color: AppColors.riskModerate,
        title: 'Could not load the cooperative list',
        message: '$e',
        action: TextButton.icon(
          onPressed: () => ref.invalidate(allCooperativesProvider),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ),
      data: (coops) {
        if (coops.isEmpty) {
          return _LookupMessage(
            icon: Icons.groups_outlined,
            color: AppColors.info,
            title: 'No cooperative is registered yet',
            message: _isFarmer
                ? 'You can join one later.'
                : 'A cooperative account needs its cooperative on record. '
                    'Ask the Municipal Agriculture Office to add it first.',
          );
        }
        final ids = <String?>[if (_isFarmer) null, ...coops.map((c) => c.id)];
        final names = {for (final c in coops) c.id: c.name};
        return AppDropdown<String?>(
          key: ValueKey('reg-coop-$_role'),
          label: _isFarmer
              ? 'Cooperative / association (optional)'
              : 'Cooperative you represent',
          value: _cooperativeId,
          prefixIcon: Icons.groups_outlined,
          items: ids,
          itemLabel: (id) => id == null ? 'None' : names[id] ?? id,
          validator: (v) => !_isFarmer && v == null
              ? 'Select the cooperative you represent'
              : null,
          onChanged: (v) => setState(() => _cooperativeId = v),
        );
      },
    );
  }

  Widget _buildRsbsaLookup(BuildContext context) {
    final theme = Theme.of(context);
    final result = _lookup;
    final lookupNumber = Rsbsa.format(_rsbsa.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Already enrolled in the RSBSA? Search your number to fill in this '
          'form from the Municipal Agriculture Office registry. If you do not '
          'have a number, leave it blank.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: AppTextField(
                key: const ValueKey('reg-rsbsa-field'),
                label: 'RSBSA number (if you have one)',
                controller: _rsbsa,
                prefixIcon: Icons.badge_outlined,
                hint: 'RR-PP-MM-BBB-SSSSSS',
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9\- ]')),
                  LengthLimitingTextInputFormatter(24),
                ],
                onChanged: _onRsbsaChanged,
                validator: (v) {
                  final format = Validators.rsbsa(v, optional: true);
                  if (format != null) return format;
                  final sameNumber = Rsbsa.normalize(v) == _lookupDigits;
                  if (sameNumber && _lookup is RsbsaAlreadyRegistered) {
                    return 'This RSBSA number already has an account';
                  }
                  return null;
                },
                textInputAction: TextInputAction.search,
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              // Align with the text field rather than its label.
              padding: const EdgeInsets.only(bottom: 4),
              child: FilledButton.tonalIcon(
                key: const ValueKey('reg-rsbsa-search'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: _searching ? null : _searchRsbsa,
                icon: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.search),
                label: const Text('Search'),
              ),
            ),
          ],
        ),
        RsbsaSuggestions(
          numbers: ref.watch(rsbsaRepositoryProvider).suggestions(_rsbsa.text),
          onPick: _pickSuggestion,
        ),
        if (result != null) ...[
          const SizedBox(height: 12),
          switch (result) {
            RsbsaFound(:final record) when _applied == null =>
              _RsbsaRecordCard(
                record: record,
                onUse: () => _applyRecord(record),
                onReject: _rejectRecord,
              ),
            RsbsaFound(:final record) => _LookupMessage(
                icon: record.isSynthetic ? Icons.science_outlined : Icons.task_alt,
                color: record.isSynthetic
                    ? AppColors.riskModerate
                    : AppColors.success,
                title: record.isSynthetic
                    ? 'Details filled in from a synthetic test record'
                    : 'Details filled in from your RSBSA record',
                message: record.isSynthetic
                    ? '${Rsbsa.syntheticLabel}. Check each field below and '
                        'complete any field marked "not on the synthetic test '
                        'record".'
                    : 'Check each field below. Correct anything that has '
                        'changed and complete any field marked "not on your '
                        'RSBSA record".',
              ),
            RsbsaNotFound() => _LookupMessage(
                icon: Icons.search_off,
                color: AppColors.info,
                title: 'No RSBSA record found for $lookupNumber',
                message: 'Check the number against your RSBSA card. If it is '
                    'correct, your record may not be in the registry yet. You '
                    'can still register: fill in your details below and your '
                    'technician will verify your number.',
              ),
            RsbsaAlreadyRegistered() => _LookupMessage(
                icon: Icons.person_off_outlined,
                color: AppColors.danger,
                title: 'This RSBSA number is already registered',
                message: 'An AgriSense account already uses $lookupNumber. '
                    'Sign in to that account instead. If you did not create '
                    'it, contact your barangay technician or the Municipal '
                    'Agriculture Office.',
                action: TextButton.icon(
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.login),
                  label: const Text('Go to sign in'),
                ),
              ),
            RsbsaSourceUnavailable(:final reason) => _LookupMessage(
                icon: Icons.cloud_off_outlined,
                color: AppColors.riskModerate,
                title: 'RSBSA lookup unavailable',
                message: reason,
              ),
          },
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create Account')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _RoleSelector(
                      value: _role,
                      onChanged: (r) => setState(() => _role = r),
                    ),
                    if (_isFarmer) ...[
                      const SizedBox(height: 18),
                      _SectionLabel('Your RSBSA record'),
                      _buildRsbsaLookup(context),
                    ],
                    const SizedBox(height: 18),
                    _SectionLabel('Your name'),
                    AppTextField(
                      key: const ValueKey('reg-first-name'),
                      label: 'First name',
                      controller: _firstName,
                      prefixIcon: Icons.person_outline,
                      helperText:
                          _provenance(_firstName.text, _applied?.firstName),
                      onChanged: (_) => setState(() {}),
                      validator: (v) =>
                          Validators.required(v, field: 'First name'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    AppTextField(
                      key: const ValueKey('reg-middle-name'),
                      label: 'Middle name (optional)',
                      controller: _middleName,
                      prefixIcon: Icons.person_outline,
                      helperText: _applied?.middleName == null
                          ? null
                          : _provenance(
                              _middleName.text, _applied?.middleName),
                      onChanged: (_) => setState(() {}),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    AppTextField(
                      key: const ValueKey('reg-last-name'),
                      label: 'Last name',
                      controller: _lastName,
                      prefixIcon: Icons.badge_outlined,
                      helperText: _provenance(
                          _lastName.text, _applied?.lastNameWithExtension),
                      onChanged: (_) => setState(() {}),
                      validator: (v) =>
                          Validators.required(v, field: 'Last name'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 20),
                    _SectionLabel('Account details'),
                    AppTextField(
                      key: const ValueKey('reg-username'),
                      label: 'Username',
                      controller: _username,
                      prefixIcon: Icons.alternate_email,
                      hint: 'e.g. juan.delacruz',
                      validator: Validators.username,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    AppTextField(
                      key: const ValueKey('reg-email'),
                      label: 'Email',
                      controller: _email,
                      prefixIcon: Icons.email_outlined,
                      keyboardType: TextInputType.emailAddress,
                      validator: Validators.email,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    AppTextField(
                      key: const ValueKey('reg-contact'),
                      label: 'Contact number',
                      controller: _contact,
                      prefixIcon: Icons.phone_outlined,
                      keyboardType: TextInputType.phone,
                      helperText: _provenance(
                          _contact.text, _applied?.contactNumber),
                      onChanged: (_) => setState(() {}),
                      validator: Validators.phone,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 20),
                    _SectionLabel('Residency'),
                    AppDropdown<String>(
                      // Keyed on the value so a lookup that fills it in is
                      // shown — the field never displays one barangay while
                      // the form holds another.
                      key: ValueKey('reg-barangay-$_barangay'),
                      label: 'Barangay',
                      value: _barangay,
                      prefixIcon: Icons.location_on_outlined,
                      items: AppConstants.barangays,
                      itemLabel: (b) => b,
                      validator: (v) =>
                          v == null ? 'Select your barangay' : null,
                      onChanged: (v) => setState(() => _barangay = v),
                    ),
                    if (_applied != null)
                      _FieldNote(_barangayProvenance(
                          _barangay, _applied!.barangay)),
                    const SizedBox(height: 14),
                    _buildCooperativePicker(context),
                    if (_isFarmer) ...[
                      const SizedBox(height: 10),
                      _VerificationNotice(hasNumber: _hasRsbsa),
                      const SizedBox(height: 20),
                      _SectionLabel('Farm details (optional)'),
                      AppTextField(
                        key: const ValueKey('reg-farm-area'),
                        label: 'Total farm area (ha)',
                        controller: _farmArea,
                        prefixIcon: Icons.crop_landscape,
                        hint: 'e.g. 1.5',
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        inputFormatters: AppTextField.decimal,
                        helperText: _applied == null
                            ? 'Sets up your farm profile so you can declare '
                                'crops right away. You can add it later.'
                            : _provenance(
                                _farmArea.text,
                                _applied!.farmAreaHa == null
                                    ? null
                                    : _trimNum(_applied!.farmAreaHa!)),
                        onChanged: (_) => setState(() {}),
                        validator: (v) => (v ?? '').trim().isEmpty
                            ? null
                            : Validators.positiveNumber(v,
                                field: 'Farm area'),
                        textInputAction: TextInputAction.next,
                      ),
                      if (_farmAreaValue != null) ...[
                        const SizedBox(height: 14),
                        AppDropdown<String>(
                          key: ValueKey('reg-farm-barangay-$_farmBarangay'),
                          label: 'Farm location (barangay)',
                          value: _farmBarangay,
                          prefixIcon: Icons.agriculture_outlined,
                          items: AppConstants.barangays,
                          itemLabel: (b) => b,
                          validator: (v) => v == null
                              ? 'Select where your farm is'
                              : null,
                          onChanged: (v) =>
                              setState(() => _farmBarangay = v),
                        ),
                        if (_applied != null)
                          _FieldNote(_barangayProvenance(
                              _farmBarangay, _applied!.farmBarangay)),
                      ],
                    ],
                    const SizedBox(height: 20),
                    _SectionLabel('Password'),
                    AppTextField(
                      key: const ValueKey('reg-password'),
                      label: 'Password',
                      controller: _password,
                      prefixIcon: Icons.lock_outline,
                      obscureText: true,
                      validator: Validators.password,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 14),
                    AppTextField(
                      key: const ValueKey('reg-confirm-password'),
                      label: 'Confirm password',
                      controller: _confirmPassword,
                      prefixIcon: Icons.lock_reset_outlined,
                      obscureText: true,
                      validator: (v) =>
                          Validators.matches(v, _password.text),
                      textInputAction: TextInputAction.done,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      key: const ValueKey('reg-submit'),
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? const SizedBox(
                              height: 22,
                              width: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text('Create Account'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => context.pop(),
                      child: const Text('I already have an account'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The registry record shown for review *before* anything is copied into the
/// form. Missing fields are listed so the farmer knows what they must add.
class _RsbsaRecordCard extends StatelessWidget {
  const _RsbsaRecordCard({
    required this.record,
    required this.onUse,
    required this.onReject,
  });

  final RsbsaRecord record;
  final VoidCallback onUse;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String area(double? v) => v == null
        ? ''
        : '${v == v.roundToDouble() ? v.toStringAsFixed(0) : v} ha';

    final fields = <(String, String?)>[
      ('RSBSA number', record.rsbsaNumber),
      ('Name', record.fullName),
      ('Contact number', record.contactNumber),
      ('Barangay', record.barangay),
      ('Farm location', record.farmBarangay),
      ('Farm area', record.farmAreaHa == null ? null : area(record.farmAreaHa)),
    ];
    final missing = fields.where((f) => f.$2 == null).map((f) => f.$1);
    final synthetic = record.isSynthetic;
    final tone = synthetic ? AppColors.riskModerate : AppColors.success;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tone.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                  synthetic
                      ? Icons.science_outlined
                      : Icons.verified_outlined,
                  color: tone,
                  size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    synthetic
                        ? 'Synthetic test record found'
                        : 'Record found in the MAO RSBSA registry',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          if (synthetic) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${Rsbsa.syntheticLabel}. Fictional development data — '
                'not a government record.',
                style: theme.textTheme.labelSmall
                    ?.copyWith(fontWeight: FontWeight.w800, color: tone),
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text('Is this you? Review the details before using them.',
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 10),
          for (final (label, value) in fields)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 118,
                    child: Text(label,
                        style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ),
                  Expanded(
                    child: Text(
                      value ?? 'Not on file',
                      style: value == null
                          ? theme.textTheme.bodyMedium?.copyWith(
                              fontStyle: FontStyle.italic,
                              color: theme.colorScheme.onSurfaceVariant)
                          : theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'You will be asked to add: ${missing.join(', ').toLowerCase()}.',
              style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.riskModerate, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: onReject,
                child: const Text("This isn't me"),
              ),
              FilledButton.icon(
                onPressed: onUse,
                icon: const Icon(Icons.check),
                label: const Text('Use these details'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LookupMessage extends StatelessWidget {
  const _LookupMessage({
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
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(message, style: theme.textTheme.bodySmall),
                ?action,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Helper-text-style note for widgets (like dropdowns) without their own.
class _FieldNote extends StatelessWidget {
  const _FieldNote(this.text);
  final String? text;

  @override
  Widget build(BuildContext context) {
    if (text == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 12, top: 4),
      child: Text(text!,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

class _ReviewRow {
  const _ReviewRow(this.label, this.value, this.fromRecord,
      {this.fromRegistry = true});
  final String label;
  final String value;

  /// The registry's value for this field (null when it had none, or when the
  /// field is not part of the RSBSA record at all).
  final String? fromRecord;

  /// False for fields the RSBSA record never holds (login details,
  /// cooperative), which get no source tag.
  final bool fromRegistry;
}

class _ReviewLine extends StatelessWidget {
  const _ReviewLine({
    required this.row,
    required this.showSource,
    this.synthetic = false,
  });
  final _ReviewRow row;
  final bool showSource;

  /// The record used was synthetic test data: values taken from it are tagged
  /// TEST, never RSBSA.
  final bool synthetic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blank = row.value.trim().isEmpty || row.value == '—';
    final (String? tag, Color tagColor) = !showSource || !row.fromRegistry
        ? (null, AppColors.info)
        : row.fromRecord == null
            ? (blank ? null : 'Added', AppColors.info)
            : row.fromRecord!.trim() == row.value.trim()
                ? (synthetic
                    ? ('TEST', AppColors.riskModerate)
                    : ('RSBSA', AppColors.success))
                : ('Updated', AppColors.riskModerate);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(row.label,
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Text(row.value,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (tag != null)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: tagColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(tag,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: tagColor)),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          text.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      );
}

/// Sets the expectation that residency is confirmed by someone else — the
/// account is usable immediately, but carries an unverified badge until then.
/// Without an RSBSA number there is nothing to confirm, and it says so.
class _VerificationNotice extends StatelessWidget {
  const _VerificationNotice({required this.hasNumber});

  final bool hasNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.verified_user_outlined,
              size: 18, color: AppColors.info),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hasNumber
                  ? 'Your cooperative or barangay technician will confirm this '
                      'number against the municipal registry. You can use '
                      'AgriSense right away — your profile shows as verified '
                      'once confirmed.'
                  : 'Without an RSBSA number your account stays unverified, '
                      'but you can use AgriSense right away. You will get a '
                      'provisional reference (PROV- and six digits). It is not '
                      'an RSBSA number.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Segmented Farmer / Cooperative role selector.
class _RoleSelector extends StatelessWidget {
  const _RoleSelector({required this.value, required this.onChanged});
  final UserRole value;
  final ValueChanged<UserRole> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget tile(UserRole role, IconData icon, String subtitle) {
      final selected = value == role;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(role),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            decoration: BoxDecoration(
              color: selected
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              children: [
                Icon(icon,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant),
                const SizedBox(height: 8),
                Text(role.label,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(subtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('I am a…',
            style: theme.textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(
          children: [
            tile(UserRole.farmer, Icons.agriculture, 'Plan crops & track P&L'),
            const SizedBox(width: 12),
            tile(UserRole.cooperative, Icons.groups, 'Monitor member supply'),
          ],
        ),
      ],
    );
  }
}
