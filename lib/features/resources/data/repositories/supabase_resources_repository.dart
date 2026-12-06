import 'dart:typed_data';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:scholarsync/core/services/supabase_service.dart';
import 'package:scholarsync/features/admin/domain/models/study_note.dart';

abstract class ResourcesRepository {
  Future<List<StudyNote>> fetchSubjectNotes({String? subjectId, String? category});
  Future<List<Map<String, dynamic>>> fetchSavedResources(String userId);
  Future<void> saveResourceBookmark({
    required String userId,
    required String attachmentId,
    String? subjectId,
    String? title,
    String? filePath,
    String? roomId,
  });
  Future<void> removeResourceBookmark({
    required String userId,
    required String bookmarkId,
  });
  Future<String?> uploadStudyDocument({
    required Uint8List bytes,
    required String fileName,
    required String subjectId,
  });
  Future<void> recordDownload({
    required String userId,
    required String attachmentId,
  });
}

class SupabaseResourcesRepository implements ResourcesRepository {
  const SupabaseResourcesRepository();

  SupabaseClient get _client => SupabaseService.instance.client;

  @override
  Future<List<StudyNote>> fetchSubjectNotes({String? subjectId, String? category}) async {
    final List<StudyNote> results = [];
    try {
      var notesQuery = _client
          .from('notes')
          .select('*, profiles(full_name), subjects(subject_name)')
          .eq('is_deleted', false)
          .eq('status', 'approved');
      if (subjectId != null && subjectId.isNotEmpty) {
        notesQuery = notesQuery.eq('subject_id', subjectId);
      }
      final notesRes = await notesQuery.order('created_at', ascending: false).limit(50);
      if (notesRes is List) {
        final seenFiles = <String>{};
        for (final item in notesRes) {
          final note = StudyNote.fromJson(item as Map<String, dynamic>);
          final key = note.fileUrl.trim().isEmpty ? note.id : note.fileUrl.trim();
          if (seenFiles.add(key)) results.add(note);
        }
      }

      return results;
    } catch (e) {
      debugPrint('Error fetching study notes: $e');
      return results;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> fetchSavedResources(String userId) async {
    try {
      final response = await _client
          .from('saved_resources')
          .select('*')
          .eq('user_id', userId)
          .order('saved_at', ascending: false);

      if (response is List) {
        return List<Map<String, dynamic>>.from(response);
      }
      return [];
    } catch (e) {
      debugPrint('Error fetching saved resources: $e');
      return [];
    }
  }

  @override
  Future<void> saveResourceBookmark({
    required String userId,
    required String attachmentId,
    String? subjectId,
    String? title,
    String? filePath,
    String? roomId,
  }) async {
    final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    String effectiveAttachmentId = attachmentId;
    final validRoomId = (roomId != null && uuidRegex.hasMatch(roomId)) ? roomId : null;

    // Check if attachment exists in chatroom_attachments; if not, create it
    if (!uuidRegex.hasMatch(attachmentId)) {
      try {
        final attRes = await _client.from('chatroom_attachments').insert({
          'file_name': title ?? 'Shared Resource',
          'file_size_bytes': 1024,
          'storage_path': filePath ?? '',
          'is_available': true,
          if (validRoomId != null) 'room_id': validRoomId,
        }).select('id').single();
        effectiveAttachmentId = attRes['id'];
      } catch (e) {
        debugPrint('Unable to create chatroom_attachments entry: $e');
      }
    } else {
      try {
        final existing = await _client.from('chatroom_attachments').select('id').eq('id', attachmentId).maybeSingle();
        if (existing == null) {
          await _client.from('chatroom_attachments').insert({
            'id': attachmentId,
            'file_name': title ?? 'Shared Resource',
            'file_size_bytes': 1024,
            'storage_path': filePath ?? '',
            'is_available': true,
            if (validRoomId != null) 'room_id': validRoomId,
          });
        }
      } catch (_) {}
    }

    final payload = <String, dynamic>{
      'user_id': userId,
      'attachment_id': effectiveAttachmentId,
      'saved_at': DateTime.now().toIso8601String(),
      if (roomId != null && roomId.isNotEmpty) 'notes': 'room:$roomId',
    };
    if (subjectId != null && uuidRegex.hasMatch(subjectId)) {
      payload['subject_id'] = subjectId;
    }

    await _client.from('saved_resources').upsert(payload, onConflict: 'user_id,attachment_id');
  }

  @override
  Future<void> removeResourceBookmark({
    required String userId,
    required String bookmarkId,
  }) async {
    await _client.from('saved_resources').delete().eq('id', bookmarkId).eq('user_id', userId);
  }

  @override
  Future<String?> uploadStudyDocument({
    required Uint8List bytes,
    required String fileName,
    required String subjectId,
  }) async {
    try {
      final sanitizedName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final path = 'uploads/$subjectId/${DateTime.now().millisecondsSinceEpoch}_$sanitizedName';
      String bucket = 'study-notes';
      try {
        await _client.storage.from(bucket).uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(upsert: true),
        );
      } catch (e) {
        debugPrint('Upload to $bucket failed ($e), attempting fallback to avatars bucket');
        bucket = 'avatars';
        await _client.storage.from(bucket).uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(upsert: true),
        );
      }

      final publicUrl = _client.storage.from(bucket).getPublicUrl(path);
      
      try {
        final fileSize = bytes.length;
        final uid = FirebaseAuth.instance.currentUser?.uid;
        await _client.from('chatroom_attachments').insert({
          'file_name': fileName,
          'file_size_bytes': fileSize,
          'storage_path': publicUrl,
          'is_available': true,
        });

        // Also register in public.notes with status='pending' for Admin Study Notes Queue
        final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
            .hasMatch(subjectId);
        await _client.from('notes').insert({
          'title': fileName,
          'description': 'Student uploaded study material ($subjectId)',
          if (isUuid) 'subject_id': subjectId,
          if (uid != null && uid.isNotEmpty) 'uploader_id': uid,
          'file_url': publicUrl,
          'file_size_bytes': fileSize,
          'status': 'pending',
          'is_deleted': false,
        });
      } catch (e) {
        debugPrint('Warning: unable to register uploaded note: $e');
      }

      return publicUrl;
    } catch (e) {
      debugPrint('Error uploading study note to storage: $e');
      return null;
    }
  }

  @override
  Future<void> recordDownload({
    required String userId,
    required String attachmentId,
  }) async {
    try {
      await _client.from('resource_downloads').insert({
        'user_id': userId,
        'attachment_id': attachmentId,
        'status': 'completed',
      });
    } catch (e) {
      debugPrint('Error recording download in Supabase: $e');
    }
  }
}
