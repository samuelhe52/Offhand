import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:prism_ui/prism_ui.dart';

import 'core.dart';
import 'desktop.dart';
import 'look.dart';
import 'scale.dart';
import 'shell/messages.dart';
import 'shell/shell.dart';
import 'ui_strings.dart';
import 'window.dart';

Future<void> main() async {
  ScaledBinding.ensureInitialized();
  await initializeDateFormatting();
  final desktop = Desktop(NativeCore());
  final show = FlutterError.onError;
  FlutterError.onError = (details) {
    show?.call(details);
    desktop.broke();
  };
  PlatformDispatcher.instance.onError = (_, _) {
    desktop.broke();
    // The system prints it.
    return false;
  };
  await desktop.load();
  followScale(desktop);
  runApp(OffhandApp(desktop: desktop));
}

class OffhandApp extends StatelessWidget {
  const OffhandApp({super.key, required this.desktop});

  final Desktop desktop;

  @override
  Widget build(BuildContext context) => DesktopScope(
    desktop: desktop,
    child: Builder(
      builder: (context) {
        final desktop = Desktop.of(context);
        final look = Look.of(desktop.prefs);
        return PrismApp(
          title: 'Offhand',
          debugShowCheckedModeBanner: false,
          themeMode: look.mode,
          theme: look.theme(Brightness.light),
          darkTheme: look.theme(Brightness.dark),
          liquidGlass: LiquidGlassQuality.standard,
          locale: desktop.chinese
              ? const Locale('zh', 'CN')
              : const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
          localizationsDelegates: [
            UiStringsDelegate(chinese: desktop.chinese),
            GlobalWidgetsLocalizations.delegate,
          ],
          builder: (context, child) => ValueListenableBuilder(
            valueListenable: AppWindow.still,
            builder: (context, still, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                  textScaler: ReadableText(media.textScaler),
                  disableAnimations: still || media.disableAnimations,
                ),
                child: ViewScope(
                  size: media.size,
                  // A narrow window is still a window, not a phone.
                  isMobile: false,
                  child: child!,
                ),
              );
            },
            child: Messages(child: child!),
          ),
          home: const Shell(),
        );
      },
    ),
  );
}
