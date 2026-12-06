import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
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
  final Map<String, Map<String, int>> _localReactions = {};
  final Map<String, String> _userReactions = {};
  DateTime? _lastChatPointAt;

  List<ChatRoom> get rooms => _rooms;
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

  Future<void> loadRooms({String? collegeId}) async {
    _isLoadingRooms = true;
    _roomError = null;
    notifyListeners();

    try {
      _rooms = await _repository.fetchRooms(
        category: _selectedCategory,
        collegeId: collegeId,
      );
    } catch (e) {
      _roomError = e.toString();
    } finally {
      _isLoadingRooms = false;
      notifyListeners();
    }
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
        notifyListeners();
      }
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
    _roomPollTimer?.cancel();
    _messageSubscription?.cancel();
    super.dispose();
  }
}
