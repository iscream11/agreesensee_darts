import 'package:agrisense/core/logic/logbook_evidence.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/logbook_entry.dart';
import 'package:flutter_test/flutter_test.dart';

LogbookEntry _entry(String id, DateTime on, {String? crop = 'crop-a'}) =>
    LogbookEntry(
      id: id,
      farmerId: 'farmer-1',
      activity: ActivityType.fertilizing,
      title: 'Fertilizer',
      performedOn: on,
      declarationId: crop,
    );

void main() {
  final event = DateTime(2026, 10, 20, 15, 30);

  test('counts only entries in the window before the event, latest first', () {
    final evidence = LogbookEvidence.from(
      entries: [
        _entry('old', DateTime(2026, 8, 1)),
        _entry('a', DateTime(2026, 10, 1)),
        _entry('b', DateTime(2026, 10, 17)),
        _entry('after', DateTime(2026, 10, 25)),
      ],
      eventDate: event,
      declarationId: 'crop-a',
    );
    expect(evidence.inWindow.map((e) => e.id), ['b', 'a']);
    expect(evidence.lastBefore!.id, 'b');
    expect(evidence.daysSinceLastActivity, 3);
    expect(evidence.loggedAfter, 1);
    expect(evidence.headline,
        '2 activities logged in the 30 days before the event. '
        'Last activity was 3 days before the event.');
  });

  test('an entry on the event day counts as before it', () {
    final evidence = LogbookEvidence.from(
      entries: [_entry('same', DateTime(2026, 10, 20, 6))],
      eventDate: event,
    );
    expect(evidence.inWindow, hasLength(1));
    expect(evidence.daysSinceLastActivity, 0);
    expect(evidence.headline, contains('on the day of the event'));
  });

  test('filters to the affected crop when the report names one', () {
    final evidence = LogbookEvidence.from(
      entries: [
        _entry('other', DateTime(2026, 10, 10), crop: 'crop-b'),
        _entry('mine', DateTime(2026, 10, 5)),
      ],
      eventDate: event,
      declarationId: 'crop-a',
    );
    expect(evidence.matchedByCrop, isTrue);
    expect(evidence.inWindow.map((e) => e.id), ['mine']);
  });

  test('uses every entry when the report names no crop', () {
    final evidence = LogbookEvidence.from(
      entries: [
        _entry('x', DateTime(2026, 10, 10), crop: 'crop-b'),
        _entry('y', DateTime(2026, 10, 5), crop: null),
      ],
      eventDate: event,
    );
    expect(evidence.matchedByCrop, isFalse);
    expect(evidence.inWindow, hasLength(2));
  });

  test('describes activity older than the window', () {
    final evidence = LogbookEvidence.from(
      entries: [_entry('old', DateTime(2026, 8, 30))],
      eventDate: event,
    );
    expect(evidence.inWindow, isEmpty);
    expect(evidence.headline,
        'No activity logged in the 30 days before the event. '
        'Last activity was 51 days before the event.');
  });

  test('says so plainly when nothing was logged before the event', () {
    final evidence = LogbookEvidence.from(
      entries: [_entry('after', DateTime(2026, 10, 22))],
      eventDate: event,
    );
    expect(evidence.lastBefore, isNull);
    expect(evidence.loggedAfter, 1);
    expect(evidence.headline, 'No activity logged before the event.');
  });
}
