import 'package:flutter/material.dart';
import 'screens/main_shell.dart';
import 'services/audio_manager.dart';
import 'services/download_manager.dart';
import 'services/focus_manager.dart';
import 'services/follow_manager.dart';
import 'services/library_manager.dart';
import 'services/theme_manager.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Future.wait([
    AudioManager.instance.initBackgroundService(),
    ThemeManager.instance.init(),
    LibraryManager.instance.init(),
    DownloadManager.instance.init(),
    SonicFocusManager.instance.init(),
    FollowManager.instance.init(),
  ]);

  runApp(const SonicApp());
}

class SonicApp extends StatelessWidget {
  const SonicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeManager.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'Sonic',
          debugShowCheckedModeBanner: false,
          theme: ThemeManager.instance.materialTheme,
          home: const MainShell(),
        );
      },
    );
  }
}
