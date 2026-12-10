import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

/// A station's own page, full screen, over the map.
///
/// A bottom sheet was the first shape and it was wrong: the sheet owns the
/// vertical drag, so the page inside could not scroll, and it left the map
/// visible under a page that needs the whole viewport. A pushed route gives
/// the page the screen, a real back stack, and its own scrolling.
///
/// `flutter_inappwebview` has no Linux or Windows implementation, so
/// [isSupported] is Android-only and the caller opens the external browser
/// elsewhere. The app bar always keeps "Open in browser" as a fallback for a
/// page that refuses to render in a webview.
class StationPageScreen extends StatefulWidget {
  final String url;
  final String title;

  const StationPageScreen({super.key, required this.url, required this.title});

  /// Whether an in-app page can show [url]. The caller must use the external
  /// browser when this is false.
  static bool get isSupported => Platform.isAndroid;

  /// Push the station page over the current route.
  static Future<void> open(
    BuildContext context, {
    required String url,
    required String title,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StationPageScreen(url: url, title: title),
      ),
    );
  }

  @override
  State<StationPageScreen> createState() => _StationPageScreenState();
}

class _StationPageScreenState extends State<StationPageScreen> {
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A third-party page logs ad, CORS and WebGL messages through the WebView's
    // console. In a debug build Chromium copies every one to logcat, which
    // floods the app log. Turning web contents debugging off stops that; the
    // page itself is unaffected. The onConsoleMessage handler below is the
    // plugin-side half of the same silence.
    if (Platform.isAndroid) {
      unawaited(
        InAppWebViewController.setWebContentsDebuggingEnabled(false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E1E),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E1E1E),
        foregroundColor: Colors.white70,
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton(
            onPressed: _openInBrowser,
            child: const Text(
              'Open in browser',
              style: TextStyle(fontSize: 11, color: Colors.lightBlueAccent),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _error != null
                ? _buildError()
                : InAppWebView(
                    initialUrlRequest: URLRequest(url: WebUri(widget.url)),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      transparentBackground: true,
                    ),
                    onConsoleMessage: (_, _) {},
                    onLoadStart: (_, _) {
                      if (!mounted) return;
                      setState(() {
                        _loading = true;
                        _error = null;
                      });
                    },
                    onLoadStop: (_, _) {
                      if (mounted) setState(() => _loading = false);
                    },
                    onReceivedError: (_, request, error) {
                      if (!mounted) return;
                      // A page this heavy always has failed subresources (ads,
                      // analytics, a blocked beacon). Only a main-frame failure
                      // means the page itself did not load.
                      if (request.isForMainFrame != true) return;
                      setState(() {
                        _loading = false;
                        _error = error.description;
                      });
                    },
                    onReceivedHttpError: (_, request, response) {
                      if (!mounted) return;
                      if (request.isForMainFrame != true) return;
                      setState(() {
                        _loading = false;
                        _error = 'HTTP ${response.statusCode}';
                      });
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.public_off, size: 40, color: Colors.white38),
            const SizedBox(height: 12),
            const Text(
              'Could not show this page here.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              _error ?? '',
              style: const TextStyle(color: Colors.white38, fontSize: 11),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _openInBrowser,
              child: const Text('Open in browser'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openInBrowser() async {
    await launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication);
  }
}
