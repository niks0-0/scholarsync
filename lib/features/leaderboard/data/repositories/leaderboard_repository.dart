import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/models/leaderboard_models.dart';
import '../../domain/services/points_engine.dart';

abstract class LeaderboardRepository {
  Future<List<LeaderboardEntry>> getLeaderboard({
    required LeaderboardType type,
    required TimeframeFilter timeframe,
    required LeaderboardScope scope,
    String? collegeId,
    String? departmentId,
    String? currentUid,
  });

  Stream<List<LeaderboardEntry>> streamLeaderboard({
    required LeaderboardType type,
    required LeaderboardScope scope,
    String? collegeId,
    String? departmentId,
    String? currentUid,
  });

  Future<LeaderboardEntry?> getUserRank({
    required String uid,
    required LeaderboardType type,
  });

  Future<List<BadgeItem>> getUserBadges(String uid);

  Future<void> awardPoints({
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
  });
}

class SupabaseLeaderboardRepository implements LeaderboardRepository {
  SupabaseLeaderboardRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<List<LeaderboardEntry>> getLeaderboard({
    required LeaderboardType type,
    required TimeframeFilter timeframe,
    required LeaderboardScope scope,
    String? collegeId,
    String? departmentId,
    String? currentUid,
  }) async {
    try {
      // 1. Fetch all real student profiles so 0 RP users are always included
      var profilesQuery = _client.from('profiles').select().eq('role', 'student');
      if (scope == LeaderboardScope.college && collegeId != null && collegeId.isNotEmpty) {
        profilesQuery = profilesQuery.eq('college_id', collegeId);
      } else if (scope == LeaderboardScope.department && departmentId != null && departmentId.isNotEmpty) {
        profilesQuery = profilesQuery.eq('branch', departmentId);
      }
      final List<dynamic> profileRows = await profilesQuery.limit(200);

      // 2. Fetch leaderboard scores for this category & timeframe
      final Map<String, Map<String, dynamic>> scoreByUid = {};
      try {
        if (timeframe == TimeframeFilter.daily ||
            timeframe == TimeframeFilter.weekly ||
            timeframe == TimeframeFilter.monthly) {
          final now = DateTime.now();
          final cutoff = timeframe == TimeframeFilter.daily
              ? DateTime(now.year, now.month, now.day)
              : (timeframe == TimeframeFilter.weekly
                  ? now.subtract(const Duration(days: 7))
                  : now.subtract(const Duration(days: 30)));
          var txQuery = _client
              .from('rp_transactions')
              .select('user_id, points')
              .gte('created_at', cutoff.toIso8601String());
          if (type != LeaderboardType.academic) {
            txQuery = txQuery.eq('category', type.name);
          }
          final List<dynamic> txRows = await txQuery.limit(1000);
          final Map<String, int> totals = {};
          for (final row in txRows) {
            final uid = (row as Map)['user_id']?.toString();
            final pts = (row['points'] as num?)?.toInt() ?? 0;
            if (uid != null && uid.isNotEmpty) {
              totals[uid] = (totals[uid] ?? 0) + pts;
            }
          }
          for (final e in totals.entries) {
            scoreByUid[e.key] = {'user_id': e.key, 'score': e.value};
          }
        } else {
          final List<dynamic> entryRows = await _client
              .from('leaderboard_entries')
              .select()
              .eq('category', type.name)
              .limit(200);
          for (final row in entryRows) {
            final map = Map<String, dynamic>.from(row as Map);
            final uid = map['user_id']?.toString();
            if (uid != null && uid.isNotEmpty) {
              final current = scoreByUid[uid];
              final score = (map['score'] as num?)?.toInt() ?? 0;
              final currentScore = (current?['score'] as num?)?.toInt() ?? -1;
              if (score > currentScore) scoreByUid[uid] = map;
            }
          }
        }
      } catch (e) {
        debugPrint('leaderboard score query note: $e');
      }

      if (profileRows.isNotEmpty) {
        return _mergeProfilesAndScores(
          profileRows: profileRows,
          scoreByUid: scoreByUid,
          currentUid: currentUid,
        );
      }

      // If profiles empty/restricted, fall back to any existing leaderboard_entries
      if (scoreByUid.isNotEmpty) {
        final list = scoreByUid.values.toList()
          ..sort((a, b) => ((b['score'] as num?)?.toInt() ?? 0)
              .compareTo((a['score'] as num?)?.toInt() ?? 0));
        return list.asMap().entries.map((e) {
          final map = Map<String, dynamic>.from(e.value);
          map['rank'] = e.key + 1;
          return LeaderboardEntry.fromJson(map, currentUid: currentUid);
        }).toList();
      }
    } catch (e) {
      debugPrint('SupabaseLeaderboardRepository.getLeaderboard error: $e');
    }

    return [];
  }

