import 'dart:async';
import 'package:flutter/material.dart';
import '../domain/models/leaderboard_models.dart';
import '../domain/services/points_engine.dart';
import '../data/repositories/leaderboard_repository.dart';

class LeaderboardProvider extends ChangeNotifier {
  LeaderboardProvider({LeaderboardRepository? repository})
      : _repository = repository ?? SupabaseLeaderboardRepository();

  final LeaderboardRepository _repository;

  LeaderboardType _selectedType = LeaderboardType.academic;
  TimeframeFilter _selectedTimeframe = TimeframeFilter.weekly;
  LeaderboardScope _selectedScope = LeaderboardScope.global;
  String _searchQuery = '';
  bool _isLoading = false;
  String? _errorMessage;

  List<LeaderboardEntry> _entries = [];
  LeaderboardEntry? _currentUserEntry;
  List<BadgeItem> _userBadges = [];
  StreamSubscription<List<LeaderboardEntry>>? _leaderboardSub;
  Timer? _pollTimer;
  final Map<PointActionType, DateTime> _lastActionTime = {};

  // Getters
  LeaderboardType get selectedType => _selectedType;
  TimeframeFilter get selectedTimeframe => _selectedTimeframe;
  LeaderboardScope get selectedScope => _selectedScope;
  String get searchQuery => _searchQuery;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  List<LeaderboardEntry> get entries => _entries;
  LeaderboardEntry? get currentUserEntry => _currentUserEntry;
  List<BadgeItem> get userBadges => _userBadges;

  List<LeaderboardEntry> get filteredEntries {
    if (_searchQuery.trim().isEmpty) return _entries;
    final q = _searchQuery.toLowerCase();
    return _entries.where((e) {
      return e.displayName.toLowerCase().contains(q) ||
          e.departmentName.toLowerCase().contains(q) ||
          e.collegeName.toLowerCase().contains(q);
    }).toList();
  }

  List<LeaderboardEntry> get podiumEntries {
    final list = filteredEntries;
    if (list.length < 3) return list;
    return list.sublist(0, 3);
  }

  List<LeaderboardEntry> get restOfEntries {
    final list = filteredEntries;
    if (list.length <= 3) return [];
    return list.sublist(3);
  }

  Future<void> loadLeaderboard({
    String? currentUid,
    String? collegeId,
    String? departmentId,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await _repository.getLeaderboard(
        type: _selectedType,
        timeframe: _selectedTimeframe,
        scope: _selectedScope,
        collegeId: collegeId,
        departmentId: departmentId,
        currentUid: currentUid,
      );
      _entries = results;

      if (currentUid != null) {
        _currentUserEntry = await _repository.getUserRank(
          uid: currentUid,
          type: _selectedType,
        );
        _userBadges = await _repository.getUserBadges(currentUid);
      }

      // Subscribe to live Realtime updates on leaderboard_entries
      await _leaderboardSub?.cancel();
      _leaderboardSub = _repository
          .streamLeaderboard(
            type: _selectedType,
            scope: _selectedScope,
            collegeId: collegeId,
            departmentId: departmentId,
            currentUid: currentUid,
          )
          .listen(
            (_) async {
              final merged = await _repository.getLeaderboard(
                type: _selectedType,
                timeframe: _selectedTimeframe,
                scope: _selectedScope,
                collegeId: collegeId,
                departmentId: departmentId,
                currentUid: currentUid,
              );
              if (merged.isNotEmpty) {
                _entries = merged;
                if (currentUid != null) {
                  for (final entry in merged) {
                    if (entry.userId == currentUid) {
                      _currentUserEntry = entry;
                      break;
                    }
                  }
                }
                notifyListeners();
              }
            },
            onError: (e) {
              debugPrint('Leaderboard stream fallback to polling: $e');
              _leaderboardSub?.cancel();
              _leaderboardSub = null;
              _pollTimer ??= Timer.periodic(const Duration(seconds: 12), (_) async {
                try {
                  final latest = await _repository.getLeaderboard(
                    type: _selectedType,
                    timeframe: _selectedTimeframe,
                    scope: _selectedScope,
                    collegeId: collegeId,
                    departmentId: departmentId,
                    currentUid: currentUid,
                  );
                  if (latest.isNotEmpty) {
                    _entries = latest;
                    if (currentUid != null) {
                      for (final entry in latest) {
                        if (entry.userId == currentUid) {
                          _currentUserEntry = entry;
                          break;
                        }
                      }
                    }
                    notifyListeners();
                  }
                } catch (_) {}
              });
            },
          );
    } catch (e) {
      _errorMessage = 'Failed to load leaderboard: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Awards gamification points to [uid] with anti-cheat cooldown enforcement.
  Future<void> recordPoints({
    required String uid,
    String? displayName,
    required PointActionType action,
    LeaderboardType category = LeaderboardType.academic,
    String? idempotencyKey,
    String? collegeId,
    String? collegeName,
    String? departmentName,
    int? semester,
    String? avatarUrl,
  }) async {
    final now = DateTime.now();
    final last = _lastActionTime[action];
    if (last != null &&
        now.difference(last).inSeconds < PointsEngine.actionCooldownSeconds) {
      return;
    }
    _lastActionTime[action] = now;
    await _repository.awardPoints(
      uid: uid,
      displayName: displayName,
      action: action,
      category: category,
      idempotencyKey: idempotencyKey,
      collegeId: collegeId,
      collegeName: collegeName,
      departmentName: departmentName,
      semester: semester,
      avatarUrl: avatarUrl,
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _leaderboardSub?.cancel();
    super.dispose();
  }

  void setType(LeaderboardType type, {String? currentUid}) {
    if (_selectedType == type) return;
    _selectedType = type;
    loadLeaderboard(currentUid: currentUid);
  }

  void setTimeframe(TimeframeFilter timeframe, {String? currentUid}) {
    if (_selectedTimeframe == timeframe) return;
    _selectedTimeframe = timeframe;
    loadLeaderboard(currentUid: currentUid);
  }

  void setScope(LeaderboardScope scope, {String? currentUid}) {
    if (_selectedScope == scope) return;
    _selectedScope = scope;
    loadLeaderboard(currentUid: currentUid);
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }
}
