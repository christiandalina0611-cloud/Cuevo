import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

class PickedResumeDocument {
  final String filename;
  final String text;

  const PickedResumeDocument({
    required this.filename,
    required this.text,
  });
}

class DocumentPickerException implements Exception {
  final String message;
  const DocumentPickerException(this.message);

  @override
  String toString() => message;
}

class DocumentPickerService {
  static const MethodChannel _channel = MethodChannel('com.cuevo/document_picker');

  static Future<PickedResumeDocument?> pickResumeDocument({
    String? host,
    int port = 8765,
    http.Client? httpClient,
  }) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>('pickResumeDocument');
      if (raw == null) {
        return null;
      }
      final result = Map<String, dynamic>.from(raw as Map);
      final filename = (result['filename'] as String? ?? 'resume.txt').trim();
      final text = result['text'] as String?;
      if (text != null) {
        final clean = text.trim();
        if (clean.isEmpty) {
          throw const DocumentPickerException(
            'No selectable text was found in this file. Try pasting your resume instead.',
          );
        }
        return PickedResumeDocument(filename: filename, text: clean);
      }

      final isPdf = result['isPdf'] as bool? ?? false;
      final bytes = result['bytes'];
      if (isPdf && bytes is Uint8List && bytes.isNotEmpty) {
        final cleanHost = (host ?? '').trim();
        if (cleanHost.isEmpty) {
          throw const DocumentPickerException(
            'Android PDF text extraction requires pairing with Cuevo PC first, or pick a .txt / .md resume.',
          );
        }

        final client = httpClient ?? http.Client();
        final ownsClient = httpClient == null;
        try {
          final uri = Uri(
            scheme: 'http',
            host: cleanHost,
            port: port,
            path: '/api/context/extract-file',
          );
          final req = http.MultipartRequest('POST', uri)
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                bytes,
                filename: filename,
              ),
            );
          final streamed = await client.send(req).timeout(
                const Duration(seconds: 8),
              );
          final response = await http.Response.fromStream(streamed);
          if (response.statusCode != 200) {
            throw DocumentPickerException(
              'Could not extract PDF (${response.statusCode}). Try pasting resume text directly.',
            );
          }
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          final extracted = (body['text'] as String? ?? '').trim();
          if (extracted.isEmpty) {
            throw const DocumentPickerException(
              'PDF appears to contain scanned images with no extractable text.',
            );
          }
          return PickedResumeDocument(filename: filename, text: extracted);
        } finally {
          if (ownsClient) {
            client.close();
          }
        }
      }

      throw const DocumentPickerException(
        'Could not read document contents. Try .txt or .md, or paste text directly.',
      );
    } on PlatformException catch (e) {
      throw DocumentPickerException(
        e.message ?? 'Unable to open document picker.',
      );
    }
  }
}
