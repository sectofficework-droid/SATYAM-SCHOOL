import supabase from "./supabase";

// ── School Profile ─────────────────────────────────────────────
export async function getSchoolProfile() {
  const { data, error } = await supabase
    .from("school_profile")
    .select("*")
    .limit(1)
    .single();
  if (error) throw error;
  return data;
}

export async function saveSchoolProfile(form) {
  const { error } = await supabase
    .from("school_profile")
    .update({
      name:       form.name?.trim(),
      address:    form.address?.trim(),
      city:       form.city?.trim(),
      state:      form.state?.trim(),
      pincode:    form.pin?.trim(),
      phone:      form.phone?.trim(),
      email:      form.email?.trim(),
      website:    form.website?.trim() || null,
      board:      form.board,
      medium:     form.medium,
      udise:      form.udise?.trim(),
      updated_at: new Date().toISOString(),
    })
    .not("id", "is", null);
  if (error) throw error;
}

// ── Timetable — period definitions ───────────────────────────────
// Prayer/Period/Recess start-end times per day-group (Mon–Wed, Thu–Fri,
// Saturday). Stored on the same single-row school_profile table as the rest
// of school-wide config - was previously Zustand-only (localStorage), which
// meant an edit only ever showed up on the browser that made it.
export async function getPeriodDefs() {
  const { data, error } = await supabase
    .from("school_profile")
    .select("period_defs")
    .limit(1)
    .single();
  if (error) throw error;
  return data?.period_defs || null;
}

// ── Fee Reminder Templates ────────────────────────────────────────
// Previously Zustand-only (localStorage) - same class of bug as
// period_defs before it was moved here (see comment above): an edit only
// ever showed up on the browser that made it, so a template change made by
// one admin silently never applied when a different admin/device sent a
// reminder.
const DEFAULT_FEE_REMINDER_TEMPLATES = {
  en: "Dear Parent,\n{name} (Class {class}, Roll {roll}) has {amount} school fees pending.\nPlease pay on or before {date}.\nThank you,\nSatyam Stars International School, Surat",
  hi: "प्रिय अभिभावक,\n{name} (कक्षा {class}, रोल {roll}) की {amount} स्कूल फीस बाकी है।\nकृपया {date} तक जमा करें।\nधन्यवाद,\nसत्यम स्टार्स इंटरनेशनल स्कूल, सूरत",
  or: "ପ୍ରିୟ ଅଭିଭାବକ,\n{name} (ଶ୍ରେଣୀ {class}, ରୋଲ {roll}) ର {amount} ସ୍କୁଲ ଶୁଳ୍କ ବାକି ଅଛି।\nଦଯାକରି {date} ପୂର୍ବରୁ ଦିଅନ୍ତୁ।\nଧନ୍ୟବାଦ,\nସତ୍ୟମ ଷ୍ଟାର୍ସ ଇଣ୍ଟରନ୍ୟାସନାଲ ସ୍କୁଲ, ସୁରାଟ",
};

export async function getFeeReminderTemplates() {
  const { data, error } = await supabase
    .from("school_profile")
    .select("fee_reminder_templates")
    .limit(1)
    .single();
  if (error) throw error;
  return data?.fee_reminder_templates || DEFAULT_FEE_REMINDER_TEMPLATES;
}

export async function saveFeeReminderTemplates(templates) {
  const { error } = await supabase
    .from("school_profile")
    .update({ fee_reminder_templates: templates, updated_at: new Date().toISOString() })
    .not("id", "is", null);
  if (error) throw error;
}

// ── Exam Reminder Lead Time ───────────────────────────────────────
// REQ-FEAT-030: how many days before an exam its push reminder fires -
// read fresh by the send_exam_reminders() pg_cron job on every run (see
// mobile-app/SUPABASE_EXAM_REMINDERS.sql), so a change here takes effect
// on the very next scheduled run with no redeploy.
export async function getExamReminderLeadDays() {
  const { data, error } = await supabase
    .from("school_profile")
    .select("exam_reminder_lead_days")
    .limit(1)
    .single();
  if (error) throw error;
  return data?.exam_reminder_lead_days ?? 1;
}

export async function saveExamReminderLeadDays(days) {
  const { error } = await supabase
    .from("school_profile")
    .update({ exam_reminder_lead_days: days, updated_at: new Date().toISOString() })
    .not("id", "is", null);
  if (error) throw error;
}

export async function savePeriodDefs(defs) {
  const { error } = await supabase
    .from("school_profile")
    .update({ period_defs: defs, updated_at: new Date().toISOString() })
    .not("id", "is", null);
  if (error) throw error;
}

