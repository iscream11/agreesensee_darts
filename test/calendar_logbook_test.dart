import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:agrisense/core/cache/local_cache.dart';
import 'package:agrisense/core/config/app_config.dart';
import 'package:agrisense/core/theme/app_theme.dart';
import 'package:agrisense/core/utils/formatters.dart';
import 'package:agrisense/data/agronomy_dataset.dart';
import 'package:agrisense/data/market_dataset.dart';
import 'package:agrisense/features/admin/admin_farmer_detail_screen.dart';
import 'package:agrisense/features/admin/admin_shell.dart';
import 'package:agrisense/features/cooperative/coop_profile_screen.dart';
import 'package:agrisense/features/farmer/records_screen.dart';
import 'package:agrisense/features/shared/farm_logbook.dart';
import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/expense.dart';
import 'package:agrisense/models/logbook_entry.dart';
import 'package:agrisense/models/planned_activity.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/repositories/demo_seed.dart';
import 'package:agrisense/repositories/entity_repositories.dart';
import 'package:agrisense/repositories/synced_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Takes as long to load and save as over a phone network.
class _SlowPlannedRepository extends PlannedActivityRepository {
  _SlowPlannedRepository({required super.cache}) : super(client: null);

  static Future<void> _wait() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  @override
  Future<List<PlannedActivity>> forFarmer(String farmerId) async {
    await _wait();
    return super.forFarmer(farmerId);
  }

  @override
  Future<PlannedActivity> save(PlannedActivity item,
      {bool requireServer = false}) async {
    await _wait();
    return super.save(item, requireServer: requireServer);
  }
}

/// Refuses every write, as a server that rejects the row would.
class _RefusingPlannedRepository extends _SlowPlannedRepository {
  _RefusingPlannedRepository({required super.cache});

  @override
  Future<PlannedActivity> save(PlannedActivity item,
          {bool requireServer = false}) async =>
      throw Exception('calendar refused');
}

/// Cannot delete.
class _UndeletableLogbook extends LogbookRepository {
  _UndeletableLogbook({required super.cache}) : super(client: null);

  @override
  Future<void> remove(String id, {bool requireServer = false}) async =>
      throw Exception('logbook refused');
}

/// Gets no answer from the server.
class _UnreachableLogbook extends LogbookRepository {
  _UnreachableLogbook({required super.cache}) : super(client: null);

  @override
  Future<LogbookEntry> save(LogbookEntry item,
      {bool requireServer = false}) async {
    expect(requireServer, isTrue,
        reason: 'a tick kept on this device alone never reaches the MAO');
    throw const ServerUnconfirmedException('no route to host');
  }
}

