import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../logic/alert_engine.dart';

/// Shows system notifications and schedules the crop-calendar reminders.
///
/// Two kinds, with different guarantees:
///
/// * **Crop-calendar reminders** are *scheduled* with the phone's alarm
///   manager, so they arrive on time with the app closed and the phone offline.
///   They are rebuilt whenever the calendar changes (see [syncCalendar]).
/// * **Data-driven alerts** (oversupply, crowded harvest, a decision on a
///   calamity report) can only be worked out when the app reads fresh records,
///   so [show] pushes them when the app notices them — on opening, on resuming,
///   and when the connection comes back. Delivering them to a phone whose app
///   is closed needs a server-side push (FCM), which this client does not have.
///
/// Only Android and iOS are supported; on web and desktop every method does
/// nothing.
class NotificationService {
  NotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;

  static const _tasksChannel = AndroidNotificationChannel(
    'farm_tasks',
    'Farm task reminders',
    description: 'Reminders for the fertilising, irrigation and spraying on '
        'your crop calendar.',
    importance: Importance.high,
  );
  static const _alertsChannel = AndroidNotificationChannel(
    'farm_alerts',
    'Market and report alerts',
    description: 'Oversupply warnings, crowded harvest weeks and decisions on '
        'your calamity reports.',
    importance: Importance.high,
  );

  /// Reminders go out at 7 am (the day itself) and 6 pm (the evening before).
  static const morningHour = 7;
  static const eveningHour = 18;

  /// Philippine time. Farmers are in Tubungan, and the Philippines has no
  /// daylight saving, so a fixed zone is exact.
  static const _zoneName = 'Asia/Manila';

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> init() async {
    if (_ready || !supported) return;
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation(_zoneName));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // Permission is asked for in context, by [requestPermission].
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(_tasksChannel);
    await android?.createNotificationChannel(_alertsChannel);
    _ready = true;
  }

  /// Asks the phone for permission to show notifications. Returns whether it is
  /// granted. Safe to call repeatedly: the system only prompts once.
  Future<bool> requestPermission() async {
    if (!supported) return false;
    await init();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(
            alert: true, badge: true, sound: true) ??
        false;
  }

  /// Whether the phone currently lets the app show notifications.
  Future<bool> isPermitted() async {
    if (!supported) return false;
    await init();
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.areNotificationsEnabled() ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    final options = await ios?.checkPermissions();
    return options?.isEnabled ?? false;
  }

  /// Replaces every scheduled reminder with one per day in [reminders]: a
  /// morning one on the day, and an evening one the day before.
  ///
  /// Idempotent — it clears what was scheduled first — so it is called every
  /// time the calendar changes or the app opens. Reminders in the past are
  /// skipped. Pass an empty list (or call [cancelReminders]) to clear them.
  Future<int> syncCalendar(List<CalendarReminder> reminders,
      {DateTime? now}) async {
    if (!supported) return 0;
    await init();
    await _plugin.cancelAllPendingNotifications();
    final nowTz = tz.TZDateTime.from(now ?? DateTime.now(), tz.local);
    var scheduled = 0;
    for (final r in reminders) {
      final plural = r.count == 1 ? 'task' : 'tasks';
      final morning = tz.TZDateTime(
          tz.local, r.day.year, r.day.month, r.day.day, morningHour);
      final evening = morning
          .subtract(const Duration(days: 1))
          .add(const Duration(hours: eveningHour - morningHour));
      for (final (at, title, id) in [
        (morning, 'Farm $plural today (${r.count})', _reminderId(r.day, false)),
        (evening, '${r.count} farm $plural tomorrow', _reminderId(r.day, true)),
      ]) {
        if (!at.isAfter(nowTz)) continue;
        await _plugin.zonedSchedule(
          id: id,
          scheduledDate: at,
          title: title,
          body: r.summary,
          notificationDetails: _details(_tasksChannel),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: 'calendar',
        );
        scheduled++;
      }
    }
    return scheduled;
  }

  /// Removes every scheduled reminder (the farmer turned reminders off).
  Future<void> cancelReminders() async {
    if (!supported) return;
    await init();
    await _plugin.cancelAllPendingNotifications();
  }

  /// Shows [alert] in the system tray now.
  Future<void> show(AppAlert alert) async {
    if (!supported) return;
    await init();
    await _plugin.show(
      id: _stableId(alert.id),
      title: alert.title,
      body: alert.body,
      notificationDetails: _details(_alertsChannel, bigText: alert.body),
      payload: 'alerts',
    );
  }

  /// Opens the phone's own settings page for this app's notifications, for a
  /// farmer who blocked them and wants them back.
  Future<void> openSettings() async {
    if (!supported) return;
    await init();
    await _plugin.openAppNotificationSettings();
  }

  NotificationDetails _details(AndroidNotificationChannel channel,
          {String? bigText}) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: Importance.high,
          priority: Priority.high,
          styleInformation:
              bigText == null ? null : BigTextStyleInformation(bigText),
        ),
        iOS: const DarwinNotificationDetails(),
      );

  /// A scheduled reminder's id: the day (days since 1970) × 2, +1 for the
  /// evening-before one. Distinct per day, and stable, so a rebuild replaces
  /// rather than duplicates.
  static int _reminderId(DateTime day, bool evening) {
    final days = DateTime.utc(day.year, day.month, day.day)
        .difference(DateTime.utc(1970))
        .inDays;
    return days * 2 + (evening ? 1 : 0);
  }

  /// A positive 31-bit id from an alert's string id (FNV-1a), offset above the
  /// reminder range so the two never collide.
  static int _stableId(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0x7fffffff;
    }
    return 0x40000000 + (h & 0x3fffffff);
  }
}
