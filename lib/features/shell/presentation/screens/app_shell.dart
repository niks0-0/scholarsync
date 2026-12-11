import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../auth/auth_provider.dart';
import '../../../calendar/presentation/calendar_provider.dart';
import '../../../chat/presentation/chat_provider.dart';
import '../../../notifications/presentation/notification_provider.dart';
import '../../../profile/presentation/profile_provider.dart';
import '../../../timetable/presentation/timetable_provider.dart';

/// Premium Floating Glass Bottom Dock Shell — Phone-first, AMOLED optimized.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  StreamSubscription<NotificationItem>? _notifAlertSub;
  StreamSubscription<dynamic>? _calendarAlertSub;
  ChatProvider? _chatProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final user = context.read<AuthProvider>().currentUser;
      final profile = context.read<ProfileProvider>().profile;
      final notifProvider = context.read<NotificationProvider>();
      final calendarProvider = context.read<CalendarProvider>();
      final chatProvider = context.read<ChatProvider>();
      _chatProvider = chatProvider;

      if (user != null) {
        chatProvider.loadRooms(userId: user.uid, collegeId: profile?.collegeId);
        notifProvider.loadNotifications(user.uid, branch: profile?.branch);
        final timetableProvider = context.read<TimetableProvider>();
        timetableProvider.loadWeeklySchedule(user.uid).then((_) {
          NotificationService.instance.scheduleTimetableAlerts(timetableProvider.weeklySchedule);
        });
      }
      calendarProvider
          .loadEvents(
            branch: profile?.branch,
            semester: profile?.semester,
          )
          .then((_) {
        NotificationService.instance.scheduleCalendarAlerts(calendarProvider.events);
      });

      _notifAlertSub = notifProvider.liveAlertStream.listen((item) {
        if (!mounted) return;
        _showLiveBanner(
          title: item.title,
          body: item.body,
          route: '/notifications',
          icon: item.isAlert ? Icons.warning_amber_rounded : Icons.notifications_active_rounded,
          isAlert: item.isAlert,
        );
      });

      _calendarAlertSub = calendarProvider.liveAlertStream.listen((event) {
        if (!mounted) return;
        NotificationService.instance.showSystemNotification(
          id: ('cal_live_${event.id}').hashCode & 0x7fffffff,
          title: 'Calendar Alert: ${event.title}',
          body: event.description ?? 'New academic calendar event scheduled.',
          isAlert: true,
        );
        _showLiveBanner(
          title: 'Calendar Alert: ${event.title}',
          body: event.description ?? 'New academic calendar event scheduled.',
          route: '/calendar',
          icon: Icons.event_available_rounded,
          isAlert: true,
        );
      });
    });
  }

  void _showLiveBanner({
    required String title,
    required String body,
    required String route,
    required IconData icon,
    bool isAlert = false,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isAlert ? const Color(0xFF2B1215) : null,
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            Icon(icon, color: isAlert ? AppColors.error : AppColors.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  if (body.isNotEmpty)
                    Text(body, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'View',
          onPressed: () {
            if (mounted) context.push(route);
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _notifAlertSub?.cancel();
    _calendarAlertSub?.cancel();
    _chatProvider?.stopRoomInboxPolling();
    super.dispose();
  }

  void _onTap(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 600;

    if (isWide) {
      return Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: Row(
          children: [
            _WideRail(
              selectedIndex: widget.navigationShell.currentIndex,
              onSelect: _onTap,
            ),
            const VerticalDivider(thickness: 1, width: 1),
            Expanded(child: widget.navigationShell),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      extendBody: false, // ensures body ends cleanly above the bottom navigation bar
      body: widget.navigationShell,
      bottomNavigationBar: _DockedBottomBar(
        currentIndex: widget.navigationShell.currentIndex,
        onTap: _onTap,
      ),
    );
  }
}

// ── Docked AMOLED Luxury Bottom Bar (Phone) ──────────────────────────────────

class _DockedBottomBar extends StatelessWidget {
  const _DockedBottomBar({
    required this.currentIndex,
    required this.onTap,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _items = [
    _DockItem(icon: Icons.home_rounded, outlinedIcon: Icons.home_outlined, label: 'Home'),
    _DockItem(icon: Icons.calendar_month_rounded, outlinedIcon: Icons.calendar_month_outlined, label: 'Calendar'),
    _DockItem(icon: Icons.forum_rounded, outlinedIcon: Icons.forum_outlined, label: 'Community'),
    _DockItem(icon: Icons.folder_rounded, outlinedIcon: Icons.folder_outlined, label: 'Resources'),
    _DockItem(icon: Icons.person_rounded, outlinedIcon: Icons.person_outline_rounded, label: 'Profile'),
  ];

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasUnreadChat = context.select<ChatProvider, bool>((p) => p.hasUnreadRooms);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0C0C0E) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark
                ? AppColors.primary.withValues(alpha: 0.15)
                : AppColors.border.withValues(alpha: 0.7),
            width: 1,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.45)
                : Colors.black.withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(_items.length, (i) {
              final item = _items[i];
              final isSelected = currentIndex == i;
              return _DockButton(
                item: item,
                isSelected: isSelected,
                isDark: isDark,
                showDot: item.label == 'Community' && hasUnreadChat,
                onTap: () => onTap(i),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.item,
    required this.isSelected,
    required this.isDark,
    required this.showDot,
    required this.onTap,
  });

  final _DockItem item;
  final bool isSelected;
  final bool isDark;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 60,
        height: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: isSelected ? 44 : 36,
              height: isSelected ? 32 : 28,
              decoration: isSelected
                  ? BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.3),
                          blurRadius: 10,
                          spreadRadius: 0,
                        ),
                      ],
                    )
                  : null,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Stack(
                    key: ValueKey(isSelected),
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        isSelected ? item.icon : item.outlinedIcon,
                        size: isSelected ? 22 : 20,
                        color: isSelected
                            ? AppColors.primary
                            : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
                      ),
                      if (showDot)
                        Positioned(
                          top: -1,
                          right: -3,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: AppColors.error,
                              shape: BoxShape.circle,
                              border: Border.all(color: isDark ? const Color(0xFF0C0C0E) : Colors.white),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                fontSize: isSelected ? 10 : 9.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? AppColors.primary
                    : (isDark ? AppColors.darkTextSecondary : AppColors.textSecondary),
              ),
              child: Text(item.label),
            ),
          ],
        ),
      ),
    );
  }
}

