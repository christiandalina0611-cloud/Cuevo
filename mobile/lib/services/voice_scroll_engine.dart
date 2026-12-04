import 'dart:math' as math;

class ScriptToken {
  final int index;
  final String displayText;
  final String normalized;
  final int paragraphIndex;

  const ScriptToken({
    required this.index,
    required this.displayText,
    required this.normalized,
    required this.paragraphIndex,
  });

  bool get isMatchable => normalized.isNotEmpty;
}

class VoiceScrollEngine {
  static final RegExp _nonAlphanumeric = RegExp(r'[^\p{L}\p{N}]', unicode: true);
  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _lineBreak = RegExp(r'\r?\n');

  static const Set<String> _fillerWords = <String>{
    'um',
    'uh',
    'uhh',
    'umm',
    'er',
    'erm',
    'ah',
    'ahh',
    'hmm',
    'hm',
  };

  static const Set<String> _commonStopwords = <String>{
    'the',
    'and',
    'a',
    'an',
    'to',
    'of',
    'in',
    'is',
    'it',
    'that',
    'for',
    'on',
    'with',
    'as',
    'at',
    'be',
    'this',
    'we',
    'you',
    'are',
    'or',
    'by',
    'i',
    'so',
    'but',
    'not',
  };

  List<ScriptToken> _tokens;
  final int lookaheadWindow;
  final DateTime Function() _clock;

  int _currentIndex = 0;
  int _consumedSpokenCount = 0;
  List<String> _lastTranscriptWords = <String>[];

  // Adaptive speaking-pace tracking for subtle scroll prediction between STT ticks.
  final List<({DateTime at, int words})> _recentAdvances =
      <({DateTime at, int words})>[];
  DateTime? _lastAdvanceAt;
  DateTime? _lastSpeechActivityAt;
  double _estimatedWps = 0.0;

  VoiceScrollEngine(
    String script, {
    int lookaheadWindow = 12,
    DateTime Function()? clock,
  })  : lookaheadWindow = lookaheadWindow.clamp(6, 16),
        _clock = clock ?? DateTime.now,
        _tokens = tokenize(script) {
    _skipNonMatchableFromCurrent();
  }

  List<ScriptToken> get tokens => _tokens;

  int get currentIndex => _currentIndex;

  bool get isComplete => _currentIndex >= _tokens.length;

  double get estimatedWordsPerSecond => _estimatedWps;

  int get totalMatchableWords =>
      _tokens.where((token) => token.isMatchable).length;

  double get progress {
    if (_tokens.isEmpty) {
      return 0.0;
    }
    return (_currentIndex / _tokens.length).clamp(0.0, 1.0);
  }

  /// Appends/updates streamed script tokens while preserving current speaking
  /// progress (_currentIndex & speech buffer) whenever the spoken prefix matches.
  bool updateStreamingScript(String fullScript) {
    final nextTokens = tokenize(fullScript);
    if (_tokens.isEmpty) {
      _tokens = nextTokens;
      _currentIndex = 0;
      _skipNonMatchableFromCurrent();
      return true;
    }

    final checkLimit = math.min(
      _currentIndex,
      math.min(_tokens.length, nextTokens.length),
    );
    var prefixMatches = nextTokens.length >= _currentIndex;
    if (prefixMatches) {
      for (var i = 0; i < checkLimit; i++) {
        if (_tokens[i].normalized != nextTokens[i].normalized) {
          prefixMatches = false;
          break;
        }
      }
    }

    _tokens = nextTokens;
    if (prefixMatches) {
      _currentIndex = _currentIndex.clamp(0, _tokens.length);
      _skipNonMatchableFromCurrent();
      return true;
    }

    reset();
    return false;
  }

  void replaceScript(String fullScript) {
    _tokens = tokenize(fullScript);
    reset();
  }

