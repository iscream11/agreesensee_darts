import '../../models/calamity_report.dart';
import '../../models/enums.dart';

/// Who may move a calamity report to which status (Objective 4 — verifying
/// losses for government subsidy).
///
/// The institutional split mirrors how verification works on the ground:
///
/// * a **technician or BAW** inspects the damage — they can open a report for
///   review, confirm it ([VerificationStatus.verified]) or decline it;
/// * only the **MAO** can **endorse** a report for subsidy allocation, because
///   the subsidy decision is theirs, and only the MAO can reopen a decision
///   that has already been made.
class CalamityReview {
  const CalamityReview._();

  /// The statuses [role] may move a report in [current] to.
  static List<VerificationStatus> allowedNext(
      UserRole role, VerificationStatus current) {
    switch (role) {
      case UserRole.mao:
        return [
          for (final s in VerificationStatus.values)
            if (s != current && s != VerificationStatus.submitted) s,
        ];
      case UserRole.technician:
      case UserRole.baw:
        return switch (current) {
          VerificationStatus.submitted => const [
              VerificationStatus.underReview,
              VerificationStatus.declined,
            ],
          VerificationStatus.underReview => const [
              VerificationStatus.verified,
              VerificationStatus.declined,
            ],
          // Decided or endorsed: reopening it is the MAO's call.
          _ => const [],
        };
      case UserRole.farmer:
      case UserRole.cooperative:
        return const [];
    }
  }

  static bool canReview(UserRole role) =>
      role == UserRole.mao ||
      role == UserRole.technician ||
      role == UserRole.baw;

  /// A decline must say why — the farmer reads this note.
  static bool requiresNote(VerificationStatus next) =>
      next == VerificationStatus.declined;

  /// Reports still waiting on a decision.
  static bool isOpen(CalamityReport r) =>
      r.status == VerificationStatus.submitted ||
      r.status == VerificationStatus.underReview;

  /// What a status means to the farmer, in plain words.
  static String explain(VerificationStatus s) => switch (s) {
        VerificationStatus.submitted =>
          'Received. A technician will review it.',
        VerificationStatus.underReview =>
          'A technician is reviewing your report.',
        VerificationStatus.verified =>
          'The damage was confirmed. It now goes to the MAO for endorsement.',
        VerificationStatus.endorsed =>
          'The MAO endorsed your report for subsidy allocation.',
        VerificationStatus.declined =>
          'The report was not accepted. See the note below.',
      };

  /// What a status means to the staff reviewing it — the farmer's wording
  /// ("your report") would misread on a technician's or the MAO's screen.
  static String explainForStaff(VerificationStatus s) => switch (s) {
        VerificationStatus.submitted =>
          'New report. It is waiting for a technician to review it.',
        VerificationStatus.underReview =>
          'A technician is reviewing this report.',
        VerificationStatus.verified =>
          'The damage was confirmed. It is waiting for MAO endorsement.',
        VerificationStatus.endorsed =>
          'The MAO endorsed this report for subsidy allocation.',
        VerificationStatus.declined =>
          'The report was not accepted. See the note below.',
      };
}
