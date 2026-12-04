import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voice_prompter/models/prompter_settings.dart';
import 'package:voice_prompter/services/cuevo_sync_service.dart';
import 'package:voice_prompter/services/voice_scroll_engine.dart';
import 'package:voice_prompter/widgets/teleprompter_overlay.dart';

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

  group('TeleprompterOverlay OLED & streaming widget behavior', () {
    testWidgets('renders transparent default backdrop and OLED black mode without brown pills',
        (WidgetTester tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      final initialEngine = VoiceScrollEngine(
        'One two three four five six seven eight nine ten.',
      );

      // Default transparent 0% scrim
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TeleprompterOverlay(
              tokens: initialEngine.tokens,
              activeWordIndex: 2,
              fontSize: 28,
              overlayOpacity: 0.0,
              mirrorText: false,
              scrollController: scrollController,
              onWordTap: (_) {},
              oledBlackMode: false,
              lensAlignZone: LensAlignZone.topLeft,
              textWidthFraction: 0.80,
            ),
          ),
        ),
      );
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
      final transparentDeco = transparentContainer.decoration as BoxDecoration;
      expect(transparentDeco.color, Colors.transparent);

      // OLED Pure Black mode + streaming append
      initialEngine.updateStreamingScript(
        'One two three four five six seven eight nine ten eleven twelve.',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TeleprompterOverlay(
              tokens: initialEngine.tokens,
              activeWordIndex: 2,
              fontSize: 28,
              overlayOpacity: 0.0,
              mirrorText: false,
              scrollController: scrollController,
              onWordTap: (_) {},
              oledBlackMode: true,
              lensAlignZone: LensAlignZone.topLeft,
              textWidthFraction: 0.80,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('twelve.'), findsOneWidget);
      final oledContainer = tester.widget<Container>(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius ==
                  BorderRadius.circular(24),
        ),
      );
      final oledDeco = oledContainer.decoration as BoxDecoration;
      expect(oledDeco.color, Colors.black);
    });
  });
}
