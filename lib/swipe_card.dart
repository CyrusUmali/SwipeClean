import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import 'sizes.dart';
import 'ui.dart';

const kKeepColor = Color(0xFF2E8B57);
const kDeleteColor = Color(0xFFD64545);
const kLaterColor = Color(0xFF2F6FB0);

enum SwipeAction { keep, delete, later }

String _clock(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// Date (plus length and size for videos) line for [asset].
/// Give it a ValueKey(asset.id) so it resets when the photo changes.
class MediaCaption extends StatefulWidget {
  const MediaCaption({super.key, required this.asset});
  final AssetEntity asset;

  @override
  State<MediaCaption> createState() => _MediaCaptionState();
}

class _MediaCaptionState extends State<MediaCaption> {
  late final Future<int?>? _size = widget.asset.type == AssetType.video
      ? SizeService.sizeOf(widget.asset)
      : null;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final a = widget.asset;
    final isVideo = a.type == AssetType.video;
    final date = MaterialLocalizations.of(context).formatMediumDate(a.createDateTime);
    return FutureBuilder<int?>(
      future: _size,
      builder: (context, snap) {
        final extra = [
          if (isVideo) _clock(a.duration),
          if (snap.data != null) formatBytes(snap.data!),
        ].join(' · ');
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: date,
                  style: TextStyle(
                      color: p.ink, fontSize: 16, fontWeight: FontWeight.w700)),
              if (extra.isNotEmpty)
                TextSpan(
                    text: '  $extra',
                    style: mono(size: 12, color: p.muted, spacing: 0.2)),
            ]),
            maxLines: 1,
          ),
        );
      },
    );
  }
}

/// Photo or video thumbnail in a bordered frame with a hard shadow.
/// Used for the top card and the one underneath.
class PhotoView extends StatefulWidget {
  const PhotoView({super.key, required this.asset});
  final AssetEntity asset;

  @override
  State<PhotoView> createState() => _PhotoViewState();
}

class _PhotoViewState extends State<PhotoView> {
  late final Future<Uint8List?> _thumb = widget.asset
      .thumbnailDataWithSize(const ThumbnailSize(1080, 1080), quality: 90);

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isVideo = widget.asset.type == AssetType.video;

    return Container(
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.ink, width: 2.5),
        boxShadow: [BoxShadow(color: p.shadow, offset: const Offset(5, 5))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7.5),
        child: ColoredBox(
          color: scheme.surfaceContainerHigh,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
                future: _thumb,
                builder: (context, snap) {
                  final bytes = snap.data;
                  if (bytes == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return Image.memory(bytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      width: double.infinity);
                },
              ),
              if (isVideo) ...[
                Center(
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.ink, width: 2.5),
                    ),
                    child: Icon(AppIcons.play, size: 40, color: scheme.onPrimary),
                  ),
                ),
                const Positioned(left: 10, bottom: 10, child: TagLabel('Video')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class SwipeCard extends StatefulWidget {
  const SwipeCard({
    super.key,
    required this.asset,
    required this.onSwiped,
    required this.onTap,
    this.haptics = true,
  });
  final AssetEntity asset;
  final void Function(SwipeAction action) onSwiped;
  final VoidCallback onTap; // opens the zoom / video viewer
  final bool haptics;

  @override
  State<SwipeCard> createState() => SwipeCardState();
}

class SwipeCardState extends State<SwipeCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Offset>? _anim;
  Offset _drag = Offset.zero;
  bool _done = false;
  bool _armed = false; // already buzzed for crossing the threshold
  VoidCallback? _afterAnimation;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final a = _anim;
      if (a != null) setState(() => _drag = a.value);
    });
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        final cb = _afterAnimation;
        _afterAnimation = null;
        cb?.call();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(Offset target, {VoidCallback? then}) {
    _afterAnimation = then;
    _anim = Tween(begin: _drag, end: target)
        .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    _controller.forward(from: 0);
  }

  /// The action the current drag position would trigger, if any.
  SwipeAction? _pending() {
    final size = MediaQuery.sizeOf(context);
    final up = -_drag.dy > size.height * 0.18 && -_drag.dy > _drag.dx.abs();
    if (up) return SwipeAction.later;
    if (_drag.dx.abs() > size.width * 0.3) {
      return _drag.dx > 0 ? SwipeAction.keep : SwipeAction.delete;
    }
    return null;
  }

  /// Called by the buttons as well as by finishing a drag.
  void swipe(SwipeAction action) {
    if (_done) return;
    _done = true;
    if (widget.haptics) HapticFeedback.mediumImpact();
    final size = MediaQuery.sizeOf(context);
    final target = switch (action) {
      SwipeAction.keep => Offset(size.width * 1.5, _drag.dy),
      SwipeAction.delete => Offset(-size.width * 1.5, _drag.dy),
      SwipeAction.later => Offset(_drag.dx, -size.height * 1.2),
    };
    _animateTo(target, then: () => widget.onSwiped(action));
  }

  void _onEnd(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    final pending = _pending();
    if (pending != null) {
      swipe(pending);
    } else if (v.dx.abs() > 900 && v.dx * _drag.dx > 0 && _drag.dx.abs() > 30) {
      swipe(_drag.dx > 0 ? SwipeAction.keep : SwipeAction.delete);
    } else if (v.dy < -1000 && _drag.dy < -40 && -_drag.dy > _drag.dx.abs()) {
      swipe(SwipeAction.later);
    } else {
      _animateTo(Offset.zero);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final w = size.width;
    final rawX = _drag.dx / (w * 0.3);
    final double x = rawX > 1 ? 1 : (rawX < -1 ? -1 : rawX);
    final rawUp = -_drag.dy / (size.height * 0.18);
    final double up = (rawUp > 1 ? 1 : (rawUp < 0 ? 0 : rawUp));
    final upDominant = -_drag.dy > _drag.dx.abs();

    return GestureDetector(
      onTap: widget.onTap,
      onPanUpdate: (d) {
        if (_done) return;
        _controller.stop();
        setState(() => _drag += d.delta);
        final armedNow = _pending() != null;
        if (armedNow && !_armed && widget.haptics) HapticFeedback.selectionClick();
        _armed = armedNow;
      },
      onPanEnd: _onEnd,
      child: Transform.translate(
        offset: _drag,
        child: Transform.rotate(
          angle: _drag.dx / w * 0.2,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              PhotoView(asset: widget.asset),
              Positioned(
                top: 24,
                left: 18,
                child: _Stamp('KEEP', kKeepColor, x > 0 && !upDominant ? x : 0),
              ),
              Positioned(
                top: 24,
                right: 18,
                child: _Stamp('DELETE', kDeleteColor, x < 0 && !upDominant ? -x : 0),
              ),
              Positioned(
                bottom: 60,
                left: 0,
                right: 0,
                child: Center(
                  child: _Stamp('LATER', kLaterColor, upDominant ? up : 0),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp(this.label, this.color, this.opacity);
  final String label;
  final Color color;
  final double opacity;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: opacity,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: AppPalette.of(context).panel.withValues(alpha: 0.9),
            border: Border.all(color: color, width: 3.5),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label,
              style: mono(size: 24, weight: FontWeight.w700, color: color, spacing: 2)),
        ),
      );
}
