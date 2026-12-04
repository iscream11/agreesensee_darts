// SYNTHETIC TEST DATA — DEVELOPMENT / TESTING ONLY.
//
// Fictional RSBSA registry records used to exercise the registration lookup
// when no MAO registry is connected (offline demo mode). They are NOT MAO or
// government RSBSA records and describe no real person:
//
//   * every number uses the reserved `99-99-99` prefix (no PSGC region 99), so
//     none can collide with or be mistaken for a real RSBSA reference number;
//   * surnames are words for "example", "test", "sample", "proof" and "model":
//     Halimbawa, Pagsubok, Sampol, Prueba, Modelo;
//   * contact numbers are `0900 000 ….` placeholders. They were not checked
//     against any carrier's allocations — never dial or text them.
//
// The same records ship as SQL for a development Supabase project in
// supabase/dev/rsbsa_synthetic_test_data.sql (load) and
// supabase/dev/rsbsa_synthetic_test_data_remove.sql (remove). Change both
// files together: test/rsbsa_lookup_test.dart fails if they differ. See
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

  /// Start of the numbers that can be looked up and registered. The other
  /// records carry numbers that seeded demo accounts already hold
  /// (`99-99-99-002-…`), so looking them up reports a duplicate.
  static const registrablePrefix = '99-99-99-001-';

  /// The registrable numbers as an on-screen hint:
  /// `99-99-99-001-000001 to -000046`.
  static String get registrableRange {
    final numbers = [
      for (final r in records)
        if (r.rsbsaNumber.startsWith(registrablePrefix)) r.rsbsaNumber,
    ]..sort();
    return '${numbers.first} to -${numbers.last.split('-').last}';
  }

  /// Every synthetic record. The comments name the shape each one exercises.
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

    // 7–46. More of the same shapes, so there are enough farmers to register.
    // Rows without a comment lack only a name extension and, in about half of
    // them, a middle name.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000007',
      firstName: 'Gemma',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0007',
      barangay: 'Adgao',
      farmBarangay: 'Adgao',
      farmAreaHa: 0.5,
      isSynthetic: true,
    ),
    // 8. No contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000008',
      firstName: 'Herminia',
      middleName: 'Prueba',
      lastName: 'Pagsubok',
      barangay: 'Ago',
      farmBarangay: 'Ago',
      farmAreaHa: 0.75,
      isSynthetic: true,
    ),
    // 9. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000009',
      firstName: 'Isagani',
      lastName: 'Sampol',
      contactNumber: '0900 000 0009',
      barangay: 'Ambarihon',
      farmBarangay: 'Ambarihon',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000010',
      firstName: 'Josefina',
      middleName: 'Halimbawa',
      lastName: 'Prueba',
      contactNumber: '0900 000 0010',
      barangay: 'Ayubo',
      farmBarangay: 'Ayubo',
      farmAreaHa: 1.2,
      isSynthetic: true,
    ),
    // 11. Barangay not on the municipality's list; no farm barangay.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000011',
      firstName: 'Karen',
      lastName: 'Modelo',
      contactNumber: '0900 000 0011',
      barangay: 'Sitio Halimbawa',
      farmAreaHa: 1.5,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000012',
      firstName: 'Lorenzo',
      middleName: 'Sampol',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0012',
      barangay: 'Bagunanay',
      farmBarangay: 'Bagunanay',
      farmAreaHa: 0.6,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000013',
      firstName: 'Marites',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0013',
      barangay: 'Badiang',
      farmBarangay: 'Badiang',
      farmAreaHa: 1.8,
      isSynthetic: true,
    ),
    // 14. Name extension; no contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000014',
      firstName: 'Nestor',
      middleName: 'Modelo',
      lastName: 'Sampol',
      nameExtension: 'Sr.',
      barangay: 'Balicua',
      farmBarangay: 'Balicua',
      farmAreaHa: 0.9,
      isSynthetic: true,
    ),
    // 15. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000015',
      firstName: 'Ofelia',
      lastName: 'Prueba',
      contactNumber: '0900 000 0015',
      barangay: 'Bantayanan',
      farmBarangay: 'Bantayanan',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000016',
      firstName: 'Pablo',
      middleName: 'Pagsubok',
      lastName: 'Modelo',
      contactNumber: '0900 000 0016',
      barangay: 'Zone I (Poblacion)',
      farmBarangay: 'Zone I (Poblacion)',
      farmAreaHa: 1.1,
      isSynthetic: true,
    ),
    // 17. Parcel in another barangay.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000017',
      firstName: 'Rosalinda',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0017',
      barangay: 'Zone II (Poblacion)',
      farmBarangay: 'Talento',
      farmAreaHa: 1.35,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000018',
      firstName: 'Susana',
      middleName: 'Prueba',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0018',
      barangay: 'Zone III (Poblacion)',
      farmBarangay: 'Zone III (Poblacion)',
      farmAreaHa: 0.8,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000019',
      firstName: 'Tomas',
      lastName: 'Sampol',
      contactNumber: '0900 000 0019',
      barangay: 'Batga',
      farmBarangay: 'Batga',
      farmAreaHa: 1.6,
      isSynthetic: true,
    ),
    // 20. Name extension; no contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000020',
      firstName: 'Vicente',
      middleName: 'Halimbawa',
      lastName: 'Prueba',
      nameExtension: 'III',
      barangay: 'Bato',
      farmBarangay: 'Bato',
      farmAreaHa: 0.5,
      isSynthetic: true,
    ),
    // 21. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000021',
      firstName: 'Wilma',
      lastName: 'Modelo',
      contactNumber: '0900 000 0021',
      barangay: 'Bikil',
      farmBarangay: 'Bikil',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000022',
      firstName: 'Yolanda',
      middleName: 'Sampol',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0022',
      barangay: 'Boloc',
      farmBarangay: 'Boloc',
      farmAreaHa: 1.0,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000023',
      firstName: 'Zenaida',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0023',
      barangay: 'Bondoc',
      farmBarangay: 'Bondoc',
      farmAreaHa: 1.2,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000024',
      firstName: 'Alfredo',
      middleName: 'Modelo',
      lastName: 'Sampol',
      contactNumber: '0900 000 0024',
      barangay: 'Borong',
      farmBarangay: 'Borong',
      farmAreaHa: 1.5,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000025',
      firstName: 'Bernadette',
      lastName: 'Prueba',
      contactNumber: '0900 000 0025',
      barangay: 'Buenavista',
      farmBarangay: 'Buenavista',
      farmAreaHa: 0.6,
      isSynthetic: true,
    ),
    // 26. No contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000026',
      firstName: 'Cesar',
      middleName: 'Pagsubok',
      lastName: 'Modelo',
      barangay: 'Cadabdab',
      farmBarangay: 'Cadabdab',
      farmAreaHa: 1.8,
      isSynthetic: true,
    ),
    // 27. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000027',
      firstName: 'Dolores',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0027',
      barangay: 'Daga-ay',
      farmBarangay: 'Daga-ay',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000028',
      firstName: 'Eduardo',
      middleName: 'Prueba',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0028',
      barangay: 'Desposorio',
      farmBarangay: 'Desposorio',
      farmAreaHa: 2.0,
      isSynthetic: true,
    ),
    // 29. Barangay and farm barangay not on the municipality's list.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000029',
      firstName: 'Florencia',
      lastName: 'Sampol',
      contactNumber: '0900 000 0029',
      barangay: 'Purok Pagsubok',
      farmBarangay: 'Purok Pagsubok',
      farmAreaHa: 1.1,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000030',
      firstName: 'Gregorio',
      middleName: 'Halimbawa',
      lastName: 'Prueba',
      contactNumber: '0900 000 0030',
      barangay: 'Igdampog Norte',
      farmBarangay: 'Igdampog Norte',
      farmAreaHa: 1.35,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000031',
      firstName: 'Hernando',
      lastName: 'Modelo',
      contactNumber: '0900 000 0031',
      barangay: 'Igdampog Sur',
      farmBarangay: 'Igdampog Sur',
      farmAreaHa: 0.8,
      isSynthetic: true,
    ),
    // 32. No contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000032',
      firstName: 'Isidro',
      middleName: 'Sampol',
      lastName: 'Halimbawa',
      barangay: 'Igtuble',
      farmBarangay: 'Igtuble',
      farmAreaHa: 1.6,
      isSynthetic: true,
    ),
    // 33. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000033',
      firstName: 'Jaime',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0033',
      barangay: 'Ingay',
      farmBarangay: 'Ingay',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000034',
      firstName: 'Leonora',
      middleName: 'Modelo',
      lastName: 'Sampol',
      contactNumber: '0900 000 0034',
      barangay: 'Isauan',
      farmBarangay: 'Isauan',
      farmAreaHa: 0.75,
      isSynthetic: true,
    ),
    // 35. Parcel in another barangay.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000035',
      firstName: 'Melchor',
      lastName: 'Prueba',
      contactNumber: '0900 000 0035',
      barangay: 'Jolason',
      farmBarangay: 'Victoria',
      farmAreaHa: 1.0,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000036',
      firstName: 'Norma',
      middleName: 'Pagsubok',
      lastName: 'Modelo',
      contactNumber: '0900 000 0036',
      barangay: 'La-ag',
      farmBarangay: 'La-ag',
      farmAreaHa: 1.2,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000037',
      firstName: 'Oscar',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0037',
      barangay: 'Lanag Norte',
      farmBarangay: 'Lanag Norte',
      farmAreaHa: 1.5,
      isSynthetic: true,
    ),
    // 38. No contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000038',
      firstName: 'Perla',
      middleName: 'Prueba',
      lastName: 'Pagsubok',
      barangay: 'Lanag Sur',
      farmBarangay: 'Lanag Sur',
      farmAreaHa: 0.6,
      isSynthetic: true,
    ),
    // 39. Name extension; no farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000039',
      firstName: 'Ricardo',
      lastName: 'Sampol',
      nameExtension: 'Jr.',
      contactNumber: '0900 000 0039',
      barangay: 'Mayang',
      farmBarangay: 'Mayang',
      isSynthetic: true,
    ),
    // 40. No farm barangay — the residence must not be used in its place.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000040',
      firstName: 'Salvador',
      middleName: 'Halimbawa',
      lastName: 'Prueba',
      contactNumber: '0900 000 0040',
      barangay: 'Molina',
      farmAreaHa: 0.9,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000041',
      firstName: 'Teodora',
      lastName: 'Modelo',
      contactNumber: '0900 000 0041',
      barangay: 'Morcillas',
      farmBarangay: 'Morcillas',
      farmAreaHa: 2.0,
      isSynthetic: true,
    ),
    // 42. No residence — the farm barangay must not be used in its place.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000042',
      firstName: 'Virginia',
      middleName: 'Sampol',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0042',
      farmBarangay: 'Nagba',
      farmAreaHa: 1.1,
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000043',
      firstName: 'Amelia',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0043',
      barangay: 'Navillan',
      farmBarangay: 'Navillan',
      farmAreaHa: 1.35,
      isSynthetic: true,
    ),
    // 44. No contact number.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000044',
      firstName: 'Danilo',
      middleName: 'Modelo',
      lastName: 'Sampol',
      barangay: 'Pinamacalan',
      farmBarangay: 'Pinamacalan',
      farmAreaHa: 0.8,
      isSynthetic: true,
    ),
    // 45. No farm area.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000045',
      firstName: 'Estrella',
      lastName: 'Prueba',
      contactNumber: '0900 000 0045',
      barangay: 'San Jose',
      farmBarangay: 'San Jose',
      isSynthetic: true,
    ),
    RsbsaRecord(
      rsbsaNumber: '99-99-99-001-000046',
      firstName: 'Ignacio',
      middleName: 'Pagsubok',
      lastName: 'Modelo',
      contactNumber: '0900 000 0046',
      barangay: 'Sibucauan',
      farmBarangay: 'Sibucauan',
      farmAreaHa: 0.5,
      isSynthetic: true,
    ),

    // 47–49. Numbers that seeded demo accounts already hold (demo_seed.dart and
    // supabase/seed.sql), for testing duplicate prevention. Looking one up must
    // answer "already registered" and never show the row below.
    // 47. The number of Juan Dela Cruz (farmer@agrisense.ph), verified.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-002-000123',
      firstName: 'Luzviminda',
      lastName: 'Halimbawa',
      contactNumber: '0900 000 0047',
      barangay: 'Singon',
      farmBarangay: 'Singon',
      farmAreaHa: 1.25,
      isSynthetic: true,
    ),
    // 48. The number of seeded member 1, verified.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-002-200001',
      firstName: 'Milagros',
      lastName: 'Pagsubok',
      contactNumber: '0900 000 0048',
      barangay: 'Tabat',
      farmBarangay: 'Tabat',
      farmAreaHa: 0.7,
      isSynthetic: true,
    ),
    // 49. The number of seeded member 8, pending verification.
    RsbsaRecord(
      rsbsaNumber: '99-99-99-002-200008',
      firstName: 'Rolando',
      lastName: 'Sampol',
      contactNumber: '0900 000 0049',
      barangay: 'Tagpu-an',
      farmBarangay: 'Tagpu-an',
      farmAreaHa: 1.75,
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
