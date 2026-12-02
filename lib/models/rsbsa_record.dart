import '../core/utils/parsing.dart';
import '../core/utils/rsbsa.dart';

/// A farmer's entry in the MAO's RSBSA registry, as returned by the
/// `lookup_rsbsa` database function (migration 004).
///
/// Only the fields needed to pre-fill AgriSense registration are exposed —
/// never birth dates, IDs, household data, or anything else on the RSBSA
/// enrollment form. Any field may be missing from the MAO's export, so every
/// field except the number and the name is optional and the registration form
/// asks the farmer to complete what is absent.
class RsbsaRecord {
  const RsbsaRecord({
    required this.rsbsaNumber,
    required this.firstName,
    required this.lastName,
    this.middleName,
    this.nameExtension,
    this.contactNumber,
    this.barangay,
    this.farmBarangay,
    this.farmAreaHa,
    this.isSynthetic = false,
  });

  /// Canonical dashed reference number, `RR-PP-MM-BBB-SSSSSS`.
  final String rsbsaNumber;
  final String firstName;
  final String? middleName;
  final String lastName;

  /// Jr., Sr., III … kept separately as on the RSBSA form.
  final String? nameExtension;
  final String? contactNumber;

  /// Barangay of residence.
  final String? barangay;

  /// Barangay where the farm parcel is located (may differ from residence).
  final String? farmBarangay;

  /// Total declared farm area in hectares.
  final double? farmAreaHa;

  /// True for fictional development/test data (reserved 99-99-99 number
  /// range, or a row loaded with source_batch SYNTHETIC-TEST-DATA). The UI
  /// must label such a record as synthetic, never as an MAO record.
  final bool isSynthetic;

  factory RsbsaRecord.fromMap(Map<String, dynamic> map) => RsbsaRecord(
        rsbsaNumber: asString(map['rsbsa_number']),
        firstName: asString(map['first_name']),
        middleName: _blankToNull(map['middle_name']),
        lastName: asString(map['last_name']),
        nameExtension: _blankToNull(map['name_extension']),
        contactNumber: _blankToNull(map['contact_number']),
        barangay: _blankToNull(map['barangay']),
        farmBarangay: _blankToNull(map['farm_barangay']),
        farmAreaHa: asDoubleOrNull(map['farm_area_ha']),
        isSynthetic: Rsbsa.isSyntheticTest(asString(map['rsbsa_number'])) ||
            asStringOrNull(map['source_batch']) == 'SYNTHETIC-TEST-DATA',
      );

  /// Last name with the extension, as AgriSense stores a single last-name
  /// field: "Dela Cruz Jr.".
  String get lastNameWithExtension =>
      nameExtension == null ? lastName : '$lastName $nameExtension';

  String get fullName => [
        firstName,
        ?middleName,
        lastNameWithExtension,
      ].join(' ');

  static String? _blankToNull(Object? v) {
    final s = asStringOrNull(v)?.trim();
    return (s == null || s.isEmpty) ? null : s;
  }
}

/// Outcome of looking an RSBSA number up in the MAO registry.
sealed class RsbsaLookupResult {
  const RsbsaLookupResult();
}

/// Exactly one registry entry matches the number.
final class RsbsaFound extends RsbsaLookupResult {
  const RsbsaFound(this.record);
  final RsbsaRecord record;
}

/// The registry is reachable, but holds no entry for the number.
final class RsbsaNotFound extends RsbsaLookupResult {
  const RsbsaNotFound();
}

/// An AgriSense account is already registered under this number. No personal
/// details are returned in this case — the person asking may not be the farmer.
final class RsbsaAlreadyRegistered extends RsbsaLookupResult {
  const RsbsaAlreadyRegistered();
}

/// The registry cannot be consulted: not yet connected (migration or data
/// import not done), demo mode, or the network is down. Registration continues
/// manually; [reason] is shown to the user.
final class RsbsaSourceUnavailable extends RsbsaLookupResult {
  const RsbsaSourceUnavailable(this.reason);
  final String reason;
}
