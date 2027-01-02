/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'flutter_webrtc_backend.dart';
import 'webrtc_signaling.dart';

part 'webrtc_backend.g.dart';

/// One video stream on the screen: the connection it comes over and the surface it is drawn on.
abstract interface class WebRtcVideo {
  /// The connection of the stream, with the ICE servers to find a way to the streamer. Once per video.
  Future<WebRtcPeer> createPeer(List<IceServer> iceServers);

  /// The size of the video in pixels, null until its first frame arrived.
  ValueListenable<Size?> get videoSize;

  /// Completes (with the reason) once the connection to the streamer is lost for good.
  Future<Object> get lost;

  /// The video itself. It fills the space it gets, keeping its shape.
  Widget buildView(BuildContext context);

  Future<void> dispose();
}

/// What plays WebRTC streams: the native WebRTC stack of the platform. A provider so that tests can do without it.
abstract interface class WebRtcBackend {
  Future<WebRtcVideo> openVideo();
}

@Riverpod(keepAlive: true)
WebRtcBackend webRtcBackend(Ref ref) => const FlutterWebRtcBackend();
