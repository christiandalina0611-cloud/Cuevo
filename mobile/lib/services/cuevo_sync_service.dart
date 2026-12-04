import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/interview_profile.dart';
import 'storage_service.dart';

enum CuevoConnectionState {
  disconnected,
  testing,
  connecting,
  connected,
  reconnecting,
  error;

  bool get isConnected => this == CuevoConnectionState.connected;

  String get label {
    switch (this) {
      case CuevoConnectionState.disconnected:
        return 'PC Offline';
      case CuevoConnectionState.testing:
        return 'Testing...';
      case CuevoConnectionState.connecting:
        return 'Connecting...';
      case CuevoConnectionState.connected:
        return 'PC Linked';
      case CuevoConnectionState.reconnecting:
        return 'Reconnecting';
      case CuevoConnectionState.error:
        return 'Connection Failed';
    }
  }
}

class ConnectionTestResult {
  final bool ok;
  final bool reachable;
  final bool authenticated;
  final int? latencyMs;
  final String summary;
  final String? hint;

  const ConnectionTestResult({
    required this.ok,
    required this.reachable,
    required this.authenticated,
    this.latencyMs,
    required this.summary,
    this.hint,
  });
}

class MobileTranscriptItem {
  final String id;
  final String text;
  final bool isFinal;
  final String timestamp;

  const MobileTranscriptItem({
    required this.id,
    required this.text,
    required this.isFinal,
    required this.timestamp,
  });
}

class CuevoQrPayload {
  final String host;
  final int port;
  final String pin;

  const CuevoQrPayload({
    required this.host,
    required this.port,
    required this.pin,
  });

  static CuevoQrPayload? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    // JSON QR format: {"app":"cuevo","v":1,"host":"192.168.1.50","port":8765,"pin":"1234"}
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final app = decoded['app']?.toString().toLowerCase();
          final host = decoded['host']?.toString().trim() ?? '';
          final port = (decoded['port'] as num?)?.toInt() ?? 8765;
          final pin = decoded['pin']?.toString().trim() ?? '';
          if ((app == null || app == 'cuevo') &&
              host.isNotEmpty &&
              pin.isNotEmpty) {
            return CuevoQrPayload(host: host, port: port, pin: pin);
          }
        }
      } catch (_) {
        return null;
      }
    }

    // URI QR format: ws://192.168.1.50:8765/ws/mobile?pin=1234
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        (uri.scheme == 'ws' || uri.scheme == 'wss') &&
        uri.host.isNotEmpty) {
      final pin = uri.queryParameters['pin']?.trim() ?? '';
      if (pin.isNotEmpty) {
        return CuevoQrPayload(
          host: uri.host,
          port: uri.hasPort ? uri.port : 8765,
          pin: pin,
        );
      }
    }

    return null;
  }
}

sealed class CuevoSyncEvent {
  const CuevoSyncEvent();
}

class CuevoAnswerStartEvent extends CuevoSyncEvent {
  final String id;
  final String question;
  final String format;

  const CuevoAnswerStartEvent({
    required this.id,
    required this.question,
    required this.format,
  });
}

class CuevoAnswerDeltaEvent extends CuevoSyncEvent {
  final String id;
  final String text;

  const CuevoAnswerDeltaEvent({
    required this.id,
    required this.text,
  });
}

class CuevoAnswerDoneEvent extends CuevoSyncEvent {
  final String id;
  final String question;
  final String text;

  const CuevoAnswerDoneEvent({
    required this.id,
    required this.question,
    required this.text,
  });
}

class CuevoAnswerClearEvent extends CuevoSyncEvent {
  const CuevoAnswerClearEvent();
}

class CuevoAnswerErrorEvent extends CuevoSyncEvent {
  final String error;
  const CuevoAnswerErrorEvent(this.error);
}

class CuevoScriptPushEvent extends CuevoSyncEvent {
  final String title;
  final String content;

  const CuevoScriptPushEvent({
    required this.title,
    required this.content,
  });
}

class CuevoNoticeEvent extends CuevoSyncEvent {
  final String message;
  const CuevoNoticeEvent(this.message);
}

class CuevoSyncService extends ChangeNotifier {
  final StorageService? _storage;
  final http.Client? _injectedHttpClient;
  final StreamController<CuevoSyncEvent> _eventController =
      StreamController<CuevoSyncEvent>.broadcast();

