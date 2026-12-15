import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config.dart';
import 'core/platform/native_bridge.dart';
import 'core/theme.dart';
import 'features/home/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Flutter errors go to the event log (Settings -> Журнал событий) as well as the console
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    LogApi.logEvent('app', details.exceptionAsString());
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    LogApi.logEvent('app', error.toString());
    return false;
  };
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const ProviderScope(child: IncarApp()));
}

class IncarApp extends StatelessWidget {
  const IncarApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const HomeScreen(),
    );
  }
}
