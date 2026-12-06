import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../models/rule.dart';
import '../models/tab_destination.dart';
import '../services/login_vault.dart';
import '../services/settings_store.dart';
import '../services/usage_tracker.dart';
import '../ui/platform_ui.dart';
import 'settings_screen.dart';

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({
    super.key,
    required this.settings,
    required this.usage,
    required this.vault,
  });

  final SettingsStore settings;
  final UsageTracker usage;
  final LoginVault vault;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  late final WebViewController _web;
  String? _engineJs;
  String? _baseCss;

  String? _selectedTabId;

  /// Covers the page with a spinner from the moment a page starts loading
  /// until inject.js says it has drawn its content (message "ready").
  bool _loading = true;
  Timer? _loadingTimeout;
  bool _locked = false;

  /// In a chat thread the tab bar hides, like in Instagram's app, so the
  /// message box has room.
  bool _inThread = false;

  /// Reels are full-screen video: black around them, like the Instagram app.
  bool _onReels = false;

  /// Tab bar shrunk because you scrolled down (grows back on scroll up).
  bool _barMinimized = false;

  /// Whether a saved login exists, so the page can show the Face ID button.
  bool _hasSavedLogin = false;
  bool _authBusy = false;
  bool _savePromptOpen = false;
  String? _lastOffered;

  bool _picking = false;
  bool _pickerAtTop = false;
  Map<String, dynamic>? _pick;

  SettingsStore get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    _web = _createController();
    _settings.addListener(_onSettingsChanged);
    widget.usage.addListener(_checkLock);
    _start();
  }

  @override
  void dispose() {
    _settings.removeListener(_onSettingsChanged);
    widget.usage.removeListener(_checkLock);
    _loadingTimeout?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // WebView setup
  // ---------------------------------------------------------------------------

  WebViewController _createController() {
    final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true, // reels play inline, not fullscreen
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }

    final c = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('InstaBridge', onMessageReceived: _onJsMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigationRequest,
          onPageStarted: (_) => _setLoading(true),
          onPageFinished: (_) async {
            await _inject();
            await _js('window.__insta.whenReady()');
          },
          onUrlChange: _onUrlChange,
        ),
      );

    final platform = c.platform;
    c.enableZoom(false); // always fit the screen (iOS: see the viewport tag)
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
    } else if (platform is WebKitWebViewController) {
      platform.setAllowsBackForwardNavigationGestures(true);
    }
    return c;
  }

  Future<void> _start() async {
    _hasSavedLogin = await widget.vault.read() != null;
    _engineJs = await rootBundle.loadString('assets/inject/inject.js');
    _baseCss = await rootBundle.loadString('assets/inject/base.css');

    if (Platform.isAndroid) {
      // Android's WebView announces itself with "; wv", and Instagram then
      // pushes "open in app" screens. Present as normal Chrome instead.
      final ua = await _web.getUserAgent();
      if (ua != null) {
        await _web.setUserAgent(
          ua
              .replaceAll('; wv', '')
              .replaceAll(RegExp(r'Version/\d+(\.\d+)* '), ''),
        );
      }
    }

    // Cookies (and with them your Instagram session) are kept by the system
    // WebView between launches, so you stay logged in.
    final tab = _settings.startTab;
    _selectedTabId = tab.id;
    await _web.loadRequest(tab.uri(_settings.username));
    _checkLock();
  }

  Future<void> _inject() async {
    if (_engineJs == null) return;
    final cfg = jsonEncode({
      ..._settings.engineConfig(),
      'faceIdButton': _settings.faceIdLogin && _hasSavedLogin,
      'faceIdLabel': Platform.isIOS
          ? 'Log in with Face ID'
          : 'Log in with fingerprint',
    });
    try {
      await _web.runJavaScript('$_engineJs\n;true;');
      await _web.runJavaScript(
        'window.__insta && window.__insta.init($cfg, ${jsonEncode(_baseCss)});true;',
      );
      if (_picking) await _js('window.__insta.startPicker()');
    } catch (e) {
      debugPrint('Inject failed: $e');
    }
  }

  void _setLoading(bool loading) {
    _loadingTimeout?.cancel();
    // Never leave the spinner up for good if "ready" doesn't arrive.
    if (loading) {
      _loadingTimeout = Timer(
        const Duration(seconds: 10),
        () => _setLoading(false),
      );
    }
    if (loading != _loading && mounted) setState(() => _loading = loading);
  }

  Future<void> _js(String code) async {
    try {
      await _web.runJavaScript('$code;true;');
    } catch (e) {
      debugPrint('JS failed: $e');
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    _inject(); // re-applies rules without reloading
    _checkLock();
    setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Navigation
  // ---------------------------------------------------------------------------

  bool _isInstagram(Uri u) =>
      u.host == 'instagram.com' || u.host.endsWith('.instagram.com');

  NavigationDecision _onNavigationRequest(NavigationRequest req) {
    final uri = Uri.tryParse(req.url);
    if (req.isMainFrame &&
        uri != null &&
        _isInstagram(uri) &&
        _settings.isPathBlocked(uri.path)) {
      _showBlocked(uri.path);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<void> _onUrlChange(UrlChange change) async {
    final uri = change.url == null ? null : Uri.tryParse(change.url!);
    if (uri == null) return;
    // Backstop for in-page navigation that slipped past inject.js.
    if (_isInstagram(uri) && _settings.isPathBlocked(uri.path)) {
      _showBlocked(uri.path);
      if (await _web.canGoBack()) {
        await _web.goBack();
      } else {
        await _openTab(_settings.startTab);
      }
      return;
    }
    if (!mounted) return;
    _setBarMinimized(false); // new page: show the full bar
    setState(() {
      _inThread = uri.path.startsWith('/direct/t/');
      _onReels =
          uri.path.startsWith('/reels/') || uri.path.startsWith('/reel/');
      for (final t in _settings.visibleTabs) {
        if (t.matches(uri, _settings.username)) {
          _selectedTabId = t.id;
          break;
        }
      }
    });
  }

  void _showBlocked(String path) {
    if (mounted) toast(context, 'Blocked: $path');
  }

  Future<void> _openTab(TabDestination tab) async {
    setState(() => _selectedTabId = tab.id);
    _setLoading(true); // spinner right away, before the request goes out
    await _web.loadRequest(tab.uri(_settings.username));
  }

  // ---------------------------------------------------------------------------
  // Messages from inject.js
  // ---------------------------------------------------------------------------

  void _onJsMessage(JavaScriptMessage m) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(m.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'ready':
        _setLoading(false);
      case 'blocked':
        _showBlocked(msg['path'] as String? ?? '');
      case 'username':
        _settings.username = msg['value'] as String?;
      case 'loginForm':
        _faceIdLogin(auto: true);
      case 'faceIdTap':
        _faceIdLogin(auto: false);
      case 'auth':
        _settings.loggedIn = msg['loggedIn'] == true;
      case 'credentials':
        _offerToSaveLogin(
          msg['username'] as String? ?? '',
          msg['password'] as String? ?? '',
        );
      case 'scroll':
        _setBarMinimized(msg['dir'] == 'down');
      case 'picked':
        setState(() => _pick = msg);
      case 'pickFailed':
        if (mounted) {
          toast(
            context,
            "Couldn't find a stable way to describe that. Tap nearby.",
          );
        }
    }
  }

  void _setBarMinimized(bool minimized) {
    if (minimized == _barMinimized || !mounted) return;
    setState(() => _barMinimized = minimized);
  }

  // ---------------------------------------------------------------------------
  // Face ID login
  // ---------------------------------------------------------------------------

  Future<void> _faceIdLogin({required bool auto}) async {
    if (_authBusy || _locked) return;
    if (auto && !_settings.faceIdLogin) return;
    final login = await widget.vault.read();
    if (login == null) {
      if (!auto && mounted) {
        toast(
          context,
          'No saved login yet. Log in once and Insta will offer to save it.',
        );
      }
      return;
    }
    _authBusy = true;
    final ok = await widget.vault.authenticate('Log in to Instagram');
    _authBusy = false;
    if (!ok) {
      if (mounted) {
        toast(
          context,
          'Face ID cancelled',
          action: 'Try again',
          onAction: () => _faceIdLogin(auto: false),
        );
      }
      return;
    }
    await _js(
      'window.__insta.fillLogin('
      '${jsonEncode(login.username)}, ${jsonEncode(login.password)})',
    );
  }

  Future<void> _offerToSaveLogin(String username, String password) async {
    if (!_settings.offerSaveLogin || username.isEmpty || password.isEmpty) {
      return;
    }
    final key = '$username\u0000$password';
    if (_savePromptOpen || _lastOffered == key) return;
    final existing = await widget.vault.read();
    if (existing != null &&
        existing.username == username &&
        existing.password == password) {
      return;
    }
    _lastOffered = key;
    _savePromptOpen = true;
    if (!mounted) return;
    final answer = await askChoice<String>(
      context,
      title: 'Save login for Face ID?',
      message:
          'Insta will keep the login for "$username" in secure storage '
          'and fill it in after Face ID next time.',
      sfSymbol: 'faceid',
      actions: const [
        (value: 'save', label: 'Save', style: AlertActionStyle.primary),
        (value: 'no', label: 'Not Now', style: AlertActionStyle.cancel),
        (value: 'never', label: 'Never', style: AlertActionStyle.destructive),
      ],
    );
    _savePromptOpen = false;
    if (answer == 'never') {
      _settings.offerSaveLogin = false;
    } else if (answer == 'save') {
      if (await widget.vault.authenticate('Save your Instagram login')) {
        await widget.vault.save(username, password);
        _hasSavedLogin = true;
        _settings.faceIdLogin = true; // re-injects, showing the page button
        if (mounted) {
          toast(context, 'Login saved. Next time, Face ID logs you in.');
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Picker: hide something on the page
  // ---------------------------------------------------------------------------

  Future<void> _startPicker() async {
    setState(() {
      _picking = true;
      _pick = null;
    });
    await _js('window.__insta.startPicker()');
  }

  Future<void> _stopPicker() async {
    setState(() {
      _picking = false;
      _pick = null;
    });
    await _js('window.__insta.stopPicker()');
  }

  Future<void> _savePick() async {
    final pick = _pick;
    if (pick == null) return;
    final text = pick['text'] == null ? null : (pick['text'] as List).first;
    final name = await askText(
      context,
      title: 'Name this rule',
      message: 'You can turn it back on in Customize › Your Rules.',
      placeholder: 'e.g. Threads banner',
      initialValue: text != null ? 'Text "$text"' : 'Hidden element',
      confirm: 'Hide',
    );
    if (name == null) return;
    _settings.addCustomRule(
      CustomRule(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        title: name.trim().isEmpty ? 'Hidden element' : name.trim(),
        css: pick['css'] as String?,
        text: text as String?,
        up: pick['up'] as int? ?? 0,
      ),
    );
    await _stopPicker();
    if (mounted) toast(context, 'Hidden.');
  }

  // ---------------------------------------------------------------------------
  // Daily limit
  // ---------------------------------------------------------------------------

  void _checkLock() {
    final over = widget.usage.isOverLimit(_settings.dailyLimitMinutes);
    if (over != _locked && mounted) {
      setState(() => _locked = over);
      if (over) {
        _js("document.querySelectorAll('video,audio').forEach(m=>m.pause())");
      }
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  Future<void> _openSettings() async {
    final route = isIOS
        ? CupertinoPageRoute<SettingsAction>(builder: _settingsPage)
        : MaterialPageRoute<SettingsAction>(builder: _settingsPage);
    final action = await Navigator.of(context).push<SettingsAction>(route);
    final had = _hasSavedLogin;
    _hasSavedLogin = await widget.vault.read() != null;
    if (had != _hasSavedLogin) await _inject();
    switch (action) {
      case SettingsAction.pick:
        await _startPicker();
      case SettingsAction.logout:
        await WebViewCookieManager().clearCookies();
        await _web.clearCache();
        await _web.clearLocalStorage();
        _settings.username = null;
        _settings.loggedIn = false;
        await _openTab(_settings.startTab);
      case SettingsAction.reload:
        await _web.reload();
      case null:
        break;
    }
  }

  Widget _settingsPage(BuildContext _) => SettingsScreen(
    settings: _settings,
    usage: widget.usage,
    vault: widget.vault,
  );

  Future<void> _handleBack() async {
    if (_picking) {
      await _stopPicker();
    } else if (await _web.canGoBack()) {
      await _web.goBack();
    } else {
      await SystemNavigator.pop();
    }
  }

  /// Back button on full-screen pages (Reels).
  Future<void> _goBack() async {
    if (await _web.canGoBack()) {
      await _web.goBack();
    } else {
      await _openTab(_settings.startTab);
    }
  }

  /// Settings stays in the bar if it would otherwise hold a single tab
  /// (tab bars need at least two items).
  bool get _showSettingsTab =>
      _settings.settingsTab || _settings.visibleTabs.length < 2;

  void _onTabTap(List<TabDestination> tabs, int i) {
    if (i >= tabs.length) {
      _openSettings();
    } else if (!_showSettingsTab && tabs[i].id == _selectedTabId) {
      // No Settings tab: tapping the tab you're on opens Settings instead.
      _openSettings();
    } else if (!_locked) {
      _openTab(tabs[i]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _settings.visibleTabs;
    final selected = tabs.indexWhere((t) => t.id == _selectedTabId);
    final withSettings = _showSettingsTab;
    final selectedIndex = selected >= 0
        ? selected
        : (withSettings ? tabs.length : 0);
    // No bar until you are logged in, while picking, or inside a chat.
    // Reels are full screen with a back button instead of the bar.
    final showBar = _settings.loggedIn && !_picking && !_inThread && !_onReels;
    final glass = isLiquidGlass;

    final dark =
        _onReels || MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final pageBg = dark ? Colors.black : Colors.white;
    final page = AnnotatedRegion<SystemUiOverlayStyle>(
      // Light status bar text on black (Reels, dark mode), dark on white.
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        // Same colour as Instagram behind the status bar and the glass bar.
        color: pageBg,
        child: SafeArea(
          // Reels fill the whole screen, under the status bar too.
          top: !_onReels,
          // iOS 26: under the glass bar. Elsewhere the bar pads itself, so the
          // page only needs the bottom inset while the bar is out of the way.
          bottom: _onReels
              ? false
              : glass
              ? !showBar
              : !(showBar && !_barMinimized),
          child: Stack(
            children: [
              // On iOS 26 the page runs under the floating, see-through glass
              // bar, like Apple's apps. Instagram keeps room at the bottom for
              // its own tab bar (which Insta hides), so content clears ours.
              WebViewWidget(controller: _web),
              _LoadingCover(visible: _loading, color: pageBg, dark: dark),
              if (_onReels && !_picking) _backButton(context),
              if (_picking) _pickerOverlay(),
              if (_locked) _LockView(onSettings: _openSettings),
            ],
          ),
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: glass
          // iOS 26+: Apple's native Liquid Glass UITabBar.
          ? AdaptiveScaffold(
              backgroundColor: pageBg,
              resizeToAvoidBottomInset: true,
              body: Stack(
                children: [
                  Positioned.fill(child: page),
                  // The native bar is placed here rather than through the
                  // scaffold: when hidden it must leave the screen entirely.
                  // (The scaffold only hides the UIKit view, and its invisible
                  // Flutter box kept catching taps meant for the picker, the
                  // chat message box and the login page.) Offstage keeps it
                  // alive, so it doesn't rebuild every time it comes back.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Offstage(
                      offstage: !showBar,
                      // Shrinks while you scroll down, grows on scroll up.
                      child: AnimatedScale(
                        scale: _barMinimized ? 0.72 : 1,
                        alignment: Alignment.bottomCenter,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeInOut,
                        child: IOS26NativeTabBar(
                          destinations: _destinations(tabs),
                          selectedIndex: selectedIndex,
                          onTap: (i) => _onTabTap(tabs, i),
                          tint: igBlueColor,
                          minimizeBehavior: TabBarMinimizeBehavior.never,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          // iOS 18 and older: Cupertino tab bar. Android: Material 3 bar.
          : AdaptiveScaffold(
              body: Column(
                children: [
                  Expanded(child: page),
                  // Slides away while you scroll down, back on scroll up.
                  ClipRect(
                    child: AnimatedAlign(
                      alignment: Alignment.topCenter,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeInOut,
                      heightFactor: showBar && !_barMinimized ? 1 : 0,
                      child: _fallbackBar(tabs, selectedIndex),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  List<AdaptiveNavigationDestination> _destinations(List<TabDestination> tabs) {
    return [
      for (final t in tabs)
        AdaptiveNavigationDestination(
          icon: tabIcon(t),
          selectedIcon: tabIcon(t, selected: true),
          label: t.label,
        ),
      if (_showSettingsTab)
        AdaptiveNavigationDestination(
          icon: isLiquidGlass ? 'slider.horizontal.3' : Icons.tune_outlined,
          selectedIcon: isLiquidGlass ? 'slider.horizontal.3' : Icons.tune,
          label: 'Customize',
        ),
    ];
  }

  Widget _fallbackBar(List<TabDestination> tabs, int selectedIndex) {
    if (isIOS) {
      return CupertinoTabBar(
        currentIndex: selectedIndex,
        onTap: (i) => _onTabTap(tabs, i),
        items: [
          for (final t in tabs)
            BottomNavigationBarItem(
              icon: Icon(t.cupertinoIcon),
              activeIcon: Icon(t.cupertinoSelectedIcon),
              label: t.label,
            ),
          if (_showSettingsTab)
            const BottomNavigationBarItem(
              icon: Icon(CupertinoIcons.slider_horizontal_3),
              activeIcon: Icon(CupertinoIcons.slider_horizontal_3),
              label: 'Customize',
            ),
        ],
      );
    }
    return NavigationBar(
      selectedIndex: selectedIndex,
      onDestinationSelected: (i) => _onTabTap(tabs, i),
      destinations: [
        for (final t in tabs)
          NavigationDestination(
            icon: Icon(t.icon),
            selectedIcon: Icon(t.selectedIcon),
            label: t.label,
          ),
        if (_showSettingsTab)
          const NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Customize',
          ),
      ],
    );
  }

  /// Floating back button for full-screen pages (Reels), where the tab bar
  /// is gone. Sits just below the status bar.
  Widget _backButton(BuildContext context) {
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 6,
      left: 12,
      child: isLiquidGlass
          ? AdaptiveButton.sfSymbol(
              onPressed: _goBack,
              sfSymbol: const SFSymbol('chevron.left', size: 18),
              // Native glass buttons need a size of their own (see above).
              minSize: const Size(44, 44),
              style: AdaptiveButtonStyle.glass,
            )
          : Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: IconButton(
                onPressed: _goBack,
                tooltip: 'Back',
                color: Colors.white,
                icon: Icon(isIOS ? CupertinoIcons.back : Icons.arrow_back),
              ),
            ),
    );
  }

  /// One compact panel for the picker, at the bottom by default so the top of
  /// the page (headers, buttons like Threads) stays tappable. The arrow button
  /// moves it to the other edge when it covers what you want.
  Widget _pickerOverlay() {
    final pick = _pick;
    final up = pick?['up'] as int? ?? 0;
    final secondary = isLiquidGlass
        ? AdaptiveButtonStyle.glass
        : AdaptiveButtonStyle.bordered;
    final muted = isIOS ? CupertinoColors.systemGrey : Colors.grey;

    // Native glass buttons have no width of their own; in a Row that means
    // infinite width, which crashes UIKit. So every button gets a minSize.
    final panel = _Panel(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  pick == null
                      ? 'Tap what you want to hide'
                      : 'Tap something else, or adjust',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _pickerAtTop = !_pickerAtTop),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(
                    _pickerAtTop
                        ? (isIOS ? CupertinoIcons.arrow_down : Icons.south)
                        : (isIOS ? CupertinoIcons.arrow_up : Icons.north),
                    size: 20,
                    color: muted,
                    semanticLabel: 'Move this panel',
                  ),
                ),
              ),
              AdaptiveButton(
                onPressed: _stopPicker,
                label: 'Cancel',
                minSize: const Size(84, 34),
                size: AdaptiveButtonSize.small,
                style: isLiquidGlass
                    ? AdaptiveButtonStyle.glass
                    : AdaptiveButtonStyle.plain,
              ),
            ],
          ),
          if (pick != null) ...[
            const SizedBox(height: 2),
            Text(
              '${pick['label']} · ${pick['matches']} on this page'
              '${up > 0 ? ' · +$up up' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                AdaptiveButton(
                  onPressed: () => _js('window.__insta.pickBigger(-1)'),
                  enabled: up > 0,
                  label: 'Smaller',
                  minSize: const Size(96, 34),
                  size: AdaptiveButtonSize.small,
                  style: secondary,
                ),
                const SizedBox(width: 8),
                AdaptiveButton(
                  onPressed: () => _js('window.__insta.pickBigger(1)'),
                  label: 'Bigger',
                  minSize: const Size(90, 34),
                  size: AdaptiveButtonSize.small,
                  style: secondary,
                ),
                const Spacer(),
                AdaptiveButton(
                  onPressed: _savePick,
                  label: 'Hide',
                  minSize: const Size(76, 34),
                  size: AdaptiveButtonSize.small,
                  color: igBlueColor,
                  textColor: Colors.white,
                  style: isLiquidGlass
                      ? AdaptiveButtonStyle.prominentGlass
                      : AdaptiveButtonStyle.filled,
                ),
              ],
            ),
          ],
        ],
      ),
    );

    return Positioned(
      left: 10,
      right: 10,
      top: _pickerAtTop ? 6 : null,
      bottom: _pickerAtTop ? null : 6,
      child: panel,
    );
  }
}

const igBlueColor = Color(0xFF0095F6);

/// Floating panel: system blur material on iOS, a Material card on Android.
class _Panel extends StatelessWidget {
  const _Panel({required this.child, required this.padding});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (isIOS) {
      final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
      return AdaptiveBlurView(
        blurStyle: BlurStyle.systemMaterial,
        borderRadius: BorderRadius.circular(24),
        child: DefaultTextStyle(
          style: CupertinoTheme.of(context).textTheme.textStyle
              .copyWith(color: dark ? Colors.white : Colors.black),
          child: Padding(padding: padding, child: child),
        ),
      );
    }
    return Card(
      elevation: 6,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Page-coloured cover with a spinner, shown while a page loads. Fades out
/// when the page is ready, and lets taps through while hidden.
class _LoadingCover extends StatelessWidget {
  const _LoadingCover({
    required this.visible,
    required this.color,
    required this.dark,
  });

  final bool visible;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          // Appears at once, fades out gently.
          duration: visible
              ? Duration.zero
              : const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          child: ColoredBox(
            color: color,
            child: Center(
              child: isIOS
                  ? CupertinoActivityIndicator(
                      radius: 14,
                      color: dark ? Colors.white70 : null,
                    )
                  : const SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: igBlueColor,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LockView extends StatelessWidget {
  const _LockView({required this.onSettings});

  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final fg = dark ? Colors.white : Colors.black;
    return Positioned.fill(
      child: ColoredBox(
        color: dark ? Colors.black : Colors.white,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isIOS
                      ? CupertinoIcons.hourglass_bottomhalf_fill
                      : Icons.hourglass_bottom,
                  size: 64,
                  color: igBlueColor,
                ),
                const SizedBox(height: 16),
                Text(
                  "That's your time for today",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Insta unlocks again tomorrow.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, color: fg.withAlpha(170)),
                ),
                const SizedBox(height: 24),
                AdaptiveButton(
                  onPressed: onSettings,
                  label: 'Change the Limit',
                  // Native glass buttons have no width of their own; in a Row
                  // that means infinite width, which crashes UIKit.
                  minSize: const Size(190, 36),
                  style: isLiquidGlass
                      ? AdaptiveButtonStyle.glass
                      : AdaptiveButtonStyle.tinted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
