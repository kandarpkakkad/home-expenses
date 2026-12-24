import 'reload_mobile.dart' if (dart.library.js_interop) 'reload_web.dart' as impl;

/// Website: reload the page (fetches the current app code). Android: nothing – the caller reloads the data.
void reloadPage() => impl.reloadPage();
bool get canReloadPage => impl.canReloadPage;
