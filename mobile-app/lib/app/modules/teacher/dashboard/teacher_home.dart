import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/utils/recent_notices.dart';
import '../../../../core/utils/app_update.dart';
import '../../../../common/widgets/s3_image.dart';
import '../../../../common/widgets/notification_bell.dart';
import '../../../../common/widgets/recent_notices_sheet.dart';
import '../../../../common/widgets/birthday_celebration_overlay.dart';
import '../../../../app/routes/app_routes.dart';
import '../attendance/teacher_attendance_module_page.dart';
import '../exams/teacher_exams_page.dart';
import '../homework/teacher_homework_page.dart';
import '../notices/teacher_notices_page.dart';
import '../admin_workspace/admin_workspace_home.dart';
import 'teacher_dashboard_tab.dart';

class TeacherHome extends StatefulWidget {
  const TeacherHome({super.key});
  @override
  State<TeacherHome> createState() => _TeacherHomeState();
}

class _TeacherHomeState extends State<TeacherHome> with SingleTickerProviderStateMixin {
  int _tab = 0;
  List<Map<String, dynamic>> _recent = [];

  // Two independent dimensions (STAFF-APP-DESIGN-FIXED.md §1/§4) - teacher
  // status and admin-link are never inferred from each other:
  //   - isTeacher && hasAdminWorkspace  -> Teacher+Admin combo: existing 5
  //     Teacher tabs stay exactly as-is, Admin Workspace is appended as a
  //     6th tab (never inserted before the others, so every existing
  //     index - including _noticesTabIndex below - stays correct).
  //   - !isTeacher && hasAdminWorkspace -> admin-only (non-teaching)
  //     linked account: the Teacher tabs/dashboard are irrelevant to this
  //     person (nothing to teach), so Admin Workspace REPLACES them as
  //     the entire app instead of sitting alongside them - see build()'s
  //     early branch. Not an additive case like the one above.
  //   - !hasAdminWorkspace (either isTeacher value) -> unchanged existing
  //     behavior, the common case for every real account today.
  bool get _isTeacher => AuthService.to.profile.value?['type'] == 'teaching';
  bool get _hasAdminWorkspace => AuthService.to.profile.value?['admin_role'] != null;

  List<Widget> get _pages => [
    const TeacherDashboardTab(),
    const TeacherAttendanceModulePage(embedded: true),
    const TeacherExamsPage(embedded: true),
    const TeacherHomeworkPage(embedded: true),
    const TeacherNoticesPage(embedded: true),
    if (_hasAdminWorkspace) const AdminWorkspaceHome(embedded: true),
  ];

