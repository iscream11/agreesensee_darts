import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/utils/rsbsa.dart';
import 'package:agrisense/core/utils/validators.dart';
import 'package:agrisense/dev/synthetic_rsbsa_registry.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/models/rsbsa_record.dart';
import 'package:agrisense/repositories/auth_repository.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:agrisense/repositories/rsbsa_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Every number in this file is either in the reserved synthetic test range
// (99-99-99-…, no such PSGC region) or deliberately impossible (region 00).
// None can be a real farmer's RSBSA number.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RSBSA number format', () {
    test('accepts the 15-digit reference number with or without dashes', () {
      expect(Rsbsa.isValid('99-99-99-001-000123'), isTrue);
      expect(Rsbsa.isValid('999999001000123'), isTrue);
      expect(Rsbsa.isValid(' 99 99 99 001 000123 '), isTrue);
    });

    test('rejects wrong length, letters, and blanks', () {
      expect(Rsbsa.isValid('99-99-99-001-00012'), isFalse); // 14 digits
      expect(Rsbsa.isValid('99-99-99-001-0001234'), isFalse); // 16 digits
      expect(Rsbsa.isValid('99-99-99-OO1-000123'), isFalse); // letters
      expect(Rsbsa.isValid(''), isFalse);
      expect(Rsbsa.isValid(null), isFalse);
    });

    test('formats to the canonical dashed form and normalises to digits', () {
      expect(Rsbsa.format('999999001000123'), '99-99-99-001-000123');
      expect(Rsbsa.normalize('99-99-99-001-000123'), '999999001000123');
      // Invalid input is never dressed up as a valid-looking number.
      expect(Rsbsa.format('12345'), '12345');
    });

    test('validator explains the problem', () {
      expect(Validators.rsbsa(''), 'RSBSA number is required');
      expect(Validators.rsbsa('', optional: true), isNull);
      expect(Validators.rsbsa('99-99-99'), contains('15 digits'));
      expect(Validators.rsbsa('99/99/99'), contains('digits only'));
      expect(Validators.rsbsa('99-99-99-001-000123'), isNull);
    });
  });

  group('barangay matching from the MAO export', () {
    test('ignores case, prefixes and the Poblacion suffix', () {
      expect(RsbsaRepository.matchBarangay('ADGAO'), 'Adgao');
      expect(RsbsaRepository.matchBarangay('Brgy. Bacan'), 'Bacan');
      expect(RsbsaRepository.matchBarangay('Zone I'), 'Zone I (Poblacion)');
      expect(
          RsbsaRepository.matchBarangay('Brgy. Zone I'), 'Zone I (Poblacion)');
    });

    test('leaves unknown names for the farmer to pick', () {
      expect(RsbsaRepository.matchBarangay('Not A Barangay'), isNull);
      expect(RsbsaRepository.matchBarangay('Sitio Walang Ganito'), isNull);
      expect(RsbsaRepository.matchBarangay(null), isNull);
    });
  });

  group('synthetic test numbers', () {
    test('only the reserved 99-99-99 range is synthetic', () {
      expect(Rsbsa.isSyntheticTest('99-99-99-001-000001'), isTrue);
      expect(Rsbsa.isSyntheticTest('999999001000001'), isTrue);
      expect(Rsbsa.isSyntheticTest('00-00-00-000-000001'), isFalse);
      expect(Rsbsa.isSyntheticTest('99-99-99'), isFalse); // not a number
      expect(Rsbsa.isSyntheticTest(null), isFalse);
    });

    test('are allowed in debug/test builds only', () {
      // flutter test runs in debug mode; release builds compile this to
      // false and refuse synthetic numbers.
      expect(Rsbsa.syntheticAllowed, isTrue);
    });

    test('are marked wherever a stored number is shown', () {
      expect(Rsbsa.displayLabel('99-99-99-001-000001'),
          '99-99-99-001-000001 (TEST)');
      expect(Rsbsa.displayLabel('00-00-00-000-000001'), '00-00-00-000-000001');
    });

    test('every synthetic registry record is labelled and well formed', () {
      expect(SyntheticRsbsaRegistry.records, hasLength(6));
      final numbers = <String>{};
      for (final r in SyntheticRsbsaRegistry.records) {
        expect(r.isSynthetic, isTrue, reason: r.rsbsaNumber);
        expect(Rsbsa.isValid(r.rsbsaNumber), isTrue, reason: r.rsbsaNumber);
        expect(Rsbsa.isSyntheticTest(r.rsbsaNumber), isTrue,
            reason: r.rsbsaNumber);
        expect(numbers.add(Rsbsa.normalize(r.rsbsaNumber)), isTrue,
            reason: 'duplicate ${r.rsbsaNumber}');
      }
      expect(SyntheticRsbsaRegistry.find(SyntheticRsbsaRegistry.notFoundNumber),
          isNull);
    });

    test('a registry row is labelled synthetic by its number or its batch',
        () {
      final byNumber = RsbsaRecord.fromMap(const {
        'rsbsa_number': '99-99-99-001-000001',
        'first_name': 'Ana',
        'last_name': 'Halimbawa',
      });
      final byBatch = RsbsaRecord.fromMap(const {
        'rsbsa_number': '00-00-00-000-000001',
        'first_name': 'X',
        'last_name': 'Y',
        'source_batch': 'SYNTHETIC-TEST-DATA',
      });
      final real = RsbsaRecord.fromMap(const {
        'rsbsa_number': '00-00-00-000-000002',
        'first_name': 'X',
        'last_name': 'Y',
        'source_batch': 'MAO-RSBSA-2026-11',
      });
      expect(byNumber.isSynthetic, isTrue);
      expect(byBatch.isSynthetic, isTrue);
      expect(real.isSynthetic, isFalse);
    });

    test('no demo account carries a real-format RSBSA number', () async {
      SharedPreferences.setMockInitialValues({});
      final cache = LocalCache(await SharedPreferences.getInstance());
      await DemoSeed.ensureSeeded(cache);
      final numbers = cache
          .readList('profiles')
          .map((p) => p['rsbsa_number'] as String?)
          .whereType<String>()
          .toList();
      expect(numbers, isNotEmpty);
      for (final n in numbers) {
        expect(Rsbsa.isSyntheticTest(n), isTrue, reason: n);
      }
    });
  });

  group('lookup without a connected registry', () {
    test('reports the source as unavailable instead of inventing records',
        () async {
      final repo = RsbsaRepository(client: null);
      final result = await repo.lookup('00-00-00-000-000777');
      expect(result, isA<RsbsaSourceUnavailable>());
    });

    test('refuses to query with a malformed number', () {
      final repo = RsbsaRepository(client: null);
      expect(() => repo.lookup('123'), throwsArgumentError);
    });
  });

  group('synthetic lookup in offline demo mode', () {
    late LocalCache cache;
    late RsbsaRepository repo;
    late AuthRepository auth;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      cache = LocalCache(await SharedPreferences.getInstance());
      await DemoSeed.ensureSeeded(cache);
      repo = RsbsaRepository(client: null, cache: cache);
      auth = AuthRepository(client: null, cache: cache);
    });

    test('an exact synthetic number returns that one labelled record',
        () async {
      final result = await repo.lookup('999999001000001');
      expect(result, isA<RsbsaFound>());
      final r = (result as RsbsaFound).record;
      expect(r.isSynthetic, isTrue);
      expect(r.rsbsaNumber, '99-99-99-001-000001');
      expect(r.firstName, 'Ana');
      expect(r.middleName, 'Santos');
      expect(r.lastName, 'Halimbawa');
      expect(r.contactNumber, '0900 000 0001');
      expect(r.barangay, 'Igpaho');
      expect(r.farmBarangay, 'Igpaho');
      expect(r.farmAreaHa, 1.25);
    });

    test('missing fields stay missing', () async {
      final r = ((await repo.lookup('99-99-99-001-000006')) as RsbsaFound)
          .record;
      expect(r.firstName, 'Fernando');
      expect(r.contactNumber, isNull);
      expect(r.barangay, isNull);
      expect(r.farmBarangay, isNull);
      expect(r.farmAreaHa, isNull);
    });

    test('a number not in the test registry is not found', () async {
      final result = await repo.lookup(SyntheticRsbsaRegistry.notFoundNumber);
      expect(result, isA<RsbsaNotFound>());
    });

    test('a non-synthetic number is never answered from test data', () async {
      final result = await repo.lookup('00-00-00-000-000001');
      expect(result, isA<RsbsaSourceUnavailable>());
    });

    test('a synthetic number already used by an account is "already '
        'registered" and returns no personal details', () async {
      await auth.signUp(
        email: 'benjie@test.local',
        password: 'secret123',
        firstName: 'Benjie',
        lastName: 'Pagsubok',
        role: UserRole.farmer,
        barangay: 'Male',
        rsbsaNumber: '99-99-99-001-000002',
      );
      final result = await repo.lookup('99-99-99-001-000002');
      expect(result, isA<RsbsaAlreadyRegistered>());
    });
  });

  group('one account per RSBSA number', () {
    late AuthRepository auth;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      final cache = LocalCache(await SharedPreferences.getInstance());
      await DemoSeed.ensureSeeded(cache);
      auth = AuthRepository(client: null, cache: cache);
    });

    Future<Profile> register(String email, String rsbsa) => auth.signUp(
          email: email,
          password: 'secret123',
          firstName: 'Test',
          lastName: 'Farmer',
          role: UserRole.farmer,
          barangay: 'Adgao',
          rsbsaNumber: rsbsa,
        );

    test('blocks a number already on a seeded account, in any format',
        () async {
      // The demo seed's verified farmer (Juan) holds 99-99-99-002-000123.
      await expectLater(register('a@x.ph', '999999002000123'),
          throwsA(isA<AuthFailure>()));
    });

    test('stores the canonical form and blocks a second registration',
        () async {
      final p = await register('first@x.ph', '999999001000555');
      expect(p.rsbsaNumber, '99-99-99-001-000555');
      expect(p.verification, AccountVerification.pending);
      await expectLater(register('second@x.ph', '99-99-99-001-000555'),
          throwsA(isA<AuthFailure>()));
    });

    test('rejects a malformed number before saving anything', () async {
      await expectLater(
          register('bad@x.ph', '99-99-99'), throwsA(isA<AuthFailure>()));
    });
  });
}
