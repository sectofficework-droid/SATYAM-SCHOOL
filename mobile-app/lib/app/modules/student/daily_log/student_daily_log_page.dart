import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/supabase_service.dart';

// Read-only view of student_daily_log (REQ-FEAT-017) - this teacher-filled
// per-subject diary (Homework/Classwork/Attentiveness/Diary, one row per
// class+date+subject) previously had no student-facing counterpart at all;
// a student/parent had no way to see what was logged about them on a given
// day. Grouped by date (most recent first), one row per subject.
class StudentDailyLogPage extends StatefulWidget {
  final bool embedded;
  const StudentDailyLogPage({super.key, this.embedded = false});
  @override
  State<StudentDailyLogPage> createState() => _StudentDailyLogPageState();
}

const _fields = [
  ('homework_done', 'Homework', Icons.assignment_rounded),
  ('classwork_done', 'Classwork', Icons.edit_note_rounded),
  ('attentive', 'Attentiveness', Icons.visibility_rounded),
  ('diary_done', 'Diary', Icons.menu_book_rounded),
];

class _StudentDailyLogPageState extends State<StudentDailyLogPage> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final profile = AuthService.to.profile.value ?? {};
      final studentId = profile['id'] as String? ?? '';
      final sessionToken = AuthService.to.sessionToken;
      final rows = sessionToken != null
          ? await SupabaseService.fetchMyDailyLog(studentId, sessionToken)
          : <Map<String, dynamic>>[];
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Failed to load daily progress.'; });
    }
  }

  Map<String, List<Map<String, dynamic>>> get _byDate {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final r in _rows) {
      final date = r['date'] as String? ?? '';
      map.putIfAbsent(date, () => []).add(r);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator(color: AppColors.navy));
    } else if (_error != null) {
      body = Center(child: Text(_error!, style: const TextStyle(color: AppColors.textLight)));
    } else if (_rows.isEmpty) {
      body = const Center(child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('Nothing logged yet.', style: TextStyle(color: AppColors.textLight)),
      ));
    } else {
      final dates = _byDate.keys.toList()..sort((a, b) => b.compareTo(a));
      body = ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: dates.length,
        itemBuilder: (ctx, i) {
          final date = dates[i];
          final parsed = DateTime.tryParse(date);
          final label = parsed != null ? DateFormat('EEEE, d MMM yyyy').format(parsed) : date;
          final rows = _byDate[date]!;
          return Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(16), boxShadow: AppShadows.card),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.text)),
              const SizedBox(height: 10),
              ...rows.map((r) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  Expanded(child: Text(r['subject'] as String? ?? '', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text))),
                  for (final f in _fields)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Tooltip(
                        message: f.$2,
                        child: Icon(f.$3, size: 16,
                          color: (r[f.$1] as bool? ?? true) ? AppColors.green : AppColors.textHint.withValues(alpha: .4)),
                      ),
                    ),
                ]),
              )),
            ]),
          );
        },
      );
    }

    if (widget.embedded) return body;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
        title: const Text('Daily Progress'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: body,
    );
  }
}
