import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/supabase_service.dart';
import '../data/repositories/supabase_notification_repository.dart';
import '../domain/models/user_device.dart';

class NotificationItem {
  const NotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.timestamp,
    this.isRead = false,
    this.isAlert = false,
  });

  final String id;
  final String title;
  final String body;
  final String category;
  final DateTime timestamp;
  final bool isRead;
  final bool isAlert;

  NotificationItem copyWith({bool? isRead}) {
    return NotificationItem(
      id: id,
      title: title,
      body: body,
      category: category,
      timestamp: timestamp,
      isRead: isRead ?? this.isRead,
      isAlert: isAlert,
    );
  }

  static bool inferIsAlert(String category, {String? priority}) {
    final cat = category.toLowerCase();
    final prio = (priority ?? '').toLowerCase();
    return prio == 'high' ||
        prio == 'critical' ||
        cat == 'calendar' ||
        cat == 'timetable' ||
        cat == 'attendance' ||
        cat == 'assignments' ||
        cat == 'alert';
  }
}

class NotificationProvider extends ChangeNotifier {
  NotificationProvider({SupabaseNotificationRepository? repository})
      : _repository = repository ?? const SupabaseNotificationRepository();

  final SupabaseNotificationRepository _repository;

  bool _isLoading = false;
  String? _error;
  List<UserDevice> _userDevices = [];
  List<NotificationItem> _notifications = [];
  StreamSubscription<List<NotificationItem>>? _notifSubscription;
  StreamSubscription<RemoteMessage>? _fcmForegroundSub;
  StreamSubscription<List<Map<String, dynamic>>>? _announcementSub;
  Timer? _pollTimer;
  final StreamController<NotificationItem> _liveAlertController =
      StreamController<NotificationItem>.broadcast();
  String? _loadedUserId;

  bool get isLoading => _isLoading;
  String? get error => _error;
  List<UserDevice> get userDevices => _userDevices;
  List<NotificationItem> get notifications => _notifications;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;
  Stream<NotificationItem> get liveAlertStream => _liveAlertController.stream;
  String? get currentFcmToken => NotificationService.instance.currentFcmToken;

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void _setError(String? message) {
    _error = message;
    notifyListeners();
  }

  /// Syncs FCM registration token for [firebaseUid] to Supabase `user_devices`.
  Future<void> syncDeviceToken(String firebaseUid) async {
    _setLoading(true);
    _setError(null);
    try {
      await NotificationService.instance.syncTokenToSupabase(firebaseUid);
      await fetchUserDevices(firebaseUid);
      _setLoading(false);
    } catch (e) {
      _setError('Failed to sync FCM token: $e');
      _setLoading(false);
    }
  }

  /// Fetches all registered device records for [firebaseUid] from Supabase.
  Future<List<UserDevice>> fetchUserDevices(String firebaseUid) async {
    try {
      final devices = await _repository.getUserDevices(firebaseUid);
      _userDevices = devices;
      notifyListeners();
      return devices;
    } catch (e) {
      debugPrint('NotificationProvider.fetchUserDevices error: $e');
      return [];
    }
  }

