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
        jsonEncode(events.map((e) => {
          ...e.toJson(),
          'start_date': e.startDate.toIso8601String(),
          if (e.endDate != null) 'end_date': e.endDate!.toIso8601String(),
        }).toList()),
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
      adminEvents = [];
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

}
