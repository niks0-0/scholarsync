import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/services/supabase_service.dart';
import '../../domain/models/user_profile.dart';
import '../../domain/models/user_role.dart';
import '../../domain/repositories/profile_repository.dart';

/// Implementation of [ProfileRepository] using Supabase PostgREST with local fallback caching.
///
/// Uses the Firebase Auth UID (`profiles.id`) as the primary key.
/// All queries pass through RLS policy `id = firebase_uid()`.
class SupabaseProfileRepository implements ProfileRepository {
  const SupabaseProfileRepository();

  static const String _tableName = 'profiles';
  static const String _cachePrefix = 'scholarsync_user_profile_';

  @override
  Future<UserProfile?> getProfile(String firebaseUid) async {
    try {
      final response = await SupabaseService.instance.client
          .from(_tableName)
          .select()
          .eq('id', firebaseUid)
          .maybeSingle();

      if (response != null) {
        var profile = UserProfile.fromJson(response);
        final cached = await _getCachedProfile(firebaseUid);
        if (cached != null) {
          // Preserve locally tracked streak if DB doesn't store active_days/last_active_at.
          if ((response['active_days'] == null) && cached.activeDays > profile.activeDays) {
            profile = profile.copyWith(
              activeDays: cached.activeDays,
              lastActiveAt: cached.lastActiveAt,
            );
          }
          // Never downgrade a completed local profile to an incomplete DB row.
          if (cached.onboardingCompleted && !profile.onboardingCompleted) {
            profile = cached;
            updateProfile(cached);
          }
        }
        await _cacheProfile(profile);
        return profile;
      }
    } catch (e) {
      debugPrint('SupabaseProfileRepository.getProfile error: $e');
    }

    return _getCachedProfile(firebaseUid);
  }

  @override
  Future<UserProfile> createProfile(UserProfile profile) async {
    _cacheProfile(profile);
    try {
      final response = await SupabaseService.instance.client
          .from(_tableName)
          .upsert(profile.toDbMap(), onConflict: 'id')
          .select()
          .single();

      final created = UserProfile.fromJson(response);
      _cacheProfile(created);
      return created;
    } catch (e) {
      debugPrint('SupabaseProfileRepository.createProfile error: $e');
      return profile;
    }
  }

  @override
  Future<UserProfile> updateProfile(UserProfile profile) async {
    _cacheProfile(profile);
    try {
      final response = await SupabaseService.instance.client
          .from(_tableName)
          .upsert(profile.toDbMap(), onConflict: 'id')
          .select()
          .single();

      var updated = UserProfile.fromJson(response);
      if (response['active_days'] == null) {
        updated = updated.copyWith(
          activeDays: profile.activeDays,
          lastActiveAt: profile.lastActiveAt,
        );
      }
      await _cacheProfile(updated);
      return updated;
    } catch (e) {
      debugPrint('SupabaseProfileRepository.updateProfile error: $e');
      return profile;
    }
  }

