// SYNTHETIC TEST DATA — DEVELOPMENT / TESTING ONLY.
//
// Fictional RSBSA registry records used to exercise the registration lookup
// when no MAO registry is connected (offline demo mode). They are NOT MAO or
// government RSBSA records and describe no real person:
//
//   * every number uses the reserved `99-99-99` prefix (no PSGC region 99), so
//     none can collide with or be mistaken for a real RSBSA reference number;
//   * surnames are Filipino words for "example"/"test"/"sample";
//   * contact numbers are `0900 000 ….` placeholders. They were not checked
//     against any carrier's allocations — never dial or text them.
//
// The same records ship as SQL for a development Supabase project in
// supabase/dev/rsbsa_synthetic_test_data.sql (load) and
// supabase/dev/rsbsa_synthetic_test_data_remove.sql (remove). See
// docs/RSBSA_INTEGRATION.md §7.
//
// Release builds never consult this list (see Rsbsa.syntheticAllowed).

import '../core/utils/rsbsa.dart';
import '../models/rsbsa_record.dart';

class SyntheticRsbsaRegistry {
  const SyntheticRsbsaRegistry._();

  /// Provenance label stored with every synthetic row (`source_batch`).
  static const sourceBatch = 'SYNTHETIC-TEST-DATA';

  /// A well-formed synthetic number deliberately absent from the registry,
  /// for testing the "not found" path.
  static const notFoundNumber = '99-99-99-001-000099';

  /// Each record exercises a different shape of registry row.
  static const List<RsbsaRecord> records = [
    // 1. Complete record — every field filled in.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000001',
      firstName: 'Ana',
      middleName: 'Santos',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0001',
      barangay: 'Igpaho',
      farmBarangay: 'Igpaho',
      farmAreaHa: 1.25,
      isSynthetic: true,
    ),
    // 2. No contact number on file — the form must ask for it.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000002',
      firstName: 'Benjie',
      lastName: 'Pagsubok',
      barangay: 'Male',
      farmBarangay: 'Male',
      farmAreaHa: 0.8,
      isSynthetic: true,
    ),
    // 3. No farm area on file.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000003',
      firstName: 'Carmela',
      middleName: 'Diaz',
      lastName: 'Sampol',
      contactNumber: '0900 000 0003',
      barangay: 'Bacan',
      farmBarangay: 'Bacan',
      isSynthetic: true,
    ),
    // 4. Name extension; farm parcel in a different barangay from residence;
    //    barangay written the way an export might ("Brgy. Zone I").
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000004',
      firstName: 'Dionisio',
      lastName: 'Halimbawa',
      nameExtension: 'Jr.',
      contactNumber: '0900 000 0004',
      barangay: 'Brgy. Zone I',
      farmBarangay: 'Adgao',
      farmAreaHa: 2.0,
      isSynthetic: true,
    ),
    // 5. Barangay that does not match the municipality's list — the form must
    //    leave it unselected and ask.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000005',
      firstName: 'Erlinda',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0005',
      barangay: 'Sitio Walang Ganito',
      farmAreaHa: 0.5,
      isSynthetic: true,
    ),
    // 6. Name only — everything else must be completed by hand.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000006',
      firstName: 'Fernando',
      lastName: 'Sampol',
      isSynthetic: true,
    ),
  ];

  /// Exact-number lookup, mirroring `public.lookup_rsbsa`: all 15 digits must
  /// match; anything else finds nothing.
  static RsbsaRecord? find(String rawNumber) {
    final digits = Rsbsa.normalize(rawNumber);
    if (digits.length != Rsbsa.digitCount) return null;
    for (final r in records) {
      if (Rsbsa.normalize(r.rsbsaNumber) == digits) return r;
    }
    return null;
  }
}