class _DockItem {
  const _DockItem({
    required this.icon,
    required this.outlinedIcon,
    required this.label,
  });
  final IconData icon;
  final IconData outlinedIcon;
  final String label;
}

// ── Wide-Screen Navigation Rail ───────────────────────────────────────────────

class _WideRail extends StatelessWidget {
  const _WideRail({required this.selectedIndex, required this.onSelect});
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final hasUnreadChat = context.select<ChatProvider, bool>((p) => p.hasUnreadRooms);
    return NavigationRail(
      selectedIndex: selectedIndex,
      onDestinationSelected: onSelect,
      labelType: NavigationRailLabelType.all,
      selectedIconTheme: const IconThemeData(color: AppColors.primary),
      selectedLabelTextStyle: const TextStyle(
        color: AppColors.primary,
        fontWeight: FontWeight.bold,
      ),
      destinations: [
        NavigationRailDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home_rounded),
          label: Text('Home'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.calendar_month_outlined),
          selectedIcon: Icon(Icons.calendar_month_rounded),
          label: Text('Calendar'),
        ),
        NavigationRailDestination(
          icon: _CommunityRailIcon(icon: Icons.forum_outlined, showDot: hasUnreadChat),
          selectedIcon: _CommunityRailIcon(icon: Icons.forum_rounded, showDot: hasUnreadChat),
          label: const Text('Community'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.folder_outlined),
          selectedIcon: Icon(Icons.folder_rounded),
          label: Text('Resources'),
        ),
        NavigationRailDestination(
          icon: Icon(Icons.person_outline_rounded),
          selectedIcon: Icon(Icons.person_rounded),
          label: Text('Profile'),
        ),
      ],
    );
  }
}

class _CommunityRailIcon extends StatelessWidget {
  const _CommunityRailIcon({required this.icon, required this.showDot});

  final IconData icon;
  final bool showDot;

  @override
  Widget build(BuildContext context) => Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon),
          if (showDot)
            const Positioned(
              top: -2,
              right: -3,
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppColors.error, shape: BoxShape.circle),
                child: SizedBox(width: 8, height: 8),
              ),
            ),
        ],
      );
}
