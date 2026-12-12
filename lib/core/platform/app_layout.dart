import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// How the app is navigated: the web app always has a sidebar (icons only
/// when the window is narrow); the iPhone and Android apps always have a
/// bottom bar.
class AppLayout {
  /// Tests set this to check either layout; null follows the platform.
  static bool? sidebarOverride;

  static bool get useSidebar => sidebarOverride ?? kIsWeb;

  /// Below this width the web sidebar shows icons only.
  static const fullSidebarWidth = 840.0;

  static bool compactSidebar(BuildContext context) => MediaQuery.sizeOf(context).width < fullSidebarWidth;
}
