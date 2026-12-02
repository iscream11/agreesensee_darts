/// Helpers for the RSBSA (Registry System for Basic Sectors in Agriculture)
/// reference number.
///
/// An RSBSA reference number is a 15-digit code built from PSGC location codes
/// and a sequence: `RR-PP-MM-BBB-SSSSSS` — region (2), province (2),
/// city/municipality (2), barangay (3), and the farmer's sequence number (6).
/// Tubungan, Iloilo numbers therefore begin `06-30-79-`.
///
/// Farmers type the number with or without dashes and spaces, so every
/// comparison — the registry lookup, the duplicate check, the database unique
/// index — works on the digits only ([normalize]). What is stored and shown is
/// the canonical dashed form ([format]).
library;

import 'package:flutter/foundation.dart' show kReleaseMode;

class Rsbsa {
  const Rsbsa._();

  // ── Synthetic test numbers ────────────────────────────────────────────────
  //
  // Test data for the registration lookup uses region/province/municipality
  // code `99-99-99`. PSGC has no region 99 (regions run 01–19), so a number
  // with this prefix can never be issued to a real farmer and cannot be
  // mistaken for one. Every synthetic registry row and demo account uses it.

  /// Digits every synthetic test number starts with.
  static const syntheticPrefix = '999999';

  /// Dashed form of [syntheticPrefix], for display and documentation.
  static const syntheticPrefixDashed = '99-99-99';

  /// Label shown wherever a synthetic record appears.
  static const syntheticLabel = 'SYNTHETIC TEST DATA — not an MAO record';

  static const syntheticBlockedMessage =
      'This is a synthetic test RSBSA number (99-99-99-…). Test numbers are '
      'disabled in production builds.';

  /// True for a well-formed number in the reserved synthetic range.
  static bool isSyntheticTest(String? value) =>
      normalize(value).length == digitCount &&
      normalize(value).startsWith(syntheticPrefix);

  /// A stored number as it should be shown on screen: unchanged, except that
  /// a synthetic test number is marked so nobody reads it as MAO-issued.
  static String displayLabel(String number) =>
      isSyntheticTest(number) ? '$number (TEST)' : number;

  /// Synthetic numbers are accepted only in debug/profile builds. A release
  /// build refuses them at lookup and at account creation, so test data can
  /// never end up attached to a real account.
  static const bool syntheticAllowed = !kReleaseMode;

  /// Number of digits in a reference number.
  static const digitCount = 15;

  /// Digits only: `99-99-99-001-000123` → `999999001000123`.
  static String normalize(String? value) =>
      (value ?? '').replaceAll(RegExp(r'\D'), '');

  /// True when [value] contains exactly the 15 digits of a reference number,
  /// separated by nothing, dashes, or spaces (no letters or other symbols).
  static bool isValid(String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return false;
    if (!RegExp(r'^[0-9\-\s]+$').hasMatch(v)) return false;
    return normalize(v).length == digitCount;
  }

  /// The canonical dashed form, `RR-PP-MM-BBB-SSSSSS`.
  ///
  /// Returns [value] trimmed and unchanged if it is not a valid number, so a
  /// caller can never silently turn bad input into something that looks valid.
  static String format(String value) {
    if (!isValid(value)) return value.trim();
    final d = normalize(value);
    return '${d.substring(0, 2)}-${d.substring(2, 4)}-${d.substring(4, 6)}-'
        '${d.substring(6, 9)}-${d.substring(9)}';
  }

  /// Validation message for [value], or null when valid.
  static String? validate(String? value, {bool optional = false}) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return optional ? null : 'RSBSA number is required';
    if (!RegExp(r'^[0-9\-\s]+$').hasMatch(v)) {
      return 'Use digits only (dashes are optional)';
    }
    final digits = normalize(v).length;
    if (digits != digitCount) {
      return 'An RSBSA number has $digitCount digits — you entered $digits. '
          'Format: RR-PP-MM-BBB-SSSSSS';
    }
    return null;
  }
}
