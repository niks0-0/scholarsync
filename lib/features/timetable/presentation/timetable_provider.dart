import 'package:flutter/foundation.dart';
import '../../academic_catalog/domain/models/subject.dart';
import '../data/repositories/supabase_timetable_repository.dart';
import '../domain/models/timetable_entry.dart';
import '../domain/repositories/timetable_repository.dart';

enum TimetableStateStatus { initial, loading, loaded, saving, error }

class TimetableProvider extends ChangeNotifier {
  TimetableProvider({TimetableRepository? repository})
      : _repository = repository ?? const SupabaseTimetableRepository();

  final TimetableRepository _repository;

  TimetableStateStatus _status = TimetableStateStatus.initial;
  String? _error;

  int _selectedWeekday = DateTime.now().weekday;
  List<TimetableEntry> _weeklySchedule = [];
  String _searchQuery = '';
  String _modeFilter = 'All';

  TimetableStateStatus get status => _status;
  String? get error => _error;
  bool get isLoading => _status == TimetableStateStatus.loading;
  int get selectedWeekday => _selectedWeekday;
  List<TimetableEntry> get weeklySchedule => _weeklySchedule;
  String get searchQuery => _searchQuery;
  String get modeFilter => _modeFilter;

  /// Schedule entries for the currently selected weekday.
  List<TimetableEntry> get selectedDaySchedule {
    final filtered = _weeklySchedule.where((e) => e.weekday == _selectedWeekday).toList();
    if (_searchQuery.isEmpty && _modeFilter == 'All') return filtered;

    return filtered.where((e) {
      final matchesQuery = _searchQuery.isEmpty ||
          e.subjectName.toLowerCase().contains(_searchQuery) ||
          e.subjectCode.toLowerCase().contains(_searchQuery) ||
          e.room.toLowerCase().contains(_searchQuery) ||
          (e.facultyName?.toLowerCase().contains(_searchQuery) ?? false);

      final matchesMode = _modeFilter == 'All' || e.mode == _modeFilter;
      return matchesQuery && matchesMode;
    }).toList();
  }

  /// Current ongoing class for today.
  TimetableEntry? get currentClass {
    final now = DateTime.now();
    for (final e in selectedDaySchedule) {
      if (e.calculateStatus(now) == TimetableClassStatus.current) return e;
    }
    return null;
  }

  /// Next upcoming class for today.
  TimetableEntry? get nextClass {
    final now = DateTime.now();
    for (final e in selectedDaySchedule) {
      if (e.calculateStatus(now) == TimetableClassStatus.upcoming) return e;
    }
    return null;
  }

  List<TimetableEntry> get remainingClasses {
    final now = DateTime.now();
    return selectedDaySchedule.where((e) => e.calculateStatus(now) != TimetableClassStatus.completed).toList();
  }

  List<TimetableEntry> get completedClasses {
    final now = DateTime.now();
    return selectedDaySchedule.where((e) => e.calculateStatus(now) == TimetableClassStatus.completed).toList();
  }

  void setSelectedWeekday(int day) {
    _selectedWeekday = day;
    notifyListeners();
  }

  void setSearchQuery(String q) {
    _searchQuery = q.trim().toLowerCase();
    notifyListeners();
  }

  void setModeFilter(String mode) {
    _modeFilter = mode;
    notifyListeners();
  }

  /// Loads student's complete weekly academic schedule.
  Future<void> loadWeeklySchedule(String firebaseUid) async {
    _status = TimetableStateStatus.loading;
    _error = null;
    notifyListeners();

    try {
      _weeklySchedule = await _repository.getWeeklySchedule(firebaseUid);
      _status = TimetableStateStatus.loaded;
    } catch (e) {
      _error = 'Failed to load timetable schedule.';
      _status = TimetableStateStatus.error;
    }
    notifyListeners();
  }

