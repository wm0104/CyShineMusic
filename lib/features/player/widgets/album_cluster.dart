import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';
import '../../shell/player_pull_scope.dart';
import '../../shell/player_transition.dart';
import '../lyrics_translation_provider.dart';
import '../player_album_navigation.dart';
import '../player_controller.dart';
import '../player_track_search.dart';
import 'karaoke_lyrics_view.dart';
import 'player_palette.dart';
import 'player_cover_actions_sheet.dart';
import 'spinning_cover_art.dart';
import 'track_change_switcher.dart';

const int _legacyLyricRows = 3;
const int _maxPortraitLyricRows = 5;
const double _portraitLyricInset = 12;
const double _portraitLyricLinePadding = 7;
const double _portraitLyricGap = 10;
const double _portraitTrackInfoSpace = 106;
/// The portrait pane sits in a narrower column than the lyrics page, so it
/// renders the same view at a slightly smaller type size.
const double _portraitLyricScale = 0.8;

class AlbumPage extends ConsumerWidget {
  const AlbumPage({
    super.key,
    this.wide = false,
    this.phoneLandscape = false,
    this.hideCover = false,
    this.lyricShadow = false,
    this.lyricsEdgeFade = true,
    this.coverKey,
    this.onOpenLyrics,
    this.onOpenArtist,
    this.openingArtist = false,
  });

  final bool wide;
  final bool phoneLandscape;

  /// True while the full-screen layer owns the artwork, including the
  /// expand/collapse transition, so the inline copy never doubles it.
  final bool hideCover;

  /// Only the full-screen cover page turns this on.
  final bool lyricShadow;

  /// Kept on at rest; the expand/collapse transition skips the full-panel
  /// shader so the lyrics do not force an extra offscreen pass every frame.
  final bool lyricsEdgeFade;

  /// Measures the inline artwork for the expand/collapse animation.
  final Key? coverKey;
  final VoidCallback? onOpenLyrics;
  final VoidCallback? onOpenArtist;
  final bool openingArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.watch(
      playerControllerProvider.select(
        (state) => (
          track: state.track,
          lyrics: state.lyrics,
          lyricsReady: !state.lyricLoading && state.lyrics.hasLineTiming,
        ),
      ),
    );
    final miniLyricsEnabled = ref.watch(
      settingsProvider.select((settings) => settings.showMiniLyrics),
    );
    final square = ref.watch(
      settingsProvider.select((settings) => settings.squareAlbumCoverEnabled),
    );
    final lyricFontSize = ref.watch(
      settingsProvider.select((settings) => settings.lyricFontSize),
    );
    final showTranslation = ref.watch(lyricsTranslationProvider);
    final track = player.track;
    final lyrics = player.lyrics;
    final hasExtraLyrics = lyrics.lines.any((line) {
      final translation = line.translation?.trim();
      final roman = line.roman?.trim();
      return (translation != null && translation.isNotEmpty) ||
          (roman != null && roman.isNotEmpty);
    });
    final showLyrics =
        !wide && onOpenLyrics != null && miniLyricsEnabled && player.lyricsReady;
    final compactChrome = MediaQuery.sizeOf(context).width < 600;
    final portraitLyricRowHeight =
        lyricFontSize * _portraitLyricScale * 1.2 +
        2 * _portraitLyricLinePadding + 2;

