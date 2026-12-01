import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import 'teacher_attendance_page.dart';
import '../my_attendance/teacher_my_attendance_page.dart';

// REQ-FEAT (2026-12-01): single "Attendance" entry point, merging what used
// to be two separate destinations - the bottom-nav "Attendance" tab
// (class attendance marking, now the "Student Attendance" tab here -
// teacher_attendance_page) and the dashboard's "My Attendance" tile (the
// teacher's own punch in/out history, now "Teacher Attendance" -
// teacher_my_attendance_page). Both pages already support `embedded: true`
// to render just their body, same pattern as teacher_exams_page.dart's
// Monthly Test/Main Exams merge. Neither tab has internal drill-down
// navigation (both are flat), so no PopScope/GlobalKey back-button handling
// is needed here.
class TeacherAttendanceModulePage extends StatefulWidget {
  final bool embedded;
  const TeacherAttendanceModulePage({super.key, this.embedded = false});
  @override
  State<TeacherAttendanceModulePage> createState() => _TeacherAttendanceModulePageState();
}

class _TeacherAttendanceModulePageState extends State<TeacherAttendanceModulePage> {
  int _tab = 0; // 0 = Teacher Attendance, 1 = Student Attendance

  @override
  Widget build(BuildContext context) {
    final body = Column(children: [
      _buildTabBar(),
      Expanded(
        child: IndexedStack(
          index: _tab,
          children: const [
            TeacherMyAttendancePage(embedded: true),
            TeacherAttendancePage(embedded: true),
          ],
        ),
      ),
    ]);

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
        title: const Text('Attendance'),
      ),
      body: body,
    );
  }

  Widget _buildTabBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.navy.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: _tabButton('Teacher Attendance', 0)),
        Expanded(child: _tabButton('Student Attendance', 1)),
      ]),
    ),
  );

  Widget _tabButton(String label, int index) {
    final active = _tab == index;
    return GestureDetector(
      onTap: () => setState(() => _tab = index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? AppColors.navy : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: active ? AppShadows.card : null,
        ),
        child: Center(child: Text(label,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: active ? Colors.white : AppColors.textLight))),
      ),
    );
  }
}