  CuevoConnectionConfig _config = const CuevoConnectionConfig();
  CuevoConnectionState _state = CuevoConnectionState.disconnected;
  String? _lastError;
  String _statusMessage = 'Not connected to PC';
  String _latestTitle = 'Cuevo Live Prompter';
  String _latestContent = '';

  bool _pcListening = false;
  String _activeFormat = 'cue_cards';
  bool _isGenerating = false;
  String _activeQuestion = '';
  String? _answerError;
  bool _profileSynced = false;
  String? _syncedProfileName;

  final List<MobileTranscriptItem> _transcripts = <MobileTranscriptItem>[];
  MobileTranscriptItem? _interimTranscript;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _channelSub;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  int _reconnectAttempts = 0;
  bool _hasConnectedInSession = false;
  bool _manualDisconnect = false;
  bool _disposed = false;

  CuevoSyncService({
    StorageService? storageService,
    http.Client? httpClient,
  })  : _storage = storageService,
        _injectedHttpClient = httpClient {
    if (_storage != null) {
      _config = _storage.loadCuevoConfig();
    }
  }

  Stream<CuevoSyncEvent> get events => _eventController.stream;
  CuevoConnectionState get state => _state;
  CuevoConnectionConfig get config => _config;
  String? get lastError => _lastError;
  String get statusMessage => _statusMessage;
  String get latestTitle => _latestTitle;
  String get latestContent => _latestContent;
  bool get hasLiveContent => _latestContent.trim().isNotEmpty;

  bool get pcListening => _pcListening;
  String get activeFormat => _activeFormat;
  bool get isGenerating => _isGenerating;
  String get activeQuestion => _activeQuestion;
  String? get answerError => _answerError;
  bool get profileSynced => _profileSynced;
  String? get syncedProfileName => _syncedProfileName;
  List<MobileTranscriptItem> get transcripts =>
      List<MobileTranscriptItem>.unmodifiable(_transcripts);
  MobileTranscriptItem? get interimTranscript => _interimTranscript;

  http.Client _acquireHttpClient() => _injectedHttpClient ?? http.Client();

  Future<void> autoReconnectIfConfigured() async {
    if (_config.host.trim().isNotEmpty &&
        (_config.deviceToken.trim().isNotEmpty ||
            _config.pin.trim().isNotEmpty)) {
      await connect(
        host: _config.host,
        port: _config.port,
        pin: _config.pin,
        token: _config.deviceToken,
      );
    }
  }

  String _classifyNetworkError(Object err, String host, int port) {
    final raw = err.toString().toLowerCase();
    if (err is TimeoutException || raw.contains('timed out')) {
      return 'Connection timed out reaching $host:$port — confirm both devices are on the same Wi-Fi and Windows Firewall allows Cuevo (port $port).';
    }
    if (raw.contains('no route to host') ||
        raw.contains('operation not permitted') ||
        raw.contains('network is unreachable') ||
        raw.contains('local network')) {
      if (!kIsWeb && Platform.isIOS) {
        return 'iOS Local Network access may be blocked — allow Cuevo in iOS Settings → Privacy & Security → Local Network, then retry.';
      }
      return 'No route to $host:$port — verify phone and PC are on the same Wi-Fi subnet (switch adapter on PC QR screen if using VPN/WSL).';
    }
    if (raw.contains('connection refused')) {
      return 'PC refused connection on $host:$port — make sure Cuevo Desktop is running on that IP.';
    }
    if (raw.contains('failed host lookup') || raw.contains('socketexception')) {
      return 'Unable to reach $host:$port — check IP address and local Wi-Fi connection.';
    }
    return 'Unable to reach $host:$port ($err)';
  }

