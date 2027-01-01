import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class RemoteWebModuleScreen extends StatefulWidget {
  final String title;
  final Uri uri;

  const RemoteWebModuleScreen({
    super.key,
    required this.title,
    required this.uri,
  });

  @override
  State<RemoteWebModuleScreen> createState() => _RemoteWebModuleScreenState();
}

class _RemoteWebModuleScreenState extends State<RemoteWebModuleScreen> {
  late final WebViewController _controller;
  int _progress = 0;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF050A19))
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onNavigationRequest: (request) {
            final next = Uri.tryParse(request.url);
            return next != null && next.scheme == 'https'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false) return;
            if (mounted) {
              setState(() => _error = 'Could not load this remote feature.');
            }
          },
        ),
      )
      ..loadRequest(widget.uri);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050A19),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          if (_progress < 100 && _error.isEmpty)
            LinearProgressIndicator(
              value: _progress == 0 ? null : _progress / 100,
              minHeight: 2,
              color: const Color(0xFF38BDF8),
              backgroundColor: const Color(0xFF111827),
            ),
          Expanded(
            child: _error.isNotEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFCBD5E1)),
                      ),
                    ),
                  )
                : WebViewWidget(controller: _controller),
          ),
        ],
      ),
    );
  }
}
