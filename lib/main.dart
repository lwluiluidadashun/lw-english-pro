import 'package:material_ui/material_ui.dart';

import 'db.dart';
import 'dict.dart';
import 'screens/library_screen.dart';
import 'screens/resources_screen.dart';
import 'screens/review_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/stats_screen.dart';
import 'settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.init();
  await AppDb.instance.db;
  // 词典后台预热，不阻塞启动
  DictService.ensureLoaded().catchError((_) {});
  runApp(const EngProApp());
}

class EngProApp extends StatefulWidget {
  const EngProApp({super.key});

  @override
  State<EngProApp> createState() => _EngProAppState();
}

class _EngProAppState extends State<EngProApp> {
  @override
  void initState() {
    super.initState();
    AppSettings.themeRevision.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    AppSettings.themeRevision.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  ThemeData _theme(Color seed, Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        centerTitle: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final seed = AppSettings.skin.seed;
    return MaterialApp(
      title: '李武英语进阶',
      debugShowCheckedModeBanner: false,
      theme: _theme(seed, Brightness.light),
      darkTheme: _theme(seed, Brightness.dark),
      themeMode: AppSettings.themeMode,
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (_index) {
      case 0:
        body = const LibraryScreen();
        break;
      case 1:
        body = ResourcesScreen(onGoLibrary: () => setState(() => _index = 0));
        break;
      case 2:
        body = const ReviewScreen();
        break;
      case 3:
        body = const StatsScreen();
        break;
      default:
        body = const SettingsScreen();
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music), label: '学习'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: '资源'),
          NavigationDestination(icon: Icon(Icons.style_outlined), selectedIcon: Icon(Icons.style), label: '复习'),
          NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: '统计'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: '设置'),
        ],
      ),
    );
  }
}
