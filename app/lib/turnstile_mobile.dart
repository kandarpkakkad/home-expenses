import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'turnstile.dart';

/// Android: the hosted Turnstile page in a WebView; the page posts the token to TurnstileChannel.
class TurnstileView extends StatefulWidget {
  const TurnstileView({super.key, required this.url, required this.onToken});
  final String url;
  final ValueChanged<String?> onToken;
  @override
  State<TurnstileView> createState() => _TurnstileViewState();
}

class _TurnstileViewState extends State<TurnstileView> {
  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(Colors.transparent)
    ..addJavaScriptChannel('TurnstileChannel', onMessageReceived: (m) => widget.onToken(parseTurnstileMessage(m.message)))
    ..loadRequest(Uri.parse(widget.url));

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _c);
}
