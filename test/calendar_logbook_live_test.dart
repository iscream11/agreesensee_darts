import 'dart:convert';
import 'dart:io';

import 'package:agrisense/models/crop_declaration.dart';
import 'package:agrisense/models/enums.dart';
import 'package:agrisense/models/expense.dart';
import 'package:agrisense/models/logbook_entry.dart';
import 'package:agrisense/models/planned_activity.dart';
import 'package:agrisense/models/profile.dart';
import 'package:agrisense/providers/app_actions.dart';
import 'package:agrisense/providers/core_providers.dart';
import 'package:agrisense/providers/data_providers.dart';
import 'package:agrisense/repositories/synced_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Ticking the crop calendar in live mode: the real repositories and the real
/// Supabase client, talking to [_FakeSupabase] over HTTP on this computer. The
/// farmer's phone and the MAO's computer are two separate app containers, so
/// whatever the MAO sees has gone through the server.
///
/// It is a stand-in, not Supabase. Its link rules are those of
/// `supabase/schema.sql`.
void main() {
  late _FakeSupabase server;
  late ProviderContainer phone;
  late ProviderContainer office;
  late AppActions actions;
  final closing = <Future<void> Function()>[];

  const farmer = 'farmer-1';
  final planted = DateTime(2026, 6, 1);

  final planned = PlannedActivity(
    id: 'plan-1',
    declarationId: 'decl-1',
    farmerId: farmer,
    activity: ActivityType.fertilizing,
    title: 'Apply basal fertilizer',
    scheduledOn: planted,
    daysAfterPlanting: 0,
    suggestedInput: 'Complete 14-14-14',
  );

  /// One device: its own storage and its own client.
  Future<ProviderContainer> device() async {
    SharedPreferences.setMockInitialValues({});
    final client = SupabaseClient(server.url, 'anon-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false));
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
      supabaseClientProvider.overrideWithValue(client),
    ]);
    closing.add(() async {
      container.dispose();
      await client.dispose();
    });
    return container;
  }

  setUp(() async {
    server = await _FakeSupabase.start();
    server.put('profiles', [
      const Profile(
        id: farmer,
        firstName: 'Juan',
        lastName: 'Dela Cruz',
        role: UserRole.farmer,
      ).toMap(),
    ]);
    server.put('crop_declarations', [
      CropDeclaration(
        id: 'decl-1',
        farmerId: farmer,
        farmId: 'farm-1',
        cropId: 'ampalaya',
        variety: 'Galaxy',
        areaHa: 0.07,
        plantingDate: planted,
        expectedHarvestDate: DateTime(2026, 8, 10),
        expectedYieldKg: 595,
        barangay: 'Igpaho',
        status: DeclarationStatus.active,
      ).toMap(),
    ]);
    server.put('planned_activities', [planned.toMap()]);
    phone = await device();
    office = await device();
    actions = phone.read(appActionsProvider);
  });

  tearDown(() async {
    for (final close in closing) {
      await close();
    }
    closing.clear();
    await server.stop();
  });

  Map<String, dynamic> activity() => server.row('planned_activities', 'plan-1');
  List<Map<String, dynamic>> entries() => server.rows('logbook_entries');

  /// What the MAO's logbook shows after a refresh.
  Future<List<FarmLogRow>> officeLogbook() {
    office.invalidate(farmLogProvider);
    office.invalidate(allFarmersProvider);
    office.invalidate(allDeclarationsProvider);
    return office.read(farmLogProvider(null).future);
  }

  /// "Add details" with a cost.
  Future<bool> addDetails(DateTime on) => actions.completePlannedActivity(
        planned: planned,
        entry: LogbookEntry(
          id: 'entry-$on',
          farmerId: farmer,
          declarationId: 'decl-1',
          activity: planned.activity,
          title: planned.title,
          performedOn: on,
          inputUsed: 'Complete 14-14-14',
          cost: 520,
        ),
        expense: Expense(
          id: 'expense-$on',
          declarationId: 'decl-1',
          farmerId: farmer,
          category: ExpenseCategory.fertilizer,
          description: planned.title,
          amount: 520,
          incurredOn: on,
        ),
      );

  test('a tick on the phone is in the MAO\'s logbook; unticking removes it',
      () async {
    expect(await officeLogbook(), isEmpty);
    expect(await actions.tickPlannedActivity(planned, DateTime(2026, 6, 3)),
        isTrue);

    final entry = entries().single;
    expect(entry['planned_activity_id'], 'plan-1');
    expect(entry['performed_on'], '2026-06-03');
    expect(activity()['status'], 'done');
    expect(activity()['completed_on'], '2026-06-03');
    expect(activity()['logbook_entry_id'], entry['id']);

    final row = (await officeLogbook()).single;
    expect(row.entry.id, entry['id']);
    expect(row.entry.title, 'Apply basal fertilizer');
    expect(row.entry.performedOn, DateTime(2026, 6, 3));
    expect(row.farmer?.fullName, 'Juan Dela Cruz');
    expect(row.declaration?.cropName, 'Ampalaya');

    await actions.untickPlannedActivity(planned);
    expect(entries(), isEmpty);
    expect(activity()['status'], 'pending');
    expect(activity()['completed_on'], isNull);
    expect(activity()['logbook_entry_id'], isNull);
    expect(await officeLogbook(), isEmpty);
  });

  test('an activity logged with a cost is saved, linked both ways', () async {
    expect(await addDetails(DateTime(2026, 6, 3)), isTrue);
    final entry = entries().single;
    final expense = server.rows('expenses').single;
    expect(entry['expense_id'], expense['id']);
    expect(entry['cost'], 520);
    expect(expense['logbook_entry_id'], entry['id']);
    expect(activity()['logbook_entry_id'], entry['id']);

    await actions.untickPlannedActivity(planned);
    expect(entries(), isEmpty);
    expect(server.rows('expenses'), isEmpty);
  });

  for (final (what, request) in [
    ('the entry', 'POST logbook_entries'),
    ('the calendar', 'POST planned_activities'),
  ]) {
    test('no answer when saving $what: nothing is saved, and it is reported',
        () async {
      server.unanswered.add(request);
      await expectLater(
          actions.tickPlannedActivity(planned, DateTime(2026, 6, 3)),
          throwsA(isA<ServerUnconfirmedException>()));
      server.unanswered.clear();
      expect(entries(), isEmpty);
      expect(activity()['status'], 'pending');
      // Nor does the phone think it was.
      expect(
          (await phone.read(plannedActivityRepositoryProvider).forFarmer(farmer))
              .single
              .isPending,
          isTrue);
      expect(await phone.read(logbookRepositoryProvider).forFarmer(farmer),
          isEmpty);
    });
  }

  test('the connection drops half-way, with a cost: ticking again keeps it all',
      () async {
    // The entry gets through. The calendar, and taking the entry back, do not.
    server.unanswered.addAll(
        ['POST planned_activities', 'DELETE logbook_entries', 'DELETE expenses']);
    await expectLater(addDetails(DateTime(2026, 6, 3)),
        throwsA(isA<ServerUnconfirmedException>()));
    expect(entries(), hasLength(1));
    expect(activity()['status'], 'pending');

    server.unanswered.clear();
    expect(await actions.tickPlannedActivity(planned, DateTime(2026, 6, 4)),
        isTrue);
    final entry = entries().single;
    expect(entry['performed_on'], '2026-06-04');
    expect(entry['input_used'], 'Complete 14-14-14');
    expect(entry['cost'], 520);
    expect(server.rows('expenses').single['logbook_entry_id'], entry['id']);
    expect(activity()['status'], 'done');
    expect(activity()['completed_on'], '2026-06-04');
  });

  test('unticking with no answer leaves it done, with its entry', () async {
    await actions.tickPlannedActivity(planned, DateTime(2026, 6, 3));
    for (final request in ['POST planned_activities', 'DELETE logbook_entries']) {
      server.unanswered.add(request);
      await expectLater(actions.untickPlannedActivity(planned),
          throwsA(isA<ServerUnconfirmedException>()),
          reason: request);
      server.unanswered.clear();
      expect(activity()['status'], 'done', reason: request);
      expect(activity()['completed_on'], '2026-06-03', reason: request);
      expect(activity()['logbook_entry_id'], entries().single['id'],
          reason: request);
    }
  });

  test('a second device that still shows it as not done adds nothing',
      () async {
    final other = (await device()).read(appActionsProvider);
    await actions.tickPlannedActivity(planned, DateTime(2026, 6, 3));
    expect(await other.tickPlannedActivity(planned, DateTime(2026, 6, 5)),
        isFalse);
    expect(entries().single['performed_on'], '2026-06-03');
  });

  test('both devices at the same moment still leave one entry', () async {
    final other = (await device()).read(appActionsProvider);
    Future<Object> outcome(Future<bool> tick) =>
        tick.then<Object>((v) => v, onError: (Object e) => e);
    final results = await Future.wait([
      outcome(actions.tickPlannedActivity(planned, DateTime(2026, 6, 3))),
      outcome(other.tickPlannedActivity(planned, DateTime(2026, 6, 5))),
    ]);
    expect(results, contains(true));
    expect(entries(), hasLength(1));
    expect(activity()['logbook_entry_id'], entries().single['id']);
    expect(activity()['completed_on'], entries().single['performed_on']);
  });
}

