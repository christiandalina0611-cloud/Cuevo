import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/interview_profile.dart';
import '../services/cuevo_sync_service.dart';
import '../services/document_picker_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

class ProfileSetupScreen extends StatefulWidget {
  final StorageService storageService;
  final CuevoSyncService syncService;

  const ProfileSetupScreen({
    super.key,
    required this.storageService,
    required this.syncService,
  });

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  static const List<({String id, String label})> _tones =
      <({String id, String label})>[
    (id: 'technical', label: 'Technical'),
    (id: 'behavioral_star', label: 'Behavioral / STAR'),
    (id: 'concise_executive', label: 'Concise Executive'),
    (id: 'conversational', label: 'Conversational'),
  ];

  late final TextEditingController _personalController;
  late final TextEditingController _targetRoleController;
  late final TextEditingController _resumeController;
  late final TextEditingController _extraNotesController;

  late final TextEditingController _geminiKeyController;
  late final TextEditingController _geminiModelController;
  late final TextEditingController _openaiKeyController;
  late final TextEditingController _openaiBaseUrlController;
  late final TextEditingController _openaiModelController;
  late final TextEditingController _deepgramKeyController;

  String _tone = 'technical';
  String _defaultFormat = 'cue_cards';
  String _llmProvider = 'gemini';
  String _sttProvider = 'faster_whisper';
  String _resumeFileName = '';
  bool _saving = false;
  bool _importingDoc = false;

  @override
  void initState() {
    super.initState();
    final profile = widget.storageService.loadInterviewProfile();
    final ai = widget.storageService.loadAiSettings();

    _personalController = TextEditingController(text: profile.personalContext);
    _targetRoleController = TextEditingController(text: profile.targetRole);
    _resumeController = TextEditingController(text: profile.resumeText);
    _extraNotesController = TextEditingController(text: profile.extraNotes);

    _tone = profile.tone;
    _defaultFormat = profile.defaultAnswerFormat;
    _resumeFileName = profile.resumeFileName;

    _llmProvider = ai.llmProvider;
    _sttProvider = ai.sttProvider;
    _geminiKeyController = TextEditingController(text: ai.geminiApiKey);
    _geminiModelController = TextEditingController(text: ai.geminiModel);
    _openaiKeyController = TextEditingController(text: ai.openaiApiKey);
    _openaiBaseUrlController = TextEditingController(text: ai.openaiBaseUrl);
    _openaiModelController = TextEditingController(text: ai.openaiModel);
    _deepgramKeyController = TextEditingController(text: ai.deepgramApiKey);
  }

  @override
  void dispose() {
    _personalController.dispose();
    _targetRoleController.dispose();
    _resumeController.dispose();
    _extraNotesController.dispose();
    _geminiKeyController.dispose();
    _geminiModelController.dispose();
    _openaiKeyController.dispose();
    _openaiBaseUrlController.dispose();
    _openaiModelController.dispose();
    _deepgramKeyController.dispose();
    super.dispose();
  }

