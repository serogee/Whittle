import 'dart:async';

import 'package:video_player/video_player.dart';

/// Keeps the app to one video player at a time.
///
/// A player holds a hardware decoder and its buffers until the platform has
/// finished releasing it. Opening the next one before that stacks them up, and
/// a few large videos in a row can use all the memory Android gives the app.
/// So a new player is created only once the previous one is really gone.
class VideoPlayerSlot {
  VideoPlayerSlot._();

  static final VideoPlayerSlot instance = VideoPlayerSlot._();

  /// A platform that never confirms a release must not block video for good.
  static const Duration _releaseLimit = Duration(seconds: 2);

  Object? _owner;
  VideoPlayerController? _player;
  Completer<void>? _cancelled;
  void Function()? _onTaken;

  /// Set while a player is still being released.
  Future<void>? _releasing;

  /// Creates and opens a player for [owner], releasing whichever came before.
  /// [onTaken] runs if another owner takes the slot later.
  ///
  /// Returns null when [owner] closed the slot, or lost it, before the video
  /// was ready. Throws when the video can't be opened.
  Future<VideoPlayerController?> open({
    required Object owner,
    required VideoPlayerController Function() create,
    required void Function() onTaken,
  }) async {
    final taken = identical(_owner, owner) ? null : _onTaken;
    _release();
    taken?.call();

    final cancelled = Completer<void>();
    _owner = owner;
    _cancelled = cancelled;
    _onTaken = onTaken;
    if (_releasing != null) await _releasing;
    // Swiped past while waiting: no player was created at all.
    if (cancelled.isCompleted) return null;

    final player = create();
    _player = player;
    try {
      // A player released while opening may never finish opening.
      await Future.any([player.initialize(), cancelled.future]);
    } catch (_) {
      if (cancelled.isCompleted) return null;
      if (!player.value.hasError) {
        // The platform never made a player, so there is no release to wait for.
        _player = null;
        unawaited(_dispose(player));
      }
      _release();
      rethrow;
    }
    return cancelled.isCompleted ? null : player;
  }

  /// Releases [owner]'s player, or stops it from opening. Does nothing once
  /// another owner has the slot.
  void close(Object owner) {
    if (identical(_owner, owner)) _release();
  }

  /// Whether [player] is the one player alive, and not being released.
  bool holds(VideoPlayerController player) => identical(_player, player);

  void _release() {
    final player = _player;
    _cancelled?.complete();
    _owner = null;
    _player = null;
    _cancelled = null;
    _onTaken = null;
    if (player == null) return;
    final earlier = _releasing;
    final releasing = Future.wait([
      ?earlier,
      _dispose(player).timeout(_releaseLimit, onTimeout: () {}),
    ]);
    _releasing = releasing;
    releasing.whenComplete(() {
      if (identical(_releasing, releasing)) _releasing = null;
    });
  }

  static Future<void> _dispose(VideoPlayerController player) async {
    try {
      await player.dispose();
    } catch (_) {
      // Nothing left to release.
    }
  }
}
