import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'features/auth_screens.dart';
import 'features/home_screen.dart';
import 'features/onboarding_screen.dart';
import 'theme/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState()..init(),
      child: const EyoApp(),
    ),
  );
}

class EyoApp extends StatefulWidget {
  const EyoApp({super.key});

  @override
  State<EyoApp> createState() => _EyoAppState();
}

class _EyoAppState extends State<EyoApp> with WidgetsBindingObserver {
  StreamSubscription<List<ConnectivityResult>>? _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      _sub = Connectivity().onConnectivityChanged.listen((r) {
        if (!r.contains(ConnectivityResult.none) && mounted) {
          context.read<AppState>().syncOffline();
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<AppState>().refreshReader('app resumed');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Eyo',
      navigatorKey: context.read<AppState>().navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: buildEyoTheme(),
      home: const _Root(),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    if (!s.ready) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: EyoColors.black)),
      );
    }
    if (!s.hasPin) return const OnboardingScreen();
    if (!s.loggedIn) return const LoginScreen();
    return const HomeScreen();
  }
}
