import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../state/whittle_app_state.dart';

/// How Whittle asks for access: what it needs and why, then one main
/// action. Choosing a folder and sample files are the two ways around it.
///
/// [onGranted] runs once any of the three paths worked.
class AccessPrimer extends StatefulWidget {
  const AccessPrimer({super.key, required this.onGranted});

  final VoidCallback onGranted;

  @override
  State<AccessPrimer> createState() => _AccessPrimerState();
}

enum _Busy { none, media, folder, sample }

class _AccessPrimerState extends State<AccessPrimer> {
  _Busy _busy = _Busy.none;
  String? _message;

  Future<void> _run(_Busy which, Future<bool> Function() op) async {
    if (_busy != _Busy.none) return;
    setState(() {
      _busy = which;
      _message = null;
    });
    var ok = false;
    try {
      ok = await op();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _busy = _Busy.none;
      if (!ok && which == _Busy.media) {
        _message =
            "Android didn't allow access. You can choose a folder or "
            'try sample files instead.';
      }
    });
    if (ok) widget.onGranted();
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.read(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              WSpace.gutter,
              WSpace.xl,
              WSpace.gutter,
              WSpace.md,
            ),
            children: [
              Text(
                'Let Whittle see your files',
                style: WType.display.copyWith(color: c.ink),
              ),
              const SizedBox(height: WSpace.xs),
              Text(
                'It only looks. Nothing changes until you say so.',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: WSpace.xl),
              const _Reason(
                icon: Symbols.photo_library_rounded,
                title: 'Photos and videos',
                body: 'To find screenshots, copies and big videos.',
              ),
              const _Reason(
                icon: Symbols.folder_open_rounded,
                title: 'Folders you choose',
                body: 'Downloads, documents, anything you pick.',
              ),
              const _Reason(
                icon: Symbols.lock_rounded,
                title: 'Stays on your phone',
                body: 'Nothing is uploaded. Discards go to Trash first.',
              ),
              if (_message != null) ...[
                const SizedBox(height: WSpace.md),
                WBanner(
                  message: _message!,
                  tone: WBannerTone.warning,
                  icon: Symbols.info_rounded,
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            WSpace.gutter,
            WSpace.xs,
            WSpace.gutter,
            WSpace.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WButton.primary(
                label: 'Allow photos & videos',
                expand: true,
                loading: _busy == _Busy.media,
                onPressed: () =>
                    _run(_Busy.media, state.requestMediaPermissions),
              ),
              const SizedBox(height: WSpace.xs),
              WButton.secondary(
                label: 'Choose a folder',
                icon: Symbols.create_new_folder_rounded,
                expand: true,
                loading: _busy == _Busy.folder,
                onPressed: () => _run(
                  _Busy.folder,
                  () async => await state.addLocalFolder() != null,
                ),
              ),
              WButton.text(
                label: 'Try with sample files',
                expand: true,
                loading: _busy == _Busy.sample,
                onPressed: () => _run(_Busy.sample, () async {
                  await state.setDemoMode(true);
                  return true;
                }),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Reason extends StatelessWidget {
  const _Reason({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: WSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WRowIcon(icon),
          const SizedBox(width: WSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: WType.label.copyWith(color: c.ink)),
                const SizedBox(height: 2),
                Text(body, style: WType.body.copyWith(color: c.inkMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
