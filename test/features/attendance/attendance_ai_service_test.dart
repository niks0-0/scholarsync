import 'package:flutter_test/flutter_test.dart';
import 'package:scholarsync/features/attendance/domain/models/subject_attendance.dart';
import 'package:scholarsync/features/attendance/domain/services/attendance_ai_service.dart';
import 'package:scholarsync/features/attendance/domain/services/smart_attendance_insights_engine.dart';

void main() {
  group('Attendance Calculation Tests', () {
    test('Safe bunks calculation with positive buffer', () {
      // 18 attended out of 20 = 90%
      // 18 / 0.75 = 24. Max total = 24.
      // Safe bunks = 24 - 20 = 4.
      final safeBunks = SmartAttendanceInsightsEngine.safeBunksAvailable(
        attended: 18,
        held: 20,
        targetPct: 75.0,
      );
      expect(safeBunks, 4);

      // Verify future projection: 18 / (20 + 4) = 18 / 24 = 75.0%
      final futurePct = SmartAttendanceInsightsEngine.simulateFuturePercentage(
        currentAttended: 18,
        currentHeld: 20,
        attend: 0,
        skip: 4,
      );
      expect(futurePct, 75.0);
    });

    test('Recovery classes calculation when below target', () {
      // 10 attended out of 20 = 50%
      // To reach 75%: (0.75 * 20 - 10) / (1 - 0.75) = (15 - 10) / 0.25 = 5 / 0.25 = 20 classes.
      final needed = SmartAttendanceInsightsEngine.classesToReachTarget(
        attended: 10,
        held: 20,
        targetPct: 75.0,
      );
      expect(needed, 20);

      // Verify future projection: (10 + 20) / (20 + 20) = 30 / 40 = 75.0%
      final futurePct = SmartAttendanceInsightsEngine.simulateFuturePercentage(
        currentAttended: 10,
        currentHeld: 20,
        attend: 20,
        skip: 0,
      );
      expect(futurePct, 75.0);
    });

    test('Handling 0/0 initial subjects safely without false positives', () {
      final safeBunks = SmartAttendanceInsightsEngine.safeBunksAvailable(
        attended: 0,
        held: 0,
        targetPct: 75.0,
      );
      expect(safeBunks, 0);

      final needed = SmartAttendanceInsightsEngine.classesToReachTarget(
        attended: 0,
        held: 0,
        targetPct: 75.0,
      );
      expect(needed, 0);
    });
  });

  group('Dynamic AttendanceAiService Offline Intelligence', () {
    final testSubjects = [
      const SubjectAttendance(
        id: 'sub-1',
        subjectCode: 'CS301',
        subjectName: 'Data Structures',
        attendedClasses: 18,
        totalClasses: 20,
        targetPercentage: 75.0,
      ),
      const SubjectAttendance(
        id: 'sub-2',
        subjectCode: 'CS302',
        subjectName: 'Operating Systems',
        attendedClasses: 12,
        totalClasses: 20,
        targetPercentage: 75.0,
      ),
    ];

    test('AI Advisor answers specific subject bunk question accurately', () async {
      final response = await AttendanceAiService.instance.ask(
        question: 'Can I bunk CS301?',
        subjects: testSubjects,
        targetPct: 75.0,
      );

      expect(response.contains('Data Structures'), isTrue);
      expect(response.contains('4'), isTrue); // 4 safe bunks in CS301
    });

    test('AI Advisor alerts on danger subject recovery', () async {
      final response = await AttendanceAiService.instance.ask(
        question: 'How to recover CS302?',
        subjects: testSubjects,
        targetPct: 75.0,
      );

      expect(response.contains('Operating Systems'), isTrue);
      expect(response.contains('consecutive'), isTrue);
    });

    test('AI Advisor warns on full day leave when subjects are at risk', () async {
      final response = await AttendanceAiService.instance.ask(
        question: 'Can I take leave tomorrow?',
        subjects: testSubjects,
        targetPct: 75.0,
      );

      expect(response.contains('risky') || response.contains('Operating Systems'), isTrue);
    });
  });
}
