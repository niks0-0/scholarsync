import 'package:flutter/foundation.dart';
import 'package:scholarsync/core/services/supabase_service.dart';
import 'package:scholarsync/features/academic_catalog/domain/models/subject.dart';
import 'package:scholarsync/features/leaderboard/data/repositories/leaderboard_repository.dart';
import 'package:scholarsync/features/leaderboard/domain/models/leaderboard_models.dart';
import 'package:scholarsync/features/leaderboard/domain/services/points_engine.dart';
import 'package:scholarsync/features/profile/domain/models/college.dart';
import 'package:scholarsync/features/profile/domain/models/user_profile.dart';
import 'package:scholarsync/features/profile/domain/models/user_role.dart';
import '../../domain/models/admin_analytics.dart';
import '../../domain/models/announcement.dart';
import '../../domain/models/study_note.dart';
import '../../domain/models/moderation_report.dart';
import '../../domain/models/audit_log_entry.dart';
import '../../domain/models/chat_room.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/academic_calendar_event.dart';
import '../../domain/models/campus_event.dart';
import '../../domain/models/marketplace_listing.dart';
import '../../domain/models/student_club.dart';
import '../../domain/models/community_post.dart';
import '../../domain/models/moderation_context.dart';
import '../../domain/models/chat_member.dart';
import '../../domain/repositories/admin_repository.dart';

/// Supabase PostgREST & RPC implementation of [AdminRepository].
class SupabaseAdminRepository implements AdminRepository {
  const SupabaseAdminRepository();

  @override
  Future<AdminAnalytics> fetchAnalyticsSummary() async {
    try {
      final client = SupabaseService.instance.client;

      // 1. Attempt high-performance RPC function if provisioned
      try {
        final dynamic res = await client.rpc('get_admin_master_analytics');
        if (res != null && res is Map<String, dynamic>) {
          return AdminAnalytics.fromJson(res);
        }
      } catch (rpcErr) {
        debugPrint('Supabase get_admin_master_analytics RPC unavailable ($rpcErr), using live table counts.');
      }

      // 2. Resilient manual counts from live tables
      int totalStudents = 0;
      int totalSubjects = 0;
      int totalColleges = 0;
      int totalAnnouncements = 0;
      final Map<String, int> branchCounts = {};
      final Map<int, int> semesterCounts = {};
      List<UserProfile> recentProfiles = [];

      try {
        final studentsRes = await client
            .from('profiles')
            .select('id, branch, semester, role')
            .neq('is_deleted', true);
        final List<dynamic> studentsList = (studentsRes as List).where((s) {
          final role = s['role'] as String?;
          return role != 'admin' && role != 'super_admin';
        }).toList();
        totalStudents = studentsList.length;
        for (final s in studentsList) {
          final b = (s['branch'] as String?)?.trim();
          if (b != null && b.isNotEmpty) {
            branchCounts[b] = (branchCounts[b] ?? 0) + 1;
          }
          final sem = s['semester'] as int?;
          if (sem != null && sem > 0) {
            semesterCounts[sem] = (semesterCounts[sem] ?? 0) + 1;
          }
        }
      } catch (e) {
        debugPrint('Supabase fetch students count note: $e');
      }

      try {
        final subjectsRes = await client.from('subjects').select('id');
        totalSubjects = (subjectsRes as List).length;
      } catch (e) {
        debugPrint('Supabase fetch subjects count note: $e');
      }

      try {
        final collegesRes = await client.from('colleges').select('id');
        totalColleges = (collegesRes as List).length;
      } catch (e) {
        debugPrint('Supabase fetch colleges count note: $e');
      }

      try {
        final announcementsRes = await client.from('announcements').select('id');
        totalAnnouncements = (announcementsRes as List).length;
      } catch (e) {
        debugPrint('Supabase fetch announcements count note: $e');
      }

      try {
        final List<dynamic> recentRes = await client
            .from('profiles')
            .select()
            .order('created_at', ascending: false)
            .limit(10);

        recentProfiles = recentRes
            .map((json) => UserProfile.fromJson(json as Map<String, dynamic>))
            .where((p) => !p.role.isAdmin)
            .toList();
      } catch (e) {
        debugPrint('Supabase fetch recent profiles note: $e');
      }

      int pendingNotes = 0;
      int pendingReports = 0;

      try {
        final notesRes = await client.from('notes').select('id').eq('status', 'pending').eq('is_deleted', false);
        pendingNotes = (notesRes as List).length;
      } catch (e) {
        debugPrint('Supabase fetch pending notes count note: $e');
      }

      try {
        final reportsRes = await client.from('moderation_reports').select('id').eq('status', 'pending');
        pendingReports = (reportsRes as List).length;
      } catch (e) {
        debugPrint('Supabase fetch pending reports count note: $e');
      }

      return AdminAnalytics(
        totalStudents: totalStudents,
        activeStudents: totalStudents,
        totalSubjects: totalSubjects,
        totalColleges: totalColleges,
        totalAnnouncements: totalAnnouncements,
        pendingNotes: pendingNotes,
        pendingReports: pendingReports,
        studentsByBranch: branchCounts,
        studentsBySemester: semesterCounts,
        recentRegistrations: recentProfiles,
      );
    } catch (e) {
      debugPrint('Error fetching admin analytics: $e');
      return const AdminAnalytics();
    }
  }

