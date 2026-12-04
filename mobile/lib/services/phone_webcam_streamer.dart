import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'storage_service.dart';

/// Streams video-only JPEG frames from an already-initialized CameraController
/// to Cuevo Desktop `/ws/video` without touching the device microphone audio session.
class PhoneWebcamStreamer extends ChangeNotifier {
  static const MethodChannel _encoderChannel =
      MethodChannel('com.cuevo/frame_encoder');

  WebSocketChannel? _channel;
  CameraController? _attachedController;
  bool _streaming = false;
  bool _encodingInFlight = false;
  DateTime _lastSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _sentFrames = 0;
  String? _lastError;

  bool get isStreaming => _streaming;
  int get sentFrames => _sentFrames;
  String? get lastError => _lastError;

  Future<bool> start({
    required CameraController controller,
    required CuevoConnectionConfig config,
    required bool mirror,
  }) async {
    if (_streaming && identical(_attachedController, controller)) {
      return true;
    }
    await stop();

    if (!controller.value.isInitialized || config.host.trim().isEmpty) {
      return false;
    }

    final query = <String, String>{};
    if (config.deviceToken.isNotEmpty) {
      query['token'] = config.deviceToken;
    }
    if (config.pin.isNotEmpty) {
      query['pin'] = config.pin;
    }

    final uri = Uri(
      scheme: 'ws',
      host: config.host.trim(),
      port: config.port,
      path: '/ws/video',
      queryParameters: query,
    );

    try {
      final rawWs = await WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 5));
      final channel = IOWebSocketChannel(rawWs);
      _channel = channel;
      _attachedController = controller;
      _streaming = true;
      _sentFrames = 0;
      _lastError = null;

      channel.sink.add(
        jsonEncode(<String, dynamic>{
          'type': 'video_config',
          'rotation': controller.description.sensorOrientation,
          'mirror': mirror,
        }),
      );

      await controller.startImageStream(_onCameraImage);
      notifyListeners();
      return true;
    } catch (err) {
      _lastError = 'Webcam stream error: $err';
      await stop();
      return false;
    }
  }

  Future<void> _onCameraImage(CameraImage image) async {
    if (!_streaming || _channel == null || _encodingInFlight) {
      return;
    }
    final now = DateTime.now();
    // Cap around ~22 FPS (45ms) for smooth 720p LAN delivery without saturating UI thread.
    if (now.difference(_lastSentAt).inMilliseconds < 45) {
      return;
    }

    _encodingInFlight = true;
    _lastSentAt = now;

    try {
      Uint8List? jpegBytes;
      if (!kIsWeb && Platform.isIOS && image.planes.isNotEmpty) {
        final plane = image.planes.first;
        jpegBytes = await _encoderChannel.invokeMethod<Uint8List>(
          'encodeBgraToJpeg',
          <String, dynamic>{
            'bytes': plane.bytes,
            'width': image.width,
            'height': image.height,
            'bytesPerRow': plane.bytesPerRow,
            'quality': 0.72,
            'maxWidth': 720,
          },
        );
      } else if (!kIsWeb && Platform.isAndroid && image.planes.length >= 3) {
        final yPlane = image.planes[0];
        final uPlane = image.planes[1];
        final vPlane = image.planes[2];
        jpegBytes = await _encoderChannel.invokeMethod<Uint8List>(
          'encodeYuv420ToJpeg',
          <String, dynamic>{
            'width': image.width,
            'height': image.height,
            'yBytes': yPlane.bytes,
            'uBytes': uPlane.bytes,
            'vBytes': vPlane.bytes,
            'yRowStride': yPlane.bytesPerRow,
            'uvRowStride': uPlane.bytesPerRow,
            'uvPixelStride': uPlane.bytesPerPixel ?? 1,
            'quality': 72,
          },
        );
      }

      if (jpegBytes != null && jpegBytes.isNotEmpty && _streaming && _channel != null) {
        _channel!.sink.add(jpegBytes);
        _sentFrames++;
      }
    } catch (_) {
      // Ignore dropped frame errors and continue cleanly on next frame.
    } finally {
      _encodingInFlight = false;
    }
  }

  Future<void> stop() async {
    final wasStreaming = _streaming;
    _streaming = false;
    _encodingInFlight = false;

    final controller = _attachedController;
    _attachedController = null;
    if (controller != null) {
      try {
        if (controller.value.isInitialized && controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (_) {
        // Camera may already be disposed on lifecycle pause.
      }
    }

    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        await ch.sink.close();
      } catch (_) {
        // Ignore close errors.
      }
    }

    if (wasStreaming) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