  static List<ScriptToken> tokenize(String script) {
    final trimmed = script.trim();
    if (trimmed.isEmpty) {
      return const <ScriptToken>[];
    }

    final result = <ScriptToken>[];
    final lines = trimmed.split(_lineBreak);
    var paragraphIndex = 0;

    for (final line in lines) {
      final lineTrimmed = line.trim();
      if (lineTrimmed.isEmpty) {
        continue;
      }

      final parts = lineTrimmed.split(_whitespace);
      for (final raw in parts) {
        if (raw.isEmpty) {
          continue;
        }
        result.add(
          ScriptToken(
            index: result.length,
            displayText: raw,
            normalized: normalizeWord(raw),
            paragraphIndex: paragraphIndex,
          ),
        );
      }
      paragraphIndex++;
    }

    return List<ScriptToken>.unmodifiable(result);
  }

  static String normalizeWord(String raw) {
    return raw.toLowerCase().replaceAll(_nonAlphanumeric, '');
  }

  static int levenshtein(String a, String b) {
    if (a == b) {
      return 0;
    }
    if (a.isEmpty) {
      return b.length;
    }
    if (b.isEmpty) {
      return a.length;
    }

    var previous = List<int>.generate(b.length + 1, (index) => index);
    var current = List<int>.filled(b.length + 1, 0);

    for (var i = 0; i < a.length; i++) {
      current[0] = i + 1;
      final aUnit = a.codeUnitAt(i);
      for (var j = 0; j < b.length; j++) {
        final cost = aUnit == b.codeUnitAt(j) ? 0 : 1;
        current[j + 1] = math.min(
          math.min(current[j] + 1, previous[j + 1] + 1),
          previous[j] + cost,
        );
      }
      final temp = previous;
      previous = current;
      current = temp;
    }

    return previous[b.length];
  }

  static double wordSimilarity(
    String spoken,
    String target, {
    bool isLivePartial = false,
  }) {
    if (spoken.isEmpty || target.isEmpty) {
      return 0.0;
    }
    if (spoken == target) {
      return 1.0;
    }

    final minLen = math.min(spoken.length, target.length);
    final maxLen = math.max(spoken.length, target.length);

    if (minLen <= 2) {
      return 0.0;
    }

    // Early partial/syllable prefix locking for distinctive words.
    if (isLivePartial &&
        spoken.length >= 4 &&
        target.length >= 5 &&
        !_commonStopwords.contains(target) &&
        target.startsWith(spoken)) {
      return 0.88;
    }

    if (minLen >= 3 &&
        (target.startsWith(spoken) || spoken.startsWith(target))) {
      return (minLen / maxLen) >= 0.5 ? 0.88 : 0.78;
    }

    if (maxLen < 4) {
      return 0.0;
    }

    final dist = levenshtein(spoken, target);
    final ratio = 1.0 - (dist / maxLen);

    if (dist == 1 && maxLen >= 4) {
      return math.max(ratio, 0.85);
    }
    if (dist <= 2 && maxLen >= 6) {
      return math.max(ratio, 0.78);
    }

    return ratio >= 0.75 ? ratio : 0.0;
  }

