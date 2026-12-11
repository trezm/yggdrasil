import 'package:material_ui/material_ui.dart';

import '../screens/home/home_screen.dart';
import '../screens/review/review_screen.dart';
import '../session/review_spec.dart';
import '../theme/ygg_theme.dart';
import 'app_services.dart';

/// The application: themes, the services scope and the first screen.
class YggdrasilApp extends StatelessWidget {
  const YggdrasilApp({super.key, required this.services, this.initialReview});

  final AppServices services;

  /// Opened on top of the home screen at start-up (command-line arguments).
  final ReviewSpec? initialReview;

  @override
  Widget build(BuildContext context) => AppScope(
    services: services,
    child: ValueListenableBuilder<ThemeMode>(
      valueListenable: services.themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Yggdrasil',
        debugShowCheckedModeBanner: false,
        theme: YggTheme.light(),
        darkTheme: YggTheme.dark(),
        themeMode: mode,
        // A navigator is only built with home, routes or onGenerateRoute.
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(builder: (_) => const HomeScreen()),
          if (initialReview case final spec?)
            MaterialPageRoute<void>(builder: (_) => ReviewScreen(spec: spec)),
        ],
      ),
    ),
  );
}
