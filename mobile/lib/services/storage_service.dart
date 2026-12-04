import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/interview_profile.dart';
import '../models/prompter_settings.dart';
import '../models/script_model.dart';

class StorageService {
  static const String scriptsKey = 'vp_scripts_v1';
  static const String initializedKey = 'vp_initialized_v1';
  static const String settingsKey = 'vp_settings_v1';
  static const String cuevoSyncKey = 'vp_cuevo_sync_v1';
  static const String cuevoProfileKey = 'vp_cuevo_profile_v1';
  static const String cuevoAiSettingsKey = 'vp_cuevo_ai_settings_v1';

  final SharedPreferences _prefs;

  StorageService(this._prefs);

  static Future<StorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  static ScriptModel createSampleScript({DateTime? timestamp}) {
    final now = timestamp ?? DateTime.now();
    return ScriptModel(
      id: 'sample-welcome-script',
      title: 'Welcome to VoicePrompter',
      content:
          'Welcome to VoicePrompter, your smart video teleprompter designed for natural, confident delivery on camera.\n\n'
          'Notice how the script sits right near the top of your screen, close to the front camera lens. Keep your eyes focused on the highlighted reading guide so every take feels like a direct conversation with your audience.\n\n'
          'Speak at your own comfortable pace. VoicePrompter listens in real time, tracks each word as you say it, and glides forward smoothly when you pause, emphasize a point, or naturally rephrase a line. Whenever you want full manual control, switch to Speed or Drag mode right from the studio dock and tap any word to jump straight there.',
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<List<ScriptModel>> loadScripts() async {
    final initialized = _prefs.getBool(initializedKey) ?? false;
    final raw = _prefs.getString(scriptsKey);

    if (!initialized && raw == null) {
      final sample = <ScriptModel>[createSampleScript()];
      await saveScripts(sample);
      await _prefs.setBool(initializedKey, true);
      return sample;
    }

    if (raw == null || raw.isEmpty) {
      if (!initialized) {
        await _prefs.setBool(initializedKey, true);
      }
      return <ScriptModel>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <ScriptModel>[];
      }
      final scripts = decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((item) => ScriptModel.fromJson(Map<String, dynamic>.from(item)))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return scripts;
    } catch (_) {
      return <ScriptModel>[];
    }
  }

  Future<void> saveScripts(List<ScriptModel> scripts) async {
    final sorted = List<ScriptModel>.from(scripts)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final encoded = jsonEncode(sorted.map((s) => s.toJson()).toList());
    await _prefs.setString(scriptsKey, encoded);
    await _prefs.setBool(initializedKey, true);
  }

  Future<List<ScriptModel>> upsertScript(ScriptModel script) async {
    final current = await loadScripts();
    final index = current.indexWhere((item) => item.id == script.id);
    if (index >= 0) {
      current[index] = script;
    } else {
      current.insert(0, script);
    }
    await saveScripts(current);
    return loadScripts();
  }

  Future<List<ScriptModel>> deleteScript(String id) async {
    final current = await loadScripts();
    current.removeWhere((item) => item.id == id);
    await saveScripts(current);
    return current;
  }

  PrompterSettings loadSettings() {
    final raw = _prefs.getString(settingsKey);
    if (raw == null || raw.isEmpty) {
      return const PrompterSettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return PrompterSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Fall back to default settings if corrupted.
    }
    return const PrompterSettings();
  }

  Future<void> saveSettings(PrompterSettings settings) async {
    await _prefs.setString(settingsKey, jsonEncode(settings.toJson()));
  }

  CuevoConnectionConfig loadCuevoConfig() {
    final raw = _prefs.getString(cuevoSyncKey);
    if (raw == null || raw.isEmpty) {
      return const CuevoConnectionConfig();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return CuevoConnectionConfig.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {
      // Ignore malformed stored sync config.
    }
    return const CuevoConnectionConfig();
  }

  Future<void> saveCuevoConfig(CuevoConnectionConfig config) async {
    await _prefs.setString(cuevoSyncKey, jsonEncode(config.toJson()));
  }

  MobileInterviewProfile loadInterviewProfile() {
    final raw = _prefs.getString(cuevoProfileKey);
    if (raw == null || raw.isEmpty) {
      return const MobileInterviewProfile();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return MobileInterviewProfile.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {
      // Ignore malformed stored profile.
    }
    return const MobileInterviewProfile();
  }

  Future<void> saveInterviewProfile(MobileInterviewProfile profile) async {
    await _prefs.setString(cuevoProfileKey, jsonEncode(profile.toJson()));
  }

  MobileAiSettings loadAiSettings() {
    final raw = _prefs.getString(cuevoAiSettingsKey);
    if (raw == null || raw.isEmpty) {
      return const MobileAiSettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return MobileAiSettings.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {
      // Ignore malformed stored AI settings.
    }
    return const MobileAiSettings();
  }

  Future<void> saveAiSettings(MobileAiSettings aiSettings) async {
    await _prefs.setString(cuevoAiSettingsKey, jsonEncode(aiSettings.toJson()));
  }
}

class CuevoConnectionConfig {
  final String host;
  final int port;
  final String pin;
  final String deviceToken;

  const CuevoConnectionConfig({
    this.host = '',
    this.port = 8765,
    this.pin = '',
    this.deviceToken = '',
  });

  bool get hasSavedHost => host.trim().isNotEmpty;

  CuevoConnectionConfig copyWith({
    String? host,
    int? port,
    String? pin,
    String? deviceToken,
  }) {
    return CuevoConnectionConfig(
      host: host ?? this.host,
      port: port ?? this.port,
      pin: pin ?? this.pin,
      deviceToken: deviceToken ?? this.deviceToken,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'host': host,
      'port': port,
      'pin': pin,
      'deviceToken': deviceToken,
    };
  }

  factory CuevoConnectionConfig.fromJson(Map<String, dynamic> json) {
    return CuevoConnectionConfig(
      host: json['host'] as String? ?? '',
      port: (json['port'] as num?)?.toInt() ?? 8765,
      pin: json['pin'] as String? ?? '',
      deviceToken: json['deviceToken'] as String? ?? '',
    );
  }
}
