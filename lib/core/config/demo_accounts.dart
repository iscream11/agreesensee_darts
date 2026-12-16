/// The two accounts behind the one-tap "Quick demo" buttons on the login
/// screen.
///
/// Offline demo mode seeds `technician@agrisense.ph` and accepts any password.
/// The shared Supabase project holds the thesis seed accounts instead, whose
/// documented password is below (see README, "Seed login accounts"). The
/// buttons only appear in offline demo mode, or when `DEMO_QUICK_LOGIN=true` is
/// set in `.env`, so a release build for real farmers does not carry them.
class DemoAccount {
  const DemoAccount({required this.offlineEmail, required this.liveEmail});

  /// Email in the seeded offline store.
  final String offlineEmail;

  /// Email of the matching seed account in the shared Supabase project.
  final String liveEmail;

  String email({required bool live}) => live ? liveEmail : offlineEmail;
}

class DemoAccounts {
  const DemoAccounts._();

  static const farmer = DemoAccount(
    offlineEmail: 'farmer@agrisense.ph',
    liveEmail: 'farmer@agrisense.ph',
  );

  static const technician = DemoAccount(
    offlineEmail: 'technician@agrisense.ph',
    liveEmail: 'tech@agrisense.ph',
  );

  /// Password of the seed accounts in the shared project.
  static const String _livePassword = 'AgriSense123!';

  /// Offline demo mode accepts any password; this one passes the form check.
  static const String _offlinePassword = 'demo1234';

  static String password({required bool live}) =>
      live ? _livePassword : _offlinePassword;
}
