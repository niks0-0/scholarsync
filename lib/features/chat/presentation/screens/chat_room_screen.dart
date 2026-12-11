import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/uuid_helper.dart';
import '../../../admin/domain/models/chat_room.dart';
import '../../../admin/domain/models/chat_message.dart';
import '../../../auth/auth_provider.dart';
import '../../../profile/presentation/profile_provider.dart';
import '../../../leaderboard/data/repositories/leaderboard_repository.dart';
import '../../../leaderboard/domain/models/leaderboard_models.dart';
import 'package:scholarsync/core/widgets/in_app_image_viewer.dart';
import '../../../../core/utils/url_launcher_helper.dart';
import 'package:scholarsync/features/resources/presentation/resources_provider.dart';
import '../chat_provider.dart';

/// Production-Grade Student & Faculty Academic Chat Room with Safe-Lock, Anti-Spam & Reaction Engine.
class ChatRoomScreen extends StatefulWidget {
  const ChatRoomScreen({
    super.key,
    required this.room,
  });

  final ChatRoom room;

  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  ChatMessage? _replyingTo;
  bool _isSending = false;
  bool _isUploadingAttachment = false;
  DateTime? _lastSendTime;

  void _showAttachmentPickerSheet() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF1F2C34) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).padding.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Share to Lounge',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: isDark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildAttachmentOption(
                    icon: Icons.picture_as_pdf_rounded,
                    color: const Color(0xFFEF4444),
                    label: 'Document\n(PDF/Docs)',
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickDocument();
                    },
                  ),
                  _buildAttachmentOption(
                    icon: Icons.photo_library_rounded,
                    color: const Color(0xFF8B5CF6),
                    label: 'Gallery\n(Photos)',
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickImage(ImageSource.gallery);
                    },
                  ),
                  _buildAttachmentOption(
                    icon: Icons.camera_alt_rounded,
                    color: const Color(0xFFEC4899),
                    label: 'Camera\n(Instant)',
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickImage(ImageSource.camera);
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAttachmentOption({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
                border: Border.all(color: color.withValues(alpha: 0.3)),
              ),
              child: Icon(icon, color: color, size: 26),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 85);
      if (picked != null) {
        await _uploadAndSendFile(await picked.readAsBytes(), picked.name);
      }
    } catch (e) {
      debugPrint('Error picking image: $e');
    }
  }

  Future<void> _pickDocument() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'doc', 'docx', 'ppt', 'pptx', 'xls', 'xlsx', 'txt'],
      );
      if (files.isNotEmpty) {
        await _uploadAndSendFile(await files.first.xFile.readAsBytes(), files.first.name);
      }
    } catch (e) {
      debugPrint('Error picking document: $e');
    }
  }

  Future<void> _uploadAndSendFile(Uint8List bytes, String fileName) async {
    final user = context.read<AuthProvider>().currentUser;
    if (user == null) return;

    try {
      setState(() => _isUploadingAttachment = true);
      final subjectId = widget.room.subjectId ?? 'general';

      final resourcesProvider = context.read<ResourcesProvider>();
      final signedUrl = await resourcesProvider.uploadDocument(
        bytes: bytes,
        fileName: fileName,
        subjectId: subjectId,
      );

      if (!mounted) return;
      if (signedUrl != null) {
        final clientMsgId = UuidHelper.generateV4();
        await context.read<ChatProvider>().sendMessage(
              clientAssignedId: clientMsgId,
              senderId: user.uid,
              content: '📎 [Attachment: $fileName]($signedUrl)',
            );
        _scrollToBottom();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to upload file. Please try again.'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload error: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUploadingAttachment = false);
      }
    }
  }

  ChatProvider? _chatProvider;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _chatProvider = context.read<ChatProvider>();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final user = context.read<AuthProvider>().currentUser;
      final uid = user?.uid ?? 'guest_user';
      context.read<ChatProvider>().enterRoom(widget.room, userId: uid);
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _chatProvider?.leaveCurrentRoom();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent + 80,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isSending) return;

    if (widget.room.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This channel is in Safe-Lock read-only mode.'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    // Client-side rate limiting debounce (minimum 500ms between sends)
    final now = DateTime.now();
    if (_lastSendTime != null && now.difference(_lastSendTime!).inMilliseconds < 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please slow down before sending another message.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final profileProvider = context.read<ProfileProvider>();
    final userProfile = profileProvider.profile;
    final authUser = context.read<AuthProvider>().currentUser;
    final currentUserId = userProfile?.id ?? authUser?.uid ?? Supabase.instance.client.auth.currentUser?.id ?? 'anonymous';

    setState(() {
      _isSending = true;
      _lastSendTime = now;
    });

    final clientMsgId = UuidHelper.generateV4();
    _messageController.clear();
    final replyingBackup = _replyingTo;
    setState(() {
      _replyingTo = null;
    });

    final chat = context.read<ChatProvider>();
    final success = await chat.sendMessage(
      clientAssignedId: clientMsgId,
      senderId: currentUserId,
      content: text,
      replyToId: replyingBackup?.id,
    );

    if (mounted) {
      setState(() {
        _isSending = false;
      });
      if (success) {
        _scrollToBottom();
      } else {
        setState(() {
          _replyingTo = replyingBackup;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to send message. Please check connection.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  void _showMessageActionsMenu(ChatMessage message) {
    final profileProvider = context.read<ProfileProvider>();
    final currentUserId = profileProvider.profile?.id ??
        context.read<AuthProvider>().currentUser?.uid ??
        'anonymous';
    final isMe = message.senderId == currentUserId;
    const quickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;

        return Material(
          color: isDark ? const Color(0xFF1F2C34) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(context).padding.bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Handle bar
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF3F4E56) : const Color(0xFFD1D7DB),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),

              // WhatsApp-style Floating Reactions Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF111B21) : const Color(0xFFF0F2F5),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: isDark ? const Color(0xFF2A3942) : const Color(0xFFE9EDEF),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    ...quickReactions.map((emoji) {
                      final hasReacted = message.userReaction == emoji;
                      return InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          context.read<ChatProvider>().toggleReaction(
                                messageId: message.id,
                                userId: currentUserId,
                                reactionType: emoji,
                              );
                        },
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: hasReacted
                                ? const Color(0xFF00A884).withValues(alpha: 0.25)
                                : Colors.transparent,
                          ),
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      );
                    }),
                    // Extra emoji (+) button
                    InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        _openFullEmojiPicker(message);
                      },
                      borderRadius: BorderRadius.circular(24),
                      child: Container(
                        width: 38,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isDark ? const Color(0xFF202C33) : const Color(0xFFE9EDEF),
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          size: 20,
                          color: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Action List
              ListTile(
                leading: const Icon(Icons.reply_rounded, color: Color(0xFF00A884)),
                title: const Text('Reply'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _replyingTo = message);
                },
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_add_outlined, color: Color(0xFF38BDF8)),
                title: const Text('Save to Academic Resources'),
                subtitle: const Text('Directly accessible in your Resources tab', style: TextStyle(fontSize: 11)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final user = context.read<AuthProvider>().currentUser;
                  if (user == null) return;
                  final title = message.content.contains('📎 [Attachment:')
                      ? (RegExp(r'📎 \[Attachment: ([^\]]+)\]').firstMatch(message.content)?.group(1) ?? 'Attachment')
                      : (message.content.length > 50 ? '${message.content.substring(0, 50)}...' : message.content);
                  final fileUrl = RegExp(r'📎 \[Attachment: [^\]]+\]\(([^)]+)\)').firstMatch(message.content)?.group(1);
                  final ok = await context.read<ResourcesProvider>().bookmarkResource(
                        userId: user.uid,
                        attachmentId: message.id,
                        subjectId: widget.room.subjectId,
                        title: title,
                        filePath: fileUrl,
                        roomId: widget.room.id,
                      );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Saved to Academic Resources!'
                            : 'Failed to bookmark resource.'),
                        backgroundColor: ok ? AppColors.success : AppColors.error,
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy Text'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: message.content));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Message copied to clipboard'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
              if (!isMe)
                ListTile(
                  leading: const Icon(Icons.flag_outlined, color: AppColors.warning),
                  title: const Text('Report Message'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openReportDialog(message);
                  },
                ),
            ],
          ),
        ),
      );
    },
  );
  }

  void _openFullEmojiPicker(ChatMessage message) {
    final profileProvider = context.read<ProfileProvider>();
    final currentUserId = profileProvider.profile?.id ??
        context.read<AuthProvider>().currentUser?.uid ??
        'anonymous';
    const allEmojis = [
      '👍', '👎', '❤️', '🔥', '👏', '🎉',
      '💡', '🚀', '💯', '😂', '😮', '😢',
      '🙏', '✨', '🤔', '🙌', '👀', '🎯',
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F2C34),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'React with Emoji',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: allEmojis.map((emoji) {
                return InkWell(
                  onTap: () {
                    Navigator.pop(ctx);
                    context.read<ChatProvider>().toggleReaction(
                          messageId: message.id,
                          userId: currentUserId,
                          reactionType: emoji,
                        );
                  },
                  borderRadius: BorderRadius.circular(24),
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF111B21),
                      shape: BoxShape.circle,
                      border: Border.all(color: const Color(0xFF2A3942)),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 24)),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  void _openReportDialog(ChatMessage message) {
    final reasonController = TextEditingController();
    String selectedCategory = 'spam';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          backgroundColor: const Color(0xFF141418),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppDimensions.radiusLg)),
          title: const Row(
            children: [
              Icon(Icons.report_problem_rounded, color: AppColors.error),
              SizedBox(width: 8),
              Text('Report Message to Admin', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 16)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reporting author: ${message.senderName ?? message.senderId}',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              const Text('Violation Category', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white70)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('Spam / Flood'),
                    selected: selectedCategory == 'spam',
                    selectedColor: AppColors.warning.withValues(alpha: 0.25),
                    onSelected: (_) => setModalState(() => selectedCategory = 'spam'),
                  ),
                  ChoiceChip(
                    label: const Text('Harassment'),
                    selected: selectedCategory == 'harassment',
                    selectedColor: AppColors.error.withValues(alpha: 0.25),
                    onSelected: (_) => setModalState(() => selectedCategory = 'harassment'),
                  ),
                  ChoiceChip(
                    label: const Text('Inappropriate'),
                    selected: selectedCategory == 'inappropriate',
                    selectedColor: AppColors.primary.withValues(alpha: 0.25),
                    onSelected: (_) => setModalState(() => selectedCategory = 'inappropriate'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Detailed Explanation',
                  labelStyle: TextStyle(color: Colors.white70),
                  hintText: 'Describe how this message violates community safety...',
                  hintStyle: TextStyle(color: Colors.white30),
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.error),
              onPressed: () async {
                Navigator.pop(ctx);
                final profileProvider = context.read<ProfileProvider>();
                final reporterId = profileProvider.profile?.id ??
                    context.read<AuthProvider>().currentUser?.uid ??
                    'student';

                try {
                  await Supabase.instance.client.from('moderation_reports').insert({
                    'reported_user_id': message.senderId,
                    'reporter_id': reporterId,
                    'entity_type': 'message',
                    'entity_id': message.id,
                    'reason': '$selectedCategory: ${reasonController.text.trim()}',
                    'priority': selectedCategory == 'harassment' ? 'high' : 'medium',
                    'status': 'pending',
                  });
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Report submitted to moderation queue.'),
                        backgroundColor: AppColors.success,
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed to submit report: $e'), backgroundColor: AppColors.error),
                    );
                  }
                }
              },
              child: const Text('Submit Report', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    final profile = context.watch<ProfileProvider>().profile;
    final authUser = context.watch<AuthProvider>().currentUser;
    final isLocked = widget.room.isLocked;
    final currentUserId = profile?.id ?? authUser?.uid ?? Supabase.instance.client.auth.currentUser?.id;
    final isStudentSuspended = profile?.isSuspended ?? false;
    final isVerified = profile?.isVerified ?? true;
    final messages = chat.messages;

    return Scaffold(
      backgroundColor: const Color(0xFF0B141B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1F2C34),
        elevation: 1,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(
                    '# ${widget.room.name}',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Colors.white),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isLocked) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.lock_rounded, size: 14, color: AppColors.error),
                ],
              ],
            ),
            Text(
              widget.room.subjectName ?? '${widget.room.type.toUpperCase()} Lounge',
              style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.6)),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            tooltip: 'Refresh Stream',
            onPressed: () {
              final user = context.read<AuthProvider>().currentUser;
              final uid = user?.uid ?? 'guest_user';
              chat.enterRoom(widget.room, userId: uid);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Safe-Lock Read-Only Banner
          if (isLocked)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.15),
                border: const Border(bottom: BorderSide(color: AppColors.error, width: 1)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline_rounded, color: AppColors.error, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'CHANNEL IS SAFE-LOCKED (READ ONLY)',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: AppColors.error),
                        ),
                        Text(
                          widget.room.lockReason ?? 'New submissions are temporarily frozen by administration.',
                          style: const TextStyle(fontSize: 11, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          // Student Suspension / Mute Banner
          if (isStudentSuspended)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: AppColors.warning.withValues(alpha: 0.15),
              child: const Row(
                children: [
                  Icon(Icons.volume_off_rounded, color: AppColors.warning, size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Your messaging privileges are restricted.',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.warning),
                    ),
                  ),
                ],
              ),
            ),

          if (!isVerified)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: const Color(0xFFD97706).withValues(alpha: 0.15),
              child: const Row(
                children: [
                  Icon(Icons.shield_outlined, color: Color(0xFFF59E0B), size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Read-Only Preview: Community chat unlocks once Admin verifies your Student ID.',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFF59E0B)),
                    ),
                  ),
                ],
              ),
            ),

          // Message Stream
          Expanded(
            child: chat.isLoadingMessages && messages.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : messages.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.chat_bubble_outline_rounded, size: 48, color: Colors.white.withValues(alpha: 0.3)),
                            const SizedBox(height: 12),
                            const Text(
                              'Start the Conversation',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Be respectful and adhere to academic community guidelines.',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final msg = messages[index];
                          final isMe = msg.senderId == currentUserId;
                          final isDeleted = msg.isDeleted;

                          return _buildMessageBubble(msg, isMe: isMe, isDeleted: isDeleted);
                        },
                      ),
          ),

          // Replying To Preview Bar
          if (_replyingTo != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: const BoxDecoration(
                color: Color(0xFF141418),
                border: Border(top: BorderSide(color: Color(0xFF27272A))),
              ),
              child: Row(
                children: [
                  const Icon(Icons.reply_rounded, size: 16, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Replying to ${_replyingTo!.senderName ?? 'Student'}: "${_replyingTo!.content}"',
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                    onPressed: () => setState(() => _replyingTo = null),
                  ),
                ],
              ),
            ),

          // WhatsApp-style Message Input Bar
          Container(
            padding: EdgeInsets.only(
              left: 8,
              right: 8,
              top: 8,
              bottom: MediaQuery.of(context).padding.bottom + 8,
            ),
            color: const Color(0xFF0B141B),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2C34),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Share Study Resource',
                          icon: _isUploadingAttachment
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00A884)),
                                )
                              : const Icon(Icons.attach_file_rounded, color: Color(0xFF8696A0), size: 22),
                          onPressed: (!isLocked && !isStudentSuspended && isVerified && !_isUploadingAttachment)
                              ? _showAttachmentPickerSheet
                              : null,
                        ),
                        Expanded(
                          child: TextField(
                            controller: _messageController,
                            enabled: !isLocked && !isStudentSuspended && isVerified,
                            style: const TextStyle(color: Color(0xFFE9EDEF), fontSize: 15),
                            decoration: InputDecoration(
                              hintText: !isVerified
                                  ? 'ID Verification Pending'
                                  : (isLocked
                                      ? 'Channel is read-only'
                                      : (isStudentSuspended ? 'Account restricted' : 'Message')),
                              hintStyle: const TextStyle(color: Color(0xFF8696A0), fontSize: 14),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                            ),
                            maxLines: null,
                            onSubmitted: (_) => _sendMessage(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                // WhatsApp circular send button
                GestureDetector(
                  onTap: (!isLocked && !isStudentSuspended && isVerified) ? _sendMessage : null,
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: (!isLocked && !isStudentSuspended && isVerified)
                          ? const Color(0xFF00A884)
                          : const Color(0xFF202C33),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: !isVerified
                        ? const Icon(Icons.lock_outline_rounded, size: 20, color: Colors.white38)
                        : (_isSending
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                              )
                            : const Icon(Icons.send_rounded, size: 20, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSenderDetails(ChatMessage message) async {
    Map<String, dynamic>? profile;
    LeaderboardEntry? rank;
    String? collegeName;
    try {
      final row = await Supabase.instance.client
          .from('profiles')
          .select('full_name, role, college_id, branch, semester')
          .eq('id', message.senderId)
          .maybeSingle();
      if (row != null) profile = Map<String, dynamic>.from(row);
      rank = await SupabaseLeaderboardRepository().getUserRank(
        uid: message.senderId,
        type: LeaderboardType.academic,
      );
      final collegeId = profile?['college_id']?.toString();
      if (collegeId != null && collegeId.isNotEmpty) {
        try {
          final college = await Supabase.instance.client
              .from('colleges')
              .select('name')
              .eq('id', collegeId)
              .maybeSingle();
          collegeName = college?['name']?.toString();
        } catch (_) {}
      }
    } catch (_) {}

    if (!mounted) return;
    final name = profile?['full_name']?.toString() ?? message.senderName ?? 'Student';
    final role = profile?['role']?.toString() ?? message.senderRole ?? 'student';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleLarge),
              Text(role.replaceAll('_', ' ').toUpperCase(), style: Theme.of(context).textTheme.labelMedium),
              const Divider(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.leaderboard_outlined),
                title: Text(rank == null ? 'Not ranked yet' : 'Global rank #${rank.rank}'),
                subtitle: Text('${rank?.score ?? 0} RP • All-time academic score'),
              ),
              if (collegeName != null || profile?['branch'] != null || profile?['semester'] != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.school_outlined),
                  title: Text(collegeName ?? 'College'),
                  subtitle: Text([
                    if (profile?['branch'] != null) profile!['branch'].toString(),
                    if (profile?['semester'] != null) 'Semester ${profile!['semester']}',
                  ].join(' • ')),
                ),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    context.go('/leaderboard');
                  },
                  icon: const Icon(Icons.compare_arrows_rounded),
                  label: const Text('Compare on leaderboard'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg, {required bool isMe, required bool isDeleted}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // WhatsApp bubble palette
    final bubbleColor = isDeleted
        ? (isDark ? const Color(0xFF181A20) : const Color(0xFFE2E8F0))
        : (isMe
            ? (isDark ? const Color(0xFF005C4B) : const Color(0xFFE7FFDB))
            : (isDark ? const Color(0xFF202C33) : Colors.white));

    final textColor = isDeleted
        ? (isDark ? Colors.white38 : Colors.black38)
        : (isDark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21));

    final timeColor = isDark ? const Color(0xFF8696A0) : const Color(0xFF667781);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
      child: Column(
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isMe) ...[
                CircleAvatar(
                  radius: 14,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.25),
                  child: Text(
                    msg.senderName?.isNotEmpty ?? false ? msg.senderName![0].toUpperCase() : 'U',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.primary),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: GestureDetector(
                  onLongPress: isDeleted ? null : () => _showMessageActionsMenu(msg),
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.78,
                    ),
                    padding: const EdgeInsets.only(left: 12, right: 12, top: 8, bottom: 6),
                    decoration: BoxDecoration(
                      color: bubbleColor,
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(14),
                        topRight: const Radius.circular(14),
                        bottomLeft: Radius.circular(isMe ? 14 : 3),
                        bottomRight: Radius.circular(isMe ? 3 : 14),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.05),
                          blurRadius: 3,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        // WhatsApp-style sender name for group chats
                        if (!isMe && !isDeleted) ...[
                          InkWell(
                            onTap: () => _showSenderDetails(msg),
                            child: Text(
                              '${msg.senderName ?? 'Student'}  ·  ${msg.senderRole ?? 'student'}  ⓘ',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                color: Color(0xFF25D366),
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                        ],

                        // WhatsApp Quote Reply Preview
                        if (msg.replyToContent != null && msg.replyToContent!.isNotEmpty && !isDeleted) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF111B21) : const Color(0xFFF0F2F5),
                              borderRadius: BorderRadius.circular(8),
                              border: const Border(
                                left: BorderSide(color: Color(0xFF00A884), width: 3.5),
                              ),
                            ),
                            child: Text(
                              msg.replyToContent!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ),
                        ],

                        // Message body / attachment
                        _buildMessageContent(msg, isDeleted, isMe, textColor),

                        const SizedBox(height: 4),

                        // WhatsApp Bubble Footer: Time + Read Tick + Quick Menu
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              msg.createdAt != null
                                  ? () {
                                      final local = msg.createdAt!.toLocal();
                                      return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
                                    }()
                                  : '',
                              style: TextStyle(fontSize: 10, color: timeColor),
                            ),
                            if (isMe && !isDeleted) ...[
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.done_all_rounded,
                                size: 15,
                                color: Color(0xFF53BDEB), // WhatsApp blue ticks
                              ),
                            ],
                            if (!isDeleted) ...[
                              const SizedBox(width: 2),
                              InkWell(
                                onTap: () => _showMessageActionsMenu(msg),
                                borderRadius: BorderRadius.circular(10),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                                  child: Icon(
                                    Icons.expand_more_rounded,
                                    size: 16,
                                    color: timeColor,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          // WhatsApp Overlapping Reaction Badges
          if (msg.reactions.isNotEmpty && !isDeleted) ...[
            Padding(
              padding: EdgeInsets.only(
                left: isMe ? 0 : 38,
                right: isMe ? 4 : 0,
                top: 2,
              ),
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: msg.reactions.entries.map((entry) {
                  final isUserReacted = msg.userReaction == entry.key;
                  return InkWell(
                    onTap: () {
                      final uid = context.read<AuthProvider>().currentUser?.uid;
                      if (uid != null) {
                        context.read<ChatProvider>().toggleReaction(
                              messageId: msg.id,
                              userId: uid,
                              reactionType: entry.key,
                            );
                      }
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: isUserReacted
                            ? const Color(0xFF00A884).withValues(alpha: 0.25)
                            : (isDark ? const Color(0xFF1F2C34) : Colors.white),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isUserReacted
                              ? const Color(0xFF00A884)
                              : (isDark ? const Color(0xFF2A3942) : const Color(0xFFD1D7DB)),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.08),
                            blurRadius: 3,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(entry.key, style: const TextStyle(fontSize: 13)),
                          const SizedBox(width: 4),
                          Text(
                            '${entry.value}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }
  Widget _buildMessageContent(ChatMessage msg, bool isDeleted, bool isMe, Color textColor) {
    if (isDeleted) {
      return Text(
        '[Message moderated: ${msg.deletionReason ?? 'Policy violation'}]',
        style: TextStyle(
          fontSize: 13,
          fontStyle: FontStyle.italic,
          color: textColor.withValues(alpha: 0.5),
        ),
      );
    }

    final attachmentMatch = RegExp(r'📎 \[Attachment: ([^\]]+)\]\(([^)]+)\)').firstMatch(msg.content);
    if (attachmentMatch != null) {
      final fileName = attachmentMatch.group(1) ?? 'Attachment';
      final fileUrl = attachmentMatch.group(2) ?? '';
      final lowerName = fileName.toLowerCase();
      final isImage = lowerName.endsWith('.jpg') ||
          lowerName.endsWith('.jpeg') ||
          lowerName.endsWith('.png') ||
          lowerName.endsWith('.webp') ||
          lowerName.endsWith('.gif') ||
          fileUrl.toLowerCase().contains('.jpg') ||
          fileUrl.toLowerCase().contains('.jpeg') ||
          fileUrl.toLowerCase().contains('.png');

      final isPdf = lowerName.endsWith('.pdf');
      final isDoc = lowerName.endsWith('.doc') || lowerName.endsWith('.docx');
      final isXls = lowerName.endsWith('.xls') || lowerName.endsWith('.xlsx');

      // Strip the raw attachment markdown tag so users only see their typed text
      final caption = msg.content.replaceAll(RegExp(r'📎 \[Attachment: [^\]]+\]\([^)]+\)'), '').trim();

      return Column(
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (isImage)
            // WhatsApp-style Image Bubble
            GestureDetector(
              onTap: () {
                InAppImageViewer.show(context, imageUrl: fileUrl, title: fileName);
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220, maxWidth: 260),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Image.network(
                        fileUrl,
                        fit: BoxFit.cover,
                        loadingBuilder: (ctx, child, progress) {
                          if (progress == null) return child;
                          return Container(
                            height: 140,
                            width: 220,
                            color: Colors.black26,
                            alignment: Alignment.center,
                            child: const CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00A884)),
                          );
                        },
                        errorBuilder: (ctx, err, stack) => Container(
                          padding: const EdgeInsets.all(12),
                          color: Colors.black26,
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.broken_image_rounded, size: 20, color: Colors.white54),
                              SizedBox(width: 6),
                              Text('Image unavailable', style: TextStyle(fontSize: 12, color: Colors.white70)),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.5),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            // WhatsApp-style Document Card
            InkWell(
              onTap: () => UrlLauncherHelper.openDocument(context, fileUrl, title: fileName),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 260),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isMe
                      ? const Color(0xFF025142)
                      : const Color(0xFF1B272E),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isPdf
                            ? const Color(0xFFEF4444).withValues(alpha: 0.2)
                            : (isDoc
                                ? const Color(0xFF38BDF8).withValues(alpha: 0.2)
                                : const Color(0xFF10B981).withValues(alpha: 0.2)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        isPdf
                            ? Icons.picture_as_pdf_rounded
                            : (isDoc
                                ? Icons.description_rounded
                                : (isXls ? Icons.table_chart_rounded : Icons.insert_drive_file_rounded)),
                        color: isPdf
                            ? const Color(0xFFEF4444)
                            : (isDoc
                                ? const Color(0xFF38BDF8)
                                : const Color(0xFF10B981)),
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fileName,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFE9EDEF),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isPdf ? 'PDF Document • Tap to open' : (isDoc ? 'Word Document • Tap to open' : 'Document • Tap to open'),
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.25),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.open_in_new_rounded,
                        size: 16,
                        color: Color(0xFF00A884),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Render optional user caption if user wrote text alongside attachment
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              caption,
              style: TextStyle(
                fontSize: 14,
                color: textColor,
                height: 1.25,
              ),
            ),
          ],
        ],
      );
    }

    return Text(
      msg.content,
      style: TextStyle(
        fontSize: 14,
        color: textColor,
        height: 1.25,
      ),
    );
  }
}