  static const _noticesTabIndex = 4;
  String? _userKey; // 'teacher_<employeeId>', used for once-a-day popup + swipe dismissals

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadNotifications();
      checkForAppUpdate(context);
    });
  }

  // REQ-BUG-069 (2026-11-20 full-system audit): no try/catch - a network
  // blip here just silently failed (unhandled Future rejection, no
  // user-visible impact since nothing else depends on it completing), but
  // wrapped for consistency with the rest of the codebase's load methods.
  Future<void> _loadNotifications() async {
    try {
      final profile     = AuthService.to.profile.value ?? {};
      final employeeId  = profile['id'] as String?;
      final sessionToken = AuthService.to.sessionToken;
      if (employeeId == null || sessionToken == null) return;
      _userKey = 'teacher_$employeeId';
      final ownClass = profile['class_name'] as String?;

      // Merge Notices with newly assigned Tasks, targeted admin Alerts
      // (attendance reminders, edit-request approvals), and upcoming-exam
      // reminders into one feed - each is "something new for this teacher"
      // the same way a notice is.
      final notices = await SupabaseService.fetchNotices(
        audiences: const ['Everyone', 'All Staff', 'Management'],
      );
      final taskAssignments = await SupabaseService.fetchTeacherTasks(employeeId, sessionToken);
      final alerts = await SupabaseService.fetchTeacherAlerts(employeeId, sessionToken);

      // Same exam sets the Monthly Test tab itself shows for this teacher -
      // mine plus (if a class teacher) whatever's been set for their own
      // class, de-duplicated since a teacher can appear in both.
      final mineExams = await SupabaseService.fetchExams(employeeId: employeeId, sessionToken: sessionToken, createdBy: employeeId);
      final classExams = (ownClass != null && ownClass.isNotEmpty)
          ? await SupabaseService.fetchExams(employeeId: employeeId, sessionToken: sessionToken, classNames: [ownClass])
          : <Map<String, dynamic>>[];
      final examsById = <String, Map<String, dynamic>>{};
      for (final e in [...mineExams, ...classExams]) { examsById[e['id'] as String] = e; }
      final officialExams = await SupabaseService.fetchOfficialExams();

      final birthday = birthdayNoticeItem(profile['dob'] as String?);

      final combined = [
        ...notices,
        ...taskAssignments.map(taskAsNoticeItem),
        ...alerts.map(alertAsNoticeItem),
        ...monthlyTestReminders(examsById.values.toList()),
        ...officialExamReminders(officialExams),
        if (birthday != null) birthday,
      ];

      final visible = await visibleRecentNotices(combined, _userKey!);
      if (!mounted) return;
      setState(() => _recent = visible);

      // Full-screen confetti + photo celebration, separate from (and shown
      // before) the regular notice popup below - once per day, same idiom as
      // shouldShowNoticePopupToday, just its own storage key.
      if (birthday != null) {
        final shouldCelebrate = await shouldShowNoticePopupToday('birthday_celebration_shown_teacher_$employeeId');
        if (shouldCelebrate && mounted) {
          final name = profile['name'] as String? ?? '';
          await showBirthdayCelebration(context,
            name: name.isEmpty ? 'Teacher' : name.split(' ').first,
            photoKey: profile['photo_url'] as String?,
          );
        }
      }
      if (!mounted || visible.isEmpty) return;

      final shouldShow = await shouldShowNoticePopupToday('notif_popup_shown_teacher_$employeeId');
      if (shouldShow && mounted) _showNotifications();
    } catch (e) {
      // Background enrichment only (notification bell) - no user-visible
      // loading/error state to update, just stop silently.
    }
  }

  void _showNotifications() {
    if (_userKey == null) return;
    showRecentNoticesSheet(
      context,
      notices: _recent,
      userKey: _userKey!,
      onViewAll: () => _setTab(_noticesTabIndex),
      onDismissed: (notice) => setState(() => _recent.removeWhere((n) => n['id'] == notice['id'])),
      onItemTap: (notice) {
        if (notice['_isTask'] == true) Get.toNamed(Routes.teacherTasks);
        if (notice['_isAlert'] == true) _setTab(1); // Attendance tab
        if (notice['_isExam'] == true) _setTab(2); // Marks (Exams & Marks) tab
      },
    );
  }

  void _setTab(int i) {
    if (i == _tab) return;
    HapticFeedback.selectionClick();
    setState(() => _tab = i);
  }

  @override
  Widget build(BuildContext context) {
    final profile = AuthService.to.profile.value ?? {};
    final name    = profile['name'] as String? ?? 'Teacher';
    final className  = profile['class_name'] as String? ?? '';
    final sectionName = profile['section_name'] as String? ?? '';
    final classLabel  = className.isEmpty ? '' : (sectionName.isEmpty ? className : '$className - $sectionName');
    final isSupportingTeacher = profile['is_supporting_teacher'] == true;

    // Admin-only (non-teaching) linked account: Admin Workspace IS the
    // app, not a tab within it - no Teacher tabs, no bottom nav (a single
    // destination needs none; module-to-module navigation already goes
    // through Get.to() push routes). Still reuses this same AppBar
    // (greeting/notifications/profile/logout all still apply to an admin
    // account) - nothing here is admin-specific enough to need its own.
    if (!_isTeacher && _hasAdminWorkspace) {
      return Scaffold(
        body: const AdminWorkspaceHome(embedded: true),
        appBar: _buildAppBar(profile, name, classLabel, isSupportingTeacher),
      );
    }

    return Scaffold(
      extendBody: true,
      body: _pages[_tab],
      appBar: _buildAppBar(profile, name, classLabel, isSupportingTeacher),
      bottomNavigationBar: _AnimatedBottomNav(
        currentIndex: _tab,
        onTap: _setTab,
        showAdminWorkspace: _hasAdminWorkspace,
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(Map profile, String name, String classLabel, bool isSupportingTeacher) {
    final photoKey = profile['photo_url'] as String?;
    return PreferredSize(
      preferredSize: const Size.fromHeight(64),
      child: Container(
        decoration: const BoxDecoration(gradient: AppColors.navyGradient),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Hello, ${name.split(' ').first}',
                      style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white, fontFamily: 'Poppins')),
                    if (classLabel.isNotEmpty)
                      Text('${isSupportingTeacher ? 'Supporting Teacher' : 'Class Teacher'} · $classLabel',
                        style: const TextStyle(fontSize: 11, color: Colors.white60, fontFamily: 'Poppins')),
                  ],
                ),
              ),
              NotificationBell(
                count: _recent.length,
                onTap: _showNotifications,
              ),
              const SizedBox(width: 14),
              GestureDetector(
                onTap: () => Get.toNamed(Routes.teacherProfile),
                child: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: .4), width: 2),
                  ),
                  child: ClipOval(
                    child: S3Image(
                      s3Key: photoKey,
                      width: 40, height: 40,
                      fallback: (_) => Container(
                        color: Colors.white.withValues(alpha: .2),
                        child: const Icon(Icons.person, color: Colors.white, size: 22),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                icon: const Icon(Icons.logout_rounded, color: Colors.white70, size: 20),
                onPressed: () async {
                  HapticFeedback.mediumImpact();
                  final confirm = await Get.dialog<bool>(AlertDialog(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                    title: const Text('Sign Out', style: TextStyle(fontWeight: FontWeight.w700)),
                    content: const Text('Are you sure you want to sign out?'),
                    actions: [
                      TextButton(onPressed: () => Get.back(result: false), child: const Text('Cancel')),
                      TextButton(
                        onPressed: () => Get.back(result: true),
                        child: const Text('Sign Out', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700))),
                    ],
                  ));
                  if (confirm == true) AuthService.to.signOut();
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// Animated Bottom Navigation Bar
// ──────────────────────────────────────────────────────────────────────────────

class _AnimatedBottomNav extends StatelessWidget {
  final int currentIndex;
  final void Function(int) onTap;
  final bool showAdminWorkspace;

  const _AnimatedBottomNav({required this.currentIndex, required this.onTap, this.showAdminWorkspace = false});

  static const _baseItems = [
    _NavItem(icon: Icons.home_outlined,          active: Icons.home_rounded,       label: 'Home'),
    _NavItem(icon: Icons.fact_check_outlined,    active: Icons.fact_check_rounded, label: 'Attendance'),
    _NavItem(icon: Icons.grading_outlined,       active: Icons.grading,            label: 'Marks'),
    _NavItem(icon: Icons.assignment_outlined,    active: Icons.assignment_rounded,  label: 'Homework'),
    _NavItem(icon: Icons.notifications_outlined, active: Icons.notifications_rounded, label: 'Notices'),
  ];
  static const _adminItem = _NavItem(icon: Icons.admin_panel_settings_outlined, active: Icons.admin_panel_settings_rounded, label: 'Admin');

  List<_NavItem> get _items => [..._baseItems, if (showAdminWorkspace) _adminItem];

  @override
  Widget build(BuildContext context) => Container(
    height: 72,
    decoration: const BoxDecoration(
      color: Colors.white,
      boxShadow: AppShadows.nav,
    ),
    child: Row(
      children: List.generate(_items.length, (i) {
        final item  = _items[i];
        final active = currentIndex == i;
        return Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(i),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.symmetric(horizontal: active ? 18 : 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: active ? AppColors.navy.withValues(alpha: .08) : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
                    child: Icon(
                      active ? item.active : item.icon,
                      key: ValueKey(active),
                      color: active ? AppColors.navy : AppColors.textHint,
                      size: active ? 24 : 22,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                    color: active ? AppColors.navy : AppColors.textHint,
                    fontFamily: 'Poppins',
                  ),
                  child: Text(item.label),
                ),
              ],
            ),
          ),
        );
      }),
    ),
  );
}

class _NavItem {
  final IconData icon;
  final IconData active;
  final String label;
  const _NavItem({required this.icon, required this.active, required this.label});
}