    final metadataKey = track == null
        ? 'album-metadata:loading'
        : 'album-metadata:${track.id}:${track.album}';
    // Move the landscape text up inside its existing tap target.
    final captionPadding = phoneLandscape
        ? const EdgeInsets.only(top: 8, bottom: 14)
        : EdgeInsets.only(top: wide ? 18 : 22);
    final metadata = TrackChangeSwitcher(
      transitionKey: metadataKey,
      incomingOffset: const Offset(0.12, 0),
      child: track == null
          ? SizedBox(height: captionPadding.vertical + 24)
          : _AlbumMetadata(track: track, padding: captionPadding),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        Widget artwork(double size) => _AlbumArtwork(
          track: track,
          size: size,
          wide: wide,
          showShadow: !phoneLandscape,
          showImage: !hideCover,
          coverKey: coverKey,
        );

        if (phoneLandscape) {
          // Size the square in the space left after the caption is laid out,
          // including text scaling and the phone's landscape safe insets.
          final coverWidth = math.min(
            constraints.maxHeight,
            constraints.maxWidth * 0.62,
          );
          return Stack(
            children: [
              Positioned(
                right: 0,
                width: coverWidth,
                top: 0,
                bottom: 0,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: LayoutBuilder(
                            builder: (_, bounds) => artwork(bounds.maxWidth),
                          ),
                        ),
                      ),
                      metadata,
                    ],
                  ),
                ),
              ),
              if (showLyrics)
                Positioned(
                  key: const ValueKey('player-cover-lyrics'),
                  left: 0,
                  right: coverWidth + 16,
                  top: 0,
                  bottom: 0,
                  child: KaraokeLyricsView(
                    key: const ValueKey('player-cover-lyrics-view'),
                    lyrics: lyrics,
                    showTranslation: hasExtraLyrics && showTranslation,
                    horizontalPadding: 0,
                  ),
                ),
            ],
          );
        }

        final coverScale = square ? 1.12 : 1.0;
        final maxCoverSize = (wide ? 400.0 : 360.0) * coverScale;
        final coverSize = math.min(
          maxCoverSize,
          math.min(
                constraints.maxWidth * (wide ? 0.88 : 0.86),
                constraints.maxHeight * (wide ? 0.68 : 0.62),
              ) *
              coverScale,
        );
        final resolvedCoverSize = coverSize
            .clamp(160.0, maxCoverSize)
            .toDouble();
        final portrait = !wide && compactChrome;
        final verticalPadding = wide ? 8.0 : 4.0;
        final availableHeight = math.max(
          0.0,
          constraints.maxHeight - 2 * verticalPadding,
        );
        final minPortraitCoverSize = math.min(
          resolvedCoverSize,
          constraints.maxWidth * 0.70,
        );
        final lyricRoom =
            availableHeight - _portraitTrackInfoSpace - minPortraitCoverSize -
            _portraitLyricGap - _portraitLyricInset;
        final lyricRows = portrait
            ? (lyricRoom / portraitLyricRowHeight).floor().clamp(
                1,
                _maxPortraitLyricRows,
              )
            : _legacyLyricRows;
        final lyricHeight =
            portraitLyricRowHeight * lyricRows + _portraitLyricInset;
        final reserveLyrics =
            portrait && miniLyricsEnabled && onOpenLyrics != null;
        final artworkSize = reserveLyrics
            ? (availableHeight - _portraitTrackInfoSpace -
                    _portraitLyricGap - lyricHeight)
                .clamp(minPortraitCoverSize, resolvedCoverSize)
                .toDouble()
            : resolvedCoverSize;

        final artworkAndLyrics = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            artwork(artworkSize),
            if (showLyrics) ...[
              const SizedBox(height: _portraitLyricGap),
              SizedBox(
                key: const ValueKey('player-cover-lyrics'),
                width: resolvedCoverSize,
                height: lyricHeight,
                child: ClipRect(
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: const TextScaler.linear(_portraitLyricScale),
                    ),
                    child: KaraokeLyricsView(
                      key: const ValueKey('player-cover-lyrics-view'),
                      lyrics: lyrics,
                      showTranslation: false,
                      horizontalPadding: 0,
                      lineVerticalPadding: portrait ? _portraitLyricLinePadding : 11,
                      lyricShadow: lyricShadow,
                      edgeFadeEnabled: lyricsEdgeFade,
                      cacheLines: true,
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
        final trackInfo = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (portrait)
              _PortraitTrackInfo(
                track: track,
                width: resolvedCoverSize,
                onOpenArtist: onOpenArtist,
                openingArtist: openingArtist,
              ),
            SizedBox(
              width: resolvedCoverSize,
              child: TrackChangeSwitcher(
                transitionKey: metadataKey,
                alignment: portrait ? Alignment.centerLeft : Alignment.center,
                incomingOffset: const Offset(0.12, 0),
                child: track == null
                    ? const SizedBox(height: 30)
                    : _AlbumMetadata(
                        track: track,
                        padding: const EdgeInsets.only(top: 6),
                        leftAligned: true,
                      ),
              ),
            ),
          ],
        );
        if (portrait) {
          return Padding(
            padding: EdgeInsets.symmetric(vertical: verticalPadding),
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: artworkAndLyrics,
                  ),
                ),
                trackInfo,
              ],
            ),
          );
        }
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.symmetric(vertical: verticalPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [artworkAndLyrics, trackInfo],
          ),
        );
      },
    );
  }
}

class _PortraitTrackInfo extends StatelessWidget {
  const _PortraitTrackInfo({
    required this.track,
    required this.width,
    this.onOpenArtist,
    this.openingArtist = false,
  });

  final PlayerTrack? track;
  final double width;
  final VoidCallback? onOpenArtist;
  final bool openingArtist;

