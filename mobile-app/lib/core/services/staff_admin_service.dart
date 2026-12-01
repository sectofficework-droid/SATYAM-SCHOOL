import 'dart:async';
import 'dart:io';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_service.dart';

// Admin Workspace data layer — Staff App Unification, phase 1
// (governance\planning\STAFF-APP-DESIGN-FIXED.md,
// STAFF-APP-UI-DESIGN.md, both approved 2026-09-19). Deliberately kept
// separate from SupabaseService (the existing Teacher-flavor service) so
// the two feature sets stay easy to tell apart in code review — this file
// is entirely new/additive, nothing here touches existing Teacher screens.
//
// Every call passes the current employee's id as the first RPC argument;
// the backend (mobile-app/SUPABASE_STAFF_APP_ADMIN_WORKSPACE.sql)
// re-derives the admin tier server-side via staff_admin_tier() and raises
// on every call if the employee isn't linked to an admin_users row - never
// trust a locally-cached role for gating, only what the RPC accepts.
class StaffAdminService {
  // REQ-BUG (2026-12-01): every RPC call below was a bare `await
  // client.rpc(...)` with no retry - unlike supabase_service.dart's own
  // marks-save path, which got this exact wrapper after real 502/503/504/
  // SSL-handshake blips (traced via diagnostic_reports, not a server bug)
  // made teachers see "not saving" on a flaky connection. The whole Admin
  // workspace (Students, Employees, Attendance, etc.) was equally exposed
  // to the same blips with no retry at all - this brings it in line.
  static Future<T> _withNetworkRetry<T>(Future<T> Function() attempt, {int maxAttempts = 3}) async {
    for (var i = 1; i <= maxAttempts; i++) {
      try {
        return await attempt();
      } catch (e) {
        final isLast = i == maxAttempts;
        if (isLast || !_isTransientNetworkError(e)) rethrow;
        await Future.delayed(Duration(milliseconds: 400 * i));
      }
    }
    throw StateError('unreachable');
  }

  static bool _isTransientNetworkError(Object e) {
    if (e is SocketException || e is HandshakeException || e is TimeoutException) return true;
    if (e is PostgrestException) {
      if (e.message == 'Not authorized') return false;
      final code = e.code ?? '';
      return code == '502' || code == '503' || code == '504' ||
          (e.details ?? '').toString().toLowerCase().contains('gateway timeout');
    }
    return false;
  }

  // REQ-BUG-063 (2026-10-04): a few call sites below did `res.first as Map`
  // with no empty-list guard - same bug class fixed in supabase_service.dart
  // the same session. Raises a clear, catchable error instead of an
  // uncaught RangeError/StateError on a zero-row response.
  static Map _firstRow(List res, String rpcName) {
    if (res.isEmpty) throw Exception('No response from $rpcName - please try again.');
    return res.first as Map;
  }

  static SupabaseClient get client => Supabase.instance.client;

  static List<Map<String, dynamic>> _list(dynamic res) {
    if (res == null) return [];
    return List<Map<String, dynamic>>.from(res as List);
  }

