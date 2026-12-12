import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player/video_player.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import '../design/design.dart';
import 'file_thumbnail.dart';
import 'preview_image_cache.dart';
import 'tab_visibility.dart';
import 'video_player_slot.dart';

/// Modular preview surface decoupled from browsing/review/deletion logic.
/// Corrupted, unreadable, or unsupported files gracefully fall back to a
/// rich metadata card + Open with action without ever crashing.
class FilePreviewSurface extends StatefulWidget {
  const FilePreviewSurface({
    super.key,
    required this.file,
    required this.gateway,
    this.interactive = false,
    this.isActive = true,
    this.videoInitDelay = const Duration(milliseconds: 180),
    this.contentPadding = EdgeInsets.zero,
    this.onRequestFullscreen,
    this.onOpenWith,
  });

  final FileEntry file;
  final StorageGateway gateway;
  final bool interactive;

  /// Whether this surface is currently the active card on screen. Video
  /// playback initializes only while active and is released immediately when
  /// inactive or replaced.
  final bool isActive;

  /// Brief settle delay before starting video playback so rapid swiping past
  /// video cards never spins up a platform video decoder.
  final Duration videoInitDelay;

  /// Optional padding applied around the media inside the preview canvas
  /// (for example, keeping portrait images clear of overlapping bottom controls).
  final EdgeInsets contentPadding;
  final VoidCallback? onRequestFullscreen;
  final VoidCallback? onOpenWith;

  @override
  State<FilePreviewSurface> createState() => _FilePreviewSurfaceState();
}

