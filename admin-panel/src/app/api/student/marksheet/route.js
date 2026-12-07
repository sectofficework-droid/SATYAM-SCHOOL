import { NextResponse } from "next/server";
import { getAdminClient, requireAdminOrMobileSession } from "@/lib/apiAuth";
import { getStudentsForReportByIds } from "@/lib/studentService";
import { getSingleExamMarksheet, getMarksheetsForClass, getCurrentOfficialExams } from "@/lib/marksheetService";
import { buildMarksheetView, generateMarksheetHTML } from "@/lib/marksheetGenerator";

// Student-facing marksheet view (2026-12-07) - the Marksheet PDF has always
// been admin-only (Documents -> Marksheet), built as raw HTML rendered via
// the browser's own print-to-PDF (marksheetGenerator.js), never a stored
// file. There's nothing for a mobile app to "download" directly, so this
// route lets the Flutter Student app open the SAME generated page in a
// WebView (reusing buildMarksheetView/generateMarksheetHTML verbatim, not a
// re-implementation that could drift) - the WebView's own Download/Print
// control turns it into a PDF client-side, same as an admin already does.
//
// Auth: same pattern as the mobile S3 routes (requireAdminOrMobileSession) -
// a student's own mobile session token, sent as headers (query-string
// params are more likely to end up in server/proxy access logs - see
// s3/view-url/route.js's note), not a Supabase Auth session.
//
// exam_marks/students/student_enrollments/classes/sections/
// official_exam_marks/student_attendance are all anon-locked (REQ-SEC-002),
// so every read here goes through the service-role client - see the
// `client` param threaded through fetchAttendanceByStudent/
// getSingleExamMarksheet/getMarksheetsForClass for exactly this reason.
export async function GET(request) {
  const params = new URL(request.url).searchParams;
  const studentId = request.headers.get("x-student-id") || params.get("student_id");
  const sessionToken = request.headers.get("x-session-token") || params.get("session_token");
  const examId = params.get("exam_id"); // absent => final/annual marksheet across all exams

  const supabaseAdmin = getAdminClient();
  if (!supabaseAdmin) return htmlError("Server configuration error: missing service key", 500);

  const { errorResponse } = await requireAdminOrMobileSession(request, supabaseAdmin, {
    subjectType: "student",
    subjectId: studentId,
    sessionToken,
  });
  if (errorResponse) return htmlError("Not authorized", 401);

  try {
    const { data: year, error: yearErr } = await supabaseAdmin
      .from("academic_years").select("id").eq("is_current", true).single();
    if (yearErr || !year) return htmlError("No current academic year configured.", 500);

    const { data: targetEnr, error: targetErr } = await supabaseAdmin
      .from("student_enrollments")
      .select("class_id")
      .eq("student_id", studentId)
      .eq("academic_year_id", year.id)
      .maybeSingle();
    if (targetErr) throw targetErr;
    if (!targetEnr) return htmlError("No current enrollment found for this student.", 404);

    const { data: classmateRows, error: cmErr } = await supabaseAdmin
      .from("student_enrollments")
      .select("student_id")
      .eq("class_id", targetEnr.class_id)
      .eq("academic_year_id", year.id);
    if (cmErr) throw cmErr;

    const classmates = await getStudentsForReportByIds(supabaseAdmin, classmateRows.map(r => r.student_id));
    const me = classmates.find(s => s._studentId === studentId);
    if (!me) return htmlError("Student record not found.", 404);

    let sheets, mode, examName = "", examNames = [];
    const officialExams = await getCurrentOfficialExams();
    if (examId) {
      mode = "single";
      examName = officialExams.find(e => e.id === examId)?.name || "";
      sheets = await getSingleExamMarksheet(classmates, me.std, examId, supabaseAdmin);
    } else {
      mode = "final";
      examNames = officialExams.map(e => e.name);
      sheets = await getMarksheetsForClass(classmates, me.std, supabaseAdmin);
    }

    const mySheet = sheets.find(sh => sh.studentId === studentId);
    if (!mySheet || mySheet.hasAnyMark === false) {
      return htmlError("No marks have been entered for this exam yet.", 200);
    }

    const logoUrl = new URL(request.url).origin + "/school-logo.jpg";
    const view = buildMarksheetView(me, mySheet, mode, examNames, examName, logoUrl, null);
    const html = withDownloadButton(generateMarksheetHTML([view]));

    return new NextResponse(html, { status: 200, headers: { "Content-Type": "text/html; charset=utf-8" } });
  } catch (e) {
    return htmlError(`Could not load marksheet: ${e.message || e}`, 500);
  }
}

// A floating button, hidden from the printed/saved page itself (the same
// @media print rule marksheetGenerator.js's own styles already use for
// anything that isn't part of the sheet), since window.print() is the only
// "download" affordance a plain HTML page has.
function withDownloadButton(html) {
  const button = `
<button onclick="window.print()" style="position:fixed;bottom:20px;right:20px;z-index:999;
  padding:14px 22px;border:none;border-radius:999px;background:#1E3A5F;color:#fff;
  font-family:sans-serif;font-size:15px;font-weight:700;box-shadow:0 4px 16px rgba(0,0,0,.3);
  cursor:pointer;" class="ms-download-btn">Download / Print</button>
<style>@media print { .ms-download-btn { display:none !important; } }</style>`;
  return html.replace("</body>", `${button}</body>`);
}

function htmlError(message, status) {
  const html = `<!DOCTYPE html><html><head><meta charset="UTF-8"><title>Marksheet</title></head>
<body style="font-family:sans-serif;display:flex;align-items:center;justify-content:center;
height:100vh;margin:0;background:#F0F4FF;color:#334155;text-align:center;padding:24px;">
<div>${escapeHtml(message)}</div></body></html>`;
  return new NextResponse(html, { status, headers: { "Content-Type": "text/html; charset=utf-8" } });
}

function escapeHtml(s) {
  return String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}
