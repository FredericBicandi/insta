import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/tab_destination.dart';

/// Small helpers so screens look native everywhere:
/// iOS 26+ → native Liquid Glass (UIKit) · iOS ≤18 → Cupertino · Android → Material 3.

bool get isIOS => PlatformInfo.isIOS;
bool get isLiquidGlass => PlatformInfo.isIOS26OrHigher();

/// Icon value for an AdaptiveNavigationDestination on this platform.
dynamic tabIcon(TabDestination t, {bool selected = false}) {
  if (isLiquidGlass) return selected ? t.sfSymbolSelected : t.sfSymbol;
  if (isIOS) return selected ? t.cupertinoSelectedIcon : t.cupertinoIcon;
  return selected ? t.selectedIcon : t.icon;
}

/// iOS: banner at the top. Android: Material snackbar.
void toast(
  BuildContext context,
  String message, {
  String? action,
  VoidCallback? onAction,
}) {
  AdaptiveSnackBar.show(
    context,
    message: message,
    action: action,
    onActionPressed: onAction,
    duration: const Duration(seconds: 3),
  );
}

/// Native alert with a single text field. Returns null when cancelled.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String? message,
  String placeholder = '',
  String? initialValue,
  String confirm = 'Save',
}) {
  return AdaptiveAlertDialog.inputShow(
    context: context,
    title: title,
    message: message,
    input: AdaptiveAlertDialogInput(
      placeholder: placeholder,
      initialValue: initialValue,
    ),
    actions: [
      AlertAction(
        title: 'Cancel',
        style: AlertActionStyle.cancel,
        onPressed: () {},
      ),
      AlertAction(
        title: confirm,
        style: AlertActionStyle.primary,
        onPressed: () {},
      ),
    ],
  );
}

/// Native alert with buttons. Returns the value of the button tapped.
Future<T?> askChoice<T>(
  BuildContext context, {
  required String title,
  String? message,
  required List<({T value, String label, AlertActionStyle style})> actions,
  String? sfSymbol,
}) async {
  T? result;
  await AdaptiveAlertDialog.show(
    context: context,
    title: title,
    message: message,
    icon: isLiquidGlass ? sfSymbol : null,
    actions: [
      for (final a in actions)
        AlertAction(
          title: a.label,
          style: a.style,
          onPressed: () => result = a.value,
        ),
    ],
  );
  return result;
}

/// Pick one option from a list: an action sheet on iOS, a radio dialog on Android.
Future<T?> pickOption<T>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T current,
}) {
  if (isIOS) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          for (final (value, label) in options)
            CupertinoActionSheetAction(
              isDefaultAction: value == current,
              onPressed: () => Navigator.pop(ctx, value),
              child: Text(value == current ? '$label  ✓' : label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }
  return showDialog<T>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        RadioGroup<T>(
          groupValue: current,
          onChanged: (v) => Navigator.pop(ctx, v),
          child: Column(
            children: [
              for (final (value, label) in options)
                RadioListTile<T>(value: value, title: Text(label)),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The platform's settings-style group: inset grouped list on iOS, card on Android.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.footer,
  });

  final String title;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AdaptiveFormSection.insetGrouped(
      header: Text(isIOS ? title.toUpperCase() : title),
      footer: footer == null ? null : Text(footer!),
      children: children,
    );
  }
}

/// One settings row with a native switch.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return AdaptiveListTile(
      leading: leading,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: AdaptiveSwitch(value: value, onChanged: onChanged),
      onTap: () => onChanged(!value),
    );
  }
}

/// One tappable settings row.
class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.title,
    this.subtitle,
    this.onTap,
    this.leading,
    this.destructive = false,
    this.chevron = false,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool destructive;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final red = isIOS ? CupertinoColors.systemRed : Colors.red;
    return AdaptiveListTile(
      leading: leading,
      title: Text(title, style: destructive ? TextStyle(color: red) : null),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: chevron
          ? Icon(
              isIOS ? CupertinoIcons.chevron_forward : Icons.chevron_right,
              size: isIOS ? 18 : 24,
              color: isIOS ? CupertinoColors.systemGrey2 : null,
            )
          : null,
      onTap: onTap,
    );
  }
}

/// Platform icon: Cupertino on iOS, Material on Android.
Icon platformIcon(IconData cupertino, IconData material, {Color? color}) =>
    Icon(isIOS ? cupertino : material, color: color);
