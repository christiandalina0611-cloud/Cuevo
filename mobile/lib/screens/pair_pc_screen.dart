import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/cuevo_sync_service.dart';
import '../theme/app_theme.dart';

class PairPcScreen extends StatefulWidget {
  final CuevoSyncService syncService;
  final VoidCallback? onOpenLiveStudio;

  const PairPcScreen({
    super.key,
    required this.syncService,
    this.onOpenLiveStudio,
  });

  @override
  State<PairPcScreen> createState() => _PairPcScreenState();
}

class _PairPcScreenState extends State<PairPcScreen> {
  final TextEditingController _hostController = TextEditingController();
  final TextEditingController _portController = TextEditingController(text: '8765');
  final TextEditingController _pinController = TextEditingController();

  bool _scanTab = true;
  bool _handledScan = false;
  ConnectionTestResult? _testResult;

  @override
  void initState() {
    super.initState();
    final cfg = widget.syncService.config;
    if (cfg.host.isNotEmpty) {
      _hostController.text = cfg.host;
      _portController.text = cfg.port.toString();
      _pinController.text = cfg.pin;
    }
    widget.syncService.addListener(_onSyncChanged);
  }

  @override
  void dispose() {
    widget.syncService.removeListener(_onSyncChanged);
    _hostController.dispose();
    _portController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  void _onSyncChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _testManualConnection() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 8765;
    final pin = _pinController.text.trim();

    final res = await widget.syncService.testConnection(
      host: host,
      port: port,
      pin: pin,
    );
    if (mounted) {
      setState(() {
        _testResult = res;
      });
    }
  }

  Future<void> _connectManual() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 8765;
    final pin = _pinController.text.trim();

    setState(() => _testResult = null);
    await widget.syncService.connect(
      host: host,
      port: port,
      pin: pin,
    );
  }

  Future<void> _onBarcodeDetected(BarcodeCapture capture) async {
    if (_handledScan) {
      return;
    }
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) {
        continue;
      }
      final parsed = CuevoQrPayload.tryParse(raw);
      if (parsed != null) {
        _handledScan = true;
        _hostController.text = parsed.host;
        _portController.text = parsed.port.toString();
        _pinController.text = parsed.pin;
        setState(() {
          _scanTab = false;
          _testResult = null;
        });
        await widget.syncService.connect(
          host: parsed.host,
          port: parsed.port,
          pin: parsed.pin,
        );
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.syncService.state;
    final statusMsg = widget.syncService.statusMessage;
    final error = widget.syncService.lastError;
    final isConnected = state == CuevoConnectionState.connected;
    final isBusy = state == CuevoConnectionState.connecting ||
        state == CuevoConnectionState.testing ||
        state == CuevoConnectionState.reconnecting;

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
          'Pair with Cuevo PC',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isConnected
                        ? AppTheme.accentMint.withValues(alpha: 0.45)
                        : (state == CuevoConnectionState.error
                            ? AppTheme.recordCoral.withValues(alpha: 0.55)
                            : AppTheme.hairline),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isConnected
                            ? AppTheme.accentMint
                            : (state == CuevoConnectionState.error
                                ? AppTheme.recordCoral
                                : (state == CuevoConnectionState.disconnected
                                    ? AppTheme.inkMuted
                                    : AppTheme.accentPeach)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      state.label,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
          children: [
            // Mode Switcher
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppTheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.hairline),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _PairModePill(
                      label: 'Scan QR Code',
                      icon: Icons.qr_code_scanner_rounded,
                      selected: _scanTab,
                      onTap: () {
                        setState(() {
                          _handledScan = false;
                          _scanTab = true;
                        });
                      },
                    ),
                  ),
                  Expanded(
                    child: _PairModePill(
                      label: 'Manual IP + PIN',
                      icon: Icons.lan_rounded,
                      selected: !_scanTab,
                      onTap: () => setState(() => _scanTab = false),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            if (_scanTab)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: SizedBox(
                          height: 265,
                          width: double.infinity,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              MobileScanner(
                                onDetect: _onBarcodeDetected,
                              ),
                              Center(
                                child: Container(
                                  width: 190,
                                  height: 190,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: AppTheme.accentPeach,
                                      width: 2.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Point at the QR code shown when Cuevo Desktop opens',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Connect over local Wi-Fi',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _hostController,
                              keyboardType: TextInputType.url,
                              decoration: _fieldDecoration('PC LAN IP (e.g. 192.168.1.42)'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: TextField(
                              controller: _portController,
                              keyboardType: TextInputType.number,
                              decoration: _fieldDecoration('Port'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _pinController,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: _fieldDecoration('4-digit PIN'),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: isBusy ? null : _testManualConnection,
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                            ),
                            icon: const Icon(Icons.network_check_rounded, size: 17),
                            label: const Text('Test'),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              onPressed: isBusy ? null : _connectManual,
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 14),
                              ),
                              child: Text(
                                isConnected ? 'Reconnect' : 'Pair & Connect',
                              ),
                            ),
                          ),
                          if (state != CuevoConnectionState.disconnected) ...[
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: widget.syncService.disconnect,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 14,
                                ),
                              ),
                              child: const Text('Stop'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),

            const SizedBox(height: 14),
            _buildDiagnosticsCard(state, statusMsg, error),

            if (isConnected) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenLiveStudio?.call();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.accentMint,
                  foregroundColor: AppTheme.accentOnPeach,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(
                  widget.onOpenLiveStudio != null
                      ? 'Open Live Mode'
                      : 'Done — Return to Hub',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticsCard(
    CuevoConnectionState state,
    String statusMsg,
    String? error,
  ) {
    final test = _testResult;
    final hasError = state == CuevoConnectionState.error || error != null;
    final isConnected = state == CuevoConnectionState.connected;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasError
            ? const Color(0xFF2A1E16)
            : (isConnected
                ? AppTheme.accentMint.withValues(alpha: 0.10)
                : AppTheme.surface),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: hasError
              ? AppTheme.recordCoral.withValues(alpha: 0.45)
              : (isConnected
                  ? AppTheme.accentMint.withValues(alpha: 0.35)
                  : AppTheme.hairline),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (state == CuevoConnectionState.connecting ||
                  state == CuevoConnectionState.testing ||
                  state == CuevoConnectionState.reconnecting)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppTheme.accentPeach,
                  ),
                )
              else
                Icon(
                  isConnected
                      ? Icons.check_circle_rounded
                      : (hasError
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded),
                  size: 16,
                  color: isConnected
                      ? AppTheme.accentMint
                      : (hasError ? AppTheme.recordCoral : AppTheme.inkMuted),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusMsg,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.inkPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (test?.hint != null && !test!.ok) ...[
            const SizedBox(height: 6),
            Text(
              'Tip: ${test.hint}',
              style: const TextStyle(fontSize: 11.5, color: AppTheme.inkMuted),
            ),
          ],
          if (hasError) ...[
            const SizedBox(height: 8),
            const Text(
              '• Keep iPhone & PC on the same Wi-Fi network\n'
              '• Allow Local Network for Cuevo in iOS Settings\n'
              '• Switch PC Network Adapter dropdown if using VPN/WSL/VirtualBox',
              style: TextStyle(
                fontSize: 11.5,
                color: AppTheme.inkMuted,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: AppTheme.inkMuted, fontSize: 13),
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

class _PairModePill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _PairModePill({
    required this.label,
    required this.icon,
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
          color: selected ? AppTheme.accentPeach : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? AppTheme.accentOnPeach : AppTheme.inkMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? AppTheme.accentOnPeach : AppTheme.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
