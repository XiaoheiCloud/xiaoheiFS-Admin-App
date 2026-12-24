import 'package:app_updater/app_updater.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'widgets/console.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'screens/login_screen.dart';
import 'screens/root_scaffold.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Colors.white,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
  }
  final appState = AppState();
  await appState.load();
  runApp(MyApp(appState: appState));
}

final adminNavigator = GlobalKey<NavigatorState>();

class MyApp extends StatelessWidget {
  final AppState appState;

  const MyApp({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: appState,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) => UpdateGate(
          spec: const UpdateSpec(
            'xiaoheifs-admin',
            'XiaoheiCloud/xiaoheiFS-Admin-App',
            'X93cK9LOkKUsvRVjzyNot/BHNx6yGaoFiwwVxT61+tM=',
          ),
          child: child!,
        ),
        supportedLocales: const [Locale("zh", "CN"), Locale("en", "US")],
        locale: const Locale("zh", "CN"),
        localizationsDelegates: const [
          ...GlobalMaterialLocalizations.delegates,
          FlutterQuillLocalizations.delegate,
        ],
        title: '\u4e91\u4eab\u4e92\u8054\u7ba1\u7406\u7aef',
        theme: consoleTheme(),
        navigatorKey: adminNavigator,
        home: Consumer<AppState>(
          builder: (context, state, _) {
            if (!state.isReady) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            if (!state.isLoggedIn) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!state.isLoggedIn) {
                  adminNavigator.currentState?.popUntil((r) => r.isFirst);
                }
              });
            }
            return state.isLoggedIn
                ? RootScaffold(
                    key: ValueKey((
                      state.session?.apiUrl,
                      state.session?.username,
                      state.session?.authType,
                    )),
                  )
                : const LoginScreen();
          },
        ),
      ),
    );
  }
}
