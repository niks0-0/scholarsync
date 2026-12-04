import 'package:flutter/material.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../domain/models/subject_attendance.dart';
import '../../domain/services/smart_attendance_insights_engine.dart';

class BunkCalculatorSheet extends StatefulWidget {
  const BunkCalculatorSheet({
    super.key,
    required this.subjects,
  });

  final List<SubjectAttendance> subjects;

  @override
  State<BunkCalculatorSheet> createState() => _BunkCalculatorSheetState();
}

class _BunkCalculatorSheetState extends State<BunkCalculatorSheet> {
  late SubjectAttendance? _selectedSubject;
  int _classesToMiss = 0;
  int _classesToAttend = 0;

  @override
  void initState() {
    super.initState();
    _selectedSubject = widget.subjects.isNotEmpty ? widget.subjects.first : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (_selectedSubject == null) {
      return const SizedBox.shrink();
    }

    final targetPct = _selectedSubject!.targetPercentage;
    final currentAttended = _selectedSubject!.attendedClasses;
    final currentTotal = _selectedSubject!.totalClasses;
    final hasHeldClasses = currentTotal > 0;

    final currentPct = hasHeldClasses
        ? (currentAttended / currentTotal) * 100.0
        : 100.0;

    // Actual calculated limits
    final safeBunks = hasHeldClasses
        ? SmartAttendanceInsightsEngine.safeBunksAvailable(
            attended: currentAttended,
            held: currentTotal,
            targetPct: targetPct,
          )
        : 0;

    final classesToRecover = hasHeldClasses
        ? SmartAttendanceInsightsEngine.classesToReachTarget(
            attended: currentAttended,
            held: currentTotal,
            targetPct: targetPct,
          )
        : 0;

    // Projected simulation calculations
    final projectedAttended = currentAttended + _classesToAttend;
    final projectedTotal = currentTotal + _classesToAttend + _classesToMiss;
    final projectedPercentage = projectedTotal == 0
        ? 100.0
        : (projectedAttended / projectedTotal) * 100.0;

    final isProjectedSafe = projectedPercentage >= targetPct;
    final statusColor =
        isProjectedSafe ? const Color(0xFF10B981) : const Color(0xFFEF4444);

    final mediaQuery = MediaQuery.of(context);

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: mediaQuery.size.height * 0.88,
        ),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          14,
          20,
          mediaQuery.viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF3F3F46) : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Title & Close
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Safe Bunk Calculator',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      'Target Cutoff: ${targetPct.toInt()}%',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Scrollable Content
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Subject picker dropdown
                    DropdownButtonFormField<SubjectAttendance>(
                      initialValue: _selectedSubject,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Select Subject',
                        prefixIcon: const Icon(Icons.book_outlined),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                        ),
                      ),
                      dropdownColor: isDark ? AppColors.darkSurfaceVariant : Colors.white,
                      items: widget.subjects.map((sub) {
                        return DropdownMenuItem(
                          value: sub,
                          child: Text(
                            '${sub.subjectCode} — ${sub.subjectName}',
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        );
                      }).toList(),
                      onChanged: (sub) {
                        if (sub != null) {
                          setState(() {
                            _selectedSubject = sub;
                            _classesToMiss = 0;
                            _classesToAttend = 0;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 14),

                    // Primary Calculation Verdict Box (The Core Calculator Output)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: !hasHeldClasses
                            ? AppColors.primary.withValues(alpha: 0.12)
                            : (currentPct >= targetPct
                                ? const Color(0xFF10B981).withValues(alpha: 0.12)
                                : const Color(0xFFEF4444).withValues(alpha: 0.12)),
                        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                        border: Border.all(
                          color: !hasHeldClasses
                              ? AppColors.primary.withValues(alpha: 0.3)
                              : (currentPct >= targetPct
                                  ? const Color(0xFF10B981).withValues(alpha: 0.3)
                                  : const Color(0xFFEF4444).withValues(alpha: 0.3)),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            !hasHeldClasses
                                ? Icons.info_outline_rounded
                                : (currentPct >= targetPct
                                    ? Icons.verified_user_rounded
                                    : Icons.warning_amber_rounded),
                            color: !hasHeldClasses
                                ? AppColors.primary
                                : (currentPct >= targetPct
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFEF4444)),
                            size: 26,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  !hasHeldClasses
                                      ? 'Initial Attendance Record'
                                      : (currentPct >= targetPct
                                          ? 'Safe to Bunk: $safeBunks Class${safeBunks == 1 ? '' : 'es'}'
                                          : 'Shortage: Need to Attend $classesToRecover Class${classesToRecover == 1 ? '' : 'es'}'),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: !hasHeldClasses
                                        ? AppColors.primary
                                        : (currentPct >= targetPct
                                            ? const Color(0xFF10B981)
                                            : const Color(0xFFEF4444)),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  !hasHeldClasses
                                      ? 'No classes held yet (0/0). Attend upcoming classes to build your attendance ratio.'
                                      : (currentPct >= targetPct
                                          ? 'You can miss up to $safeBunks class${safeBunks == 1 ? '' : 'es'} without dropping below your ${targetPct.toInt()}% minimum threshold.'
                                          : 'You cannot miss any classes. You must attend the next $classesToRecover consecutive class${classesToRecover == 1 ? '' : 'es'} to recover to ${targetPct.toInt()}%.'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white70 : Colors.black87,
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Current vs Projected Comparison Card
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkSurfaceVariant : AppColors.surfaceVariant,
                        borderRadius: BorderRadius.circular(AppDimensions.radiusLg),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Column(
                            children: [
                              Text(
                                'Current Status',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                hasHeldClasses ? '${currentPct.toStringAsFixed(1)}%' : '0.0%',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                '$currentAttended/$currentTotal',
                                style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                              ),
                            ],
                          ),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                          ),
                          Column(
                            children: [
                              Text(
                                'Projected Status',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${projectedPercentage.toStringAsFixed(1)}%',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: statusColor,
                                ),
                              ),
                              Text(
                                '$projectedAttended/$projectedTotal',
                                style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    Text(
                      'SIMULATE FUTURE CLASSES',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: isDark ? AppColors.darkTextSecondary : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Interactive Steppers
                    _buildStepperRow(
                      context,
                      label: 'Classes to Skip / Bunk',
                      value: _classesToMiss,
                      color: const Color(0xFFEF4444),
                      onDecrement: () {
                        if (_classesToMiss > 0) setState(() => _classesToMiss--);
                      },
                      onIncrement: () {
                        setState(() => _classesToMiss++);
                      },
                    ),
                    const SizedBox(height: 12),
                    _buildStepperRow(
                      context,
                      label: 'Classes to Attend',
                      value: _classesToAttend,
                      color: const Color(0xFF10B981),
                      onDecrement: () {
                        if (_classesToAttend > 0) setState(() => _classesToAttend--);
                      },
                      onIncrement: () {
                        setState(() => _classesToAttend++);
                      },
                    ),
                    const SizedBox(height: 16),

                    // Simulation summary verdict
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppDimensions.radiusMd),
                        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isProjectedSafe ? Icons.check_circle_rounded : Icons.warning_rounded,
                            color: statusColor,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              isProjectedSafe
                                  ? 'Safe! Projected attendance (${projectedPercentage.toStringAsFixed(1)}%) stays above your ${targetPct.toInt()}% requirement.'
                                  : 'Alert! Projected attendance drops to ${projectedPercentage.toStringAsFixed(1)}% (below ${targetPct.toInt()}% requirement by ${(targetPct - projectedPercentage).toStringAsFixed(1)}%).',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepperRow(
    BuildContext context, {
    required String label,
    required int value,
    required Color color,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Row(
          children: [
            IconButton.outlined(
              onPressed: onDecrement,
              icon: const Icon(Icons.remove_rounded, size: 16),
              visualDensity: VisualDensity.compact,
            ),
            Container(
              width: 36,
              alignment: Alignment.center,
              child: Text(
                '$value',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: value > 0
                      ? color
                      : (isDark ? AppColors.darkTextPrimary : AppColors.textPrimary),
                ),
              ),
            ),
            IconButton.outlined(
              onPressed: onIncrement,
              icon: const Icon(Icons.add_rounded, size: 16),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ],
    );
  }
}
