import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/rule.dart';
import '../models/tab_destination.dart';
import '../services/login_vault.dart';
import '../services/settings_store.dart';
import '../services/usage_tracker.dart';
import '../ui/platform_ui.dart';

/// What the browser should do after Settings closes.
enum SettingsAction { pick, logout, reload }

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.usage,
    required this.vault,
  });

  final SettingsStore settings;
  final UsageTracker usage;
  final LoginVault vault;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SavedLogin? _savedLogin;

  SettingsStore get s => widget.settings;

  @override
  void initState() {
    super.initState();
    s.addListener(_refresh);
    _loadLogin();
  }

  @override
  void dispose() {
    s.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});

  Future<void> _loadLogin() async {
    final l = await widget.vault.read();
    if (mounted) setState(() => _savedLogin = l);
  }

  void _close(SettingsAction a) => Navigator.pop(context, a);

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Rule>>{};
    for (final r in s.builtInRules) {
      groups.putIfAbsent(r.group, () => []).add(r);
    }

    return AdaptiveScaffold(
      appBar: AdaptiveAppBar(title: 'Customize', useNativeToolbar: true),
      body: Material(
        type: MaterialType.transparency,
        child: ListView(
          // Keep the reported insets: on iOS 26 the top one includes the
          // floating glass toolbar, so the first rows stay tappable.
          padding: EdgeInsets.only(
            // The iOS 26 toolbar floats over the list and isn't part of the
            // inset, so leave room for it too.
            top: MediaQuery.paddingOf(context).top + (isLiquidGlass ? 44 : 8),
            bottom: MediaQuery.paddingOf(context).bottom + 32,
          ),
          children: [
            SettingsSection(
              title: 'Layout',
              children: [
                ActionRow(
                  leading: platformIcon(
                    CupertinoIcons.square_grid_2x2,
                    Icons.view_week_outlined,
                  ),
                  title: 'Tabs & Start Page',
                  subtitle:
                      '${s.visibleTabs.map((t) => t.label).join(' · ')} — '
                      'opens on ${s.startTab.label}',
                  chevron: true,
                  onTap: () => Navigator.push(
                    context,
                    isIOS
                        ? CupertinoPageRoute<void>(
                            builder: (_) => TabsScreen(settings: s),
                          )
                        : MaterialPageRoute<void>(
                            builder: (_) => TabsScreen(settings: s),
                          ),
                  ),
                ),
                ActionRow(
                  leading: platformIcon(
                    CupertinoIcons.hand_point_right,
                    Icons.ads_click,
                  ),
                  title: 'Hide Something on the Page…',
                  subtitle: 'Tap anything Instagram shows to hide it',
                  onTap: () => _close(SettingsAction.pick),
                ),
                SwitchRow(
                  leading: platformIcon(
                    CupertinoIcons.slider_horizontal_3,
                    Icons.tune,
                  ),
                  title: 'Customize in Tab Bar',
                  subtitle: s.settingsTab
                      ? 'Turn off for a less crowded bar'
                      : 'Tap the tab you are on again to open Customize',
                  value: s.settingsTab,
                  onChanged: (v) => s.settingsTab = v,
                ),
              ],
            ),

            // Built-in rules, one section per group. Off by default (except Threads).
            for (final entry in groups.entries)
              SettingsSection(
                title: entry.key,
                children: [
                  for (final r in entry.value)
                    SwitchRow(
                      title: r.title,
                      subtitle: r.description.isEmpty ? null : r.description,
                      value: s.isRuleOn(r),
                      onChanged: (v) => s.setRule(r, v),
                    ),
                ],
              ),

            SettingsSection(
              title: 'Your Rules',
              footer: s.customRules.isEmpty
                  ? 'Rules you make with "Hide Something on the Page…" '
                        'appear here.'
                  : 'Swipe a rule to the left to delete it.',
              children: [
                for (final r in s.customRules)
                  Dismissible(
                    key: ValueKey(r.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: isIOS ? CupertinoColors.systemRed : Colors.red,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      child: platformIcon(
                        CupertinoIcons.delete,
                        Icons.delete_outline,
                        color: Colors.white,
                      ),
                    ),
                    onDismissed: (_) => s.removeCustomRule(r.id),
                    child: SwitchRow(
                      title: r.title,
                      subtitle: r.summary,
                      value: r.enabled,
                      onChanged: (v) => s.setCustomRuleEnabled(r.id, v),
                    ),
                  ),
                ActionRow(
                  leading: platformIcon(CupertinoIcons.add, Icons.add),
                  title: 'Add Rule by CSS Selector',
                  onTap: _addSelectorRule,
                ),
              ],
            ),

            SettingsSection(
              title: 'Login',
              children: [
                SwitchRow(
                  leading: platformIcon(
                    CupertinoIcons.lock_shield,
                    Icons.fingerprint,
                  ),
                  title: isIOS
                      ? 'Log in with Face ID'
                      : 'Log in with Fingerprint',
                  subtitle: _savedLogin == null
                      ? 'Log in once by hand and Insta will offer to save it'
                      : 'Saved login: ${_savedLogin!.username}',
                  value: s.faceIdLogin,
                  onChanged: (v) => s.faceIdLogin = v,
                ),
                SwitchRow(
                  title: 'Offer to Save My Login',
                  value: s.offerSaveLogin,
                  onChanged: (v) => s.offerSaveLogin = v,
                ),
                if (_savedLogin != null)
                  ActionRow(
                    title: 'Forget Saved Login',
                    destructive: true,
                    onTap: () async {
                      await widget.vault.clear();
                      await _loadLogin();
                    },
                  ),
                ActionRow(
                  title: 'Profile Username',
                  subtitle: s.username == null
                      ? 'Not detected yet — tap to set'
                      : '@${s.username}',
                  chevron: true,
                  onTap: _editUsername,
                ),
                ActionRow(
                  title: 'Log Out of Instagram',
                  subtitle: 'Clears cookies and site data',
                  destructive: true,
                  onTap: _confirmLogout,
                ),
              ],
            ),

            SettingsSection(
              title: 'Wellbeing',
              children: [
                ListenableBuilder(
                  listenable: widget.usage,
                  builder: (context, _) => ActionRow(
                    leading: platformIcon(
                      CupertinoIcons.timer,
                      Icons.timer_outlined,
                    ),
                    title: 'Daily Time Limit',
                    subtitle:
                        '${s.dailyLimitMinutes == 0 ? 'Off' : '${s.dailyLimitMinutes} min'}'
                        ' · used today: ${widget.usage.secondsToday ~/ 60} min',
                    chevron: true,
                    onTap: _pickLimit,
                  ),
                ),
                SwitchRow(
                  leading: platformIcon(
                    CupertinoIcons.circle_lefthalf_fill,
                    Icons.filter_b_and_w,
                  ),
                  title: 'Grayscale',
                  subtitle: 'Make Instagram less eye-catching',
                  value: s.grayscale,
                  onChanged: (v) => s.grayscale = v,
                ),
              ],
            ),

            SettingsSection(
              title: 'Advanced',
              children: [
                ActionRow(
                  title: 'Reset Hide & Block Options',
                  subtitle: 'Turns them all off. Your own rules are kept.',
                  onTap: s.resetRules,
                ),
                ActionRow(
                  title: 'Reload Page',
                  onTap: () => _close(SettingsAction.reload),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await askChoice<bool>(
      context,
      title: 'Log out of Instagram?',
      message: 'Your saved Face ID login is kept.',
      actions: const [
        (value: false, label: 'Cancel', style: AlertActionStyle.cancel),
        (value: true, label: 'Log Out', style: AlertActionStyle.destructive),
      ],
    );
    if (ok == true && mounted) _close(SettingsAction.logout);
  }

  Future<void> _addSelectorRule() async {
    final css = await askText(
      context,
      title: 'Add Rule',
      message: 'Elements matching this CSS selector will be hidden.',
      placeholder: 'a[href^="/threads/"]',
      confirm: 'Add',
    );
    if (css == null || css.trim().isEmpty) return;
    s.addCustomRule(
      CustomRule(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        title: css.trim(),
        css: css.trim(),
      ),
    );
  }

  Future<void> _editUsername() async {
    final v = await askText(
      context,
      title: 'Your Instagram Username',
      message: 'Used by the Profile tab.',
      placeholder: 'username',
      initialValue: s.username,
    );
    if (v != null) s.username = v;
  }

  Future<void> _pickLimit() async {
    final v = await pickOption<int>(
      context,
      title: 'Daily Time Limit',
      current: s.dailyLimitMinutes,
      options: [
        for (final m in const [0, 15, 30, 45, 60, 90, 120])
          (m, m == 0 ? 'No Limit' : '$m minutes'),
      ],
    );
    if (v != null) s.dailyLimitMinutes = v;
  }
}

/// Reorder tabs, turn them on/off and choose the start page.
class TabsScreen extends StatefulWidget {
  const TabsScreen({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<TabsScreen> createState() => _TabsScreenState();
}

class _TabsScreenState extends State<TabsScreen> {
  SettingsStore get s => widget.settings;

  @override
  void initState() {
    super.initState();
    s.addListener(_refresh);
  }

  @override
  void dispose() {
    s.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final order = s.tabOrder;
    final startId = s.startTab.id;
    final grey = isIOS ? CupertinoColors.systemGrey : Colors.grey;

    return AdaptiveScaffold(
      appBar: AdaptiveAppBar(
        title: 'Tabs & Start Page',
        useNativeToolbar: true,
      ),
      body: Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Text(
                  'Drag to reorder. Tick the tabs to show. Tap the house to '
                  'choose the page Insta opens on.',
                  style: TextStyle(color: grey, fontSize: 13),
                ),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: order.length,
                  onReorderItem: s.reorderTab,
                  itemBuilder: (context, i) {
                    final tab = tabById(order[i])!;
                    final enabled = s.isTabEnabled(tab.id);
                    final blocked = s.isPathBlocked(tab.uri(s.username).path);
                    final isStart = tab.id == startId;
                    return Padding(
                      key: ValueKey(tab.id),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: AdaptiveListTile(
                        leading: AdaptiveCheckbox(
                          value: enabled,
                          onChanged: (v) {
                            if (!s.setTabEnabled(tab.id, v ?? false)) {
                              toast(context, 'Keep at least one tab');
                            }
                          },
                        ),
                        title: Row(
                          children: [
                            Icon(
                              isIOS ? tab.cupertinoIcon : tab.icon,
                              size: 22,
                            ),
                            const SizedBox(width: 12),
                            Text(tab.label),
                          ],
                        ),
                        subtitle: blocked
                            ? const Text('Hidden: this section is blocked')
                            : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: () => s.setDefaultTab(tab.id),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Icon(
                                  isIOS
                                      ? (isStart
                                            ? CupertinoIcons.house_fill
                                            : CupertinoIcons.house)
                                      : (isStart
                                            ? Icons.home
                                            : Icons.home_outlined),
                                  color: isStart
                                      ? const Color(0xFF0095F6)
                                      : grey,
                                ),
                              ),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Icon(
                                  isIOS
                                      ? CupertinoIcons.line_horizontal_3
                                      : Icons.drag_handle,
                                  color: grey,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
