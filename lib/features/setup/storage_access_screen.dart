import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../design/design.dart' show WColors;
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../onboarding/access_primer.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';

class StorageAccessScreen extends StatelessWidget {
  const StorageAccessScreen({
    super.key,
    this.isModal = false,
  });

  final bool isModal;

  @override
  Widget build(BuildContext context) {
    // Access was lost after setup: ask the same way first run does. The root
    // gate moves on by itself once access is back.
    if (!isModal) {
      return Scaffold(
        backgroundColor: WColors.of(context).paper,
        body: SafeArea(child: AccessPrimer(onGranted: () {})),
      );
    }
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final status = state.accessStatus;

    return Scaffold(
      appBar: isModal
          ? AppBar(
              title: const Text('Storage Access'),
              leading: IconButton(
                icon: const Icon(CupertinoIcons.back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            )
          : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
          children: [
            Center(
              child: WhittleBirdMascot(
                mood: status.hasAnyAccess
                    ? WhittleBirdMood.happy
                    : WhittleBirdMood.surprised,
                size: 128,
                caption: status.hasAnyAccess
                    ? 'Storage ready!'
                    : 'Choose folders to whittle.',
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isModal ? 'Accessible storage' : 'Welcome to Whittle',
              textAlign: TextAlign.center,
              style: WhittleTextStyles.largeTitle(p),
            ),
            const SizedBox(height: 8),
            Text(
              'Whittle works 100% offline. Grant shared media access or pick local folders so you can review and clean files safely.',
              textAlign: TextAlign.center,
              style: WhittleTextStyles.body(p).copyWith(color: p.inkSecondary),
            ),
            const SizedBox(height: 24),
            WhittleGroupedCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        status.hasMediaAccess
                            ? CupertinoIcons.checkmark_seal_fill
                            : CupertinoIcons.photo_on_rectangle,
                        color: status.hasMediaAccess ? p.keep : p.move,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Shared Media (MediaStore)',
                              style: WhittleTextStyles.bodyStrong(p),
                            ),
                            Text(
                              status.hasMediaAccess
                                  ? 'Photos, videos, and audio are ready to scan.'
                                  : 'Allows browsing and reviewing shared images, videos, and audio.',
                              style: WhittleTextStyles.meta(p),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (!status.hasMediaAccess) ...[
                    const SizedBox(height: 14),
                    WhittlePillButton(
                      label: 'Grant media access',
                      icon: CupertinoIcons.lock_open_fill,
                      expanded: true,
                      onTap: () => state.requestMediaPermissions(),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            WhittleGroupedCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons.folder_badge_plus,
                        color: p.move,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Local Folders (Storage Access)',
                              style: WhittleTextStyles.bodyStrong(p),
                            ),
                            Text(
                              'Persisted folder grants for documents, downloads, and move destinations.',
                              style: WhittleTextStyles.meta(p),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  WhittlePillButton(
                    label: 'Choose local folder',
                    icon: CupertinoIcons.add,
                    variant: WhittleButtonVariant.secondary,
                    expanded: true,
                    onTap: () => state.addLocalFolder(),
                  ),
                ],
              ),
            ),
            if (status.locations.isNotEmpty) ...[
              const SizedBox(height: 22),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'INCLUDED IN BROWSING & SCANS',
                  style: WhittleTextStyles.caption(p),
                ),
              ),
              WhittleGroupedCard(
                child: Column(
                  children: [
                    for (int i = 0; i < status.locations.length; i++) ...[
                      if (i > 0) Divider(height: 1, color: p.hairline),
                      ListTile(
                        leading: Icon(
                          status.locations[i].isConnected
                              ? CupertinoIcons.folder_fill
                              : CupertinoIcons.exclamationmark_triangle_fill,
                          color: status.locations[i].isConnected
                              ? p.move
                              : p.warning,
                        ),
                        title: Text(
                          status.locations[i].label,
                          style: WhittleTextStyles.bodyStrong(p),
                        ),
                        subtitle: Text(
                          status.locations[i].displayPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WhittleTextStyles.meta(p),
                        ),
                        trailing: status.locations[i].isConnected
                            ? Icon(
                                CupertinoIcons.check_mark_circled_solid,
                                size: 18,
                                color: p.keep,
                              )
                            : TextButton(
                                onPressed: () => state.addLocalFolder(),
                                child: const Text('Reconnect'),
                              ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            WhittleGroupedCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Demo Sandbox Mode',
                          style: WhittleTextStyles.bodyStrong(p),
                        ),
                        Text(
                          'Use realistic sample files & duplicates to explore every workflow safely.',
                          style: WhittleTextStyles.meta(p),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: state.gateway.isDemoMode,
                    onChanged: (v) => state.setDemoMode(v),
                  ),
                ],
              ),
            ),
            if (isModal && status.hasAnyAccess) ...[
              const SizedBox(height: 20),
              WhittlePillButton(
                label: 'Done',
                expanded: true,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
