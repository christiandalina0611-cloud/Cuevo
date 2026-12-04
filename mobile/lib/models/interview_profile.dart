class MobileInterviewProfile {
  final String personalContext;
  final String targetRole;
  final String resumeText;
  final String resumeFileName;
  final String extraNotes;
  final String tone;
  final String defaultAnswerFormat;

  const MobileInterviewProfile({
    this.personalContext = '',
    this.targetRole = '',
    this.resumeText = '',
    this.resumeFileName = '',
    this.extraNotes = '',
    this.tone = 'technical',
    this.defaultAnswerFormat = 'cue_cards',
  });

  bool get hasContent =>
      personalContext.trim().isNotEmpty ||
      targetRole.trim().isNotEmpty ||
      resumeText.trim().isNotEmpty ||
      extraNotes.trim().isNotEmpty;

  MobileInterviewProfile copyWith({
    String? personalContext,
    String? targetRole,
    String? resumeText,
    String? resumeFileName,
    String? extraNotes,
    String? tone,
    String? defaultAnswerFormat,
  }) {
    return MobileInterviewProfile(
      personalContext: personalContext ?? this.personalContext,
      targetRole: targetRole ?? this.targetRole,
      resumeText: resumeText ?? this.resumeText,
      resumeFileName: resumeFileName ?? this.resumeFileName,
      extraNotes: extraNotes ?? this.extraNotes,
      tone: tone ?? this.tone,
      defaultAnswerFormat: defaultAnswerFormat ?? this.defaultAnswerFormat,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'personalContext': personalContext,
      'targetRole': targetRole,
      'resumeText': resumeText,
      'resumeFileName': resumeFileName,
      'extraNotes': extraNotes,
      'tone': tone,
      'defaultAnswerFormat': defaultAnswerFormat,
    };
  }

  factory MobileInterviewProfile.fromJson(Map<String, dynamic> json) {
    return MobileInterviewProfile(
      personalContext: json['personalContext'] as String? ?? '',
      targetRole: json['targetRole'] as String? ?? '',
      resumeText: json['resumeText'] as String? ?? '',
      resumeFileName: json['resumeFileName'] as String? ?? '',
      extraNotes: json['extraNotes'] as String? ?? '',
      tone: json['tone'] as String? ?? 'technical',
      defaultAnswerFormat:
          json['defaultAnswerFormat'] as String? ?? 'cue_cards',
    );
  }

  Map<String, dynamic> toSyncPayload() {
    return <String, dynamic>{
      'type': 'sync_profile',
      'name': targetRole.trim().isNotEmpty ? targetRole.trim() : 'Phone Profile',
      'personal_context': personalContext,
      'target_role': targetRole,
      'jd_text': targetRole,
      'resume_text': resumeText,
      'extra_notes': extraNotes,
      'talking_points': extraNotes,
      'tone': tone,
      'default_answer_format': defaultAnswerFormat,
    };
  }
}

class MobileAiSettings {
  final String llmProvider; // 'gemini' | 'openai_compatible'
  final String geminiApiKey;
  final String geminiModel;
  final String openaiApiKey;
  final String openaiBaseUrl;
  final String openaiModel;
  final String sttProvider; // 'faster_whisper' | 'deepgram'
  final String deepgramApiKey;

  const MobileAiSettings({
    this.llmProvider = 'gemini',
    this.geminiApiKey = '',
    this.geminiModel = 'gemini-2.5-flash',
    this.openaiApiKey = '',
    this.openaiBaseUrl = '',
    this.openaiModel = 'gpt-4o-mini',
    this.sttProvider = 'faster_whisper',
    this.deepgramApiKey = '',
  });

  bool get hasActiveApiKey {
    if (llmProvider == 'openai_compatible') {
      return openaiApiKey.trim().isNotEmpty;
    }
    return geminiApiKey.trim().isNotEmpty;
  }

  MobileAiSettings copyWith({
    String? llmProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? openaiApiKey,
    String? openaiBaseUrl,
    String? openaiModel,
    String? sttProvider,
    String? deepgramApiKey,
  }) {
    return MobileAiSettings(
      llmProvider: llmProvider ?? this.llmProvider,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiModel: geminiModel ?? this.geminiModel,
      openaiApiKey: openaiApiKey ?? this.openaiApiKey,
      openaiBaseUrl: openaiBaseUrl ?? this.openaiBaseUrl,
      openaiModel: openaiModel ?? this.openaiModel,
      sttProvider: sttProvider ?? this.sttProvider,
      deepgramApiKey: deepgramApiKey ?? this.deepgramApiKey,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'llmProvider': llmProvider,
      'geminiApiKey': geminiApiKey,
      'geminiModel': geminiModel,
      'openaiApiKey': openaiApiKey,
      'openaiBaseUrl': openaiBaseUrl,
      'openaiModel': openaiModel,
      'sttProvider': sttProvider,
      'deepgramApiKey': deepgramApiKey,
    };
  }

  factory MobileAiSettings.fromJson(Map<String, dynamic> json) {
    return MobileAiSettings(
      llmProvider: json['llmProvider'] as String? ?? 'gemini',
      geminiApiKey: json['geminiApiKey'] as String? ?? '',
      geminiModel: json['geminiModel'] as String? ?? 'gemini-2.5-flash',
      openaiApiKey: json['openaiApiKey'] as String? ?? '',
      openaiBaseUrl: json['openaiBaseUrl'] as String? ?? '',
      openaiModel: json['openaiModel'] as String? ?? 'gpt-4o-mini',
      sttProvider: json['sttProvider'] as String? ?? 'faster_whisper',
      deepgramApiKey: json['deepgramApiKey'] as String? ?? '',
    );
  }

  Map<String, dynamic> toSyncPayload() {
    final map = <String, dynamic>{
      'type': 'sync_settings',
      'llm_provider': llmProvider,
      'gemini_model': geminiModel.trim().isEmpty
          ? 'gemini-2.5-flash'
          : geminiModel.trim(),
      'openai_base_url': openaiBaseUrl.trim(),
      'openai_model': openaiModel.trim().isEmpty
          ? 'gpt-4o-mini'
          : openaiModel.trim(),
      'stt_provider': sttProvider,
    };
    if (geminiApiKey.trim().isNotEmpty) {
      map['gemini_api_key'] = geminiApiKey.trim();
    }
    if (openaiApiKey.trim().isNotEmpty) {
      map['openai_api_key'] = openaiApiKey.trim();
    }
    if (deepgramApiKey.trim().isNotEmpty) {
      map['deepgram_api_key'] = deepgramApiKey.trim();
    }
    return map;
  }
}