  Future<ConnectionTestResult> testConnection({
    required String host,
    int port = 8765,
    String pin = '',
    String token = '',
    bool updateUiState = true,
  }) async {
    final cleanHost = host.trim();
    final cleanPin = pin.trim();
    final cleanToken = token.trim();

    if (cleanHost.isEmpty) {
      return const ConnectionTestResult(
        ok: false,
        reachable: false,
        authenticated: false,
        summary: 'Enter your PC LAN IP address first.',
      );
    }

    if (updateUiState) {
      _lastError = null;
      _statusMessage = 'Checking $cleanHost:$port...';
      _setState(CuevoConnectionState.testing);
    }

    final client = _acquireHttpClient();
    final ownsClient = _injectedHttpClient == null;
    final sw = Stopwatch()..start();

    try {
      final healthUri = Uri(
        scheme: 'http',
        host: cleanHost,
        port: port,
        path: '/api/health',
      );

      http.Response healthResp;
      try {
        healthResp = await client
            .get(healthUri)
            .timeout(const Duration(seconds: 4));
      } catch (firstErr) {
        // On iOS, the very first LAN request triggers the Local Network dialog
        // and immediately throws "No route to host" while awaiting permission.
        final msg = firstErr.toString().toLowerCase();
        if (msg.contains('no route') ||
            msg.contains('not permitted') ||
            msg.contains('host')) {
          await Future<void>.delayed(const Duration(milliseconds: 1200));
          healthResp = await client
              .get(healthUri)
              .timeout(const Duration(seconds: 4));
        } else {
          rethrow;
        }
      }

      sw.stop();
      if (healthResp.statusCode != 200) {
        final summary =
            'PC responded with HTTP ${healthResp.statusCode} at $cleanHost:$port.';
        if (updateUiState) {
          _lastError = summary;
          _statusMessage = summary;
          _setState(CuevoConnectionState.error);
        }
        return ConnectionTestResult(
          ok: false,
          reachable: true,
          authenticated: false,
          latencyMs: sw.elapsedMilliseconds,
          summary: summary,
          hint: 'Confirm Cuevo PC Desktop backend is active on port $port.',
        );
      }

      if (cleanPin.isNotEmpty || cleanToken.isNotEmpty) {
        final verifyUri = Uri(
          scheme: 'http',
          host: cleanHost,
          port: port,
          path: '/api/pairing/verify',
        );
        final verifyResp = await client
            .post(
              verifyUri,
              headers: const <String, String>{
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                if (cleanPin.isNotEmpty) 'pin': cleanPin,
                if (cleanToken.isNotEmpty) 'token': cleanToken,
              }),
            )
            .timeout(const Duration(seconds: 4));

        if (verifyResp.statusCode == 401) {
          const summary = 'PC reachable, but the 4-digit PIN is invalid or expired.';
          if (updateUiState) {
            _lastError = summary;
            _statusMessage = summary;
            _setState(CuevoConnectionState.error);
          }
          return ConnectionTestResult(
            ok: false,
            reachable: true,
            authenticated: false,
            latencyMs: sw.elapsedMilliseconds,
            summary: summary,
            hint: 'Check the live 4-digit PIN on Cuevo PC or scan a fresh QR code.',
          );
        }
      }

      final okMsg =
          'PC reachable at $cleanHost:$port (${sw.elapsedMilliseconds}ms)';
      if (updateUiState) {
        _lastError = null;
        _statusMessage = okMsg;
        _setState(CuevoConnectionState.disconnected);
      }
      return ConnectionTestResult(
        ok: true,
        reachable: true,
        authenticated: cleanPin.isNotEmpty || cleanToken.isNotEmpty,
        latencyMs: sw.elapsedMilliseconds,
        summary: okMsg,
      );
    } catch (err) {
      sw.stop();
      final detail = _classifyNetworkError(err, cleanHost, port);
      if (updateUiState) {
        _lastError = detail;
        _statusMessage = detail;
        _setState(CuevoConnectionState.error);
      }
      return ConnectionTestResult(
        ok: false,
        reachable: false,
        authenticated: false,
        latencyMs: sw.elapsedMilliseconds,
        summary: detail,
        hint: 'Use the LAN IP adapter dropdown on Cuevo PC if multiple adapters exist.',
      );
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<void> connect({
    required String host,
    int port = 8765,
    String pin = '',
    String token = '',
  }) async {
    final cleanHost = host.trim();
    final cleanPin = pin.trim();
    final cleanToken = token.trim();
    if (cleanHost.isEmpty || (cleanPin.isEmpty && cleanToken.isEmpty)) {
      _lastError = 'Enter PC IP address and 4-digit PIN.';
      _statusMessage = _lastError!;
      _setState(CuevoConnectionState.error);
      return;
    }

    _manualDisconnect = false;
    _hasConnectedInSession = false;
    _reconnectAttempts = 0;
    _reconnectTimer?.cancel();
    _lastError = null;
    _profileSynced = false;
    _statusMessage = 'Connecting to $cleanHost:$port...';

    _config = CuevoConnectionConfig(
      host: cleanHost,
      port: port,
      pin: cleanPin,
      deviceToken: cleanToken,
    );
    await _storage?.saveCuevoConfig(_config);

    // Pre-flight HTTP check prevents getting trapped in silent reconnect loops
    // on initial setup or invalid PIN / blocked Local Network permission.
    _setState(CuevoConnectionState.connecting);
    final check = await testConnection(
      host: cleanHost,
      port: port,
      pin: cleanPin,
      token: cleanToken,
      updateUiState: false,
    );
    if (_disposed || _manualDisconnect) {
      return;
    }
    if (!check.ok) {
      // If saved device token went stale but user also has PIN, clear token & retry once.
      if (check.reachable &&
          !check.authenticated &&
          cleanToken.isNotEmpty &&
          cleanPin.isNotEmpty) {
        _config = _config.copyWith(deviceToken: '');
        await _storage?.saveCuevoConfig(_config);
      } else {
        _lastError = check.summary;
        _statusMessage = check.summary;
        _setState(CuevoConnectionState.error);
        return;
      }
    }

    await _openSocket(isReconnect: false);
  }

  Future<void> _openSocket({required bool isReconnect}) async {
    await _closeSocketOnly();
    if (_disposed || _manualDisconnect) {
      return;
    }

    _statusMessage = isReconnect
        ? 'Reconnecting to ${_config.host}:${_config.port} (attempt ${_reconnectAttempts + 1})...'
        : 'Opening sync channel on ${_config.host}:${_config.port}...';
    _setState(
      isReconnect
          ? CuevoConnectionState.reconnecting
          : CuevoConnectionState.connecting,
    );

    final query = <String, String>{};
    if (_config.deviceToken.isNotEmpty) {
      query['token'] = _config.deviceToken;
    }
    if (_config.pin.isNotEmpty) {
      query['pin'] = _config.pin;
    }

    final uri = Uri(
      scheme: 'ws',
      host: _config.host,
      port: _config.port,
      path: '/ws/mobile',
      queryParameters: query,
    );

    try {
      final rawSocket = await WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 6));
      final channel = IOWebSocketChannel(rawSocket);
      _channel = channel;

      _reconnectAttempts = 0;
      _hasConnectedInSession = true;
      _lastError = null;
      _statusMessage = 'Connected to ${_config.host}:${_config.port}';
      _setState(CuevoConnectionState.connected);

      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        sendJson(<String, dynamic>{'type': 'ping'});
      });

      _channelSub = channel.stream.listen(
        _handleMessage,
        onError: (Object err) {
          _lastError = _classifyNetworkError(err, _config.host, _config.port);
          _statusMessage = _lastError!;
          _handleDisconnect();
        },
        onDone: () {
          if (_channel?.closeCode == 4001) {
            _lastError = 'Invalid or expired pairing PIN.';
            _statusMessage = _lastError!;
            _manualDisconnect = true;
            _hasConnectedInSession = false;
            _config = _config.copyWith(deviceToken: '');
            _storage?.saveCuevoConfig(_config);
            _setState(CuevoConnectionState.error);
            return;
          }
          _handleDisconnect();
        },
        cancelOnError: true,
      );
    } catch (err) {
      final detail = _classifyNetworkError(err, _config.host, _config.port);
      _lastError = detail;
      _statusMessage = detail;
      _handleDisconnect();
    }
  }

  void sendJson(Map<String, dynamic> payload) {
    final ch = _channel;
    if (ch == null) {
      return;
    }
    try {
      ch.sink.add(jsonEncode(payload));
    } catch (_) {
      // Ignore transient send errors; onDone will handle reconnect.
    }
  }

  Future<void> syncProfile(MobileInterviewProfile profile) async {
    sendJson(profile.toSyncPayload());
  }

  Future<void> syncAiSettings(MobileAiSettings aiSettings) async {
    sendJson(aiSettings.toSyncPayload());
  }

  void triggerAnswer({
    String action = 'generate',
    String? format,
    String? question,
  }) {
    sendJson(<String, dynamic>{
      'type': action,
      'format': ?format,
      if (question != null && question.trim().isNotEmpty)
        'question': question.trim(),
    });
  }

  void clearAnswer() {
    _isGenerating = false;
    _answerError = null;
    _latestContent = '';
    sendJson(const <String, dynamic>{'type': 'clear'});
    notifyListeners();
  }

  void setAnswerFormat(String format) {
    _activeFormat = format;
    sendJson(<String, dynamic>{'type': 'set_format', 'format': format});
    notifyListeners();
  }

  void setPcListening(bool listen) {
    sendJson(<String, dynamic>{
      'type': listen ? 'start_audio' : 'stop_audio',
    });
  }

  void _autoPushStoredProfileAndSettings() {
    final storage = _storage;
    if (storage == null) {
      return;
    }
    final profile = storage.loadInterviewProfile();
    if (profile.hasContent) {
      _activeFormat = profile.defaultAnswerFormat;
      syncProfile(profile);
    }
    final ai = storage.loadAiSettings();
    syncAiSettings(ai);
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) {
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return;
      }
      final msg = Map<String, dynamic>.from(decoded);
      final type = msg['type'] as String? ?? '';

      switch (type) {
        case 'paired':
          final token = msg['device_token'] as String? ?? '';
          if (token.isNotEmpty) {
            _config = _config.copyWith(deviceToken: token);
            _storage?.saveCuevoConfig(_config);
          }
          _pcListening = msg['listening'] as bool? ?? false;
          _activeFormat = msg['answer_format'] as String? ?? _activeFormat;
          _syncedProfileName = msg['active_profile_name'] as String?;
          final initialTr = msg['transcript'];
          if (initialTr is List) {
            _transcripts
              ..clear()
              ..addAll(
                initialTr.whereType<Map>().map(
                      (m) => MobileTranscriptItem(
                        id: m['id']?.toString() ?? '',
                        text: m['text']?.toString() ?? '',
                        isFinal: m['is_final'] as bool? ?? true,
                        timestamp: m['timestamp']?.toString() ?? '',
                      ),
                    ),
              );
          }
          final mode = msg['mode'] as String? ?? 'interview';
          if (mode == 'script' && msg['active_script'] is Map) {
            final scriptMap = Map<String, dynamic>.from(
              msg['active_script'] as Map,
            );
            final title = scriptMap['title'] as String? ?? 'Studio Script';
            final content = scriptMap['content'] as String? ?? '';
            if (content.trim().isNotEmpty) {
              _latestTitle = title;
              _latestContent = content;
              _eventController.add(
                CuevoScriptPushEvent(title: title, content: content),
              );
            }
          } else if (msg['active_answer'] is Map) {
            final ansMap = Map<String, dynamic>.from(
              msg['active_answer'] as Map,
            );
            final text = (ansMap['teleprompter_text'] as String?) ??
                (ansMap['text'] as String?) ??
                '';
            final question =
                ansMap['question'] as String? ?? 'Cuevo Live Answer';
            _activeQuestion = question;
            if (text.trim().isNotEmpty) {
              _latestTitle = question;
              _latestContent = text;
              _eventController.add(
                CuevoAnswerDoneEvent(
                  id: ansMap['id'] as String? ?? 'synced',
                  question: question,
                  text: text,
                ),
              );
            }
          }
          _autoPushStoredProfileAndSettings();
          notifyListeners();

        case 'status':
          final data = msg['data'];
          if (data is Map) {
            _pcListening = data['listening'] as bool? ?? _pcListening;
            _activeFormat = data['answer_format'] as String? ?? _activeFormat;
            _syncedProfileName =
                data['active_profile_name'] as String? ?? _syncedProfileName;
            notifyListeners();
          }

        case 'profile_synced':
          _profileSynced = true;
          _syncedProfileName = msg['name'] as String?;
          notifyListeners();

        case 'transcript':
          final rawItem = msg['item'];
          if (rawItem is Map) {
            final item = MobileTranscriptItem(
              id: rawItem['id']?.toString() ?? '',
              text: rawItem['text']?.toString() ?? '',
              isFinal: rawItem['is_final'] as bool? ?? true,
              timestamp: rawItem['timestamp']?.toString() ?? '',
            );
            if (item.text.trim().isNotEmpty) {
              if (item.isFinal) {
                _interimTranscript = null;
                _transcripts.add(item);
                if (_transcripts.length > 40) {
                  _transcripts.removeRange(0, _transcripts.length - 40);
                }
              } else {
                _interimTranscript = item;
              }
              notifyListeners();
            }
          }

        case 'transcript_clear':
          _transcripts.clear();
          _interimTranscript = null;
          notifyListeners();

        case 'answer_start':
          final id = msg['id'] as String? ?? '';
          final question = msg['question'] as String? ?? 'Cuevo Live Answer';
          final format = msg['format'] as String? ?? 'cue_cards';
          _isGenerating = true;
          _answerError = null;
          _activeQuestion = question;
          _activeFormat = format;
          _latestTitle = question;
          _latestContent = '';
          _eventController.add(
            CuevoAnswerStartEvent(id: id, question: question, format: format),
          );
          notifyListeners();

        case 'answer_delta':
          final id = msg['id'] as String? ?? '';
          final text = (msg['teleprompter_text'] as String?) ??
              (msg['text'] as String?) ??
              '';
          _latestContent = text;
          _eventController.add(CuevoAnswerDeltaEvent(id: id, text: text));
          notifyListeners();

        case 'answer_done':
          final id = msg['id'] as String? ?? '';
          final question = msg['question'] as String? ?? 'Cuevo Live Answer';
          final text = (msg['teleprompter_text'] as String?) ??
              (msg['text'] as String?) ??
              '';
          _isGenerating = false;
          _activeQuestion = question;
          _latestTitle = question;
          _latestContent = text;
          _eventController.add(
            CuevoAnswerDoneEvent(id: id, question: question, text: text),
          );
          notifyListeners();

        case 'answer_error':
          final err = msg['error'] as String? ?? 'Answer generation failed';
          _isGenerating = false;
          _answerError = err;
          _eventController.add(CuevoAnswerErrorEvent(err));
          notifyListeners();

        case 'answer_clear':
          _isGenerating = false;
          _answerError = null;
          _activeQuestion = '';
          _latestContent = '';
          _eventController.add(const CuevoAnswerClearEvent());
          notifyListeners();

        case 'script_push':
          final title = msg['title'] as String? ?? 'Studio Script';
          final content = msg['content'] as String? ?? '';
          _latestTitle = title;
          _latestContent = content;
          _eventController.add(
            CuevoScriptPushEvent(title: title, content: content),
          );
          notifyListeners();

        case 'notice':
          final notice = msg['message'] as String? ?? '';
          if (notice.isNotEmpty) {
            _eventController.add(CuevoNoticeEvent(notice));
          }
      }
    } catch (_) {
      // Ignore malformed server payload.
    }
  }

  void _handleDisconnect() {
    _pingTimer?.cancel();
    if (_disposed || _manualDisconnect) {
      _setState(CuevoConnectionState.disconnected);
      return;
    }

    // If we have never successfully completed a handshake for this manual attempt,
    // surface the error cleanly instead of trapping the user in "Reconnecting".
    if (!_hasConnectedInSession) {
      _setState(CuevoConnectionState.error);
      return;
    }

    if (_reconnectAttempts >= 6) {
      _lastError ??= 'Lost connection to PC after several retries.';
      _statusMessage = _lastError!;
      _hasConnectedInSession = false;
      _setState(CuevoConnectionState.error);
      return;
    }

    _setState(CuevoConnectionState.reconnecting);
    final delaySecs = math.min(8, 1 << math.min(_reconnectAttempts, 3));
    _reconnectAttempts++;
    _statusMessage =
        'Reconnecting to ${_config.host}:${_config.port} (attempt $_reconnectAttempts)...';
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySecs), () {
      if (!_disposed && !_manualDisconnect) {
        _openSocket(isReconnect: true);
      }
    });
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    _hasConnectedInSession = false;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
    _statusMessage = 'Disconnected from PC';
    _setState(CuevoConnectionState.disconnected);
  }

  Future<void> _closeSocketOnly() async {
    _pingTimer?.cancel();
    await _channelSub?.cancel();
    _channelSub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {
      // Ignore close errors.
    }
    _channel = null;
  }

  void _setState(CuevoConnectionState next) {
    if (_state != next) {
      _state = next;
      if (!_disposed) {
        notifyListeners();
      }
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _channelSub?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
    _eventController.close();
    super.dispose();
  }
}