  // ── Dashboard ────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> dashboardSummary(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_dashboard_summary', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return Map<String, dynamic>.from(res as Map);
  }

  // ── Attendance ───────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> classList(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_classes', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> classStudents(String className) async {
    final res = await _withNetworkRetry(() => client.rpc('get_class_students_by_name', params: {'p_class_name': className}));
    return _list(res);
  }

  static Future<void> markAttendance(String employeeId, List<Map<String, dynamic>> records) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_mark_attendance', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken,
      'p_records': records,
    }));
  }

  static Future<List<Map<String, dynamic>>> classAttendance(String employeeId, String className, String date) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_class_attendance', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_class': className, 'p_date': date,
    }));
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> attendanceEditRequests(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_attendance_edit_requests', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> respondAttendanceEditRequest(
    String employeeId, String requestId, {required bool approve, String? adminNote}) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_attendance_edit_request_respond', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_request_id': requestId,
      'p_approve': approve, 'p_admin_note': adminNote,
    }));
  }

  static Future<void> sendAttendanceReminder(
    String employeeId, String teacherId, String className, String? sectionName, String message) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_send_attendance_reminder', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_teacher_id': teacherId,
      'p_class_name': className, 'p_section_name': sectionName, 'p_message': message,
    }));
  }

  // ── Employee — punch code ───────────────────────────────────────────────
  static Future<Map<String, dynamic>> generatePunchCode(String employeeId, String targetEmployeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_generate_punch_code', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_employee_id': targetEmployeeId,
    })) as List;
    return Map<String, dynamic>.from(_firstRow(res, 'staff_generate_punch_code'));
  }

  static Future<List<Map<String, dynamic>>> searchEmployees(String employeeId, String query) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employee_search', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_query': query,
    }));
    return _list(res);
  }

  // ── Inventory ────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> inventoryItems(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_inventory_items', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> recordInventoryUsage(String employeeId, {
    required String itemId, required int qty, required String usageDate,
    String? purpose, String? usedBy, String? note,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_record_inventory_usage', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_item_id': itemId, 'p_qty': qty,
      'p_usage_date': usageDate, 'p_purpose': purpose, 'p_used_by': usedBy, 'p_note': note,
    }));
  }

  static Future<List<Map<String, dynamic>>> assets(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_assets', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> checkoutAsset(String employeeId, {
    required String assetId, required String takenBy, required String purpose, required String takenDate,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_asset_checkout', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_asset_id': assetId,
      'p_taken_by': takenBy, 'p_purpose': purpose, 'p_taken_date': takenDate,
    }));
  }

  static Future<void> returnAsset(String employeeId, String checkoutId, String returnDate) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_asset_return', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_checkout_id': checkoutId, 'p_return_date': returnDate,
    }));
  }

  // ── Notices ──────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> notices(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_notices', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> createNotice(String employeeId, {
    required String title, required String content, String type = 'General',
    String audience = 'Everyone', required String postedDate, String? expiryDate,
    bool pinned = false, String? postedBy,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_notice_create', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_title': title, 'p_content': content,
      'p_type': type, 'p_audience': audience, 'p_posted_date': postedDate,
      'p_expiry_date': expiryDate, 'p_pinned': pinned, 'p_posted_by': postedBy,
    }));
  }

  static Future<void> updateNotice(String employeeId, String noticeId, {
    required String title, required String content, String? expiryDate,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_notice_update', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_notice_id': noticeId,
      'p_title': title, 'p_content': content, 'p_expiry_date': expiryDate,
    }));
  }

  static Future<void> setNoticeFlags(String employeeId, String noticeId, {required bool pinned, required bool archived}) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_notice_set_flags', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_notice_id': noticeId, 'p_pinned': pinned, 'p_archived': archived,
    }));
  }

  // ── Queries ──────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> queries(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_queries', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> replyToQuery(String employeeId, String queryId, String reply) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_query_reply', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_query_id': queryId, 'p_reply': reply,
    }));
  }

  static Future<void> setQueryResolved(String employeeId, String queryId, bool resolved) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_query_set_status', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_query_id': queryId, 'p_resolved': resolved,
    }));
  }

  // ── Question Papers / teacher-uploaded documents (read-only) ───────────────
  static Future<List<Map<String, dynamic>>> teacherDocuments(String employeeId, {String? section}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_teacher_documents', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_section': section,
    }));
    return _list(res);
  }

  // ── Syllabus edit-requests (senior_admin/management only — server-enforced) ─
  static Future<List<Map<String, dynamic>>> syllabusEditRequests(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_syllabus_edit_requests', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> respondSyllabusEditRequest(
    String employeeId, String requestId, {required bool approve, String? adminNote}) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_syllabus_edit_request_respond', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_request_id': requestId,
      'p_approve': approve, 'p_admin_note': adminNote,
    }));
  }

  // ── Tasks ────────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> tasks(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_tasks', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> createTask(String employeeId, {
    required String title, String? description, String? deadlineDate,
    String priority = 'Medium', required List<String> assigneeIds,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_task_create', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_title': title, 'p_description': description,
      'p_deadline_date': deadlineDate, 'p_priority': priority, 'p_assignee_ids': assigneeIds,
    }));
  }

  static Future<void> updateTaskStatus(String employeeId, String taskId, String status) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_task_update_status', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_task_id': taskId, 'p_status': status,
    }));
  }

  static Future<void> deleteTask(String employeeId, String taskId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_task_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_task_id': taskId}));
  }

  // ── Phase 2 (full admin-web parity, 2026-09-19) ─────────────────────────

  static Future<Map<String, dynamic>?> currentAcademicYear(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_current_academic_year', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return res == null ? null : Map<String, dynamic>.from(res as Map);
  }

  static Future<List<Map<String, dynamic>>> classListWithIds(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_class_list', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> sectionList(String employeeId, String classId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_section_list', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_class_id': classId}));
    return _list(res);
  }

  // ── Students ─────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> students(String employeeId, {String? search, String? classId}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_students', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_search': search, 'p_class_id': classId,
    }));
    return _list(res);
  }

  static Future<Map<String, dynamic>> studentDetails(String employeeId, String studentId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_student_details', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_student_id': studentId}));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> updateStudentBasic(String employeeId, String studentId, {
    required String firstName, required String lastName, required String fatherName, required String motherName,
    required String dob, String? mobile1, String? mobile2, String? address,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_student_update_basic', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_student_id': studentId, 'p_first_name': firstName, 'p_last_name': lastName,
      'p_father_name': fatherName, 'p_mother_name': motherName, 'p_dob': dob,
      'p_mobile1': mobile1, 'p_mobile2': mobile2, 'p_address': address,
    }));
  }

  // Full field set added 2026-10-04 to reach parity with the admin-panel
  // web form (AddStudentForm.js, ~30 fields) - mobile previously only ever
  // collected 9 basic fields. All new params optional, matching the
  // staff_admin_student_add RPC's new overload (same name/order as the
  // web form's own field keys for easy cross-reference).
  //
  // Admission Info + Previous School params added 2026-10-17 (REQ-FEAT-016)
  // to reach full parity with the admin panel's Replace Full Details import
  // template - grNo/rollNo/dateOfJoin/feeTotal/discountAmount/
  // discountReason/admissionClassId and the 8 lastSchool*/prev* fields were
  // never collected on mobile before this.
  static Future<Map<String, dynamic>> addStudent(String employeeId, {
    required String firstName, required String lastName, required String dob, required String gender,
    required String fatherName, required String motherName, required String mobile1,
    required String classId, required String sectionId, String? address,
    String? mobile2,
    String? religion, String? caste, String? subCaste, String? motherTongue,
    num? heightCm, num? weightKg,
    String? roomPlotNo, String? society, String? landmark, String? area, String? pincode,
    String? aadhar, String? aadharName,
    String? fatherAadhar, String? fatherAadharName,
    String? motherAadhar, String? motherAadharName,
    String? placeOfBirth,
    String? birthCity, String? birthVillage, String? birthDistrict, String? birthState,
    String? birthCertRegNo, String? birthCertRegDate,
    String? udise, String? pen, String? apaar,
    String? grNo, int? rollNo, String? dateOfJoin, String? admissionClassId,
    num? feeTotal, num? discountAmount, String? discountReason,
    String? lastSchoolName, String? lastSchoolGrNo, String? lastSchoolClass,
    String? lastSchoolMedium, String? lastSchoolPlace,
    int? prevAttendanceDays, bool? lastExamGiven, num? prevPercentage,
  }) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_student_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_first_name': firstName, 'p_last_name': lastName, 'p_dob': dob,
      'p_gender': gender, 'p_father_name': fatherName, 'p_mother_name': motherName, 'p_mobile1': mobile1,
      'p_class_id': classId, 'p_section_id': sectionId, 'p_address': address,
      'p_mobile2': mobile2,
      'p_religion': religion, 'p_caste': caste, 'p_sub_caste': subCaste, 'p_mother_tongue': motherTongue,
      'p_height_cm': heightCm, 'p_weight_kg': weightKg,
      'p_room_plot_no': roomPlotNo, 'p_society': society, 'p_landmark': landmark, 'p_area': area, 'p_pincode': pincode,
      'p_aadhar': aadhar, 'p_aadhar_name': aadharName,
      'p_father_aadhar': fatherAadhar, 'p_father_aadhar_name': fatherAadharName,
      'p_mother_aadhar': motherAadhar, 'p_mother_aadhar_name': motherAadharName,
      'p_place_of_birth': placeOfBirth,
      'p_birth_city': birthCity, 'p_birth_village': birthVillage, 'p_birth_district': birthDistrict, 'p_birth_state': birthState,
      'p_birth_cert_reg_no': birthCertRegNo, 'p_birth_cert_reg_date': birthCertRegDate,
      'p_udise': udise, 'p_pen': pen, 'p_apaar': apaar,
      'p_gr_no': grNo, 'p_roll_no': rollNo, 'p_date_of_join': dateOfJoin, 'p_admission_class_id': admissionClassId,
      'p_fee_total': feeTotal, 'p_discount_amount': discountAmount, 'p_discount_reason': discountReason,
      'p_last_school_name': lastSchoolName, 'p_last_school_grno': lastSchoolGrNo, 'p_last_school_class': lastSchoolClass,
      'p_last_school_medium': lastSchoolMedium, 'p_last_school_place': lastSchoolPlace,
      'p_prev_attendance_days': prevAttendanceDays, 'p_last_exam_given': lastExamGiven, 'p_prev_percentage': prevPercentage,
    }));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> deleteStudentPermanently(String employeeId, String studentId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_student_delete_permanently', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_student_id': studentId}));
  }

  static Future<void> issueTc(String employeeId, {
    required String studentId, String? enrollmentId, required String tcNumber, required String issueDate,
    required String leavingDate, required String reason, String? conduct, bool duesCleared = false, String? remarks,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_issue_tc', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_student_id': studentId, 'p_enrollment_id': enrollmentId,
      'p_tc_number': tcNumber, 'p_issue_date': issueDate, 'p_leaving_date': leavingDate, 'p_reason': reason,
      'p_conduct': conduct, 'p_dues_cleared': duesCleared, 'p_remarks': remarks,
    }));
  }

  static Future<Map<String, dynamic>> createImpersonationCode(String employeeId, String targetType, String targetId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_create_impersonation_code', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_type': targetType, 'p_target_id': targetId,
    }));
    return Map<String, dynamic>.from(res as Map);
  }

  // ── Employees (full CRUD) ────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> employees(String employeeId, {String? search}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employees', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_search': search}));
    return _list(res);
  }

  static Future<Map<String, dynamic>> employeeDetails(String employeeId, String targetId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employee_details', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_id': targetId}));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<Map<String, dynamic>> addEmployee(String employeeId, {
    required String empCode, required String name, required String type, required String designation,
    String? department, String? gender, String? dob, String? phone, String? email, String? address,
    String? joiningDate, String? employmentType,
  }) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employee_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_emp_code': empCode, 'p_name': name, 'p_type': type, 'p_designation': designation,
      'p_department': department, 'p_gender': gender, 'p_dob': dob, 'p_phone': phone, 'p_email': email,
      'p_address': address, 'p_joining_date': joiningDate, 'p_employment_type': employmentType,
    }));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> updateEmployee(String employeeId, String targetId, {
    required String name, required String designation, String? department, String? phone, String? email,
    String? address, String? status,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_employee_update', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_id': targetId, 'p_name': name, 'p_designation': designation,
      'p_department': department, 'p_phone': phone, 'p_email': email, 'p_address': address, 'p_status': status,
    }));
  }

  static Future<bool> resetEmployeePassword(String employeeId, String targetId, String newPassword) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employee_reset_password', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_id': targetId, 'p_new_password': newPassword,
    }));
    return res == true;
  }

  // ── Fees ─────────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> feeStructures(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_fee_structures', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> upsertFeeStructure(String employeeId, String classId, num tuition, num uniform) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_fee_structure_upsert', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_class_id': classId, 'p_tuition': tuition, 'p_uniform': uniform,
    }));
  }

  static Future<List<Map<String, dynamic>>> studentsFees(String employeeId, {String? search}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_students_fees', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_search': search}));
    return _list(res);
  }

  static Future<void> recordFeePayment(String employeeId, {
    required String enrollmentId, required String studentId, required num amount, required String date, String? receivedBy,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_record_fee_payment', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_enrollment_id': enrollmentId, 'p_student_id': studentId,
      'p_amount': amount, 'p_date': date, 'p_received_by': receivedBy,
    }));
  }

  // ── Expenses ─────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> expenses(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_expenses', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> addExpense(String employeeId, {
    required String title, String? category, required num amount, required String date, String? paidBy, String? note,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_expense_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_title': title, 'p_category': category, 'p_amount': amount,
      'p_date': date, 'p_paid_by': paidBy, 'p_note': note,
    }));
  }

  static Future<void> deleteExpense(String employeeId, String expenseId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_expense_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_expense_id': expenseId}));
  }

  // ── Inventory (full item/batch CRUD) ────────────────────────────────────
  static Future<Map<String, dynamic>> addInventoryItem(String employeeId, {
    required String name, String? category, String unit = 'Pcs', int lowStockAt = 10, String? storageAddress,
  }) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_inventory_item_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_name': name, 'p_category': category, 'p_unit': unit,
      'p_low_stock_at': lowStockAt, 'p_storage_address': storageAddress,
    }));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> deleteInventoryItem(String employeeId, String itemId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_inventory_item_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_item_id': itemId}));
  }

  static Future<void> addInventoryBatch(String employeeId, {
    required String itemId, required int qty, required String receivedDate, String? receivedBy, String? note,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_inventory_batch_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_item_id': itemId, 'p_qty': qty,
      'p_received_date': receivedDate, 'p_received_by': receivedBy, 'p_note': note,
    }));
  }

  // ── Syllabus (full chapter CRUD) ─────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> syllabus(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_syllabus', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> addSyllabusChapter(String employeeId, {
    required String teacherId, required String className, required String subject, required String chapter,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_syllabus_chapter_add', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_teacher_id': teacherId, 'p_class': className,
      'p_subject': subject, 'p_chapter': chapter,
    }));
  }

  static Future<void> setSyllabusChapterStatus(String employeeId, String chapterId, String status) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_syllabus_chapter_set_status', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_chapter_id': chapterId, 'p_status': status,
    }));
  }

  static Future<void> deleteSyllabusChapter(String employeeId, String chapterId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_syllabus_chapter_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_chapter_id': chapterId}));
  }

  static Future<List<Map<String, dynamic>>> teachingStaff(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_employees', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_search': null}));
    return _list(res).where((e) => e['type'] == 'teaching').toList();
  }

  // ── GR Book (register view) ─────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> grBook(String employeeId, {String? search}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_gr_book', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_search': search}));
    return _list(res);
  }

  // ── Settings: Users & Roles ──────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> adminUsers(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_users_list', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> createAdminUser(String employeeId, String name, String initials, String role) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_user_create', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_name': name, 'p_initials': initials, 'p_role': role,
    }));
  }

  static Future<void> updateAdminUser(String employeeId, String targetId, String name, String initials, String role) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_user_update', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_id': targetId, 'p_name': name, 'p_initials': initials, 'p_role': role,
    }));
  }

  static Future<void> deleteAdminUser(String employeeId, String targetId) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_user_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_id': targetId}));
  }

  // ── Super-Admin: Salary (management only) ────────────────────────────────
  static Future<List<Map<String, dynamic>>> salaryPayments(String employeeId, {String? from, String? to}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_salary_payments', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_from': from, 'p_to': to}));
    return _list(res);
  }

  static Future<void> recordSalaryPayment(String employeeId, {
    required String targetEmployeeId, required String month, required num amount, required String paidOn, String? paidBy,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_record_salary_payment', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_target_employee_id': targetEmployeeId, 'p_month': month,
      'p_amount': amount, 'p_paid_on': paidOn, 'p_paid_by': paidBy,
    }));
  }

  // ── Kiosk Settings (senior_admin/management only) ─────────────────────────
  static Future<Map<String, dynamic>> kioskGetSettings(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_get_settings', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return Map<String, dynamic>.from(_firstRow(res as List, 'staff_admin_kiosk_get_settings'));
  }

  static Future<void> kioskSaveSettings(String employeeId, {
    required String? expectedStartTime, required int lateGraceMinutes, required String? absentCutoffTime, required String? shiftEndTime,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_save_settings', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken,
      'p_expected_start_time': expectedStartTime,
      'p_late_grace_minutes': lateGraceMinutes,
      'p_absent_cutoff_time': absentCutoffTime,
      'p_shift_end_time': shiftEndTime,
    }));
  }

  static Future<void> kioskSetPin(String employeeId, String pin) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_set_pin', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_pin': pin}));
  }

  static Future<List<Map<String, dynamic>>> kioskListSpecialDays(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_list_special_days', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> kioskSaveSpecialDay(String employeeId, {
    required String date, String? expectedStartTime, int? lateGraceMinutes, String? absentCutoffTime, String? shiftEndTime, String? reason,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_save_special_day', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken,
      'p_date': date,
      'p_expected_start_time': expectedStartTime,
      'p_late_grace_minutes': lateGraceMinutes,
      'p_absent_cutoff_time': absentCutoffTime,
      'p_shift_end_time': shiftEndTime,
      'p_reason': reason,
    }));
  }

  static Future<void> kioskDeleteSpecialDay(String employeeId, String date) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_delete_special_day', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_date': date}));
  }

  // ── Staff Attendance (Kiosk) report, date-range scoped ────────────────────
  static Future<List<Map<String, dynamic>>> kioskAttendanceReport(String employeeId, {required String fromDate, required String toDate}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_kiosk_attendance_report', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_from_date': fromDate, 'p_to_date': toDate,
    }));
    return _list(res);
  }

  // ── Rules & Regulations ────────────────────────────────────────────────────
  // Reads go direct (anon already has SELECT on school_rules) - only the
  // save needs a tier-checked RPC.
  static Future<Map<String, String>> getSchoolRules() async {
    final res = await client.from('school_rules').select('audience, content');
    final byAudience = {'teacher': '', 'student': ''};
    for (final row in List<Map<String, dynamic>>.from(res as List)) {
      byAudience[row['audience'] as String] = row['content'] as String? ?? '';
    }
    return byAudience;
  }

  static Future<void> saveSchoolRules(String employeeId, String audience, String content) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_save_school_rules', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_audience': audience, 'p_content': content,
    }));
  }

  // ── Year Planning (school calendar events) ─────────────────────────────────
  static Future<List<Map<String, dynamic>>> getCalendarEvents({String? startDate, String? endDate}) async {
    var query = client.from('school_calendar_events').select('*');
    if (startDate != null) query = query.gte('event_date', startDate);
    if (endDate != null) query = query.lte('event_date', endDate);
    final res = await query.order('event_date');
    return _list(res);
  }

  static Future<void> addCalendarEvent(String employeeId, {
    required String date, required String category, required String label, String? icon, List<String>? classes,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_calendar_add_event', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_date': date, 'p_category': category, 'p_label': label, 'p_icon': icon, 'p_classes': classes,
    }));
  }

  static Future<void> updateCalendarEvent(String employeeId, String id, {
    required String date, required String category, required String label, String? icon,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_calendar_update_event', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_id': id, 'p_date': date, 'p_category': category, 'p_label': label, 'p_icon': icon,
    }));
  }

  static Future<void> deleteCalendarEvent(String employeeId, String id) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_calendar_delete_event', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_id': id}));
  }

  // ── Impersonation audit log (senior_admin/management only) ─────────────────
  static Future<List<Map<String, dynamic>>> impersonationLog(String employeeId, {int limit = 200}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_impersonation_log', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_limit': limit}));
    return _list(res);
  }

  // ── Exams: Monthly Test default max marks ──────────────────────────────────
  static Future<int> getMonthlyTestMaxMarks() async {
    final res = await client.from('school_profile').select('monthly_test_max_marks').limit(1).maybeSingle();
    return (res?['monthly_test_max_marks'] as num?)?.toInt() ?? 25;
  }

  static Future<void> saveMonthlyTestMaxMarks(String employeeId, int maxMarks) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_save_monthly_test_max_marks', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_max_marks': maxMarks}));
  }

  // ── Exams: Monthly Tests, read-only visibility ──────────────────────────────
  static Future<List<Map<String, dynamic>>> monthlyTests(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_monthly_tests', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> monthlyTestMarks(String employeeId, String examId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_monthly_test_marks', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_exam_id': examId}));
    return _list(res);
  }

  // ── Exams: Official Exams CRUD ──────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getAcademicYears() async {
    final res = await client.from('academic_years').select('*');
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> getActiveClasses(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_class_list', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> getClassSubjects() async {
    final res = await client.from('class_subjects').select('class_name, subject_name').order('sort_order');
    return _list(res);
  }

  static Future<List<Map<String, dynamic>>> getOfficialExams({String? academicYearId}) async {
    var query = client.from('official_exams').select('*');
    if (academicYearId != null) query = query.eq('academic_year_id', academicYearId);
    final res = await query.order('sort_order');
    return _list(res);
  }

  static Future<Map<String, dynamic>> createOfficialExam(String employeeId, {
    required String name, required String startDate, required String endDate, String? academicYearId, int sortOrder = 0,
  }) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_official_exam_create', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_name': name, 'p_start_date': startDate, 'p_end_date': endDate,
      'p_academic_year_id': academicYearId, 'p_sort_order': sortOrder,
    }));
    return Map<String, dynamic>.from(res as Map);
  }

  static Future<void> updateOfficialExam(String employeeId, String id, {
    required String name, required String startDate, required String endDate, required int sortOrder,
  }) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_official_exam_update', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_id': id, 'p_name': name, 'p_start_date': startDate, 'p_end_date': endDate, 'p_sort_order': sortOrder,
    }));
  }

  static Future<void> deleteOfficialExam(String employeeId, String id) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_official_exam_delete', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_id': id}));
  }

  static Future<List<Map<String, dynamic>>> getExamSubjectConfig(String examId) async {
    final res = await client.from('official_exam_subject_config').select('class_name, subject_name, max_marks').eq('exam_id', examId);
    return _list(res);
  }

  static Future<void> saveExamSubjectMaxMarks(String employeeId, String examId, String className, String subjectName, int maxMarks) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_exam_subject_max_marks_save', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_exam_id': examId, 'p_class_name': className, 'p_subject_name': subjectName, 'p_max_marks': maxMarks,
    }));
  }

  static Future<void> saveExamSubjectMaxMarksBulk(String employeeId, String examId, List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    await _withNetworkRetry(() => client.rpc('staff_admin_exam_subject_max_marks_bulk', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_exam_id': examId, 'p_rows': rows}));
  }

  static Future<List<Map<String, dynamic>>> officialExamMarksEntered(String employeeId, String examId, String className) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_official_exam_marks_entered', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_exam_id': examId, 'p_class_name': className,
    }));
    return _list(res);
  }

  // ── Attendance Overview + reminders (senior_admin/management only) ─────────
  static Future<List<Map<String, dynamic>>> attendanceOverview(String employeeId, String date) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_attendance_overview', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_date': date}));
    return _list(res);
  }

  static Future<Map<String, dynamic>> sendAttendanceReminders(String employeeId, String date, {List<String>? sectionIds}) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_send_attendance_reminders', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_date': date, 'p_section_ids': sectionIds,
    }));
    return Map<String, dynamic>.from(_firstRow(res as List, 'staff_admin_send_attendance_reminders'));
  }

  // ── Diagnostics (senior_admin/management only) ─────────────────────────────
  static Future<List<Map<String, dynamic>>> diagnosticReports(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_diagnostic_reports', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return _list(res);
  }

  static Future<void> markDiagnosticReport(String employeeId, String reportId, String status) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_mark_diagnostic_report', params: {
      'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_report_id': reportId, 'p_status': status,
    }));
  }

  static Future<bool> getDiagnosticsEnabled(String employeeId) async {
    final res = await _withNetworkRetry(() => client.rpc('staff_admin_get_diagnostics_enabled', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken}));
    return res as bool? ?? false;
  }

  static Future<void> setDiagnosticsEnabled(String employeeId, bool enabled) async {
    await _withNetworkRetry(() => client.rpc('staff_admin_set_diagnostics_enabled', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken, 'p_enabled': enabled}));
  }

  // ── Reports (condensed mobile versions; senior_admin/management only,
  // Fees Super Admin is management-only) ─────────────────────────────────────
  static Future<List<Map<String, dynamic>>> reportStudents(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_students', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportTcIssued(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_tc_issued', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportPayments(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_payments', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportFees(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_fees', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportFeesSuperAdmin(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_fees_super_admin', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportEmployees(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_employees', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));

  static Future<List<Map<String, dynamic>>> reportInventory(String employeeId) async =>
    _list(await _withNetworkRetry(() => client.rpc('staff_admin_report_inventory', params: {'p_employee_id': employeeId, 'p_session_token': AuthService.to.sessionToken})));
}
