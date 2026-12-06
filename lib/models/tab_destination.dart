import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

const igHost = 'www.instagram.com';

/// A page that can be a bottom-bar tab and the start page.
class TabDestination {
  const TabDestination({
    required this.id,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.cupertinoIcon,
    required this.cupertinoSelectedIcon,
    required this.sfSymbol,
    required this.path,
    this.query,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// iOS 18 and older (Cupertino tab bar).
  final IconData cupertinoIcon;
  final IconData cupertinoSelectedIcon;

  /// iOS 26+ native Liquid Glass tab bar. The selected icon is `<name>.fill`.
  final String sfSymbol;
  String get sfSymbolSelected =>
      sfSymbol == 'magnifyingglass' ? sfSymbol : '$sfSymbol.fill';

  /// Path on instagram.com. `{username}` is replaced with your username.
  final String path;
  final Map<String, String>? query;

  Uri uri(String? username) {
    var p = path;
    if (p.contains('{username}')) {
      // Until the username is known, open the feed: Insta learns your
      // username from Instagram's own nav there.
      p = username == null ? '/' : p.replaceAll('{username}', username);
    }
    return Uri.https(igHost, p, query);
  }

  /// Whether [url] is this tab's page, used to highlight the right tab.
  bool matches(Uri url, String? username) {
    final mine = uri(username);
    final p = url.path.endsWith('/') ? url.path : '${url.path}/';
    if (id == 'chat') return p.startsWith('/direct/');
    if (mine.path == '/') {
      return p == '/' &&
          url.queryParameters['variant'] == mine.queryParameters['variant'];
    }
    return p.startsWith(mine.path);
  }
}

const allTabs = <TabDestination>[
  // Same order as Instagram's own tab bar first, then the extras.
  TabDestination(
    id: 'home',
    label: 'Home',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    cupertinoIcon: CupertinoIcons.house,
    cupertinoSelectedIcon: CupertinoIcons.house_fill,
    sfSymbol: 'house',
    path: '/',
  ),
  TabDestination(
    id: 'search',
    label: 'Search',
    icon: Icons.search,
    selectedIcon: Icons.search,
    cupertinoIcon: CupertinoIcons.search,
    cupertinoSelectedIcon: CupertinoIcons.search,
    sfSymbol: 'magnifyingglass',
    path: '/explore/search/',
  ),
  TabDestination(
    id: 'reels',
    label: 'Reels',
    icon: Icons.movie_outlined,
    selectedIcon: Icons.movie,
    cupertinoIcon: CupertinoIcons.play_rectangle,
    cupertinoSelectedIcon: CupertinoIcons.play_rectangle_fill,
    sfSymbol: 'play.rectangle',
    path: '/reels/',
  ),
  TabDestination(
    id: 'chat',
    label: 'Chat',
    icon: Icons.chat_bubble_outline,
    selectedIcon: Icons.chat_bubble,
    cupertinoIcon: CupertinoIcons.chat_bubble,
    cupertinoSelectedIcon: CupertinoIcons.chat_bubble_fill,
    sfSymbol: 'bubble.left',
    path: '/direct/inbox/',
  ),
  TabDestination(
    id: 'profile',
    label: 'Profile',
    icon: Icons.person_outline,
    selectedIcon: Icons.person,
    cupertinoIcon: CupertinoIcons.person_crop_circle,
    cupertinoSelectedIcon: CupertinoIcons.person_crop_circle_fill,
    sfSymbol: 'person.crop.circle',
    path: '/{username}/',
  ),
  TabDestination(
    id: 'following',
    label: 'Following',
    icon: Icons.people_outline,
    selectedIcon: Icons.people,
    cupertinoIcon: CupertinoIcons.person_2,
    cupertinoSelectedIcon: CupertinoIcons.person_2_fill,
    sfSymbol: 'person.2',
    path: '/',
    query: {'variant': 'following'},
  ),
  TabDestination(
    id: 'favorites',
    label: 'Favorites',
    icon: Icons.star_outline,
    selectedIcon: Icons.star,
    cupertinoIcon: CupertinoIcons.star,
    cupertinoSelectedIcon: CupertinoIcons.star_fill,
    sfSymbol: 'star',
    path: '/',
    query: {'variant': 'favorites'},
  ),
  TabDestination(
    id: 'notifications',
    label: 'Activity',
    icon: Icons.favorite_border,
    selectedIcon: Icons.favorite,
    cupertinoIcon: CupertinoIcons.heart,
    cupertinoSelectedIcon: CupertinoIcons.heart_fill,
    sfSymbol: 'heart',
    path: '/accounts/activity/',
  ),
];

TabDestination? tabById(String id) {
  for (final t in allTabs) {
    if (t.id == id) return t;
  }
  return null;
}
