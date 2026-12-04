import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/cache/local_cache.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/rsbsa.dart';
import '../dev/synthetic_rsbsa_registry.dart';
import '../models/rsbsa_record.dart';

/// Read-only gateway to the MAO's RSBSA registry.
///
/// **Privacy model.** The registry table (`rsbsa_registry`, migration 004) has
/// row-level security on and no grants to the app's roles, so the anon key can
/// neither list nor filter it. The only way in is the `lookup_rsbsa`
/// SECURITY DEFINER function, which:
///   * matches on the full 15-digit number only — no partial, prefix, or name
///     search, so records cannot be enumerated by browsing;
///   * returns at most one row, with only the fields registration needs;
///   * returns no personal details at all when an AgriSense account already
///     exists for the number (only an "already registered" flag).
///
/// Nothing returned here is cached on the device.
///
/// **No fabricated data.** Before the MAO's data has been imported, this
/// reports [RsbsaSourceUnavailable] and registration continues manually. A
/// real-looking number is never answered from sample data.
///
/// **Synthetic test data.** In offline demo mode of a debug/profile build,
/// numbers in the reserved `99-99-99` range are answered from
/// [SyntheticRsbsaRegistry] so the lookup can be tested end to end; every such
/// record carries [RsbsaRecord.isSynthetic] and is labelled in the UI. Release
/// builds refuse synthetic numbers everywhere ([Rsbsa.syntheticAllowed]).
class RsbsaRepository {
  RsbsaRepository({required this.client, this.cache});

  final SupabaseClient? client;

  /// Demo-mode account store, used to report "already registered" for
  /// synthetic numbers exactly as `lookup_rsbsa` does in live mode.
  final LocalCache? cache;

  static const _rpc = 'lookup_rsbsa';
  static const _timeout = Duration(seconds: 12);

  Future<RsbsaLookupResult> lookup(String rawNumber) async {
    final error = Rsbsa.validate(rawNumber);
    if (error != null) throw ArgumentError(error);

    final synthetic = Rsbsa.isSyntheticTest(rawNumber);
    if (synthetic && !Rsbsa.syntheticAllowed) {
      return const RsbsaSourceUnavailable(Rsbsa.syntheticBlockedMessage);
    }

    final c = client;
    if (c == null) {
      if (synthetic) return _lookupSynthetic(rawNumber);
      return RsbsaSourceUnavailable(
        'The MAO RSBSA registry is not connected in offline demo mode. '
        'Please fill in the details below.'
        '${Rsbsa.syntheticAllowed ? ' (For testing, synthetic numbers '
            '${SyntheticRsbsaRegistry.registrableRange} can be looked up.)' : ''}',
      );
    }

    try {
      final data = await c
          .rpc(_rpc, params: {'p_rsbsa': Rsbsa.normalize(rawNumber)})
          .timeout(_timeout);
      final rows = data is List ? data : (data == null ? const [] : [data]);
      if (rows.isEmpty) return const RsbsaNotFound();

      final row = Map<String, dynamic>.from(rows.first as Map);
      if (row['already_registered'] == true) {
        return const RsbsaAlreadyRegistered();
      }
      final record = RsbsaRecord.fromMap(row);
      // Defence in depth: never show a record unless it is the number asked
      // for, even if the server function is ever changed to match loosely.
      if (Rsbsa.normalize(record.rsbsaNumber) != Rsbsa.normalize(rawNumber)) {
        return const RsbsaNotFound();
      }
      return RsbsaFound(record);
    } on PostgrestException catch (e) {
      if (e.code == 'PT429' || e.code == '429') {
        return const RsbsaSourceUnavailable(
          'Too many searches from this connection. Please wait a few minutes '
          'and try again, or continue by filling in your details below.',
        );
      }
      // PGRST202 / 42883: the lookup function does not exist yet, i.e. the
      // registry integration (migration 004 + MAO data import) is not done.
      if (e.code == 'PGRST202' || e.code == '42883' || e.code == '42P01') {
        return const RsbsaSourceUnavailable(
          'The MAO RSBSA registry is not connected to AgriSense yet. '
          'Please fill in your details below — your technician will verify '
          'your RSBSA number.',
        );
      }
      return RsbsaSourceUnavailable(
        'The RSBSA registry could not be searched right now (${e.message}). '
        'You can continue by filling in your details below.',
      );
    } on TimeoutException {
      return const RsbsaSourceUnavailable(
        'The RSBSA registry took too long to respond. Check your connection '
        'and try again, or continue by filling in your details below.',
      );
    } on Object {
      return const RsbsaSourceUnavailable(
        'Could not reach the RSBSA registry. Check your connection and try '
        'again, or continue by filling in your details below.',
      );
    }
  }

  /// Test numbers that start with the digits typed so far and that no account
  /// uses yet, for the drop-down under the search field.
  ///
  /// Offline demo mode only. The MAO registry is never listed: it answers for
  /// one complete number at a time, so nobody can browse other farmers' numbers.
  List<String> suggestions(String typed) {
    if (client != null || !Rsbsa.syntheticAllowed) return const [];
    final digits = Rsbsa.normalize(typed);
    if (digits.isEmpty || digits.length >= Rsbsa.digitCount) return const [];
    final taken = {
      for (final p in cache?.readList('profiles') ?? const [])
        Rsbsa.normalize(p['rsbsa_number'] as String?),
    };
    return [
      for (final r in SyntheticRsbsaRegistry.records)
        if (Rsbsa.normalize(r.rsbsaNumber).startsWith(digits) &&
            !taken.contains(Rsbsa.normalize(r.rsbsaNumber)))
          r.rsbsaNumber,
    ];
  }

  /// Demo-mode lookup against the synthetic test registry, applying the same
  /// rules as `lookup_rsbsa`: exact match only, and no personal details when
  /// an account already holds the number.
  RsbsaLookupResult _lookupSynthetic(String rawNumber) {
    final digits = Rsbsa.normalize(rawNumber);
    final taken = (cache?.readList('profiles') ?? const [])
        .any((p) => Rsbsa.normalize(p['rsbsa_number'] as String?) == digits);
    if (taken) return const RsbsaAlreadyRegistered();
    final record = SyntheticRsbsaRegistry.find(rawNumber);
    return record == null ? const RsbsaNotFound() : RsbsaFound(record);
  }

  /// Maps a barangay name as written in the MAO export onto the app's
  /// barangay list (case-insensitive; "Zone I" matches "Zone I (Poblacion)").
  /// Null when it cannot be matched, so the farmer is asked to pick it.
  static String? matchBarangay(String? raw) {
    final want = _key(raw);
    if (want.isEmpty) return null;
    for (final b in AppConstants.barangays) {
      if (_key(b) == want) return b;
    }
    for (final b in AppConstants.barangays) {
      final short = _key(b.split(' (').first);
      if (short == want) return b;
    }
    return null;
  }

  static String _key(String? s) => (s ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'^(brgy\.?|barangay)\s+'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');
}