  /// Listens to live database notifications, announcements, and foreground FCM for [userId].
  Future<void> loadNotifications(String userId, {String? branch}) async {
    if (_loadedUserId == userId && _notifSubscription != null) return;
    _loadedUserId = userId;
    _isLoading = true;
    notifyListeners();

    try {
      _notifications = await _repository.fetchNotifications(userId);
      final knownIds = _notifications.map((n) => n.id).toSet();
      _isLoading = false;
      notifyListeners();

      await _notifSubscription?.cancel();
      _notifSubscription = _repository.streamNotifications(userId).listen(
        (liveList) {
          for (final item in liveList) {
            if (item.id.isNotEmpty && !knownIds.contains(item.id)) {
              knownIds.add(item.id);
              _liveAlertController.add(item);
              NotificationService.instance.showSystemNotification(
                id: item.id.hashCode & 0x7fffffff,
                title: item.title,
                body: item.body,
                isAlert: item.isAlert,
              );
            }
          }
          _mergeWith24hRetention(liveList);
          notifyListeners();
        },
        onError: (e) {
          debugPrint('Notifications stream fallback to polling: $e');
          _notifSubscription?.cancel();
          _notifSubscription = null;
          _startPolling(userId, knownIds);
        },
      );

      await _fcmForegroundSub?.cancel();
      _fcmForegroundSub = NotificationService.instance.onForegroundMessage.listen((msg) {
        final category = msg.data['category']?.toString() ?? 'System';
        final isAlert = NotificationItem.inferIsAlert(
          category,
          priority: msg.data['priority']?.toString(),
        );
        final item = NotificationItem(
          id: msg.messageId ?? 'fcm_${DateTime.now().millisecondsSinceEpoch}',
          title: msg.notification?.title ?? msg.data['title']?.toString() ?? 'ScholarSync Alert',
          body: msg.notification?.body ?? msg.data['body']?.toString() ?? '',
          category: category,
          timestamp: DateTime.now(),
          isAlert: isAlert,
        );
        _notifications.insert(0, item);
        _liveAlertController.add(item);
        NotificationService.instance.showSystemNotification(
          id: item.id.hashCode & 0x7fffffff,
          title: item.title,
          body: item.body,
          isAlert: isAlert,
        );
        notifyListeners();
      });

      // Listen for live campus announcements so students get real-time alerts
      await _announcementSub?.cancel();
      final knownAnnouncementIds = <String>{};
      bool seededAnnouncements = false;
      _announcementSub = SupabaseService.instance.client
          .from('announcements')
          .stream(primaryKey: ['id'])
          .eq('is_deleted', false)
          .order('created_at', ascending: false)
          .listen(
            (rows) {
              if (!seededAnnouncements) {
                for (final r in rows) {
                  final id = r['id']?.toString();
                  if (id != null) knownAnnouncementIds.add(id);
                }
                seededAnnouncements = true;
                return;
              }
              for (final r in rows) {
                final id = r['id']?.toString() ?? '';
                if (id.isNotEmpty && !knownAnnouncementIds.contains(id)) {
                  knownAnnouncementIds.add(id);
                  final targetBranch = r['target_branch']?.toString();
                  if (targetBranch != null &&
                      targetBranch.isNotEmpty &&
                      branch != null &&
                      targetBranch != branch) {
                    continue;
                  }
                  final isUrgent = (r['is_urgent'] as bool?) ?? false;
                  final item = NotificationItem(
                    id: 'ann_$id',
                    title: r['title']?.toString() ?? 'Campus Announcement',
                    body: r['content']?.toString() ?? '',
                    category: 'Announcements',
                    timestamp: DateTime.now(),
                    isAlert: isUrgent,
                  );
                  _notifications.insert(0, item);
                  _liveAlertController.add(item);
                  NotificationService.instance.showSystemNotification(
                    id: item.id.hashCode & 0x7fffffff,
                    title: item.title,
                    body: item.body,
                    isAlert: isUrgent,
                  );
                  notifyListeners();
                }
              }
            },
            onError: (e) {
              debugPrint('Announcements stream fallback to polling: $e');
              _announcementSub?.cancel();
              _announcementSub = null;
              _startPolling(userId, knownIds);
            },
          );
    } catch (e) {
      debugPrint('Error loading notifications: $e');
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> markAllRead(String userId) async {
    await _repository.markAllAsRead(userId);
    _notifications = _notifications.map((n) => n.copyWith(isRead: true)).toList();
    notifyListeners();
  }

  /// Loads and live-polls Admin operational alerts (new student registrations,
  /// pending study notes, moderation reports, and chat room requests).
  Future<void> loadAdminNotifications() async {
    if (_loadedUserId == '__admin__' && _pollTimer != null) return;
    _loadedUserId = '__admin__';
    _isLoading = true;
    notifyListeners();

    final seenIds = <String>{};
    Future<void> fetchAdminFeed({bool emitAlerts = false}) async {
      try {
        final client = SupabaseService.instance.client;
        final items = <NotificationItem>[];

        final List<dynamic> students = await client
            .from('profiles')
            .select('id, full_name, email, created_at')
            .eq('role', 'student')
            .order('created_at', ascending: false)
            .limit(15);
        for (final s in students) {
          final m = s as Map;
          final id = 'reg_${m['id']}';
          items.add(NotificationItem(
            id: id,
            title: 'New Student Registered',
            body: '${m['full_name'] ?? 'Student'} (${m['email'] ?? ''})',
            category: 'Registrations',
            timestamp: DateTime.tryParse(m['created_at']?.toString() ?? '') ?? DateTime.now(),
            isRead: !emitAlerts || seenIds.contains(id),
            isAlert: false,
          ));
        }

        final List<dynamic> notes = await client
            .from('notes')
            .select('id, title, created_at')
            .eq('status', 'pending')
            .order('created_at', ascending: false)
            .limit(15);
        for (final n in notes) {
          final m = n as Map;
          final id = 'note_${m['id']}';
          items.add(NotificationItem(
            id: id,
            title: 'Pending Note Approval',
            body: m['title']?.toString() ?? 'New study note awaiting review',
            category: 'Notes',
            timestamp: DateTime.tryParse(m['created_at']?.toString() ?? '') ?? DateTime.now(),
            isRead: !emitAlerts || seenIds.contains(id),
            isAlert: true,
          ));
        }

        final List<dynamic> reports = await client
            .from('moderation_reports')
            .select('id, reason, created_at')
            .eq('status', 'open')
            .order('created_at', ascending: false)
            .limit(15);
        for (final r in reports) {
          final m = r as Map;
          final id = 'rep_${m['id']}';
          items.add(NotificationItem(
            id: id,
            title: 'Moderation Report',
            body: m['reason']?.toString() ?? 'Content flagged for review',
            category: 'Moderation',
            timestamp: DateTime.tryParse(m['created_at']?.toString() ?? '') ?? DateTime.now(),
            isRead: !emitAlerts || seenIds.contains(id),
            isAlert: true,
          ));
        }

        items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
        for (final item in items) {
          if (!seenIds.contains(item.id)) {
            seenIds.add(item.id);
            if (emitAlerts) {
              _liveAlertController.add(item);
              NotificationService.instance.showSystemNotification(
                id: item.id.hashCode & 0x7fffffff,
                title: item.title,
                body: item.body,
                isAlert: item.isAlert,
              );
            }
          }
        }
        _notifications = items;
        notifyListeners();
      } catch (e) {
        debugPrint('loadAdminNotifications note: $e');
      }
    }

    await fetchAdminFeed(emitAlerts: false);
    _isLoading = false;
    notifyListeners();

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      fetchAdminFeed(emitAlerts: true);
    });
  }

