import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/supabase_service.dart';
import '../theme/app_colors.dart';
import '../widgets/in_app_image_viewer.dart';

class UrlLauncherHelper {
  const UrlLauncherHelper._();

  static bool isImageUrl(String url, [String? title]) {
    final lower = url.toLowerCase();
    final lowerTitle = (title ?? '').toLowerCase();
    return lower.contains('.png') ||
        lower.contains('.jpg') ||
        lower.contains('.jpeg') ||
        lower.contains('.webp') ||
        lower.contains('.gif') ||
        lowerTitle.endsWith('.png') ||
        lowerTitle.endsWith('.jpg') ||
        lowerTitle.endsWith('.jpeg') ||
        lowerTitle.endsWith('.webp') ||
        lowerTitle.endsWith('.gif');
  }

  static Future<bool> openDocument(BuildContext context, String rawUrl, {String? title}) async {
    String cleanUrl = rawUrl.trim();
    if (cleanUrl.isEmpty) return false;

    // Resolve relative Supabase storage paths if needed
    if (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://')) {
      try {
        cleanUrl = SupabaseService.instance.client.storage.from('study-notes').getPublicUrl(cleanUrl);
      } catch (_) {}
    }

    if (isImageUrl(cleanUrl, title)) {
      InAppImageViewer.show(context, imageUrl: cleanUrl, title: title);
      return true;
    }

    final uri = Uri.tryParse(cleanUrl);
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invalid document link.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
      return false;
    }

    bool launched = false;

    // 1. Try launching in external application (e.g. Chrome / document viewer)
    try {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}

    // 2. Fallback to platform default
    if (!launched) {
      try {
        launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
      } catch (_) {}
    }

    // 3. Fallback to in-app browser view
    if (!launched) {
      try {
        launched = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
      } catch (_) {}
    }

    // 4. Fallback for office/pdf docs: try Google Docs Web Viewer
    if (!launched && (cleanUrl.contains('.pdf') || cleanUrl.contains('.doc') || cleanUrl.contains('.ppt') || cleanUrl.contains('.xls'))) {
      final docsViewerUri = Uri.tryParse('https://docs.google.com/viewer?url=${Uri.encodeComponent(cleanUrl)}');
      if (docsViewerUri != null) {
        try {
          launched = await launchUrl(docsViewerUri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      }
    }

    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open document in external viewer.'),
          backgroundColor: AppColors.error,
        ),
      );
    }

    return launched;
  }
}
