import 'package:material_ui/material_ui.dart';

import 'screens/script_library_screen.dart';
import 'services/cuevo_sync_service.dart';
import 'services/storage_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storageService = await StorageService.create();
  final syncService = CuevoSyncService(storageService: storageService);
  syncService.autoReconnectIfConfigured();
  runApp(
    VoicePrompterApp(
      storageService: storageService,
      syncService: syncService,
    ),
  );
}

class VoicePrompterApp extends StatelessWidget {
  final StorageService? storageService;
  final CuevoSyncService? syncService;

  const VoicePrompterApp({
    super.key,
    this.storageService,
    this.syncService,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VoicePrompter',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: AppTheme.darkTheme,
      home: ScriptLibraryScreen(
        storageService: storageService,
        syncService: syncService,
      ),
    );
  }
}
