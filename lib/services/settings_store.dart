import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/rule.dart';
import '../models/tab_destination.dart';

/// All user settings, stored with shared_preferences.
class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs, this.builtInRules) {
    _load();
  }

  final SharedPreferences _prefs;
  final List<Rule> builtInRules;

  static const _kTabsVersion = 'tabsVersion';
  static const _kTabOrder = 'tabOrder';
  static const _kTabsEnabled = 'tabsEnabled';
  static const _kDefaultTab = 'defaultTab';
  static const _kRuleStates = 'ruleStates';
  static const _kCustomRules = 'customRules';
  static const _kGrayscale = 'grayscale';
  static const _kSettingsTab = 'settingsTab';
  static const _kDailyLimit = 'dailyLimitMinutes';
  static const _kFaceId = 'faceIdLogin';
  static const _kOfferSave = 'offerSaveLogin';
  static const _kUsername = 'username';
  static const _kLoggedIn = 'loggedIn';

  late List<String> _tabOrder;
  late Set<String> _tabsEnabled;
  late String _defaultTab;
  late Map<String, bool> _ruleStates;
  late List<CustomRule> _customRules;
  late bool _grayscale;
  late bool _settingsTab;
  late int _dailyLimitMinutes;
  late bool _faceIdLogin;
  late bool _offerSaveLogin;
  String? _username;
  late bool _loggedIn;
  List<RegExp> _blockRegexes = const [];

  /// Bump when the default tabs change, to drop tab choices saved under the
  /// old defaults (v2: defaults now mirror Instagram's own tab bar).
  static const _tabsVersion = 2;

  /// Instagram's own tab bar, which is what a new install shows.
  static const defaultTabs = ['home', 'search', 'reels', 'chat', 'profile'];

  void _load() {
    if ((_prefs.getInt(_kTabsVersion) ?? 1) < _tabsVersion) {
      _prefs.remove(_kTabOrder);
      _prefs.remove(_kTabsEnabled);
      _prefs.remove(_kDefaultTab);
      _prefs.setInt(_kTabsVersion, _tabsVersion);
    }
    final ids = allTabs.map((t) => t.id).toList();
    final saved = _prefs.getStringList(_kTabOrder) ?? const [];
    // Keep the saved order, then add tabs that are new in this app version.
    _tabOrder = [
      ...saved.where(ids.contains),
      ...ids.where((id) => !saved.contains(id)),
    ];
    _tabsEnabled = (_prefs.getStringList(_kTabsEnabled) ?? defaultTabs).toSet();
    _defaultTab = _prefs.getString(_kDefaultTab) ?? 'home';
    _ruleStates = Map<String, bool>.from(
      jsonDecode(_prefs.getString(_kRuleStates) ?? '{}') as Map,
    );
    _customRules =
        ((jsonDecode(_prefs.getString(_kCustomRules) ?? '[]') as List))
            .map(
              (e) => CustomRule.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
    _grayscale = _prefs.getBool(_kGrayscale) ?? false;
    _settingsTab = _prefs.getBool(_kSettingsTab) ?? true;
    _dailyLimitMinutes = _prefs.getInt(_kDailyLimit) ?? 0;
    _faceIdLogin = _prefs.getBool(_kFaceId) ?? true;
    _offerSaveLogin = _prefs.getBool(_kOfferSave) ?? true;
    _username = _prefs.getString(_kUsername);
    _loggedIn = _prefs.getBool(_kLoggedIn) ?? false;
    _rebuildBlock();
  }

  void _changed() {
    _rebuildBlock();
    notifyListeners();
  }

  // ---- Tabs -----------------------------------------------------------------

  List<String> get tabOrder => List.unmodifiable(_tabOrder);
  bool isTabEnabled(String id) => _tabsEnabled.contains(id);
  String get defaultTabId => _defaultTab;

  /// Tabs shown in the bottom bar: enabled, in your order, and not blocked.
  List<TabDestination> get visibleTabs => [
    for (final id in _tabOrder)
      if (_tabsEnabled.contains(id) && tabById(id) != null)
        if (!isPathBlocked(tabById(id)!.uri(_username).path)) tabById(id)!,
  ];

  TabDestination get startTab {
    final tabs = visibleTabs;
    for (final t in tabs) {
      if (t.id == _defaultTab) return t;
    }
    return tabs.isNotEmpty ? tabs.first : allTabs.first;
  }

  /// [newIndex] is already adjusted for the removed item (onReorderItem).
  void reorderTab(int oldIndex, int newIndex) {
    final id = _tabOrder.removeAt(oldIndex);
    _tabOrder.insert(newIndex, id);
    _prefs.setStringList(_kTabOrder, _tabOrder);
    _changed();
  }

  /// Returns false when this would leave no tabs.
  bool setTabEnabled(String id, bool on) {
    if (!on && _tabsEnabled.length <= 1 && _tabsEnabled.contains(id)) {
      return false;
    }
    on ? _tabsEnabled.add(id) : _tabsEnabled.remove(id);
    _prefs.setStringList(_kTabsEnabled, _tabsEnabled.toList());
    _changed();
    return true;
  }

  void setDefaultTab(String id) {
    _defaultTab = id;
    _tabsEnabled.add(id);
    _prefs.setString(_kDefaultTab, id);
    _prefs.setStringList(_kTabsEnabled, _tabsEnabled.toList());
    _changed();
  }

  // ---- Rules ----------------------------------------------------------------

  bool isRuleOn(Rule r) => _ruleStates[r.id] ?? r.defaultOn;

  void setRule(Rule r, bool on) {
    _ruleStates[r.id] = on;
    _prefs.setString(_kRuleStates, jsonEncode(_ruleStates));
    _changed();
  }

  void resetRules() {
    _ruleStates.clear();
    _prefs.remove(_kRuleStates);
    _changed();
  }

  List<CustomRule> get customRules => List.unmodifiable(_customRules);

  void addCustomRule(CustomRule r) {
    _customRules.add(r);
    _saveCustom();
  }

  void setCustomRuleEnabled(String id, bool on) {
    _customRules = [
      for (final r in _customRules) r.id == id ? r.copyWith(enabled: on) : r,
    ];
    _saveCustom();
  }

  void removeCustomRule(String id) {
    _customRules.removeWhere((r) => r.id == id);
    _saveCustom();
  }

  void _saveCustom() {
    _prefs.setString(
      _kCustomRules,
      jsonEncode(_customRules.map((r) => r.toJson()).toList()),
    );
    _changed();
  }

  List<Rule> get activeRules => [
    ...builtInRules.where(isRuleOn),
    ..._customRules.where((r) => r.enabled).map((r) => r.toRule()),
  ];

  void _rebuildBlock() {
    final list = <RegExp>[];
    for (final r in activeRules) {
      for (final p in r.block) {
        try {
          list.add(RegExp(p));
        } catch (_) {
          debugPrint('Bad block pattern in ${r.id}: $p');
        }
      }
    }
    _blockRegexes = list;
  }

  bool isPathBlocked(String path) {
    final p = path.endsWith('/') ? path : '$path/';
    return _blockRegexes.any((r) => r.hasMatch(p));
  }

  /// Whether Customize is the last item in the tab bar. When it isn't, tapping
  /// the tab you're already on opens Customize.
  bool get settingsTab => _settingsTab;
  set settingsTab(bool v) {
    _settingsTab = v;
    _prefs.setBool(_kSettingsTab, v);
    _changed();
  }

  // ---- Wellbeing ------------------------------------------------------------

  bool get grayscale => _grayscale;
  set grayscale(bool v) {
    _grayscale = v;
    _prefs.setBool(_kGrayscale, v);
    _changed();
  }

  /// 0 means no limit.
  int get dailyLimitMinutes => _dailyLimitMinutes;
  set dailyLimitMinutes(int v) {
    _dailyLimitMinutes = v;
    _prefs.setInt(_kDailyLimit, v);
    _changed();
  }

  // ---- Login ----------------------------------------------------------------

  bool get faceIdLogin => _faceIdLogin;
  set faceIdLogin(bool v) {
    _faceIdLogin = v;
    _prefs.setBool(_kFaceId, v);
    _changed();
  }

  bool get offerSaveLogin => _offerSaveLogin;
  set offerSaveLogin(bool v) {
    _offerSaveLogin = v;
    _prefs.setBool(_kOfferSave, v);
    _changed();
  }

  /// Last known Instagram login state, reported by inject.js. Kept between
  /// launches so the bottom bar doesn't flicker on start.
  bool get loggedIn => _loggedIn;
  set loggedIn(bool v) {
    if (v == _loggedIn) return;
    _loggedIn = v;
    _prefs.setBool(_kLoggedIn, v);
    _changed();
  }

  String? get username => _username;
  set username(String? v) {
    final clean = v?.trim().replaceAll('@', '');
    if (clean == _username) return;
    _username = (clean == null || clean.isEmpty) ? null : clean;
    _username == null
        ? _prefs.remove(_kUsername)
        : _prefs.setString(_kUsername, _username!);
    _changed();
  }

  // ---- Config sent to inject.js -------------------------------------------

  Map<String, dynamic> engineConfig() => {
    'rules': activeRules.map((r) => r.toEngineJson()).toList(),
    'blockPatterns': [for (final r in activeRules) ...r.block],
    'grayscale': _grayscale,
    'watchLogin': _faceIdLogin || _offerSaveLogin,
  };
}
