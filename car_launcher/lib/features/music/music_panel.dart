import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/platform/native_bridge.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/panel.dart';
import 'progress_bar.dart';
import 'round_button.dart';

class MusicPanel extends ConsumerWidget {
  const MusicPanel({super.key, this.compact = false});

  /// Split screen: smaller buttons and fonts.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = ref.watch(mediaStateProvider);
    final art = media.when(data: (s) => s.art, loading: () => null, error: (_, __) => null);

    return ClipRRect(
      borderRadius: BorderRadius.circular(Panel.radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Glass card; with a track playing, its blurred cover shows through
          const Panel(padding: EdgeInsets.zero, child: SizedBox.expand()),
          if (art != null) ...[
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 60, sigmaY: 60, tileMode: TileMode.decal),
              child: Opacity(opacity: 0.7, child: Image.memory(art, fit: BoxFit.cover, gaplessPlayback: true)),
            ),
            const ColoredBox(color: Color(0x80000000)),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Panel.radius),
                border: Border.all(color: AppColors.glassBorder),
              ),
            ),
          ],
          Padding(
            padding: EdgeInsets.all(compact ? 20 : 28),
            child: media.when(
              data: (state) => _MusicContent(state: state, compact: compact),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Ошибка плеера: $e')),
            ),
          ),
        ],
      ),
    );
  }
}

class _MusicContent extends StatelessWidget {
  const _MusicContent({required this.state, required this.compact});

  final MediaState state;
  final bool compact;

  void _onPlayPause() {
    if (state.hasSession) {
      NativeBridge.toggle();
    } else {
      NativeBridge.startYandex();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // Narrow column (home page center layout): art on top, text centered below
        final vertical = box.maxWidth < 520;
        final small = compact || vertical;

        final art = GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            _onPlayPause();
          },
          child: _AlbumArt(art: state.art),
        );

        final swipeContent = vertical
            ? Column(
                children: [
                  Expanded(child: Center(child: art)),
                  const SizedBox(height: 16),
                  _TrackInfo(state: state, compact: true, centered: true),
                ],
              )
            : Row(
                children: [
                  art,
                  SizedBox(width: compact ? 20 : 28),
                  Expanded(child: _TrackInfo(state: state, compact: compact)),
                ],
              );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!state.hasAccess) ...[
              const _AccessHint(),
              const SizedBox(height: 16),
            ],
            // Swipe zone: art + track info (not the slider, to avoid gesture conflicts)
            Expanded(child: SwipeTrack(child: swipeContent)),
            const SizedBox(height: 12),
            ProgressBar(state: state),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                RoundButton(
                  icon: Icons.skip_previous_rounded,
                  size: small ? 64 : 92,
                  onTap: NativeBridge.previous,
                ),
                RoundButton(
                  icon: state.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: small ? 84 : 116,
                  filled: true,
                  onTap: _onPlayPause,
                ),
                RoundButton(
                  icon: Icons.skip_next_rounded,
                  size: small ? 64 : 92,
                  onTap: NativeBridge.next,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Swipe left = next track, right = previous. The content follows the finger, flies out and comes back
/// from the other side. Also keeps the launcher PageView from turning pages over the music.
class SwipeTrack extends StatefulWidget {
  const SwipeTrack({required this.child});

  final Widget child;

  @override
  State<SwipeTrack> createState() => SwipeTrackState();
}

class SwipeTrackState extends State<SwipeTrack> with SingleTickerProviderStateMixin {
  static const _distance = 90.0;
  static const _velocity = 500.0;

  late final AnimationController _anim;
  var _tween = Tween<double>(begin: 0, end: 0);
  double _dx = 0;
  double _width = 1;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
      ..addListener(() => setState(() => _dx = _tween.transform(Curves.easeOutCubic.transform(_anim.value))));
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  /// false if interrupted by a new drag.
  Future<bool> _animateTo(double target) async {
    _tween = Tween(begin: _dx, end: target);
    try {
      await _anim.forward(from: 0).orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  Future<void> _onEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final next = _dx < -_distance || v < -_velocity;
    final prev = _dx > _distance || v > _velocity;
    if (!next && !prev) {
      await _animateTo(0);
      return;
    }
    HapticFeedback.mediumImpact();
    final dir = next ? -1.0 : 1.0;
    if (!await _animateTo(dir * _width)) return;
    if (next) {
      NativeBridge.next();
    } else {
      NativeBridge.previous();
    }
    if (!mounted) return;
    setState(() => _dx = -dir * _width * 0.5);
    await _animateTo(0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        _width = box.maxWidth;
        final progress = (_dx.abs() / _width).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _anim.stop(),
          onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
          onHorizontalDragEnd: _onEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Hint icon on the side the track comes from
              if (_dx.abs() > 8)
                Align(
                  alignment: _dx < 0 ? Alignment.centerRight : Alignment.centerLeft,
                  child: Opacity(
                    opacity: (progress * 3).clamp(0.0, 1.0),
                    child: Icon(
                      _dx < 0 ? Icons.skip_next_rounded : Icons.skip_previous_rounded,
                      size: box.maxHeight.clamp(24.0, 72.0),
                      color: AppColors.accent,
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(_dx, 0),
                child: Opacity(opacity: (1 - progress * 1.2).clamp(0.0, 1.0), child: widget.child),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AlbumArt extends StatelessWidget {
  const _AlbumArt({required this.art});

  final Uint8List? art;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: art != null
            ? Image.memory(art!, fit: BoxFit.cover, gaplessPlayback: true)
            : const ColoredBox(
                color: AppColors.surfaceHigh,
                child: Center(
                  child: Icon(Icons.music_note_rounded, size: 96, color: AppColors.textSecondary),
                ),
              ),
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.state, required this.compact, this.centered = false});

  final MediaState state;
  final bool compact;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final title = state.title ?? (state.hasSession ? '—' : 'Музыка не играет');
    final subtitle = state.artist ?? (state.hasSession ? '' : 'Нажмите ▶ — запустится Яндекс Музыка');

    final align = centered ? TextAlign.center : TextAlign.start;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: centered ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Text(
          title,
          textAlign: align,
          maxLines: centered ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: centered ? 24 : (compact ? 28 : 36),
            fontWeight: FontWeight.w600,
            height: 1.15,
            color: AppColors.textPrimary,
          ),
        ),
        SizedBox(height: centered ? 6 : 12),
        Text(
          subtitle,
          textAlign: align,
          maxLines: centered ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: centered ? 18 : (compact ? 20 : 24), color: AppColors.textPrimary.withValues(alpha: 0.65)),
        ),
        if (state.hasSession && !centered) ...[
          const SizedBox(height: 16),
          Text(
            AppConfig.appName(state.packageName).toUpperCase(),
            style: AppText.label.copyWith(fontSize: 13, color: AppColors.accent),
          ),
        ],
      ],
    );
  }
}

class _AccessHint extends StatelessWidget {
  const _AccessHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.accent),
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Row(
        children: [
          Icon(Icons.lock_outline_rounded, color: AppColors.accent),
          SizedBox(width: 12),
          Expanded(
            child: Text('Нет доступа к уведомлениям — трек не отображается', style: TextStyle(fontSize: 18)),
          ),
          TextButton(
            onPressed: NativeBridge.openNotificationAccessSettings,
            child: Text('Дать доступ', style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
    );
  }
}