  @override
  Future<List<Subject>> fetchAllSubjects({
    String? branch,
    int? semester,
    String? query,
  }) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('subjects').select().eq('is_deleted', false);

      if (branch != null && branch.isNotEmpty) {
        req = req.eq('branch', branch);
      }
      if (semester != null && semester > 0) {
        req = req.eq('semester', semester);
      }
      if (query != null && query.trim().isNotEmpty) {
        final q = '%${query.trim()}%';
        req = req.or('subject_name.ilike.$q,subject_code.ilike.$q,short_name.ilike.$q');
      }

      final List<dynamic> res = await req.order('semester').order('display_order');
      return res.map((json) => Subject.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching all subjects: $e');
      return [];
    }
  }

  @override
  Future<Subject> createSubject(Subject subject) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = subject.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }

      final res = await client.from('subjects').insert(payload).select().single();
      return Subject.fromJson(res);
    } catch (e) {
      debugPrint('Error creating subject: $e');
      rethrow;
    }
  }

  @override
  Future<Subject> updateSubject(Subject subject) async {
    try {
      final client = SupabaseService.instance.client;
      final res = await client
          .from('subjects')
          .update(subject.toJson())
          .eq('id', subject.id)
          .select()
          .single();
      return Subject.fromJson(res);
    } catch (e) {
      debugPrint('Error updating subject: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteSubject(String subjectId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('subjects').update({'is_deleted': true, 'deleted_at': DateTime.now().toIso8601String()}).eq('id', subjectId);
    } catch (e) {
      debugPrint('Error deleting subject: $e');
      rethrow;
    }
  }

  @override
  Future<List<College>> fetchAllColleges() async {
    try {
      final client = SupabaseService.instance.client;
      final List<dynamic> res = await client.from('colleges').select().eq('is_deleted', false).order('name');
      return res.map((json) => College.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching colleges: $e');
      return [];
    }
  }

  @override
  Future<College> createCollege(College college) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = college.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }

      final res = await client.from('colleges').insert(payload).select().single();
      return College.fromJson(res);
    } catch (e) {
      debugPrint('Error creating college: $e');
      rethrow;
    }
  }

  @override
  Future<College> updateCollege(College college) async {
    try {
      final client = SupabaseService.instance.client;
      final res = await client
          .from('colleges')
          .update(college.toJson())
          .eq('id', college.id)
          .select()
          .single();
      return College.fromJson(res);
    } catch (e) {
      debugPrint('Error updating college: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteCollege(String collegeId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('colleges').update({'is_deleted': true, 'deleted_at': DateTime.now().toIso8601String()}).eq('id', collegeId);
    } catch (e) {
      debugPrint('Error deleting college: $e');
      rethrow;
    }
  }

  @override
  Future<List<Announcement>> fetchAnnouncements() async {
    try {
      final client = SupabaseService.instance.client;
      final List<dynamic> res =
          await client.from('announcements').select().eq('is_deleted', false).order('created_at', ascending: false);
      return res.map((json) => Announcement.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching announcements: $e');
      return [];
    }
  }

  @override
  Future<Announcement> publishAnnouncement(Announcement announcement) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = announcement.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      payload.removeWhere((_, v) => v == null);

      final res = await client.from('announcements').insert(payload).select().single();
      final created = Announcement.fromJson(res);

      // Fan out to student notifications table for live Notification Center & in-app alerts
      try {
        var studentQuery = client.from('profiles').select('id').eq('role', 'student');
        if (announcement.targetBranch != null && announcement.targetBranch!.isNotEmpty) {
          studentQuery = studentQuery.eq('branch', announcement.targetBranch!);
        }
        final List<dynamic> targets = await studentQuery.limit(500);
        if (targets.isNotEmpty) {
          final rows = targets
              .map((t) => {
                    'user_id': (t as Map)['id']?.toString(),
                    'title': created.title,
                    'body': created.content,
                    'module': 'admin',
                    'priority': created.isUrgent ? 'high' : 'normal',
                    'is_read': false,
                  })
              .where((r) => r['user_id'] != null)
              .toList();
          if (rows.isNotEmpty) {
            await client.from('notifications').insert(rows);
          }
        }
      } catch (e) {
        debugPrint('Announcement notification fan-out note: $e');
      }

      // Best-effort Edge Function push broadcast to FCM tokens in user_devices
      try {
        await client.functions.invoke(
          'send-push-notification',
          body: {
            'title': created.title,
            'body': created.content,
            'target_branch': created.targetBranch,
            'is_urgent': created.isUrgent,
          },
        );
      } catch (_) {}

      return created;
    } catch (e) {
      debugPrint('Error publishing announcement: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteAnnouncement(String announcementId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('announcements').update({'is_deleted': true, 'deleted_at': DateTime.now().toIso8601String()}).eq('id', announcementId);
    } catch (e) {
      debugPrint('Error deleting announcement: $e');
      rethrow;
    }
  }

  @override
  Future<List<UserProfile>> fetchStudents({
    String? collegeId,
    String? branch,
    int? semester,
    String? query,
  }) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('profiles').select().neq('is_deleted', true);

      if (collegeId != null && collegeId.isNotEmpty) {
        req = req.eq('college_id', collegeId);
      }
      if (branch != null && branch.isNotEmpty) {
        req = req.eq('branch', branch);
      }
      if (semester != null && semester > 0) {
        req = req.eq('semester', semester);
      }
      if (query != null && query.trim().isNotEmpty) {
        final q = '%${query.trim()}%';
        req = req.or('full_name.ilike.$q,email.ilike.$q,roll_number.ilike.$q,enrollment_number.ilike.$q');
      }

      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) => UserProfile.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching students: $e');
      return [];
    }
  }

  @override
  Future<void> updateUserRole(String userId, UserRole newRole) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('profiles').update({'role': newRole.toDbValue()}).eq('id', userId);
    } catch (e) {
      debugPrint('Error updating user role: $e');
      rethrow;
    }
  }

  @override
  Future<void> updateStudentVerificationStatus(String userId, String status) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('profiles').update({'verification_status': status}).eq('id', userId);
    } catch (e) {
      debugPrint('Error updating student verification status: $e');
      rethrow;
    }
  }

  @override
  Future<void> toggleUserSuspension(String userId, bool isSuspended, {String? reason}) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('profiles').update({
        'is_suspended': isSuspended,
        'suspension_reason': isSuspended ? reason : null,
      }).eq('id', userId);
    } catch (e) {
      debugPrint('Error toggling suspension: $e');
      rethrow;
    }
  }

  @override
  Future<UserProfile> createStudentProfile(UserProfile profile) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = profile.toDbMap();
      final res = await client.from('profiles').upsert(payload, onConflict: 'id').select().single();
      return UserProfile.fromJson(res);
    } catch (e) {
      debugPrint('Error creating student profile: $e');
      return profile;
    }
  }

  @override
  Future<UserProfile> updateStudentProfile(UserProfile profile) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = profile.toDbMap();
      final res = await client
          .from('profiles')
          .update(payload)
          .eq('id', profile.id)
          .select()
          .single();
      return UserProfile.fromJson(res);
    } catch (e) {
      debugPrint('Error updating student profile in db: $e');
      return profile;
    }
  }

  @override
  Future<void> deleteStudentProfile(String userId) async {
    final client = SupabaseService.instance.client;
    // Clean up child references that have FK to profiles(id)
    final childTables = [
      ('notifications', 'user_id'),
      ('user_devices', 'user_id'),
      ('rp_transactions', 'user_id'),
      ('leaderboard_entries', 'user_id'),
      ('attendance_records', 'user_id'),
      ('timetable_entries', 'user_id'),
      ('saved_resources', 'user_id'),
      ('chat_room_members', 'user_id'),
      ('notes', 'uploader_id'),
    ];
    for (final (table, col) in childTables) {
      try {
        await client.from(table).delete().eq(col, userId);
      } catch (_) {}
    }

    try {
      await client.from('profiles').delete().eq('id', userId);
      return;
    } catch (e) {
      debugPrint('Hard delete failed; trying soft delete: $e');
    }

    // Soft-delete fallback; rethrow if this also fails so UI never fakes success
    await client.from('profiles').update({
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
    }).eq('id', userId);
  }


  @override
  Future<List<StudyNote>> fetchNotes({String? status, String? query}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('notes').select('*, profiles(full_name), subjects(subject_name)').eq('is_deleted', false);

      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      if (query != null && query.trim().isNotEmpty) {
        final q = '%${query.trim()}%';
        req = req.or('title.ilike.$q,description.ilike.$q');
      }

      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) => StudyNote.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching notes: $e');
      return [];
    }
  }

  @override
  Future<StudyNote> createStudyNote(StudyNote note) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = note.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('notes').insert(payload).select('*, profiles(full_name), subjects(subject_name)').single();
      return StudyNote.fromJson(res);
    } catch (e) {
      debugPrint('Error creating study note: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteStudyNote(String noteId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('notes').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', noteId);
    } catch (e) {
      debugPrint('Error deleting note: $e');
      rethrow;
    }
  }

  @override
  Future<void> moderateNote(String noteId, String targetStatus, {String? reason}) async {
    try {
      final client = SupabaseService.instance.client;
      final noteRow = await client
          .from('notes')
          .select('uploader_id, title')
          .eq('id', noteId)
          .maybeSingle();

      await client.from('notes').update({
        'status': targetStatus,
        'rejection_reason': targetStatus == 'rejected' ? reason : null,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', noteId);

      final uploaderId = noteRow?['uploader_id']?.toString();
      final noteTitle = noteRow?['title']?.toString() ?? 'Study Note';
      if (uploaderId != null && uploaderId.isNotEmpty) {
        if (targetStatus == 'approved') {
          await SupabaseLeaderboardRepository().awardPoints(
            uid: uploaderId,
            action: PointActionType.verifiedNotesBonus,
            category: LeaderboardType.notes,
            idempotencyKey: 'note_verified_$noteId',
          );
          await client.from('notifications').insert({
            'user_id': uploaderId,
            'title': 'Note Approved! +40 RP 🎉',
            'body': '"$noteTitle" has been verified by Admin.',
            'module': 'resource',
            'priority': 'normal',
            'is_read': false,
          });
        } else if (targetStatus == 'rejected') {
          await client.from('notifications').insert({
            'user_id': uploaderId,
            'title': 'Note Review Update',
            'body': '"$noteTitle" was not approved${reason != null && reason.isNotEmpty ? ': $reason' : '.'}',
            'module': 'resource',
            'priority': 'high',
            'is_read': false,
          });
        }
      }
    } catch (e) {
      debugPrint('Error moderating note: $e');
      rethrow;
    }
  }

  @override
  Future<int> bulkModerateNotes(List<String> noteIds, String targetStatus, {String? reason}) async {
    try {
      final client = SupabaseService.instance.client;
      try {
        final dynamic res = await client.rpc('bulk_moderate_notes', params: {
          'note_ids': noteIds,
          'target_status': targetStatus,
          'reason': reason,
        });
        return (res as num?)?.toInt() ?? noteIds.length;
      } catch (rpcErr) {
        debugPrint('bulk_moderate_notes RPC fallback ($rpcErr)');
        await client.from('notes').update({
          'status': targetStatus,
          'rejection_reason': targetStatus == 'rejected' ? reason : null,
          'updated_at': DateTime.now().toIso8601String(),
        }).inFilter('id', noteIds);
        return noteIds.length;
      }
    } catch (e) {
      debugPrint('Error in bulkModerateNotes: $e');
      rethrow;
    }
  }

  @override
  Future<List<ModerationReport>> fetchModerationReports({String? status, String? entityType}) async {
    final client = SupabaseService.instance.client;
    try {
      var req = client
          .from('moderation_reports')
          .select('*, reporter:profiles!reporter_id(full_name), reported_user:profiles!reported_user_id(full_name)');
      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      if (entityType != null && entityType.isNotEmpty) {
        req = req.eq('entity_type', entityType);
      }
      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) => ModerationReport.fromJson(json as Map<String, dynamic>)).toList();
    } catch (_) {
      // Fallback without FK join if foreign key names differ in schema.
      try {
        var req = client.from('moderation_reports').select();
        if (status != null && status.isNotEmpty) {
          req = req.eq('status', status);
        }
        if (entityType != null && entityType.isNotEmpty) {
          req = req.eq('entity_type', entityType);
        }
        final List<dynamic> res = await req.order('created_at', ascending: false);
        return res.map((json) => ModerationReport.fromJson(json as Map<String, dynamic>)).toList();
      } catch (e) {
        debugPrint('Error fetching moderation reports: $e');
        return [];
      }
    }
  }

  @override
  Future<ModerationContext> fetchReportContext(String reportId, {int contextCount = 3}) async {
    try {
      final client = SupabaseService.instance.client;
      final dynamic res = await client.rpc('get_reported_message_context', params: {
        'p_report_id': reportId,
        'p_context_count': contextCount,
      });
      return ModerationContext.fromJson(Map<String, dynamic>.from(res as Map));
    } catch (e) {
      debugPrint('Error fetching report context: $e');
      rethrow;
    }
  }

  @override
  Future<bool> moderateUser({
    required String userId,
    required String action,
    int? durationMinutes,
    required String reason,
    String? roomId,
  }) async {
    try {
      final client = SupabaseService.instance.client;
      final adminId = client.auth.currentUser?.id ?? 'SQJRGQZkujOAIfFEetfaqPqtHbL2';
      final dynamic res = await client.rpc('admin_moderate_user', params: {
        'p_user_id': userId,
        'p_admin_id': adminId,
        'p_action': action,
        'p_duration_minutes': durationMinutes,
        'p_reason': reason,
        'p_room_id': roomId,
      });
      return res != null;
    } catch (e) {
      debugPrint('Error moderating user: $e');
      rethrow;
    }
  }

  @override
  Future<bool> moderateMessage({
    required String messageId,
    required String action,
    required String reason,
  }) async {
    try {
      final client = SupabaseService.instance.client;
      final adminId = client.auth.currentUser?.id ?? 'SQJRGQZkujOAIfFEetfaqPqtHbL2';
      try {
        final dynamic res = await client.rpc('admin_moderate_message', params: {
          'p_message_id': messageId,
          'p_admin_id': adminId,
          'p_action': action,
          'p_reason': reason,
        });
        return res != null;
      } catch (rpcErr) {
        debugPrint('admin_moderate_message RPC not found or failed ($rpcErr), applying direct update.');
        await client.from('chat_messages').update({
          'status': 'removed',
          'removed_by': adminId,
          'removed_reason': reason,
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('id', messageId);
        return true;
      }
    } catch (e) {
      debugPrint('Error moderating message: $e');
      rethrow;
    }
  }

  @override
  Future<bool> resolveModerationReport(String reportId, String action, String notes) async {
    try {
      final client = SupabaseService.instance.client;
      try {
        final dynamic res = await client.rpc('resolve_moderation_report', params: {
          'p_report_id': reportId,
          'p_resolution_action': action,
          'p_resolution_notes': notes,
        });
        if (res == true) return true;
      } catch (rpcErr) {
        debugPrint('resolve_moderation_report RPC fallback ($rpcErr)');
      }

      // Direct table fallback + enforce side effects (remove content / suspend user / notify)
      final reportRow = await client
          .from('moderation_reports')
          .select('entity_type, entity_id, reported_user_id')
          .eq('id', reportId)
          .maybeSingle();

      await client.from('moderation_reports').update({
        'status': action == 'dismissed' ? 'dismissed' : 'resolved',
        'resolution_action': action,
        'resolution_notes': notes,
        'resolved_at': DateTime.now().toIso8601String(),
      }).eq('id', reportId);

      final entityType = reportRow?['entity_type']?.toString();
      final entityId = reportRow?['entity_id']?.toString();
      final reportedUserId = reportRow?['reported_user_id']?.toString();

      if (action == 'deleted_content' && entityId != null && entityId.isNotEmpty) {
        if (entityType == 'message' || entityType == 'chat_message') {
          await client.from('chat_messages').update({
            'status': 'removed',
            'removed_reason': notes,
            'updated_at': DateTime.now().toIso8601String(),
          }).eq('id', entityId);
        }
      } else if (action == 'banned_user' && reportedUserId != null && reportedUserId.isNotEmpty) {
        await client.from('profiles').update({
          'is_suspended': true,
          'suspension_reason': notes.isNotEmpty ? notes : 'Suspended by moderation',
        }).eq('id', reportedUserId);
      }

      if (reportedUserId != null &&
          reportedUserId.isNotEmpty &&
          (action == 'warned' || action == 'muted_user' || action == 'banned_user')) {
        try {
          await client.from('notifications').insert({
            'user_id': reportedUserId,
            'title': 'Moderation Notice ($action)',
            'body': notes.isNotEmpty ? notes : 'An administrator reviewed a moderation report.',
            'module': 'admin',
            'priority': 'high',
            'is_read': false,
          });
        } catch (_) {}
      }
      return true;
    } catch (e) {
      debugPrint('Error resolving report: $e');
      rethrow;
    }
  }

  @override
  Future<List<AuditLogEntry>> fetchAuditLogs({int limit = 50}) async {
    try {
      final client = SupabaseService.instance.client;
      final List<dynamic> res =
          await client.from('audit_logs').select().order('created_at', ascending: false).limit(limit);
      return res.map((json) => AuditLogEntry.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching audit logs: $e');
      return [];
    }
  }

  // ── Phase 3 Implementations ───────────────────────────────────────────────

  @override
  Future<List<ChatRoom>> fetchChatRooms({String? type}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('chat_rooms').select().eq('is_deleted', false);
      if (type != null && type.isNotEmpty && type != 'all') {
        req = req.eq('type', type);
      }
      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        return ChatRoom.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching chat rooms: $e');
      return [];
    }
  }

  @override
  Future<ChatRoom> createChatRoom(ChatRoom room) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = room.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('chat_rooms').insert(payload).select().single();
      return ChatRoom.fromJson(res);
    } catch (e) {
      debugPrint('Error creating chat room: $e');
      rethrow;
    }
  }

  @override
  Future<void> toggleRoomLock(String roomId, bool isLocked, {String? reason}) async {
    try {
      final client = SupabaseService.instance.client;
      final adminId = client.auth.currentUser?.id ?? 'SQJRGQZkujOAIfFEetfaqPqtHbL2';
      await client.rpc('admin_lock_chat_room', params: {
        'p_room_id': roomId,
        'p_admin_id': adminId,
        'p_is_locked': isLocked,
        'p_reason': reason,
      });
    } catch (e) {
      debugPrint('Error toggling room lock: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteChatRoom(String roomId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('chat_rooms').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', roomId);
    } catch (e) {
      debugPrint('Error deleting chat room: $e');
      rethrow;
    }
  }

  @override
  Future<List<ChatMessage>> fetchChatMessages(String roomId, {int limit = 50}) async {
    try {
      final client = SupabaseService.instance.client;
      List<dynamic> res;
      try {
        res = await client
            .from('chat_messages')
            .select('*, sender:profiles!sender_id(full_name, avatar_url)')
            .eq('room_id', roomId)
            .neq('status', 'purged')
            .order('created_at', ascending: true)
            .limit(limit);
      } catch (joinErr) {
        debugPrint('Sender profile join note: $joinErr, falling back to direct chat_messages');
        res = await client
            .from('chat_messages')
            .select()
            .eq('room_id', roomId)
            .neq('status', 'purged')
            .order('created_at', ascending: true)
            .limit(limit);
      }

      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        if (map['sender'] != null && map['sender'] is Map) {
          map['sender_name'] = map['sender']['full_name'];
          map['sender_avatar'] = map['sender']['avatar_url'];
        }
        if (map['status'] == 'removed' || map['status'] == 'purged') {
          map['is_deleted'] = true;
          map['deletion_reason'] = map['removed_reason'];
        }
        return ChatMessage.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching chat messages: $e');
      return [];
    }
  }

  @override
  Future<ChatMessage> sendChatMessage(ChatMessage message) async {
    try {
      final client = SupabaseService.instance.client;
      final dynamic res = await client.rpc('send_chat_message', params: {
        'p_room_id': message.roomId,
        'p_sender_id': message.senderId,
        'p_content': message.content,
        'p_client_message_id': message.clientMessageId,
        'p_message_type': message.messageType,
        'p_reply_to_id': message.replyToId,
        'p_attachment_url': message.attachmentUrl,
        'p_attachment_type': message.attachmentType,
      });
      return ChatMessage.fromJson(Map<String, dynamic>.from(res as Map));
    } catch (e) {
      debugPrint('Error sending chat message: $e');
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>> toggleMessageReaction(String messageId, String userId, String reactionType) async {
    try {
      final client = SupabaseService.instance.client;
      final dynamic res = await client.rpc('toggle_message_reaction', params: {
        'p_message_id': messageId,
        'p_user_id': userId,
        'p_reaction_type': reactionType,
      });
      return Map<String, dynamic>.from(res as Map);
    } catch (e) {
      debugPrint('Error toggling reaction: $e');
      rethrow;
    }
  }

  @override
  Future<List<ChatMember>> fetchRoomMembers(String roomId) async {
    try {
      final client = SupabaseService.instance.client;
      final List<dynamic> res = await client
          .from('chat_room_memberships')
          .select('*, profiles(full_name, avatar_url)')
          .eq('room_id', roomId);
      return res.map((json) => ChatMember.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching room members: $e');
      return [];
    }
  }

  @override
  Future<void> deleteChatMessage(String messageId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('chat_messages').update({
        'status': 'removed',
        'removed_reason': 'Moderated by admin',
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', messageId);
    } catch (e) {
      debugPrint('Error deleting chat message: $e');
      rethrow;
    }
  }

  @override
  Future<List<AcademicCalendarEvent>> fetchCalendarEvents({String? eventType}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('academic_calendar').select().eq('is_deleted', false);
      if (eventType != null && eventType.isNotEmpty) {
        req = req.eq('event_type', eventType);
      }
      final List<dynamic> res = await req.order('start_date', ascending: true);
      return res.map((json) => AcademicCalendarEvent.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error fetching calendar events: $e');
      return [];
    }
  }

  @override
  Future<AcademicCalendarEvent> createCalendarEvent(AcademicCalendarEvent event) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = event.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('academic_calendar').insert(payload).select().single();
      return AcademicCalendarEvent.fromJson(res);
    } catch (e) {
      debugPrint('Error creating calendar event: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteCalendarEvent(String eventId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('academic_calendar').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', eventId);
    } catch (e) {
      debugPrint('Error deleting calendar event: $e');
      rethrow;
    }
  }

  @override
  Future<List<CampusEvent>> fetchCampusEvents({String? status, String? category}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('events').select('*, organizer:profiles(full_name)').eq('is_deleted', false);
      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      if (category != null && category.isNotEmpty) {
        req = req.eq('category', category);
      }
      final List<dynamic> res = await req.order('start_time', ascending: true);
      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        if (map['organizer'] != null && map['organizer'] is Map) {
          map['organizer_name'] = map['organizer']['full_name'];
        }
        return CampusEvent.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching campus events: $e');
      return [];
    }
  }

  @override
  Future<CampusEvent> createCampusEvent(CampusEvent event) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = event.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('events').insert(payload).select().single();
      return CampusEvent.fromJson(res);
    } catch (e) {
      debugPrint('Error creating campus event: $e');
      rethrow;
    }
  }

  @override
  Future<void> updateCampusEventStatus(String eventId, String status) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('events').update({'status': status}).eq('id', eventId);
    } catch (e) {
      debugPrint('Error updating event status: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteCampusEvent(String eventId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('events').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', eventId);
    } catch (e) {
      debugPrint('Error deleting campus event: $e');
      rethrow;
    }
  }

  @override
  Future<List<MarketplaceListing>> fetchMarketplaceListings({String? status, String? category}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('marketplace_listings').select('*, seller:profiles(full_name)').eq('is_deleted', false);
      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      if (category != null && category.isNotEmpty) {
        req = req.eq('category', category);
      }
      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        if (map['seller'] != null && map['seller'] is Map) {
          map['seller_name'] = map['seller']['full_name'];
        }
        return MarketplaceListing.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching marketplace listings: $e');
      return [];
    }
  }

  @override
  Future<MarketplaceListing> createMarketplaceListing(MarketplaceListing listing) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = listing.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('marketplace_listings').insert(payload).select().single();
      return MarketplaceListing.fromJson(res);
    } catch (e) {
      debugPrint('Error creating marketplace listing: $e');
      rethrow;
    }
  }

  @override
  Future<void> updateMarketplaceListingStatus(String listingId, String status) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('marketplace_listings').update({'status': status}).eq('id', listingId);
    } catch (e) {
      debugPrint('Error updating listing status: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteMarketplaceListing(String listingId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('marketplace_listings').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', listingId);
    } catch (e) {
      debugPrint('Error deleting marketplace listing: $e');
      rethrow;
    }
  }

  @override
  Future<List<StudentClub>> fetchClubs({String? status}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('clubs').select('*, lead:profiles(full_name)').eq('is_deleted', false);
      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        if (map['lead'] != null && map['lead'] is Map) {
          map['lead_name'] = map['lead']['full_name'];
        }
        return StudentClub.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching clubs: $e');
      return [];
    }
  }

  @override
  Future<StudentClub> createClub(StudentClub club) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = club.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('clubs').insert(payload).select().single();
      return StudentClub.fromJson(res);
    } catch (e) {
      debugPrint('Error creating club: $e');
      rethrow;
    }
  }

  @override
  Future<void> updateClubStatus(String clubId, String status) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('clubs').update({'status': status}).eq('id', clubId);
    } catch (e) {
      debugPrint('Error updating club status: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteClub(String clubId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('clubs').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', clubId);
    } catch (e) {
      debugPrint('Error deleting club: $e');
      rethrow;
    }
  }

  @override
  Future<List<CommunityPost>> fetchCommunityPosts({String? status, String? category}) async {
    try {
      final client = SupabaseService.instance.client;
      var req = client.from('community_posts').select('*, author:profiles(full_name)').eq('is_deleted', false);
      if (status != null && status.isNotEmpty) {
        req = req.eq('status', status);
      }
      if (category != null && category.isNotEmpty) {
        req = req.eq('category', category);
      }
      final List<dynamic> res = await req.order('created_at', ascending: false);
      return res.map((json) {
        final map = Map<String, dynamic>.from(json as Map);
        if (map['author'] != null && map['author'] is Map) {
          map['author_name'] = map['author']['full_name'];
        }
        return CommunityPost.fromJson(map);
      }).toList();
    } catch (e) {
      debugPrint('Error fetching community posts: $e');
      return [];
    }
  }

  @override
  Future<CommunityPost> createCommunityPost(CommunityPost post) async {
    try {
      final client = SupabaseService.instance.client;
      final payload = post.toJson();
      if (payload['id'] == null || (payload['id'] as String).isEmpty) {
        payload.remove('id');
      }
      final res = await client.from('community_posts').insert(payload).select().single();
      return CommunityPost.fromJson(res);
    } catch (e) {
      debugPrint('Error creating community post: $e');
      rethrow;
    }
  }

  @override
  Future<void> updateCommunityPostStatus(String postId, String status) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('community_posts').update({'status': status}).eq('id', postId);
    } catch (e) {
      debugPrint('Error updating community post status: $e');
      rethrow;
    }
  }

  @override
  Future<void> togglePinCommunityPost(String postId, bool isPinned) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('community_posts').update({'is_pinned': isPinned}).eq('id', postId);
    } catch (e) {
      debugPrint('Error toggling pin on post: $e');
      rethrow;
    }
  }

  @override
  Future<void> deleteCommunityPost(String postId) async {
    try {
      final client = SupabaseService.instance.client;
      await client.from('community_posts').update({
        'is_deleted': true,
        'deleted_at': DateTime.now().toIso8601String(),
      }).eq('id', postId);
    } catch (e) {
      debugPrint('Error deleting community post: $e');
      rethrow;
    }
  }
}