  /// Validates start and end time strings ("HH:mm"). Returns error string or null if valid.
  static String? validateClassTimes(String startTime, String endTime) {
    try {
      final startParts = startTime.split(':').map(int.parse).toList();
      final endParts = endTime.split(':').map(int.parse).toList();
      final startTotal = startParts[0] * 60 + startParts[1];
      final endTotal = endParts[0] * 60 + endParts[1];

      if (startTotal >= endTotal) {
        return 'Start time must be strictly earlier than End time.';
      }
      return null;
    } catch (_) {
      return 'Invalid time format. Use HH:mm format.';
    }
  }

  /// Creates a new timetable entry.
  Future<bool> createClassEntry(TimetableEntry entry) async {
    final validation = validateClassTimes(entry.startTime, entry.endTime);
    if (validation != null) {
      _error = validation;
      notifyListeners();
      return false;
    }

    _status = TimetableStateStatus.saving;
    notifyListeners();

    try {
      final created = await _repository.createEntry(entry);
      _weeklySchedule.add(created);
      _status = TimetableStateStatus.loaded;
      notifyListeners();
      return true;
    } catch (e) {
      _error = 'Failed to save timetable entry: $e';
      _status = TimetableStateStatus.loaded;
      notifyListeners();
      return false;
    }
  }

  /// Updates an existing timetable entry.
  Future<bool> updateClassEntry(TimetableEntry entry) async {
    final validation = validateClassTimes(entry.startTime, entry.endTime);
    if (validation != null) {
      _error = validation;
      notifyListeners();
      return false;
    }

    _status = TimetableStateStatus.saving;
    notifyListeners();

    try {
      final updated = await _repository.updateEntry(entry);
      final index = _weeklySchedule.indexWhere((e) => e.id == updated.id);
      if (index != -1) {
        _weeklySchedule[index] = updated;
      }
      _status = TimetableStateStatus.loaded;
      notifyListeners();
      return true;
    } catch (e) {
      _error = 'Failed to update timetable entry: $e';
      _status = TimetableStateStatus.loaded;
      notifyListeners();
      return false;
    }
  }

  /// Deletes a timetable entry.
  Future<void> deleteClassEntry(String firebaseUid, String entryId) async {
    try {
      await _repository.deleteEntry(firebaseUid, entryId);
      _weeklySchedule.removeWhere((e) => e.id == entryId);
      notifyListeners();
    } catch (e) {
      debugPrint('Error deleting class entry: $e');
    }
  }

  /// Duplicates a class entry to another weekday.
  Future<void> duplicateClassEntry(String firebaseUid, String entryId, int targetWeekday) async {
    try {
      final dup = await _repository.duplicateEntry(firebaseUid, entryId, targetWeekday);
      _weeklySchedule.add(dup);
      notifyListeners();
    } catch (e) {
      debugPrint('Error duplicating class entry: $e');
    }
  }