  Future<void> _cacheProfile(UserProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_cachePrefix${profile.id}', jsonEncode(profile.toJson()));
      await prefs.setString('scholarsync_last_active_uid', profile.id);
    } catch (_) {}
  }

  Future<UserProfile?> _getCachedProfile(String firebaseUid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString('$_cachePrefix$firebaseUid');
      if (jsonStr != null && jsonStr.isNotEmpty) {
        return UserProfile.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<UserProfile> ensureProfileExists({
    required String firebaseUid,
    required String email,
    required String fullName,
    String? avatarUrl,
    String authProvider = 'google.com',
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final isAdminAccount = cleanEmail == 'admin@scholarsync.com' ||
        cleanEmail == 'admin' ||
        cleanEmail.startsWith('admin@') ||
        cleanEmail.contains('admin');
    final isDemoStudent = cleanEmail == 'student@scholarsync.com';

    // 1. Try to fetch existing profile
    try {
      var existing = await getProfile(firebaseUid);

      // Defensive fallback: check if local cache has profile matching this email (e.g. on re-login)
      if (existing == null && cleanEmail.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final keys = prefs.getKeys().where((k) => k.startsWith(_cachePrefix));
        for (final k in keys) {
          final raw = prefs.getString(k);
          if (raw != null && raw.isNotEmpty) {
            try {
              final cached = UserProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
              if (cached.email.trim().toLowerCase() == cleanEmail) {
                // copyWith has no id param — reconstruct with the new UID.
                existing = UserProfile(
                  id: firebaseUid,
                  email: cached.email,
                  fullName: cached.fullName,
                  avatarUrl: cached.avatarUrl,
                  authProvider: cached.authProvider,
                  onboardingCompleted: cached.onboardingCompleted,
                  role: cached.role,
                  collegeId: cached.collegeId,
                  branch: cached.branch,
                  semester: cached.semester,
                  division: cached.division,
                  academicYear: cached.academicYear,
                  rollNumber: cached.rollNumber,
                  enrollmentNumber: cached.enrollmentNumber,
                  isSuspended: cached.isSuspended,
                  suspensionReason: cached.suspensionReason,
                  verificationStatus: cached.verificationStatus,
                  collegeIdCardUrl: cached.collegeIdCardUrl,
                  legalAcceptedAt: cached.legalAcceptedAt,
                  activeDays: cached.activeDays,
                  lastActiveAt: cached.lastActiveAt,
                );
                await _cacheProfile(existing);
                break;
              }
            } catch (_) {}
          }
        }
      }

      if (existing != null) {
        if (isAdminAccount || existing.role.isAdmin) {
          if (!existing.role.isAdmin || !existing.onboardingCompleted || existing.verificationStatus != 'verified') {
            final updated = existing.copyWith(
              role: UserRole.superAdmin,
              onboardingCompleted: true,
              verificationStatus: 'verified',
            );
            return await updateProfile(updated);
          }
        } else if (isDemoStudent) {
          if (!existing.onboardingCompleted || existing.verificationStatus != 'verified') {
            final updated = existing.copyWith(
              fullName: existing.fullName.isNotEmpty ? existing.fullName : 'ScholarSync Student',
              role: UserRole.student,
              branch: existing.branch ?? 'Computer Science & Engineering',
              semester: existing.semester ?? 4,
              division: existing.division ?? 'A',
              academicYear: existing.academicYear ?? 'Second Year (SY)',
              rollNumber: existing.rollNumber ?? '26',
              enrollmentNumber: existing.enrollmentNumber ?? 'CS2026026',
              onboardingCompleted: true,
              verificationStatus: 'verified',
              legalAcceptedAt: existing.legalAcceptedAt ?? DateTime.now(),
            );
            return await updateProfile(updated);
          }
        } else if (!existing.onboardingCompleted && (existing.branch != null || existing.collegeId != null || existing.semester != null)) {
          final updated = existing.copyWith(onboardingCompleted: true);
          await _cacheProfile(updated);
          try {
            await updateProfile(updated);
          } catch (_) {}
          return updated;
        }
        return existing;
      }
    } catch (_) {
      // Continue to create or return profile
    }

    // 2. Profile missing -> Create new profile directly with pre-seeded demo values
    final newProfile = UserProfile(
      id: firebaseUid,
      email: email,
      fullName: isAdminAccount ? 'Master App Admin' : (isDemoStudent ? 'ScholarSync Student' : fullName),
      avatarUrl: avatarUrl,
      authProvider: authProvider,
      role: isAdminAccount ? UserRole.superAdmin : UserRole.student,
      branch: isDemoStudent ? 'Computer Science & Engineering' : null,
      semester: isDemoStudent ? 4 : null,
      division: isDemoStudent ? 'A' : null,
      academicYear: isDemoStudent ? 'Second Year (SY)' : null,
      rollNumber: isDemoStudent ? '26' : null,
      enrollmentNumber: isDemoStudent ? 'CS2026026' : null,
      onboardingCompleted: isAdminAccount || isDemoStudent,
      verificationStatus: (isAdminAccount || isDemoStudent) ? 'verified' : 'pending_verification',
      legalAcceptedAt: (isAdminAccount || isDemoStudent) ? DateTime.now() : null,
    );

    try {
      return await createProfile(newProfile);
    } catch (e) {
      debugPrint('Profile creation note: $e');
      return newProfile;
    }
  }
}
