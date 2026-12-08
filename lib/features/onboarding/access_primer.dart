import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/access_resume_observer.dart';

/// How Whittle asks for access during onboarding: one main storage permission
/// action, with a quiet photos-and-videos fallback if full storage is declined.
///
/// [onGranted] runs once access is granted (either directly or on app resume
/// after returning from Android's All Files Access settings screen).
class AccessPrimer extends StatefulWidget {
  const AccessPrimer({super.key, required this.onGranted});

  final VoidCallback onGranted;

  @override
  State<AccessPrimer> createState() => _AccessPrimerState();
}

enum _Busy { none, storage, media }

class _AccessPrimerState extends State<AccessPrimer>
    with WidgetsBindingObserver, AccessResumeObserver {
  _Busy _busy = _Busy.none;
  String? _message;
  bool _grantedFired = false;

  void _completeIfGranted(WhittleAppState state) {
    if (_grantedFired || !mounted) return;
    if (state.accessStatus.hasAnyAccess) {
      _grantedFired = true;
      widget.onGranted();
    }
  }

  @override
  Future<void> onAccessResumed() async {
    await super.onAccessResumed();
    if (!mounted) return;
    final state = WhittleScope.read(context);
    if (state.accessStatus.hasAnyAccess) {
      setState(() {
        _busy = _Busy.none;
        _message = null;
      });
      _completeIfGranted(state);
    }
  }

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
    final state = WhittleScope.read(context);
    final granted = ok || state.accessStatus.hasAnyAccess;
    setState(() {
      _busy = _Busy.none;
      if (!granted) {
        _message = which == _Busy.storage
            ? 'Storage access is still off. Turn it on in Settings, or allow '
                  'photos and videos below.'
            : "Android didn't allow media access. Try allowing storage access "
                  'above.';
      }
    });
    if (granted) _completeIfGranted(state);
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final needsSettingsToggle = state.gateway.sdkInt >= 30;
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
                'Allow storage access',
                style: WType.display.copyWith(color: c.ink),
              ),
              const SizedBox(height: WSpace.xs),
              Text(
                'One permission lets Whittle scan, sort, and clean files '
                'across your phone. Nothing changes until you apply.',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: WSpace.xl),
              const _Reason(
                icon: Symbols.sd_storage_rounded,
                title: 'Full device storage',
                body: 'Screenshots, downloads, videos, and documents in one place.',
              ),
              const _Reason(
                icon: Symbols.folder_open_rounded,
                title: 'Direct folder browsing',
                body:
                    'Browse and clean any folder immediately without picking '
                    'folders one by one.',
              ),
              const _Reason(
                icon: Symbols.lock_rounded,
                title: 'Stays on your phone',
                body: 'Nothing is uploaded. Discards go to Trash first.',
              ),
              if (needsSettingsToggle) ...[
                const SizedBox(height: WSpace.xs),
                WBanner(
                  message:
                      'Android opens Settings. Turn on Allow access to manage '
                      'all files, then press Back to continue.',
                  icon: Symbols.info_rounded,
                ),
              ],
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
                label: 'Allow storage access',
                icon: Symbols.sd_storage_rounded,
                expand: true,
                loading: _busy == _Busy.storage,
                onPressed: () =>
                    _run(_Busy.storage, state.requestAllFilesAccess),
              ),
              const SizedBox(height: WSpace.xxs),
              WButton.text(
                label: 'Or allow photos & videos only',
                expand: true,
                loading: _busy == _Busy.media,
                onPressed: () =>
                    _run(_Busy.media, state.requestMediaPermissions),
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
