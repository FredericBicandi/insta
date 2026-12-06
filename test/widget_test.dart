import 'package:flutter_test/flutter_test.dart';
import 'package:insta/services/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:insta/models/tab_destination.dart';

void main() {
  test('Following tab opens the following-only feed', () {
    final t = tabById('following')!;
    expect(
      t.uri(null).toString(),
      'https://www.instagram.com/?variant=following',
    );
    expect(
      t.matches(
        Uri.parse('https://www.instagram.com/?variant=following'),
        null,
      ),
      isTrue,
    );
    expect(t.matches(Uri.parse('https://www.instagram.com/'), null), isFalse);
  });

  test('Default tabs mirror Instagram and open on Home', () async {
    SharedPreferences.setMockInitialValues({});
    final s = SettingsStore(await SharedPreferences.getInstance(), const []);
    expect(s.visibleTabs.map((t) => t.id), [
      'home',
      'search',
      'reels',
      'chat',
      'profile',
    ]);
    expect(s.startTab.id, 'home');
  });

  test('Tab choices saved under the old defaults are reset once', () async {
    SharedPreferences.setMockInitialValues({
      'tabsEnabled': ['chat', 'following', 'profile'],
      'defaultTab': 'chat',
    });
    final prefs = await SharedPreferences.getInstance();
    expect(SettingsStore(prefs, const []).startTab.id, 'home');
    // After the reset, new choices stick.
    SettingsStore(prefs, const []).setDefaultTab('chat');
    expect(SettingsStore(prefs, const []).startTab.id, 'chat');
  });
}
