import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shimmer/shimmer.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/services/supabase_service.dart';
import '../../../../core/utils/teacher_classes.dart';

class TeacherMarksPage extends StatefulWidget {
  final bool embedded;
  const TeacherMarksPage({super.key, this.embedded = false});
  @override
  State<TeacherMarksPage> createState() => TeacherMarksPageState();
}

// REQ-BUG (2026-12-01): public (was _TeacherMarksPageState) so the parent
// TeacherExamsPage can reach isAtRoot/goBack below via a GlobalKey, same
// fix/reasoning as TeacherOfficialExamsPageState's own isAtRoot/goBack -
// this page is always embedded there, so its own back arrow (which already
// steps out of _selExam correctly) never runs; only the parent's PopScope
// does, and it previously only ever checked the Main Exams tab's state,
// never this one - the system back gesture on the Monthly Test tab, mid
// marks-entry, popped straight past this page to wherever it was opened
// from instead of back to the exam list.
class TeacherMarksPageState extends State<TeacherMarksPage> {
  // Mine = exams this teacher personally conducted. Class Overview = every
  // exam given to their own class, by any teacher - only meaningful (and
  // only shown) for an actual class teacher. Previously this page showed
  // every exam in the school to every teacher, unscoped - tightened so a
  // subject teacher only sees what they personally created.
  List<Map<String, dynamic>> _mineExams  = [];
  List<Map<String, dynamic>> _classExams = [];
  List<Map<String, dynamic>> _students   = [];
  Map<String, dynamic>?      _selExam;
  final Map<String, TextEditingController> _markCtrl = {};
  bool _loading       = true;
  String? _error;
  bool _loadingRoster = false;
  bool _saving        = false;
  bool _isClassTeacher = false;

  // REQ-BUG-067 (2026-10-04): _markCtrl.clear() alone leaked one
  // TextEditingController per student every time the teacher switched exam
  // (this class never overrode dispose() either, so even closing the page
  // leaked whatever was left) - dispose each controller before dropping it
  // from the map.
  void _clearMarkControllers() {
    for (final c in _markCtrl.values) { c.dispose(); }
    _markCtrl.clear();
  }

  // Public API for the embedding parent (TeacherExamsPage) - see class-level
  // comment above.
  bool get isAtRoot => _selExam == null;
  void goBack() { _clearMarkControllers(); setState(() => _selExam = null); }

  @override
  void dispose() {
    for (final c in _markCtrl.values) { c.dispose(); }
    super.dispose();
  }

  // Marks above the exam's max_marks (or negative) - same reported bug as
  // Official Exams: nothing stopped it from being saved. _maxMarks here is
  // whatever the teacher set as "Full Marks" when creating this monthly
  // test (see _showCreateExamSheet), not an admin-wide setting.
  final Set<String> _invalidIds = {};
  num get _maxMarks => (_selExam?['max_marks'] as num?) ?? 100;

  bool _isMarkValid(String text) {
    if (text.isEmpty) return true;
    final v = double.tryParse(text);
    return v != null && v >= 0 && v <= _maxMarks;
  }

  void _onMarkChanged(String studentId, String value) {
    final nowInvalid = !_isMarkValid(value);
    if (nowInvalid != _invalidIds.contains(studentId)) {
      setState(() {
        if (nowInvalid) { _invalidIds.add(studentId); } else { _invalidIds.remove(studentId); }
      });
    }
  }

  // Class -> subjects this teacher actually teaches there, from the real
  // Timetable (see SupabaseService.fetchTeacherSubjectsByClass) - drives the
  // Create Monthly Test sheet's Subject dropdown so it only offers what this
  // teacher is actually scheduled to teach, not the whole school subject list.
  Map<String, List<String>> _classSubjectsFromTT = {};

  // Admin-configurable default (Settings → Exams in the admin panel) - 25
  // unless management has changed it; fetched fresh each time the list
  // loads so a mid-session admin change takes effect without a restart.
  int _monthlyTestMaxMarks = 25;