/// The crop calendar and the logbook are two views of one fact: ticking an
/// activity writes its logbook entry, and neither can exist without the other.
/// Runs the real repositories on the seeded demo store.
void main() {
  late SharedPreferences prefs;
  late LocalCache cache;
  late AgronomyDataset agronomy;
  late MarketDataset market;

  List<dynamic> asset(String name) =>
      jsonDecode(File('assets/data/$name.json').readAsStringSync()) as List;

  setUp(() async {
    AppConfig.hydrateFromEnv(url: '', anonKey: '');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cache = LocalCache(prefs);
    await DemoSeed.ensureSeeded(cache);
    agronomy = AgronomyDataset.fromJson(
      varieties: asset('crop_varieties'),
      stages: asset('crop_growth_stages'),
      schedule: asset('crop_activity_schedule'),
      suitability: asset('barangay_suitability'),
    );
    market = MarketDataset.fromJson(
      agronomics: asset('crop_agronomics'),
      costs: asset('production_costs'),
      prices: asset('market_prices_monthly'),
      demand: asset('demand_baselines'),
    );
  });

  ProviderContainer newContainer([List<Override> extra = const []]) =>
      ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        agronomyDatasetProvider.overrideWithValue(agronomy),
        marketDatasetProvider.overrideWithValue(market),
        ...extra,
      ]);

  PlannedActivity planned(String id) => cache
      .readList('planned_activities')
      .map(PlannedActivity.fromMap)
      .firstWhere((a) => a.id == id);
  List<LogbookEntry> logs() =>
      cache.readList('logbook_entries').map(LogbookEntry.fromMap).toList();
  List<LogbookEntry> logsFor(String plannedId) =>
      logs().where((e) => e.plannedActivityId == plannedId).toList();

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = DateTime(now.year, now.month, now.day - 1);

  group('the link', () {
    test('every done activity in the demo data has its entry, same date', () {
      final done = cache
          .readList('planned_activities')
          .map(PlannedActivity.fromMap)
          .where((a) => a.isDone);
      expect(done, isNotEmpty);
      for (final a in done) {
        final entry = logsFor(a.id).single;
        expect(a.logbookEntryId, entry.id);
        expect(a.completedOn, entry.performedOn);
      }
    });

    test('a tick writes one entry with the activity, crop and date', () async {
      final c = newContainer();
      final actions = c.read(appActionsProvider);
      final before = logs().length;

      expect(await actions.tickPlannedActivity(planned('plan-3'), yesterday),
          isTrue);

      final entry = logsFor('plan-3').single;
      final a = planned('plan-3');
      expect(a.status, PlannedActivityStatus.done);
      expect(a.completedOn, yesterday);
      expect(a.logbookEntryId, entry.id);
      expect(entry.performedOn, yesterday);
      expect(entry.title, a.title);
      expect(entry.activity, a.activity);
      expect(entry.farmerId, DemoSeed.juanId);
      expect(entry.declarationId, 'decl-juan-ampalaya');
      // The recommendation is not a record of what was used.
      expect(a.suggestedInput, isNotNull);
      expect(entry.inputUsed, isNull);
      expect(entry.quantity, isNull);
      expect(logs(), hasLength(before + 1));
    });

    test('two ticks, together or one after the other, write one entry',
        () async {
      final actions = newContainer().read(appActionsProvider);
      final shown = planned('plan-3');
      final results = await Future.wait([
        actions.tickPlannedActivity(shown, today),
        actions.tickPlannedActivity(shown, today),
      ]);
      expect(results, unorderedEquals([true, false]));
      // A screen still showing it as not done.
      expect(await actions.tickPlannedActivity(shown, yesterday), isFalse);
      expect(logsFor('plan-3').single.performedOn, today);
    });

    test('a future date is refused', () {
      final actions = newContainer().read(appActionsProvider);
      expect(
          () => actions.tickPlannedActivity(
              planned('plan-3'), DateTime(now.year, now.month, now.day + 1)),
          throwsArgumentError);
      expect(logsFor('plan-3'), isEmpty);
    });

    test('unticking removes the entry and the date; it can be ticked again',
        () async {
      final actions = newContainer().read(appActionsProvider);
      await actions.tickPlannedActivity(planned('plan-3'), today);
      await actions.untickPlannedActivity(planned('plan-3'));

      expect(planned('plan-3').status, PlannedActivityStatus.pending);
      expect(planned('plan-3').completedOn, isNull);
      expect(planned('plan-3').logbookEntryId, isNull);
      expect(logsFor('plan-3'), isEmpty);

      await actions.tickPlannedActivity(planned('plan-3'), yesterday);
      expect(logsFor('plan-3').single.performedOn, yesterday);
    });

    test('unticking takes the cost out of the expenses too', () async {
      List<Expense> expenses() =>
          cache.readList('expenses').map(Expense.fromMap).toList();
      expect(expenses().any((e) => e.id == 'exp-2'), isTrue);
      await newContainer()
          .read(appActionsProvider)
          .untickPlannedActivity(planned('plan-2'));
      expect(expenses().any((e) => e.id == 'exp-2'), isFalse);
      expect(logs().any((e) => e.id == 'log-3'), isFalse);
    });

    test('a tick keeps what a save that was cut off half-way had logged',
        () async {
      // The entry and its cost were saved, the calendar was not.
      await cache.writeList('planned_activities', [
        for (final m in cache.readList('planned_activities'))
          if (m['id'] == 'plan-2')
            {
              ...m,
              'status': 'pending',
              'logbook_entry_id': null,
              'completed_on': null,
            }
          else
            m,
      ]);
      final actions = newContainer().read(appActionsProvider);
      final before = logs().length;

      expect(await actions.tickPlannedActivity(planned('plan-2'), yesterday),
          isTrue);
      final entry = logsFor('plan-2').single;
      expect(logs(), hasLength(before));
      expect(entry.id, 'log-3');
      expect(entry.performedOn, yesterday);
      expect(entry.inputUsed, 'Complete 14-14-14');
      expect(entry.cost, 520);
      expect(cache.readList('expenses').any((e) => e['id'] == 'exp-2'), isTrue);
      expect(planned('plan-2').logbookEntryId, 'log-3');
      expect(planned('plan-2').completedOn, yesterday);
    });

    test('an activity that is no longer on the calendar cannot be ticked',
        () async {
      final shown = planned('plan-3');
      await cache.writeList('planned_activities', [
        for (final m in cache.readList('planned_activities'))
          if (m['id'] != 'plan-3') m,
      ]);
      final before = logs().length;
      await expectLater(
          newContainer().read(appActionsProvider).tickPlannedActivity(shown, today),
          throwsA(isA<CalendarChangedException>()));
      expect(logs(), hasLength(before));
    });

    test('the MAO list is limited; a farmer\'s own logbook is not', () async {
      const extra = LogbookRepository.recentLimit;
      await cache.writeList('logbook_entries', [
        ...cache.readList('logbook_entries'),
        for (var i = 0; i < extra; i++)
          LogbookEntry(
            id: 'bulk-$i',
            farmerId: DemoSeed.juanId,
            activity: ActivityType.irrigation,
            title: 'Irrigate',
            performedOn: DateTime(2020, 1, 1).add(Duration(days: i)),
          ).toMap(),
      ]);
      final repo = newContainer().read(logbookRepositoryProvider);
      final recent = await repo.recent();
      expect(recent, hasLength(LogbookRepository.recentLimit));
      // The four oldest are the ones left out.
      expect(recent.map((e) => e.id),
          isNot(anyElement(anyOf('bulk-0', 'bulk-1', 'bulk-2', 'bulk-3'))));
      expect(recent.first.performedOn.isAfter(recent.last.performedOn), isTrue);
      expect(await repo.forFarmer(DemoSeed.juanId), hasLength(extra + 4));
    });

    test('deleting the entry from the logbook unticks the activity', () async {
      final actions = newContainer().read(appActionsProvider);
      await actions.tickPlannedActivity(planned('plan-3'), today);
      await actions.deleteActivityWithCost(logsFor('plan-3').single);
      expect(planned('plan-3').status, PlannedActivityStatus.pending);
      expect(planned('plan-3').completedOn, isNull);
      expect(logsFor('plan-3'), isEmpty);
    });

    test('changing the planting date never deletes a done activity', () async {
      final removed = <String>[];
      final c = newContainer([
        plannedActivityRepositoryProvider.overrideWithValue(
            _RecordingPlannedRepository(cache: cache, removed: removed)),
      ]);
      final actions = c.read(appActionsProvider);
      final declaration = cache
          .readList('crop_declarations')
          .map(CropDeclaration.fromMap)
          .firstWhere((d) => d.id == 'decl-juan-ampalaya');
      final result = await actions.saveDeclaration(declaration.copyWith(
          plantingDate:
              declaration.plantingDate.add(const Duration(days: 2))));
      expect(result.calendarError, isNull);
      expect(removed, containsAll(['plan-3', 'plan-4']));
      expect(removed, isNot(contains('plan-1')));
      expect(removed, isNot(contains('plan-2')));
      expect(planned('plan-2').logbookEntryId, 'log-3');
    });

    test('if the calendar refuses the tick, no entry is left', () async {
      final c = newContainer([
        plannedActivityRepositoryProvider
            .overrideWithValue(_RefusingPlannedRepository(cache: cache)),
      ]);
      final before = logs().length;
      await expectLater(
          c
              .read(appActionsProvider)
              .tickPlannedActivity(planned('plan-3'), today),
          throwsException);
      expect(logs(), hasLength(before));
      expect(planned('plan-3').isPending, isTrue);
    });

    test('if the entry cannot be deleted, the activity stays done', () async {
      final c = newContainer([
        logbookRepositoryProvider
            .overrideWithValue(_UndeletableLogbook(cache: cache)),
      ]);
      await expectLater(
          c.read(appActionsProvider).untickPlannedActivity(planned('plan-1')),
          throwsException);
      expect(planned('plan-1').isDone, isTrue);
      expect(planned('plan-1').logbookEntryId, 'log-1');
      expect(logs().any((e) => e.id == 'log-1'), isTrue);
    });
  });

  group('on screen', () {
    // Not disposed between sign-ins: see synthetic_registration_flow_test.dart.
    Future<void> open(WidgetTester tester, String profileId, Widget screen,
        {List<Override> extra = const [], double width = 450}) async {
      tester.view.physicalSize = Size(width * 2, 8000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await cache.writeObject('session_profile_id', {'id': profileId});
      await tester.pumpWidget(UncontrolledProviderScope(
        key: UniqueKey(),
        container: newContainer(extra),
        child: MaterialApp(theme: AppTheme.light(), home: screen),
      ));
      await tester.pumpAndSettle();
    }

    Finder box(String id) => find.byKey(ValueKey('done-$id'));
    bool? ticked(WidgetTester tester, String id) =>
        tester.widget<Checkbox>(box(id)).value;

    Future<void> tick(WidgetTester tester, String id) async {
      await tester.tap(box(id));
      await tester.pumpAndSettle();
      expect(find.text('When was this done?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'a tick shows its date, and is in the logbook of the farmer, the MAO '
        'and the cooperative; unticking removes it from all', (tester) async {
      const title = 'Scheduled protective spray';
      await open(tester, DemoSeed.juanId, const RecordsScreen());
      expect(ticked(tester, 'plan-3'), isFalse);
      // Read out with its row, and not as done before it is.
      expect(tester.getSemantics(box('plan-3')).label.toLowerCase(),
          allOf(startsWith(title.toLowerCase()), isNot(contains('done'))));

      // Cancelling the date changes nothing.
      await tester.tap(box('plan-3'));
      await tester.pumpAndSettle();
      final picker =
          tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
      expect(picker.initialDate, today);
      expect(picker.lastDate, today);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ticked(tester, 'plan-3'), isFalse);
      expect(logsFor('plan-3'), isEmpty);

      await tick(tester, 'plan-3');
      expect(ticked(tester, 'plan-3'), isTrue);
      expect(find.text('Done on ${Fmt.date(today)}'), findsOneWidget);
      expect(find.text('Added to the logbook'), findsOneWidget);

      await tester.tap(find.text('Logbook'));
      await tester.pumpAndSettle();
      final row = find.ancestor(
          of: find.text(title), matching: find.byType(ListTile));
      for (final text in [
        '${ActivityType.pestControl.label} • ${Fmt.date(today)}',
        'Ampalaya • Lowland',
        'From the crop calendar',
      ]) {
        expect(find.descendant(of: row, matching: find.text(text)),
            findsOneWidget,
            reason: text);
      }

      final entryId = logsFor('plan-3').single.id;
      final card = find.byKey(ValueKey('farm-log-$entryId'));
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.textContaining(text));
      void expectEntry() {
        expect(inCard(title), findsOneWidget);
        expect(inCard('Farmer: Juan'), findsOneWidget);
        expect(inCard('Crop: Ampalaya'), findsOneWidget);
        expect(inCard('Done: ${Fmt.date(today)}'), findsOneWidget);
        expect(inCard('Input used: Not recorded'), findsOneWidget);
      }

      await open(tester, DemoSeed.maoId, const AdminShell());
      await tester.tap(find.text('Logbook'));
      await tester.pumpAndSettle();
      expectEntry();
      await tester.enterText(
          find.widgetWithText(TextField, 'Search farmer, crop, or activity'),
          'no such thing');
      await tester.pumpAndSettle();
      expect(find.text('No entries match'), findsOneWidget);

      await open(tester, DemoSeed.maoId,
          const AdminFarmerDetailScreen(farmerId: DemoSeed.juanId));
      expect(find.text(title), findsOneWidget);

      await open(tester, DemoSeed.mariaId, const CoopProfileScreen());
      await tester.tap(find.text('Members\' farm logbook'));
      await tester.pumpAndSettle();
      expectEntry();

      await open(tester, DemoSeed.juanId, const RecordsScreen());
      await tester.tap(box('plan-3'));
      await tester.pumpAndSettle();
      expect(ticked(tester, 'plan-3'), isFalse);
      await tester.tap(find.text('Logbook'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);

      await open(tester, DemoSeed.maoId, const AdminShell());
      await tester.tap(find.text('Logbook'));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the calendar stays where it was scrolled to after a tick',
        (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen(), extra: [
        plannedActivityRepositoryProvider
            .overrideWithValue(_SlowPlannedRepository(cache: cache)),
      ]);
      tester.view.physicalSize = const Size(900, 1400);
      await tester.pumpAndSettle();
      final list = find
          .ancestor(
              of: find.byType(GridView), matching: find.byType(Scrollable))
          .first;
      final position = tester.state<ScrollableState>(list).position;
      await tester.scrollUntilVisible(box('plan-5'), 200,
          scrollable: find.byWidgetPredicate((w) =>
              w is Scrollable && w.axisDirection == AxisDirection.down).first);
      await tester.pumpAndSettle();
      final offset = position.pixels;
      expect(offset, greaterThan(0));

      await tester.tap(box('plan-5'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      var shownTicked = false;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byType(CircularProgressIndicator), findsNothing);
        if (box('plan-5').evaluate().isEmpty) continue;
        if (shownTicked) expect(ticked(tester, 'plan-5'), isTrue);
        shownTicked = ticked(tester, 'plan-5')!;
      }
      expect(shownTicked, isTrue);
      await tester.pumpAndSettle();
      expect(planned('plan-5').isDone, isTrue);
      // The same list, at the same place: or at its end, if it is now shorter.
      expect(position.context.storageContext.mounted, isTrue);
      expect(position.pixels, math.min(offset, position.maxScrollExtent));
    });

    testWidgets('offline, nothing is asked or changed', (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen(), extra: [
        connectivityProvider.overrideWith((ref) => Stream.value(false)),
      ]);
      await tester.tap(box('plan-3'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsNothing);
      expect(find.textContaining('You are offline'), findsOneWidget);
      expect(ticked(tester, 'plan-3'), isFalse);

      await tester.tap(box('plan-1'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(ticked(tester, 'plan-1'), isTrue);
    });

    testWidgets('ticked on another device meanwhile: says so, adds nothing',
        (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen());
      await newContainer()
          .read(appActionsProvider)
          .tickPlannedActivity(planned('plan-3'), yesterday);
      await tick(tester, 'plan-3');
      expect(find.text('This activity is already in the logbook'),
          findsOneWidget);
      expect(ticked(tester, 'plan-3'), isTrue);
      expect(find.text('Done on ${Fmt.date(yesterday)}'), findsOneWidget);
      expect(logsFor('plan-3'), hasLength(1));
    });

    testWidgets('deleting the entry in the logbook unticks the calendar',
        (tester) async {
      const title = 'Plowing and bed preparation';
      Future<void> swipe() async {
        await tester.tap(find.text('Logbook'));
        await tester.pumpAndSettle();
        await tester.drag(find.text(title), const Offset(-500, 0));
        await tester.pumpAndSettle();
      }

      // It cannot be deleted: the row comes back.
      await open(tester, DemoSeed.juanId, const RecordsScreen(), extra: [
        logbookRepositoryProvider
            .overrideWithValue(_UndeletableLogbook(cache: cache)),
      ]);
      await swipe();
      expect(find.textContaining('Not deleted:'), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      expect(planned('plan-1').isDone, isTrue);

      await open(tester, DemoSeed.juanId, const RecordsScreen());
      await swipe();
      expect(find.textContaining('shows this activity as not done'),
          findsOneWidget);
      expect(find.text(title), findsNothing);
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      expect(ticked(tester, 'plan-1'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the MAO sees a new tick on opening the logbook, and after '
        'Refresh', (tester) async {
      Future<Finder> tickElsewhere(String id) async {
        await newContainer()
            .read(appActionsProvider)
            .tickPlannedActivity(planned(id), today);
        return find.byKey(ValueKey('farm-log-${logsFor(id).single.id}'));
      }

      await open(tester, DemoSeed.maoId, const AdminShell());
      final first = await tickElsewhere('plan-3');
      await tester.tap(find.text('Logbook'));
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);

      final second = await tickElsewhere('plan-5');
      expect(second, findsNothing);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(second, findsOneWidget);
    });

    testWidgets('a failed save puts the box back and says so', (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen(), extra: [
        plannedActivityRepositoryProvider
            .overrideWithValue(_RefusingPlannedRepository(cache: cache)),
      ]);
      await tester.tap(box('plan-3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      final message = find.textContaining('Not saved:');
      for (var i = 0; i < 40 && message.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(message, findsOneWidget);
      // Back with the message, not only once the calendar has loaded again.
      expect(ticked(tester, 'plan-3'), isFalse);
      await tester.pumpAndSettle();
      expect(ticked(tester, 'plan-3'), isFalse);
      expect(logsFor('plan-3'), isEmpty);

      await open(tester, DemoSeed.juanId, const RecordsScreen(), extra: [
        logbookRepositoryProvider
            .overrideWithValue(_UnreachableLogbook(cache: cache)),
      ]);
      await tick(tester, 'plan-3');
      expect(ticked(tester, 'plan-3'), isFalse);
      expect(
          find.text('Not saved: the server did not confirm it. Check your '
              'connection and try again.'),
          findsOneWidget);
      expect(planned('plan-3').isPending, isTrue);
    });

    testWidgets('unticking asks first when details or a cost would be lost',
        (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen());
      await tester.tap(box('plan-2'));
      await tester.pumpAndSettle();
      expect(find.text('Mark as not done?'), findsOneWidget);
      expect(find.textContaining('removed from the expenses'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ticked(tester, 'plan-2'), isTrue);
      expect(logs().any((e) => e.id == 'log-3'), isTrue);

      await tester.tap(box('plan-2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete entry'));
      await tester.pumpAndSettle();
      expect(logs().any((e) => e.id == 'log-3'), isFalse);
      expect(planned('plan-2').isPending, isTrue);
    });

    testWidgets('details added from the calendar keep the crop of the calendar, '
        'even one already harvested', (tester) async {
      final cropId = planned('plan-3').declarationId;
      await cache.writeList('crop_declarations', [
        for (final d in cache.readList('crop_declarations'))
          d['id'] == cropId
              ? {...d, 'status': DeclarationStatus.harvested.wire}
              : d,
      ]);

      await open(tester, DemoSeed.juanId, const RecordsScreen());
      // Work on a harvested crop is no longer counted as due: it waits in the
      // collapsed "earlier work" section, still open to late logging.
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('parked-activities')), 300,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.byKey(const ValueKey('parked-activities')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('activity-plan-3')), 300,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('activity-plan-3')),
          matching: find.text('Add details')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Ampalaya • Lowland'), findsOneWidget);
      expect(find.text('Crop (optional)'), findsNothing);

      await tester.tap(find.text('Save activity'));
      await tester.pumpAndSettle();
      expect(logsFor('plan-3').single.declarationId, cropId);
      // Overdue, but like a tick, done today unless the farmer picks a day.
      expect(logsFor('plan-3').single.performedOn, today);
      expect(planned('plan-3').isDone, isTrue);
      expect(planned('plan-3').completedOn, today);
    });

    testWidgets('a cooperative sees only its own members; missing data is '
        'shown as missing', (tester) async {
      await cache.writeList('profiles', [
        ...cache.readList('profiles'),
        const Profile(
          id: 'outsider',
          firstName: 'Outside',
          lastName: 'Tester',
          role: UserRole.farmer,
        ).toMap(),
      ]);
      await cache.writeList('logbook_entries', [
        ...cache.readList('logbook_entries'),
        LogbookEntry(
          id: 'log-outsider',
          farmerId: 'outsider',
          activity: ActivityType.weeding,
          title: 'Weeding by a non-member',
          performedOn: today,
        ).toMap(),
      ]);

      await open(tester, DemoSeed.mariaId, const CoopProfileScreen());
      await tester.tap(find.text('Members\' farm logbook'));
      await tester.pumpAndSettle();
      expect(find.text('Plowing and bed preparation'), findsOneWidget);
      expect(find.text('Weeding by a non-member'), findsNothing);

      await open(tester, DemoSeed.maoId, const FarmLogbookScreen(), width: 320);
      expect(find.text('Weeding by a non-member'), findsOneWidget);
      expect(find.textContaining('Crop: Not recorded'), findsOneWidget);
    });

    testWidgets('on a wide screen the boxes are beside the month, in sight',
        (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen(), width: 1280);
      expect(tester.takeException(), isNull);
      final month = tester.getRect(find.byType(GridView));
      final first = tester.getRect(box('plan-3'));
      expect(first.left, greaterThan(month.right));
      expect(first.top, lessThan(month.bottom));
    });

    testWidgets('the calendar fits a 320 dp wide phone', (tester) async {
      await open(tester, DemoSeed.juanId, const RecordsScreen(), width: 320);
      expect(box('plan-3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _RecordingPlannedRepository extends PlannedActivityRepository {
  _RecordingPlannedRepository({required super.cache, required this.removed})
      : super(client: null);

  final List<String> removed;

  @override
  Future<void> remove(String id, {bool requireServer = false}) {
    removed.add(id);
    return super.remove(id, requireServer: requireServer);
  }
}
