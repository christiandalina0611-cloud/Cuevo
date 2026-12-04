import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:voice_prompter/main.dart';
import 'package:voice_prompter/services/storage_service.dart';

void main() {
  testWidgets(
      'Home hub presents separate modes and Teleprompter mode preserves script creation flow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);

    await tester.pumpWidget(VoicePrompterApp(storageService: storage));
    await tester.pumpAndSettle();

    expect(find.text('Cuevo'), findsOneWidget);
    expect(find.text('Teleprompter Mode'), findsOneWidget);
    expect(find.text('Interview Assistance Mode'), findsOneWidget);

    await tester.tap(find.text('Open Teleprompter'));
    await tester.pumpAndSettle();

    expect(find.text('VoicePrompter'), findsOneWidget);
    expect(find.text('Welcome to VoicePrompter'), findsOneWidget);
    expect(find.text('1 script ready'), findsOneWidget);
    expect(find.text('Record'), findsOneWidget);

    await tester.tap(find.text('New Script'));
    await tester.pumpAndSettle();

    expect(find.text('New Script'), findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).at(0),
      'My Test Script',
    );
    await tester.enterText(
      find.byType(TextField).at(1),
      'Testing creating and saving a script in VoicePrompter.',
    );
    await tester.pump();

    expect(find.text('8 words'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('My Test Script'), findsOneWidget);
    expect(find.text('2 scripts ready'), findsOneWidget);
  });
}
