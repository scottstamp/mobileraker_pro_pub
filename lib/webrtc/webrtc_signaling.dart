/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';

import 'package:common/data/enums/webcam_service_type.dart';
import 'package:common/exceptions/mobileraker_exception.dart';
import 'package:common/util/logger.dart';
import 'package:dio/dio.dart';

/// An ICE server the way WebRTC takes it: `{'urls': [...], 'username': ..., 'credential': ...}`.
typedef IceServer = Map<String, dynamic>;

/// The side of a WebRTC connection that is on the phone, as far as signalling is concerned. All descriptions are
/// SDP and come with the ICE candidates of the phone in them: they are only handed out once they were gathered.
abstract interface class WebRtcPeer {
  /// Offers to receive video.
  Future<String> createOffer();

  /// Takes the [offer] of the streamer and answers it.
  Future<String> acceptOffer(String offer);

  /// Takes the answer of the streamer to [createOffer].
  Future<void> setAnswer(String answer);
}

/// Creates the peer once the ICE servers to use are known. Some streamers name them in the signalling.
typedef WebRtcPeerFactory = Future<WebRtcPeer> Function(List<IceServer> iceServers);

class WebRtcSignalingException extends MobilerakerException {
  const WebRtcSignalingException(super.message, {super.parentException, super.parentStack});
}

/// Agrees with a webcam streamer on a WebRTC connection: the exchange of offer and answer, which every streamer
/// does in its own way. All of them are plain HTTP requests, sent with the [Dio] of the machine so that they go the
/// way (and with the headers) the other requests to the machine go.
///
/// No streamer here needs candidates to be sent one by one: the descriptions carry all of them.
abstract class WebRtcSignaling {
  WebRtcSignaling({required this.dio, required this.headers});

  /// The signalling of the [service] for the stream at [camUri], the stream URL of the webcam.
  ///
  /// Throws a [WebRtcSignalingException] for a service whose signalling is not known.
  factory WebRtcSignaling.forService(
    WebcamServiceType service, {
    required Uri camUri,
    required Dio dio,
    Map<String, String> headers = const {},
  }) => switch (service) {
    WebcamServiceType.webRtcCamStreamer => CameraStreamerSignaling(uri: camUri, dio: dio, headers: headers),
    WebcamServiceType.webRtcMediaMtx => WhepSignaling(uri: mediaMtxWhepUri(camUri), dio: dio, headers: headers),
    WebcamServiceType.webRtcGo2Rtc => WhepSignaling(uri: go2RtcWebRtcUri(camUri), dio: dio, headers: headers),
    _ => throw WebRtcSignalingException('WebRTC streams of the kind "${service.name}" are not supported'),
  };

  final Dio dio;
  final Map<String, String> headers;

  /// Sets up the connection of the peer that [createPeer] makes.
  Future<void> negotiate(WebRtcPeerFactory createPeer);

  /// Tells the streamer that the stream is not watched anymore, if it wants to know.
  Future<void> close() async {}

