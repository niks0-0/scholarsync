import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/subject_attendance.dart';
import 'smart_attendance_insights_engine.dart';

/// Message model for the Dynamic Attendance Q&A conversation.
class AttendanceAiMessage {
  const AttendanceAiMessage({
    required this.id,
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.suggestedActions = const [],
    this.highlightColor,
  });

  final String id;
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final List<String> suggestedActions;
  final String? highlightColor;
}

/// Intelligent AI & Mathematical Attendance Assistant.
/// Combines deterministic offline calculation with optional Gemini Generative AI.
class AttendanceAiService {
  AttendanceAiService._();
  static final AttendanceAiService instance = AttendanceAiService._();

  // Optional Gemini API Key - can be passed from config, environment, or saved locally
  String? _apiKey;
  void setApiKey(String key) => _apiKey = key.trim().isEmpty ? null : key.trim();

  bool get hasApiKey => _apiKey != null && _apiKey!.isNotEmpty;
  String? get apiKey => _apiKey;

  Future<void> initialize() async {
    // 1. Check dart define environment
    const envKey = String.fromEnvironment('GEMINI_API_KEY');
    if (envKey.isNotEmpty) {
      _apiKey = envKey;
      return;
    }

    // 2. Check local SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedKey = prefs.getString('gemini_api_key');
      if (savedKey != null && savedKey.trim().isNotEmpty) {
        _apiKey = savedKey.trim();
        return;
      }
    } catch (e) {
      debugPrint('SharedPreferences read key error: $e');
    }
  }

  Future<void> saveApiKey(String key) async {
    _apiKey = key.trim().isEmpty ? null : key.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_apiKey != null) {
        await prefs.setString('gemini_api_key', _apiKey!);
      } else {
        await prefs.remove('gemini_api_key');
      }
    } catch (e) {
      debugPrint('SharedPreferences save key error: $e');
    }
  }

  /// Answers student queries dynamically using live attendance context.
  Future<String> ask({
    required String question,
    required List<SubjectAttendance> subjects,
    double targetPct = 75.0,
  }) async {
    final cleanQ = question.trim();
    if (cleanQ.isEmpty) return 'Please ask an attendance or bunk question.';
    if (!subjects.any((subject) => subject.totalClasses > 0)) {
      return 'No attendance classes have been recorded yet, so I can’t give '
          'reliable percentage or bunk advice. Mark attendance first, then ask again.';
    }
    final normalizedQuestion = cleanQ.toLowerCase();
    for (final subject in subjects) {
      if (subject.totalClasses <= 0 &&
          ((subject.subjectCode.isNotEmpty &&
                  normalizedQuestion.contains(subject.subjectCode.toLowerCase())) ||
              normalizedQuestion.contains(subject.subjectName.toLowerCase()))) {
        return 'No classes have been recorded for ${subject.subjectName} yet. '
            'Mark attendance before asking for bunk or recovery advice.';
      }
    }

    // Try Generative AI if key is present and device is online
    if (_apiKey != null && _apiKey!.isNotEmpty) {
      try {
        final aiResponse = await _queryGemini(
          question: cleanQ,
          subjects: subjects,
          targetPct: targetPct,
        );
        if (aiResponse != null && aiResponse.isNotEmpty) {
          return aiResponse;
        }
      } catch (e) {
        debugPrint('Gemini AI call fallback: $e');
      }
    }

    // High-accuracy offline reasoning engine
    return _offlineSmartAnswer(cleanQ, subjects, targetPct);
  }

  /// Calls Google Gemini API with student attendance context.
  Future<String?> _queryGemini({
    required String question,
    required List<SubjectAttendance> subjects,
    required double targetPct,
  }) async {
    try {
      final summary = subjects.where((s) => s.totalClasses > 0).map((s) {
        final safeBunks = SmartAttendanceInsightsEngine.safeBunksAvailable(
          attended: s.attendedClasses,
          held: s.totalClasses,
          targetPct: targetPct,
        );
        final recover = SmartAttendanceInsightsEngine.classesToReachTarget(
          attended: s.attendedClasses,
          held: s.totalClasses,
          targetPct: targetPct,
        );
        final pct = s.totalClasses > 0
            ? ((s.attendedClasses / s.totalClasses) * 100).toStringAsFixed(1)
            : '0.0';
        return '${s.subjectName} (${s.subjectCode}): Attended ${s.attendedClasses}/${s.totalClasses} ($pct%), Safe Bunks: $safeBunks, Needed to recover: $recover';
      }).join('\n');

      final prompt = '''
You are ScholarSync's Academic Attendance AI Advisor.
Goal threshold: ${targetPct.toInt()}%.

STUDENT'S LIVE ATTENDANCE DATA:
$summary

STUDENT QUESTION:
"$question"

INSTRUCTIONS:
1. Provide a direct, mathematically accurate, and concise answer (max 3-4 bullet points or short paragraphs).
2. Clearly distinguish between individual subject limits vs overall attendance.
3. Be friendly, motivating, and protect the student from falling below ${targetPct.toInt()}%.
''';

      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=$_apiKey',
      );

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt}
              ]
            }
          ],
          'generationConfig': {
            'temperature': 0.2,
            'maxOutputTokens': 500,
          }
        }),
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        final candidates = json['candidates'] as List?;
        if (candidates != null && candidates.isNotEmpty) {
          final content = candidates.first['content'] as Map<String, dynamic>?;
          final parts = content?['parts'] as List?;
          if (parts != null && parts.isNotEmpty) {
            return parts.first['text']?.toString().trim();
          }
        }
      }
    } catch (e) {
      debugPrint('Error invoking Gemini: $e');
    }
    return null;
  }

  /// High-accuracy offline reasoning engine that calculates exact answers.
  String _offlineSmartAnswer(
    String query,
    List<SubjectAttendance> subjects,
    double targetPct,
  ) {
    if (subjects.isEmpty) {
      return 'No subjects have been added to your attendance tracker yet. Add your courses first to calculate safe bunks and recovery targets.';
    }
    final trackedSubjects = subjects.where((s) => s.totalClasses > 0).toList();
    if (trackedSubjects.isEmpty) {
      return 'No attendance classes have been recorded yet, so I can’t give '
          'reliable percentage or bunk advice. Mark attendance first, then ask again.';
    }

    final lowerQ = query.toLowerCase();

    // 1. Check if user asked about a specific subject
    SubjectAttendance? matchedSub;
    for (final s in subjects) {
      if (lowerQ.contains(s.subjectCode.toLowerCase()) ||
          lowerQ.contains(s.subjectName.toLowerCase())) {
        matchedSub = s;
        break;
      }
    }

    // 2. Querying about a specific subject
    if (matchedSub != null) {
      if (matchedSub.totalClasses <= 0) {
        return 'No classes have been recorded for ${matchedSub.subjectName} yet. '
            'Mark attendance before asking for bunk or recovery advice.';
      }
      final safe = SmartAttendanceInsightsEngine.safeBunksAvailable(
        attended: matchedSub.attendedClasses,
        held: matchedSub.totalClasses,
        targetPct: targetPct,
      );
      final req = SmartAttendanceInsightsEngine.classesToReachTarget(
        attended: matchedSub.attendedClasses,
        held: matchedSub.totalClasses,
        targetPct: targetPct,
      );
      final pct = matchedSub.totalClasses > 0
          ? (matchedSub.attendedClasses / matchedSub.totalClasses * 100).toStringAsFixed(1)
          : '0.0';

      if (lowerQ.contains('bunk') || lowerQ.contains('miss') || lowerQ.contains('skip')) {
        if (safe > 0) {
          final afterBunkPct = SmartAttendanceInsightsEngine.simulateFuturePercentage(
            currentAttended: matchedSub.attendedClasses,
            currentHeld: matchedSub.totalClasses,
            attend: 0,
            skip: safe,
          );
          return '• You can safely bunk **$safe class${safe == 1 ? '' : 'es'}** in ${matchedSub.subjectName}.\n• Missing $safe classes will leave your attendance at **${afterBunkPct.toStringAsFixed(1)}%** (maintains your ${targetPct.toInt()}% safe cutoff).\n• Current status: ${matchedSub.attendedClasses}/${matchedSub.totalClasses} ($pct%).';
        } else {
          return '⚠️ You CANNOT bunk any classes in ${matchedSub.subjectName}.\n• Your current attendance is **$pct%**, which is below or at your ${targetPct.toInt()}% goal.\n• You must attend the next **$req consecutive class${req == 1 ? '' : 'es'}** to reach safety.';
        }
      }

      if (lowerQ.contains('recover') || lowerQ.contains('need') || lowerQ.contains('attend')) {
        if (req > 0) {
          return '• To bring ${matchedSub.subjectName} up to ${targetPct.toInt()}%, you need to attend the next **$req consecutive lecture${req == 1 ? '' : 's'}** without missing.\n• Current: ${matchedSub.attendedClasses}/${matchedSub.totalClasses} ($pct%).';
        } else {
          return '• ${matchedSub.subjectName} is already safe at **$pct%**! You do not need recovery classes. You have **$safe safe bunk${safe == 1 ? '' : 's'}** available.';
        }
      }

      return '• ${matchedSub.subjectName} (${matchedSub.subjectCode}):\n  - Current: ${matchedSub.attendedClasses}/${matchedSub.totalClasses} ($pct%)\n  - Safe Bunks: **$safe**\n  - Classes needed to recover: **$req**';
    }

    // 3. Overall Safe Bunk inquiry
    if (lowerQ.contains('how many') && (lowerQ.contains('bunk') || lowerQ.contains('miss') || lowerQ.contains('skip'))) {
      final safeList = <String>[];
      for (final s in trackedSubjects) {
        final b = SmartAttendanceInsightsEngine.safeBunksAvailable(
          attended: s.attendedClasses,
          held: s.totalClasses,
          targetPct: targetPct,
        );
        if (b > 0) safeList.add('${s.subjectName}: **$b**');
      }

      if (safeList.isEmpty) {
        return '🚨 You currently have **0 safe bunks** across all subjects. Skipping any class will push you further into the danger zone. Prioritize regular attendance this week.';
      }

      return 'Here are your safe bunks per course (remember bunks cannot be pooled across different subjects):\n• ${safeList.join('\n• ')}\n\n💡 Tip: Always keep at least 1 buffer bunk reserved for medical emergencies or exam preparation.';
    }

    // 4. "Can I take leave tomorrow / take a day off / leave?"
    if (lowerQ.contains('leave') || lowerQ.contains('day off') || lowerQ.contains('tomorrow') || lowerQ.contains('friday') || lowerQ.contains('monday')) {
      final atRisk = trackedSubjects.where((s) {
        final safe = SmartAttendanceInsightsEngine.safeBunksAvailable(
          attended: s.attendedClasses,
          held: s.totalClasses,
          targetPct: targetPct,
        );
        return safe == 0;
      }).toList();

      if (atRisk.isEmpty) {
        return '✅ **Yes, taking a day off is safe!**\nAll of your subjects have at least 1 safe bunk buffer above your ${targetPct.toInt()}% target.\nJust ensure you don\'t miss more than 1 class per subject.';
      } else {
        final riskNames = atRisk.map((s) => s.subjectName).take(3).join(', ');
        return '⚠️ **Taking a full day off is risky!**\nYou have subjects with 0 bunk buffer ($riskNames). If any of those lectures are scheduled, skipping will trigger an attendance shortage warning.';
      }
    }

    // 5. Recovery / Debarment inquiry
    if (lowerQ.contains('recover') || lowerQ.contains('shortage') || lowerQ.contains('debar') || lowerQ.contains('danger')) {
      final dangerSubjects = trackedSubjects.where((s) {
        final p = (s.attendedClasses / s.totalClasses * 100);
        return p < targetPct;
      }).toList();

      if (dangerSubjects.isEmpty) {
        return '🎉 Good news: None of your subjects are below ${targetPct.toInt()}%. You are safe from attendance shortages and debarment risks.';
      }

      final lines = dangerSubjects.map((s) {
        final req = SmartAttendanceInsightsEngine.classesToReachTarget(
          attended: s.attendedClasses,
          held: s.totalClasses,
          targetPct: targetPct,
        );
        return '${s.subjectName}: attend next **$req classes**';
      }).join('\n• ');

      return '🚨 **Urgent Recovery Plan:**\n• $lines\n\nAttending these consecutive classes will restore your eligibility above ${targetPct.toInt()}%.';
    }

    // 6. Default comprehensive insight
    int totalHeld = 0;
    int totalAttended = 0;
    for (final s in trackedSubjects) {
      totalHeld += s.totalClasses;
      totalAttended += s.attendedClasses;
    }
    final overall = (totalAttended / totalHeld * 100).toStringAsFixed(1);

    return 'Your overall attendance is **$overall%** across $totalHeld lectures.\n• Target threshold: **${targetPct.toInt()}%**\n• Try asking specific questions like:\n  - *"Can I skip CS301 tomorrow?"*\n  - *"Which subject has the most safe bunks?"*\n  - *"How many classes to recover in my lowest subject?"*';
  }
}
