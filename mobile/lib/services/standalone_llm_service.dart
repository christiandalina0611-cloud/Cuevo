import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/interview_profile.dart';

class StandaloneLlmService {
  final http.Client? _injectedClient;

  const StandaloneLlmService({http.Client? httpClient})
      : _injectedClient = httpClient;

  static String sanitizeForTeleprompter(String text) {
    final lines = <String>[];
    for (final raw in text.split('\n')) {
      var line = raw.trim();
      line = line.replaceAll(RegExp(r'^#{1,6}\s+'), '');
      line = line.replaceAllMapped(
        RegExp(r'\*\*(.*?)\*\*'),
        (m) => m.group(1) ?? '',
      );
      line = line.replaceAllMapped(
        RegExp(r'__(.*?)__'),
        (m) => m.group(1) ?? '',
      );
      line = line.replaceAll('`', '');
      lines.add(line);
    }
    return lines.join('\n').trim();
  }

  static ({String systemPrompt, String userPrompt}) buildPrompt({
    required MobileInterviewProfile profile,
    required String action,
    required String format,
    required String question,
    String currentAnswer = '',
  }) {
    final toneGuidance = switch (profile.tone) {
      'behavioral_star' =>
        'Tone: Behavioral / STAR. Structure around Situation, Task, Action, and Result with clear ownership and measurable impact.',
      'concise_executive' =>
        'Tone: Concise Executive. Lead immediately with bottom-line business impact and stakeholder alignment.',
      'conversational' =>
        'Tone: Conversational & natural. Warm, direct, easy to speak aloud.',
      _ =>
        'Tone: Technical & precise. Highlight architecture trade-offs, system constraints, concrete tools, and measurable outcomes.',
    };

    final formatGuidance = format == 'natural_flow'
        ? 'Format: NATURAL FLOW. Output smooth first-person spoken sentences optimized for a teleprompter. Short paragraphs, NO bullet points, NO markdown formatting, NO stage directions.'
        : 'Format: CUE CARDS. Output exactly 3 concise scannable bullet points starting with "• ". Each bullet max 16 words for quick glancing while speaking.';

    final sysParts = <String>[
      'You are Cuevo, a real-time AI interview copilot speaking directly in the candidate first-person voice.',
      'Ground every claim in the candidate background and resume below. Never fabricate employers or metrics.',
      toneGuidance,
      formatGuidance,
    ];

    if (profile.personalContext.trim().isNotEmpty) {
      sysParts.add(
        'CANDIDATE BACKGROUND:\n${profile.personalContext.trim()}',
      );
    }
    if (profile.resumeText.trim().isNotEmpty) {
      sysParts.add('CANDIDATE RESUME:\n${profile.resumeText.trim()}');
    }
    if (profile.targetRole.trim().isNotEmpty) {
      sysParts.add('TARGET ROLE / JD:\n${profile.targetRole.trim()}');
    }
    if (profile.extraNotes.trim().isNotEmpty) {
      sysParts.add('EXTRA TALKING POINTS:\n${profile.extraNotes.trim()}');
    }

    final cleanQuestion = question.trim().isNotEmpty
        ? question.trim()
        : 'Give a brief, confident overview of your relevant background for this role.';

    final String userPrompt;
    if (action == 'condense' && currentAnswer.trim().isNotEmpty) {
      userPrompt =
          'Question:\n$cleanQuestion\n\nCurrent draft:\n${currentAnswer.trim()}\n\n'
          'Task: Condense into 3 ultra-short punchy cues (max 10 words per line) preserving key facts.';
    } else if (action == 'expand' && currentAnswer.trim().isNotEmpty) {
      userPrompt =
          'Question:\n$cleanQuestion\n\nCurrent draft:\n${currentAnswer.trim()}\n\n'
          'Task: Expand slightly with one concrete metric, example, or trade-off from the candidate background.';
    } else {
      userPrompt =
          'Interviewer prompt:\n$cleanQuestion\n\nAnswer directly in first person with zero preamble.';
    }

    return (
      systemPrompt: sysParts.join('\n\n'),
      userPrompt: userPrompt,
    );
  }

  Future<String> generateAnswer({
    required MobileInterviewProfile profile,
    required MobileAiSettings aiSettings,
    required String action,
    required String format,
    required String question,
    String currentAnswer = '',
  }) async {
    if (!aiSettings.hasActiveApiKey) {
      throw StateError(
        'Add your Gemini or OpenAI API key in Profile Setup, or pair with Cuevo PC.',
      );
    }

    final prompts = buildPrompt(
      profile: profile,
      action: action,
      format: format,
      question: question,
      currentAnswer: currentAnswer,
    );

    final client = _injectedClient ?? http.Client();
    final ownsClient = _injectedClient == null;
    try {
      if (aiSettings.llmProvider == 'openai_compatible') {
        final rawBase = aiSettings.openaiBaseUrl.trim();
        final base = rawBase.isEmpty
            ? 'https://api.openai.com/v1'
            : rawBase.replaceAll(RegExp(r'/+$'), '');
        final uri = Uri.parse('$base/chat/completions');
        final model = aiSettings.openaiModel.trim().isEmpty
            ? 'gpt-4o-mini'
            : aiSettings.openaiModel.trim();

        final resp = await client
            .post(
              uri,
              headers: <String, String>{
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${aiSettings.openaiApiKey.trim()}',
              },
              body: jsonEncode(<String, dynamic>{
                'model': model,
                'temperature': 0.35,
                'messages': <Map<String, String>>[
                  <String, String>{
                    'role': 'system',
                    'content': prompts.systemPrompt,
                  },
                  <String, String>{
                    'role': 'user',
                    'content': prompts.userPrompt,
                  },
                ],
              }),
            )
            .timeout(const Duration(seconds: 25));

        if (resp.statusCode >= 400) {
          throw StateError(
            'OpenAI-compatible API error (${resp.statusCode}): ${resp.body}',
          );
        }
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final choices = decoded['choices'] as List? ?? const <dynamic>[];
        final msg = choices.isNotEmpty
            ? (choices.first as Map)['message'] as Map?
            : null;
        final text = msg?['content']?.toString() ?? '';
        return sanitizeForTeleprompter(text);
      }

      final model = aiSettings.geminiModel.trim().isEmpty
          ? 'gemini-2.5-flash'
          : aiSettings.geminiModel.trim();
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(aiSettings.geminiApiKey.trim())}',
      );

      final resp = await client
          .post(
            uri,
            headers: const <String, String>{'Content-Type': 'application/json'},
            body: jsonEncode(<String, dynamic>{
              'systemInstruction': <String, dynamic>{
                'parts': <Map<String, String>>[
                  <String, String>{'text': prompts.systemPrompt},
                ],
              },
              'contents': <Map<String, dynamic>>[
                <String, dynamic>{
                  'role': 'user',
                  'parts': <Map<String, String>>[
                    <String, String>{'text': prompts.userPrompt},
                  ],
                },
              ],
              'generationConfig': <String, dynamic>{'temperature': 0.35},
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (resp.statusCode >= 400) {
        throw StateError('Gemini API error (${resp.statusCode}): ${resp.body}');
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final candidates = decoded['candidates'] as List? ?? const <dynamic>[];
      final Map? firstCandidate =
          candidates.isNotEmpty ? candidates.first as Map? : null;
      final Map? contentMap = firstCandidate?['content'] as Map?;
      final List? parts = contentMap?['parts'] as List?;
      final text = (parts ?? const <dynamic>[])
          .map((p) => (p as Map)['text']?.toString() ?? '')
          .join('');
      return sanitizeForTeleprompter(text);
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }
}
