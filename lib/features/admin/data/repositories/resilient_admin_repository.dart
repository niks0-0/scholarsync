import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scholarsync/features/academic_catalog/domain/models/subject.dart';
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
import 'supabase_admin_repository.dart';

/// Pure live repository delegating to Supabase with local-storage student synchronization.
/// Zero fake or mock fallback — live Supabase tables or empty states only.
class ResilientAdminRepository implements AdminRepository {
  ResilientAdminRepository({
    AdminRepository? primary,
  }) : primary = primary ?? const SupabaseAdminRepository();

  final AdminRepository primary;

  @override
  Future<AdminAnalytics> fetchAnalyticsSummary() async {
    try {
      return await primary.fetchAnalyticsSummary();
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchAnalyticsSummary error: $e');
      return const AdminAnalytics();
    }
  }

  @override
  Future<List<Subject>> fetchAllSubjects({String? branch, int? semester, String? query}) async {
    try {
      return await primary.fetchAllSubjects(branch: branch, semester: semester, query: query);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchAllSubjects error: $e');
      return [];
    }
  }

  @override
  Future<Subject> createSubject(Subject subject) => primary.createSubject(subject);

  @override
  Future<Subject> updateSubject(Subject subject) => primary.updateSubject(subject);

  @override
  Future<void> deleteSubject(String subjectId) => primary.deleteSubject(subjectId);

  @override
  Future<List<College>> fetchAllColleges() async {
    try {
      return await primary.fetchAllColleges();
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchAllColleges error: $e');
      return [];
    }
  }

  @override
  Future<College> createCollege(College college) => primary.createCollege(college);

  @override
  Future<College> updateCollege(College college) => primary.updateCollege(college);

  @override
  Future<void> deleteCollege(String collegeId) => primary.deleteCollege(collegeId);

  @override
  Future<List<Announcement>> fetchAnnouncements() async {
    try {
      return await primary.fetchAnnouncements();
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchAnnouncements error: $e');
      return [];
    }
  }

  @override
  Future<Announcement> publishAnnouncement(Announcement announcement) =>
      primary.publishAnnouncement(announcement);

  @override
  Future<void> deleteAnnouncement(String announcementId) =>
      primary.deleteAnnouncement(announcementId);

  @override
  Future<List<UserProfile>> fetchStudents({
    String? collegeId,
    String? branch,
    int? semester,
    String? query,
  }) async {
    List<UserProfile> students = [];
    try {
      students = await primary.fetchStudents(
        collegeId: collegeId,
        branch: branch,
        semester: semester,
        query: query,
      );
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchStudents primary error: $e');
    }

    final localStudents = await _fetchLocalRegisteredStudents(
      collegeId: collegeId,
      branch: branch,
      semester: semester,
      query: query,
    );

    if (students.isEmpty) {
      return localStudents;
    }

    final existingIds = students.map((s) => s.id).toSet();
    for (final local in localStudents) {
      if (!existingIds.contains(local.id)) {
        students.add(local);
      }
    }

    return students;
  }

  Future<List<UserProfile>> _fetchLocalRegisteredStudents({
    String? collegeId,
    String? branch,
    int? semester,
    String? query,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys().where((k) => k.startsWith('scholarsync_user_profile_'));
      final List<UserProfile> list = [];
      for (final key in keys) {
        final raw = prefs.getString(key);
        if (raw != null && raw.isNotEmpty) {
          try {
            final json = jsonDecode(raw) as Map<String, dynamic>;
            final profile = UserProfile.fromJson(json);
            if (!profile.role.isAdmin) {
              list.add(profile);
            }
          } catch (_) {}
        }
      }

      var filtered = list;
      if (collegeId != null && collegeId.isNotEmpty) {
        filtered = filtered.where((p) => p.collegeId == collegeId).toList();
      }
      if (branch != null && branch.isNotEmpty) {
        filtered = filtered.where((p) => p.branch == branch).toList();
      }
      if (semester != null && semester > 0) {
        filtered = filtered.where((p) => p.semester == semester).toList();
      }
      if (query != null && query.trim().isNotEmpty) {
        final q = query.trim().toLowerCase();
        filtered = filtered.where((p) {
          return p.fullName.toLowerCase().contains(q) ||
              p.email.toLowerCase().contains(q) ||
              (p.rollNumber != null && p.rollNumber!.toLowerCase().contains(q)) ||
              (p.enrollmentNumber != null && p.enrollmentNumber!.toLowerCase().contains(q));
        }).toList();
      }

      return filtered;
    } catch (e) {
      debugPrint('Error fetching local registered students: $e');
      return [];
    }
  }

