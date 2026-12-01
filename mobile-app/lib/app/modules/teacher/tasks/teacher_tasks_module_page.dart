import 'package:flutter/material.dart';
import '../../../../core/theme/app_theme.dart';
import 'teacher_tasks_page.dart';
import '../daily_tasks/teacher_daily_tasks_page.dart';

// REQ-FEAT (2026-12-01): single "Tasks" entry point, merging what used to
// be two separate dashboard tiles/routes - My Tasks (admin-assigned, one-
// off tasks with a deadline - teacher_tasks_page) and Daily Tasks, renamed
// "Regular Tasks" here (recurring day-to-day checklist items -
// teacher_daily_tasks_page). Both pages already support `embedded: true`
// to render just their body, so this wrapper just adds the tab switcher,
// same pattern as teacher_exams_page.dart's Monthly Test/Main Exams merge.
// Neither tab has its own internal drill-down navigation (both are flat
// lists), so unlike that merge, no PopScope/GlobalKey back-button handling
// is needed here - the default single-level Navigator.pop is already
// correct.
class TeacherTasksModulePage extends StatefulWidget {
  const TeacherTasksModulePage({super.key});
  @override
  State<TeacherTasksModulePage> createState() => _TeacherTasksModulePageState();
}

class _TeacherTasksModulePageState extends State<TeacherTasksModulePage> {
  int _tab = 0; // 0 = My Tasks, 1 = Regular Tasks

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
        title: const Text('Tasks'),
      ),
      body: Column(children: [
        _buildTabBar(),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: const [
              TeacherTasksPage(embedded: true),
              TeacherDailyTasksPage(embedded: true),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _buildTabBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.navy.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: _tabButton('My Tasks', 0)),
        Expanded(child: _tabButton('Regular Tasks', 1)),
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