class _FilePreviewSurfaceState extends State<FilePreviewSurface>
    with WidgetsBindingObserver {
  ImageProvider? _imageProvider;
  Uint8List? _placeholderThumbBytes;
  Uint8List? _videoPosterBytes;
  String _textContent = '';
  int _nextTextOffset = 0;
  bool _hasMoreText = false;
  bool _loading = true;
  bool _decodeFailed = false;
  bool _videoFailed = false;
  bool _initializedDeps = false;
  bool _tabActive = true;
  bool _appVisible = true;
  int _loadGen = 0;
  Timer? _videoDebounceTimer;
  VideoPlayerController? _videoController;

  /// Where playback was when the player was released, to reopen there.
  Duration _resumeAt = Duration.zero;
  FileMetadata? _lazyMeta;

  bool get _canPlay =>
      widget.isActive &&
      _tabActive &&
      _appVisible &&
      widget.file.isAccessible &&
      widget.file.previewCapability == PreviewCapability.video;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTabActive = AppTabVisibility.isActiveOf(context);
    final tabChanged = _initializedDeps && nextTabActive != _tabActive;
    _tabActive = nextTabActive;

    if (!_initializedDeps) {
      _initializedDeps = true;
      _loadPreview();
      return;
    }

    if (tabChanged) _syncVideo();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Inactive alone is a dialog or the notification shade: still on screen.
    final visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (visible == _appVisible) return;
    setState(() {
      _appVisible = visible;
      _syncVideo();
    });
  }

  /// Holds a player only while this card can be seen. A hidden card lets go
  /// of its decoder, and reopens at the same position when it returns.
  void _syncVideo() {
    if (!_canPlay) {
      _releaseVideo();
    } else if (_videoController == null && !_videoFailed) {
      _scheduleVideoInit(_loadGen);
    }
  }

  @override
  void didUpdateWidget(covariant FilePreviewSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final fileChanged =
        oldWidget.file.id != widget.file.id ||
        oldWidget.file.uri != widget.file.uri ||
        oldWidget.interactive != widget.interactive;
    if (fileChanged) {
      _releaseVideo();
      _resumeAt = Duration.zero;
      _loadPreview();
      return;
    }
    if (oldWidget.isActive != widget.isActive) _syncVideo();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _loadGen++;
    _releaseVideo();
    super.dispose();
  }

  void _releaseVideo() {
    _videoDebounceTimer?.cancel();
    _videoDebounceTimer = null;
    final position = _videoController?.value.position;
    if (position != null) _resumeAt = position;
    _videoController = null;
    VideoPlayerSlot.instance.close(this);
  }

  Future<void> _loadPreview() async {
    final gen = ++_loadGen;
    final file = widget.file;
    final target = PreviewImageCache.targetPreviewSize(
      context,
      interactive: widget.interactive,
    );
    final cachedThumb = FileThumbnail.cachedBytesFor(file);

    // Synchronous fast path for direct local static images: zero spinner,
    // zero MethodChannel byte copy, and ResizeImagePolicy.fit prevents upscaling.
    // A picture warmed by the review's prefetch shows at once too.
    ImageProvider? syncProvider;
    Uint8List? cachedStill;
    if (file.isAccessible &&
        file.previewCapability == PreviewCapability.image) {
      syncProvider =
          PreviewImageCache.directFileProvider(
            file,
            maxWidth: target.width,
            maxHeight: target.height,
          ) ??
          PreviewImageCache.cachedProvider(
            file,
            maxWidth: target.width,
            maxHeight: target.height,
          );
    } else if (file.isAccessible) {
      cachedStill = PreviewImageCache.cachedStillFrame(
        file,
        maxWidth: target.width,
        maxHeight: target.height,
      );
    }

    setState(() {
      _imageProvider = syncProvider;
      _placeholderThumbBytes =
          (file.previewCapability == PreviewCapability.image ||
              file.previewCapability == PreviewCapability.animatedImage)
          ? cachedThumb
          : null;
      _videoPosterBytes = file.previewCapability == PreviewCapability.video
          ? cachedStill ?? cachedThumb
          : null;
      _loading = syncProvider == null && file.isAccessible;
      _decodeFailed = false;
      _videoFailed = false;
      _textContent = '';
      _nextTextOffset = 0;
      _hasMoreText = false;
      _lazyMeta = null;
    });

    if (!file.isAccessible) return;
    if (syncProvider != null) return;

    try {
      switch (file.previewCapability) {
        case PreviewCapability.image:
        case PreviewCapability.animatedImage:
          final provider = await PreviewImageCache.resolvePreviewProvider(
            file,
            widget.gateway,
            maxWidth: target.width,
            maxHeight: target.height,
          );
          if (!mounted || gen != _loadGen) return;
          setState(() {
            _imageProvider = provider;
            _decodeFailed = provider == null;
            _loading = false;
          });
        case PreviewCapability.textExcerpt:
          final page = await widget.gateway.readTextExcerpt(
            file,
            offset: 0,
            maxBytes: 24576,
          );
          if (!mounted || gen != _loadGen) return;
          setState(() {
            _textContent = page.text;
            _nextTextOffset = page.nextOffset;
            _hasMoreText = page.hasMore;
            _loading = false;
          });
        case PreviewCapability.video:
          // Show still frame immediately while deferring VideoPlayerController
          // until this card has settled on screen.
          if (mounted && gen == _loadGen) {
            setState(() => _loading = false);
          }
          unawaited(_loadVideoStillFrame(file, target, gen));
          if (_canPlay) _scheduleVideoInit(gen);
        case PreviewCapability.metadataCard:
          if (mounted && gen == _loadGen) setState(() => _loading = false);
          await _loadMetadataIfNeeded();
      }
    } catch (_) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _decodeFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadVideoStillFrame(
    FileEntry file,
    ({int width, int height}) target,
    int gen,
  ) async {
    try {
      final poster = await PreviewImageCache.resolveVideoStillFrame(
        file,
        widget.gateway,
        maxWidth: target.width,
        maxHeight: target.height,
      );
      if (!mounted || gen != _loadGen) return;
      if (poster != null && poster.isNotEmpty) {
        setState(() => _videoPosterBytes = poster);
      }
    } catch (_) {
      // Best-effort still frame; player or metadata fallback still works.
    }
  }

  void _scheduleVideoInit(int gen) {
    _videoDebounceTimer?.cancel();
    if (widget.videoInitDelay <= Duration.zero) {
      unawaited(_initVideo(gen));
      return;
    }
    _videoDebounceTimer = Timer(widget.videoInitDelay, () {
      if (!mounted || gen != _loadGen || !_canPlay) return;
      unawaited(_initVideo(gen));
    });
  }

  Future<void> _loadMetadataIfNeeded() async {
    final f = widget.file;
    final needsDuration =
        (f.category == FileCategory.audio ||
            f.category == FileCategory.videos) &&
        (f.durationMs == null || f.durationMs! <= 0);
    final needsApkMeta =
        f.category == FileCategory.appPackages &&
        (f.extraMeta == null || f.extraMeta!.isEmpty);
    if (!needsDuration && !needsApkMeta) return;
    final meta = await widget.gateway.loadFileMetadata(f);
    if (!mounted || widget.file.uri != f.uri) return;
    if (meta.durationMs != null ||
        (meta.extraMeta != null && meta.extraMeta!.isNotEmpty)) {
      setState(() => _lazyMeta = meta);
    }
  }

  Future<void> _initVideo(int gen) async {
    final path = widget.file.localPath;
    final local = path != null && File(path).existsSync() ? File(path) : null;
    final uri = widget.file.uri;
    if (local == null && !uri.startsWith('content://')) {
      setState(() => _videoFailed = true);
      return;
    }
    try {
      final player = await VideoPlayerSlot.instance.open(
        owner: this,
        create: () => local != null
            ? VideoPlayerController.file(local)
            : VideoPlayerController.contentUri(Uri.parse(uri)),
        onTaken: () {
          if (mounted) setState(_releaseVideo);
        },
      );
      // Null means the card was left while the video was opening, which is
      // not a failure: it opens again when the card returns.
      if (player == null) return;
      if (_resumeAt > Duration.zero) {
        await player.seekTo(_resumeAt);
        if (!mounted || !VideoPlayerSlot.instance.holds(player)) return;
      }
      setState(() {
        _videoController = player;
        _videoFailed = false;
      });
    } catch (_) {
      if (!mounted || gen != _loadGen || !_canPlay) return;
      setState(() => _videoFailed = true);
    }
  }

  Future<void> _loadMoreText() async {
    if (!_hasMoreText) return;
    final page = await widget.gateway.readTextExcerpt(
      widget.file,
      offset: _nextTextOffset,
      maxBytes: 24576,
    );
    if (!mounted) return;
    setState(() {
      _textContent = '$_textContent${page.text}';
      _nextTextOffset = page.nextOffset;
      _hasMoreText = page.hasMore;
    });
  }

  bool get supportsFullscreen =>
      !_decodeFailed &&
      widget.file.isAccessible &&
      (widget.file.previewCapability == PreviewCapability.image ||
          widget.file.previewCapability == PreviewCapability.animatedImage ||
          widget.file.previewCapability == PreviewCapability.textExcerpt ||
          (widget.file.previewCapability == PreviewCapability.video &&
              _videoController != null));

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);

    if (_loading) {
      if (_placeholderThumbBytes != null &&
          _placeholderThumbBytes!.isNotEmpty) {
        return _buildImageWidget(
          Image.memory(
            _placeholderThumbBytes!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        );
      }
      return Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.inkMuted),
        ),
      );
    }

    if (!widget.file.isAccessible || _decodeFailed) {
      return _MetadataFallbackCard(
        file: widget.file,
        lazyMeta: _lazyMeta,
        reason: !widget.file.isAccessible
            ? "Whittle can't open this file. Choose its folder in "
                  'Settings, or open it in another app.'
            : "Whittle can't show this file. Open it in another app to "
                  'look inside.',
        onOpenWith: widget.onOpenWith,
      );
    }

    switch (widget.file.previewCapability) {
      case PreviewCapability.image:
      case PreviewCapability.animatedImage:
        return _buildImageView();
      case PreviewCapability.video:
        return _buildVideoView(c);
      case PreviewCapability.textExcerpt:
        return _buildTextView(c);
      case PreviewCapability.metadataCard:
        return _MetadataFallbackCard(
          file: widget.file,
          lazyMeta: _lazyMeta,
          onOpenWith: widget.onOpenWith,
        );
    }
  }

  Widget _fullscreenButton() => Positioned(
    right: WSpace.xxs,
    top: WSpace.xxs,
    child: _OverlayButton(
      icon: Symbols.fullscreen_rounded,
      tooltip: 'Full screen',
      onTap: widget.onRequestFullscreen!,
    ),
  );

  Widget _buildImageView() {
    final provider = _imageProvider;
    if (provider == null) {
      return _MetadataFallbackCard(
        file: widget.file,
        reason: "This image couldn't be read.",
        onOpenWith: widget.onOpenWith,
      );
    }
    final placeholder = _placeholderThumbBytes;
    final img = Image(
      image: provider,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        if (placeholder != null && placeholder.isNotEmpty) {
          return Image.memory(
            placeholder,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          );
        }
        return child;
      },
      errorBuilder: (context, error, stack) => _MetadataFallbackCard(
        file: widget.file,
        reason: "This image couldn't be read.",
        onOpenWith: widget.onOpenWith,
      ),
    );
    return _buildImageWidget(img);
  }

  Widget _buildImageWidget(Widget img) {
    if (widget.interactive) {
      return InteractiveViewer(
        minScale: 1.0,
        maxScale: 5.0,
        child: Center(child: img),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: widget.contentPadding,
          child: Center(child: img),
        ),
        if (widget.file.category == FileCategory.animatedImages)
          const Positioned(left: WSpace.sm, top: WSpace.sm, child: _Tag('GIF')),
        if (widget.onRequestFullscreen != null) _fullscreenButton(),
      ],
    );
  }

  Widget _buildVideoView(WColors c) {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      final poster = _videoPosterBytes;
      if (poster != null && poster.isNotEmpty) {
        return Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: widget.contentPadding,
              child: Center(
                child: Image.memory(
                  poster,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
            Center(
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.scrim,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: _videoFailed || !_canPlay
                    ? Icon(
                        Symbols.play_arrow_rounded,
                        fill: 1,
                        size: 28,
                        color: c.onScrim,
                      )
                    : SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onScrim,
                        ),
                      ),
              ),
            ),
            if (widget.file.durationMs != null && widget.file.durationMs! > 0)
              Positioned(
                left: WSpace.sm,
                top: WSpace.sm,
                child: _Tag(formatDurationMs(widget.file.durationMs!)),
              ),
            if (widget.onRequestFullscreen != null && !widget.interactive)
              _fullscreenButton(),
          ],
        );
      }
      if (_videoFailed) {
        return _MetadataFallbackCard(
          file: widget.file,
          lazyMeta: _lazyMeta,
          reason: "This video can't play here.",
          onOpenWith: widget.onOpenWith,
        );
      }
      return Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.inkMuted),
        ),
      );
    }

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: ctrl,
      builder: (context, value, _) {
        final durationMs = value.duration.inMilliseconds.clamp(1, 1 << 30);
        final posMs = value.position.inMilliseconds.clamp(0, durationMs);
        return Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: widget.contentPadding,
              child: Center(
                child: AspectRatio(
                  aspectRatio: value.aspectRatio == 0
                      ? 16 / 9
                      : value.aspectRatio,
                  child: VideoPlayer(ctrl),
                ),
              ),
            ),
            if (widget.onRequestFullscreen != null && !widget.interactive)
              _fullscreenButton(),
            Positioned(
              left: WSpace.sm,
              right: WSpace.sm,
              bottom: widget.contentPadding.bottom + WSpace.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: WSpace.xxs),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: WRadius.mdAll,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: value.isPlaying ? 'Pause' : 'Play',
                      onPressed: () =>
                          value.isPlaying ? ctrl.pause() : ctrl.play(),
                      icon: Icon(
                        value.isPlaying
                            ? Symbols.pause_rounded
                            : Symbols.play_arrow_rounded,
                        fill: 1,
                        color: Colors.white,
                      ),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                        ),
                        child: Slider(
                          value: posMs.toDouble(),
                          max: durationMs.toDouble(),
                          activeColor: Colors.white,
                          inactiveColor: Colors.white30,
                          semanticFormatterCallback: (v) =>
                              formatDurationMs(v.round()),
                          onChanged: (v) =>
                              ctrl.seekTo(Duration(milliseconds: v.round())),
                        ),
                      ),
                    ),
                    Text(
                      formatDurationMs(posMs),
                      style: WType.figures(WType.caption)
                          .copyWith(color: Colors.white),
                    ),
                    const SizedBox(width: WSpace.sm),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextView(WColors c) {
    final isMono =
        widget.file.category == FileCategory.codeAndText ||
        widget.file.extension == 'csv' ||
        widget.file.category == FileCategory.subtitles;

    return Stack(
      children: [
        Container(
          width: double.infinity,
          height: double.infinity,
          color: c.surface,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              WSpace.md,
              WSpace.md,
              WSpace.md,
              56,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.file.safetyWarning.requiresExtraWarning)
                  Padding(
                    padding: const EdgeInsets.only(bottom: WSpace.sm),
                    child: _SafetyBanner(level: widget.file.safetyWarning),
                  ),
                SelectableText(
                  _textContent.isEmpty ? 'This file is empty.' : _textContent,
                  style:
                      (isMono
                              ? WType.figures(WType.caption)
                                    .copyWith(fontSize: 13, height: 1.55)
                              : WType.body)
                          .copyWith(color: c.ink),
                ),
                if (_hasMoreText) ...[
                  const SizedBox(height: WSpace.md),
                  WButton.secondary(
                    label: 'Show more',
                    onPressed: _loadMoreText,
                  ),
                  const SizedBox(height: WSpace.xxs),
                  Text(
                    '${formatBytes(_nextTextOffset)} of '
                    '${formatBytes(widget.file.sizeBytes)} shown',
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onRequestFullscreen != null && !widget.interactive)
          _fullscreenButton(),
      ],
    );
  }
}