// { groupName: [weekday, ...] } - which weekdays use which day group's
// periods. Mirrors getPeriodDefs/savePeriodDefs exactly; see
// mobile-app/SUPABASE_TIMETABLE_CUSTOMIZE_MERGE.sql for why this exists as
// its own column rather than being inferred from the group's name.
export async function getDayGroupWeekdays() {
  const { data, error } = await supabase
    .from("school_profile")
    .select("day_group_weekdays")
    .limit(1)
    .single();
  if (error) throw error;
  return data?.day_group_weekdays || null;
}

export async function saveDayGroupWeekdays(map) {
  const { error } = await supabase
    .from("school_profile")
    .update({ day_group_weekdays: map, updated_at: new Date().toISOString() })
    .not("id", "is", null);
  if (error) throw error;
}

// ── Help Desk — Admin Numbers (Student app) ──────────────────────
export async function getHelpDeskAdminNumbers() {
  const { data, error } = await supabase
    .from("helpdesk_admin_numbers")
    .select("*")
    .order("sort_order");
  if (error) throw error;
  return data || [];
}

// Wholesale replace — simplest correct approach for a small admin-managed
// list that already lives inside one form-level Save (no per-row diffing).
// Insert-then-delete-old (not delete-then-insert): if the insert fails, the
// old rows are still there and nothing is lost.
export async function saveHelpDeskAdminNumbers(numbers) {
  const { data: existing, error: fetchErr } = await supabase
    .from("helpdesk_admin_numbers")
    .select("id");
  if (fetchErr) throw fetchErr;
  const oldIds = (existing || []).map(r => r.id);

  if (numbers.length) {
    const { error: insErr } = await supabase
      .from("helpdesk_admin_numbers")
      .insert(numbers.map((n, i) => ({ label: n.label.trim(), phone: n.phone.trim(), sort_order: i })));
    if (insErr) throw insErr;
  }

  if (oldIds.length) {
    const { error: delErr } = await supabase
      .from("helpdesk_admin_numbers")
      .delete()
      .in("id", oldIds);
    if (delErr) throw delErr;
  }
}

// ── Academic Years ─────────────────────────────────────────────
export async function getAcademicYears() {
  const { data, error } = await supabase
    .from("academic_years")
    .select("id, label, is_current, admission_date, readmission_date")
    .order("label");
  if (error) throw error;
  return data || [];
}

export async function addAcademicYear(label) {
  const { data, error } = await supabase
    .from("academic_years")
    .insert({ label, is_current: false })
    .select()
    .single();
  if (error) throw error;
  return data;
}

export async function deleteAcademicYear(id) {
  const { error } = await supabase
    .from("academic_years")
    .delete()
    .eq("id", id);
  if (error) throw error;
}

export async function saveCurrentYear(yearId, { admissionDate, readmissionDate }) {
  const { error: clearErr } = await supabase
    .from("academic_years")
    .update({ is_current: false })
    .not("id", "is", null);
  if (clearErr) throw clearErr;
  const { error } = await supabase
    .from("academic_years")
    .update({
      is_current:       true,
      admission_date:   admissionDate || null,
      readmission_date: readmissionDate || null,
    })
    .eq("id", yearId);
  if (error) throw error;
}

// ── Fee Structures ─────────────────────────────────────────────
export async function getFeeStructuresForYear(yearId) {
  const { data, error } = await supabase
    .from("fee_structures")
    .select("class_id, tuition_amount, uniform_amount, old_student_discount, classes(id, name, sort_order)")
    .eq("academic_year_id", yearId);
  if (error) throw error;
  return (data || []).sort(
    (a, b) => (a.classes?.sort_order ?? 99) - (b.classes?.sort_order ?? 99)
  );
}

// REQ-BUG-034: uniform fee (per class) and the old-student-discount amount
// for the current academic year, read live from fee_structures instead of
// the Zustand/localStorage copy (store.js's uniformFees/oldStudentDiscount)
// that only updates when someone saves Fee Structure on that same browser -
// promoting a student from a different device used stale or hardcoded
// values. Both already live in fee_structures (saveFeeStructuresForYear
// writes old_student_discount onto every row for the year, same value
// each time, since it's one policy setting, not truly per-class).
export async function getCurrentYearPromotionConfig() {
  const { data: yr } = await supabase
    .from("academic_years")
    .select("id")
    .eq("is_current", true)
    .single();
  if (!yr) return { uniformByClass: {}, oldStudentDiscount: 1000 };
  const { data, error } = await supabase
    .from("fee_structures")
    .select("uniform_amount, old_student_discount, classes(name)")
    .eq("academic_year_id", yr.id);
  if (error) { console.error("getCurrentYearPromotionConfig:", error); return { uniformByClass: {}, oldStudentDiscount: 1000 }; }
  const uniformByClass = Object.fromEntries(
    (data || []).filter(r => r.classes?.name).map(r => [r.classes.name, Number(r.uniform_amount) || 0])
  );
  const oldStudentDiscount = (data || []).find(r => r.old_student_discount != null)?.old_student_discount ?? 1000;
  return { uniformByClass, oldStudentDiscount: Number(oldStudentDiscount) || 1000 };
}

