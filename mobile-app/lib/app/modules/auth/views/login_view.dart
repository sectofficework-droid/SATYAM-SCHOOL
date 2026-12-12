import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../routes/app_routes.dart';
import '../controllers/login_controller.dart';

class LoginView extends GetView<LoginController> {
  const LoginView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // false, not the default true: the header above the form card has a
      // fixed-size logo+title that doesn't shrink - letting the keyboard
      // resize the whole body (and so the header's flex slice) overflowed
      // it the moment the keyboard opened. The form card's own
      // SingleChildScrollView below adds the keyboard-height padding
      // instead, so fields still scroll clear of the keyboard.
      resizeToAvoidBottomInset: false,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.navyGradient),
        child: SafeArea(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 750),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => Column(
              children: [
                // Header: logo + school name
                Expanded(
                  flex: 3,
                  child: Opacity(
                    opacity: v.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, -30 * (1 - v)),
                      child: Center(child: _Header()),
                    ),
                  ),
                ),
                // Form card slides up
                Expanded(
                  flex: 7,
                  child: Opacity(
                    opacity: v.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, 60 * (1 - v)),
                      child: _FormCard(controller: controller),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 96, height: 96,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 24, offset: const Offset(0, 8)),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Image.asset('assets/images/school_logo.jpg', fit: BoxFit.contain),
          ),
        ),
      ),
      const SizedBox(height: 18),
      const Text(
        'SATYAM STARS INTERNATIONAL SCHOOL',
        style: TextStyle(
          color: Colors.white,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          fontFamily: 'Poppins',
        ),
        textAlign: TextAlign.center,
      ),
    ],
  );
}

class _FormCard extends StatelessWidget {
  final LoginController controller;
  const _FormCard({required this.controller});

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: AppColors.bg,
      borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
    ),
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 28, 24, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),

          Text(controller.role == UserRole.teacher ? 'Teacher Sign In' : 'Student Sign In',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.text)),
          const SizedBox(height: 4),
          const Text('Sign in to continue',
            style: TextStyle(fontSize: 14, color: AppColors.textLight)),
          const SizedBox(height: 24),

          Obx(() => controller.useAccessCode.value
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: controller.codeCtrl,
                    textInputAction: TextInputAction.done,
                    textCapitalization: TextCapitalization.characters,
                    onFieldSubmitted: (_) => controller.login(),
                    decoration: const InputDecoration(
                      labelText: 'Admin Access Code',
                      hintText: 'e.g. AB12CD34',
                      prefixIcon: Icon(Icons.vpn_key_outlined, color: AppColors.navy),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => Get.toNamed(Routes.loginScanAccessCode),
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                    label: const Text('Scan QR instead'),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: controller.idCtrl,
                    textInputAction: TextInputAction.next,
                    keyboardType: TextInputType.text,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: controller.role == UserRole.teacher ? 'Employee Code' : 'Enrollment No.',
                      hintText: controller.role == UserRole.teacher ? 'e.g. EMP001' : 'e.g. 0001',
                      prefixIcon: const Icon(Icons.badge_outlined, color: AppColors.navy),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Obx(() => TextFormField(
                    controller: controller.passCtrl,
                    obscureText: !controller.showPass.value,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => controller.login(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline, color: AppColors.navy),
                      suffixIcon: IconButton(
                        icon: Icon(
                          controller.showPass.value ? Icons.visibility_off : Icons.visibility,
                          color: AppColors.textHint,
                        ),
                        onPressed: () => controller.showPass.toggle(),
                      ),
                    ),
                  )),
                ],
              )),
          const SizedBox(height: 14),

          Obx(() => controller.errorMsg.value.isEmpty
            ? const SizedBox.shrink()
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 300),
                builder: (_, v, child) => Opacity(
                  opacity: v,
                  child: Transform.translate(offset: Offset(0, 10 * (1-v)), child: child),
                ),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: AppColors.redLight,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.red.withValues(alpha: .3)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.error_outline, color: AppColors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(controller.errorMsg.value,
                      style: const TextStyle(color: AppColors.red, fontSize: 13))),
                  ]),
                ),
              )),

          const SizedBox(height: 6),

          Obx(() => _GradientButton(
            onTap: controller.loading.value ? null : controller.login,
            loading: controller.loading.value,
          )),

          const SizedBox(height: 20),
          const Center(
            child: Text(
              'Forgot password? Contact school admin.',
              style: TextStyle(color: AppColors.textLight, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Obx(() => TextButton(
              onPressed: controller.toggleAccessCode,
              child: Text(
                controller.useAccessCode.value ? 'Back to normal sign in' : 'Have an Admin Access Code?',
                style: const TextStyle(color: AppColors.textLight, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            )),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text('© 2026 Satyam Stars International School',
              style: TextStyle(color: AppColors.textHint, fontSize: 11)),
          ),
        ],
      ),
    ),
  );
}

class _GradientButton extends StatefulWidget {
  final VoidCallback? onTap;
  final bool loading;
  const _GradientButton({this.onTap, required this.loading});

  @override
  State<_GradientButton> createState() => _GradientButtonState();
}

class _GradientButtonState extends State<_GradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTapDown: (_) => setState(() => _pressed = true),
    onTapUp: (_) { setState(() => _pressed = false); widget.onTap?.call(); },
    onTapCancel: () => setState(() => _pressed = false),
    child: AnimatedScale(
      scale: _pressed ? 0.97 : 1.0,
      duration: const Duration(milliseconds: 100),
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          gradient: widget.onTap == null
            ? null
            : AppColors.navyGradient,
          color: widget.onTap == null ? AppColors.textHint : null,
          borderRadius: BorderRadius.circular(14),
          boxShadow: widget.onTap != null ? [
            BoxShadow(color: AppColors.navy.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6)),
          ] : null,
        ),
        child: Center(
          child: widget.loading
            ? const SizedBox(width: 22, height: 22,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
            : const Text('Sign In',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
        ),
      ),
    ),
  );
}
