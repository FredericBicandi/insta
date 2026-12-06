import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counts the seconds the app is in the foreground today.
class UsageTracker extends ChangeNotifier {
  UsageTracker(this._prefs) {
    _rollover();
  }

  final SharedPreferences _prefs;
  static const _kDate = 'usageDate';
  static const _kSeconds = 'usageSeconds';

  Timer? _timer;
  int _seconds = 0;

  int get secondsToday => _seconds;

  String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  void _rollover() {
    if (_prefs.getString(_kDate) == _today()) {
      _seconds = _prefs.getInt(_kSeconds) ?? 0;
    } else {
      _seconds = 0;
      _prefs.setString(_kDate, _today());
      _prefs.setInt(_kSeconds, 0);
    }
  }

  void start() {
    _rollover();
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_prefs.getString(_kDate) != _today()) _rollover();
      _seconds++;
      if (_seconds % 15 == 0) _save();
      notifyListeners();
    });
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _save();
  }

  void _save() => _prefs.setInt(_kSeconds, _seconds);

  bool isOverLimit(int limitMinutes) =>
      limitMinutes > 0 && _seconds >= limitMinutes * 60;

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
