import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import '../../features/admin/domain/models/academic_calendar_event.dart';
import '../../features/notifications/data/repositories/supabase_notification_repository.dart';
import '../../features/notifications/domain/repositories/notification_repository.dart';
import '../../features/timetable/domain/models/timetable_entry.dart';

/// Top-level background message handler for FCM.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage _) async {
  await Firebase.initializeApp();
  if (kDebugMode) debugPrint('FCM background message received.');
}

/// Core NotificationService managing Firebase Cloud Messaging (FCM)
/// and token persistence in Supabase `public.user_devices`.
class NotificationService {
  NotificationService._({NotificationRepository? repository})
      : _repository = repository ?? const SupabaseNotificationRepository();

  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final NotificationRepository _repository;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final Map<int, Timer> _webTimers = {};

  StreamSubscription<String>? _tokenRefreshSubscription;
  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  StreamSubscription<RemoteMessage>? _openedAppSubscription;
  final StreamController<RemoteMessage> _foregroundMessageController =
      StreamController<RemoteMessage>.broadcast();

  String? _currentFcmToken;
  bool _isInitialized = false;
  NotificationSettings? _settings;

  String? get currentFcmToken => _currentFcmToken;
  bool get isInitialized => _isInitialized;
  NotificationSettings? get settings => _settings;
  Stream<RemoteMessage> get onForegroundMessage => _foregroundMessageController.stream;