// { [className]: tuition+uniform } for the current academic year — used to
// auto-fill a student's fee total from their class instead of manual entry.
export async function getCurrentYearClassFees() {
  const { data: yr } = await supabase
    .from("academic_years")
    .select("id")
    .eq("is_current", true)
    .single();
  if (!yr) return {};
  const { data, error } = await supabase
    .from("fee_structures")
    .select("tuition_amount, uniform_amount, classes(name)")
    .eq("academic_year_id", yr.id);
  if (error) console.error("getCurrentYearClassFees:", error);
  if (error || !data) return {};
  return Object.fromEntries(
    data
      .filter(r => r.classes?.name)
      .map(r => [r.classes.name, (Number(r.tuition_amount) || 0) + (Number(r.uniform_amount) || 0)])
  );
}

export async function saveFeeStructuresForYear(yearId, rows, oldDiscount) {
  const { error } = await supabase
    .from("fee_structures")
    .upsert(
      rows.map(r => ({
        academic_year_id:     yearId,
        class_id:             r.classId,
        tuition_amount:       r.tuition,
        uniform_amount:       r.uniform,
        old_student_discount: oldDiscount,
        updated_at:           new Date().toISOString(),
      })),
      { onConflict: "academic_year_id,class_id" }
    );
  if (error) throw error;
}

// ── Active Classes (for dropdowns across the app) ─────────────
export async function getActiveClasses() {
  const { data, error } = await supabase
    .from("classes")
    .select("name, sort_order, sections(name)")
    .eq("is_active", true)
    .order("sort_order");
  if (error) throw error;
  return data || [];
}

// ── Classes & Sections ─────────────────────────────────────────
export async function getClassesWithSections() {
  const { data, error } = await supabase
    .from("classes")
    .select("id, name, sort_order, is_active, sections(id, name, class_teacher, section_supporting_teachers(employee_id, employees(id, name)))")
    .order("sort_order");
  if (error) throw error;
  return data || [];
}

export async function setClassActiveInDB(classId, isActive) {
  const { error } = await supabase
    .from("classes")
    .update({ is_active: isActive })
    .eq("id", classId);
  if (error) throw error;
}

export async function insertSection(classId, name, classTeacherName = null, teacherId = null) {
  const { data, error } = await supabase
    .from("sections")
    .insert({ class_id: classId, name, class_teacher: classTeacherName || null })
    .select()
    .single();
  if (error) throw error;
  if (teacherId) await linkClassTeacher(data.id, teacherId);
  return data;
}

// Teaching staff, for the Classes & Sections "class teacher" picker.
export async function getTeachingEmployees() {
  const { data, error } = await supabase
    .from("employees")
    .select("id, name")
    .eq("type", "teaching")
    .order("name");
  if (error) throw error;
  return data || [];
}

// Points employees.class_teacher_of_section_id at this section (and frees
// whichever employee previously held it) — this is the field the mobile
// app's teacher_login RPC actually reads.
async function linkClassTeacher(sectionId, teacherId) {
  const { error: clearErr } = await supabase
    .from("employees")
    .update({ class_teacher_of_section_id: null })
    .eq("class_teacher_of_section_id", sectionId);
  if (clearErr) throw clearErr;

  if (teacherId) {
    // If this teacher was class teacher of a DIFFERENT section, clear that
    // section's class_teacher text too — otherwise it keeps showing this
    // teacher's name in Settings even after they've moved sections, while
    // the mobile app (which reads the employee-side link) already sees them
    // as having no section.
    const { data: existing, error: fetchErr } = await supabase
      .from("employees")
      .select("class_teacher_of_section_id")
      .eq("id", teacherId)
      .single();
    if (fetchErr) throw fetchErr;
    if (existing?.class_teacher_of_section_id && existing.class_teacher_of_section_id !== sectionId) {
      const { error: staleErr } = await supabase
        .from("sections")
        .update({ class_teacher: null })
        .eq("id", existing.class_teacher_of_section_id);
      if (staleErr) throw staleErr;
    }

    const { error: linkErr } = await supabase
      .from("employees")
      .update({ class_teacher_of_section_id: sectionId })
      .eq("id", teacherId);
    if (linkErr) throw linkErr;
  }
}

