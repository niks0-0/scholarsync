import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/notification_service.dart';
import '../../admin/domain/models/chat_room.dart';
import '../../admin/domain/models/chat_message.dart';
import '../../leaderboard/data/repositories/leaderboard_repository.dart';
import '../../leaderboard/domain/models/leaderboard_models.dart';
import '../../leaderboard/domain/services/points_engine.dart';
import '../data/repositories/supabase_chat_repository.dart';

class ChatProvider extends ChangeNotifier {
  ChatProvider({ChatRepository? repository})
    : _repository = repository ?? const SupabaseChatRepository();

  final ChatRepository _repository;

  List<ChatRoom> _rooms = [];
  String? _selectedCategory;
  bool _isLoadingRooms = false;
  String? _roomError;

  // Active room state
  ChatRoom? _currentRoom;
  List<ChatMessage> _messages = [];
  bool _isLoadingMessages = false;
  StreamSubscription<List<ChatMessage>>? _messageSubscription;
  Timer? _roomPollTimer;
  Timer? _inboxPollTimer;
  final Map<String, Map<String, int>> _localReactions = {};
  final Map<String, String> _userReactions = {};
  final Set<String> _unreadRoomIds = {};
  DateTime? _lastChatPointAt;
  String? _inboxUserId;
  String? _inboxCollegeId;
  bool _isRefreshingInbox = false;

  List<ChatRoom> get rooms => _rooms;
  bool get hasUnreadRooms => _unreadRoomIds.isNotEmpty;
  bool isRoomUnread(String roomId) => _unreadRoomIds.contains(roomId);
  String? get selectedCategory => _selectedCategory;
  bool get isLoadingRooms => _isLoadingRooms;
  String? get roomError => _roomError;
  ChatRoom? get currentRoom => _currentRoom;
  List<ChatMessage> get messages => _messages;
  bool get isLoadingMessages => _isLoadingMessages;

  void setCategory(String? category) {
    _selectedCategory = category;
    notifyListeners();
  }

  Future<void> loadRooms({String? collegeId, String? userId}) async {
    final resolvedUserId = userId ?? FirebaseAuth.instance.currentUser?.uid;
    if (resolvedUserId != null && resolvedUserId != _inboxUserId) {
      _inboxPollTimer?.cancel();
      _inboxPollTimer = null;
      _inboxUserId = resolvedUserId;
      _unreadRoomIds.clear();
    }
    _inboxCollegeId = collegeId;
    _isLoadingRooms = true;
    _roomError = null;
    notifyListeners();

    try {
      final fetched = await _repository.fetchRooms(
        category: _selectedCategory,
        collegeId: collegeId,
      );
      _rooms = _sortRooms(fetched);
      if (resolvedUserId != null) {
        await _updateUnreadRooms(_rooms, resolvedUserId);
        _startRoomInboxPolling(resolvedUserId);
      }
    } catch (e) {
      _roomError = e.toString();
    } finally {
      _isLoadingRooms = false;
      notifyListeners();
    }
  }

  List<ChatRoom> _sortRooms(List<ChatRoom> rooms) {
    return rooms.toList()
      ..sort((a, b) =>
          (b.latestMessageAt ?? b.createdAt ?? DateTime(0)).compareTo(
              a.latestMessageAt ?? a.createdAt ?? DateTime(0)));
  }

  String _readMessageKey(String userId, String roomId) =>
      'scholarsync_chat_last_read_${userId}_$roomId';

  String _readTimeKey(String userId, String roomId) =>
      '${_readMessageKey(userId, roomId)}_at';

  Future<void> _saveReadMarker(
    SharedPreferences prefs,
    String userId,
    String roomId,
    String? messageId,
    DateTime? createdAt,
  ) async {
    await prefs.setString(_readMessageKey(userId, roomId), messageId ?? '');
    if (createdAt != null) {
      await prefs.setString(_readTimeKey(userId, roomId), createdAt.toIso8601String());
    } else {
      await prefs.remove(_readTimeKey(userId, roomId));
    }
  }

