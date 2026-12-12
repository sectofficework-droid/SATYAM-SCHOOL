abstract class Routes {
  static const splash           = '/';
  static const login            = '/login';
  static const loginScanAccessCode = '/login/scan-access-code';
  static const teacherHome      = '/teacher/home';
  // teacherAttend now opens the merged Attendance module (Teacher Attendance
  // + Student Attendance tabs, 2026-12-01) - the old separate
  // teacherMyAttend named route was removed since nothing but the dashboard
  // tile folded into this module used it (Admin Workspace's own "My
  // Attendance" tile is a distinct non-teaching-admin use case and
  // navigates to TeacherMyAttendancePage directly, not via a named route).
  static const teacherAttend    = '/teacher/attendance';
  static const teacherStudents  = '/teacher/students';
  static const teacherMarks     = '/teacher/marks';
  static const teacherHomework  = '/teacher/homework';
  static const teacherTasks     = '/teacher/tasks';
  static const teacherQuestionBank = '/teacher/question-bank';
  static const teacherCalendar = '/teacher/calendar';
  static const teacherNotices   = '/teacher/notices';
  static const teacherProfile   = '/teacher/profile';
  static const teacherSyllabus  = '/teacher/syllabus';
  static const teacherQuery     = '/teacher/query';
  static const teacherRules     = '/teacher/rules';
  static const teacherTimetable = '/teacher/timetable';
  static const teacherLeave     = '/teacher/leave';
  // teacherTasks now opens the merged Tasks module (My Tasks + Regular
  // Tasks tabs, 2026-12-01) - the old separate teacherDailyTasks named
  // route was removed since nothing but the dashboard tile folded into
  // this module used it.
  static const teacherDailyLog  = '/teacher/daily-log';
  static const teacherNotebook  = '/teacher/notebook';
  static const teacherNotebookReport = '/teacher/notebook-report';
  static const studentHome      = '/student/home';
  static const studentAttend    = '/student/attendance';
  static const studentMarks     = '/student/marks';
  static const studentFees      = '/student/fees';
  static const studentHomework  = '/student/homework';
  static const studentNotices   = '/student/notices';
  static const studentProfile   = '/student/profile';
  static const studentSyllabus  = '/student/syllabus';
  static const studentQuery     = '/student/query';
  static const studentRules     = '/student/rules';
  static const studentTimetable = '/student/timetable';
  static const studentHelpDesk  = '/student/help-desk';
  static const studentCalendar  = '/student/calendar';
  static const studentDailyLog  = '/student/daily-log';
  static const studentNotebook  = '/student/notebook';
  // Attendance kiosk flavor - standalone, no login-gated home route.
  static const kioskHome          = '/attendance/home';
  static const kioskPunch         = '/attendance/punch';
  static const kioskEnrollList    = '/attendance/enroll-list';
  static const kioskEnrollCapture = '/attendance/enroll-capture';
  static const kioskEnterCode     = '/attendance/enter-code';
  static const kioskQrPunch       = '/attendance/qr-punch';
  // Teacher app - QR scan counterpart of kioskQrPunch above.
  static const teacherQrScan    = '/teacher/qr-scan';
}
