import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../auth/auth_provider.dart';
import '../notification_provider.dart';

class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});

  @override
  State<NotificationCenterScreen> createState() => _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  String _selectedCategory = 'All';

  static const List<String> _studentCategories = [
    'All',
    'Alerts',
    'Information',
    'Attendance',
    'Calendar',
    'Announcements',
    'Resources',
  ];

  static const List<String> _adminCategories = [
    'All',
    'Alerts',
    'Registrations',
    'Notes',
    'Moderation',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final user = context.read<AuthProvider>().currentUser;
      final notif = context.read<NotificationProvider>();
      final cleanEmail = (user?.email ?? '').trim().toLowerCase();
      final isAdmin = cleanEmail.startsWith('admin@') || cleanEmail.contains('admin');
      if (isAdmin) {
        notif.loadAdminNotifications();
      } else if (user != null) {
        notif.loadNotifications(user.uid);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final notifProvider = context.watch<NotificationProvider>();

    final authUser = context.watch<AuthProvider>().currentUser;
    final cleanEmail = (authUser?.email ?? '').trim().toLowerCase();
    final isAdmin = cleanEmail.startsWith('admin@') || cleanEmail.contains('admin');

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          tooltip: 'Back',
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(isAdmin ? '/admin' : '/home');
            }
          },
        ),
        title: const Text('Notification Center'),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.done_all_rounded),
            tooltip: 'Mark All Read',
            onPressed: () {
              notifProvider.markAllRead(
                authUser?.uid ?? '__admin__',
                isAdmin: isAdmin,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppDimensions.spacingLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Category Choice Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: (() {
                    final email = (context.read<AuthProvider>().currentUser?.email ?? '').trim().toLowerCase();
                    final isAdmin = email.startsWith('admin@') || email.contains('admin');
                    return isAdmin ? _adminCategories : _studentCategories;
                  })().map((cat) {
                    final isSelected = _selectedCategory == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(cat),
                        selected: isSelected,
                        selectedColor: AppColors.primary,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : colorScheme.onSurface,
                        ),
                        onSelected: (_) => setState(() => _selectedCategory = cat),
                      ),
                    );
                  }).toList(),
                ),
              ),

              const SizedBox(height: AppDimensions.spacingLg),

              // Filtered Notifications (Alerts vs Information)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final filtered = notifProvider.notifications.where((item) {
                      if (_selectedCategory == 'All') return true;
                      if (_selectedCategory == 'Alerts') return item.isAlert;
                      if (_selectedCategory == 'Information') return !item.isAlert;
                      return item.category.toLowerCase() == _selectedCategory.toLowerCase();
                    }).toList();

                    if (filtered.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.notifications_paused_outlined, size: 54, color: colorScheme.onSurfaceVariant),
                            const SizedBox(height: 12),
                            Text(
                              "You're all caught up! 🎉",
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'No notifications in $_selectedCategory right now.',
                              style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      );
                    }

                    return ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final isAlert = item.isAlert;
                        final accent = isAlert ? AppColors.error : AppColors.primary;
                        final badgeLabel = isAlert ? 'ALERT' : 'INFO';
                        final localTs = item.timestamp.toLocal();
                        final timeStr =
                            '${localTs.hour.toString().padLeft(2, '0')}:${localTs.minute.toString().padLeft(2, '0')}';

                        return InkWell(
                          borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                          onTap: () {
                            if (!item.isRead) {
                              notifProvider.markNotificationRead(
                                item.id,
                                userId: authUser?.uid,
                                isAdmin: isAdmin,
                              );
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.all(AppDimensions.spacingMd),
                            decoration: BoxDecoration(
                              color: item.isRead
                                  ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.2)
                                  : (isAlert
                                      ? AppColors.error.withValues(alpha: 0.08)
                                      : colorScheme.surfaceContainerHighest.withValues(alpha: 0.45)),
                              borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                              border: Border.all(
                                color: item.isRead
                                    ? colorScheme.outlineVariant.withValues(alpha: 0.4)
                                    : (isAlert
                                        ? AppColors.error.withValues(alpha: 0.45)
                                        : AppColors.primary.withValues(alpha: 0.3)),
                                width: (!item.isRead && isAlert) ? 1.4 : 1,
                              ),
                            ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: accent.withValues(alpha: 0.18),
                                child: Icon(
                                  isAlert ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
                                  color: accent,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: accent.withValues(alpha: 0.18),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            badgeLabel,
                                            style: TextStyle(
                                              color: accent,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          item.category.toUpperCase(),
                                          style: textTheme.labelSmall?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                            fontSize: 10,
                                          ),
                                        ),
                                        const Spacer(),
                                        Text(
                                          timeStr,
                                          style: textTheme.labelSmall?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      item.title,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                    if (item.body.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        item.body,
                                        style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
