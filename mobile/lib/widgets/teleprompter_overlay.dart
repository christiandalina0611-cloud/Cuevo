import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../models/prompter_settings.dart';
import '../services/smooth_scroll_damper.dart';
import '../services/voice_scroll_engine.dart';
import '../theme/app_theme.dart';

class _TokenSpanRange {
  final int tokenIndex;
  final int paragraphIndex;
  final int startOffset;
  final int endOffset;

  const _TokenSpanRange({
    required this.tokenIndex,
    required this.paragraphIndex,
    required this.startOffset,
    required this.endOffset,
  });
}

class TeleprompterOverlay extends StatefulWidget {
  final List<ScriptToken> tokens;
  final int activeWordIndex;
  final double fontSize;
  final double overlayOpacity;
  final bool mirrorText;
  final ScrollController scrollController;
  final ValueChanged<int> onWordTap;
  final bool autoCenterActiveWord;
  final VoidCallback? onUserDragStart;
  final VoidCallback? onUserDragEnd;
  final double height;
  final bool oledBlackMode;
  final LensAlignZone lensAlignZone;
  final double textWidthFraction;
  final double Function()? predictedPositionProvider;
  final bool enablePacePrediction;

  const TeleprompterOverlay({
    super.key,
    required this.tokens,
    required this.activeWordIndex,
    required this.fontSize,
    required this.overlayOpacity,
    required this.mirrorText,
    required this.scrollController,
    required this.onWordTap,
    this.autoCenterActiveWord = true,
    this.onUserDragStart,
    this.onUserDragEnd,
    this.height = 280,
    this.oledBlackMode = false,
    this.lensAlignZone = LensAlignZone.topCenter,
    this.textWidthFraction = 1.0,
    this.predictedPositionProvider,
    this.enablePacePrediction = false,
  });

  @override
  State<TeleprompterOverlay> createState() => TeleprompterOverlayState();
}