  @override
  Widget build(BuildContext context) {
    final title = track?.title.trim() ?? '';
    final artist = track?.artist.trim() ?? '';
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                key: const ValueKey('player-open-track-search'),
                borderRadius: BorderRadius.circular(4),
                onTap: title.isEmpty
                    ? null
                    : () => openPlayerTrackSearch(context, title),
                child: SizedBox(
                  height: 24,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title.isEmpty ? '未知歌曲' : title,
                      key: const ValueKey('player-header-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: playerInk(context),
                        fontSize: 18,
                        fontWeight: FontWeight.w500,
                        height: 1.05,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Material(
              color: Colors.transparent,
              child: InkWell(
                key: const ValueKey('player-open-artist'),
                borderRadius: BorderRadius.circular(4),
                onTap: openingArtist ? null : onOpenArtist,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 28),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      artist.isEmpty ? '未知歌手' : artist,
                      key: const ValueKey('player-header-artist'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: playerMuted(context).withValues(alpha: 0.78),
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        height: 1.05,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlbumArtwork extends ConsumerWidget {
  const _AlbumArtwork({
    required this.track,
    required this.size,
    required this.wide,
    required this.showShadow,
    required this.showImage,
    this.coverKey,
  });

  final PlayerTrack? track;
  final double size;
  final bool wide;
  final bool showShadow;
  final bool showImage;
  final Key? coverKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = this.track;
    final artworkKey = track == null
        ? 'album-artwork:loading'
        : 'album-artwork:${track.id}:${track.coverUrl ?? ''}:'
              '${identityHashCode(track.coverBytes)}';
    return SizedBox.square(
      key: coverKey,
      dimension: size,
      // The tap recognizer coexists with the parent's vertical
      // pull recognizer, so dragging still dismisses the page.
      child: PlayerPullHandle(
        child: Semantics(
          button: track != null,
          label: '打开当前歌曲菜单',
          child: GestureDetector(
            key: const ValueKey('player-cover-menu-button'),
            behavior: HitTestBehavior.opaque,
            onTap: track == null
                ? null
                : () => unawaited(
                    showPlayerCoverActionsSheet(
                      context,
                      ref,
                      track: track,
                      wide: wide,
                    ),
                  ),
            child: PlayerCoverAnchor(
              expanded: true,
              child: !showImage
                  ? const SizedBox.expand()
                  : TrackChangeSwitcher(
                    transitionKey: artworkKey,
                    incomingOffset: Offset.zero,
                    scaleBegin: 0.88,
                    expand: true,
                    child: track == null
                        ? _LoadingAlbumArtwork(size: size)
                        : SpinningCoverArt(
                            track: track,
                            size: size,
                            placeholder: ColoredBox(
                              color: Colors.white.withValues(alpha: 0.34),
                              child: Center(
                                child: Icon(
                                  Icons.album_rounded,
                                  size: 56,
                                  color: playerMuted(context),
                                ),
                              ),
                            ),
                            boxShadow: showShadow
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.16),
                                      blurRadius: 28,
                                      offset: const Offset(0, 18),
                                    ),
                                  ]
                                : null,
                          ),
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingAlbumArtwork extends ConsumerWidget {
  const _LoadingAlbumArtwork({required this.size});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final square = ref.watch(
      settingsProvider.select((settings) => settings.squareAlbumCoverEnabled),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.22),
        shape: square ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: square
            ? BorderRadius.circular(size * kSquareCoverRadiusFactor)
            : null,
      ),
      alignment: Alignment.center,
      child: CircularProgressIndicator(
        color: playerInk(context),
        strokeWidth: 3,
      ),
    );
  }
}

class _AlbumMetadata extends ConsumerWidget {
  const _AlbumMetadata({
    required this.track,
    required this.padding,
    this.leftAligned = false,
  });

  final PlayerTrack track;
  final EdgeInsets padding;
  final bool leftAligned;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = track.album.trim().isEmpty ? '未知专辑' : track.album.trim();
    final album = resolvePlayerAlbum(
      track,
      ref.read(playerControllerProvider.notifier).currentMusic,
    );
    final label = Padding(
      padding: padding,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: leftAligned ? TextAlign.start : TextAlign.center,
        style: TextStyle(
          color: playerMuted(context).withValues(alpha: 0.78),
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.15,
        ),
      ),
    );
    if (album == null) return label;
    return Semantics(
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('player-open-album'),
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (identical(ref.read(playerControllerProvider).track, track)) {
              openPlayerAlbum(context, album);
            }
          },
          child: label,
        ),
      ),
    );
  }
}
