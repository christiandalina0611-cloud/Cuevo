import 'package:material_ui/material_ui.dart';

import '../models/interview_profile.dart';
import '../services/cuevo_sync_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import 'interview_assistant_screen.dart';
import 'pair_pc_screen.dart';
import 'profile_setup_screen.dart';
import 'script_library_screen.dart';

class HomeHubScreen extends StatefulWidget {
  final StorageService? storageService;
  final CuevoSyncService? syncService;

  const HomeHubScreen({
    super.key,
    this.storageService,
    this.syncService,
  });

  @override
  State<HomeHubScreen> createState() => _HomeHubScreenState();
}

class _HomeHubScreenState extends State<HomeHubScreen> {
  StorageService? _storage;
  late final CuevoSyncService _syncService;
  late final bool _ownsSync;

  MobileInterviewProfile _profile = const MobileInterviewProfile();
  MobileAiSettings _aiSettings = const MobileAiSettings();
  int _scriptCount = 0;

  @override
  void initState() {
    super.initState();
    _ownsSync = widget.syncService == null;
    _syncService = widget.syncService ?? CuevoSyncService();
    _syncService.addListener(_onChanged);
    _loadData();
  }

  @override
  void dispose() {
    _syncService.removeListener(_onChanged);
    if (_ownsSync) {
      _syncService.dispose();
    }
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadData() async {
    final storage = widget.storageService ?? await StorageService.create();
    final scripts = await storage.loadScripts();
    if (!mounted) {
      return;
    }
    setState(() {
      _storage = storage;
      _profile = storage.loadInterviewProfile();
      _aiSettings = storage.loadAiSettings();
      _scriptCount = scripts.length;
    });
  }

  Future<void> _openProfileSetup() async {
    final storage = _storage ?? await StorageService.create();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ProfileSetupScreen(
          storageService: storage,
          syncService: _syncService,
        ),
      ),
    );
    await _loadData();
  }

  Future<void> _openPairPc() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PairPcScreen(
          syncService: _syncService,
          onOpenLiveStudio: _openInterviewMode,
        ),
      ),
    );
    await _loadData();
  }

  Future<void> _openTeleprompterMode() async {
    final storage = _storage ?? await StorageService.create();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ScriptLibraryScreen(
          storageService: storage,
          syncService: _syncService,
        ),
      ),
    );
    await _loadData();
  }

  Future<void> _openInterviewMode() async {
    final storage = _storage ?? await StorageService.create();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => InterviewAssistantScreen(
          storageService: storage,
          syncService: _syncService,
        ),
      ),
    );
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final isPaired = _syncService.state.isConnected;
    final roleTitle = _profile.targetRole.trim().isNotEmpty
        ? _profile.targetRole.trim()
        : (_profile.hasContent
            ? 'Interview Profile Ready'
            : 'Set up your role, resume & API key');

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 74,
        titleSpacing: 20,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppTheme.accentPeach.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.accentPeach.withValues(alpha: 0.30),
                ),
              ),
              child: const Icon(
                Icons.mic_none_rounded,
                size: 20,
                color: AppTheme.accentPeach,
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Cuevo',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: AppTheme.inkPrimary,
                  ),
                ),
                Text(
                  isPaired ? 'PC Linked & Ready' : 'Standalone or PC Sync',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.inkMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Material(
              color: isPaired
                  ? AppTheme.accentMint.withValues(alpha: 0.14)
                  : AppTheme.surfaceElevated,
              shape: StadiumBorder(
                side: BorderSide(
                  color: isPaired
                      ? AppTheme.accentMint.withValues(alpha: 0.45)
                      : AppTheme.hairline,
                ),
              ),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: _openPairPc,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isPaired
                              ? AppTheme.accentMint
                              : AppTheme.accentPeach,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isPaired ? 'PC Linked' : 'Pair PC',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.inkPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: IconButton(
              tooltip: 'Profile & AI Settings',
              onPressed: _openProfileSetup,
              style: IconButton.styleFrom(
                backgroundColor: AppTheme.surfaceElevated,
                side: const BorderSide(color: AppTheme.hairline),
              ),
              icon: const Icon(
                Icons.person_outline_rounded,
                size: 20,
                color: AppTheme.inkPrimary,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 30),
          children: [
            // Step 1 Profile Card
            Card(
              color: AppTheme.surfaceElevated,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: _openProfileSetup,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppTheme.accentLavender.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.accentLavender.withValues(alpha: 0.35),
                          ),
                        ),
                        child: const Icon(
                          Icons.badge_outlined,
                          color: AppTheme.accentLavender,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              roleTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _profile.resumeText.trim().isNotEmpty
                                  ? 'Resume loaded · ${_aiSettings.hasActiveApiKey ? 'AI key saved' : 'Tap to add AI key'}'
                                  : 'Tap to add background, resume & AI provider',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppTheme.inkMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            const Text(
              'Choose Mode',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppTheme.inkMuted,
              ),
            ),
            const SizedBox(height: 12),

            // Mode 1: Teleprompter Mode
            _FeatureModeCard(
              title: 'Teleprompter Mode',
              subtitle:
                  'Manage scripts, record takes near the lens with instant voice-following scroll, or stream video to PC webcam.',
              badge: _scriptCount == 1
                  ? '1 script ready'
                  : '$_scriptCount scripts ready',
              accentColor: AppTheme.accentPeach,
              icon: Icons.subtitles_outlined,
              buttonLabel: 'Open Teleprompter',
              onTap: _openTeleprompterMode,
            ),
            const SizedBox(height: 14),

            // Mode 2: Interview Assistance Mode
            _FeatureModeCard(
              title: 'Interview Assistance Mode',
              subtitle:
                  'Live AI interview answers tailored to your resume & target role, Cue Cards or Natural Flow, OLED discreet overlay, and PC virtual cam.',
              badge: isPaired
                  ? 'PC Loopback + Webcam Ready'
                  : 'Standalone or PC Paired',
              accentColor: AppTheme.accentMint,
              icon: Icons.auto_awesome_rounded,
              buttonLabel: 'Start Interview Assistant',
              onTap: _openInterviewMode,
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureModeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String badge;
  final Color accentColor;
  final IconData icon;
  final String buttonLabel;
  final VoidCallback onTap;

  const _FeatureModeCard({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.accentColor,
    required this.icon,
    required this.buttonLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Icon(icon, color: accentColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: AppTheme.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          badge,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: accentColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 13.5,
                  height: 1.45,
                  color: AppTheme.inkMuted,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: AppTheme.accentOnPeach,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  child: Text(buttonLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