export async function updateSectionTeacher(sectionId, teacherName, teacherId = null) {
  await linkClassTeacher(sectionId, teacherId);
  const { error } = await supabase
    .from("sections")
    .update({ class_teacher: teacherName || null })
    .eq("id", sectionId);
  if (error) throw error;
}

// Supporting teachers get the same mobile-app section access as the class
// teacher (see teacher_login RPC) — any number of them per section.
export async function addSupportingTeacher(sectionId, employeeId) {
  const { error } = await supabase
    .from("section_supporting_teachers")
    .insert({ section_id: sectionId, employee_id: employeeId });
  if (error) throw error;
}

export async function removeSupportingTeacher(sectionId, employeeId) {
  const { error } = await supabase
    .from("section_supporting_teachers")
    .delete()
    .eq("section_id", sectionId)
    .eq("employee_id", employeeId);
  if (error) throw error;
}

// Resequences every student in ONE section to Roll 1, 2, 3... with no gaps
// or duplicates, in alphabetical-by-name order - the same order a class's
// attendance register is called in, not whatever the existing roll_no
// values happen to be (renumbering exists precisely because those can be
// wrong/out of order).
//
// Two-phase update: every row is first staged to a negative placeholder
// (-1, -2, ... - can't collide with any real roll_no or with each other),
// then given its real 1..N value in alphabetical order. A direct one-pass
// update isn't safe here the way the old same-order resequence was - target
// rank has no relationship to a row's current roll_no, so assigning ranks
// directly could easily collide with another untouched row still holding
// that exact number, tripping the (academic_year_id, class_id, section_id,
// roll_no) UNIQUE constraint.
async function renumberOneSection(sectionId, yearId) {
  const { data: rows, error } = await supabase
    .from("student_enrollments")
    .select("id, roll_no, students(first_name, last_name)")
    .eq("section_id", sectionId)
    .eq("academic_year_id", yearId);
  if (error) throw error;
  if (!rows || rows.length === 0) return 0;

  const sorted = [...rows].sort((a, b) => {
    const an = `${a.students?.first_name || ""} ${a.students?.last_name || ""}`.trim().toLowerCase();
    const bn = `${b.students?.first_name || ""} ${b.students?.last_name || ""}`.trim().toLowerCase();
    return an.localeCompare(bn);
  });

  for (let i = 0; i < sorted.length; i++) {
    const { error: stageErr } = await supabase
      .from("student_enrollments")
      .update({ roll_no: -(i + 1) })
      .eq("id", sorted[i].id);
    if (stageErr) throw stageErr;
  }
  for (let i = 0; i < sorted.length; i++) {
    // No skip-if-already-correct check here (unlike a same-order resequence)
    // - phase 1 above already moved every row to a negative placeholder, so
    // every row needs this second write regardless of what its roll_no was
    // before this function ran.
    const { error: finalErr } = await supabase
      .from("student_enrollments")
      .update({ roll_no: i + 1 })
      .eq("id", sorted[i].id);
    if (finalErr) throw finalErr;
  }
  return sorted.length;
}

// Same as renumberOneSection, but for every section of every class in one
// go - so renumbering isn't a per-section manual chore each time rolls drift
// out of sequence (a withdrawal, a mid-year transfer, etc.).
export async function renumberAllRollNos() {
  const { data: yr, error: yrErr } = await supabase
    .from("academic_years").select("id").eq("is_current", true).single();
  if (yrErr) throw yrErr;

  const { data: sections, error: secErr } = await supabase.from("sections").select("id");
  if (secErr) throw secErr;

  let total = 0;
  for (const sec of sections || []) {
    total += await renumberOneSection(sec.id, yr.id);
  }
  return total;
}

export async function deleteSectionFromDB(sectionId) {
  await linkClassTeacher(sectionId, null);
  const { error } = await supabase
    .from("sections")
    .delete()
    .eq("id", sectionId);
  if (error) throw error;
}