  // 0 = Mine, 1 = Class Overview
  int _scope = 0;

  // Defaults to the current month so the list opens already narrowed to
  // this month's exams - clearing it falls back to every exam in the
  // current scope. Exams are filtered by MONTH, not an exact date - unlike
  // homework, which has one due date per item, exams in a given month are
  // what a teacher actually plans around (unit tests, half-yearly, etc.),
  // not a single day.
  DateTime? _filterMonth = DateTime.now();

  List<Map<String, dynamic>> get _currentExams => _scope == 0 ? _mineExams : _classExams;

  List<Map<String, dynamic>> get _filteredExams {
    if (_filterMonth == null) return _currentExams;
    return _currentExams.where((e) {
      final d = DateTime.tryParse(e['date'] ?? '');
      return d != null && d.year == _filterMonth!.year && d.month == _filterMonth!.month;
    }).toList();
  }

  @override
  void initState() { super.initState(); _load(); }

  // REQ-BUG-069 (2026-11-20 full-system audit): no try/catch - any network
  // blip left this spinning forever with no error/retry shown.
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _selExam = null; _students = []; });
    try {
      final profile    = AuthService.to.profile.value ?? {};
      final employeeId = profile['id'] as String?;
      final sessionToken = AuthService.to.sessionToken;
      final ownClass    = profile['class_name'] as String?;
      _isClassTeacher = ownClass != null && ownClass.isNotEmpty;

      final mine = (employeeId != null && sessionToken != null)
          ? await SupabaseService.fetchExams(employeeId: employeeId, sessionToken: sessionToken, createdBy: employeeId)
          : <Map<String, dynamic>>[];
      final classWide = (_isClassTeacher && employeeId != null && sessionToken != null)
          ? await SupabaseService.fetchExams(employeeId: employeeId, sessionToken: sessionToken, classNames: [ownClass!])
          : <Map<String, dynamic>>[];
      final maxMarks = await SupabaseService.fetchMonthlyTestMaxMarks();

      final teacherName = profile['name'] as String?;
      final academicYear = await SupabaseService.fetchCurrentAcademicYearLabel();
      final classSubjects = (teacherName != null && academicYear != null)
          ? await SupabaseService.fetchTeacherSubjectsByClass(academicYear, teacherName)
          : <String, List<String>>{};

      if (mounted) {
        setState(() {
        _monthlyTestMaxMarks = maxMarks;
        _mineExams  = mine;
        _classExams = classWide;
        _classSubjectsFromTT = classSubjects;
        if (!_isClassTeacher) _scope = 0;
        _loading = false;
      });
      }
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Failed to load exams.'; });
    }
  }

  // Marks can only be entered on or after the exam date - not before, even
  // if the exam was already created for a future date.
  bool _isUpcoming(Map<String, dynamic> exam) {
    final d = exam['date'] as String?;
    if (d == null || d.isEmpty) return false;
    final examDate = DateTime.tryParse(d);
    if (examDate == null) return false;
    final today = DateTime.now();
    final examDay = DateTime(examDate.year, examDate.month, examDate.day);
    final todayDay = DateTime(today.year, today.month, today.day);
    return examDay.isAfter(todayDay);
  }

  Future<void> _selectExam(Map<String, dynamic> exam) async {
    if (_isUpcoming(exam)) {
      final d = DateTime.tryParse(exam['date'] as String);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Marks can be entered on or after the exam date'
            '${d != null ? " (${DateFormat('d MMM yyyy').format(d)})" : ""}.'),
        backgroundColor: AppColors.amber,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ));
      return;
    }
    _clearMarkControllers();
    setState(() { _selExam = exam; _invalidIds.clear(); _students = []; _loadingRoster = true; });

    // REQ-BUG-069 (2026-11-20 full-system audit): no try/catch - any
    // network blip left `_loadingRoster` stuck true forever with no error
    // shown.
    try {
      final profile     = AuthService.to.profile.value ?? {};
      final employeeId  = profile['id'] as String?;
      final sessionToken = AuthService.to.sessionToken;
      final sectionId   = profile['class_teacher_of_section_id']?.toString();
      final myClassName = profile['class_name'] as String?;
      final examClass   = exam['class'] as String?;

      // Use the section-accurate roster when it's the exam for the teacher's
      // own class-teacher section; otherwise (a class they teach as subject
      // teacher, or a class they created this exam for) look the class up by
      // name, since subject teachers don't have a section_id for it.
      final students = (sectionId != null && sectionId.isNotEmpty && examClass == myClassName)
          ? await SupabaseService.fetchClassStudents(sectionId)
          : (examClass != null ? await SupabaseService.fetchClassStudentsByName(examClass) : <Map<String, dynamic>>[]);

      final marks = (employeeId != null && sessionToken != null)
          ? await SupabaseService.fetchExamMarks(employeeId, sessionToken, exam['id'] as String)
          : <Map<String, dynamic>>[];
      for (final m in marks) {
        final sid = m['student_id'] as String;
        _markCtrl[sid] = TextEditingController(text: '${m['marks_obtained'] ?? ''}');
      }
      for (final s in students) {
        _markCtrl.putIfAbsent(s['id'] as String, () => TextEditingController());
      }
      if (mounted) setState(() { _students = students; _loadingRoster = false; });
    } catch (e) {
      if (mounted) {
        setState(() => _loadingRoster = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to load students. Please try again.'), backgroundColor: AppColors.red),
        );
      }
    }
  }

  // REQ-BUG-083 (2026-11-20 full-system audit): nameCtrl/marksCtrl were
  // never disposed on any dismissal path.
  void _showCreateExamSheet() {
    final nameCtrl = TextEditingController();
    final marksCtrl = TextEditingController(text: '$_monthlyTestMaxMarks');
    final profile  = AuthService.to.profile.value ?? {};
    final myClasses = teacherClasses(profile);
    String? selectedClass = (profile['class_name'] as String?)?.isNotEmpty == true
        ? profile['class_name'] as String
        : (myClasses.isNotEmpty ? myClasses.first : allSchoolClasses.first);
    String? selectedSubject;
    DateTime? examDate;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final subjectOptions = selectedClass != null ? (_classSubjectsFromTT[selectedClass!] ?? const <String>[]) : const <String>[];
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: Container(
                    width: 40, height: 4, margin: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(2)),
                  )),
                  Row(children: [
                    Container(
                      width: 44, height: 44,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [AppColors.purple, AppColors.purple.withValues(alpha: .6)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.grading_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Create Monthly Test', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text)),
                      Text('Set up a new monthly test for your class', style: TextStyle(fontSize: 12, color: AppColors.textLight)),
                    ])),
                    IconButton(icon: const Icon(Icons.close_rounded, color: AppColors.textHint), onPressed: () => Navigator.pop(ctx)),
                  ]),
                  const SizedBox(height: 20),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Test Name (e.g. Monthly Test - August)', prefixIcon: Icon(Icons.edit_outlined, color: AppColors.navy, size: 20)),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: marksCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Full Marks', prefixIcon: Icon(Icons.grading_outlined, color: AppColors.navy, size: 20)),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: selectedClass,
                    decoration: const InputDecoration(labelText: 'Class', prefixIcon: Icon(Icons.class_outlined, color: AppColors.navy, size: 20)),
                    items: allSchoolClasses.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                    onChanged: (v) => setS(() { selectedClass = v; selectedSubject = null; }),
                  ),
                  const SizedBox(height: 14),
                  if (subjectOptions.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: selectedSubject,
                      decoration: const InputDecoration(labelText: 'Subject', prefixIcon: Icon(Icons.book_outlined, color: AppColors.navy, size: 20)),
                      items: subjectOptions.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                      onChanged: (v) => setS(() => selectedSubject = v),
                    )
                  else
                    TextField(
                      onChanged: (v) => selectedSubject = v,
                      decoration: const InputDecoration(labelText: 'Subject', prefixIcon: Icon(Icons.book_outlined, color: AppColors.navy, size: 20)),
                    ),
                  const SizedBox(height: 14),
                  GestureDetector(
                    onTap: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: DateTime.now(),
                        firstDate: DateTime.now().subtract(const Duration(days: 30)),
                        lastDate: DateTime.now().add(const Duration(days: 180)),
                      );
                      if (d != null) setS(() => examDate = d);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        border: Border.all(color: examDate != null ? AppColors.navy : AppColors.border, width: examDate != null ? 2 : 1),
                        borderRadius: BorderRadius.circular(12),
                        color: AppColors.card,
                      ),
                      child: Row(children: [
                        Icon(Icons.calendar_month_rounded, size: 20, color: examDate != null ? AppColors.navy : AppColors.textHint),
                        const SizedBox(width: 10),
                        Text(
                          examDate == null ? 'Test Date' : DateFormat('EEEE, d MMM yyyy').format(examDate!),
                          style: TextStyle(color: examDate == null ? AppColors.textHint : AppColors.text, fontWeight: examDate != null ? FontWeight.w600 : FontWeight.normal),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 20),
                  GestureDetector(
                    onTap: () async {
                      if (nameCtrl.text.trim().isEmpty || selectedClass == null || (selectedSubject ?? '').trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Please fill exam name, class, and subject'),
                          behavior: SnackBarBehavior.floating,
                        ));
                        return;
                      }
                      if (examDate == null) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Please pick a test date'),
                          behavior: SnackBarBehavior.floating,
                        ));
                        return;
                      }
                      final fullMarks = int.tryParse(marksCtrl.text.trim());
                      if (fullMarks == null || fullMarks <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Enter valid full marks'),
                          behavior: SnackBarBehavior.floating,
                        ));
                        return;
                      }
                      final sessionToken = AuthService.to.sessionToken;
                      if (sessionToken == null) return;
                      await SupabaseService.createExam({
                        'name':       nameCtrl.text.trim(),
                        'class':      selectedClass,
                        'subject':    selectedSubject!.trim(),
                        'date':       DateFormat('yyyy-MM-dd').format(examDate!),
                        'max_marks':  fullMarks,
                        'created_by': profile['id'],
                      }, sessionToken);
                      if (ctx.mounted) Navigator.pop(ctx);
                      _load();
                    },
                    child: Container(
                      height: 52,
                      decoration: BoxDecoration(
                        gradient: AppColors.navyGradient,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [BoxShadow(color: AppColors.navy.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6))],
                      ),
                      child: const Center(child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.add_circle_outline_rounded, color: Colors.white, size: 20),
                        SizedBox(width: 8),
                        Text('Add Monthly Test', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
                      ])),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).then((_) { nameCtrl.dispose(); marksCtrl.dispose(); });
  }

  Future<void> _saveMarks() async {
    final records   = _students
        .where((s) => _markCtrl[s['id']]?.text.isNotEmpty == true)
        .map((s) {
          final sid = s['id'] as String;
          return {
            'student_id':     sid,
            'marks_obtained': double.tryParse(_markCtrl[sid]!.text) ?? 0,
          };
        }).toList();

    // Reported bug: a mark above the exam's Full Marks (or negative) saved
    // with no pushback. Block outright rather than silently clamping - this
    // is almost always a typo the teacher needs to notice.
    final badCount = records.where((r) {
      final m = r['marks_obtained'] as num;
      return m < 0 || m > _maxMarks;
    }).length;
    if (badCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$badCount mark${badCount == 1 ? '' : 's'} above the maximum '
            '($_maxMarks) or negative - fix the highlighted field${badCount == 1 ? '' : 's'} before saving.'),
        backgroundColor: AppColors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ));
      return;
    }

    final profile   = AuthService.to.profile.value ?? {};
    final teacherId = profile['id'] as String?;
    final sessionToken = AuthService.to.sessionToken;
    // REQ-BUG-066 (2026-10-04): this guard used to let the method fall
    // through to the unconditional "saved" success state below with no RPC
    // call ever made - a stale/null session silently discarded the marks
    // while the UI said it saved. Fail loudly instead, before the try block
    // (so the catch's network/auth framing below is only ever about a real
    // save attempt).
    if (teacherId == null || sessionToken == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Session error - please sign in again.'), backgroundColor: AppColors.red, behavior: SnackBarBehavior.floating));
      return;
    }
    setState(() => _saving = true);
    try {
      await SupabaseService.saveMarksBatch(teacherId, sessionToken, _selExam!['id'] as String, records);
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Row(children: [
            Icon(Icons.check_circle, color: Colors.white, size: 18),
            SizedBox(width: 8),
            Text('Marks saved successfully!'),
          ]),
          backgroundColor: AppColors.green,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          margin: const EdgeInsets.all(16),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        // Most failures here are a dropped/unstable connection (confirmed via
        // diagnostic_reports - 504/handshake errors that never reach the
        // server), not marks actually being rejected - say so explicitly so
        // it doesn't read as silent data loss. What's typed stays in the
        // fields (markCtrl isn't cleared), so Save can just be tapped again.
        final isNetwork = e is SocketException || e is HandshakeException || e is TimeoutException ||
            (e is PostgrestException && e.message != 'Not authorized');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.error_outline, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(isNetwork
                ? 'Network issue - marks were NOT saved. Check your connection and tap Save again.'
                : 'Could not save marks. Please try again.')),
          ]),
          backgroundColor: AppColors.red,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          margin: const EdgeInsets.all(16),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = _buildShimmer();
    } else if (_error != null) {
      body = Center(child: Text(_error!, style: const TextStyle(color: AppColors.textLight)));
    } else if (_selExam == null) {
      body = _buildExamList();
    } else {
      body = _buildMarkEntry();
    }

    // "Create Exam" is only offered on the exam list, not while entering marks.
    final fab = _selExam == null
        ? FloatingActionButton.extended(
            onPressed: _showCreateExamSheet,
            backgroundColor: AppColors.navy,
            icon: const Icon(Icons.add, color: Colors.white),
            label: const Text('Add Monthly Test', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          )
        : null;

    if (widget.embedded) {
      // A nested Scaffold's floatingActionButton can render behind/clipped
      // by the outer tab shell's custom bottom nav bar (extendBody: true) -
      // a Stack + Positioned button avoids depending on Scaffold's FAB
      // docking logic entirely.
      return Stack(children: [
        Positioned.fill(child: body),
        // 88 clears the outer tab shell's custom bottom nav bar, which this
        // embedded page's body renders behind (extendBody: true).
        if (fab != null) Positioned(right: 16, bottom: 88, child: fab),
      ]);
    }
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
        title: Text(_selExam == null ? 'Monthly Test' : _selExam!['name'] ?? 'Enter Marks'),
        leading: _selExam != null
            ? IconButton(icon: const Icon(Icons.arrow_back_ios_rounded), onPressed: () { _clearMarkControllers(); setState(() => _selExam = null); })
            : null,
      ),
      floatingActionButton: fab,
      body: body,
    );
  }

  Widget _buildShimmer() => ListView.separated(
    padding: const EdgeInsets.all(16),
    itemCount: 5,
    separatorBuilder: (_, __) => const SizedBox(height: 10),
    itemBuilder: (_, __) => Shimmer.fromColors(
      baseColor: const Color(0xFFE2E8F0),
      highlightColor: const Color(0xFFF8FAFC),
      child: Container(height: 76, decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(16))),
    ),
  );

  // Mine vs Class Overview - only a real class teacher has anything to show
  // in Class Overview, so this whole row is hidden for a subject teacher
  // rather than shown disabled/empty.
  Widget _buildScopeTabBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.navy.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(child: _scopeTabButton('Mine', 0)),
        Expanded(child: _scopeTabButton('Class Overview', 1)),
      ]),
    ),
  );

  Widget _scopeTabButton(String label, int index) {
    final active = _scope == index;
    return GestureDetector(
      onTap: () => setState(() { _scope = index; _filterMonth = DateTime.now(); }),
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

  // Steps to the previous/next month (starting from now if nothing's picked
  // yet) rather than opening a full date picker - exams are filtered by
  // month, not a specific day.
  Widget _buildMonthFilter() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: _filterMonth != null ? AppColors.navy : AppColors.border, width: _filterMonth != null ? 2 : 1),
        borderRadius: BorderRadius.circular(10),
        color: AppColors.card,
      ),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.chevron_left_rounded, color: AppColors.textLight),
          onPressed: () => setState(() {
            final base = _filterMonth ?? DateTime.now();
            _filterMonth = DateTime(base.year, base.month - 1);
          }),
        ),
        Expanded(
          child: Center(
            child: Text(
              _filterMonth == null ? 'All Months' : DateFormat('MMMM yyyy').format(_filterMonth!),
              style: const TextStyle(fontSize: 12.5, color: AppColors.text, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_right_rounded, color: AppColors.textLight),
          onPressed: () => setState(() {
            final base = _filterMonth ?? DateTime.now();
            _filterMonth = DateTime(base.year, base.month + 1);
          }),
        ),
        if (_filterMonth != null)
          GestureDetector(
            onTap: () => setState(() => _filterMonth = null),
            child: const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Icon(Icons.close_rounded, size: 18, color: AppColors.red),
            ),
          ),
      ]),
    ),
  );

  Widget _buildExamList() {
    final exams = _filteredExams;
    final list = exams.isEmpty
      ? _emptyState(
          icon: Icons.grading_rounded,
          title: 'No Monthly Tests Found',
          subtitle: _filterMonth != null
            ? 'No monthly tests in this month - try another month or clear the filter.'
            : _scope == 0
              ? 'Tap "Add Monthly Test" below to set up a test for one of your classes.'
              : 'No monthly tests have been given to your class yet.',
        )
      : ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: exams.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final e = exams[i];
        final date    = e['date'] != null ? DateTime.tryParse(e['date']) : null;
        final upcoming = _isUpcoming(e);
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: Duration(milliseconds: 300 + i * 60),
          curve: Curves.easeOut,
          builder: (_, v, child) => Opacity(opacity: v,
            child: Transform.translate(offset: Offset(0, 20 * (1 - v)), child: child)),
          child: GestureDetector(
            onTap: () => _selectExam(e),
            child: Opacity(
              opacity: upcoming ? 0.65 : 1.0,
              child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(16),
                boxShadow: AppShadows.card,
              ),
              child: Row(children: [
                Container(
                  width: 50, height: 50,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [AppColors.purple, AppColors.purple.withValues(alpha: .6)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.grading_rounded, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppColors.text)),
                    const SizedBox(height: 3),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      if ((e['class'] ?? '').toString().isNotEmpty)
                        _tag('Class ${e['class']}', AppColors.greenLight, AppColors.green),
                      _tag(e['subject'] ?? '', AppColors.blueLight, AppColors.blue),
                      _tag('Max: ${e['max_marks'] ?? ''}', AppColors.amberLight, AppColors.amber),
                      if (upcoming)
                        _tag('Upcoming', AppColors.amberLight, AppColors.amber),
                    ]),
                    if (date != null) Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(children: [
                        const Icon(Icons.calendar_today_rounded, size: 11, color: AppColors.textHint),
                        const SizedBox(width: 4),
                        Text(DateFormat('d MMM yyyy').format(date),
                          style: const TextStyle(color: AppColors.textHint, fontSize: 11)),
                      ]),
                    ),
                  ],
                )),
                Icon(upcoming ? Icons.lock_outline_rounded : Icons.chevron_right_rounded, color: AppColors.textHint),
              ]),
            ),
            ),
          ),
        );
      },
    );

    return Column(children: [
      if (_isClassTeacher) _buildScopeTabBar(),
      _buildMonthFilter(),
      Expanded(child: list),
    ]);
  }

  Widget _buildMarkEntry() {
    final maxMarks = _selExam!['max_marks'] ?? 100;
    return Column(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: const BoxDecoration(
          gradient: AppColors.navyGradient,
          boxShadow: AppShadows.colored,
        ),
        child: Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .15), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.grading_rounded, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_selExam!['name'] ?? '', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
            Text('${_selExam!['subject'] ?? ''}  ·  Max Marks: $maxMarks',
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .15), borderRadius: BorderRadius.circular(8)),
            child: Text('${_students.length} students',
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
      Expanded(
        child: _loadingRoster
          ? const Center(child: CircularProgressIndicator(color: AppColors.navy))
          : _students.isEmpty
          ? _emptyState(icon: Icons.people_outline, title: 'No Students', subtitle: 'No students found for this class.')
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _students.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final s  = _students[i];
                final id = s['id'] as String;
                final fullName = '${s['first_name'] ?? ''} ${s['last_name'] ?? ''}'.trim();
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: AppShadows.card,
                  ),
                  child: Row(children: [
                    Container(
                      width: 38, height: 38,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppColors.navy, AppColors.navyMid],
                          begin: Alignment.topLeft, end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(child: Text('${i + 1}',
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800))),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(fullName.isNotEmpty ? fullName : (s['full_name'] ?? '—'),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.text)),
                      Text('GR: ${s['grno'] ?? s['enrollment_no'] ?? ''}',
                        style: const TextStyle(color: AppColors.textLight, fontSize: 11)),
                    ])),
                    SizedBox(
                      width: 88,
                      child: TextField(
                        controller: _markCtrl[id],
                        onChanged: (v) => _onMarkChanged(id, v),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: _invalidIds.contains(id) ? AppColors.red : null),
                        decoration: InputDecoration(
                          hintText: '—',
                          hintStyle: const TextStyle(color: AppColors.textHint),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: _invalidIds.contains(id) ? AppColors.red : AppColors.border, width: _invalidIds.contains(id) ? 1.5 : 1),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: _invalidIds.contains(id) ? AppColors.red : AppColors.navy, width: 2),
                          ),
                          filled: true,
                          fillColor: AppColors.bg,
                          suffixText: '/$maxMarks',
                          suffixStyle: TextStyle(fontSize: 10, color: _invalidIds.contains(id) ? AppColors.red : AppColors.textHint),
                        ),
                      ),
                    ),
                  ]),
                );
              },
            ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: GestureDetector(
          onTap: _saving ? null : _saveMarks,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 52,
            decoration: BoxDecoration(
              gradient: _saving ? null : AppColors.navyGradient,
              color: _saving ? AppColors.textHint : null,
              borderRadius: BorderRadius.circular(14),
              boxShadow: _saving ? [] : [
                BoxShadow(color: AppColors.navy.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6)),
              ],
            ),
            child: Center(child: _saving
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
              : const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.save_rounded, color: Colors.white, size: 20),
                  SizedBox(width: 8),
                  Text('Save All Marks', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
                ])),
          ),
        ),
      ),
    ]);
  }

  Widget _tag(String label, Color bg, Color fg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
    child: Text(label, style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600)),
  );

  Widget _emptyState({required IconData icon, required String title, required String subtitle}) =>
    Center(child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 80, height: 80,
          decoration: const BoxDecoration(color: AppColors.blueLight, shape: BoxShape.circle),
          child: Icon(icon, color: AppColors.navy, size: 38),
        ),
        const SizedBox(height: 16),
        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 8),
        Text(subtitle, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: AppColors.textLight, height: 1.5)),
      ]),
    ));
}
