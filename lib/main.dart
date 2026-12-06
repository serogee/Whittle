import 'dart:async';

import 'package:flutter/material.dart';

import 'design/design.dart';
import 'widgets/whittle_rive_art.dart';

import 'package:flutter/services.dart';

import 'app.dart';
import 'state/whittle_app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );
  runApp(const _Bootstrap());
}

/// Starts the app state and never leaves the user on a blank screen: a failed
/// start shows what went wrong with a Retry button.
class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  WhittleAppState? _state;
  Object? _error;

  /// Boot is usually instant. When it isn't (the first sample-file set is
  /// being drawn), say so after a moment instead of showing a blank page.
  bool _slow = false;
  Timer? _slowTimer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _slow = true);
    });
    final state = WhittleAppState();
    try {
      await state.initialize();
      if (!mounted) return;
      setState(() => _state = state);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state != null) return WhittleApp(appState: state);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: WTheme.light(),
      darkTheme: WTheme.dark(),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: _error != null
                ? _BootError(error: _error!, onRetry: _start)
                : _slow
                ? const _BootSlow()
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

class _BootSlow extends StatelessWidget {
  const _BootSlow();

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const WhittleBirdMascot(mood: WhittleBirdMood.idle, size: 120),
        const SizedBox(height: WSpace.md),
        Text(
          'Getting your files ready…',
          style: WType.body.copyWith(color: c.inkMuted),
        ),
      ],
    );
  }
}

class _BootError extends StatelessWidget {
  const _BootError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("Whittle couldn't start", style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Your files were not touched. $error',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}
