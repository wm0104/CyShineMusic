import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/music_api.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_toast.dart';
import '../../core/ui/car_display_layout.dart';
import '../../core/ui/cover_image_source.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_theme.dart';
import '../shell/player_transition.dart';
import 'player_controller.dart';
import 'player_artist_resolver.dart';
import 'widgets/album_cluster.dart';
import 'widgets/immersive_background.dart';
import 'widgets/lyrics_panel.dart';
import 'widgets/player_action_pill.dart';
import 'widgets/player_layout.dart';
import 'widgets/player_palette.dart';
import 'widgets/spinning_cover_art.dart';
import 'widgets/top_chrome_row.dart';
import 'widgets/transport_bar.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({
    super.key,
    required this.returnLocation,
    required this.progress,
    required this.active,
    required this.onDismissRequested,
  });

  final String returnLocation;

  /// Shell-owned reveal progress: 0 is the capsule, 1 is the full player.
  /// Background and controls follow separate phases of this same progress.
  final Animation<double> progress;

  /// True only while `/player` is the active route. The page stays mounted
  /// below that (during a pull, or parked at progress 0), so anything with
  /// side effects outside the page — error toasts, hit testing — must be
  /// gated on this.
  final bool active;

  /// Asks the shell to slide the page away and navigate to [target], or to
  /// the remembered return location when omitted.
  final void Function([String? target]) onDismissRequested;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage>
    with TickerProviderStateMixin {
  bool _openingArtist = false;
  bool _fullscreenCover = false;
  bool _coverPageVisible = true;

  /// One-step chrome tone switch, used when the cover already hides most of
  /// the page. Animating all of ThemeData every frame dropped too many frames.
  bool _coverChromeDark = false;

  /// True only while the cover grows or shrinks between the two sizes.
  bool _coverTransitioning = false;
  Rect? _coverStartRect;
  final GlobalKey _coverKey = GlobalKey();
  final ValueNotifier<double> _pageOffset = ValueNotifier<double>(0);
  late final AnimationController _coverController;
  late final Animation<double> _coverProgress;

  @override
  void initState() {
    super.initState();
    _coverController = AnimationController(
      vsync: this,
      duration: AppMotion.long,
    );
    _coverProgress = CurvedAnimation(
      parent: _coverController,
      curve: Curves.fastOutSlowIn,
      reverseCurve: Curves.fastOutSlowIn,
    );
    _coverController.addStatusListener(_handleCoverAnimationStatus);
    _coverController.addListener(_syncCoverChromeTone);
  }

  @override
  void dispose() {
    _coverController.dispose();
    _pageOffset.dispose();
    super.dispose();
  }

  void _syncCoverChromeTone() {
    if (!_coverTransitioning || !mounted) return;
    final t = _coverProgress.value;
    final dark = _fullscreenCover ? t >= 0.25 : t > 0.15;
    if (dark != _coverChromeDark) {
      setState(() => _coverChromeDark = dark);
    }
  }

  void _handleCoverAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _coverTransitioning = false;
      _coverStartRect = null;
      _coverChromeDark = _fullscreenCover;
    });
  }

  /// Global rect of the inline artwork; it keeps its layout box even while the
  /// image is hidden, so the collapse animation has a target.
  Rect? _inlineCoverRect() {
    final box = _coverKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final pageBox = context.findRenderObject() as RenderBox?;
    final origin = pageBox?.localToGlobal(Offset.zero) ?? Offset.zero;
    return (box.localToGlobal(Offset.zero) - origin) & box.size;
  }

  void _toggleCoverMode() {
    if (_coverTransitioning) return;
    final target = !_fullscreenCover;
    final rect = _inlineCoverRect();
    if (MediaQuery.disableAnimationsOf(context) || rect == null) {
      setState(() {
        _fullscreenCover = target;
        _coverChromeDark = target;
      });
      return;
    }
    setState(() {
      _coverStartRect = rect;
      _coverTransitioning = true;
      _fullscreenCover = target;
      _coverChromeDark = !target;
    });
    if (target) {
      _coverController.forward(from: 0);
    } else {
      _coverController.reverse(from: 1);
    }
  }

  Future<void> _openArtist() async {
    if (_openingArtist || !widget.active) return;
    final track = ref.read(playerControllerProvider).track;
    if (track == null || !hasPlayerArtistName(track.artist)) {
      showAppToast(context, '这首歌曲没有可用的歌手信息', type: AppToastType.warning);
      return;
    }
    setState(() => _openingArtist = true);
    try {
      final request = PlayerArtistRequest(trackId: track.id, title: track.title,
        artist: track.artist,
        music: ref.read(playerControllerProvider.notifier).currentMusic);
      final result = await resolvePlayerArtists(request, api: ref.read(musicApiProvider));
      if (!mounted || !widget.active || ref.read(playerControllerProvider).track?.id != request.trackId) return;
      ref.read(playerArtistSelectionProvider.notifier).state = PlayerArtistSelection(
        request, result);
      final single = result.singleArtist;
      final destination = single == null ? '/player/track-artists'
          : '/player/artists/${single.source.code}/${Uri.encodeComponent(single.id)}';
      widget.onDismissRequested(destination);
    } catch (_) {
      if (mounted && widget.active) {
        showAppToast(context, '暂时无法读取歌手信息，请稍后再试', type: AppToastType.warning);
      }
    } finally {
      if (mounted) setState(() => _openingArtist = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Watch only what decides the page skeleton. `position` ticks every few
    // frames while playing; keeping it out of this watch stops the cover,
    // title and background from rebuilding on every tick.
    final showEmpty = ref.watch(
      playerControllerProvider.select((s) => s.track == null && !s.loading),
    );

    final size = MediaQuery.sizeOf(context);
    final wide =
        CarDisplayLayout.wideOf(context) ||
        ref.watch(settingsProvider.select((s) => s.carPadModeEnabled));
    final canUseFullscreen =
        !showEmpty && !wide && size.width < 600 && size.height >= size.width;
    final coverModeActive = canUseFullscreen && _fullscreenCover;
    final phoneLandscape =
        size.width > size.height && size.shortestSide < 600;
    final immersiveChrome =
        !showEmpty && !wide && (phoneLandscape || _coverChromeDark);
    final canSwitchCover = canUseFullscreen && _coverPageVisible;
    final hideInlineCover = coverModeActive || _coverTransitioning;
    final coverTrack = ref.watch(
      playerControllerProvider.select((s) => s.track),
    );
    final squareCover = ref.watch(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
    );
    final theme = Theme.of(context);

    ref.listen<PlayerState>(playerControllerProvider, (prev, next) {
      if (next.track == null && !next.loading && !_coverPageVisible) {
        setState(() => _coverPageVisible = true);
      }
      // The page outlives the route, so without this guard a playback error
      // would raise a snack bar over whatever page the user is actually on.
      if (!widget.active) return;
      final error = next.error;
      if (error != null && error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error), duration: const Duration(seconds: 3)),
        );
      }
    });

    // Back handling and pop scoping live in AppShell: this subtree is a
    // sibling of the route content rather than the route itself, so a
    // PopScope here would register against the shell's own ModalRoute.
    final player = IgnorePointer(
      ignoring: !widget.active,
      child: Scaffold(
        key: PlayerTransitionScope.maybeOf(context)?.pageKey,
        backgroundColor: Colors.transparent,
        // The layer is pinned to the full screen height; letting the
        // keyboard resize it would re-run the backdrop's blur pipeline.
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              key: const ValueKey('player-backdrop'),
              child: FadeTransition(
                opacity: widget.progress.drive(const PlayerPhase(0, 0.12)),
                child: RepaintBoundary(
                  child: ImmersiveBackground(
                    revealProgress: widget.progress,
                    paused: _coverTransitioning,
                  ),
                ),
              ),
            ),
            if (coverModeActive && !_coverTransitioning)
              ValueListenableBuilder<double>(
                valueListenable: _pageOffset,
                builder: (context, page, child) {
                  final visible = page.clamp(0.0, 1.0);
                  if (visible >= 0.999) {
                    return const AnnotatedRegion<SystemUiOverlayStyle>(
                      value: SystemUiOverlayStyle.light,
                      child: SizedBox.shrink(),
                    );
                  }
                  return Positioned.fill(
                    child: Transform.translate(
                      offset: Offset(-size.width * visible, 0),
                      child: child,
                    ),
                  );
                },
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemUiOverlayStyle.light.copyWith(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: Colors.transparent,
                  ),
                  child: FadeTransition(
                    opacity: widget.progress.drive(const PlayerPhase(0, 0.12)),
                    child: const IgnorePointer(child: FullscreenCover()),
                  ),
                ),
              ),
            if (_coverTransitioning && _coverStartRect != null)
              Positioned.fill(
                key: const ValueKey('player-cover-transition'),
                child: AnimatedBuilder(
                  animation: _coverProgress,
                  child: PlayerArtworkImage(
                    url: CoverImageSource.normalizeUrl(
                      coverTrack?.coverUrl,
                      size: 1200,
                    ),
                    bytes: coverTrack?.coverBytes,
                    placeholder: const SizedBox.expand(),
                  ),
                  builder: (context, coverImage) {
                    final t = _coverProgress.value;
                    // Ramp the backdrop dark within the first third of the
                    // move; otherwise the old light page shows as a white
                    // border around the growing cover. Collapse keeps the
                    // dark backdrop until the cover is small again.
                    final dimProgress = _fullscreenCover
                        ? (t / 0.35).clamp(0.0, 1.0)
                        : ((t - 0.10) / 0.35).clamp(0.0, 1.0);
                    final dim =
                        0.54 * Curves.easeOutCubic.transform(dimProgress);
                    final target = Rect.fromLTWH(
                      0,
                      0,
                      size.width,
                      size.height * 0.70,
                    );
                    final rect = Rect.lerp(_coverStartRect!, target, t)!;
                    final radius =
                        ((squareCover
                                    ? _coverStartRect!.width * 0.06
                                    : _coverStartRect!.width / 2) *
                                (1 - t))
                            .clamp(0.0, double.infinity)
                            .toDouble();
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (dim > 0)
                          ColoredBox(
                            color: Colors.black.withValues(alpha: dim),
                          ),
                        Positioned.fromRect(
                          rect: rect,
                          child: RepaintBoundary(
                            child: IgnorePointer(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(radius),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ShaderMask(
                                      blendMode: BlendMode.dstIn,
                                      shaderCallback: (bounds) =>
                                          LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: const [
                                              Colors.black,
                                              Colors.black,
                                              Colors.transparent,
                                            ],
                                            stops: [0, 1 - 0.14 * t, 1],
                                          ).createShader(bounds),
                                      child: coverImage!,
                                    ),
                                    Opacity(
                                      opacity: t,
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              Color(0xA6000000),
                                              Colors.transparent,
                                            ],
                                            stops: [0.1, 0.32],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            FadeTransition(
              opacity: widget.progress.drive(const PlayerPhase(0.33, 0.86)),
              child: SafeArea(
                key: const ValueKey('player-chrome'),
                child: Column(
                  children: [
                    TopChromeRow(
                      coverModeAction: canSwitchCover
                          ? _CoverModeAction(
                              fullscreen: coverModeActive,
                              onTap: _toggleCoverMode,
                            )
                          : null,
                      onOpenArtist: () => unawaited(_openArtist()),
                      openingArtist: _openingArtist,
                    ),
                    Expanded(
                      child: showEmpty
                          ? const _EmptyPlayer()
                          : _NowPlayingBody(
                              hideInlineCover: hideInlineCover,
                              lyricShadow:
                                  coverModeActive || _coverTransitioning,
                              lyricsEdgeFade: !_coverTransitioning,
                              coverKey: _coverKey,
                              pageOffset: _pageOffset,
                              onCoverPageChanged: (visible) {
                                if (_coverPageVisible != visible) {
                                  setState(() => _coverPageVisible = visible);
                                }
                              },
                              onOpenArtist: () => unawaited(_openArtist()),
                              openingArtist: _openingArtist,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final coverTheme = immersiveChrome && theme.brightness == Brightness.light
        ? AppTheme.dark(
            theme.colorScheme.primary,
          ).copyWith(platform: theme.platform)
        : theme;
    return Theme(data: coverTheme, child: player);
  }
}

class _CoverModeAction extends StatelessWidget {
  const _CoverModeAction({required this.fullscreen, required this.onTap});

  final bool fullscreen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = playerInk(context);
    return PlayerActionPill(
      key: const ValueKey('player-cover-mode'),
      tooltip: fullscreen ? '切换到半屏封面' : '切换到全屏封面',
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.crop_square_rounded,
            color: ink.withValues(alpha: 0.76),
            size: 16,
          ),
          const SizedBox(width: 6),
          Text(
            fullscreen ? '半屏' : '全屏',
            style: TextStyle(
              color: ink.withValues(alpha: 0.78),
              fontSize: 12,
              fontWeight: FontWeight.w500,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _NowPlayingBody extends ConsumerStatefulWidget {
  const _NowPlayingBody({
    required this.hideInlineCover,
    required this.lyricShadow,
    required this.lyricsEdgeFade,
    required this.coverKey,
    required this.pageOffset,
    required this.onCoverPageChanged,
    required this.onOpenArtist,
    required this.openingArtist,
  });

  final bool hideInlineCover;
  final bool lyricShadow;
  final bool lyricsEdgeFade;
  final Key coverKey;
  final ValueNotifier<double> pageOffset;
  final ValueChanged<bool> onCoverPageChanged;
  final VoidCallback onOpenArtist;
  final bool openingArtist;

  @override
  ConsumerState<_NowPlayingBody> createState() => _NowPlayingBodyState();
}

class _NowPlayingBodyState extends ConsumerState<_NowPlayingBody> {
  late final PageController _pageController;
  int? _compactPagerPointer;
  Offset _compactPagerPointerDelta = Offset.zero;
  bool _compactPagerHorizontalDrag = false;
  bool _compactPagerScrolling = false;

  bool get _compactPagerMoving =>
      _compactPagerHorizontalDrag || _compactPagerScrolling;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _pageController.addListener(_syncPageOffset);
  }

  void _syncPageOffset() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page;
    if (page != null) widget.pageOffset.value = page;
  }

  @override
  void dispose() {
    _pageController.removeListener(_syncPageOffset);
    _pageController.dispose();
    super.dispose();
  }

  void _openLyricsPage() {
    if (!_pageController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(1);
      return;
    }
    _pageController.animateToPage(
      1,
      duration: AppMotion.long,
      curve: AppMotion.emphasized,
    );
  }

  bool _handleCompactPagerScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails == null) {
      _setCompactPagerScrolling(true);
    } else if (notification is ScrollEndNotification) {
      _setCompactPagerScrolling(false);
    }
    return false;
  }

  void _handleCompactPagerPointerDown(PointerDownEvent event) {
    if (_compactPagerPointer != null) return;
    _compactPagerPointer = event.pointer;
    _compactPagerPointerDelta = Offset.zero;
  }

  void _handleCompactPagerPointerMove(PointerMoveEvent event) {
    if (_compactPagerPointer != event.pointer || _compactPagerHorizontalDrag) {
      return;
    }
    _compactPagerPointerDelta += event.delta;
    if (_compactPagerPointerDelta.dx.abs() >= 4 &&
        _compactPagerPointerDelta.dx.abs() >
            _compactPagerPointerDelta.dy.abs()) {
      _setCompactPagerHorizontalDrag(true);
    }
  }

  void _handleCompactPagerPointerEnd(PointerEvent event) {
    if (_compactPagerPointer != event.pointer) return;
    _compactPagerPointer = null;
    _compactPagerPointerDelta = Offset.zero;
    if (_compactPagerHorizontalDrag && _pageController.hasClients) {
      final page = _pageController.page;
      _compactPagerScrolling =
          page != null && (page - page.roundToDouble()).abs() > 0.001;
    }
    _setCompactPagerHorizontalDrag(false);
  }

  void _setCompactPagerHorizontalDrag(bool value) {
    if (_compactPagerHorizontalDrag == value) return;
    final wasMoving = _compactPagerMoving;
    _compactPagerHorizontalDrag = value;
    if (wasMoving != _compactPagerMoving) setState(() {});
  }

  void _setCompactPagerScrolling(bool value) {
    if (_compactPagerScrolling == value) return;
    final wasMoving = _compactPagerMoving;
    _compactPagerScrolling = value;
    if (wasMoving != _compactPagerMoving) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final carPadModeEnabled =
        ref.watch(
          settingsProvider.select((settings) => settings.carPadModeEnabled),
        ) ||
        CarDisplayLayout.wideOf(context);
    if (carPadModeEnabled) {
      return Padding(
        key: const ValueKey('player-wide-layout'),
        padding: const EdgeInsets.fromLTRB(
          playerWideOuterInset,
          8,
          playerWideOuterInset,
          18,
        ),
        child: Row(
          children: [
            Expanded(
              flex: 10,
              child: Column(
                children: [
                  const Expanded(
                    child: KeyedSubtree(
                      key: ValueKey('player-wide-album'),
                      child: AlbumPage(wide: true),
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: playerWideTransportMaxWidth,
                    ),
                    child: const TransportBar(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: playerWideColumnGap),
            const Expanded(
              flex: 11,
              child: KeyedSubtree(
                key: ValueKey('player-wide-lyrics'),
                child: LyricsPanel(),
              ),
            ),
          ],
        ),
      );
    }

    final size = MediaQuery.sizeOf(context);
    final phoneLandscape = size.width > size.height && size.shortestSide < 600;

    // Keep the lyrics' horizontal inset inside each row so their blur halos
    // have room before reaching the pager clips. Text starts at the same
    // position as the progress track, including the slider's own inset.
    return Padding(
      padding: EdgeInsets.fromLTRB(
        playerCompactOuterInset,
        4,
        playerCompactOuterInset,
        phoneLandscape ? 6 : 14,
      ),
      child: Column(
        children: [
          Expanded(
            child: NotificationListener<OverscrollIndicatorNotification>(
              key: const ValueKey('player-compact-pager-edge-guard'),
              onNotification: (notification) {
                if (notification.depth == 0) {
                  notification.disallowIndicator();
                }
                return false;
              },
              child: Listener(
                key: const ValueKey('player-compact-pager-pointer-guard'),
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handleCompactPagerPointerDown,
                onPointerMove: _handleCompactPagerPointerMove,
                onPointerUp: _handleCompactPagerPointerEnd,
                onPointerCancel: _handleCompactPagerPointerEnd,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleCompactPagerScroll,
                  child: PageView(
                    key: const ValueKey('player-compact-pager'),
                    controller: _pageController,
                    onPageChanged: (page) => widget.onCoverPageChanged(page == 0),
                    clipBehavior: Clip.hardEdge,
                    children: [
                      ClipRect(
                        key: const ValueKey('player-compact-album-clip'),
                        clipBehavior: Clip.hardEdge,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: playerContentInset,
                            right: phoneLandscape ? 0 : playerContentInset,
                          ),
                          child: AlbumPage(
                            phoneLandscape: phoneLandscape,
                            hideCover: widget.hideInlineCover,
                            lyricShadow: widget.lyricShadow,
                            lyricsEdgeFade: widget.lyricsEdgeFade,
                            coverKey: widget.coverKey,
                            onOpenLyrics: _openLyricsPage,
                            onOpenArtist: widget.onOpenArtist,
                            openingArtist: widget.openingArtist,
                          ),
                        ),
                      ),
                      ClipRect(
                        key: const ValueKey('player-compact-lyrics-clip'),
                        clipBehavior: Clip.hardEdge,
                        child: LyricsPanel(
                          edgeFadeEnabled: !_compactPagerMoving,
                          horizontalPadding:
                              playerContentInset + playerProgressTrackInset,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: playerContentInset),
            child: TransportBar(compactControls: phoneLandscape),
          ),
        ],
      ),
    );
  }
}

class _EmptyPlayer extends StatelessWidget {
  const _EmptyPlayer();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_note_rounded,
              size: 56,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 14),
            Text(
              '没有正在播放的歌曲哦',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