  Future<void> _updateLocalProfileField(String userId, Map<String, dynamic> Function(Map<String, dynamic>) updater) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'scholarsync_user_profile_$userId';
      final raw = prefs.getString(key);
      if (raw != null) {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final updatedJson = updater(json);
        await prefs.setString(key, jsonEncode(updatedJson));
      }
    } catch (_) {}
  }

  @override
  Future<void> updateUserRole(String userId, UserRole newRole) async {
    await _updateLocalProfileField(userId, (m) => m..['role'] = newRole.name);
    return primary.updateUserRole(userId, newRole);
  }

  @override
  Future<void> updateStudentVerificationStatus(String userId, String status) async {
    await _updateLocalProfileField(userId, (m) => m..['verification_status'] = status);
    return primary.updateStudentVerificationStatus(userId, status);
  }

  @override
  Future<void> toggleUserSuspension(String userId, bool isSuspended, {String? reason}) async {
    await _updateLocalProfileField(userId, (m) => m..['is_suspended'] = isSuspended..['suspension_reason'] = reason);
    return primary.toggleUserSuspension(userId, isSuspended, reason: reason);
  }

  @override
  Future<UserProfile> createStudentProfile(UserProfile profile) =>
      primary.createStudentProfile(profile);

  @override
  Future<UserProfile> updateStudentProfile(UserProfile profile) =>
      primary.updateStudentProfile(profile);

  @override
  Future<void> deleteStudentProfile(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('scholarsync_user_profile_$userId');
    } catch (_) {}
    return primary.deleteStudentProfile(userId);
  }

  @override
  Future<List<StudyNote>> fetchNotes({String? status, String? query}) async {
    try {
      return await primary.fetchNotes(status: status, query: query);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchNotes error: $e');
      return [];
    }
  }

  @override
  Future<StudyNote> createStudyNote(StudyNote note) => primary.createStudyNote(note);

  @override
  Future<void> moderateNote(String noteId, String targetStatus, {String? reason}) =>
      primary.moderateNote(noteId, targetStatus, reason: reason);

  @override
  Future<int> bulkModerateNotes(List<String> noteIds, String targetStatus, {String? reason}) =>
      primary.bulkModerateNotes(noteIds, targetStatus, reason: reason);

  @override
  Future<void> deleteStudyNote(String noteId) => primary.deleteStudyNote(noteId);

  @override
  Future<List<ModerationReport>> fetchModerationReports({String? status, String? entityType}) async {
    try {
      return await primary.fetchModerationReports(status: status, entityType: entityType);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchModerationReports error: $e');
      return [];
    }
  }

  @override
  Future<bool> resolveModerationReport(String reportId, String action, String notes) =>
      primary.resolveModerationReport(reportId, action, notes);

  @override
  Future<ModerationContext> fetchReportContext(String reportId, {int contextCount = 3}) =>
      primary.fetchReportContext(reportId, contextCount: contextCount);

  @override
  Future<bool> moderateUser({
    required String userId,
    required String action,
    int? durationMinutes,
    required String reason,
    String? roomId,
  }) =>
      primary.moderateUser(
        userId: userId,
        action: action,
        durationMinutes: durationMinutes,
        reason: reason,
        roomId: roomId,
      );

  @override
  Future<bool> moderateMessage({required String messageId, required String action, required String reason}) =>
      primary.moderateMessage(messageId: messageId, action: action, reason: reason);

  @override
  Future<List<AuditLogEntry>> fetchAuditLogs({int limit = 50}) async {
    try {
      return await primary.fetchAuditLogs(limit: limit);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchAuditLogs error: $e');
      return [];
    }
  }

  @override
  Future<List<ChatRoom>> fetchChatRooms({String? type}) async {
    try {
      return await primary.fetchChatRooms(type: type);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchChatRooms error: $e');
      return [];
    }
  }

  @override
  Future<ChatRoom> createChatRoom(ChatRoom room) => primary.createChatRoom(room);

  @override
  Future<void> toggleRoomLock(String roomId, bool isLocked, {String? reason}) =>
      primary.toggleRoomLock(roomId, isLocked, reason: reason);

  @override
  Future<void> deleteChatRoom(String roomId) => primary.deleteChatRoom(roomId);

  @override
  Future<List<ChatMessage>> fetchChatMessages(String roomId, {int limit = 50}) async {
    try {
      return await primary.fetchChatMessages(roomId, limit: limit);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchChatMessages error: $e');
      return [];
    }
  }

  @override
  Future<ChatMessage> sendChatMessage(ChatMessage message) =>
      primary.sendChatMessage(message);

  @override
  Future<Map<String, dynamic>> toggleMessageReaction(String messageId, String userId, String reactionType) =>
      primary.toggleMessageReaction(messageId, userId, reactionType);

  @override
  Future<List<ChatMember>> fetchRoomMembers(String roomId) async {
    try {
      return await primary.fetchRoomMembers(roomId);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchRoomMembers error: $e');
      return [];
    }
  }

  @override
  Future<void> deleteChatMessage(String messageId) => primary.deleteChatMessage(messageId);

  @override
  Future<List<AcademicCalendarEvent>> fetchCalendarEvents({String? eventType}) async {
    try {
      return await primary.fetchCalendarEvents(eventType: eventType);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchCalendarEvents error: $e');
      return [];
    }
  }

  @override
  Future<AcademicCalendarEvent> createCalendarEvent(AcademicCalendarEvent event) =>
      primary.createCalendarEvent(event);

  @override
  Future<void> deleteCalendarEvent(String eventId) =>
      primary.deleteCalendarEvent(eventId);

  @override
  Future<List<CampusEvent>> fetchCampusEvents({String? status, String? category}) async {
    try {
      return await primary.fetchCampusEvents(status: status, category: category);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchCampusEvents error: $e');
      return [];
    }
  }

  @override
  Future<CampusEvent> createCampusEvent(CampusEvent event) =>
      primary.createCampusEvent(event);

  @override
  Future<void> updateCampusEventStatus(String eventId, String status) =>
      primary.updateCampusEventStatus(eventId, status);

  @override
  Future<void> deleteCampusEvent(String eventId) =>
      primary.deleteCampusEvent(eventId);

  @override
  Future<List<MarketplaceListing>> fetchMarketplaceListings({String? status, String? category}) async {
    try {
      return await primary.fetchMarketplaceListings(status: status, category: category);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchMarketplaceListings error: $e');
      return [];
    }
  }

  @override
  Future<MarketplaceListing> createMarketplaceListing(MarketplaceListing listing) =>
      primary.createMarketplaceListing(listing);

  @override
  Future<void> updateMarketplaceListingStatus(String listingId, String status) =>
      primary.updateMarketplaceListingStatus(listingId, status);

  @override
  Future<void> deleteMarketplaceListing(String listingId) =>
      primary.deleteMarketplaceListing(listingId);

  @override
  Future<List<StudentClub>> fetchClubs({String? status}) async {
    try {
      return await primary.fetchClubs(status: status);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchClubs error: $e');
      return [];
    }
  }

  @override
  Future<StudentClub> createClub(StudentClub club) => primary.createClub(club);

  @override
  Future<void> updateClubStatus(String clubId, String status) =>
      primary.updateClubStatus(clubId, status);

  @override
  Future<void> deleteClub(String clubId) => primary.deleteClub(clubId);

  @override
  Future<List<CommunityPost>> fetchCommunityPosts({String? status, String? category}) async {
    try {
      return await primary.fetchCommunityPosts(status: status, category: category);
    } catch (e) {
      debugPrint('ResilientAdminRepository.fetchCommunityPosts error: $e');
      return [];
    }
  }

  @override
  Future<CommunityPost> createCommunityPost(CommunityPost post) =>
      primary.createCommunityPost(post);

  @override
  Future<void> updateCommunityPostStatus(String postId, String status) =>
      primary.updateCommunityPostStatus(postId, status);

  @override
  Future<void> togglePinCommunityPost(String postId, bool isPinned) =>
      primary.togglePinCommunityPost(postId, isPinned);

  @override
  Future<void> deleteCommunityPost(String postId) =>
      primary.deleteCommunityPost(postId);
}