  Future<Response<T>> _post<T>(Uri uri, Object body, {required String contentType, required ResponseType responseType}) async {
    try {
      return await dio.postUri<T>(
        uri,
        data: body,
        options: Options(
          contentType: contentType,
          responseType: responseType,
          headers: headers,
          // The answer is wanted whatever the status, to say what the streamer said
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e, s) {
      throw WebRtcSignalingException(
        'The webcam streamer at $uri can not be reached: ${e.message ?? e.type.name}',
        parentException: e,
        parentStack: s,
      );
    }
  }
}

/// MediaMTX serves the stream at `<stream url>/whep`.
Uri mediaMtxWhepUri(Uri camUri) {
  final path = camUri.path;
  if (path.endsWith('/whep')) return camUri;
  return camUri.replace(path: '${path.endsWith('/') ? path : '$path/'}whep');
}

/// go2rtc is set up with the address of one of its pages (`.../stream.html?src=cam`) or of its API. Its WebRTC
/// endpoint is `api/webrtc` next to them, with the same `src`.
Uri go2RtcWebRtcUri(Uri camUri) {
  final path = camUri.path;
  final String apiPath;
  if (path.endsWith('/api/webrtc')) {
    apiPath = path;
  } else if (path.endsWith('/api/ws')) {
    apiPath = '${path.substring(0, path.length - 'ws'.length)}webrtc';
  } else {
    apiPath = '${path.substring(0, path.lastIndexOf('/') + 1)}api/webrtc';
  }
  final src = camUri.queryParameters['src'];
  return camUri.replace(path: apiPath, queryParameters: src == null ? const {} : {'src': src});
}

/// WHEP, the WebRTC-HTTP egress protocol (https://www.ietf.org/archive/id/draft-ietf-wish-whep-02.html): the offer
/// is posted as SDP, the answer comes back as SDP. Spoken by MediaMTX and go2rtc.
class WhepSignaling extends WebRtcSignaling {
  WhepSignaling({required this.uri, required super.dio, super.headers = const {}});

  final Uri uri;

  /// Where the streamer keeps the session, to end it
  Uri? _session;

  @override
  Future<void> negotiate(WebRtcPeerFactory createPeer) async {
    final peer = await createPeer(const []);
    final offer = await peer.createOffer();

    final response = await _post<String>(uri, offer, contentType: 'application/sdp', responseType: ResponseType.plain);
    final status = response.statusCode ?? 0;
    final answer = response.data;
    if (status < 200 || status >= 300 || answer == null || !answer.contains('v=0')) {
      throw WebRtcSignalingException('The webcam streamer turned the stream down (HTTP $status): ${_short(answer)}');
    }

    final location = response.headers.value('location');
    if (location != null && location.isNotEmpty) _session = uri.resolve(location);
    await peer.setAnswer(answer);
  }

  @override
  Future<void> close() async {
    final session = _session;
    _session = null;
    if (session == null) return;
    try {
      await dio.deleteUri<void>(session, options: Options(headers: headers, validateStatus: (_) => true));
    } catch (e) {
      // The streamer drops a session nobody listens to on its own
      talker.info('[WebRTC] Could not end the session at the streamer: $e');
    }
  }
}

/// The signalling of camera-streamer (https://github.com/ayufan/camera-streamer): the phone asks for a stream, the
/// streamer offers one and the phone answers. All three are JSON posted to the stream URL.
class CameraStreamerSignaling extends WebRtcSignaling {
  CameraStreamerSignaling({required this.uri, required super.dio, super.headers = const {}});

  final Uri uri;

  @override
  Future<void> negotiate(WebRtcPeerFactory createPeer) async {
    // keepAlive: the streamer pings over a data channel and ends streams that do not answer
    final offer = await _postJson({'type': 'request', 'iceServers': null, 'keepAlive': true});
    final id = offer['id'];
    final sdp = offer['sdp'];
    if (offer['type'] != 'offer' || sdp is! String || id == null) {
      throw WebRtcSignalingException('The webcam streamer did not offer a stream: ${_short(jsonEncode(offer))}');
    }

    final peer = await createPeer([
      for (final server in offer['iceServers'] as List? ?? const [])
        if (server is Map) server.cast<String, dynamic>(),
    ]);
    final answer = await peer.acceptOffer(sdp);
    await _postJson({'type': 'answer', 'id': id, 'sdp': answer});
  }

  Future<Map<String, dynamic>> _postJson(Map<String, dynamic> body) async {
    final response = await _post<dynamic>(
      uri,
      jsonEncode(body),
      contentType: Headers.jsonContentType,
      responseType: ResponseType.plain,
    );
    final status = response.statusCode ?? 0;
    final text = '${response.data ?? ''}';
    if (status < 200 || status >= 300) {
      throw WebRtcSignalingException('The webcam streamer turned the stream down (HTTP $status): ${_short(text)}');
    }
    // The answer to an answer is empty
    if (text.trim().isEmpty) return const {};
    try {
      return (jsonDecode(text) as Map).cast<String, dynamic>();
    } catch (_) {
      throw WebRtcSignalingException('The webcam streamer answered with something else than JSON: ${_short(text)}');
    }
  }
}

String _short(String? text) {
  final trimmed = (text ?? '').trim();
  return trimmed.length > 200 ? '${trimmed.substring(0, 200)}…' : trimmed;
}
