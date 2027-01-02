/*
 * Copyright (c) 2023-2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:async';

import 'package:common/data/enums/webcam_service_type.dart';
import 'package:common/ui/components/webcam_status_view.dart';
import 'package:common/util/logger.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../webrtc_backend.dart';
import '../webrtc_signaling.dart';

typedef ImageBuilder = Widget Function(BuildContext context, Widget image);

/// Plays the WebRTC stream of a webcam: of camera-streamer, MediaMTX or go2rtc, as the [service] says.
///
/// Shows that it is connecting until the first frame is there, and the error with a way to retry if the stream can
/// not be started or is lost.
class WebRtc extends ConsumerStatefulWidget {
  const WebRtc({
    super.key,
    required this.camUri,
    required this.dio,
    required this.service,
    this.headers = const {},
    this.rotation = 0,
    this.transform,
    this.stackContent = const [],
    this.imageBuilder,
    this.statusStyle = WebcamStatusStyle.compact,
  });

  /// How long a stream may take to show its first frame
  static const startTimeout = Duration(seconds: 20);

  /// The shape of the video until it is known
  static const _defaultAspectRatio = 16 / 9;

  final Uri camUri;
  final Map<String, String> headers;
  final int rotation;
  final Matrix4? transform;
  final List<Widget> stackContent;
  final ImageBuilder? imageBuilder;
  final Dio dio;
  final WebcamServiceType service;
  final WebcamStatusStyle statusStyle;

  @override
  ConsumerState<WebRtc> createState() => _WebRtcState();
}

class _WebRtcState extends ConsumerState<WebRtc> {
  WebRtcVideo? _video;
  WebRtcSignaling? _signaling;
  Object? _error;
  Timer? _startTimer;

  /// Counts the attempts, so that what an abandoned one still does is ignored
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void didUpdateWidget(WebRtc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camUri != widget.camUri || oldWidget.service != widget.service) unawaited(_start());
  }

  @override
  void dispose() {
    _attempt++;
    unawaited(_stop());
    super.dispose();
  }

  Future<void> _stop() async {
    _startTimer?.cancel();
    final video = _video;
    final signaling = _signaling;
    _video = null;
    _signaling = null;
    video?.videoSize.removeListener(_onVideoSize);
    await signaling?.close();
    await video?.dispose();
  }

  void _onVideoSize() {
    // The first frame: the stream plays
    _startTimer?.cancel();
    if (mounted) setState(() {});
  }

  void _fail(int attempt, Object error) {
    if (!mounted || attempt != _attempt) return;
    talker.warning('[WebRTC ${widget.camUri}] $error');
    unawaited(_stop());
    setState(() => _error = error);
  }

  Future<void> _start() async {
    final attempt = ++_attempt;
    await _stop();
    if (!mounted || attempt != _attempt) return;
    setState(() => _error = null);

    WebRtcVideo? video;
    try {
      final signaling = WebRtcSignaling.forService(
        widget.service,
        camUri: widget.camUri,
        dio: widget.dio,
        headers: widget.headers,
      );
      video = await ref.read(webRtcBackendProvider).openVideo();
      if (!mounted || attempt != _attempt) {
        await video.dispose();
        return;
      }
      _video = video;
      _signaling = signaling;
      video.videoSize.addListener(_onVideoSize);
      unawaited(video.lost.then((reason) => _fail(attempt, reason)));
      _startTimer = Timer(WebRtc.startTimeout, () => _fail(attempt, 'The webcam did not send any video'));
      setState(() {});

      await signaling.negotiate(video.createPeer);
    } catch (e) {
      if (!identical(_video, video)) unawaited(video?.dispose());
      _fail(attempt, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return WebcamErrorView(error: _error, onRetry: _start, style: widget.statusStyle);
    }

    final video = _video;
    if (video == null) return WebcamLoadingView(style: widget.statusStyle);

    final size = video.videoSize.value;
    Widget image = AspectRatio(
      aspectRatio: size == null || size.height == 0 ? WebRtc._defaultAspectRatio : size.width / size.height,
      child: video.buildView(context),
    );
    if (widget.transform != null) {
      image = Transform(alignment: Alignment.center, transform: widget.transform!, child: image);
    }
    if (widget.rotation != 0) image = RotatedBox(quarterTurns: widget.rotation ~/ 90, child: image);

    return Stack(
      alignment: Alignment.center,
      children: [
        widget.imageBuilder == null ? image : widget.imageBuilder!(context, image),
        // The video is there already, so that its first frame can arrive
        if (size == null) Positioned.fill(child: WebcamLoadingView(style: widget.statusStyle)),
        if (size != null) ...widget.stackContent,
      ],
    );
  }
}
