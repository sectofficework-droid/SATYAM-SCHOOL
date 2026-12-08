import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../core/theme/app_theme.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/supabase_service.dart';
import '../../app/routes/app_routes.dart';

// REQ-SEC-023 (2026-12-07): shown instead of the normal home screen right
// after a login that returned must_change_password: true - 424/425
// students and 16/29 employees are still on the shared default password
// (`Satyam@123`), which is sitting in plaintext in this repo's own SQL
// files on a currently-public GitHub repo. Not dismissible (no back
// button, no skip) - the whole point is this can't be bypassed.
//
// currentPassword is the one just typed into the login form itself
// (threaded through from LoginController) - when present, this skips
// straight to the new-password step so nobody has to retype the default
// they may barely remember. On a restored session (splash screen, no
// password in memory) it's null instead, so a "Current Password" field
// is shown first and verified before the new-password step appears -
// same two-step shape the Profile screen's own Change Password sheet
// already uses.
//
// Shared by both apps (TeacherQueryPage/StudentQueryPage's pattern) - the
// only difference is which RPC changeTeacherPassword/changeStudentPassword/
// verifyTeacherPassword/verifyStudentPassword hits and which home route to
// land on afterward.
class ForceChangePasswordPage extends StatefulWidget {
  final String subjectType; // 'teacher' | 'student'
  final String? currentPassword;
  const ForceChangePasswordPage({super.key, required this.subjectType, this.currentPassword});
  @override
  State<ForceChangePasswordPage> createState() => _ForceChangePasswordPageState();
}

class _ForceChangePasswordPageState extends State<ForceChangePasswordPage> {
  final _oldCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  String? _error;
  late String? _verifiedOldPassword = widget.currentPassword;

  @override
  void dispose() { _oldCtrl.dispose(); _newCtrl.dispose(); _confirmCtrl.dispose(); super.dispose(); }

  Future<void> _verifyOld() async {
    final oldPw = _oldCtrl.text;
    final id = AuthService.to.profile.value?['id'] as String?;
    if (oldPw.isEmpty) { setState(() => _error = 'Enter your current password.'); return; }
    if (id == null) { setState(() => _error = 'Session error - please sign in again.'); return; }

    setState(() { _saving = true; _error = null; });
    final ok = widget.subjectType == 'teacher'
        ? await SupabaseService.verifyTeacherPassword(employeeId: id, password: oldPw)
        : await SupabaseService.verifyStudentPassword(studentId: id, password: oldPw);

    if (!ok) {
      setState(() { _saving = false; _error = 'Incorrect password. Please contact the admin office.'; });
      return;
    }
    setState(() { _saving = false; _verifiedOldPassword = oldPw; });
  }

  Future<void> _submit() async {
    final oldPw = _verifiedOldPassword!;
    final newPw = _newCtrl.text;
    final confirmPw = _confirmCtrl.text;
    final id = AuthService.to.profile.value?['id'] as String?;

    if (newPw.length < 4) { setState(() => _error = 'New password must be at least 4 characters.'); return; }
    if (newPw != confirmPw) { setState(() => _error = 'New password and confirmation do not match.'); return; }
    if (newPw == oldPw) { setState(() => _error = 'Choose a password different from your current one.'); return; }
    if (id == null) { setState(() => _error = 'Session error - please sign in again.'); return; }

    setState(() { _saving = true; _error = null; });
    final ok = widget.subjectType == 'teacher'
        ? await SupabaseService.changeTeacherPassword(employeeId: id, oldPassword: oldPw, newPassword: newPw)
        : await SupabaseService.changeStudentPassword(studentId: id, oldPassword: oldPw, newPassword: newPw);

    if (!ok) {
      // Only possible if the password changed elsewhere in between - back
      // to the verify step rather than letting this dead-end.
      setState(() { _saving = false; _verifiedOldPassword = null; _error = 'Please verify your current password again.'; });
      return;
    }

    await AuthService.to.updateProfileFields({'must_change_password': false});
    if (!mounted) return;
    Get.offAllNamed(widget.subjectType == 'teacher' ? Routes.teacherHome : Routes.studentHome);
  }

  @override
  Widget build(BuildContext context) {
    final verified = _verifiedOldPassword != null;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
          title: const Text('Set a New Password'),
          automaticallyImplyLeading: false,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              width: 64, height: 64,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [AppColors.navy, AppColors.navyMid], begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(Icons.lock_reset_rounded, color: Colors.white, size: 30),
            ),
            const SizedBox(height: 20),
            const Text('For your security, please set a new password before continuing.',
              style: TextStyle(fontSize: 14, color: AppColors.textLight, height: 1.4)),
            const SizedBox(height: 24),

            if (!verified) ...[
              TextField(
                controller: _oldCtrl,
                obscureText: _obscure,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Current Password',
                  prefixIcon: const Icon(Icons.lock_outline_rounded, color: AppColors.navy, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18, color: AppColors.textHint),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 24),
              GestureDetector(
                onTap: _saving ? null : _verifyOld,
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: AppColors.navyGradient,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: AppColors.navy.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6))],
                  ),
                  child: Center(child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
                    : const Text('Verify', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'Poppins'))),
                ),
              ),
            ] else ...[
              TextField(
                controller: _newCtrl,
                obscureText: _obscure,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'New Password',
                  prefixIcon: const Icon(Icons.lock_outline_rounded, color: AppColors.navy, size: 20),
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 18, color: AppColors.textHint),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _confirmCtrl,
                obscureText: _obscure,
                decoration: const InputDecoration(labelText: 'Confirm New Password', prefixIcon: Icon(Icons.lock_outline_rounded, color: AppColors.navy, size: 20)),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 24),
              GestureDetector(
                onTap: _saving ? null : _submit,
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: AppColors.navyGradient,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: AppColors.navy.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6))],
                  ),
                  child: Center(child: _saving
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
                    : const Text('Set Password & Continue', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'Poppins'))),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
