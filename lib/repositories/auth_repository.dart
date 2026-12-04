import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/cache/local_cache.dart';
import '../core/utils/parsing.dart';
import '../core/utils/provisional_reference.dart';
import '../core/utils/rsbsa.dart';
import '../models/enums.dart';
import '../models/profile.dart';

/// Authentication + current-profile gateway.
///
/// Custom auth: credentials are a plain-text email/password column in the
/// `profiles` table. Supabase Auth (JWT sessions) is NOT used. All
/// communication with Supabase uses the anon key against RLS-disabled tables.
///
/// Session persistence (both demo and live): the signed-in profile id is
/// stored in SharedPreferences under [_sessionKey] so the session survives
/// hot-restarts and cold boots without a network call.
class AuthRepository {
  AuthRepository({
    required this.client,
    required this.cache,
  });

  final SupabaseClient? client;
  final LocalCache cache;

  static const _sessionKey = 'session_profile_id';
  static const _profilesKey = 'profiles';

  /// Demo mode's counter for provisional references (see
  /// [_nextDemoReference]).
  static const _referenceCounterKey = 'provisional_reference_counter';

  bool get isDemo => client == null;

  /// The currently signed-in user id, resolved from the local session store.
  String? get currentUserId =>
      cache.readObject(_sessionKey)?['id'] as String?;

  /// Emits the current auth state. Used only for initial bootstrap; the router
  /// watches the Riverpod [AuthController] state directly.
  Stream<bool> authStateChanges() => Stream.value(currentUserId != null);

  /// Resolve the profile row for the active session.
  Future<Profile?> currentProfile() async {
    final id = currentUserId;
    if (id == null) return null;

    if (isDemo) {
      final map = _localProfiles().firstWhere(
        (p) => p['id'] == id,
        orElse: () => <String, dynamic>{},
      );
      return map.isEmpty ? null : Profile.fromMap(map);
    }

    try {
      final data = await client!
          .from('profiles')
          .select(_publicColumns)
          .eq('id', id)
          .maybeSingle();
      return data == null ? null : Profile.fromMap(Map<String, dynamic>.from(data));
    } on Object {
      // Network failure — try the local mirror.
      final map = _localProfiles().firstWhere(
        (p) => p['id'] == id,
        orElse: () => <String, dynamic>{},
      );
      return map.isEmpty ? null : Profile.fromMap(map);
    }
  }

  /// Sign in with email + plain-text password.
  ///
  /// Live mode: queries `profiles WHERE lower(email)=? AND password=?`.
  /// Demo mode: matches against the local seeded profile list (any password
  /// is accepted so the demo can be explored without remembering credentials).
  Future<Profile> signIn({
    required String email,
    required String password,
  }) async {
    if (isDemo) {
      final match = _localProfiles().firstWhere(
        (p) => (p['email'] as String?)?.toLowerCase() == email.toLowerCase(),
        orElse: () => throw const AuthFailure(
            'No demo account for that email. Try farmer@agrisense.ph or coop@agrisense.ph.'),
      );
      await cache.writeObject(_sessionKey, {'id': match['id']});
      return Profile.fromMap(match);
    }

    final data = await _explainMissingColumn(() => client!
        .from('profiles')
        .select(_publicColumns)
        .eq('email', email.trim().toLowerCase())
        .eq('password', password)
        .maybeSingle());

    if (data == null) {
      throw const AuthFailure('Invalid email or password.');
    }

    final profile = Profile.fromMap(Map<String, dynamic>.from(data));
    await cache.writeObject(_sessionKey, {'id': profile.id});
    // Mirror locally for offline resilience — without the password column.
    await _mirrorProfiles([profile]);
    return profile;
  }

