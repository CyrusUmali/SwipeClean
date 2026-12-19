import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

/// Opens a zoomable photo or a playable video, full screen.
void openViewer(BuildContext context, AssetEntity asset) {
  Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => asset.type == AssetType.video
        ? VideoPage(asset: asset)
        : ZoomPage(asset: asset),
  ));
}

class ZoomPage extends StatelessWidget {
  const ZoomPage({super.key, required this.asset});
  final AssetEntity asset;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text('${asset.width}×${asset.height}',
              style: const TextStyle(fontSize: 14)),
        ),
        body: FutureBuilder<Uint8List?>(
          future: asset.thumbnailDataWithSize(const ThumbnailSize(2400, 2400),
              quality: 95),
          builder: (context, snap) {
            final bytes = snap.data;
            if (bytes == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return InteractiveViewer(
              minScale: 1,
              maxScale: 8,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            );
          },
        ),
      );
}

class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.asset});
  final AssetEntity asset;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _c;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final File? file = await widget.asset.originFile;
      if (file == null) throw 'Video file not available';
      final c = VideoPlayerController.file(file);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(() => mounted ? setState(() {}) : null);
      setState(() => _c = c);
      await c.play();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not play this video.');
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
          backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.white)))
          : c == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: c.value.aspectRatio,
                          child: VideoPlayer(c),
                        ),
                      ),
                    ),
                    VideoProgressIndicator(c, allowScrubbing: true),
                    SafeArea(
                      child: IconButton(
                        iconSize: 48,
                        color: Colors.white,
                        icon: Icon(c.value.isPlaying
                            ? Icons.pause_circle
                            : Icons.play_circle),
                        onPressed: () =>
                            c.value.isPlaying ? c.pause() : c.play(),
                      ),
                    ),
                  ],
                ),
    );
  }
}
