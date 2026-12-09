import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'screens/admin_screen.dart';
import 'screens/home_screen.dart';
import 'screens/host_screen.dart';
import 'screens/join_screen.dart';
import 'screens/player_screen.dart';
import 'services/admin_auth.dart';
import 'theme/app_colors.dart';
import 'widgets/christmas_background.dart';

void main() {
  runApp(const ZyeuxApp());
}

/// Routes (hash URLs, so a reload works on GitHub Pages):
///
///   #/                 home: "Join" or "Host"
///   #/join/ABCD        join screen, code pre-filled (the TV's QR code)
///   #/play/ABCD        a player's phone during the game
///   #/admin            host: passphrase, questions (eye photos + names), new game
///   #/host/ABCD        the TV screen of a running game
class ZyeuxApp extends StatelessWidget {
  const ZyeuxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AdminAuth()..load(),
      child: MaterialApp(
        title: 'Zyeux',
        debugShowCheckedModeBanner: false,
        theme: AppColors.theme,
        builder: (context, child) => ChristmasBackground(child: child!),
        onGenerateRoute: (settings) => _route(settings.name),
        // Only the screen in the URL - not Flutter's default of also
        // stacking every parent path (/play, then /play/ABCD) under it.
        onGenerateInitialRoutes: (name) => [_route(name)],
      ),
    );
  }

  static Route<void> _route(String? name) => MaterialPageRoute(
        settings: RouteSettings(name: name),
        builder: (_) => _screenFor(Uri.parse(name ?? '/')),
      );

  static Widget _screenFor(Uri uri) {
    final segments = uri.pathSegments;
    final code = segments.length > 1 ? segments[1].toUpperCase() : null;
    return switch (segments.firstOrNull) {
      'join' => JoinScreen(initialCode: code),
      'play' when code != null => PlayerScreen(code: code),
      'admin' => const AdminScreen(),
      'host' when code != null => HostScreen(code: code),
      _ => const HomeScreen(),
    };
  }
}