/// The part of Supabase's REST API (PostgREST) that the app uses, in memory.
class _FakeSupabase {
  _FakeSupabase._(this._http) {
    _http.listen(_handle);
  }

  static Future<_FakeSupabase> start() async =>
      _FakeSupabase._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _http;
  final _tables = <String, Map<String, Map<String, dynamic>>>{};

  /// Requests, as 'POST table', whose connection is cut before they are handled.
  final unanswered = <String>{};

  String get url => 'http://127.0.0.1:${_http.port}';
  Future<void> stop() => _http.close(force: true);

  void put(String table, List<Map<String, dynamic>> rows) =>
      _tables[table] = {for (final r in rows) r['id'] as String: r};
  List<Map<String, dynamic>> rows(String table) =>
      [...?_tables[table]?.values];
  Map<String, dynamic> row(String table, String id) => _tables[table]![id]!;

  /// Foreign keys, all `on delete set null`.
  static const _links = {
    ('logbook_entries', 'planned_activity_id'): 'planned_activities',
    ('logbook_entries', 'expense_id'): 'expenses',
    ('expenses', 'logbook_entry_id'): 'logbook_entries',
    ('planned_activities', 'logbook_entry_id'): 'logbook_entries',
  };

  ({String code, String message})? _refusal(
      String table, Map<String, dynamic> row) {
    for (final MapEntry(key: (from, column), value: to) in _links.entries) {
      if (from != table || row[column] == null) continue;
      if (_tables[to]?[row[column]] == null) {
        return (code: '23503', message: '$table.$column: no such row in $to');
      }
    }
    // Migration 007.
    if (table == 'logbook_entries' && row['planned_activity_id'] != null) {
      final taken = rows(table).any((r) =>
          r['id'] != row['id'] &&
          r['planned_activity_id'] == row['planned_activity_id']);
      if (taken) return (code: '23505', message: 'logbook_planned_unique');
    }
    return null;
  }