  /// Removes current device token from Supabase on sign out.
  Future<void> unregisterCurrentDevice(String firebaseUid) async {
    try {
      await NotificationService.instance.unregisterCurrentDeviceToken(firebaseUid);
      _userDevices.clear();
      notifyListeners();
    } catch (e) {
      debugPrint('NotificationProvider.unregisterCurrentDevice error: $e');
    }
  }

  void addNotificationItem(NotificationItem item) {
    _notifications.insert(0, item);
    notifyListeners();
  }

  void clearNotifications() {
    _notifications.clear();
    notifyListeners();
  }

  /// Merges incoming DB notifications with any local/FCM items from the last 24h.
  void _mergeWith24hRetention(List<NotificationItem> incoming) {
    final now = DateTime.now();
    final byId = <String, NotificationItem>{};
    for (final item in incoming) {
      byId[item.id] = item;
    }
    for (final existing in _notifications) {
      if (!byId.containsKey(existing.id) &&
          now.difference(existing.timestamp).inHours < 24) {
        byId[existing.id] = existing;
      }
    }
    _notifications = byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  void _startPolling(String userId, Set<String> knownIds) {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      try {
        final latest = await _repository.fetchNotifications(userId);
        bool changed = false;
        for (final item in latest) {
          if (item.id.isNotEmpty && !knownIds.contains(item.id)) {
            knownIds.add(item.id);
            changed = true;
            _liveAlertController.add(item);
            NotificationService.instance.showSystemNotification(
              id: item.id.hashCode & 0x7fffffff,
              title: item.title,
              body: item.body,
              isAlert: item.isAlert,
            );
          }
        }
        if (changed) {
          _mergeWith24hRetention(latest);
          notifyListeners();
        }
      } catch (_) {}
    });
  }

  void clear() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _notifSubscription?.cancel();
    _notifSubscription = null;
    _fcmForegroundSub?.cancel();
    _fcmForegroundSub = null;
    _announcementSub?.cancel();
    _announcementSub = null;
    _loadedUserId = null;
    _userDevices.clear();
    _notifications.clear();
    _error = null;
    _isLoading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _notifSubscription?.cancel();
    _fcmForegroundSub?.cancel();
    _announcementSub?.cancel();
    _liveAlertController.close();
    super.dispose();
  }
}