/// A minimal containerless icon button that sits in the corner of a preview.
class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final isDark = c.brightness == Brightness.dark;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(
        minWidth: WSize.target,
        minHeight: WSize.target,
      ),
      icon: Icon(
        icon,
        color: c.ink,
        size: 18,
        weight: 500,
        shadows: [
          Shadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.8),
            blurRadius: 4,
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: WSpace.xs, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: WRadius.smAll,
      ),
      child: Text(
        label,
        style: WType.caption.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetadataFallbackCard extends StatelessWidget {
  const _MetadataFallbackCard({
    required this.file,
    this.lazyMeta,
    this.reason,
    this.onOpenWith,
  });

  final FileEntry file;
  final FileMetadata? lazyMeta;
  final String? reason;
  final VoidCallback? onOpenWith;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final durationMs = lazyMeta?.durationMs ?? file.durationMs;
    final extraMeta = lazyMeta?.extraMeta ?? file.extraMeta;
    final facts = [
      file.category.label,
      formatBytes(file.sizeBytes),
      if (durationMs != null && durationMs > 0) formatDurationMs(durationMs),
      formatShortDate(file.modifiedAt),
    ].join(', ');
    final appSummary = [
      if (extraMeta?['appLabel']?.isNotEmpty == true) extraMeta!['appLabel']!,
      if (extraMeta?['versionName']?.isNotEmpty == true)
        'v${extraMeta!['versionName']}',
      if (extraMeta?['packageName']?.isNotEmpty == true)
        extraMeta!['packageName']!,
    ].join(', ');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WFileTypeIcon(entry: file, size: 72),
            const SizedBox(height: WSpace.md),
            Text(
              file.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: WType.title.copyWith(color: c.ink),
            ),
            const SizedBox(height: WSpace.xxs),
            Text(
              facts,
              textAlign: TextAlign.center,
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            if (appSummary.isNotEmpty) ...[
              const SizedBox(height: WSpace.xxs),
              Text(
                appSummary,
                textAlign: TextAlign.center,
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
            ],
            if (file.safetyWarning != SafetyWarningLevel.none) ...[
              const SizedBox(height: WSpace.md),
              _SafetyBanner(level: file.safetyWarning),
            ],
            if (reason != null) ...[
              const SizedBox(height: WSpace.sm),
              Text(
                reason!,
                textAlign: TextAlign.center,
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
            ],
            if (onOpenWith != null &&
                file.category != FileCategory.appPackages) ...[
              const SizedBox(height: WSpace.lg),
              WButton.secondary(
                label: 'Open in another app',
                icon: Symbols.open_in_new_rounded,
                onPressed: onOpenWith,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SafetyBanner extends StatelessWidget {
  const _SafetyBanner({required this.level});

  final SafetyWarningLevel level;

  @override
  Widget build(BuildContext context) {
    final title = level.warningTitle;
    final body = level.warningBody;
    if (title == null || body == null) return const SizedBox.shrink();
    return WBanner(
      message: '$title. $body',
      tone: WBannerTone.warning,
      icon: Symbols.warning_rounded,
    );
  }
}
