import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// A hide/block rule from assets/inject/rules.json. The `hide` strategies are
/// passed to inject.js as-is; Dart only uses `block` (navigation blocking).
class Rule {
  const Rule({
    required this.id,
    required this.group,
    required this.title,
    this.description = '',
    this.defaultOn = true,
    this.onlyOn,
    this.hide = const [],
    this.block = const [],
  });

  factory Rule.fromJson(Map<String, dynamic> j) => Rule(
    id: j['id'] as String,
    group: j['group'] as String? ?? 'Other',
    title: j['title'] as String? ?? j['id'] as String,
    description: j['description'] as String? ?? '',
    defaultOn: j['default'] as bool? ?? false,
    onlyOn: j['onlyOn'] as String?,
    hide: ((j['hide'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList(),
    block: ((j['block'] as List?) ?? const []).cast<String>(),
  );

  final String id;
  final String group;
  final String title;
  final String description;
  final bool defaultOn;
  final String? onlyOn;
  final List<Map<String, dynamic>> hide;
  final List<String> block;

  Map<String, dynamic> toEngineJson() => {
    'id': id,
    if (onlyOn != null) 'onlyOn': onlyOn,
    'hide': hide,
  };

  static Future<List<Rule>> loadBuiltIn() async {
    final raw = await rootBundle.loadString('assets/inject/rules.json');
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return (json['rules'] as List)
        .map((e) => Rule.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }
}

/// A rule the user made with the picker or by typing a selector.
class CustomRule {
  const CustomRule({
    required this.id,
    required this.title,
    this.css,
    this.text,
    this.up = 0,
    this.enabled = true,
  });

  factory CustomRule.fromJson(Map<String, dynamic> j) => CustomRule(
    id: j['id'] as String,
    title: j['title'] as String,
    css: j['css'] as String?,
    text: j['text'] as String?,
    up: j['up'] as int? ?? 0,
    enabled: j['enabled'] as bool? ?? true,
  );

  final String id;
  final String title;
  final String? css;
  final String? text;
  final int up;
  final bool enabled;

  CustomRule copyWith({bool? enabled}) => CustomRule(
    id: id,
    title: title,
    css: css,
    text: text,
    up: up,
    enabled: enabled ?? this.enabled,
  );

  String get summary {
    final what = css ?? 'text "$text"';
    return up == 0 ? what : '$what  (+$up level${up == 1 ? '' : 's'} up)';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (css != null) 'css': css,
    if (text != null) 'text': text,
    'up': up,
    'enabled': enabled,
  };

  Rule toRule() => Rule(
    id: id,
    group: 'Custom',
    title: title,
    hide: [
      {
        if (css != null) 'css': css,
        if (text != null) 'text': [text],
        'target': {'up': up},
      },
    ],
  );
}