  /// Seeds a complete Computer Science Semester 4 academic timetable for the student.
  Future<int> seedDefaultSchedule(String firebaseUid) async {
    _status = TimetableStateStatus.saving;
    notifyListeners();

    final defaultSlots = [
      // Monday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs401',
        weekday: 1,
        startTime: '09:00',
        endTime: '10:30',
        room: 'Lab 302',
        facultyName: 'Dr. Robert Smith',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs401',
          subjectCode: 'CS401',
          subjectName: 'Data Structures & Algorithms',
          shortName: 'DSA',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Robert Smith',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs402',
        weekday: 1,
        startTime: '10:45',
        endTime: '12:15',
        room: 'Room 204',
        facultyName: 'Prof. Sarah Jenkins',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs402',
          subjectCode: 'CS402',
          subjectName: 'Operating Systems',
          shortName: 'OS',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Prof. Sarah Jenkins',
        ),
      ),
      // Tuesday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs403',
        weekday: 2,
        startTime: '09:00',
        endTime: '10:30',
        room: 'Hall B',
        facultyName: 'Dr. Alan Vance',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs403',
          subjectCode: 'CS403',
          subjectName: 'Database Management Systems',
          shortName: 'DBMS',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Alan Vance',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs404',
        weekday: 2,
        startTime: '11:00',
        endTime: '12:30',
        room: 'Lab 105',
        facultyName: 'Prof. Priya Sharma',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs404',
          subjectCode: 'CS404',
          subjectName: 'Computer Networks',
          shortName: 'CN',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Prof. Priya Sharma',
        ),
      ),
      // Wednesday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs401',
        weekday: 3,
        startTime: '09:30',
        endTime: '11:00',
        room: 'Lab 302',
        facultyName: 'Dr. Robert Smith',
        classType: 'Tutorial',
        subject: const Subject(
          id: 'sub-cs401',
          subjectCode: 'CS401',
          subjectName: 'Data Structures & Algorithms',
          shortName: 'DSA',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Robert Smith',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs405',
        weekday: 3,
        startTime: '11:15',
        endTime: '12:45',
        room: 'Room 301',
        facultyName: 'Dr. David Miller',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs405',
          subjectCode: 'CS405',
          subjectName: 'Software Engineering',
          shortName: 'SE',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. David Miller',
        ),
      ),
      // Thursday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs402',
        weekday: 4,
        startTime: '09:00',
        endTime: '10:30',
        room: 'Room 204',
        facultyName: 'Prof. Sarah Jenkins',
        classType: 'Lab',
        subject: const Subject(
          id: 'sub-cs402',
          subjectCode: 'CS402',
          subjectName: 'Operating Systems',
          shortName: 'OS',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Prof. Sarah Jenkins',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs403',
        weekday: 4,
        startTime: '11:00',
        endTime: '12:30',
        room: 'Lab 102',
        facultyName: 'Dr. Alan Vance',
        classType: 'Lab',
        subject: const Subject(
          id: 'sub-cs403',
          subjectCode: 'CS403',
          subjectName: 'Database Management Systems',
          shortName: 'DBMS',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Alan Vance',
        ),
      ),
      // Friday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs404',
        weekday: 5,
        startTime: '10:00',
        endTime: '11:30',
        room: 'Room 201',
        facultyName: 'Prof. Priya Sharma',
        classType: 'Lecture',
        subject: const Subject(
          id: 'sub-cs404',
          subjectCode: 'CS404',
          subjectName: 'Computer Networks',
          shortName: 'CN',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Prof. Priya Sharma',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs405',
        weekday: 5,
        startTime: '12:00',
        endTime: '13:30',
        room: 'Lab 301',
        facultyName: 'Dr. David Miller',
        classType: 'Lab',
        subject: const Subject(
          id: 'sub-cs405',
          subjectCode: 'CS405',
          subjectName: 'Software Engineering',
          shortName: 'SE',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. David Miller',
        ),
      ),
      // Saturday
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs401',
        weekday: 6,
        startTime: '09:30',
        endTime: '11:00',
        room: 'Room 105',
        facultyName: 'Dr. Robert Smith',
        classType: 'Tutorial',
        subject: const Subject(
          id: 'sub-cs401',
          subjectCode: 'CS401',
          subjectName: 'Data Structures & Algorithms',
          shortName: 'DSA',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Robert Smith',
        ),
      ),
      TimetableEntry(
        id: '',
        userId: firebaseUid,
        subjectId: 'sub-cs403',
        weekday: 6,
        startTime: '11:15',
        endTime: '12:45',
        room: 'Lab 102',
        facultyName: 'Dr. Alan Vance',
        classType: 'Lab',
        subject: const Subject(
          id: 'sub-cs403',
          subjectCode: 'CS403',
          subjectName: 'Database Management Systems',
          shortName: 'DBMS',
          branch: 'Computer Science & Engineering',
          semester: 4,
          facultyName: 'Dr. Alan Vance',
        ),
      ),
    ];

    int inserted = 0;
    for (final slot in defaultSlots) {
      try {
        final created = await _repository.createEntry(slot);
        _weeklySchedule.add(created);
        inserted++;
      } catch (e) {
        debugPrint('Error inserting seed slot: $e');
      }
    }

    _status = TimetableStateStatus.loaded;
    notifyListeners();
    return inserted;
  }
}
