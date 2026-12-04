import 'dart:io';

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/constants/app_constants.dart';
import 'package:agrisense/core/utils/provisional_reference.dart';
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

const _loadScript = 'supabase/dev/rsbsa_synthetic_test_data.sql';

/// The rows the SQL load script inserts, read from the file itself: column name
/// → value, null for SQL NULL, in file order.
List<Map<String, String?>> _sqlRegistryRows() {
  final insert = RegExp(
    r'insert into public\.rsbsa_registry\s*\(([^)]*)\)\s*values(.*?)on conflict',
    dotAll: true,
  ).firstMatch(File(_loadScript).readAsStringSync())!;
  final columns = insert.group(1)!.split(',').map((c) => c.trim()).toList();
  final body = insert.group(2)!;

  final rows = <Map<String, String?>>[];
  var row = <String?>[];
  var i = 0;
  while (i < body.length) {
    final c = body[i];
    if (body.startsWith('--', i)) {
      i = body.indexOf('\n', i);
    } else if (c == "'") {
      final text = StringBuffer();
      for (i++; body[i] != "'" || body.startsWith("''", i); i++) {
        if (body[i] == "'") i++; // '' is one quote
        text.write(body[i]);
      }
      row.add('$text');
      i++;
    } else if (c == '(') {
      row = [];
      i++;
    } else if (c == ')') {
      rows.add(Map.fromIterables(columns, row));
      i++;
    } else if (RegExp('[a-z0-9.]').hasMatch(c)) {
      final token = RegExp('[a-z0-9.]+').matchAsPrefix(body, i)!.group(0)!;
      row.add(token == 'null' ? null : token);
      i += token.length;
    } else {
      i++;
    }
  }
  return rows;
}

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
      expect(SyntheticRsbsaRegistry.records, hasLength(49));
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

    test('the six original records are unchanged', () {
      expect([
        for (final r in SyntheticRsbsaRegistry.records.take(6))
          [
            r.rsbsaNumber,
            r.fullName,
            r.contactNumber,
            r.barangay,
            r.farmBarangay,
            r.farmAreaHa,
          ]
      ], [
        ['99-99-99-001-000001', 'Ana Santos Halimbawa', '0900 000 0001', 'Igpaho', 'Igpaho', 1.25],
        ['99-99-99-001-000002', 'Benjie Pagsubok', null, 'Male', 'Male', 0.8],
        ['99-99-99-001-000003', 'Carmela Diaz Sampol', '0900 000 0003', 'Bacan', 'Bacan', null],
        ['99-99-99-001-000004', 'Dionisio Halimbawa Jr.', '0900 000 0004', 'Brgy. Zone I', 'Adgao', 2.0],
        ['99-99-99-001-000005', 'Erlinda Pagsubok', '0900 000 0005', 'Sitio Walang Ganito', null, 0.5],
        ['99-99-99-001-000006', 'Fernando Sampol', null, null, null, null],
      ]);
    });

    test('the added records are fictional and cover every shape', () {
      final added = SyntheticRsbsaRegistry.records
          .where((r) =>
              r.rsbsaNumber.startsWith(SyntheticRsbsaRegistry.registrablePrefix))
          .skip(6)
          .toList();
      expect([for (final r in added) r.rsbsaNumber], [
        for (var n = 7; n <= 46; n++)
          '99-99-99-001-${'$n'.padLeft(6, '0')}',
      ]);
      expect(SyntheticRsbsaRegistry.registrableRange,
          '99-99-99-001-000001 to -000046');

      const surnames = {'Halimbawa', 'Pagsubok', 'Sampol', 'Prueba', 'Modelo'};
      final names = <String>{};
      final contacts = <String>{};
      for (final r in SyntheticRsbsaRegistry.records.skip(6)) {
        final at = r.rsbsaNumber;
        expect(surnames, contains(r.lastName), reason: at);
        if (r.middleName != null) {
          expect(surnames, contains(r.middleName), reason: at);
        }
        expect(names.add('${r.firstName} ${r.lastName}'), isTrue, reason: at);
        if (r.contactNumber != null) {
          expect(r.contactNumber, matches(r'^0900 000 \d{4}$'), reason: at);
          expect(contacts.add(r.contactNumber!), isTrue, reason: at);
        }
        if (r.farmAreaHa != null) {
          expect(r.farmAreaHa, inInclusiveRange(0.5, 2.0), reason: at);
        }
      }

      bool unlisted(String? b) =>
          b != null && !AppConstants.barangays.contains(b);
      // 7 of 40 is about one in six.
      expect(added.where((r) => r.contactNumber == null), hasLength(7));
      expect(added.where((r) => r.farmAreaHa == null), hasLength(7));
      expect(added.where((r) => r.contactNumber == null && r.farmAreaHa == null),
          isEmpty);
      expect(added.where((r) => unlisted(r.barangay)), hasLength(2));
      expect(
          added.where((r) =>
              r.barangay != null &&
              r.farmBarangay != null &&
              r.farmBarangay != r.barangay),
          hasLength(2));
      // One usable barangay and not the other: a form that fills the gap with
      // the one it has would show up here and nowhere else.
      expect(
          added.where((r) => r.farmBarangay == null && !unlisted(r.barangay)),
          hasLength(1));
      expect(
          added.where((r) => r.barangay == null && !unlisted(r.farmBarangay)),
          hasLength(1));
      expect(added.where((r) => r.nameExtension != null), isNotEmpty);
    });

    test('the SQL load script holds exactly the rows of the Dart list', () {
      final fromSql = [
        for (final row in _sqlRegistryRows())
          {
            ...row,
            'farm_area_ha': row['farm_area_ha'] == null
                ? null
                : double.parse(row['farm_area_ha']!),
          }
      ];
      final fromDart = [
        for (final r in SyntheticRsbsaRegistry.records)
          {
            'rsbsa_number': r.rsbsaNumber,
            'first_name': r.firstName,
            'middle_name': r.middleName,
            'last_name': r.lastName,
            'name_extension': r.nameExtension,
            'contact_number': r.contactNumber,
            'barangay': r.barangay,
            'farm_barangay': r.farmBarangay,
            'farm_area_ha': r.farmAreaHa,
            'source_batch': SyntheticRsbsaRegistry.sourceBatch,
          }
      ];
      expect(fromSql, hasLength(fromDart.length));
      for (var i = 0; i < fromDart.length; i++) {
        expect(fromSql[i], fromDart[i], reason: 'row ${i + 1}');
      }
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

    test('every record is found by its number, however it is typed', () async {
      for (final record in SyntheticRsbsaRegistry.records) {
        final number = record.rsbsaNumber;
        if (!number.startsWith(SyntheticRsbsaRegistry.registrablePrefix)) {
          continue; // held by a seeded account; see the next group
        }
        for (final typed in [
          number,
          number.replaceAll('-', ' '),
          number.replaceAll('-', ''),
          ' ${number.substring(0, 12)} ${number.substring(13)} ',
        ]) {
          final result = await repo.lookup(typed);
          expect(result, isA<RsbsaFound>(), reason: '"$typed"');
          expect((result as RsbsaFound).record, same(record),
              reason: '"$typed"');
        }
      }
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
    late LocalCache cache;
    late AuthRepository auth;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      cache = LocalCache(await SharedPreferences.getInstance());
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

    test('three registry records carry the numbers of seeded accounts, and '
        'are reported as already registered', () async {
      final held = SyntheticRsbsaRegistry.records
          .where((r) =>
              !r.rsbsaNumber.startsWith(SyntheticRsbsaRegistry.registrablePrefix))
          .toList();
      expect(held, hasLength(3));
      final accounts = cache.readList('profiles').map(Profile.fromMap);
      final repo = RsbsaRepository(client: null, cache: cache);
      for (final r in held) {
        final holder =
            accounts.where((p) => p.rsbsaNumber == r.rsbsaNumber).toList();
        expect(holder, hasLength(1), reason: r.rsbsaNumber);
        // The record is not the account: showing it would show someone else.
        expect(holder.single.fullName, isNot(r.fullName));
        expect(await repo.lookup(r.rsbsaNumber), isA<RsbsaAlreadyRegistered>(),
            reason: r.rsbsaNumber);
        await expectLater(register('again@x.ph', r.rsbsaNumber),
            throwsA(isA<AuthFailure>()),
            reason: r.rsbsaNumber);
      }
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

  group('provisional reference', () {
    test('is PROV- and six digits, the rule the database enforces', () {
      expect(ProvisionalReference.format(1), 'PROV-000001');
      expect(ProvisionalReference.format(999999), 'PROV-999999');
      expect(() => ProvisionalReference.format(0), throwsRangeError);
      expect(() => ProvisionalReference.format(1000000), throwsRangeError);
      expect(ProvisionalReference.sequenceOf('PROV-000042'), 42);

      expect(ProvisionalReference.isValid('PROV-000042'), isTrue);
      for (final bad in [
        null,
        '',
        'PROV-42',
        'PROV-0000042',
        'prov-000042',
        ' PROV-000042',
        'PROV-000042\n',
        '99-99-99-001-000042',
      ]) {
        expect(ProvisionalReference.isValid(bad), isFalse, reason: '"$bad"');
        expect(ProvisionalReference.sequenceOf(bad), isNull, reason: '"$bad"');
      }

      for (final file in [
        'supabase/migrations/006_provisional_reference.sql',
        'supabase/schema.sql',
      ]) {
        expect(File(file).readAsStringSync(),
            contains(r"provisional_reference ~ '^PROV-[0-9]{6}$'"),
            reason: file);
      }
    });

    test('is never taken for an RSBSA number', () {
      const reference = 'PROV-000042';
      expect(Rsbsa.isValid(reference), isFalse);
      expect(Rsbsa.isSyntheticTest(reference), isFalse);
      expect(Rsbsa.validate(reference, optional: true), isNotNull);
      expect(SyntheticRsbsaRegistry.find(reference), isNull);
      expect(ProvisionalReference.describe(reference),
          'Provisional reference — not an RSBSA number: PROV-000042');
    });

    test('is dropped from a profile that has an RSBSA number', () {
      const farmer = Profile(
        id: 'f',
        firstName: 'Test',
        lastName: 'Farmer',
        role: UserRole.farmer,
        provisionalReference: 'PROV-000042',
      );
      expect(farmer.provisionalReference, 'PROV-000042');
      expect(Profile.fromMap(farmer.toMap()), farmer);
      expect(farmer.toMap()['provisional_reference'], 'PROV-000042');

      final enrolled = farmer.copyWith(rsbsaNumber: '99-99-99-001-000030');
      expect(enrolled.provisionalReference, isNull);
      expect(enrolled.toMap()['provisional_reference'], isNull);

      // A row that somehow holds both is read as what the number says; a blank
      // number is no number.
      Profile read(String? number) => Profile.fromMap({
            ...farmer.toMap(),
            'rsbsa_number': number,
          });
      expect(read('99-99-99-001-000030').provisionalReference, isNull);
      expect(read('  ').rsbsaNumber, isNull);
      expect(read('  ').provisionalReference, 'PROV-000042');
    });
  });

  group('registering without an RSBSA number', () {
    late LocalCache cache;
    late AuthRepository auth;
    late RsbsaRepository repo;

    setUp(() async {
      AppConfig.hydrateFromEnv(url: '', anonKey: '');
      SharedPreferences.setMockInitialValues({});
      cache = LocalCache(await SharedPreferences.getInstance());
      await DemoSeed.ensureSeeded(cache);
      auth = AuthRepository(client: null, cache: cache);
      repo = RsbsaRepository(client: null, cache: cache);
    });

    Iterable<Profile> stored() => cache.readList('profiles').map(Profile.fromMap);

    Future<Profile> signUp(String email,
            {String? rsbsa, UserRole role = UserRole.farmer}) =>
        auth.signUp(
          email: email,
          password: 'secret123',
          firstName: 'Test',
          lastName: 'Farmer',
          role: role,
          barangay: 'Adgao',
          rsbsaNumber: rsbsa,
        );

    Future<Profile> byTechnician(String email, {String? rsbsa}) =>
        auth.registerFarmerByTechnician(
          email: email,
          password: 'secret123',
          firstName: 'Test',
          lastName: 'Farmer',
          barangay: 'Adgao',
          recordedById: DemoSeed.technicianId,
          rsbsaNumber: rsbsa,
        );

    test('seeded farmers without a number have a reference; nobody else does',
        () {
      final farmers =
          stored().where((p) => p.role == UserRole.farmer).toList();
      final without = farmers.where((p) => p.rsbsaNumber == null).toList();
      expect([for (final p in without) p.provisionalReference],
          ['PROV-000001', 'PROV-000002', 'PROV-000003', 'PROV-000004']);
      expect(
          without.every((p) => p.verification == AccountVerification.unverified),
          isTrue);
      expect(
          stored()
              .where((p) => p.rsbsaNumber != null || p.role != UserRole.farmer)
              .where((p) => p.provisionalReference != null),
          isEmpty);
    });

    test('issues the next reference each time and leaves the account '
        'unverified', () async {
      final issued = <Profile>[
        await signUp('a@x.ph'),
        await byTechnician('b@x.ph'),
        await signUp('c@x.ph', rsbsa: '   '),
        await byTechnician('d@x.ph', rsbsa: ''),
      ];
      expect([for (final p in issued) p.provisionalReference],
          ['PROV-000005', 'PROV-000006', 'PROV-000007', 'PROV-000008']);
      for (final p in issued) {
        expect(p.rsbsaNumber, isNull);
        expect(p.verification, AccountVerification.unverified);
        expect(p.verifiedBy, isNull);
        final saved = stored().singleWhere((s) => s.email == p.email);
        expect(saved.provisionalReference, p.provisionalReference);
        expect(saved.verification, AccountVerification.unverified);
      }
      final all = stored()
          .map((p) => p.provisionalReference)
          .whereType<String>()
          .toList();
      expect(all.toSet(), hasLength(all.length), reason: 'never shared');
    });

    test('the RSBSA lookup does not find it', () async {
      final reference = (await signUp('a@x.ph')).provisionalReference!;
      expect(() => repo.lookup(reference), throwsArgumentError,
          reason: 'it is not an RSBSA number, so it is never searched for');
      // Nor do its digits, padded to the length of an RSBSA number.
      final digits = Rsbsa.normalize(reference).padLeft(Rsbsa.digitCount, '0');
      final asNumber = await repo.lookup(digits);
      expect(asNumber, isNot(isA<RsbsaFound>()));
      expect(asNumber, isNot(isA<RsbsaAlreadyRegistered>()));
    });

    test('a farmer with a number, and a cooperative account, get none',
        () async {
      final numbered = await signUp('a@x.ph', rsbsa: '99-99-99-001-000007');
      expect(numbered.provisionalReference, isNull);
      expect(numbered.verification, AccountVerification.pending);
      final byStaff =
          await byTechnician('b@x.ph', rsbsa: '99-99-99-001-000008');
      expect(byStaff.provisionalReference, isNull);
      final coop = await signUp('c@x.ph', role: UserRole.cooperative);
      expect(coop.provisionalReference, isNull);
      // None of them used one up.
      expect((await signUp('d@x.ph')).provisionalReference, 'PROV-000005');
    });

    test('recording an official number clears it, and it is not issued again',
        () async {
      final farmer = await signUp('a@x.ph');
      expect(farmer.provisionalReference, 'PROV-000005');
      await auth.updateProfile(
          farmer.copyWith(rsbsaNumber: '99-99-99-001-000030'));
      final saved = stored().singleWhere((p) => p.id == farmer.id);
      expect(saved.rsbsaNumber, '99-99-99-001-000030');
      expect(saved.provisionalReference, isNull);
      expect((await signUp('b@x.ph')).provisionalReference, 'PROV-000006');
    });

    test('a refused registration issues nothing', () async {
      await signUp('a@x.ph');
      await expectLater(signUp('a@x.ph'), throwsA(isA<AuthFailure>()));
      await expectLater(
          signUp('b@x.ph', rsbsa: 'PROV-000001'), throwsA(isA<AuthFailure>()),
          reason: 'a reference is not accepted as an RSBSA number');
      expect((await signUp('c@x.ph')).provisionalReference, 'PROV-000006');
    });
  });
}