  int processRecognizedText(String recognizedText, {bool isFinal = false}) {
    if (tokens.isEmpty || isComplete) {
      return _currentIndex;
    }

    final now = _clock();
    final windowFillersAllowed = _fillersInCurrentWindow();
    final spokenWords = recognizedText
        .trim()
        .split(_whitespace)
        .map(normalizeWord)
        .where(
          (w) =>
              w.isNotEmpty &&
              (!_fillerWords.contains(w) || windowFillersAllowed.contains(w)),
        )
        .toList();

    if (spokenWords.isEmpty) {
      if (isFinal) {
        resetSpeechSession();
      }
      return _currentIndex;
    }

    // Detect recognizer session reset or partial revision shrinkage.
    if (spokenWords.length < _consumedSpokenCount) {
      final isSessionReset = _lastTranscriptWords.isNotEmpty &&
          spokenWords.first != _lastTranscriptWords.first &&
          _consumedSpokenCount >= 1;
      if (isSessionReset) {
        _consumedSpokenCount = 0;
      } else {
        _consumedSpokenCount = math.max(0, spokenWords.length - 1);
      }
    }

    var startIdx = _consumedSpokenCount;
    if (spokenWords.length - startIdx > 10) {
      startIdx = spokenWords.length - 10;
    }

    final previousIndex = _currentIndex;
    var cursor = _currentIndex;
    var lastMatchedSpokenIdx = -1;

    for (var k = startIdx; k < spokenWords.length; k++) {
      if (cursor >= tokens.length) {
        break;
      }

      final spoken = spokenWords[k];
      final isTrailingPartial = !isFinal && k == spokenWords.length - 1;
      final maxLookaheadIndex =
          math.min(tokens.length - 1, cursor + lookaheadWindow);

      var matchedTokenIndex = -1;

      for (var j = cursor; j <= maxLookaheadIndex; j++) {
        final token = tokens[j];
        if (!token.isMatchable) {
          continue;
        }

        final allowLivePrefix = isTrailingPartial &&
            _isUniquePrefixInWindow(spoken, j, cursor, maxLookaheadIndex);
        final score = wordSimilarity(
          spoken,
          token.normalized,
          isLivePartial: allowLivePrefix,
        );
        if (score < 0.75) {
          continue;
        }

        final matchableDistance = _matchableDistance(cursor, j);

        if (matchableDistance <= 2) {
          matchedTokenIndex = j;
          break;
        }

        // Lookahead distance 3..lookaheadWindow: require either bigram confirmation
        // or a strong non-stopword content word match to prevent false jumps.
        final prevMatchableIdx = _previousMatchableIndex(j);
        final bigramConfirmed = k > 0 &&
            prevMatchableIdx >= 0 &&
            wordSimilarity(
                  spokenWords[k - 1],
                  tokens[prevMatchableIdx].normalized,
                ) >=
                0.75;

        final strongContentMatch =
            !_commonStopwords.contains(token.normalized) &&
                token.normalized.length >= 4 &&
                score >= 0.85;

        if (bigramConfirmed || strongContentMatch) {
          matchedTokenIndex = j;
          break;
        }
      }

      if (matchedTokenIndex >= 0) {
        cursor = matchedTokenIndex + 1;
        while (cursor < tokens.length && !tokens[cursor].isMatchable) {
          cursor++;
        }
        lastMatchedSpokenIdx = k;
      }
    }

    _currentIndex = cursor;

    final advancedMatchable = _matchableDistance(previousIndex, _currentIndex);
    if (advancedMatchable > 0) {
      _recordPaceSample(now, advancedMatchable);
      _lastAdvanceAt = now;
      _lastSpeechActivityAt = now;
    } else if (!_wordsEqual(spokenWords, _lastTranscriptWords)) {
      _lastSpeechActivityAt = now;
    }

    if (lastMatchedSpokenIdx >= 0) {
      _consumedSpokenCount = lastMatchedSpokenIdx + 1;
    } else if (spokenWords.length - _consumedSpokenCount > 10) {
      _consumedSpokenCount = spokenWords.length - 10;
    }

    _lastTranscriptWords = spokenWords;

    if (isFinal) {
      resetSpeechSession();
    }

    return _currentIndex;
  }

  /// Subtle predicted scroll position ahead of `_currentIndex` (clamped to max 1.8 words)
  /// derived from recent speaking cadence. Pauses immediately when silent > 650ms.
  double computePredictedPosition({DateTime? now}) {
    if (tokens.isEmpty) {
      return 0.0;
    }
    if (isComplete || _currentIndex <= 0 || _estimatedWps <= 0) {
      return _currentIndex.toDouble();
    }

    final ts = now ?? _clock();
    final lastActivity = _lastSpeechActivityAt;
    final lastAdvance = _lastAdvanceAt;
    if (lastActivity == null || lastAdvance == null) {
      return _currentIndex.toDouble();
    }

    if (ts.difference(lastActivity).inMilliseconds > 650) {
      return _currentIndex.toDouble();
    }

    final sinceAdvanceSec = math.max(
      0.0,
      ts.difference(lastAdvance).inMicroseconds / 1000000.0,
    );
    final leadWords = (sinceAdvanceSec * _estimatedWps * 0.72).clamp(0.0, 1.8);
    return (_currentIndex + leadWords).clamp(0.0, (tokens.length - 1).toDouble());
  }