  Future<void> _updateUnreadRooms(List<ChatRoom> rooms, String userId) async {
    final prefs = await SharedPreferences.getInstance();
    for (final room in rooms) {
      final messageId = room.latestMessageId;
      final readKey = _readMessageKey(userId, room.id);
      final readId = prefs.getString(readKey);
      if (readId == null) {
        await _saveReadMarker(prefs, userId, room.id, messageId, room.latestMessageAt);
        continue;
      }
      if (messageId == null || messageId == readId) {
        _unreadRoomIds.remove(room.id);
        continue;
      }

      final readAt = DateTime.tryParse(prefs.getString(_readTimeKey(userId, room.id)) ?? '');
      final messageAt = room.latestMessageAt;
      if (messageAt != null && readAt != null && messageAt.isBefore(readAt)) {
        await _saveReadMarker(prefs, userId, room.id, messageId, messageAt);
        _unreadRoomIds.remove(room.id);
      } else if (_currentRoom?.id == room.id || room.latestMessageSenderId == userId) {
        await _saveReadMarker(prefs, userId, room.id, messageId, messageAt);
        _unreadRoomIds.remove(room.id);
      } else {
        _unreadRoomIds.add(room.id);
      }
    }
  }

  void _startRoomInboxPolling(String userId) {
    if (_inboxPollTimer != null) return;
    _inboxPollTimer = Timer.periodic(const Duration(seconds: 8), (_) async {
      if (_isRefreshingInbox || _inboxUserId != userId) return;
      _isRefreshingInbox = true;
      try {
        final latest = await _repository.fetchRooms(collegeId: _inboxCollegeId);
        if (latest.isNotEmpty || _rooms.isEmpty) {
          await _updateUnreadRooms(latest, userId);
          _rooms = _sortRooms(latest);
          notifyListeners();
        }
      } catch (_) {
        // Keep the last inbox snapshot visible during transient network errors.
      } finally {
        _isRefreshingInbox = false;
      }
    });
  }

  void stopRoomInboxPolling() {
    _inboxPollTimer?.cancel();
    _inboxPollTimer = null;
  }

  Future<void> markRoomRead(
    String roomId,
    String userId, {
    ChatMessage? latestMessage,
  }) async {
    final room = _rooms.where((r) => r.id == roomId).firstOrNull;
    final prefs = await SharedPreferences.getInstance();
    await _saveReadMarker(
      prefs,
      userId,
      roomId,
      latestMessage?.id ?? room?.latestMessageId,
      latestMessage?.createdAt ?? room?.latestMessageAt,
    );
    _unreadRoomIds.remove(roomId);
    notifyListeners();
  }

  void _mergeLocalReactions(List<ChatMessage> list) {
    _messages = list.map((m) {
      final cached = _localReactions[m.id];
      final userReact = _userReactions[m.id];
      if (cached != null && cached.isNotEmpty) {
        return m.copyWith(
          reactions: Map<String, int>.from(cached),
          userReaction: userReact,
        );
      }
      return m;
    }).toList();
  }

