import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers which page (tab) is open so a browser refresh or reopening the app lands on it.
/// Website: the page is in the address (…/#/helpers). Android: saved on the device.
class PageMemory {
  PageMemory(this.key, this.slugs);
  final String key;          // storage key, e.g. 'app.tab'
  final List<String> slugs;  // one per tab, e.g. ['summary', 'setup', …]

  /// The tab to open: from the address if it names one, else the last one saved.
  Future<int> initial() async {
    final fromUrl = slugs.indexOf(Uri.base.fragment.replaceAll('/', '').split('?').first);
    if (fromUrl >= 0) return fromUrl;
    final saved = (await SharedPreferences.getInstance()).getString(key);
    return saved != null && slugs.contains(saved) ? slugs.indexOf(saved) : 0;
  }

  Future<void> remember(int index) async {
    final slug = slugs[index];
    SystemNavigator.routeInformationUpdated(uri: Uri(path: '/$slug'), replace: true); // updates the address on the web
    await (await SharedPreferences.getInstance()).setString(key, slug);
  }
}

/// Every route name (e.g. '/helpers' after a refresh) opens the same root widget; the page itself
/// is picked by [PageMemory]. Without this, Flutter would look for a route called '/helpers'.
List<Route<dynamic>> singleRootRoute(Widget root) => [MaterialPageRoute(builder: (_) => root)];
