import 'package:flutter/widgets.dart';

import '../state/whittle_app_state.dart';

/// Refreshes storage access and workspace data whenever the app returns from
/// an external Android system screen (such as All Files Access settings).
mixin AccessResumeObserver<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      onAccessResumed();
    }
  }

  /// Called on [AppLifecycleState.resumed]. Subclasses can override to react
  /// after [WhittleAppState.refreshAccessAndData] completes.
  Future<void> onAccessResumed() async {
    await WhittleScope.read(context).refreshAccessAndData();
  }
}
