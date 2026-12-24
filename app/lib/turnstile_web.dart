import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'turnstile.dart';

/// Website: the hosted Turnstile page in an iframe; the page posts "turnstile|…" messages back.
class TurnstileView extends StatefulWidget {
  const TurnstileView({super.key, required this.url, required this.onToken});
  final String url;
  final ValueChanged<String?> onToken;
  @override
  State<TurnstileView> createState() => _TurnstileViewState();
}

class _TurnstileViewState extends State<TurnstileView> {
  static int _seq = 0;
  late final String _viewType = 'turnstile-${_seq++}';
  late final JSFunction _listener = ((web.MessageEvent e) {
    if (e.origin != web.window.location.origin) return;
    final data = e.data;
    if (data == null || !data.isA<JSString>()) return;
    final msg = (data as JSString).toDart;
    if (msg.startsWith('turnstile|')) widget.onToken(parseTurnstileMessage(msg.substring(10)));
  }).toJS;

  @override
  void initState() {
    super.initState();
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final f = web.HTMLIFrameElement()
        ..src = widget.url
        ..style.border = 'none'
        ..style.width = '100%'
        ..style.height = '100%';
      return f;
    });
    web.window.addEventListener('message', _listener);
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _viewType);
}
