import 'dart:io' show Platform;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/rule.dart';
import 'screens/browser_screen.dart';
import 'services/login_vault.dart';
import 'services/settings_store.dart';
import 'services/usage_tracker.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final rules = await Rule.loadBuiltIn();
  runApp(
    InstaApp(
      settings: SettingsStore(prefs, rules),
      usage: UsageTracker(prefs),
      vault: LoginVault(),
    ),
  );
}

class InstaApp extends StatefulWidget {
  const InstaApp({
    super.key,
    required this.settings,
    required this.usage,
    required this.vault,
  });

  final SettingsStore settings;
  final UsageTracker usage;
  final LoginVault vault;

  @override
  State<InstaApp> createState() => _InstaAppState();
}

class _InstaAppState extends State<InstaApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Count time only while the app is on screen.
    widget.usage.start();
    _lifecycle = AppLifecycleListener(
      onResume: widget.usage.start,
      onInactive: widget.usage.stop,
      onPause: widget.usage.stop,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // iOS 26+: native Liquid Glass controls. iOS 18 and older: Cupertino.
    // Android: Material 3.
    return AdaptiveApp(
      title: 'Insta',
      themeMode: ThemeMode.system,
      materialLightTheme: instaTheme(Brightness.light),
      materialDarkTheme: instaTheme(Brightness.dark),
      cupertinoLightTheme: instaCupertinoTheme(Brightness.light),
      cupertinoDarkTheme: instaCupertinoTheme(Brightness.dark),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en')],
      // On iOS the app is a CupertinoApp. The few Material pieces we use
      // (progress bar, reorderable list) still get our theme and a messenger.
      builder: (context, child) => Platform.isIOS
          ? Theme(
              data: instaTheme(MediaQuery.platformBrightnessOf(context)),
              child: ScaffoldMessenger(child: child!),
            )
          : child!,
      home: BrowserScreen(
        settings: widget.settings,
        usage: widget.usage,
        vault: widget.vault,
      ),
    );
  }
}

const igBlue = Color(0xFF0095F6);

/// Font: Avenir Next ships with iOS; Inter is bundled for Android.
String get appFont => Platform.isIOS ? 'Avenir Next' : 'Inter';

CupertinoThemeData instaCupertinoTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  const base = CupertinoTextThemeData();
  TextStyle f(TextStyle s) => s.copyWith(fontFamily: appFont);
  return CupertinoThemeData(
    brightness: brightness,
    primaryColor: igBlue,
    scaffoldBackgroundColor: dark
        ? Colors.black
        : CupertinoColors.systemGroupedBackground,
    barBackgroundColor: dark
        ? const Color(0xF0000000)
        : const Color(0xF0FFFFFF),
    textTheme: CupertinoTextThemeData(
      primaryColor: igBlue,
      textStyle: f(base.textStyle),
      actionTextStyle: f(base.actionTextStyle),
      tabLabelTextStyle: f(base.tabLabelTextStyle),
      navTitleTextStyle: f(base.navTitleTextStyle),
      navLargeTitleTextStyle: f(base.navLargeTitleTextStyle),
      navActionTextStyle: f(base.navActionTextStyle),
      pickerTextStyle: f(base.pickerTextStyle),
      dateTimePickerTextStyle: f(base.dateTimePickerTextStyle),
    ),
  );
}

/// Instagram's own look: plain white / black surfaces, black or white icons,
/// and Instagram blue for actions. No Material tints.
ThemeData instaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final bg = dark ? Colors.black : Colors.white;
  final fg = dark ? Colors.white : Colors.black;
  final divider = dark ? const Color(0xFF262626) : const Color(0xFFDBDBDB);
  final muted = dark ? const Color(0xFFA8A8A8) : const Color(0xFF737373);

  final scheme =
      ColorScheme.fromSeed(
        seedColor: igBlue,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
      ).copyWith(
        primary: igBlue,
        onPrimary: Colors.white,
        secondary: fg,
        onSecondary: bg,
        surface: bg,
        onSurface: fg,
        onSurfaceVariant: muted,
        surfaceTint: Colors.transparent,
        surfaceContainerLowest: bg,
        surfaceContainerLow: bg,
        surfaceContainer: dark
            ? const Color(0xFF121212)
            : const Color(0xFFFAFAFA),
        surfaceContainerHigh: dark ? const Color(0xFF262626) : Colors.white,
        surfaceContainerHighest: dark
            ? const Color(0xFF262626)
            : const Color(0xFFEFEFEF),
        outline: divider,
        outlineVariant: divider,
      );

  final font = appFont;

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: font,
    scaffoldBackgroundColor: bg,
    dividerColor: divider,
    splashFactory: NoSplash.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      shape: Border(bottom: BorderSide(color: divider, width: 0.5)),
      titleTextStyle: TextStyle(
        fontFamily: font,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: fg,
      ),
    ),
    // Material 3 navigation bar (Android), with a blue pill instead of purple.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      indicatorColor: igBlue.withValues(alpha: 0.16),
      elevation: 0,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontFamily: font, fontSize: 12, fontWeight: FontWeight.w500),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? igBlue : divider,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? igBlue : Colors.transparent,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: igBlue,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: igBlue),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF262626),
      contentTextStyle: TextStyle(fontFamily: font, color: Colors.white),
      actionTextColor: igBlue,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? const Color(0xFF262626) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
