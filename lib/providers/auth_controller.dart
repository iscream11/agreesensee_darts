import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/id_gen.dart';
import '../models/enums.dart';
import '../models/farm.dart';
import '../models/profile.dart';
import '../repositories/auth_repository.dart';
import 'core_providers.dart';

/// Authentication session state exposed to the router and UI.
class AuthState {
  const AuthState({this.profile, this.isLoading = false});

  final Profile? profile;
  final bool isLoading;

  bool get isAuthenticated => profile != null;
  UserRole? get role => profile?.role;

  AuthState copyWith({Profile? profile, bool? isLoading, bool clearProfile = false}) =>
      AuthState(
        profile: clearProfile ? null : (profile ?? this.profile),
        isLoading: isLoading ?? this.isLoading,
      );
}

/// Owns the authentication lifecycle: bootstraps the existing session, performs
/// sign-in / sign-up / sign-out, and notifies the router (via `redirect`) so the
/// user lands on the correct portal for their role.
class AuthController extends Notifier<AuthState> {
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  AuthState build() {
    // Resolve any persisted session on startup.
    _restore();
    return const AuthState(isLoading: true);
  }

  Future<void> _restore() async {
    try {
      final profile = await _repo.currentProfile();
      state = AuthState(profile: profile, isLoading: false);
    } on Object {
      state = const AuthState(isLoading: false);
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    state = state.copyWith(isLoading: true);
    try {
      final profile = await _repo.signIn(email: email, password: password);
      state = AuthState(profile: profile, isLoading: false);
    } finally {
      if (state.isLoading) state = state.copyWith(isLoading: false);
    }
  }

  /// Creates the account and signs it in. Returns the profile as stored,
  /// including the provisional reference a farmer without an RSBSA number gets.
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
    double? farmAreaHa,
    String? farmBarangay,
  }) async {
    state = state.copyWith(isLoading: true);
    try {
      final profile = await _repo.signUp(
        email: email,
        password: password,
        firstName: firstName,
        lastName: lastName,
        middleName: middleName,
        username: username,
        role: role,
        contactNumber: contactNumber,
        barangay: barangay,
        cooperativeId: cooperativeId,
        rsbsaNumber: rsbsaNumber,
      );

      // Farm details captured at registration (typically pre-filled from the
      // RSBSA record) become the farmer's first farm profile, so they can
      // declare crops straight away. Saved before the session state flips,
      // which routes the user away from the registration screen.
      //
      // A farm is created only when both its area and its barangay were
      // given. The residence is never assumed to be where the farm is.
      if (role == UserRole.farmer &&
          farmAreaHa != null &&
          farmAreaHa > 0 &&
          farmBarangay != null &&
          farmBarangay.trim().isNotEmpty) {
        try {
          await ref.read(farmRepositoryProvider).save(
                Farm(
                  id: IdGen.uuid(),
                  ownerId: profile.id,
                  barangay: farmBarangay,
                  totalAreaHa: farmAreaHa,
                  createdAt: DateTime.now(),
                ),
              );
        } on Object catch (e) {
          // The account exists either way; the farmer is prompted to set up
          // their farm from the Account tab if this did not save.
          debugPrint('Farm profile from registration not saved: $e');
        }
      }

      state = AuthState(profile: profile, isLoading: false);
      return profile;
    } finally {
      if (state.isLoading) state = state.copyWith(isLoading: false);
    }
  }

  Future<void> updateProfile(Profile updated) async {
    final saved = await _repo.updateProfile(updated);
    state = state.copyWith(profile: saved);
  }

  Future<void> signOut() async {
    await _repo.signOut();
    ref.read(actingFarmerProvider.notifier).state = null;
    state = const AuthState(isLoading: false);
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);

/// Convenience: the signed-in profile (or null).
final currentProfileProvider =
    Provider<Profile?>((ref) => ref.watch(authControllerProvider).profile);

/// The farmer a Technician / MAO / BAW is currently acting on behalf of, while
/// a farmer workspace is open. Null in every other situation — including the
/// whole Farmer portal, where the signed-in farmer is always the subject.
final actingFarmerProvider = StateProvider<Profile?>((ref) => null);

/// The farmer whose data the farmer-portal screens show and write to.
///
/// This is the farmer being assisted when a technician has opened their
/// workspace, and otherwise the signed-in user. Farmer-scoped reads and form
/// submissions resolve their subject through this provider, so a technician can
/// do everything a farmer can do — declare crops, keep the logbook, log
/// expenses, report calamities, record harvests — on that farmer's behalf.
///
/// Use [currentProfileProvider] instead wherever the question is *who is
/// signed in* (for example, stamping `recorded_by` on a record).
final farmerContextProvider = Provider<Profile?>((ref) {
  return ref.watch(actingFarmerProvider) ?? ref.watch(currentProfileProvider);
});

/// True while a technician is working inside a farmer's workspace.
final isActingForFarmerProvider = Provider<bool>((ref) {
  final acting = ref.watch(actingFarmerProvider);
  if (acting == null) return false;
  return acting.id != ref.watch(currentProfileProvider)?.id;
});
