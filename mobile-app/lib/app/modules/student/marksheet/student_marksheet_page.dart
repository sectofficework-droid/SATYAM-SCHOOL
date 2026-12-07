import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/auth_service.dart';
import '../../../../app_bootstrap.dart';

// Opens the admin panel's marksheet page (admin-panel/src/app/api/student/
// marksheet) in a WebView - the Marksheet "PDF" has always been raw HTML
// turned into a PDF via the browser's own print-to-PDF (marksheetGenerator.js,
// REQ-FEAT-008), not a stored file, so this reuses that exact page rather
// than re-implementing the layout. A "Download / Print" button injected
// into that page is the only save affordance, same as an admin already uses.
//
// webview_flutter has no web-platform implementation - not a concern for
// real distribution (this app is Android-only in production, see
// CLAUDE.md), but this web debug build still needs to not crash: falls
// back to opening the URL in the system browser via url_launcher instead.
class StudentMarksheetPage extends StatefulWidget {
  final String? examId; // null = the final/annual marksheet across all exams
  final String title;
  const StudentMarksheetPage({super.key, this.examId, this.title = 'Marksheet'});
  @override
  State<StudentMarksheetPage> createState() => _StudentMarksheetPageState();
}

class _StudentMarksheetPageState extends State<StudentMarksheetPage> {
  WebViewController? _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _initWebView();
  }

  Uri _urlWithParams(Map<String, String> extra) {
    final qp = <String, String>{if (widget.examId != null) 'exam_id': widget.examId!, ...extra};
    return Uri.parse('$adminPanelUrl/api/student/marksheet').replace(queryParameters: qp.isEmpty ? null : qp);
  }

  Map<String, String> get _headers {
    final profile = AuthService.to.profile.value ?? {};
    return {
      'x-student-id': profile['id'] as String? ?? '',
      'x-session-token': AuthService.to.sessionToken ?? '',
    };
  }

  void _initWebView() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) { if (mounted) setState(() => _loading = false); },
        onWebResourceError: (err) {
          if (err.isForMainFrame == false || !mounted) return;
          setState(() { _loading = false; _error = 'Failed to load marksheet.'; });
        },
      ))
      ..loadRequest(_urlWithParams({}), headers: _headers);
    setState(() => _controller = controller);
  }

  // The web fallback can't send custom headers via url_launcher, so the
  // credentials go as query params here instead - acceptable only because
  // this path is dev-build-only (see class comment), never shipped.
  Future<void> _openExternally() => launchUrl(
    _urlWithParams({'student_id': _headers['x-student-id']!, 'session_token': _headers['x-session-token']!}),
    mode: LaunchMode.externalApplication,
  );

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (kIsWeb) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.open_in_new_rounded, size: 48, color: AppColors.navy),
            const SizedBox(height: 16),
            const Text('On this web preview build the marksheet opens in your browser instead of in-app.',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.textLight)),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: _openExternally, child: const Text('Open Marksheet')),
          ]),
        ),
      );
    } else {
      body = Stack(children: [
        if (_controller != null) WebViewWidget(controller: _controller!),
        if (_loading) const Center(child: CircularProgressIndicator(color: AppColors.navy)),
        if (_error != null) Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, style: const TextStyle(color: AppColors.textLight)),
        )),
      ]);
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        flexibleSpace: Container(decoration: const BoxDecoration(gradient: AppColors.navyGradient)),
        title: Text(widget.title),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: body,
    );
  }
}
