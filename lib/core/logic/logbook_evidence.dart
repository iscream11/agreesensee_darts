import '../../models/logbook_entry.dart';

/// What a farmer's logbook shows about the weeks before a reported calamity.
///
/// Objective 4 pairs the logbook with incident reporting so a reviewer can
/// check a damage claim against a dated record: was the crop planted and
/// tended, and was the farm active before the event. This summary only
/// describes the record. It never judges the claim, because many farmers log
/// late or not at all, and the decision stays with the reviewer.
class LogbookEvidence {
  const LogbookEvidence._({
    required this.eventDate,
    required this.windowDays,
    required this.matchedByCrop,
    required this.inWindow,
    required this.lastBefore,
    required this.loggedAfter,
  });

  /// How far back the evidence window reaches from the event date.
  static const int defaultWindowDays = 30;

  /// Builds the summary from one farmer's logbook.
  ///
  /// When [declarationId] is given, only entries for that crop count;
  /// otherwise every entry of the farmer does. Entries on the event date
  /// count as before it, since the work happened that day or earlier.
  factory LogbookEvidence.from({
    required List<LogbookEntry> entries,
    required DateTime eventDate,
    String? declarationId,
    int windowDays = defaultWindowDays,
  }) {
    final event = _day(eventDate);
    final windowStart = event.subtract(Duration(days: windowDays));
    final relevant = declarationId == null
        ? entries
        : entries.where((e) => e.declarationId == declarationId).toList();

    final before = [
      for (final e in relevant)
        if (!_day(e.performedOn).isAfter(event)) e,
    ]..sort((a, b) => b.performedOn.compareTo(a.performedOn));

    return LogbookEvidence._(
      eventDate: event,
      windowDays: windowDays,
      matchedByCrop: declarationId != null,
      inWindow: [
        for (final e in before)
          if (!_day(e.performedOn).isBefore(windowStart)) e,
      ],
      lastBefore: before.firstOrNull,
      loggedAfter: relevant.length - before.length,
    );
  }

  final DateTime eventDate;
  final int windowDays;

  /// True when entries were matched to the affected crop, false when the
  /// report named no crop and all of the farmer's entries were used.
  final bool matchedByCrop;

  /// Entries in the window before the event, latest first.
  final List<LogbookEntry> inWindow;

  /// The latest entry on or before the event date, however old.
  final LogbookEntry? lastBefore;

  /// Entries dated after the event, such as clean-up or replanting work.
  final int loggedAfter;

  /// Days between the last entry before the event and the event itself.
  int? get daysSinceLastActivity => lastBefore == null
      ? null
      : eventDate.difference(_day(lastBefore!.performedOn)).inDays;

  /// One neutral line for the reviewer.
  String get headline {
    final days = daysSinceLastActivity;
    if (days == null) return 'No activity logged before the event.';
    final when = switch (days) {
      0 => 'on the day of the event',
      1 => '1 day before the event',
      _ => '$days days before the event',
    };
    if (inWindow.isEmpty) {
      return 'No activity logged in the $windowDays days before the event. '
          'Last activity was $when.';
    }
    final count = inWindow.length;
    return '$count ${count == 1 ? 'activity' : 'activities'} logged in the '
        '$windowDays days before the event. Last activity was $when.';
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
}