  List<LeaderboardEntry> _mergeProfilesAndScores({
    required List<dynamic> profileRows,
    required Map<String, Map<String, dynamic>> scoreByUid,
    String? currentUid,
  }) {
    final merged = <Map<String, dynamic>>[];
    final seenUids = <String>{};
    for (final p in profileRows) {
      final profile = Map<String, dynamic>.from(p as Map);
      final uid = profile['id']?.toString() ?? '';
      if (uid.isEmpty || !seenUids.add(uid)) continue;
      final scoreRow = scoreByUid[uid];
      final score = (scoreRow?['score'] as num?)?.toInt() ?? 0;
      final tier = scoreRow?['badge_tier']?.toString() ?? PointsEngine.calculateBadgeTier(score);
      final badgeTitle = scoreRow?['badge_title']?.toString() ??
          '${tier[0].toUpperCase()}${tier.substring(1)} Scholar';
      final scoreStreak = (scoreRow?['streak_days'] as num?)?.toInt() ?? 0;
      final profileStreak = (profile['active_days'] as num?)?.toInt() ?? 0;
      final streakDays = scoreStreak > 0 ? scoreStreak : profileStreak;
      merged.add({
        'id': scoreRow?['id']?.toString() ?? uid,
        'user_id': uid,
        'display_name': scoreRow?['display_name']?.toString() ??
            profile['full_name']?.toString() ??
            'Scholar',
        'score': score,
        'previous_rank': scoreRow?['previous_rank'],
        'avatar_url': scoreRow?['avatar_url'] ?? profile['avatar_url'],
        'badge_title': badgeTitle,
        'badge_tier': tier,
        'college_name': scoreRow?['college_name'] ?? 'Campus',
        'department_name': scoreRow?['department_name'] ?? profile['branch'] ?? 'General',
        'semester': scoreRow?['semester'] ?? profile['semester'] ?? 1,
        'streak_days': streakDays,
      });
    }

    merged.sort((a, b) {
      final cmp = ((b['score'] as num).toInt()).compareTo((a['score'] as num).toInt());
      if (cmp != 0) return cmp;
      return (a['display_name'] as String).compareTo(b['display_name'] as String);
    });

    return merged.asMap().entries.map((e) {
      final map = e.value;
      map['rank'] = e.key + 1;
      return LeaderboardEntry.fromJson(map, currentUid: currentUid);
    }).toList();
  }

  @override
  Stream<List<LeaderboardEntry>> streamLeaderboard({
    required LeaderboardType type,
    required LeaderboardScope scope,
    String? collegeId,
    String? departmentId,
    String? currentUid,
  }) {
    return _client
        .from('leaderboard_entries')
        .stream(primaryKey: ['id'])
        .eq('category', type.name)
        .order('score', ascending: false)
        .map((rows) {
      var filtered = rows;
      if (scope == LeaderboardScope.college && collegeId != null && collegeId.isNotEmpty) {
        filtered = filtered.where((r) => r['college_id']?.toString() == collegeId).toList();
      } else if (scope == LeaderboardScope.department && departmentId != null && departmentId.isNotEmpty) {
        filtered = filtered
            .where((r) =>
                r['department_id']?.toString() == departmentId ||
                r['department_name']?.toString() == departmentId)
            .toList();
      }

      final byUserId = <String, Map<String, dynamic>>{};
      for (final row in filtered) {
        final uid = row['user_id']?.toString() ?? '';
        if (uid.isEmpty) continue;
        final current = byUserId[uid];
        final score = (row['score'] as num?)?.toInt() ?? 0;
        final currentScore = (current?['score'] as num?)?.toInt() ?? -1;
        if (score > currentScore) {
          byUserId[uid] = Map<String, dynamic>.from(row);
        }
      }

      final uniqueRows = byUserId.values.toList()
        ..sort((a, b) => ((b['score'] as num?)?.toInt() ?? 0)
            .compareTo((a['score'] as num?)?.toInt() ?? 0));
      return uniqueRows.take(50).toList().asMap().entries.map((e) {
        final map = Map<String, dynamic>.from(e.value);
        map['rank'] = e.key + 1;
        return LeaderboardEntry.fromJson(map, currentUid: currentUid);
      }).toList();
    });
  }