// ── Subjects per Class (used by the Marksheet report) ──────────
// Keyed by class NAME (matching classes.name's "JR.KG" / "11th - Commerce"
// format, not the Zustand-store "JR KG" format) — this is the same format
// the mobile app's exams.class column stores, which is what the marksheet
// report joins against.
export async function getAllClassSubjects() {
  const { data, error } = await supabase
    .from("class_subjects")
    .select("class_name, subject_name, sort_order")
    .order("sort_order");
  if (error) throw error;
  const map = {};
  (data || []).forEach(r => {
    if (!map[r.class_name]) map[r.class_name] = [];
    map[r.class_name].push(r.subject_name);
  });
  return map;
}

// Subjects flagged "optional" (e.g. MIL (Odia), which only applies to some
// students in a class) - see getMarksheetsForClass in marksheetService.js
// for how this excludes the subject entirely for a student with no mark
// entered, instead of counting it as a 0.
export async function getOptionalSubjects() {
  const { data, error } = await supabase
    .from("class_subjects")
    .select("class_name, subject_name, is_optional");
  if (error) throw error;
  const map = {};
  (data || []).forEach(r => {
    if (r.is_optional || /odi(a|ya)|mil/i.test(r.subject_name)) {
      if (!map[r.class_name]) map[r.class_name] = [];
      map[r.class_name].push(r.subject_name);
    }
  });
  return map;
}

export async function saveClassSubjects(className, subjectNames, optionalSubjectNames = []) {
  const trimmed = subjectNames.map(s => s.trim()).filter(Boolean);
  const optionalSet = new Set(optionalSubjectNames);

  const { data: existing, error: fetchErr } = await supabase
    .from("class_subjects")
    .select("id, subject_name")
    .eq("class_name", className);
  if (fetchErr) throw fetchErr;

  const toDelete = (existing || [])
    .filter(r => !trimmed.includes(r.subject_name))
    .map(r => r.id);
  if (toDelete.length) {
    const { error } = await supabase.from("class_subjects").delete().in("id", toDelete);
    if (error) throw error;
  }

  if (trimmed.length) {
    const { error } = await supabase
      .from("class_subjects")
      .upsert(
        trimmed.map((subject_name, i) => ({
          class_name: className, subject_name, sort_order: i,
          is_optional: optionalSet.has(subject_name) || /odi(a|ya)|mil/i.test(subject_name),
        })),
        { onConflict: "class_name,subject_name" }
      );
    if (error) throw error;
  }

  // REQ-BUG-075: a subject added after an official exam already exists had
  // no official_exam_subject_config row at all, and marksheetService.js's
  // lookup silently fell back to a hardcoded 100 - wrong for a school whose
  // real convention is 50. ExamsTab.js already avoids this the other way
  // (creating an exam pre-fills every existing subject's max marks, "so
  // nothing silently falls back to an invisible default"); this does the
  // same in reverse for a newly-added subject, against every official exam
  // already on the books for the current academic year. Admins can still
  // edit any individual value afterward in Settings → Exams.
  const existingNames = new Set((existing || []).map(r => r.subject_name));
  const newSubjects = trimmed.filter(name => !existingNames.has(name));
  if (newSubjects.length) {
    await backfillExamMaxMarksForNewSubjects(className, newSubjects);
  }
}

const NEW_SUBJECT_DEFAULT_MAX_MARKS = 50;

async function backfillExamMaxMarksForNewSubjects(className, subjectNames) {
  const { data: year } = await supabase
    .from("academic_years")
    .select("id")
    .eq("is_current", true)
    .maybeSingle();
  if (!year) return;

  const { data: exams, error: examErr } = await supabase
    .from("official_exams")
    .select("id")
    .eq("academic_year_id", year.id);
  if (examErr) throw examErr;
  if (!exams || !exams.length) return;

  const rows = [];
  exams.forEach(exam => {
    subjectNames.forEach(subject_name => {
      rows.push({ exam_id: exam.id, class_name: className, subject_name, max_marks: NEW_SUBJECT_DEFAULT_MAX_MARKS });
    });
  });
  const { error } = await supabase
    .from("official_exam_subject_config")
    .upsert(rows, { onConflict: "exam_id,class_name,subject_name" });
  if (error) throw error;
}

// ── Rules & Regulations (one row per audience, shown read-only in the app) ──
export async function getSchoolRules() {
  const { data, error } = await supabase
    .from("school_rules")
    .select("audience, content, updated_at");
  if (error) throw error;
  const byAudience = { teacher: "", student: "" };
  (data || []).forEach(r => { byAudience[r.audience] = r.content || ""; });
  return byAudience;
}

export async function saveSchoolRules(audience, content) {
  const { error } = await supabase
    .from("school_rules")
    .upsert({ audience, content, updated_at: new Date().toISOString() });
  if (error) throw error;
}