  void _recordPaceSample(DateTime now, int words) {
    _recentAdvances.add((at: now, words: words));
    _recentAdvances.removeWhere(
      (sample) => now.difference(sample.at).inMilliseconds > 4000,
    );
    if (_recentAdvances.length > 8) {
      _recentAdvances.removeRange(0, _recentAdvances.length - 8);
    }

    if (_recentAdvances.length < 2) {
      return;
    }

    final spanMs =
        now.difference(_recentAdvances.first.at).inMilliseconds;
    if (spanMs < 180) {
      return;
    }
    // Sum words arrived after the initial sample timestamp.
    var trailingWords = 0;
    for (var i = 1; i < _recentAdvances.length; i++) {
      trailingWords += _recentAdvances[i].words;
    }
    if (trailingWords <= 0) {
      return;
    }
    final rawWps = trailingWords / (spanMs / 1000.0);
    _estimatedWps = rawWps.clamp(1.2, 5.5);
  }

  bool _isUniquePrefixInWindow(
    String spoken,
    int candidateIndex,
    int windowStart,
    int windowEnd,
  ) {
    if (spoken.length < 4) {
      return false;
    }
    final candidateNorm = tokens[candidateIndex].normalized;
    if (!candidateNorm.startsWith(spoken) || _commonStopwords.contains(candidateNorm)) {
      return false;
    }
    for (var i = windowStart; i <= windowEnd; i++) {
      if (i == candidateIndex || !tokens[i].isMatchable) {
        continue;
      }
      if (tokens[i].normalized.startsWith(spoken)) {
        return false;
      }
    }
    return true;
  }

  static bool _wordsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  void resetSpeechSession() {
    _consumedSpokenCount = 0;
    _lastTranscriptWords = <String>[];
    _lastSpeechActivityAt = null;
  }

  void _clearPaceTracking() {
    _recentAdvances.clear();
    _lastAdvanceAt = null;
    _lastSpeechActivityAt = null;
    _estimatedWps = 0.0;
  }

  void jumpToWord(int index) {
    if (tokens.isEmpty) {
      _currentIndex = 0;
      _clearPaceTracking();
      return;
    }
    _currentIndex = index.clamp(0, tokens.length);
    _skipNonMatchableFromCurrent();
    _clearPaceTracking();
    // Ignore words already sitting in the active STT partial buffer so tracking
    // resumes cleanly from the tapped word.
    _consumedSpokenCount = _lastTranscriptWords.length;
  }

  void reset() {
    _currentIndex = 0;
    _skipNonMatchableFromCurrent();
    resetSpeechSession();
    _clearPaceTracking();
  }

  void _skipNonMatchableFromCurrent() {
    while (_currentIndex < tokens.length && !tokens[_currentIndex].isMatchable) {
      _currentIndex++;
    }
  }

  Set<String> _fillersInCurrentWindow() {
    if (tokens.isEmpty || _currentIndex >= tokens.length) {
      return const <String>{};
    }
    final end = math.min(tokens.length - 1, _currentIndex + lookaheadWindow);
    final allowed = <String>{};
    for (var i = _currentIndex; i <= end; i++) {
      final norm = tokens[i].normalized;
      if (_fillerWords.contains(norm)) {
        allowed.add(norm);
      }
    }
    return allowed;
  }

  int _matchableDistance(int fromIndex, int toIndex) {
    var distance = 0;
    for (var i = fromIndex; i < toIndex; i++) {
      if (tokens[i].isMatchable) {
        distance++;
      }
    }
    return distance;
  }

  int _previousMatchableIndex(int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (tokens[i].isMatchable) {
        return i;
      }
    }
    return -1;
  }
}
