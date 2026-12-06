import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../../admin/domain/models/study_note.dart';
import '../../leaderboard/data/repositories/leaderboard_repository.dart';
import '../../leaderboard/domain/models/leaderboard_models.dart';
import '../../leaderboard/domain/services/points_engine.dart';
import '../data/repositories/supabase_resources_repository.dart';

class ResourcesProvider extends ChangeNotifier {
  ResourcesProvider({ResourcesRepository? repository})
      : _repository = repository ?? const SupabaseResourcesRepository();

  final ResourcesRepository _repository;

  List<StudyNote> _notes = [];
  List<Map<String, dynamic>> _savedResources = [];
  bool _isLoading = false;
  String? _error;

  List<StudyNote> get notes => _notes;
  List<Map<String, dynamic>> get savedResources => _savedResources;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadResources(String userId, {String? subjectId}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _notes = await _repository.fetchSubjectNotes(subjectId: subjectId);
      _savedResources = await _repository.fetchSavedResources(userId);
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> bookmarkResource({
    required String userId,
    required String attachmentId,
    String? subjectId,
    String? title,
    String? filePath,
    String? roomId,
  }) async {
    try {
      await _repository.saveResourceBookmark(
        userId: userId,
        attachmentId: attachmentId,
        subjectId: subjectId,
        title: title,
        filePath: filePath,
        roomId: roomId,
      );
      _savedResources = await _repository.fetchSavedResources(userId);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to bookmark resource: $e');
      return false;
    }
  }

  Future<bool> removeBookmark({
    required String userId,
    required String bookmarkId,
  }) async {
    try {
      await _repository.removeResourceBookmark(
        userId: userId,
        bookmarkId: bookmarkId,
      );
      _savedResources.removeWhere((item) => item['id'] == bookmarkId);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Failed to remove bookmark: $e');
      return false;
    }
  }

  Future<String?> uploadDocument({
    required Uint8List bytes,
    required String fileName,
    required String subjectId,
  }) async {
    final url = await _repository.uploadStudyDocument(
      bytes: bytes,
      fileName: fileName,
      subjectId: subjectId,
    );
    if (url != null) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && uid.isNotEmpty) {
        SupabaseLeaderboardRepository().awardPoints(
          uid: uid,
          action: PointActionType.notesUploaded,
          category: LeaderboardType.notes,
          idempotencyKey: 'note_up_${uid}_${subjectId}_${fileName.hashCode}',
        );
      }
    }
    return url;
  }

  Future<void> recordDownload({
    required String userId,
    required String attachmentId,
  }) async {
    await _repository.recordDownload(userId: userId, attachmentId: attachmentId);
  }
}
