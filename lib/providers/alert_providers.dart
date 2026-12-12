import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logic/alert_engine.dart';
import '../core/notifications/alert_store.dart';
import '../core/notifications/notification_service.dart';
import '../models/enums.dart';
import 'auth_controller.dart';
import 'core_providers.dart';
import 'data_providers.dart';

final notificationServiceProvider =
    Provider<NotificationService>((ref) => NotificationService());

final alertStoreProvider = Provider<AlertStore>(
    (ref) => AlertStore(ref.watch(sharedPreferencesProvider)));

/// Everything the farmer should know about right now, most urgent first. Worked
/// out from the same providers the rest of the app reads, so it is always
/// consistent with what the Advisory and Calendar screens show.
final alertsProvider = FutureProvider.autoDispose<List<AppAlert>>((ref) async {
  final farmer = ref.watch(farmerContextProvider);
  if (farmer == null) return const [];
  final (planned, mine, saturation, congestion, calamities) = await (
    ref.watch(plannedActivitiesProvider.future),
    ref.watch(declarationsProvider.future),
    ref.watch(saturationProvider.future),
    ref.watch(harvestSuggestionsProvider.future),
    ref.watch(calamityProvider.future),
  ).wait;
  return AlertEngine.build(
    now: DateTime.now(),
    farmerId: farmer.id,
    planned: planned,
    myDeclarations: mine,
    saturation: saturation,
    congestion: congestion,
    calamities: calamities,
  );
});

/// Ids of the alerts the farmer has already read.
class ReadAlertsNotifier extends Notifier<Set<String>> {
  String? get _farmerId => ref.read(farmerContextProvider)?.id;

  @override
  Set<String> build() {
    final id = ref.watch(farmerContextProvider)?.id;
    return id == null ? <String>{} : ref.watch(alertStoreProvider).read(id);
  }

  Future<void> markRead(Iterable<String> ids) async {
    final id = _farmerId;
    if (id == null) return;
    state = {...state, ...ids};
    await ref.read(alertStoreProvider).markRead(id, ids);
  }
}

final readAlertsProvider =
    NotifierProvider<ReadAlertsNotifier, Set<String>>(ReadAlertsNotifier.new);

/// How many alerts have not been read — the bell's badge.
final unreadAlertCountProvider = Provider.autoDispose<int>((ref) {
  final alerts = ref.watch(alertsProvider).valueOrNull ?? const [];
  final read = ref.watch(readAlertsProvider);
  return alerts.where((a) => !read.contains(a.id)).length;
});

/// Whether the farmer wants reminders and alerts pushed to the phone.
class RemindersEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    final id = ref.watch(farmerContextProvider)?.id;
    return id == null ? true : ref.watch(alertStoreProvider).remindersEnabled(id);
  }

  Future<void> set(bool value) async {
    final id = ref.read(farmerContextProvider)?.id;
    if (id == null) return;
    state = value;
    await ref.read(alertStoreProvider).setRemindersEnabled(id, value);
    await ref.read(alertCoordinatorProvider).process();
  }
}

final remindersEnabledProvider =
    NotifierProvider<RemindersEnabledNotifier, bool>(
        RemindersEnabledNotifier.new);

/// Keeps the phone's notifications in step with the farmer's records: rebuilds
/// the scheduled crop-calendar reminders and pushes newly detected alerts.
/// Driven by the farmer shell whenever the alerts change.
class AlertCoordinator {
  AlertCoordinator(this.ref);
  final Ref ref;
  bool _running = false;

  /// At most this many new alerts are pushed in one pass, so a first launch
  /// with a backlog does not fill the tray. The rest are still in the bell.
  static const maxPushedAtOnce = 3;

  Future<void> process() async {
    if (_running) return;
    final me = ref.read(currentProfileProvider);
    if (me == null ||
        me.role != UserRole.farmer ||
        ref.read(isActingForFarmerProvider)) {
      return;
    }
    _running = true;
    try {
      final service = ref.read(notificationServiceProvider);
      if (!NotificationService.supported) return;
      final store = ref.read(alertStoreProvider);
      final enabled = store.remindersEnabled(me.id);

      if (!enabled) {
        await service.cancelReminders();
        return;
      }
      if (!store.permissionAsked(me.id)) {
        await store.setPermissionAsked(me.id);
        await service.requestPermission();
      }

      // Scheduled reminders for the crop calendar.
      final planned = await ref.read(plannedActivitiesProvider.future);
      final mine = await ref.read(declarationsProvider.future);
      await service.syncCalendar(AlertEngine.remindersFor(
        planned,
        {for (final d in mine) d.id: d.cropName},
        now: DateTime.now(),
      ));

      // Alerts that only the app can detect: announce each once.
      final alerts = await ref.read(alertsProvider.future);
      final already = store.notified(me.id);
      final fresh = alerts
          .where((a) => a.notifyNow && !already.contains(a.id))
          .toList();
      if (fresh.isNotEmpty) {
        if (await service.isPermitted()) {
          for (final a in fresh.take(maxPushedAtOnce)) {
            await service.show(a);
          }
        }
        await store.markNotified(me.id, fresh.map((a) => a.id));
      }
    } finally {
      _running = false;
    }
  }
}

final alertCoordinatorProvider =
    Provider<AlertCoordinator>((ref) => AlertCoordinator(ref));
