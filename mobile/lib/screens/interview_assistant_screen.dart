import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/interview_profile.dart';
import '../models/prompter_settings.dart';
import '../services/audio_session_service.dart';
import '../services/cuevo_sync_service.dart';
import '../services/permission_service.dart';
import '../services/phone_webcam_streamer.dart';
import '../services/speech_service.dart';
import '../services/standalone_llm_service.dart';
import '../services/storage_service.dart';
import '../services/voice_scroll_engine.dart';
import '../theme/app_theme.dart';
import '../widgets/teleprompter_overlay.dart';
import 'pair_pc_screen.dart';
import 'profile_setup_screen.dart';

class InterviewAssistantScreen extends StatefulWidget {
  final StorageService storageService;
  final CuevoSyncService syncService;

  const InterviewAssistantScreen({
    super.key,
    required this.storageService,
    required this.syncService,
  });

  @override
  State<InterviewAssistantScreen> createState() =>
      _InterviewAssistantScreenState();
}

class _InterviewAssistantScreenState extends State<InterviewAssistantScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey<TeleprompterOverlayState> _overlayKey =
      GlobalKey<TeleprompterOverlayState>();
  final TextEditingController _questionController = TextEditingController();

  late PrompterSettings _settings;
  late MobileInterviewProfile _profile;
  late MobileAiSettings _aiSettings;
  late VoiceScrollEngine _engine;
  late SpeechService _speechService;
  late final Ticker _manualScrollTicker;
  final PhoneWebcamStreamer _webcamStreamer = PhoneWebcamStreamer();
  final StandaloneLlmService _standaloneLlm = const StandaloneLlmService();

  StreamSubscription<CuevoSyncEvent>? _syncSub;
  CameraController? _cameraController;
  List<CameraDescription> _cameras = <CameraDescription>[];
  StudioPermissionStatus? _permissions;

  String? _activeStreamAnswerId;
  String _answerFormat = 'cue_cards';
  String _currentAnswerRaw = '';
  String _currentQuestion = '';
  bool _isGeneratingLocal = false;
  String? _localError;

  bool _isInitializing = true;
  bool _streamWebcamToPc = false;
  bool _isVoiceTrackingActive = false;
  bool _isListeningLive = false;
  bool _isManualScrolling = false;
  bool _isUserDragging = false;
  bool _showAppearanceControls = false;
  bool _showTranscriptBar = true;
  Duration _lastTickerElapsed = Duration.zero;
  String _lastRecognizedSnippet = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings = widget.storageService.loadSettings();
    _profile = widget.storageService.loadInterviewProfile();
    _aiSettings = widget.storageService.loadAiSettings();
    _answerFormat = widget.syncService.state.isConnected
        ? widget.syncService.activeFormat
        : _profile.defaultAnswerFormat;
    _streamWebcamToPc = widget.syncService.state.isConnected;

    final initialContent = widget.syncService.hasLiveContent
        ? widget.syncService.latestContent
        : '';
    _currentAnswerRaw = initialContent;
    _currentQuestion = widget.syncService.activeQuestion;
    _engine = VoiceScrollEngine(initialContent, lookaheadWindow: 12);

    _speechService = SpeechService()
      ..onWords = _handleRecognizedWords
      ..onSessionRestarted = _handleSpeechSessionRestarted
      ..onListeningChanged = _handleListeningChanged;

    _manualScrollTicker = createTicker(_onManualScrollTick);
    _syncSub = widget.syncService.events.listen(_handleSyncEvent);
    widget.syncService.addListener(_onSyncChanged);
    _webcamStreamer.addListener(_onSyncChanged);

    WakelockPlus.enable();
    _initializeAssistant();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncSub?.cancel();
    widget.syncService.removeListener(_onSyncChanged);
    _webcamStreamer.removeListener(_onSyncChanged);
    _webcamStreamer.dispose();
    _manualScrollTicker.dispose();
    _questionController.dispose();
    _speechService.dispose();
    _cameraController?.dispose();
    _scrollController.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _pauseForBackground();
    } else if (state == AppLifecycleState.resumed) {
      _resumeFromBackground();
    }
  }

  Future<void> _pauseForBackground() async {
    _stopManualAutoScroll();
    await _webcamStreamer.stop();
    await _speechService.stopListening();
    final ctrl = _cameraController;
    _cameraController = null;
    if (mounted) {
      setState(() {});
    }
    await ctrl?.dispose();
  }

  Future<void> _resumeFromBackground() async {
    if (!mounted) {
      return;
    }
    if (_needCameraActive &&
        _permissions?.canRecordVideo == true &&
        _cameraController == null) {
      await _initCameraAndStreamIfWanted();
    }
    if (_settings.scrollMode == ScrollMode.voiceFollow &&
        _isVoiceTrackingActive) {
      await _startVoiceTracking();
    }
  }

  bool get _needCameraActive => !_settings.oledBlackMode || _streamWebcamToPc;

  Future<void> _initializeAssistant() async {
    final perms = await PermissionService.requestStudioPermissions();
    if (!mounted) {
      return;
    }
    setState(() {
      _permissions = perms;
    });

    await AudioSessionService.configureForSimultaneousCapture();
    if (perms.canRecordVideo && _needCameraActive) {
      await _initCameraAndStreamIfWanted();
    }

    if (_settings.scrollMode == ScrollMode.voiceFollow &&
        perms.canUseVoiceFollow) {
      await _startVoiceTracking();
    }

    if (mounted) {
      setState(() {
        _isInitializing = false;
      });
    }
  }

  Future<void> _initCameraAndStreamIfWanted() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        return;
      }
      final preferred = _settings.useFrontCamera
          ? CameraLensDirection.front
          : CameraLensDirection.back;
      final selected = _cameras.firstWhere(
        (c) => c.lensDirection == preferred,
        orElse: () => _cameras.first,
      );

      // Video-only controller (enableAudio: false) so phone mic stays dedicated to SpeechService!
      final controller = CameraController(
        selected,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: !kIsWeb && Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      await AudioSessionService.configureForSimultaneousCapture();

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
      });

      if (_streamWebcamToPc && widget.syncService.state.isConnected) {
        await _webcamStreamer.start(
          controller: controller,
          config: widget.syncService.config,
          mirror: _settings.useFrontCamera,
        );
      }
    } catch (_) {
      // Non-blocking: assistant cues still work even if camera is busy.
    }
  }

  Future<void> _togglePcCamStream() async {
    if (!widget.syncService.state.isConnected) {
      await _openPairPc();
      return;
    }

    final next = !_streamWebcamToPc;
    setState(() => _streamWebcamToPc = next);

    if (!next) {
      await _webcamStreamer.stop();
      return;
    }

    if (_cameraController == null) {
      await _initCameraAndStreamIfWanted();
    } else if (_cameraController!.value.isInitialized) {
      await _webcamStreamer.start(
        controller: _cameraController!,
        config: widget.syncService.config,
        mirror: _settings.useFrontCamera,
      );
    }
  }

  Future<void> _startVoiceTracking() async {
    if (_permissions != null && !_permissions!.canUseVoiceFollow) {
      return;
    }
    await AudioSessionService.configureForSimultaneousCapture();
    _engine.resetSpeechSession();
    setState(() => _isVoiceTrackingActive = true);
    final ok = await _speechService.startListening();
    if (!ok && mounted) {
      setState(() => _isVoiceTrackingActive = _speechService.isListening);
    }
  }

  Future<void> _pauseVoiceTracking() async {
    await _speechService.stopListening();
    if (mounted) {
      setState(() {
        _isVoiceTrackingActive = false;
        _isListeningLive = false;
      });
    }
  }

  void _handleSpeechSessionRestarted() {
    _engine.resetSpeechSession();
  }

  void _handleListeningChanged(bool listening) {
    if (mounted) {
      setState(() => _isListeningLive = listening);
    }
  }

  void _handleRecognizedWords(String words, bool isFinal) {
    if (!mounted || _settings.scrollMode != ScrollMode.voiceFollow) {
      return;
    }
    final prev = _engine.currentIndex;
    final next = _engine.processRecognizedText(words, isFinal: isFinal);
    final trimmed = words.trim();
    final snippet = trimmed.length > 42
        ? '...${trimmed.substring(trimmed.length - 42)}'
        : trimmed;
    if (next != prev || snippet != _lastRecognizedSnippet) {
      setState(() {
        _lastRecognizedSnippet = snippet;
      });
    }
  }

  void _onSyncChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  void _handleSyncEvent(CuevoSyncEvent event) {
    if (!mounted) {
      return;
    }

    switch (event) {
      case CuevoAnswerStartEvent(:final id, :final question, :final format):
        _activeStreamAnswerId = id;
        _answerFormat = format;
        _currentQuestion = question;
        _currentAnswerRaw = '';
        _localError = null;
        _stopManualAutoScroll();
        _engine.replaceScript('');
        setState(() => _lastRecognizedSnippet = '');
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0.0);
        }

      case CuevoAnswerDeltaEvent(:final id, :final text):
        _currentAnswerRaw = text;
        if (_activeStreamAnswerId != id) {
          _activeStreamAnswerId = id;
          _engine.replaceScript(text);
          setState(() {});
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _overlayKey.currentState?.scrollToWord(
                0,
                animate: false,
                allowBackward: true,
              );
            }
          });
        } else {
          final appended = _engine.updateStreamingScript(text);
          setState(() {});
          if (!appended) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                _overlayKey.currentState?.scrollToWord(
                  0,
                  animate: false,
                  allowBackward: true,
                );
              }
            });
          }
        }

      case CuevoAnswerDoneEvent(:final id, :final question, :final text):
        _currentQuestion = question;
        _currentAnswerRaw = text;
        if (_activeStreamAnswerId != id) {
          _activeStreamAnswerId = id;
          _engine.replaceScript(text);
        } else {
          _engine.updateStreamingScript(text);
        }
        setState(() {});

      case CuevoAnswerClearEvent():
        _activeStreamAnswerId = null;
        _currentAnswerRaw = '';
        _currentQuestion = '';
        _stopManualAutoScroll();
        _engine.replaceScript('');
        setState(() {});

      case CuevoAnswerErrorEvent(:final error):
        setState(() => _localError = error);

      case CuevoScriptPushEvent(:final title, :final content):
        _activeStreamAnswerId = null;
        _currentQuestion = title;
        _currentAnswerRaw = content;
        _stopManualAutoScroll();
        _engine.replaceScript(content);
        setState(() {});

      case CuevoNoticeEvent(:final message):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
    }
  }

  Future<void> _triggerAnswer(String action) async {
    final typedQ = _questionController.text.trim();
    if (typedQ.isNotEmpty) {
      _questionController.clear();
      _currentQuestion = typedQ;
    }

    if (widget.syncService.state.isConnected) {
      if (action == 'clear') {
        widget.syncService.clearAnswer();
        return;
      }
      setState(() => _localError = null);
      widget.syncService.triggerAnswer(
        action: action,
        format: _answerFormat,
        question: typedQ.isNotEmpty ? typedQ : null,
      );
      return;
    }

    // Standalone phone mode using configured Gemini/OpenAI API key
    if (action == 'clear') {
      _stopManualAutoScroll();
      _engine.replaceScript('');
      setState(() {
        _currentAnswerRaw = '';
        _currentQuestion = '';
        _localError = null;
      });
      return;
    }

    final latestQuestion = typedQ.isNotEmpty
        ? typedQ
        : (_currentQuestion.isNotEmpty
            ? _currentQuestion
            : 'Walk me through your strongest relevant experience for this role.');

    setState(() {
      _isGeneratingLocal = true;
      _localError = null;
      _currentQuestion = latestQuestion;
    });

    try {
      final result = await _standaloneLlm.generateAnswer(
        profile: _profile,
        aiSettings: _aiSettings,
        action: action,
        format: _answerFormat,
        question: latestQuestion,
        currentAnswer: _currentAnswerRaw,
      );
      if (!mounted) {
        return;
      }
      _currentAnswerRaw = result;
      _engine.replaceScript(result);
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _overlayKey.currentState?.scrollToWord(
            0,
            animate: false,
            allowBackward: true,
          );
        }
      });
    } catch (err) {
      if (mounted) {
        setState(() => _localError = err.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _isGeneratingLocal = false);
      }
    }
  }

  void _toggleFormat(String nextFormat) {
    setState(() => _answerFormat = nextFormat);
    if (widget.syncService.state.isConnected) {
      widget.syncService.setAnswerFormat(nextFormat);
    } else {
      final updated = _profile.copyWith(defaultAnswerFormat: nextFormat);
      _profile = updated;
      widget.storageService.saveInterviewProfile(updated);
    }
  }

  Future<void> _openPairPc() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PairPcScreen(syncService: widget.syncService),
      ),
    );
    if (widget.syncService.state.isConnected && _streamWebcamToPc) {
      if (_cameraController == null) {
        await _initCameraAndStreamIfWanted();
      } else if (_cameraController!.value.isInitialized) {
        await _webcamStreamer.start(
          controller: _cameraController!,
          config: widget.syncService.config,
          mirror: _settings.useFrontCamera,
        );
      }
    }
  }

  Future<void> _openProfileSetup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProfileSetupScreen(
          storageService: widget.storageService,
          syncService: widget.syncService,
        ),
      ),
    );
    if (mounted) {
      setState(() {
        _profile = widget.storageService.loadInterviewProfile();
        _aiSettings = widget.storageService.loadAiSettings();
      });
    }
  }

  void _updateSettings(PrompterSettings next) {
    setState(() => _settings = next);
    widget.storageService.saveSettings(next);
  }

  Future<void> _setScrollMode(ScrollMode mode) async {
    if (_settings.scrollMode == mode) {
      return;
    }
    _updateSettings(_settings.copyWith(scrollMode: mode));
    if (mode == ScrollMode.voiceFollow) {
      _stopManualAutoScroll();
      await _startVoiceTracking();
    } else if (mode == ScrollMode.manualSpeed) {
      await _pauseVoiceTracking();
      _startManualAutoScroll();
    } else {
      _stopManualAutoScroll();
      await _pauseVoiceTracking();
    }
  }

  void _startManualAutoScroll() {
    if (_isManualScrolling) {
      return;
    }
    _lastTickerElapsed = Duration.zero;
    setState(() => _isManualScrolling = true);
    if (!_manualScrollTicker.isActive) {
      _manualScrollTicker.start();
    }
  }

  void _stopManualAutoScroll() {
    if (_manualScrollTicker.isActive) {
      _manualScrollTicker.stop();
    }
    if (mounted && _isManualScrolling) {
      setState(() => _isManualScrolling = false);
    } else {
      _isManualScrolling = false;
    }
  }

  void _onManualScrollTick(Duration elapsed) {
    if (!mounted ||
        !_isManualScrolling ||
        _settings.scrollMode != ScrollMode.manualSpeed ||
        _isUserDragging ||
        !_scrollController.hasClients) {
      _lastTickerElapsed = elapsed;
      return;
    }
    if (_lastTickerElapsed == Duration.zero) {
      _lastTickerElapsed = elapsed;
      return;
    }
    final dtSeconds = (elapsed - _lastTickerElapsed).inMicroseconds / 1000000.0;
    _lastTickerElapsed = elapsed;
    if (dtSeconds <= 0 || dtSeconds > 0.25) {
      return;
    }
    final maxExtent = _scrollController.position.maxScrollExtent;
    final wordTotal = _engine.totalMatchableWords;
    if (maxExtent <= 0 || wordTotal <= 0) {
      return;
    }
    final totalSeconds = ((wordTotal / _settings.manualWpm) * 60.0).clamp(2.0, 3600.0);
    final pixelsPerSecond = maxExtent / totalSeconds;
    final nextOffset =
        (_scrollController.offset + pixelsPerSecond * dtSeconds).clamp(0.0, maxExtent);
    _scrollController.jumpTo(nextOffset);
    if (nextOffset >= maxExtent - 0.5) {
      _stopManualAutoScroll();
    }
  }

  void _handleWordTap(int tokenIndex) {
    _engine.jumpToWord(tokenIndex);
    setState(() {});
    if (_settings.scrollMode == ScrollMode.voiceFollow) {
      _overlayKey.currentState?.scrollToWord(
        _engine.currentIndex,
        animate: true,
        allowBackward: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final overlayHeight = (screenHeight * 0.34).clamp(190.0, 290.0);
    final isPaired = widget.syncService.state.isConnected;
    final generating =
        isPaired ? widget.syncService.isGenerating : _isGeneratingLocal;
    final errorMsg = _localError ?? widget.syncService.answerError;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildCameraLayer(),
          SafeArea(
            child: Column(
              children: [
                _buildToolbar(isPaired),
                const SizedBox(height: 6),
                TeleprompterOverlay(
                  key: _overlayKey,
                  tokens: _engine.tokens,
                  activeWordIndex: _engine.currentIndex,
                  fontSize: _settings.fontSize,
                  overlayOpacity: _settings.overlayOpacity,
                  mirrorText: _settings.mirrorText,
                  scrollController: _scrollController,
                  autoCenterActiveWord:
                      _settings.scrollMode == ScrollMode.voiceFollow,
                  predictedPositionProvider: _engine.computePredictedPosition,
                  enablePacePrediction:
                      _settings.scrollMode == ScrollMode.voiceFollow &&
                          _isVoiceTrackingActive,
                  height: overlayHeight,
                  oledBlackMode: _settings.oledBlackMode,
                  lensAlignZone: _settings.lensAlignZone,
                  textWidthFraction: _settings.textWidthFraction,
                  onWordTap: _handleWordTap,
                  onUserDragStart: () => _isUserDragging = true,
                  onUserDragEnd: () => _isUserDragging = false,
                ),
                if (errorMsg != null) _buildErrorBanner(errorMsg),
                const Spacer(),
                if (_showAppearanceControls) _buildAppearanceDrawer(),
                if (_showTranscriptBar) _buildTranscriptCard(isPaired),
                _buildInterviewDock(isPaired, generating),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraLayer() {
    if (_settings.oledBlackMode) {
      return const ColoredBox(color: Colors.black);
    }
    final controller = _cameraController;
    if (_isInitializing || controller == null || !controller.value.isInitialized) {
      return const ColoredBox(color: AppTheme.canvas);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final rawAspect = controller.value.aspectRatio;
        final previewRatio = isLandscape ? rawAspect : (1.0 / rawAspect);
        final safeRatio = previewRatio > 0 ? previewRatio : (9.0 / 16.0);
        final width = constraints.maxWidth;
        final height = width / safeRatio;

        return ClipRect(
          child: SizedBox.expand(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: width,
                height: height,
                child: CameraPreview(controller),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolbar(bool isPaired) {
    final camActive = _webcamStreamer.isStreaming;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          _RoundGlassButton(
            icon: Icons.arrow_back_ios_new_rounded,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _PillGlassButton(
                    icon: isPaired
                        ? Icons.wifi_tethering_rounded
                        : Icons.phonelink_setup_rounded,
                    label: widget.syncService.state.label,
                    highlighted: isPaired,
                    onPressed: _openPairPc,
                  ),
                  const SizedBox(width: 6),
                  _PillGlassButton(
                    icon: camActive
                        ? Icons.videocam_rounded
                        : Icons.videocam_off_rounded,
                    label: camActive ? 'PC Cam Live' : 'PC Cam',
                    highlighted: camActive,
                    onPressed: _togglePcCamStream,
                  ),
                  const SizedBox(width: 6),
                  _PillGlassButton(
                    icon: Icons.dark_mode_rounded,
                    label: 'OLED',
                    highlighted: _settings.oledBlackMode,
                    onPressed: () async {
                      final next = !_settings.oledBlackMode;
                      _updateSettings(_settings.copyWith(oledBlackMode: next));
                      if (_needCameraActive && _cameraController == null) {
                        await _initCameraAndStreamIfWanted();
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  _PillGlassButton(
                    icon: Icons.subtitles_rounded,
                    label: 'Captions',
                    highlighted: _showTranscriptBar,
                    onPressed: () =>
                        setState(() => _showTranscriptBar = !_showTranscriptBar),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          _RoundGlassButton(
            icon: Icons.person_outline_rounded,
            onPressed: _openProfileSetup,
          ),
          const SizedBox(width: 6),
          _RoundGlassButton(
            icon: Icons.tune_rounded,
            highlighted: _showAppearanceControls,
            onPressed: () => setState(
              () => _showAppearanceControls = !_showAppearanceControls,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String msg) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF2A1E16).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.recordCoral.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppTheme.recordCoral, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(color: AppTheme.inkPrimary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTranscriptCard(bool isPaired) {
    final latestLine = widget.syncService.interimTranscript?.text ??
        (widget.syncService.transcripts.isNotEmpty
            ? widget.syncService.transcripts.last.text
            : '');
    final pcListening = widget.syncService.pcListening;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: _settings.oledBlackMode
            ? Colors.black
            : AppTheme.canvas.withValues(alpha: 0.84),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: pcListening
                      ? AppTheme.accentMint
                      : AppTheme.inkMuted.withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  latestLine.isNotEmpty
                      ? latestLine
                      : (isPaired
                          ? 'Interviewer captions appear here when PC Listen is active'
                          : 'Standalone mode — type a question below to generate cues'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: latestLine.isNotEmpty
                        ? AppTheme.inkPrimary
                        : AppTheme.inkMuted,
                  ),
                ),
              ),
              if (isPaired) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () =>
                      widget.syncService.setPcListening(!pcListening),
                  style: TextButton.styleFrom(
                    backgroundColor: pcListening
                        ? AppTheme.accentMint.withValues(alpha: 0.16)
                        : AppTheme.surfaceElevated,
                    foregroundColor: pcListening
                        ? AppTheme.accentMint
                        : AppTheme.inkPrimary,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(pcListening ? 'PC Mic On' : 'Listen PC'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    controller: _questionController,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.inkPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Ask custom question...',
                      hintStyle: TextStyle(
                        color: AppTheme.inkMuted.withValues(alpha: 0.7),
                        fontSize: 12.5,
                      ),
                      filled: true,
                      fillColor: AppTheme.surfaceElevated,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 0,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: AppTheme.hairline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(color: AppTheme.hairline),
                      ),
                    ),
                    onSubmitted: (_) => _triggerAnswer('generate'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _triggerAnswer('generate'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                ),
                child: const Text('Ask', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInterviewDock(bool isPaired, bool generating) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: _settings.oledBlackMode
            ? Colors.black
            : AppTheme.canvas.withValues(alpha: 0.84),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: Colors.white.withValues(
            alpha: _settings.oledBlackMode ? 0.08 : 0.12,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Format toggle + Voice tracking status
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CompactFormatChip(
                      label: 'Cue Cards',
                      selected: _answerFormat == 'cue_cards',
                      onTap: () => _toggleFormat('cue_cards'),
                    ),
                    _CompactFormatChip(
                      label: 'Natural Flow',
                      selected: _answerFormat == 'natural_flow',
                      onTap: () => _toggleFormat('natural_flow'),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Icon(
                _isVoiceTrackingActive
                    ? (_isListeningLive
                        ? Icons.graphic_eq_rounded
                        : Icons.mic_rounded)
                    : Icons.mic_off_rounded,
                size: 16,
                color: _isVoiceTrackingActive
                    ? AppTheme.accentMint
                    : AppTheme.inkMuted,
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () {
                  if (_isVoiceTrackingActive) {
                    _pauseVoiceTracking();
                  } else {
                    _startVoiceTracking();
                  }
                },
                child: Text(
                  _isVoiceTrackingActive ? 'Voice On' : 'Voice Off',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _isVoiceTrackingActive
                        ? AppTheme.accentMint
                        : AppTheme.inkMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Primary AI Controls
          Row(
            children: [
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: generating ? null : () => _triggerAnswer('generate'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  icon: Icon(
                    generating
                        ? Icons.hourglass_top_rounded
                        : Icons.auto_awesome_rounded,
                    size: 16,
                  ),
                  label: Text(generating ? 'Writing...' : 'Generate'),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                onPressed: generating || _currentAnswerRaw.isEmpty
                    ? null
                    : () => _triggerAnswer('condense'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 12,
                  ),
                ),
                child: const Text('Condense', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                onPressed: generating || _currentAnswerRaw.isEmpty
                    ? null
                    : () => _triggerAnswer('expand'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 12,
                  ),
                ),
                child: const Text('Expand', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Clear answer',
                onPressed: () => _triggerAnswer('clear'),
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.surfaceElevated,
                  side: const BorderSide(color: AppTheme.hairline),
                ),
                icon: const Icon(
                  Icons.layers_clear_rounded,
                  size: 18,
                  color: AppTheme.inkMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAppearanceDrawer() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: AppTheme.canvas.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                'Size',
                style: TextStyle(fontSize: 12, color: AppTheme.inkMuted),
              ),
              Expanded(
                child: Slider(
                  value: _settings.fontSize,
                  min: PrompterSettings.minFontSize,
                  max: PrompterSettings.maxFontSize,
                  onChanged: (v) =>
                      _updateSettings(_settings.copyWith(fontSize: v)),
                ),
              ),
              Text(
                '${_settings.fontSize.round()}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.inkPrimary,
                ),
              ),
            ],
          ),
          Row(
            children: [
              const Text(
                'Dim',
                style: TextStyle(fontSize: 12, color: AppTheme.inkMuted),
              ),
              Expanded(
                child: Slider(
                  value: _settings.overlayOpacity,
                  min: PrompterSettings.minOverlayOpacity,
                  max: PrompterSettings.maxOverlayOpacity,
                  onChanged: (v) =>
                      _updateSettings(_settings.copyWith(overlayOpacity: v)),
                ),
              ),
              Text(
                '${(_settings.overlayOpacity * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.inkPrimary,
                ),
              ),
            ],
          ),
          Row(
            children: [
              for (final zone in LensAlignZone.values) ...[
                Expanded(
                  child: GestureDetector(
                    onTap: () => _updateSettings(
                      _settings.copyWith(lensAlignZone: zone),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: _settings.lensAlignZone == zone
                            ? AppTheme.accentPeach
                            : AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        zone.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _settings.lensAlignZone == zone
                              ? AppTheme.accentOnPeach
                              : AppTheme.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ),
                if (zone != LensAlignZone.values.last) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final mode in ScrollMode.values) ...[
                Expanded(
                  child: GestureDetector(
                    onTap: () => _setScrollMode(mode),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: _settings.scrollMode == mode
                            ? AppTheme.accentMint
                            : AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        mode.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _settings.scrollMode == mode
                              ? AppTheme.accentOnPeach
                              : AppTheme.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ),
                if (mode != ScrollMode.values.last) const SizedBox(width: 6),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundGlassButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final bool highlighted;

  const _RoundGlassButton({
    required this.icon,
    required this.onPressed,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted
          ? AppTheme.accentPeach
          : AppTheme.canvas.withValues(alpha: 0.72),
      shape: CircleBorder(
        side: BorderSide(
          color: highlighted
              ? AppTheme.accentPeach
              : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Icon(
            icon,
            size: 18,
            color: highlighted ? AppTheme.accentOnPeach : AppTheme.inkPrimary,
          ),
        ),
      ),
    );
  }
}

class _PillGlassButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool highlighted;

  const _PillGlassButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted
          ? AppTheme.accentMint
          : AppTheme.canvas.withValues(alpha: 0.72),
      shape: StadiumBorder(
        side: BorderSide(
          color: highlighted
              ? AppTheme.accentMint
              : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: highlighted
                    ? AppTheme.accentOnPeach
                    : AppTheme.inkPrimary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: highlighted
                      ? AppTheme.accentOnPeach
                      : AppTheme.inkPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactFormatChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CompactFormatChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.accentPeach : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? AppTheme.accentOnPeach : AppTheme.inkMuted,
          ),
        ),
      ),
    );
  }
}