  Future<void> _pickResumeDocument() async {
    setState(() => _importingDoc = true);
    try {
      final cfg = widget.syncService.config;
      final picked = await DocumentPickerService.pickResumeDocument(
        host: widget.syncService.state.isConnected ? cfg.host : null,
        port: cfg.port,
      );
      if (!mounted || picked == null) {
        return;
      }
      setState(() {
        _resumeFileName = picked.filename;
        _resumeController.text = picked.text;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Loaded ${picked.filename} (${picked.text.length} chars)'),
        ),
      );
    } on DocumentPickerException catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err.message)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _importingDoc = false);
      }
    }
  }

  Future<void> _pasteResumeFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) {
      return;
    }
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty.')),
      );
      return;
    }
    setState(() {
      _resumeFileName = 'Pasted from clipboard';
      _resumeController.text = text;
    });
  }

  Future<void> _saveAll() async {
    setState(() => _saving = true);
    try {
      final profile = MobileInterviewProfile(
        personalContext: _personalController.text.trim(),
        targetRole: _targetRoleController.text.trim(),
        resumeText: _resumeController.text.trim(),
        resumeFileName: _resumeFileName,
        extraNotes: _extraNotesController.text.trim(),
        tone: _tone,
        defaultAnswerFormat: _defaultFormat,
      );

      final ai = MobileAiSettings(
        llmProvider: _llmProvider,
        geminiApiKey: _geminiKeyController.text.trim(),
        geminiModel: _geminiModelController.text.trim().isEmpty
            ? 'gemini-2.5-flash'
            : _geminiModelController.text.trim(),
        openaiApiKey: _openaiKeyController.text.trim(),
        openaiBaseUrl: _openaiBaseUrlController.text.trim(),
        openaiModel: _openaiModelController.text.trim().isEmpty
            ? 'gpt-4o-mini'
            : _openaiModelController.text.trim(),
        sttProvider: _sttProvider,
        deepgramApiKey: _deepgramKeyController.text.trim(),
      );

      await widget.storageService.saveInterviewProfile(profile);
      await widget.storageService.saveAiSettings(ai);

      final isPaired = widget.syncService.state.isConnected;
      if (isPaired) {
        await widget.syncService.syncProfile(profile);
        await widget.syncService.syncAiSettings(ai);
      }

      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isPaired
                ? 'Saved & synced profile/settings to Cuevo PC.'
                : 'Profile & AI settings saved on this phone.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPaired = widget.syncService.state.isConnected;

    return Scaffold(
      appBar: AppBar(
        leadingWidth: 58,
        leading: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Center(
            child: Material(
              color: AppTheme.surfaceElevated,
              shape: const CircleBorder(
                side: BorderSide(color: AppTheme.hairline),
              ),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(context).pop(),
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    size: 16,
                    color: AppTheme.inkPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
        title: const Text(
          'Profile & AI Setup',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: FilledButton(
              onPressed: _saving ? null : _saveAll,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: Text(_saving ? 'Saving...' : 'Save'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 36),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isPaired
                    ? AppTheme.accentMint.withValues(alpha: 0.12)
                    : AppTheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isPaired
                      ? AppTheme.accentMint.withValues(alpha: 0.35)
                      : AppTheme.hairline,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    isPaired ? Icons.sync_rounded : Icons.smartphone_rounded,
                    color: isPaired ? AppTheme.accentMint : AppTheme.accentPeach,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isPaired
                          ? 'PC Linked — Saving auto-syncs your context & API settings to Cuevo Desktop.'
                          : 'Stored locally on your phone. Auto-syncs to PC when paired.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.inkPrimary,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            _SectionCard(
              title: 'Interview Context',
              subtitle: 'Grounds AI answers in your authentic experience',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _targetRoleController,
                    maxLines: 2,
                    decoration: _inputDecoration(
                      'Target Job Role / Description',
                      hint: 'e.g., Staff Backend Engineer at Stripe — distributed payments & low latency',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _personalController,
                    maxLines: 3,
                    decoration: _inputDecoration(
                      'Personal / Background Context',
                      hint: 'Your years of experience, domain focus, leadership scope...',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Resume',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.inkPrimary,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _importingDoc ? null : _pickResumeDocument,
                        icon: Icon(
                          _importingDoc
                              ? Icons.hourglass_top_rounded
                              : Icons.upload_file_rounded,
                          size: 16,
                          color: AppTheme.accentPeach,
                        ),
                        label: Text(
                          _importingDoc ? 'Reading...' : '.pdf / .md / .txt',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _pasteResumeFromClipboard,
                        icon: const Icon(
                          Icons.content_paste_rounded,
                          size: 15,
                          color: AppTheme.accentMint,
                        ),
                        label: const Text('Paste', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  if (_resumeFileName.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'File: $_resumeFileName',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.accentMint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: _resumeController,
                    maxLines: 5,
                    decoration: _inputDecoration(
                      'Resume Text',
                      hint: 'Paste your resume highlights or upload a file above...',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _extraNotesController,
                    maxLines: 3,
                    decoration: _inputDecoration(
                      'Extra Notes & Key Talking Points',
                      hint: 'Metrics, STAR stories, or specific points to emphasize...',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _SectionCard(
              title: 'Answer Style & Tone',
              subtitle: 'Controls how Cuevo structures your teleprompter cues',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in _tones)
                        ChoiceChip(
                          label: Text(t.label),
                          selected: _tone == t.id,
                          selectedColor: AppTheme.accentPeach,
                          backgroundColor: AppTheme.surfaceElevated,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _tone == t.id
                                ? AppTheme.accentOnPeach
                                : AppTheme.inkMuted,
                          ),
                          side: BorderSide(
                            color: _tone == t.id
                                ? AppTheme.accentPeach
                                : AppTheme.hairline,
                          ),
                          onSelected: (_) => setState(() => _tone = t.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Default Delivery Format',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _SegmentChoice(
                          label: 'Cue Cards',
                          selected: _defaultFormat == 'cue_cards',
                          onTap: () => setState(() => _defaultFormat = 'cue_cards'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SegmentChoice(
                          label: 'Natural Flow',
                          selected: _defaultFormat == 'natural_flow',
                          onTap: () =>
                              setState(() => _defaultFormat = 'natural_flow'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _SectionCard(
              title: 'AI Provider & API Settings',
              subtitle: 'Used both standalone on phone and synced to PC',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _SegmentChoice(
                          label: 'Google Gemini',
                          selected: _llmProvider == 'gemini',
                          onTap: () => setState(() => _llmProvider = 'gemini'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SegmentChoice(
                          label: 'OpenAI-Compatible',
                          selected: _llmProvider == 'openai_compatible',
                          onTap: () => setState(
                            () => _llmProvider = 'openai_compatible',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_llmProvider == 'gemini') ...[
                    TextField(
                      controller: _geminiKeyController,
                      obscureText: true,
                      decoration: _inputDecoration('Gemini API Key'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _geminiModelController,
                      decoration: _inputDecoration(
                        'Gemini Model',
                        hint: 'gemini-2.5-flash',
                      ),
                    ),
                  ] else ...[
                    TextField(
                      controller: _openaiKeyController,
                      obscureText: true,
                      decoration: _inputDecoration('API Key'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _openaiBaseUrlController,
                      decoration: _inputDecoration(
                        'Base URL (optional)',
                        hint: 'https://api.openai.com/v1',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _openaiModelController,
                      decoration: _inputDecoration(
                        'Model Name',
                        hint: 'gpt-4o-mini',
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  const Text(
                    'PC Speech-to-Text Engine',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _SegmentChoice(
                          label: 'Local Whisper',
                          selected: _sttProvider == 'faster_whisper',
                          onTap: () =>
                              setState(() => _sttProvider = 'faster_whisper'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SegmentChoice(
                          label: 'Deepgram WS',
                          selected: _sttProvider == 'deepgram',
                          onTap: () =>
                              setState(() => _sttProvider = 'deepgram'),
                        ),
                      ),
                    ],
                  ),
                  if (_sttProvider == 'deepgram') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _deepgramKeyController,
                      obscureText: true,
                      decoration: _inputDecoration('Deepgram API Key'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            FilledButton.icon(
              onPressed: _saving ? null : _saveAll,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              icon: const Icon(Icons.check_rounded),
              label: Text(
                isPaired ? 'Save & Sync to PC' : 'Save Profile & Settings',
              ),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(color: AppTheme.inkMuted, fontSize: 13),
      hintStyle: TextStyle(
        color: AppTheme.inkMuted.withValues(alpha: 0.55),
        fontSize: 12.5,
      ),
      filled: true,
      fillColor: AppTheme.surfaceElevated,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppTheme.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppTheme.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppTheme.accentPeach),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.inkPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: AppTheme.inkMuted),
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

class _SegmentChoice extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppTheme.accentPeach : AppTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.accentPeach : AppTheme.hairline,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? AppTheme.accentOnPeach : AppTheme.inkMuted,
          ),
        ),
      ),
    );
  }
}