  Future<void> enterRoom(ChatRoom room, {required String userId}) async {
    _currentRoom = room;
    _messages = [];
    _isLoadingMessages = true;
    notifyListeners();

    await _messageSubscription?.cancel();
    _roomPollTimer?.cancel();
    _roomPollTimer = null;

    try {
      // Auto-join member
      await _repository.joinRoom(roomId: room.id, userId: userId);

      // Initial messages fetch
      final fetched = await _repository.fetchRoomMessages(room.id);
      _mergeLocalReactions(fetched);
      if (fetched.isNotEmpty) _updateRoomSummary(fetched.last);
      await markRoomRead(
        room.id,
        userId,
        latestMessage: fetched.isEmpty ? null : fetched.last,
      );
      _isLoadingMessages = false;
      notifyListeners();

      // Firebase ID tokens lack the Supabase Realtime role claim; poll the room.
      final knownMsgIds = fetched.map((m) => m.id).toSet();
      final currentUid = FirebaseAuth.instance.currentUser?.uid;
      _roomPollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
        if (_currentRoom?.id != room.id) return;
        try {
          final latest = await _repository.fetchRoomMessages(room.id);
          bool hasNew = false;
          for (final msg in latest) {
            if (!knownMsgIds.contains(msg.id)) {
              knownMsgIds.add(msg.id);
              hasNew = true;
              if (msg.senderId != currentUid) {
                NotificationService.instance.showSystemNotification(
                  id: ('chat_${msg.id}').hashCode & 0x7fffffff,
                  title: '${room.name}: ${msg.senderName ?? 'Student'}',
                  body: msg.content,
                  isAlert: false,
                  payload: '/community',
                );
              }
            }
          }
          if (hasNew || latest.length != _messages.length) {
            _mergeLocalReactions(latest);
            if (latest.isNotEmpty) {
              _updateRoomSummary(latest.last);
              if (hasNew) {
                await markRoomRead(room.id, userId, latestMessage: latest.last);
              }
            }
            notifyListeners();
          }
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('Error entering room: $e');
      _isLoadingMessages = false;
      notifyListeners();
    }
  }

  Future<bool> sendMessage({
    required String clientAssignedId,
    required String senderId,
    required String content,
    String? replyToId,
  }) async {
    if (_currentRoom == null) return false;

    try {
      final msg = await _repository.sendMessage(
        clientAssignedId: clientAssignedId,
        roomId: _currentRoom!.id,
        senderId: senderId,
        content: content,
        replyToId: replyToId,
      );
      // Immediately append confirmed message so sender sees it without manual refresh
      if (!_messages.any((m) => m.id == msg.id)) {
        _messages = [..._messages, msg];
      }
      _updateRoomSummary(msg);
      await markRoomRead(msg.roomId, senderId, latestMessage: msg);
      final now = DateTime.now();
      if (PointsEngine.isEligibleChatQuestion(content) &&
          (_lastChatPointAt == null ||
              now.difference(_lastChatPointAt!).inSeconds >=
                  PointsEngine.actionCooldownSeconds)) {
        _lastChatPointAt = now;
        SupabaseLeaderboardRepository().awardPoints(
          uid: senderId,
          action: PointActionType.helpfulComment,
          category: LeaderboardType.community,
          idempotencyKey: 'chat_${msg.id}_$senderId',
        );
      }
      return true;
    } catch (e) {
      debugPrint('Failed to send message: $e');
      return false;
    }
  }

  void _updateRoomSummary(ChatMessage message) {
    _rooms = _sortRooms(_rooms.map((room) {
      if (room.id != message.roomId) return room;
      return room.copyWith(
        latestMessageId: message.id,
        latestMessageContent: message.content,
        latestMessageSenderId: message.senderId,
        latestMessageAt: message.createdAt,
      );
    }).toList());
  }

  Future<bool> submitRoomCreation({
    required String requesterId,
    required String name,
    required String category,
    String? description,
    String? collegeId,
    String? branch,
    int? semester,
    String? subjectId,
  }) async {
    try {
      await _repository.submitRoomCreationRequest(
        requesterId: requesterId,
        name: name,
        category: category,
        description: description,
        collegeId: collegeId,
        branch: branch,
        semester: semester,
        subjectId: subjectId,
      );
      return true;
    } catch (e) {
      debugPrint('Error submitting room creation request: $e');
      return false;
    }
  }

  Future<void> toggleReaction({
    required String messageId,
    required String userId,
    required String reactionType,
  }) async {
    final index = _messages.indexWhere((m) => m.id == messageId);
    if (index == -1) return;

    final current = _messages[index];
    final currentMap = Map<String, int>.from(_localReactions[messageId] ?? current.reactions);
    final previousUserReaction = _userReactions[messageId] ?? current.userReaction;

    String? newUserReaction;
    if (previousUserReaction == reactionType) {
      // Toggle off
      final count = (currentMap[reactionType] ?? 1) - 1;
      if (count <= 0) {
        currentMap.remove(reactionType);
      } else {
        currentMap[reactionType] = count;
      }
      newUserReaction = null;
    } else {
      // If user previously reacted with another emoji, decrement that one
      if (previousUserReaction != null) {
        final oldCount = (currentMap[previousUserReaction] ?? 1) - 1;
        if (oldCount <= 0) {
          currentMap.remove(previousUserReaction);
        } else {
          currentMap[previousUserReaction] = oldCount;
        }
      }
      currentMap[reactionType] = (currentMap[reactionType] ?? 0) + 1;
      newUserReaction = reactionType;
    }

    _localReactions[messageId] = currentMap;
    if (newUserReaction != null) {
      _userReactions[messageId] = newUserReaction;
    } else {
      _userReactions.remove(messageId);
    }

    _messages[index] = current.copyWith(
      reactions: currentMap,
      userReaction: newUserReaction,
    );
    notifyListeners();

    try {
      await _repository.toggleReaction(
        messageId: messageId,
        userId: userId,
        reactionType: reactionType,
      );
    } catch (e) {
      debugPrint('Background reaction sync note: $e');
    }
  }

  void leaveCurrentRoom() {
    _roomPollTimer?.cancel();
    _roomPollTimer = null;
    _messageSubscription?.cancel();
    _messageSubscription = null;
    _currentRoom = null;
    _messages = [];
    notifyListeners();
  }

  @override
  void dispose() {
    _inboxPollTimer?.cancel();
    _roomPollTimer?.cancel();
    _messageSubscription?.cancel();
    super.dispose();
  }
}