  /// Initializes FCM listeners, local OS/Web notifications, and permissions.
  Future<void> initialize() async {
    if (_isInitialized) return;

    // 0. Initialize local notifications (Android/iOS/Web) & timezones
    try {
      tz.initializeTimeZones();
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      );
      await _localNotifications.initialize(settings: initSettings);

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final androidPlugin = _localNotifications
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidPlugin?.requestNotificationsPermission();
        await androidPlugin?.requestExactAlarmsPermission();
      }
    } catch (e) {
      debugPrint('LocalNotifications init note: $e');
    }

    // 1. Set background messaging handler
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

    // 2. Request permission
    await requestPermission();

    // 3. Obtain initial FCM token
    await fetchFcmToken();

    // 4. Listen for token refresh
    _tokenRefreshSubscription = _messaging.onTokenRefresh.listen((newToken) async {
      _currentFcmToken = newToken;
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await syncTokenToSupabase(user.uid);
      }
    });

    // 5. Handle foreground messages
    _foregroundSubscription = FirebaseMessaging.onMessage.listen((message) {
      if (kDebugMode) debugPrint('FCM foreground message received.');
      _foregroundMessageController.add(message);
    });

    // 6. Handle notification tap (app in background)
    _openedAppSubscription = FirebaseMessaging.onMessageOpenedApp.listen((message) {
      if (kDebugMode) debugPrint('FCM notification opened from background.');
      _foregroundMessageController.add(message);
    });

    // 7. Handle initial message (app launched from terminated state)
    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      if (kDebugMode) debugPrint('FCM notification opened from terminated state.');
      _foregroundMessageController.add(initialMessage);
    }

    _isInitialized = true;
    debugPrint('NotificationService initialized cleanly.');
  }

  /// Requests notification permission from user.
  Future<NotificationSettings> requestPermission() async {
    try {
      _settings = await _messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );
      debugPrint('FCM Permission Status: ${_settings?.authorizationStatus}');
      return _settings!;
    } catch (e) {
      debugPrint('FCM Permission Error: $e');
      rethrow;
    }
  }

  /// Fetches the current FCM token for this device.
  Future<String?> fetchFcmToken() async {
    try {
      if (kIsWeb) {
        // Web requires VAPID key if configured, or default token fetch
        _currentFcmToken = await _messaging.getToken();
      } else {
        _currentFcmToken = await _messaging.getToken();
      }
      return _currentFcmToken;
    } catch (_) {
      if (kDebugMode) debugPrint('Unable to fetch FCM token.');
      return null;
    }
  }

  /// Stores/updates the current device's FCM token in Supabase `public.user_devices`.
  Future<void> syncTokenToSupabase(String firebaseUid) async {
    if (_currentFcmToken == null || _currentFcmToken!.isEmpty) {
      await fetchFcmToken();
    }
    if (_currentFcmToken == null || _currentFcmToken!.isEmpty) return;

    try {
      final platform = kIsWeb
          ? 'web'
          : defaultTargetPlatform.name;

      await _repository.registerDeviceToken(
        firebaseUid: firebaseUid,
        fcmToken: _currentFcmToken!,
        platform: platform,
        deviceName: 'Device (${defaultTargetPlatform.name})',
      );
      debugPrint('FCM device registration synced.');
    } catch (_) {
      if (kDebugMode) debugPrint('Unable to sync FCM device registration.');
    }
  }

  /// Removes ONLY the current device's token from Supabase on sign out.
  Future<void> unregisterCurrentDeviceToken(String firebaseUid) async {
    if (_currentFcmToken == null || _currentFcmToken!.isEmpty) return;
    try {
      await _repository.unregisterDeviceToken(
        firebaseUid: firebaseUid,
        fcmToken: _currentFcmToken!,
      );
      debugPrint('Current device FCM Token removed from Supabase on sign out.');
    } catch (_) {
      if (kDebugMode) debugPrint('Unable to unregister this device.');
    }
  }

  /// Shows an immediate OS / Web notification with sound.
  Future<void> showSystemNotification({
    required int id,
    required String title,
    required String body,
    bool isAlert = false,
    String? payload,
  }) async {
    try {
      final androidDetails = AndroidNotificationDetails(
        isAlert ? 'scholarsync_alerts' : 'scholarsync_info',
        isAlert ? 'ScholarSync Alerts' : 'ScholarSync Information',
        channelDescription: isAlert
            ? 'Time-sensitive class, exam, deadline, and urgent alerts'
            : 'General campus announcements and information updates',
        importance: isAlert ? Importance.max : Importance.defaultImportance,
        priority: isAlert ? Priority.high : Priority.defaultPriority,
        playSound: true,
        enableVibration: isAlert,
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      final details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );

      await _localNotifications.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
    } catch (e) {
      debugPrint('showSystemNotification warning: $e');
    }
  }

  /// Schedules a real OS notification (or in-tab Web timer) at [scheduledAt].
  Future<void> scheduleAlert({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledAt,
    String? payload,
  }) async {
    final now = DateTime.now();
    if (!scheduledAt.isAfter(now)) return;

    if (kIsWeb) {
      _webTimers[id]?.cancel();
      _webTimers[id] = Timer(scheduledAt.difference(now), () {
        showSystemNotification(
          id: id,
          title: title,
          body: body,
          isAlert: true,
          payload: payload,
        );
      });
      return;
    }

    try {
      final tzTime = tz.TZDateTime.from(scheduledAt, tz.local);
      const androidDetails = AndroidNotificationDetails(
        'scholarsync_alerts',
        'ScholarSync Alerts',
        channelDescription: 'Time-sensitive class, exam, deadline, and personal reminders',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );
      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );
      await _localNotifications.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tzTime,
        notificationDetails: const NotificationDetails(
          android: androidDetails,
          iOS: darwinDetails,
          macOS: darwinDetails,
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: payload,
      );
    } catch (e) {
      debugPrint('scheduleAlert warning: $e');
    }
  }

  Future<void> cancelAlert(int id) async {
    _webTimers.remove(id)?.cancel();
    if (!kIsWeb) {
      try {
        await _localNotifications.cancel(id: id);
      } catch (_) {}
    }
  }

  /// Schedules upcoming class-time alerts for today's/this week's timetable.
  Future<void> scheduleTimetableAlerts(
    List<TimetableEntry> entries, {
    int minutesBefore = 15,
  }) async {
    final now = DateTime.now();
    for (final entry in entries) {
      final parts = entry.startTime.split(':');
      if (parts.length < 2) continue;
      final hour = int.tryParse(parts[0]) ?? 9;
      final minute = int.tryParse(parts[1]) ?? 0;

      var dayOffset = entry.weekday - now.weekday;
      if (dayOffset < 0) dayOffset += 7;
      final classDate = DateTime(now.year, now.month, now.day + dayOffset, hour, minute);
      final alertAt = classDate.subtract(Duration(minutes: minutesBefore));
      if (alertAt.isAfter(now)) {
        await scheduleAlert(
          id: ('tt_${entry.id}_${entry.weekday}').hashCode & 0x7fffffff,
          title: 'Class in $minutesBefore min: ${entry.subjectName}',
          body: '${entry.startTime} - ${entry.endTime}${entry.room != null ? ' • ${entry.room}' : ''}',
          scheduledAt: alertAt,
          payload: '/timetable',
        );
      }
    }
  }

  /// Schedules alerts for upcoming academic calendar events/exams/deadlines.
  Future<void> scheduleCalendarAlerts(
    List<AcademicCalendarEvent> events, {
    int minutesBefore = 15,
  }) async {
    final now = DateTime.now();
    for (final ev in events) {
      // If event has midnight time, default alert to 8:45 AM on start_date
      final base = (ev.startDate.hour == 0 && ev.startDate.minute == 0)
          ? DateTime(ev.startDate.year, ev.startDate.month, ev.startDate.day, 9, 0)
          : ev.startDate;
      final alertAt = base.subtract(Duration(minutes: minutesBefore));
      if (alertAt.isAfter(now) && alertAt.difference(now).inDays <= 7) {
        await scheduleAlert(
          id: ('cal_${ev.id}').hashCode & 0x7fffffff,
          title: '${ev.eventType.toUpperCase()} Alert: ${ev.title}',
          body: ev.description ?? 'Scheduled on ${ev.startDate.day}/${ev.startDate.month}',
          scheduledAt: alertAt,
          payload: '/calendar',
        );
      }
    }
  }

  void dispose() {
    for (final t in _webTimers.values) {
      t.cancel();
    }
    _webTimers.clear();
    _tokenRefreshSubscription?.cancel();
    _foregroundSubscription?.cancel();
    _openedAppSubscription?.cancel();
    _foregroundMessageController.close();
  }
}
