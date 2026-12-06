import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../admin/domain/models/academic_calendar_event.dart';
import '../../domain/repositories/calendar_repository.dart';

class SupabaseCalendarRepository implements CalendarRepository {
  const SupabaseCalendarRepository();

  static const String _personalPrefix = 'scholarsync_personal_calendar_';

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? 'guest';

  Future<List<AcademicCalendarEvent>> _getPersonalEvents({String? eventType}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_personalPrefix$_currentUid');
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      var list = decoded
          .map((e) => AcademicCalendarEvent.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (eventType != null && eventType.isNotEmpty && eventType != 'all') {
        list = list.where((e) => e.eventType == eventType).toList();
      }
      return list;
    } catch (e) {
      debugPrint('Personal calendar read warning: $e');
      return [];
    }
  }

  Future<void> _savePersonalEvents(List<AcademicCalendarEvent> events) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_personalPrefix$_currentUid',
        jsonEncode(events.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('Personal calendar write warning: $e');
    }
  }

  @override
  Future<List<AcademicCalendarEvent>> getAcademicCalendarEvents({
    String? branch,
    int? semester,
    String? eventType,
  }) async {
    final personal = await _getPersonalEvents(eventType: eventType);
    List<AcademicCalendarEvent> adminEvents = [];
    try {
      final client = SupabaseService.instance.client;
      var query = client
          .from('academic_calendar')
          .select()
          .eq('is_deleted', false);

      if (eventType != null && eventType.isNotEmpty && eventType != 'all') {
        query = query.eq('event_type', eventType);
      }

      final List<dynamic> response =
          await query.order('start_date', ascending: true);

      adminEvents = response
          .map((json) =>
              AcademicCalendarEvent.fromJson(json as Map<String, dynamic>))
          .where((ev) {
            if (branch != null &&
                branch.isNotEmpty &&
                ev.targetBranch != null &&
                ev.targetBranch!.isNotEmpty &&
                ev.targetBranch != branch) {
              return false;
            }
            if (semester != null &&
                ev.targetSemester != null &&
                ev.targetSemester != semester) {
              return false;
            }
            return true;
          })
          .toList();
    } catch (e) {
      debugPrint('SupabaseCalendarRepository query warning: $e');
      adminEvents = _getFallbackAcademicEvents();
    }

    final combined = [...adminEvents, ...personal]
      ..sort((a, b) => a.startDate.compareTo(b.startDate));
    return combined;
  }

  @override
  Stream<List<AcademicCalendarEvent>> streamAcademicCalendarEvents({
    String? eventType,
  }) {
    return SupabaseService.instance.client
        .from('academic_calendar')
        .stream(primaryKey: ['id'])
        .eq('is_deleted', false)
        .order('start_date', ascending: true)
        .map((rows) {
      var list = rows
          .map((json) => AcademicCalendarEvent.fromJson(json))
          .toList();
      if (eventType != null && eventType.isNotEmpty && eventType != 'all') {
        list = list.where((e) => e.eventType == eventType).toList();
      }
      return list;
    });
  }

  @override
  Future<AcademicCalendarEvent> addPersonalEvent(
      AcademicCalendarEvent event) async {
    final personalId = event.id.startsWith('personal_')
        ? event.id
        : 'personal_${DateTime.now().millisecondsSinceEpoch}';
    final personalEvent = AcademicCalendarEvent(
      id: personalId,
      title: event.title,
      description: event.description,
      eventType: event.eventType,
      startDate: event.startDate,
      endDate: event.endDate,
      createdAt: event.createdAt ?? DateTime.now(),
    );
    final existing = await _getPersonalEvents();
    existing.add(personalEvent);
    await _savePersonalEvents(existing);
    return personalEvent;
  }

  @override
  Future<void> deleteEvent(String eventId) async {
    if (eventId.startsWith('personal_')) {
      final existing = await _getPersonalEvents();
      existing.removeWhere((e) => e.id == eventId);
      await _savePersonalEvents(existing);
    }
  }

  List<AcademicCalendarEvent> _getFallbackAcademicEvents() {
    final now = DateTime.now();
    return [
      AcademicCalendarEvent(
        id: 'event-1',
        title: 'Mid-Semester Examinations Commence',
        description: 'Compulsory written examination across all engineering departments.',
        eventType: 'exam',
        startDate: DateTime(now.year, now.month, 24),
        endDate: DateTime(now.year, now.month, 29),
        targetSemester: 5,
      ),
      AcademicCalendarEvent(
        id: 'event-2',
        title: 'Project Phase-1 Prototype Evaluation',
        description: 'Submission of design documentation and working module demo to guide.',
        eventType: 'deadline',
        startDate: DateTime(now.year, now.month, 28),
        targetBranch: 'Computer Science & Engineering',
      ),
      AcademicCalendarEvent(
        id: 'event-3',
        title: 'National Gandhi Jayanti & Holiday',
        description: 'Campus remains closed. All laboratory sessions rescheduled.',
        eventType: 'holiday',
        startDate: DateTime(now.year, 10, 2),
      ),
      AcademicCalendarEvent(
        id: 'event-4',
        title: 'Annual TechFest & Hackathon Inception',
        description: 'Inter-college 36-hour hackathon and robotics exhibition in Main Auditorium.',
        eventType: 'event',
        startDate: DateTime(now.year, 10, 14),
        endDate: DateTime(now.year, 10, 16),
      ),
      AcademicCalendarEvent(
        id: 'event-5',
        title: 'End-Term Lab Practical Examinations',
        description: 'Internal and external viva-voce examination for semester laboratories.',
        eventType: 'exam',
        startDate: DateTime(now.year, 11, 10),
        endDate: DateTime(now.year, 11, 15),
      ),
      AcademicCalendarEvent(
        id: 'event-6',
        title: 'Diwali Break & Winter Recess Begins',
        description: 'Academic activities suspended for the festive vacation.',
        eventType: 'holiday',
        startDate: DateTime(now.year, 11, 1),
        endDate: DateTime(now.year, 11, 5),
      ),
    ];
  }
}
