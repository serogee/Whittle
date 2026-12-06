import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../onboarding/access_primer.dart';

/// Shown when Whittle has lost all access after setup. It asks the same way
/// first run does; the root gate moves on by itself once access is back.
/// Managing access lives in Settings › Access.
class StorageAccessScreen extends StatelessWidget {
  const StorageAccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WColors.of(context).paper,
      body: SafeArea(child: AccessPrimer(onGranted: () {})),
    );
  }
}
