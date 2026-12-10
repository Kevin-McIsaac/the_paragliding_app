import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

/// The station page shown in an in-app sheet on Android.
///
/// `flutter_inappwebview` has no Linux or Windows implementation, so those
/// platforms open the page in the external browser instead. The sheet itself
/// always offers "Open in browser" as a fallback, because a page that a site
/// blocks inside a webview is still worth opening in the real browser.
class StationPageSheet extends StatefulWidget {
  final String url;
  final String title;

  const StationPageSheet({super.key, required this.url, required this.title});

  /// Whether an in-app sheet can show [url]. The caller must use the external
  /// browser when this is false.
  static bool get isSupported => Platform.isAndroid;

  /// Show the station page in a modal bottom sheet.
  static Future<void> show(
    BuildContext context, {
    required String url,
    required String title,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF1E1E1E),
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.85,
        child: StationPageSheet(url: url, title: title),
      ),
    );
  }

  @override
  State<StationPageSheet> createState() => _StationPageSheetState();
}

class _StationPageSheetState extends State<StationPageSheet> {
  bool _loading = true;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white70,
                  ),
                ),
              ),
              TextButton(
                onPressed: _openInBrowser,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Open in browser',
                  style: TextStyle(fontSize: 11, color: Colors.lightBlueAccent),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18, color: Colors.white70),
                onPressed: () => Navigator.of(context).pop(),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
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
                  onLoadStart: (_, _) {
                    if (mounted) setState(() => _loading = true);
                  },
                  onLoadStop: (_, _) {
                    if (mounted) setState(() => _loading = false);
                  },
                  onReceivedError: (_, _, error) {
                    if (!mounted) return;
                    setState(() {
                      _loading = false;
                      _error = error.description;
                    });
                  },
                ),
        ),
      ],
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
    await launchUrl(
      Uri.parse(widget.url),
      mode: LaunchMode.externalApplication,
    );
  }
}
