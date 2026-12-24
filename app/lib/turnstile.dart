import 'package:flutter/widgets.dart';

import 'turnstile_mobile.dart' if (dart.library.js_interop) 'turnstile_web.dart' as impl;

/// Public site key of the Cloudflare Turnstile widget (from config/prod.json).
const turnstileSiteKey = String.fromEnvironment('TURNSTILE_SITE_KEY');

/// The "I'm human" check. Calls [onToken] with a token when solved, null when it expires.
/// Renders nothing when no site key is configured (local development).
class TurnstileBox extends StatelessWidget {
  const TurnstileBox({super.key, required this.baseUrl, required this.onToken});
  final String baseUrl;
  final ValueChanged<String?> onToken;

  @override
  Widget build(BuildContext context) {
    if (turnstileSiteKey.isEmpty) return const SizedBox.shrink();
    final url = '$baseUrl/turnstile.html?sitekey=${Uri.encodeQueryComponent(turnstileSiteKey)}';
    return SizedBox(height: 72, child: impl.TurnstileView(url: url, onToken: onToken));
  }
}

/// Turns the page's message ("token|…", "expired", "error") into a token or null.
String? parseTurnstileMessage(String msg) => msg.startsWith('token|') ? msg.substring(6) : null;
