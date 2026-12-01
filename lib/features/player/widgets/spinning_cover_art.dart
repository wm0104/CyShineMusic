import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../theme/app_motion.dart';
import '../../shell/player_transition.dart';
import '../player_controller.dart';

const kSquareCoverRadiusFactor = 0.06;

/// Album artwork that spins during playback unless square covers are enabled.
///
/// Extracted from the player's album page so the shell's mini player bar can
/// reuse the same rotation and image pipeline. [placeholder] is supplied by
/// the caller because the player page styles it with its immersive palette
/// while the toolbar uses the ambient color scheme.
class SpinningCoverArt extends ConsumerStatefulWidget {
  const SpinningCoverArt({
    super.key,
    required this.track,
    required this.size,
    required this.placeholder,
    this.boxShadow,
  });

  final PlayerTrack track;
  final double size;
  final Widget placeholder;
  final List<BoxShadow>? boxShadow;

  @override
  ConsumerState<SpinningCoverArt> createState() => _SpinningCoverArtState();
}

class _SpinningCoverArtState extends ConsumerState<SpinningCoverArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotationController;
  bool _sharedRotation = false;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    _syncRotation();
    ref.listenManual(
      playerControllerProvider.select((s) => s.playing),
      (_, _) => _syncRotation(),
    );
    ref.listenManual(
      settingsProvider.select((s) => s.squareAlbumCoverEnabled),
      (_, _) => _syncRotation(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sharedRotation = PlayerTransitionScope.maybeOf(context) != null;
    _syncRotation();
  }

  void _syncRotation() {
    final rotate =
        !_sharedRotation &&
        !ref.read(settingsProvider).squareAlbumCoverEnabled &&
        ref.read(playerControllerProvider).playing;
    if (rotate) {
      if (!_rotationController.isAnimating) _rotationController.repeat();
    } else {
      _rotationController.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final square = ref.watch(
      settingsProvider.select((settings) => settings.squareAlbumCoverEnabled),
    );
    final normalized = CoverImageSource.normalizeUrl(
      widget.track.coverUrl,
      size: 1200,
    );
    return RepaintBoundary(
      child: RotationTransition(
        turns: square
            ? const AlwaysStoppedAnimation<double>(0)
            : PlayerTransitionScope.maybeOf(context)?.rotation ??
                  _rotationController,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: square ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: square
                ? BorderRadius.circular(widget.size * kSquareCoverRadiusFactor)
                : null,
            boxShadow: widget.boxShadow,
          ),
          clipBehavior: Clip.antiAlias,
          child: PlayerArtworkImage(
            url: normalized,
            bytes: widget.track.coverBytes,
            placeholder: widget.placeholder,
          ),
        ),
      ),
    );
  }
}

class PlayerArtworkImage extends StatelessWidget {
  const PlayerArtworkImage({
    super.key,
    required this.url,
    required this.bytes,
    required this.placeholder,
    this.animate = true,
  });

  final String? url;
  final Uint8List? bytes;
  final Widget placeholder;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    // Decode at the size the cover is actually painted (screen width times the
    // device pixel ratio) so the artwork is not upscaled from a small decode.
    final decodeSize =
        (MediaQuery.sizeOf(
                  context,
                ).width *
                MediaQuery.devicePixelRatioOf(context))
            .clamp(600.0, 1600.0)
            .round();
    if (bytes != null && bytes!.isNotEmpty) {
      return Image.memory(
        bytes!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: decodeSize,
        cacheHeight: decodeSize,
      );
    }
    if (url == null || url!.isEmpty) return placeholder;
    return CachedNetworkImage(
      imageUrl: url!,
      httpHeaders: CoverImageSource.headersFor(url),
      fit: BoxFit.cover,
      fadeInDuration: animate ? AppMotion.long : Duration.zero,
      fadeOutDuration: animate ? AppMotion.medium : Duration.zero,
      memCacheWidth: decodeSize,
      memCacheHeight: decodeSize,
      placeholder: (_, _) => placeholder,
      errorWidget: (_, _, _) => placeholder,
    );
  }
}