  /// Register a new account + profile row.
  ///
  /// Farmers register with an RSBSA number and barangay and land in
  /// [AccountVerification.pending] — residency is confirmed against the MAO
  /// roster by a cooperative officer or technician, not asserted by the person
  /// signing up. Accounts without an RSBSA number stay `unverified`, and a
  /// farmer's gets a provisional reference ([Profile.provisionalReference]):
  /// from the database in live mode, from this device's counter in demo mode.
  Future<Profile> signUp({
    required String email,
    required String password,
    required String firstName,
    required String lastName,
    required UserRole role,
    String? middleName,
    String? username,
    String? contactNumber,
    String? barangay,
    String? cooperativeId,
    String? rsbsaNumber,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    final handle = username?.trim().toLowerCase();
    rsbsaNumber = _canonicalRsbsa(rsbsaNumber);
    final verification = rsbsaNumber == null
        ? AccountVerification.unverified
        : AccountVerification.pending;

    await _assertRsbsaNotRegistered(rsbsaNumber);

    if (isDemo) {
      final profiles = _localProfiles();
      if (profiles.any((p) =>
          (p['email'] as String?)?.toLowerCase() == normalizedEmail)) {
        throw const AuthFailure('An account with that email already exists.');
      }
      if (handle != null &&
          profiles.any(
              (p) => (p['username'] as String?)?.toLowerCase() == handle)) {
        throw const AuthFailure('That username is already taken.');
      }
      final reference = role == UserRole.farmer && rsbsaNumber == null
          ? _nextDemoReference(profiles)
          : null;
      final id = 'demo-${DateTime.now().millisecondsSinceEpoch}';
      final profile = Profile(
        id: id,
        firstName: firstName,
        lastName: lastName,
        middleName: middleName,
        username: handle,
        role: role,
        email: normalizedEmail,
        contactNumber: contactNumber,
        barangay: barangay,
        cooperativeId: cooperativeId,
        rsbsaNumber: rsbsaNumber,
        provisionalReference: reference,
        verification: verification,
        createdAt: DateTime.now(),
      );
      profiles.add(profile.toMap());
      await cache.writeList(_profilesKey, profiles);
      await _recordDemoReference(reference);
      await cache.writeObject(_sessionKey, {'id': id});
      return profile;
    }

    // Check uniqueness before inserting.
    final existing = await client!
        .from('profiles')
        .select('id')
        .eq('email', normalizedEmail)
        .maybeSingle();
    if (existing != null) {
      throw const AuthFailure('An account with that email already exists.');
    }
    if (handle != null) {
      final taken = await client!
          .from('profiles')
          .select('id')
          .eq('username', handle)
          .maybeSingle();
      if (taken != null) {
        throw const AuthFailure('That username is already taken.');
      }
    }

    // Insert; let the DB generate the UUID via DEFAULT gen_random_uuid().
    final inserted = await _insertProfile({
      'email': normalizedEmail,
      'password': password,
      'first_name': firstName,
      'last_name': lastName,
      'middle_name': middleName,
      'username': handle,
      'role': role.wire,
      'contact_number': contactNumber,
      'barangay': barangay,
      'cooperative_id': cooperativeId,
      'rsbsa_number': rsbsaNumber,
      'verification': verification.wire,
      'created_at': DateTime.now().toIso8601String(),
    });

    final profile = Profile.fromMap(Map<String, dynamic>.from(inserted));
    await cache.writeObject(_sessionKey, {'id': profile.id});
    return profile;
  }

  Future<void> signOut() async {
    await cache.remove(_sessionKey);
  }

  Future<Profile> updateProfile(Profile profile) async {
    if (!isDemo) {
      // UPDATE, not upsert: an upsert of a profile that is not on the server
      // would insert a passwordless account. The password column is never
      // sent (it is not part of Profile.toMap). Nor is the provisional
      // reference: the database issues it, and clears it when an RSBSA number
      // is recorded (migration 006).
      final row = profile.toMap()
        ..remove('id')
        ..remove('created_at')
        ..remove('provisional_reference');
      final updated = await _explainMissingColumn(() => client!
          .from('profiles')
          .update(row)
          .eq('id', profile.id)
          .select(_publicColumns));
      if ((updated as List).isEmpty) {
        throw AuthFailure('Account ${profile.id} no longer exists.');
      }
    }
    await _mirrorProfiles([profile]);
    return profile;
  }

  /// Sets a farmer's residency verification and records who decided it and
  /// when. Moving back to pending/unverified clears the verifier.
  Future<Profile> setVerification({
    required Profile farmer,
    required AccountVerification status,
    required String decidedById,
  }) {
    final decided = status == AccountVerification.verified ||
        status == AccountVerification.rejected;
    final updated = Profile(
      id: farmer.id,
      firstName: farmer.firstName,
      lastName: farmer.lastName,
      middleName: farmer.middleName,
      username: farmer.username,
      role: farmer.role,
      email: farmer.email,
      contactNumber: farmer.contactNumber,
      barangay: farmer.barangay,
      cooperativeId: farmer.cooperativeId,
      avatarUrl: farmer.avatarUrl,
      rsbsaNumber: farmer.rsbsaNumber,
      provisionalReference: farmer.provisionalReference,
      verification: status,
      verifiedBy: decided ? decidedById : null,
      verifiedAt: decided ? DateTime.now() : null,
      defaultBagsakanId: farmer.defaultBagsakanId,
      createdAt: farmer.createdAt,
    );
    return updateProfile(updated);
  }

  /// Every column of `profiles` except the plain-text password, which no
  /// roster or registry screen has any business downloading.
  static const _publicColumns =
      'id, email, first_name, middle_name, last_name, username, '
      'role, contact_number, barangay, cooperative_id, avatar_url, '
      'rsbsa_number, provisional_reference, verification, verified_by, '
      'verified_at, default_bagsakan_id, created_at';

  /// Fetch all farmer accounts for the Technician / MAO roster.
  Future<List<Profile>> fetchFarmers() =>
      _fetchByRoles(const [UserRole.farmer]);

  /// Technician, MAO, and BAW accounts — used to show *who* recorded or
  /// verified a record instead of a bare account id.
  Future<List<Profile>> fetchStaff() => _fetchByRoles(
      const [UserRole.technician, UserRole.mao, UserRole.baw]);

  Future<List<Profile>> _fetchByRoles(List<UserRole> roles) async {
    List<Profile> local() => _localProfiles()
        .map(Profile.fromMap)
        .where((p) => roles.contains(p.role))
        .toList()
      ..sort((a, b) => a.formalName.compareTo(b.formalName));

    if (isDemo) return local();
    try {
      final data = await _explainMissingColumn(() => client!
          .from('profiles')
          .select(_publicColumns)
          .inFilter('role', roles.map((r) => r.wire).toList())
          .order('last_name', ascending: true));
      final list = (data as List)
          .map((e) => Profile.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
      // Rows of these roles that the server no longer has are dropped from
      // the mirror, so offline counts match the last successful sync.
      final ids = {for (final p in list) p.id};
      final mirror = _localProfiles()
        ..removeWhere((p) =>
            roles.contains(UserRole.fromWire(p['role'] as String?)) &&
            !ids.contains(p['id']));
      await cache.writeList(_profilesKey, mirror);
      await _mirrorProfiles(list);
      return list;
    } on PostgrestException {
      rethrow;
    } on AuthFailure {
      rethrow;
    } on Object {
      return local();
    }
  }

  Future<void> _mirrorProfiles(List<Profile> profiles) async {
    final local = _localProfiles();
    for (final p in profiles) {
      final idx = local.indexWhere((m) => m['id'] == p.id);
      if (idx >= 0) {
        local[idx] = p.toMap();
      } else {
        local.add(p.toMap());
      }
    }
    await cache.writeList(_profilesKey, local);
  }

  /// Register a farmer account on behalf of a farmer during a Technician / MAO
  /// field interview, without switching the active session away from the
  /// signed-in technician. As in [signUp], a farmer with no RSBSA number gets
  /// a provisional reference and stays unverified.
  Future<Profile> registerFarmerByTechnician({
    required String email,
    required String password,
    required String firstName,
    required String lastName,
    required String barangay,
    required String recordedById,
    String? middleName,
    String? username,
    String? contactNumber,
    String? cooperativeId,
    String? rsbsaNumber,
    bool rsbsaConfirmed = false,
    String? defaultBagsakanId,
  }) async {
    final normalizedEmail = email.trim().toLowerCase();
    final handle = (username ?? '').trim().isEmpty
        ? null
        : username!.trim().toLowerCase();
    final now = DateTime.now();
    rsbsaNumber = _canonicalRsbsa(rsbsaNumber);
    await _assertRsbsaNotRegistered(rsbsaNumber);
    final verification = verificationForInterview(
        rsbsaNumber: rsbsaNumber, rsbsaConfirmed: rsbsaConfirmed);
    final isVerified = verification == AccountVerification.verified;

    if (isDemo) {
      final profiles = _localProfiles();
      if (profiles.any((p) =>
          (p['email'] as String?)?.toLowerCase() == normalizedEmail)) {
        throw const AuthFailure('An account with that email already exists.');
      }
      if (handle != null &&
          profiles.any(
              (p) => (p['username'] as String?)?.toLowerCase() == handle)) {
        throw const AuthFailure('That username is already taken.');
      }
      final reference =
          rsbsaNumber == null ? _nextDemoReference(profiles) : null;
      final id = 'farmer-${now.millisecondsSinceEpoch}';
      final profile = Profile(
        id: id,
        firstName: firstName.trim(),
        lastName: lastName.trim(),
        middleName:
            (middleName ?? '').trim().isEmpty ? null : middleName!.trim(),
        username: handle,
        role: UserRole.farmer,
        email: normalizedEmail,
        contactNumber:
            (contactNumber ?? '').trim().isEmpty ? null : contactNumber!.trim(),
        barangay: barangay,
        cooperativeId: cooperativeId,
        rsbsaNumber: rsbsaNumber,
        provisionalReference: reference,
        verification: verification,
        verifiedBy: isVerified ? recordedById : null,
        verifiedAt: isVerified ? now : null,
        defaultBagsakanId: defaultBagsakanId,
        createdAt: now,
      );
      profiles.add(profile.toMap());
      await cache.writeList(_profilesKey, profiles);
      await _recordDemoReference(reference);
      return profile;
    }

    final existing = await client!
        .from('profiles')
        .select('id')
        .eq('email', normalizedEmail)
        .maybeSingle();
    if (existing != null) {
      throw const AuthFailure('An account with that email already exists.');
    }
    if (handle != null) {
      final taken = await client!
          .from('profiles')
          .select('id')
          .eq('username', handle)
          .maybeSingle();
      if (taken != null) {
        throw const AuthFailure('That username is already taken.');
      }
    }

    final payload = <String, dynamic>{
      'email': normalizedEmail,
      'password': password,
      'first_name': firstName.trim(),
      'last_name': lastName.trim(),
      'middle_name':
          (middleName ?? '').trim().isEmpty ? null : middleName!.trim(),
      'username': handle,
      'role': UserRole.farmer.wire,
      'contact_number':
          (contactNumber ?? '').trim().isEmpty ? null : contactNumber!.trim(),
      'barangay': barangay,
      'cooperative_id': cooperativeId,
      'rsbsa_number': rsbsaNumber,
      'verification': verification.wire,
      'verified_by': isVerified ? recordedById : null,
      'verified_at': isVerified ? now.toIso8601String() : null,
      'default_bagsakan_id': ?defaultBagsakanId,
      'created_at': now.toIso8601String(),
    };

    final inserted = await _insertProfile(payload);
    final profile = Profile.fromMap(Map<String, dynamic>.from(inserted));
    await _mirrorProfiles([profile]);
    return profile;
  }

  /// Verification for an account a technician registers in person:
  /// * RSBSA number confirmed (registry match or the farmer's RSBSA ID was
  ///   checked) → verified, by that technician;
  /// * RSBSA number given but not confirmed → pending, for later checking;
  /// * no RSBSA number → unverified: there is nothing to verify against.
  static AccountVerification verificationForInterview({
    required String? rsbsaNumber,
    required bool rsbsaConfirmed,
  }) {
    if (rsbsaNumber == null) return AccountVerification.unverified;
    return rsbsaConfirmed
        ? AccountVerification.verified
        : AccountVerification.pending;
  }

  List<Map<String, dynamic>> _localProfiles() => cache.readList(_profilesKey);

  /// Demo mode's stand-in for `public.provisional_reference_seq`.
  ///
  /// One past the last reference issued on this device, whichever is higher:
  /// the saved counter, or the references in [profiles] (the seeded accounts).
  /// The counter is what keeps a reference from being issued a second time
  /// after the farmer who had it is given an official RSBSA number.
  String _nextDemoReference(List<Map<String, dynamic>> profiles) {
    var last = asInt(cache.readObject(_referenceCounterKey)?['last']);
    for (final p in profiles) {
      final n = ProvisionalReference.sequenceOf(
          p['provisional_reference'] as String?);
      if (n != null && n > last) last = n;
    }
    return ProvisionalReference.format(last + 1);
  }

  /// Saves [reference] as the last one issued. Called after the account is
  /// stored; null (no reference was issued) changes nothing.
  Future<void> _recordDemoReference(String? reference) async {
    final n = ProvisionalReference.sequenceOf(reference);
    if (n != null) await cache.writeObject(_referenceCounterKey, {'last': n});
  }

  static const _rsbsaTakenMessage =
      'An AgriSense account is already registered with this RSBSA number. '
      'Sign in to that account instead. If you did not create it, contact '
      'your barangay technician or the Municipal Agriculture Office.';

  /// Validates and canonicalises an optional RSBSA number (null when blank).
  /// Throws [AuthFailure] for a malformed number so nothing invalid is stored.
  String? _canonicalRsbsa(String? raw) {
    if ((raw ?? '').trim().isEmpty) return null;
    final error = Rsbsa.validate(raw);
    if (error != null) throw AuthFailure(error);
    if (!Rsbsa.syntheticAllowed && Rsbsa.isSyntheticTest(raw)) {
      throw const AuthFailure(Rsbsa.syntheticBlockedMessage);
    }
    return Rsbsa.format(raw!);
  }

  /// One account per RSBSA number. Compared on digits only, so
  /// `999999001000123` and `99-99-99-001-000123` are the same farmer.
  ///
  /// The database enforces the same rule with a unique index (migration 004);
  /// this check exists to give a clear message before the insert is attempted.
  Future<void> _assertRsbsaNotRegistered(String? canonical) async {
    if (canonical == null) return;
    final digits = Rsbsa.normalize(canonical);

    if (isDemo) {
      final taken = _localProfiles().any(
          (p) => Rsbsa.normalize(p['rsbsa_number'] as String?) == digits);
      if (taken) throw const AuthFailure(_rsbsaTakenMessage);
      return;
    }

    // Older rows may hold the number undashed; match both stored forms.
    final existing = await client!
        .from('profiles')
        .select('id')
        .or('rsbsa_number.eq.$canonical,rsbsa_number.eq.$digits')
        .limit(1);
    if ((existing as List).isNotEmpty) {
      throw const AuthFailure(_rsbsaTakenMessage);
    }
  }

  /// Inserts a profile row, translating unique-index violations (two people
  /// registering the same email / username / RSBSA number at the same moment)
  /// into a readable [AuthFailure].
  ///
  /// For a farmer with no RSBSA number the database issues the provisional
  /// reference (migration 006); it is read back from the inserted row.
  Future<Map<String, dynamic>> _insertProfile(Map<String, dynamic> row) async {
    try {
      return await _explainMissingColumn(() => client!
          .from('profiles')
          .insert(row)
          .select(_publicColumns)
          .single());
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        final detail = '${e.message} ${e.details ?? ''}'.toLowerCase();
        if (detail.contains('rsbsa')) {
          throw const AuthFailure(_rsbsaTakenMessage);
        }
        if (detail.contains('provisional_reference')) {
          throw const AuthFailure('A provisional reference could not be '
              'issued. Nothing was saved — please try again.');
        }
        if (detail.contains('username')) {
          throw const AuthFailure('That username is already taken.');
        }
        throw const AuthFailure('An account with that email already exists.');
      }
      rethrow;
    }
  }

  /// Runs a `profiles` query. If the database does not have a column this
  /// version reads, says which migration is missing instead of showing the raw
  /// database error.
  Future<T> _explainMissingColumn<T>(Future<T> Function() query) async {
    try {
      return await query();
    } on PostgrestException catch (e) {
      if (e.code != '42703') rethrow; // 42703: undefined_column
      throw AuthFailure('The database is missing an update this version of '
          'AgriSense needs (${e.message}). Run the scripts in '
          'supabase/migrations that have not been applied yet, up to '
          '006_provisional_reference.sql, then try again.');
    }
  }
}

/// A user-facing authentication error.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}
