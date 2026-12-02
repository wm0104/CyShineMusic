import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/settings_store.dart';
import '../../../core/ui/cover_image_source.dart';
import '../../../theme/app_theme.dart';
import '../player_controller.dart';
import '../flowing_light_background.dart';
import 'player_palette.dart';
import 'player_control_color.dart';
import 'spinning_cover_art.dart';
import 'track_change_switcher.dart';

class ImmersiveBackground extends ConsumerWidget {
  const ImmersiveBackground({
    super.key,
    this.revealProgress,
    this.paused = false,
  });

  /// The shell's player reveal progress, forwarded to the backdrop so its
  /// motion can hold while the page is being dragged.
  final Animation<double>? revealProgress;

  /// Holds the flowing-light pipeline while the cover is moving; the extra
  /// 24 fps composite competes with the expand animation.
  final bool paused;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final imageProvider = ref.watch(playerArtworkProvider);
    final hasTrack = ref.watch(
      playerControllerProvider.select((s) => s.track != null),
    );
    final playing = ref.watch(
      playerControllerProvider.select((s) => s.playing),
    );
    final flowingLightEnabled = ref.watch(
      settingsProvider.select((s) => s.flowingLightEnabled),
    );
    final scheme = Theme.of(context).colorScheme;
    final baseSurface = hasTrack ? playerSurface(context) : scheme.appSurface;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: baseSurface),
        TrackChangeSwitcher(
          // Keyed on whether there is a cover at all, not on which cover. Track
          // changes are cross-faded inside FlowingLightBackground, so keying
          // per track would re-slot it, throw away its previous-frame history,
          // and leave two composite pipelines running against each other for
          // the length of the transition.
          transitionKey: imageProvider != null,
          incomingOffset: Offset.zero,
          duration: const Duration(milliseconds: 500),
          expand: true,
          child: imageProvider == null
              ? const SizedBox.expand()
              : FlowingLightBackground(
                  imageProvider: imageProvider,
                  backgroundColor: baseSurface,
                  brightness: scheme.brightness,
                  running: flowingLightEnabled && playing && !paused,
                  revealProgress: revealProgress,
                ),
        ),
      ],
    );
  }
}

/// Places the original-resolution art over the existing blurred backdrop.
class FullscreenCover extends ConsumerWidget {
  const FullscreenCover({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playerControllerProvider.select((state) => state.track));
    final coverUrl = CoverImageSource.normalizeUrl(track?.coverUrl, size: 1200);
    final coverBytes = track?.coverBytes;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        key: const ValueKey('player-fullscreen-cover'),
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.black.withValues(alpha: 0.54)),
          if (coverUrl != null || (coverBytes?.isNotEmpty ?? false))
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              // Fade the sharp art into the backdrop around the last lyric rows.
              height: constraints.maxHeight * 0.70,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black, Colors.black, Colors.transparent],
                  stops: [0, 0.86, 1],
                ).createShader(bounds),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    TrackChangeSwitcher(
                      transitionKey: (track?.id, coverUrl, coverBytes),
                      incomingOffset: Offset.zero,
                      expand: true,
                      child: PlayerArtworkImage(
                        url: coverUrl,
                        bytes: coverBytes,
                        placeholder: const SizedBox.expand(),
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xA6000000), Colors.transparent],
                          stops: [0.1, 0.32],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
