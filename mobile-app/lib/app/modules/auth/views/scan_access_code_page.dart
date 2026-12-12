import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../core/app_config.dart';
import '../../../routes/app_routes.dart';

enum _Stage { scanning, loading, error }

// Scans the QR the admin panel now renders alongside its existing Admin
// Access Code (see ImpersonationCodeModal in admin-panel's student page) -
// same code the "Have an Admin Access Code?" field on LoginView already
// accepts typed, so this goes through the exact same
// AuthService.loginWithAccessCode call and routing LoginController.login's
// access-code branch uses. Student flavor only (see AppPagesStudent).
class ScanAccessCodePage extends StatefulWidget {
  const ScanAccessCodePage({super.key});
  @override
  State<ScanAccessCodePage> createState() => _ScanAccessCodePageState();
}

class _ScanAccessCodePageState extends State<ScanAccessCodePage> {
  final _scannerController = MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates);
  _Stage _stage = _Stage.scanning;
  String _message = '';
  bool _handled = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    final barcodes = capture.barcodes;
    final code = barcodes.isNotEmpty ? barcodes.first.rawValue : null;
    if (code == null || code.isEmpty) return;
    _handled = true;
    await _scannerController.stop();

    setState(() => _stage = _Stage.loading);
    final err = await AuthService.to.loginWithAccessCode(code.trim(), AppConfig.lockedRole);
    if (!mounted) return;
    if (err != null) {
      setState(() { _stage = _Stage.error; _message = err; });
      return;
    }
    Get.offAllNamed(Routes.studentHome);
  }

  void _retry() {
    setState(() { _stage = _Stage.scanning; _message = ''; _handled = false; });
    _scannerController.start();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.navyDark,
    body: SafeArea(
      child: switch (_stage) {
        _Stage.scanning => _buildScanning(),
        _Stage.loading  => _buildMessage(spinner: true, text: 'Signing in...'),
        _Stage.error    => _buildMessage(icon: Icons.close_rounded, iconColor: AppColors.red, text: _message, retry: _retry),
      },
    ),
  );

  Widget _buildScanning() => Column(children: [
    Align(
      alignment: Alignment.topLeft,
      child: IconButton(
        icon: const Icon(Icons.close_rounded, color: Colors.white70),
        onPressed: () => Get.back(),
      ),
    ),
    const SizedBox(height: 8),
    const Text('Scan the Access Code QR', style: TextStyle(
      color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
    const SizedBox(height: 20),
    Expanded(
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: 280, height: 280,
            child: MobileScanner(controller: _scannerController, onDetect: _onDetect),
          ),
        ),
      ),
    ),
    const Padding(
      padding: EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: Text('Ask the school office to show the QR code on their screen', textAlign: TextAlign.center, style: TextStyle(
        color: AppColors.amber, fontSize: 14, fontFamily: 'Poppins')),
    ),
  ]);

  Widget _buildMessage({IconData? icon, Color? iconColor, bool spinner = false, required String text, VoidCallback? retry}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (spinner) const CircularProgressIndicator(color: Colors.white)
        else Container(
          width: 96, height: 96,
          decoration: BoxDecoration(color: iconColor, shape: BoxShape.circle),
          child: Icon(icon, color: Colors.white, size: 56),
        ),
        const SizedBox(height: 24),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(
          color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, fontFamily: 'Poppins')),
        if (retry != null) ...[
          const SizedBox(height: 24),
          TextButton(
            onPressed: retry,
            child: const Text('Try Again', style: TextStyle(color: AppColors.amber, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        ],
      ]),
    ),
  );
}
