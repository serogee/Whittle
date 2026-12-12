import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Stands in for the phone's video player and counts the players alive, from
/// the moment one is created until its release has finished.
class FakeVideoPlatform extends VideoPlayerPlatform {
  static FakeVideoPlatform install() {
    final platform = FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    return platform;
  }

  /// How long the phone takes to release a player.
  Duration releaseDelay = Duration.zero;

  /// While set, new players never report that they are ready.
  bool holdOpening = false;
  bool failToCreate = false;

  final Set<int> alive = {};
  final List<String> openedUris = [];
  final Map<int, int> positions = {};
  int mostAlive = 0;
  int _nextId = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    if (failToCreate) throw PlatformException(code: 'no_decoder');
    final id = _nextId++;
    alive.add(id);
    if (alive.length > mostAlive) mostAlive = alive.length;
    openedUris.add(options.dataSource.uri ?? '');
    positions[id] = 0;
    return id;
  }

  @override
  Future<void> dispose(int playerId) async {
    if (releaseDelay > Duration.zero) await Future<void>.delayed(releaseDelay);
    alive.remove(playerId);
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    // A cancel of its own, so releasing a player runs on the test clock.
    final events = StreamController<VideoEvent>(onCancel: () async {});
    if (!holdOpening) {
      events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(1920, 1080),
        ),
      );
    }
    return events.stream;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position.inMilliseconds;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      Duration(milliseconds: positions[playerId] ?? 0);

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}
