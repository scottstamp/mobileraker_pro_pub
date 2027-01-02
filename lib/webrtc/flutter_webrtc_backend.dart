/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'webrtc_backend.dart';
import 'webrtc_signaling.dart';

/// Plays WebRTC streams with the `flutter_webrtc` plugin (libwebrtc).
class FlutterWebRtcBackend implements WebRtcBackend {
  const FlutterWebRtcBackend();

  @override
  Future<WebRtcVideo> openVideo() async {
    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    return _Video(renderer);
  }
}

class _Video implements WebRtcVideo {
  _Video(this._renderer) {
    _renderer.addListener(_onRendererChanged);
  }

  final RTCVideoRenderer _renderer;
  final ValueNotifier<Size?> _videoSize = ValueNotifier(null);
  final Completer<Object> _lost = Completer();
  RTCPeerConnection? _connection;
  bool _disposed = false;

  @override
  ValueListenable<Size?> get videoSize => _videoSize;

  @override
  Future<Object> get lost => _lost.future;

  void _onRendererChanged() {
    final value = _renderer.value;
    if (value.width > 0 && value.height > 0) _videoSize.value = Size(value.width, value.height);
  }

  @override
  Future<WebRtcPeer> createPeer(List<IceServer> iceServers) async {
    final connection = await createPeerConnection({'iceServers': iceServers, 'sdpSemantics': 'unified-plan'});
    if (_disposed) {
      await connection.close();
      throw StateError('The video was closed');
    }
    _connection = connection;

    connection.onTrack = (event) {
      if (event.track.kind == 'video' && event.streams.isNotEmpty && !_disposed) {
        _renderer.srcObject = event.streams.first;
      }
    };
    connection.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed && !_lost.isCompleted) {
        _lost.complete('The connection to the webcam was lost');
      }
    };
    // camera-streamer checks with pings whether somebody is still watching
    connection.onDataChannel = (channel) {
      channel.onMessage = (message) {
        if (!message.isBinary && message.text == 'ping') channel.send(RTCDataChannelMessage('pong'));
      };
    };

    await connection.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    return _Peer(connection);
  }

  @override
  Widget buildView(BuildContext context) =>
      RTCVideoView(_renderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _renderer.removeListener(_onRendererChanged);
    try {
      _renderer.srcObject = null;
      await _connection?.close();
      await _renderer.dispose();
    } catch (_) {
      // Nothing is left to clean up after a native stack that already gave up
    }
    _videoSize.dispose();
  }
}

class _Peer implements WebRtcPeer {
  _Peer(this._connection);

  /// How long to wait for the candidates of the phone. On a network without a way out, gathering only ends with a
  /// timeout of its own, far later than a stream should take to start.
  static const _gatheringTimeout = Duration(seconds: 2);

  final RTCPeerConnection _connection;

  @override
  Future<String> createOffer() async {
    await _setLocal(await _connection.createOffer());
    return _localDescription();
  }

  @override
  Future<String> acceptOffer(String offer) async {
    await _connection.setRemoteDescription(RTCSessionDescription(offer, 'offer'));
    await _setLocal(await _connection.createAnswer());
    return _localDescription();
  }

  @override
  Future<void> setAnswer(String answer) => _connection.setRemoteDescription(RTCSessionDescription(answer, 'answer'));

  /// Sets the description and waits until the candidates of the phone are part of it.
  Future<void> _setLocal(RTCSessionDescription description) async {
    final gathered = Completer<void>();
    _connection.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !gathered.isCompleted) gathered.complete();
    };
    await _connection.setLocalDescription(description);
    if (_connection.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete) return;
    await gathered.future.timeout(_gatheringTimeout, onTimeout: () {});
  }

  Future<String> _localDescription() async {
    final sdp = (await _connection.getLocalDescription())?.sdp;
    if (sdp == null) throw StateError('The phone has no description of the stream it wants');
    return sdp;
  }
}