  @override
  Future<void> awardPoints({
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
    final pts = PointsEngine.getPointsFor(action);
    if (pts <= 0 || uid.isEmpty) return;

    try {
      // 1. Anti-cheat: Daily cap check (500 RP/day)
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();
      try {
        final List<dynamic> todayRows = await _client
            .from('rp_transactions')
            .select('points')
            .eq('user_id', uid)
            .gte('created_at', todayStart);
        final todayTotal = todayRows.fold<int>(
          0,
          (sum, r) => sum + ((r as Map)['points'] as num? ?? 0).toInt(),
        );
        if (todayTotal >= PointsEngine.dailyPointCap) {
          debugPrint('Daily RP cap (${PointsEngine.dailyPointCap}) reached.');
          return;
        }
      } catch (_) {}

      // 2. Anti-cheat: Idempotency ledger insert
      try {
        await _client.from('rp_transactions').insert({
          'user_id': uid,
          'category': category.name,
          'action_type': action.name,
          'points': pts,
          if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
        });
      } on PostgrestException catch (e) {
        if (e.code == '23505') {
          // Duplicate idempotency_key -> already awarded
          return;
        }
      } catch (_) {}

      // 3. Resolve profile info if not provided
      String resolvedName = displayName ?? 'Scholar';
      String? resolvedCollegeId = collegeId;
      String? resolvedDept = departmentName;
      int? resolvedSem = semester;
      String? resolvedAvatar = avatarUrl;
      int resolvedStreak = 1;
      try {
        final p = await _client.from('profiles').select().eq('id', uid).maybeSingle();
        if (p != null) {
          if (displayName == null || displayName.isEmpty) {
            resolvedName = p['full_name']?.toString() ?? resolvedName;
          }
          resolvedCollegeId ??= p['college_id']?.toString();
          resolvedDept ??= p['branch']?.toString();
          resolvedSem ??= (p['semester'] as num?)?.toInt();
          resolvedAvatar ??= p['avatar_url']?.toString();
          final activeDays = (p['active_days'] as num?)?.toInt() ?? 0;
          if (activeDays > 0) resolvedStreak = activeDays;
        }
      } catch (_) {}

      // 4. Upsert category entry AND overall Academic entry
      final categoriesToUpdate = <LeaderboardType>{
        category,
        if (category != LeaderboardType.academic) LeaderboardType.academic,
      };
      for (final cat in categoriesToUpdate) {
        final List<dynamic> existingRows = await _client
            .from('leaderboard_entries')
            .select()
            .eq('user_id', uid)
            .eq('category', cat.name)
            .order('updated_at', ascending: false)
            .limit(200);
        Map<String, dynamic>? existing;
        for (final row in existingRows) {
          final candidate = Map<String, dynamic>.from(row as Map);
          if (existing == null ||
              ((candidate['score'] as num?)?.toInt() ?? 0) >
                  ((existing['score'] as num?)?.toInt() ?? 0)) {
            existing = candidate;
          }
        }

        final currentScore = (existing?['score'] as num?)?.toInt() ?? 0;
        final newScore = currentScore + pts;
        final tierName = PointsEngine.calculateBadgeTier(newScore);
        final badgeTitle = '${tierName[0].toUpperCase()}${tierName.substring(1)} Scholar';

        final payload = <String, dynamic>{
          'user_id': uid,
          'category': cat.name,
          'display_name': resolvedName,
          'score': newScore,
          'badge_tier': tierName,
          'badge_title': badgeTitle,
          if (resolvedCollegeId != null) 'college_id': resolvedCollegeId,
          if (collegeName != null) 'college_name': collegeName,
          if (resolvedDept != null) 'department_name': resolvedDept,
          if (resolvedSem != null) 'semester': resolvedSem,
          if (resolvedAvatar != null) 'avatar_url': resolvedAvatar,
          'streak_days': resolvedStreak,
          'updated_at': DateTime.now().toIso8601String(),
        };

        if (existing != null && existing['id'] != null) {
          await _client
              .from('leaderboard_entries')
              .update(payload)
              .eq('id', existing['id']);
        } else {
          await _client.from('leaderboard_entries').insert(payload);
        }
      }
    } catch (e) {
      debugPrint('SupabaseLeaderboardRepository.awardPoints error: $e');
    }
  }

  @override
  Future<LeaderboardEntry?> getUserRank({
    required String uid,
    required LeaderboardType type,
  }) async {
    try {
      final all = await getLeaderboard(
        type: type,
        timeframe: TimeframeFilter.allTime,
        scope: LeaderboardScope.global,
        currentUid: uid,
      );
      for (final entry in all) {
        if (entry.userId == uid) return entry;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<BadgeItem>> getUserBadges(String uid) async {
    try {
      final response = await _client
          .from('user_badges')
          .select('*, badges(*)')
          .eq('user_id', uid);

      final list = (response as List<dynamic>).map((e) {
        final row = Map<String, dynamic>.from(e as Map);
        final badge = Map<String, dynamic>.from(row['badges'] as Map? ?? {});
        badge['date_earned'] = row['date_earned'];
        return BadgeItem.fromJson(badge);
      }).toList();

      if (list.isNotEmpty) return list;
    } catch (_) {}

    return const [];
  }

  List<LeaderboardEntry> _generateMockLeaderboard(
    LeaderboardType type,
    String? currentUid,
  ) {
    return [
      const LeaderboardEntry(
        id: 'u1',
        userId: 'uid_1',
        displayName: 'Aarav Sharma',
        score: 3840,
        rank: 1,
        previousRank: 1,
        badgeTitle: 'Legend',
        badgeTier: BadgeTier.legend,
        collegeName: 'MIT Engineering',
        departmentName: 'Computer Science',
        semester: 6,
        streakDays: 45,
      ),
      const LeaderboardEntry(
        id: 'u2',
        userId: 'uid_2',
        displayName: 'Ananya Iyer',
        score: 3410,
        rank: 2,
        previousRank: 3,
        badgeTitle: 'Diamond Scholar',
        badgeTier: BadgeTier.diamond,
        collegeName: 'MIT Engineering',
        departmentName: 'Information Technology',
        semester: 4,
        streakDays: 32,
      ),
      const LeaderboardEntry(
        id: 'u3',
        userId: 'uid_3',
        displayName: 'Rohan Verma',
        score: 2980,
        rank: 3,
        previousRank: 2,
        badgeTitle: 'Platinum Scholar',
        badgeTier: BadgeTier.platinum,
        collegeName: 'National Institute',
        departmentName: 'Electronics',
        semester: 4,
        streakDays: 28,
      ),
      LeaderboardEntry(
        id: 'u_curr',
        userId: currentUid ?? 'my_uid',
        displayName: 'You (Scholar)',
        score: 1850,
        rank: 4,
        previousRank: 6,
        badgeTitle: 'Gold Scholar',
        badgeTier: BadgeTier.gold,
        collegeName: 'MIT Engineering',
        departmentName: 'Computer Science',
        semester: 4,
        streakDays: 14,
        isCurrentUser: true,
      ),
      const LeaderboardEntry(
        id: 'u5',
        userId: 'uid_5',
        displayName: 'Sneha Patel',
        score: 1620,
        rank: 5,
        previousRank: 4,
        badgeTitle: 'Gold Scholar',
        badgeTier: BadgeTier.gold,
        collegeName: 'State Tech',
        departmentName: 'Data Science',
        semester: 2,
        streakDays: 12,
      ),
      const LeaderboardEntry(
        id: 'u6',
        userId: 'uid_6',
        displayName: 'Vikram Mehta',
        score: 1490,
        rank: 6,
        previousRank: 7,
        badgeTitle: 'Silver Scholar',
        badgeTier: BadgeTier.silver,
        collegeName: 'MIT Engineering',
        departmentName: 'Mechanical',
        semester: 6,
        streakDays: 9,
      ),
      const LeaderboardEntry(
        id: 'u7',
        userId: 'uid_7',
        displayName: 'Pooja Nair',
        score: 1310,
        rank: 7,
        previousRank: 8,
        badgeTitle: 'Silver Scholar',
        badgeTier: BadgeTier.silver,
        collegeName: 'City College',
        departmentName: 'Civil',
        semester: 4,
        streakDays: 7,
      ),
    ];
  }
}