  Future<void> _handle(HttpRequest request) async {
    final table = request.uri.pathSegments.last;
    final body = await utf8.decodeStream(request);
    if (unanswered.contains('${request.method} $table')) {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    final response = request.response;
    response.headers.contentType = ContentType.json;
    switch (request.method) {
      case 'GET':
        response.write(jsonEncode(_select(table, request.uri.queryParameters)));
      case 'POST':
        final row = Map<String, dynamic>.from(jsonDecode(body) as Map);
        final refusal = _refusal(table, row);
        if (refusal != null) {
          response.statusCode = HttpStatus.conflict;
          response.write(jsonEncode(
              {'code': refusal.code, 'message': refusal.message}));
        } else {
          (_tables[table] ??= {})[row['id'] as String] = row;
          response.statusCode = HttpStatus.created;
          response.write(jsonEncode(row));
        }
      case 'DELETE':
        for (final r in _select(table, request.uri.queryParameters)) {
          _tables[table]!.remove(r['id']);
          for (final MapEntry(key: (from, column), value: to)
              in _links.entries) {
            if (to != table) continue;
            for (final other in rows(from)) {
              if (other[column] == r['id']) other[column] = null;
            }
          }
        }
        response.statusCode = HttpStatus.noContent;
      default:
        response.statusCode = HttpStatus.methodNotAllowed;
    }
    await response.close();
  }

  List<Map<String, dynamic>> _select(String table, Map<String, String> query) {
    var found = rows(table);
    for (final MapEntry(key: column, value: filter) in query.entries) {
      if (const ['select', 'order', 'limit'].contains(column)) continue;
      final List<String> wanted;
      if (filter.startsWith('eq.')) {
        wanted = [filter.substring(3)];
      } else if (filter.startsWith('in.(')) {
        wanted = filter
            .substring(4, filter.length - 1)
            .split(',')
            .map((v) => v.replaceAll('"', ''))
            .toList();
      } else {
        throw UnsupportedError('$column=$filter');
      }
      found = found.where((r) => wanted.contains('${r[column]}')).toList();
    }
    if (query['order'] case final order?) {
      final [column, direction, ...] = order.split('.');
      found.sort((a, b) => '${a[column]}'.compareTo('${b[column]}'));
      if (direction == 'desc') found = found.reversed.toList();
    }
    final limit = int.tryParse(query['limit'] ?? '');
    return limit == null ? found : found.take(limit).toList();
  }
}
