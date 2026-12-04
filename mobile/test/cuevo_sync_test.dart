import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voice_prompter/models/interview_profile.dart';
import 'package:voice_prompter/models/prompter_settings.dart';
import 'package:voice_prompter/services/cuevo_sync_service.dart';
import 'package:voice_prompter/services/storage_service.dart';
import 'package:voice_prompter/services/voice_scroll_engine.dart';
import 'package:voice_prompter/theme/app_theme.dart';
import 'package:voice_prompter/widgets/teleprompter_overlay.dart';

List<Rect> _extractTokenBoxes(
  RenderParagraph rp,
  List<ScriptToken> tokens,
) {
  final rects = <Rect>[];
  var offset = 0;
  for (var i = 0; i < tokens.length; i++) {
    final len = tokens[i].displayText.length;
    final boxes = rp.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + len),
    );
    expect(boxes, isNotEmpty);
    rects.add(boxes.first.toRect());
    offset += len + (i < tokens.length - 1 ? 1 : 0);
  }
  return rects;
}

void main() {
  group('VoiceScrollEngine streaming updates', () {
    test('updateStreamingScript preserves active word index when tokens append', () {
      final engine = VoiceScrollEngine(
        'I designed a distributed ingestion pipeline',
      );

      engine.processRecognizedText('i designed a');
      expect(engine.currentIndex, 3);

      final preserved = engine.updateStreamingScript(
        'I designed a distributed ingestion pipeline handling 50k events per second.',
      );

      expect(preserved, isTrue);
      expect(engine.currentIndex, 3);
      expect(engine.tokens.length, 11);

      engine.processRecognizedText('i designed a distributed ingestion');
      expect(engine.currentIndex, 5);
    });

    test('updateStreamingScript resets gracefully if prefix diverges', () {
      final engine = VoiceScrollEngine('Initial draft words here.');
      engine.processRecognizedText('initial draft');
      expect(engine.currentIndex, 2);

      final preserved = engine.updateStreamingScript(
        'Completely rewritten answer starting fresh.',
      );
      expect(preserved, isFalse);
      expect(engine.currentIndex, 0);
    });
  });

  group('CuevoQrPayload parsing', () {
    test('parses valid JSON and ws:// payloads and rejects invalid input', () {
      final jsonParsed = CuevoQrPayload.tryParse(
        '{"app":"cuevo","v":1,"host":"192.168.1.42","port":8765,"pin":"4829"}',
      );
      expect(jsonParsed, isNotNull);
      expect(jsonParsed!.host, '192.168.1.42');
      expect(jsonParsed.port, 8765);
      expect(jsonParsed.pin, '4829');

      final uriParsed = CuevoQrPayload.tryParse(
        'ws://10.0.0.15:8765/ws/mobile?pin=0192',
      );
      expect(uriParsed, isNotNull);
      expect(uriParsed!.host, '10.0.0.15');
      expect(uriParsed.port, 8765);
      expect(uriParsed.pin, '0192');

      expect(CuevoQrPayload.tryParse('not-a-qr-payload'), isNull);
      expect(CuevoQrPayload.tryParse('{"app":"other","host":"1.1.1.1"}'), isNull);
    });
  });

  group('PrompterSettings OLED and LensAlignZone persistence', () {
    test('defaults overlayOpacity to 0.0 and round-trips new settings', () {
      const defaults = PrompterSettings();
      expect(defaults.overlayOpacity, 0.0);

      final legacy = PrompterSettings.fromJson(<String, dynamic>{
        'fontSize': 30,
      });
      expect(legacy.overlayOpacity, 0.0);
      expect(legacy.oledBlackMode, isFalse);
      expect(legacy.lensAlignZone, LensAlignZone.topCenter);
      expect(legacy.textWidthFraction, 1.0);

      const updated = PrompterSettings(
        overlayOpacity: 0.45,
        oledBlackMode: true,
        lensAlignZone: LensAlignZone.topRight,
        textWidthFraction: 0.72,
      );
      final restored = PrompterSettings.fromJson(updated.toJson());
      expect(restored.overlayOpacity, closeTo(0.45, 0.001));
      expect(restored.oledBlackMode, isTrue);
      expect(restored.lensAlignZone, LensAlignZone.topRight);
      expect(restored.textWidthFraction, closeTo(0.72, 0.001));
    });
  });

  group('TeleprompterOverlay zero-reflow, no-brown-highlight & OLED behavior', () {
    testWidgets(
        'renders single Text.rich paragraph with zero word shifting and no peach/brown highlight',
        (WidgetTester tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      final engine = VoiceScrollEngine(
        'Distributed telemetry pipelines scale predictably when partitioning and backpressure remain balanced across every service node.',
      );

      Widget buildOverlay(int activeIndex, {bool oled = false}) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: TeleprompterOverlay(
                  tokens: engine.tokens,
                  activeWordIndex: activeIndex,
                  fontSize: 28,
                  overlayOpacity: 0.0,
                  mirrorText: false,
                  scrollController: scrollController,
                  onWordTap: (_) {},
                  oledBlackMode: oled,
                  lensAlignZone: LensAlignZone.topLeft,
                  textWidthFraction: 1.0,
                ),
              ),
            ),
          ),
        );
      }

      // 1. Render at activeWordIndex = 0 and verify transparent container + baseline layout boxes
      await tester.pumpWidget(buildOverlay(0));
      await tester.pumpAndSettle();

      final transparentContainer = tester.widget<Container>(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(24),
        ),
      );
      expect(
        (transparentContainer.decoration as BoxDecoration).color,
        Colors.transparent,
      );

      final richFinder = find.byWidgetPredicate((w) => w is RichText);
      expect(richFinder, findsOneWidget);
      final rp0 = tester.renderObject<RenderParagraph>(richFinder);
      final baselineBoxes = _extractTokenBoxes(rp0, engine.tokens);

      // 2. Advance activeWordIndex = 5 and = 10 -> assert 0.0px shift and NO peach/brown color
      for (final activeIdx in <int>[5, 10]) {
        await tester.pumpWidget(buildOverlay(activeIdx));
        await tester.pumpAndSettle();

        final rp = tester.renderObject<RenderParagraph>(richFinder);
        final currentBoxes = _extractTokenBoxes(rp, engine.tokens);
        expect(currentBoxes.length, baselineBoxes.length);

        for (var i = 0; i < baselineBoxes.length; i++) {
          expect(currentBoxes[i].left, closeTo(baselineBoxes[i].left, 0.001));
          expect(currentBoxes[i].top, closeTo(baselineBoxes[i].top, 0.001));
          expect(currentBoxes[i].right, closeTo(baselineBoxes[i].right, 0.001));
          expect(currentBoxes[i].bottom, closeTo(baselineBoxes[i].bottom, 0.001));
        }

        // Verify spans have NO peach/brown highlight and identical typography
        final rootSpan = rp.text as TextSpan;
        rootSpan.visitChildren((span) {
          if (span is TextSpan && span.style != null) {
            expect(span.style!.color, isNot(AppTheme.accentPeach));
            expect(span.style!.backgroundColor, isNull);
            expect(span.style!.fontWeight, isNull);
          }
          return true;
        });
      }

      // 3. Verify OLED pure black mode + streaming text append
      engine.updateStreamingScript(
        '${engine.tokens.map((t) => t.displayText).join(' ')} twelve.',
      );
      await tester.pumpWidget(buildOverlay(5, oled: true));
      await tester.pumpAndSettle();

      expect(find.textContaining('twelve.'), findsOneWidget);
      final oledContainer = tester.widget<Container>(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(24),
        ),
      );
      expect(
        (oledContainer.decoration as BoxDecoration).color,
        Colors.black,
      );
    });
  });

  group('Mobile InterviewProfile persistence and CuevoSyncService diagnostics', () {
    test('round-trips MobileInterviewProfile and MobileAiSettings via StorageService',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      const profile = MobileInterviewProfile(
        personalContext: '10 years scaling payment rails',
        targetRole: 'Staff Backend Engineer',
        resumeText: 'Led idempotent settlement APIs.',
        resumeFileName: 'resume.pdf',
        extraNotes: 'Mention 99.999% uptime',
        tone: 'behavioral_star',
        defaultAnswerFormat: 'natural_flow',
      );
      await storage.saveInterviewProfile(profile);
      final loadedProfile = storage.loadInterviewProfile();
      expect(loadedProfile.targetRole, 'Staff Backend Engineer');
      expect(loadedProfile.personalContext, '10 years scaling payment rails');
      expect(loadedProfile.resumeFileName, 'resume.pdf');
      expect(loadedProfile.tone, 'behavioral_star');
      expect(loadedProfile.toSyncPayload()['type'], 'sync_profile');

      const ai = MobileAiSettings(
        llmProvider: 'openai_compatible',
        openaiApiKey: 'sk-test-1234',
        openaiModel: 'gpt-4o-mini',
        sttProvider: 'deepgram',
      );
      await storage.saveAiSettings(ai);
      final loadedAi = storage.loadAiSettings();
      expect(loadedAi.llmProvider, 'openai_compatible');
      expect(loadedAi.hasActiveApiKey, isTrue);
      expect(loadedAi.toSyncPayload()['openai_api_key'], 'sk-test-1234');
    });

    test('testConnection diagnoses reachable, wrong PIN, and network errors cleanly',
        () async {
      final mockOk = MockClient((req) async {
        if (req.url.path == '/api/health') {
          return http.Response(jsonEncode(<String, dynamic>{'ok': true}), 200);
        }
        if (req.url.path == '/api/pairing/verify') {
          return http.Response(jsonEncode(<String, dynamic>{'ok': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final serviceOk = CuevoSyncService(httpClient: mockOk);
      addTearDown(serviceOk.dispose);
      final okRes = await serviceOk.testConnection(
        host: '192.168.1.50',
        port: 8765,
        pin: '1234',
      );
      expect(okRes.ok, isTrue);
      expect(okRes.reachable, isTrue);
      expect(okRes.authenticated, isTrue);

      final mockBadPin = MockClient((req) async {
        if (req.url.path == '/api/health') {
          return http.Response(jsonEncode(<String, dynamic>{'ok': true}), 200);
        }
        return http.Response(
          jsonEncode(<String, dynamic>{'detail': 'Invalid or expired pairing PIN'}),
          401,
        );
      });

      final serviceBadPin = CuevoSyncService(httpClient: mockBadPin);
      addTearDown(serviceBadPin.dispose);
      final badPinRes = await serviceBadPin.testConnection(
        host: '192.168.1.50',
        port: 8765,
        pin: '9999',
      );
      expect(badPinRes.ok, isFalse);
      expect(badPinRes.reachable, isTrue);
      expect(badPinRes.authenticated, isFalse);
      expect(serviceBadPin.state, CuevoConnectionState.error);

      final mockNoRoute = MockClient((req) async {
        throw const SocketException('No route to host');
      });
      final serviceNoRoute = CuevoSyncService(httpClient: mockNoRoute);
      addTearDown(serviceNoRoute.dispose);
      final netRes = await serviceNoRoute.testConnection(
        host: '192.168.1.50',
        port: 8765,
        pin: '1234',
      );
      expect(netRes.ok, isFalse);
      expect(netRes.reachable, isFalse);
      expect(serviceNoRoute.state, CuevoConnectionState.error);
      expect(serviceNoRoute.lastError, isNotNull);
    });
  });
}
