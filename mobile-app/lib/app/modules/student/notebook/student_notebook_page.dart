import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/supabase_service.dart';

// Read-only view of notebook_log (REQ-FEAT-020) - per-subject "notebook
// complete" tick a teacher sets per class+date; students previously had no
// way to see their own history of these. Grouped by date (most recent
// first), one row per subject.
class StudentNotebookPage extends StatefulWidget {
  final bool embedded;
  const StudentNotebookPage({super.key, this.embedded = false});
  @override
  State<StudentNotebookPage> createState() => _StudentNotebookPageState();
}

class _StudentNotebookPageState extends State<StudentNotebookPage> {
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
          ? await SupabaseService.fetchMyNotebookLog(studentId, sessionToken)
          : <Map<String, dynamic>>[];
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Failed to load notebook records.'; });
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
        child: Text('No notebook records yet.', style: TextStyle(color: AppColors.textLight)),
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
              ...rows.map((r) {
                final complete = r['complete'] as bool? ?? true;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(child: Text(r['subject'] as String? ?? '', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text))),
                    Icon(complete ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 18,
                      color: complete ? AppColors.green : AppColors.red),
                  ]),
                );
              }),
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
        title: const Text('Notebook'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: body,
    );
  }
}