class TeleprompterOverlayState extends State<TeleprompterOverlay>
    with SingleTickerProviderStateMixin {
  final GlobalKey _viewportKey = GlobalKey();
  late final Ticker _chaseTicker;

  List<List<ScriptToken>> _paragraphs = const <List<ScriptToken>>[];
  List<GlobalKey> _paragraphKeys = <GlobalKey>[];
  List<_TokenSpanRange> _tokenRanges = const <_TokenSpanRange>[];
  List<TapGestureRecognizer> _tapRecognizers = <TapGestureRecognizer>[];

  List<double> _wordTargetOffsets = const <double>[];
  double? _lastLayoutWidth;
  bool _metricsScheduled = false;

  bool _isUserScrolling = false;
  DateTime? _userDragCooldownUntil;

  double _targetOffset = 0.0;
  double _currentVelocity = 0.0;
  Duration _lastTickElapsed = Duration.zero;
  DateTime _lastWordAdvanceTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool _fastCatchUp = false;

  @override
  void initState() {
    super.initState();
    _rebuildParagraphData();
    _chaseTicker = createTicker(_onChaseTick);
    _scheduleMetricsRecompute(
      centerIndex: widget.autoCenterActiveWord ? widget.activeWordIndex : null,
      animate: false,
    );
  }

  @override
  void dispose() {
    _chaseTicker.dispose();
    for (final recognizer in _tapRecognizers) {
      recognizer.dispose();
    }
    _tapRecognizers = <TapGestureRecognizer>[];
    super.dispose();
  }

  bool _isPrefixAppend(
    List<ScriptToken> oldTokens,
    List<ScriptToken> newTokens,
  ) {
    if (oldTokens.isEmpty || newTokens.length < oldTokens.length) {
      return false;
    }
    for (var i = 0; i < oldTokens.length - 1; i++) {
      if (oldTokens[i].displayText != newTokens[i].displayText ||
          oldTokens[i].paragraphIndex != newTokens[i].paragraphIndex) {
        return false;
      }
    }
    final lastOld = oldTokens.last;
    final matchingNew = newTokens[oldTokens.length - 1];
    return matchingNew.paragraphIndex == lastOld.paragraphIndex &&
        matchingNew.displayText.startsWith(lastOld.displayText);
  }

  @override
  void didUpdateWidget(covariant TeleprompterOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);

    final tokensChanged = !identical(oldWidget.tokens, widget.tokens) ||
        oldWidget.tokens.length != widget.tokens.length;
    final isStreamingAppend =
        tokensChanged && _isPrefixAppend(oldWidget.tokens, widget.tokens);
    final layoutChanged = tokensChanged ||
        oldWidget.fontSize != widget.fontSize ||
        oldWidget.height != widget.height ||
        oldWidget.textWidthFraction != widget.textWidthFraction ||
        oldWidget.lensAlignZone != widget.lensAlignZone;

    if (tokensChanged) {
      _rebuildParagraphData();
      _wordTargetOffsets = const <double>[];
      if (isStreamingAppend) {
        _scheduleMetricsRecompute(centerIndex: null, animate: false);
        return;
      }
      _targetOffset = 0.0;
      _currentVelocity = 0.0;
    }

    if (layoutChanged) {
      _wordTargetOffsets = const <double>[];
      _scheduleMetricsRecompute(
        centerIndex: widget.autoCenterActiveWord && !_isUserScrolling
            ? widget.activeWordIndex
            : null,
        animate: false,
      );
      return;
    }

    final indexChanged = oldWidget.activeWordIndex != widget.activeWordIndex;
    final switchedToAuto =
        !oldWidget.autoCenterActiveWord && widget.autoCenterActiveWord;

    if (widget.autoCenterActiveWord &&
        !_isUserScrolling &&
        (indexChanged || switchedToAuto)) {
      if (_isWithinDragCooldown() && !switchedToAuto) {
        return;
      }
      if (indexChanged) {
        _lastWordAdvanceTime = DateTime.now();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.autoCenterActiveWord || _isUserScrolling) {
          return;
        }
        scrollToWord(
          widget.activeWordIndex,
          animate: true,
          allowBackward: switchedToAuto,
        );
      });
    } else if (!widget.autoCenterActiveWord && _chaseTicker.isActive) {
      _stopChaseTicker();
    }
  }

  bool _isWithinDragCooldown() {
    final until = _userDragCooldownUntil;
    if (until == null) {
      return false;
    }
    if (DateTime.now().isBefore(until)) {
      return true;
    }
    _userDragCooldownUntil = null;
    return false;
  }

  void _rebuildParagraphData() {
    for (final recognizer in _tapRecognizers) {
      recognizer.dispose();
    }
    _tapRecognizers = List<TapGestureRecognizer>.generate(
      widget.tokens.length,
      (idx) => TapGestureRecognizer()..onTap = () => widget.onWordTap(idx),
    );

    if (widget.tokens.isEmpty) {
      _paragraphs = const <List<ScriptToken>>[];
      _paragraphKeys = <GlobalKey>[];
      _tokenRanges = const <_TokenSpanRange>[];
      return;
    }

    final paragraphs = <List<ScriptToken>>[];
    var currentParagraphIndex = widget.tokens.first.paragraphIndex;
    var currentList = <ScriptToken>[];

    for (final token in widget.tokens) {
      if (token.paragraphIndex != currentParagraphIndex) {
        paragraphs.add(currentList);
        currentList = <ScriptToken>[];
        currentParagraphIndex = token.paragraphIndex;
      }
      currentList.add(token);
    }
    if (currentList.isNotEmpty) {
      paragraphs.add(currentList);
    }

    final ranges = <_TokenSpanRange>[];
    for (var p = 0; p < paragraphs.length; p++) {
      final pTokens = paragraphs[p];
      var offset = 0;
      for (var i = 0; i < pTokens.length; i++) {
        final token = pTokens[i];
        final len = token.displayText.length;
        ranges.add(
          _TokenSpanRange(
            tokenIndex: token.index,
            paragraphIndex: p,
            startOffset: offset,
            endOffset: offset + len,
          ),
        );
        offset += len;
        if (i < pTokens.length - 1) {
          offset += 1; // Single separating space TextSpan
        }
      }
    }

    _paragraphs = paragraphs;
    _paragraphKeys = List<GlobalKey>.generate(
      paragraphs.length,
      (_) => GlobalKey(),
    );
    _tokenRanges = ranges;
  }

  double get _guideTop => widget.height * 0.27;
  double get _guideHeight => math.max(40.0, widget.fontSize * 1.48);

  void _scheduleMetricsRecompute({int? centerIndex, bool animate = false}) {
    if (_metricsScheduled) {
      return;
    }
    _metricsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _metricsScheduled = false;
      if (!mounted) {
        return;
      }
      _recomputeLineMetrics();
      if (centerIndex != null && !_isUserScrolling) {
        scrollToWord(centerIndex, animate: animate, allowBackward: true);
      }
    });
  }

  RenderParagraph? _findRenderParagraph(RenderObject? root) {
    if (root == null) {
      return null;
    }
    if (root is RenderParagraph) {
      return root;
    }
    RenderParagraph? match;
    root.visitChildren((child) {
      match ??= _findRenderParagraph(child);
    });
    return match;
  }

  void _recomputeLineMetrics() {
    if (!mounted ||
        widget.tokens.isEmpty ||
        !widget.scrollController.hasClients) {
      return;
    }

    final viewportContext = _viewportKey.currentContext;
    if (viewportContext == null) {
      return;
    }
    final viewportBox = viewportContext.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.attached) {
      return;
    }

    final renderParagraphs = List<RenderParagraph?>.filled(
      _paragraphKeys.length,
      null,
    );
    final paragraphTopYs = List<double>.filled(_paragraphKeys.length, 0.0);

    for (var p = 0; p < _paragraphKeys.length; p++) {
      final ctx = _paragraphKeys[p].currentContext;
      final rp = _findRenderParagraph(ctx?.findRenderObject());
      if (rp == null || !rp.attached) {
        return;
      }
      final topLeft = viewportBox.globalToLocal(rp.localToGlobal(Offset.zero));
      renderParagraphs[p] = rp;
      paragraphTopYs[p] = topLeft.dy;
    }

    final currentScrollOffset = widget.scrollController.offset;
    final maxScrollExtent = widget.scrollController.position.maxScrollExtent;
    final guideCenterY = _guideTop + (_guideHeight / 2.0);
    final layouts = <WordLineLayout>[];

    for (final range in _tokenRanges) {
      final rp = renderParagraphs[range.paragraphIndex]!;
      final boxes = rp.getBoxesForSelection(
        TextSelection(
          baseOffset: range.startOffset,
          extentOffset: range.endOffset,
        ),
      );
      if (boxes.isEmpty) {
        final fallbackTop = layouts.isNotEmpty
            ? layouts.last.top
            : paragraphTopYs[range.paragraphIndex];
        final fallbackHeight = layouts.isNotEmpty
            ? layouts.last.height
            : widget.fontSize * 1.38;
        layouts.add(
          WordLineLayout(
            tokenIndex: range.tokenIndex,
            top: fallbackTop,
            height: fallbackHeight,
          ),
        );
        continue;
      }
      final firstBox = boxes.first;
      layouts.add(
        WordLineLayout(
          tokenIndex: range.tokenIndex,
          top: paragraphTopYs[range.paragraphIndex] + firstBox.top,
          height: math.max(12.0, firstBox.bottom - firstBox.top),
        ),
      );
    }

    _wordTargetOffsets = SmoothScrollDamper.computeWordTargetOffsets(
      layouts: layouts,
      guideCenterY: guideCenterY,
      currentScrollOffset: currentScrollOffset,
      maxScrollExtent: maxScrollExtent,
      lineTolerance: math.max(6.0, widget.fontSize * 0.35),
    );
  }

  double? _measureDirectTargetOffset(int clampedIndex) {
    if (!mounted ||
        widget.tokens.isEmpty ||
        !widget.scrollController.hasClients ||
        clampedIndex < 0 ||
        clampedIndex >= _tokenRanges.length) {
      return null;
    }

    final range = _tokenRanges[clampedIndex];
    final viewportBox =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    final rp = _findRenderParagraph(
      _paragraphKeys[range.paragraphIndex].currentContext?.findRenderObject(),
    );
    if (viewportBox == null ||
        rp == null ||
        !viewportBox.attached ||
        !rp.attached) {
      return null;
    }

    final boxes = rp.getBoxesForSelection(
      TextSelection(
        baseOffset: range.startOffset,
        extentOffset: range.endOffset,
      ),
    );
    if (boxes.isEmpty) {
      return null;
    }
    final paragraphTop =
        viewportBox.globalToLocal(rp.localToGlobal(Offset.zero)).dy;
    final box = boxes.first;
    final wordCenterY = paragraphTop + (box.top + box.bottom) / 2.0;
    final guideCenterY = _guideTop + (_guideHeight / 2.0);
    final delta = wordCenterY - guideCenterY;
    final maxExtent = widget.scrollController.position.maxScrollExtent;

    return (widget.scrollController.offset + delta).clamp(0.0, maxExtent);
  }

  Future<void> centerOnWord(int index, {bool animate = true}) async {
    scrollToWord(index, animate: animate, allowBackward: true);
  }

  void scrollToWord(
    int index, {
    bool animate = true,
    bool allowBackward = false,
  }) {
    if (!mounted ||
        widget.tokens.isEmpty ||
        !widget.scrollController.hasClients) {
      return;
    }

    final clampedIndex = index.clamp(0, widget.tokens.length - 1);
    final maxExtent = widget.scrollController.position.maxScrollExtent;

    double? desired;
    if (_wordTargetOffsets.length == widget.tokens.length) {
      desired = _wordTargetOffsets[clampedIndex].clamp(0.0, maxExtent);
    } else {
      desired = _measureDirectTargetOffset(clampedIndex);
    }
    if (desired == null) {
      return;
    }

    if (!allowBackward && _chaseTicker.isActive) {
      desired = math.max(_targetOffset, desired);
    } else if (!allowBackward && desired < widget.scrollController.offset - 2.0) {
      desired = widget.scrollController.offset;
    }

    if (!animate) {
      _stopChaseTicker();
      _targetOffset = desired;
      _currentVelocity = 0.0;
      widget.scrollController.jumpTo(desired);
      return;
    }

    _userDragCooldownUntil = null;
    _targetOffset = desired;
    _fastCatchUp = allowBackward ||
        (desired - widget.scrollController.offset).abs() > 140.0;
    if (!_chaseTicker.isActive) {
      _lastTickElapsed = Duration.zero;
      _chaseTicker.start();
    }
  }

  void _stopChaseTicker() {
    if (_chaseTicker.isActive) {
      _chaseTicker.stop();
    }
    _currentVelocity = 0.0;
    _lastTickElapsed = Duration.zero;
  }

  void _onChaseTick(Duration elapsed) {
    if (!mounted || _isUserScrolling || !widget.scrollController.hasClients) {
      _stopChaseTicker();
      return;
    }

    if (_lastTickElapsed == Duration.zero) {
      _lastTickElapsed = elapsed;
      return;
    }

    final dtSeconds = (elapsed - _lastTickElapsed).inMicroseconds / 1000000.0;
    _lastTickElapsed = elapsed;

    final maxExtent = widget.scrollController.position.maxScrollExtent;

    var predictionActive = false;
    if (widget.autoCenterActiveWord &&
        widget.enablePacePrediction &&
        widget.predictedPositionProvider != null &&
        _wordTargetOffsets.length == widget.tokens.length) {
      final predictedIndex = widget.predictedPositionProvider!();
      if (predictedIndex > widget.activeWordIndex + 0.02) {
        predictionActive = true;
        final predictedTarget = SmoothScrollDamper.interpolateWordOffset(
          _wordTargetOffsets,
          predictedIndex,
        ).clamp(0.0, maxExtent);
        if (predictedTarget > _targetOffset) {
          _targetOffset = predictedTarget;
        }
      }
    }

    final clampedTarget = _targetOffset.clamp(0.0, maxExtent);
    final currentOffset = widget.scrollController.offset;

    final result = SmoothScrollDamper.step(
      current: currentOffset,
      target: clampedTarget,
      velocity: _currentVelocity,
      dtSeconds: dtSeconds,
      smoothTime: _fastCatchUp ? 0.15 : 0.22,
      maxSpeed: _fastCatchUp ? 720.0 : 340.0,
    );

    _currentVelocity = result.velocity;
    widget.scrollController.jumpTo(result.value.clamp(0.0, maxExtent));

    final withinPaceWindow = predictionActive &&
        DateTime.now().difference(_lastWordAdvanceTime).inMilliseconds < 650;
    if (result.settled && !withinPaceWindow) {
      _stopChaseTicker();
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = math.max(12.0, _guideTop - 2.0);
    final bottomPadding =
        math.max(48.0, widget.height - _guideTop - _guideHeight);
    final effectiveOpacity =
        widget.oledBlackMode ? 1.0 : widget.overlayOpacity.clamp(0.0, 1.0);
    final hasBackdrop = effectiveOpacity > 0.001;
    final widthFraction = widget.textWidthFraction.clamp(
      PrompterSettings.minTextWidthFraction,
      PrompterSettings.maxTextWidthFraction,
    );

    return Align(
      alignment: widget.lensAlignZone.alignment,
      child: FractionallySizedBox(
        widthFactor: widthFraction,
        child: RepaintBoundary(
          child: Container(
            key: _viewportKey,
            height: widget.height,
            margin: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: hasBackdrop
                  ? Colors.black.withValues(alpha: effectiveOpacity)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(24),
              border: hasBackdrop
                  ? Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                      width: 1,
                    )
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (_lastLayoutWidth != constraints.maxWidth) {
                  _lastLayoutWidth = constraints.maxWidth;
                  _wordTargetOffsets = const <double>[];
                  _scheduleMetricsRecompute();
                }

                return Stack(
                  children: [
                    // Subtle neutral edge reading-line markers (no brown/peach fill behind text).
                    Positioned(
                      top: _guideTop,
                      left: 0,
                      right: 0,
                      height: _guideHeight,
                      child: IgnorePointer(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              width: 3.0,
                              height: _guideHeight * 0.50,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.30),
                                borderRadius: const BorderRadius.horizontal(
                                  right: Radius.circular(3.0),
                                ),
                              ),
                            ),
                            Container(
                              width: 3.0,
                              height: _guideHeight * 0.50,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.30),
                                borderRadius: const BorderRadius.horizontal(
                                  left: Radius.circular(3.0),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    NotificationListener<UserScrollNotification>(
                      onNotification: (notification) {
                        if (notification.direction != ScrollDirection.idle) {
                          if (!_isUserScrolling) {
                            _isUserScrolling = true;
                            _stopChaseTicker();
                            widget.onUserDragStart?.call();
                          }
                        } else {
                          if (_isUserScrolling) {
                            _isUserScrolling = false;
                            if (widget.scrollController.hasClients) {
                              _targetOffset = widget.scrollController.offset;
                            }
                            _userDragCooldownUntil = DateTime.now()
                                .add(const Duration(milliseconds: 1000));
                            widget.onUserDragEnd?.call();
                          }
                        }
                        return false;
                      },
                      child: Transform(
                        alignment: Alignment.center,
                        transform: widget.mirrorText
                            ? Matrix4.diagonal3Values(-1.0, 1.0, 1.0)
                            : Matrix4.identity(),
                        child: widget.tokens.isEmpty
                            ? const Center(
                                child: Text(
                                  'Waiting for teleprompter cues...',
                                  style: TextStyle(
                                    color: AppTheme.inkMuted,
                                    fontSize: 18,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black87,
                                        blurRadius: 6,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : SingleChildScrollView(
                                controller: widget.scrollController,
                                physics: const ClampingScrollPhysics(),
                                padding: EdgeInsets.fromLTRB(
                                  18,
                                  topPadding,
                                  18,
                                  bottomPadding,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (var p = 0;
                                        p < _paragraphs.length;
                                        p++) ...[
                                      _buildParagraphRichText(
                                        p,
                                        _paragraphs[p],
                                      ),
                                      if (p < _paragraphs.length - 1)
                                        SizedBox(height: widget.fontSize * 0.72),
                                    ],
                                  ],
                                ),
                              ),
                      ),
                    ),
                    if (hasBackdrop) ...[
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 18,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.black.withValues(
                                    alpha: widget.oledBlackMode
                                        ? 0.92
                                        : (effectiveOpacity * 0.85)
                                            .clamp(0.0, 0.75),
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        height: 18,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [
                                  Colors.black.withValues(
                                    alpha: widget.oledBlackMode
                                        ? 0.92
                                        : (effectiveOpacity * 0.85)
                                            .clamp(0.0, 0.75),
                                  ),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildParagraphRichText(int paragraphIdx, List<ScriptToken> tokens) {
    final spokenColor = Colors.white.withValues(alpha: 0.38);
    final unspokenColor = Colors.white.withValues(alpha: 0.98);

    // Strictly identical font metrics across every span — only `color` varies
    // so zero horizontal or vertical layout shift can occur while speaking.
    final baseStyle = TextStyle(
      fontSize: widget.fontSize,
      fontWeight: FontWeight.w600,
      height: 1.38,
      letterSpacing: 0.0,
      wordSpacing: 0.0,
      color: unspokenColor,
      shadows: [
        Shadow(
          color: Colors.black.withValues(alpha: 0.90),
          blurRadius: 6,
          offset: const Offset(0, 1.5),
        ),
        Shadow(
          color: Colors.black.withValues(alpha: 0.55),
          blurRadius: 12,
          offset: const Offset(0, 2),
        ),
      ],
    );

    final children = <InlineSpan>[];
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final isSpoken = token.index < widget.activeWordIndex;
      children.add(
        TextSpan(
          text: token.displayText,
          style: isSpoken ? TextStyle(color: spokenColor) : null,
          recognizer: _tapRecognizers[token.index],
        ),
      );
      if (i < tokens.length - 1) {
        children.add(
          TextSpan(
            text: ' ',
            style: isSpoken ? TextStyle(color: spokenColor) : null,
          ),
        );
      }
    }

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: children,
      ),
      key: _paragraphKeys[paragraphIdx],
      textAlign: TextAlign.left,
    );
  }
}
