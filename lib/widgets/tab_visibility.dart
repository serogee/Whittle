import 'package:flutter/widgets.dart';

/// Reports whether the enclosing workspace tab is currently visible.
///
/// Widgets with active media playback (such as video players) listen to this
/// scope so background tabs pause playback when the user switches tabs.
class AppTabVisibility extends InheritedWidget {
  const AppTabVisibility({
    super.key,
    required this.isActive,
    required super.child,
  });

  final bool isActive;

  static bool isActiveOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<AppTabVisibility>()
            ?.isActive ??
        true;
  }

  @override
  bool updateShouldNotify(AppTabVisibility oldWidget) =>
      isActive != oldWidget.isActive;
}
