// Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu
// lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh.
//
// IMuslim Browser — Edition B (AltNative) app root.
//
// One engine stack: everything reaches BirrBrowserEngine through
// engineBridgeProvider (lib/state/providers.dart) over the single VM host
// (lib/engine/engine_host.dart). Rendering is 100% native Flutter; the web
// pipeline is the engine's reader pipeline. No WebView, no React, no mock
// data, no emoji.
//
// Shell model: the BrowserHome keeps a strip of shell tabs whose URLs are
//   imuslim://dashboard            -> the dashboard (Hijri-first home)
//   imuslim://app/<name>           -> an app page (quran, salah, settings, ...)
//   imuslim://search?q=<encoded>   -> the corpus/web search screen
//   imuslim://web                  -> the reader-mode browser surface
// Omnibox input is classified by the ENGINE's URL parser; text falls back to
// the search screen; typed engine errors surface verbatim (never silently
// rerouted).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine/engine_bridge.dart';
import 'engine/engine_host.dart';
import 'pages/adhkar/index.dart';
import 'pages/bookmarks/index.dart';
import 'pages/browser/index.dart';
import 'pages/calendar/index.dart';
import 'pages/hadith/index.dart';
import 'pages/home/index.dart';
import 'pages/khatm/index.dart';
import 'pages/misc/index.dart';
import 'pages/productivity/index.dart';
import 'pages/qibla/index.dart';
import 'pages/quran/index.dart';
import 'pages/salah/index.dart';
import 'pages/search/index.dart';
import 'pages/settings/index.dart';
import 'state/browser.dart';
import 'state/providers.dart';
import 'theme.dart';

const String shellWebDestination = 'imuslim://web';

void main() {
  runApp(const ProviderScope(child: IMuslimApp()));
}

class IMuslimApp extends ConsumerStatefulWidget {
  const IMuslimApp({super.key});

  @override
  ConsumerState<IMuslimApp> createState() => _IMuslimAppState();
}

class _IMuslimAppState extends ConsumerState<IMuslimApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsProvider.notifier).load();
      ref.read(salahGuardProvider.notifier).load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = ref.watch(settingsProvider);
    final ThemeMode mode = switch (settings.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'IMuslim Browser',
      theme: buildSakinaTheme(Brightness.light),
      darkTheme: buildSakinaTheme(Brightness.dark),
      themeMode: mode,
      home: const BrowserHome(),
    );
  }
}

class BrowserHome extends ConsumerStatefulWidget {
  const BrowserHome({super.key});

  @override
  ConsumerState<BrowserHome> createState() => _BrowserHomeState();
}

class _BrowserHomeState extends ConsumerState<BrowserHome> {
  final TextEditingController _omnibox = TextEditingController();
  final List<String> _tabs = <String>['imuslim://dashboard'];
  int _active = 0;

  @override
  void dispose() {
    _omnibox.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Routing
  // ---------------------------------------------------------------------------

  void _openShellRoute(String route) {
    setState(() {
      if (_active < _tabs.length &&
          _tabs[_active] == 'imuslim://dashboard' &&
          route != 'imuslim://dashboard') {
        // Keep the dashboard tab alive; open apps in the next tab.
        _tabs.insert(_active + 1, route);
        _active += 1;
      } else if (_active < _tabs.length) {
        _tabs[_active] = route;
      } else {
        _tabs.add(route);
        _active = _tabs.length - 1;
      }
    });
  }

  /// Web navigation goes through the ENGINE URL parser (typed errors surfaced
  /// verbatim), then is handed to the single reader-mode browser surface.
  Future<void> _goWeb(String input) async {
    final String trimmed = input.trim();
    if (trimmed.isEmpty) {
      return;
    }
    try {
      await EngineHost.instance.load();
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      String effective = trimmed;
      try {
        await bridge.parseUrl(effective);
      } on EngineCallException {
        if (effective.contains('://')) {
          rethrow;
        }
        // Domain-like input without a scheme: try the https form once.
        effective = 'https://$effective';
        await bridge.parseUrl(effective);
      }
      final Map<String, dynamic> parsed = await bridge.parseUrl(effective);
      final String scheme = (parsed['scheme'] as String?)?.toLowerCase() ?? '';
      if (scheme != 'http' && scheme != 'https') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Reader mode opens http(s) only; "$scheme" URLs are never '
                'executed or opened (honest refusal).'),
          ));
        }
        return;
      }
      final String absolute = await bridge.resolveUrl(effective, 'https://localhost/');
      setState(() {
        final int existing = _tabs.indexOf(shellWebDestination);
        if (existing >= 0) {
          _active = existing;
        } else {
          _tabs.add(shellWebDestination);
          _active = _tabs.length - 1;
        }
      });
      browserNavigationRequestId += 1;
      ref.read(browserNavRequestProvider.notifier).state = BrowserNavigationRequest(
        id: browserNavigationRequestId,
        url: absolute,
      );
    } on EngineCallException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Engine URL parse error: ${e.message}'),
        ));
      }
    } catch (Object e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Engine VM unavailable: $e'),
        ));
      }
    }
  }

  /// The single navigation entry for the omnibox, the dashboard grid, and the
  /// search screen's web hook.
  Future<void> _navigate(String input) async {
    final String trimmed = input.trim();
    if (trimmed.isEmpty) {
      return;
    }
    if (trimmed == 'imuslim://dashboard') {
      _openShellRoute(trimmed);
      return;
    }
    if (trimmed.startsWith('imuslim://app/')) {
      _openShellRoute(trimmed);
      return;
    }
    if (trimmed.startsWith('imuslim://search')) {
      final Uri uri = Uri.parse(trimmed);
      _openShellRoute(trimmed.startsWith('imuslim://search?q=')
          ? trimmed
          : 'imuslim://search?q=${uri.queryParameters['q'] ?? ''}');
      return;
    }
    if (trimmed.startsWith('imuslim://')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Unknown imuslim route: $trimmed (honest refusal)'),
        ));
      }
      return;
    }
    final bool looksLikeUrl = trimmed.contains('://') ||
        (trimmed.contains('.') && !trimmed.contains(' '));
    if (!looksLikeUrl) {
      _openShellRoute('imuslim://search?q=${Uri.encodeComponent(trimmed)}');
      return;
    }
    await _goWeb(trimmed);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String active =
        _active < _tabs.length ? _tabs[_active] : 'imuslim://dashboard';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 8,
        title: TextField(
          controller: _omnibox,
          textInputAction: TextInputAction.go,
          onSubmitted: (String value) => _navigate(value),
          decoration: const InputDecoration(
            isDense: true,
            hintText: 'Bismillah — search or enter address',
            prefixIcon: Icon(Icons.language, size: 20),
          ),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Go',
            icon: const Icon(Icons.arrow_forward),
            onPressed: () => _navigate(_omnibox.text),
          ),
          IconButton(
            tooltip: 'New tab',
            icon: const Icon(Icons.add),
            onPressed: () => setState(() {
              _tabs.add('imuslim://dashboard');
              _active = _tabs.length - 1;
            }),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          _TabStrip(
            tabs: _tabs,
            activeIndex: _active,
            onSelect: (int index) => setState(() => _active = index),
            onClose: (int index) => setState(() {
              if (_tabs.length <= 1) {
                _tabs[0] = 'imuslim://dashboard';
                _active = 0;
                return;
              }
              _tabs.removeAt(index);
              if (_active >= _tabs.length) {
                _active = _tabs.length - 1;
              } else if (_active > index) {
                _active -= 1;
              }
            }),
          ),
          Expanded(child: _bodyFor(active)),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navIndexFor(active),
        onDestinationSelected: (int index) {
          const List<String> routes = <String>[
            'imuslim://dashboard',
            'imuslim://app/quran',
            'imuslim://app/salah',
            'imuslim://app/adhkar',
            shellWebDestination,
          ];
          _openShellRoute(routes[index]);
        },
        destinations: const <Widget>[
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: 'Quran'),
          NavigationDestination(icon: Icon(Icons.schedule_outlined), selectedIcon: Icon(Icons.schedule), label: 'Salah'),
          NavigationDestination(icon: Icon(Icons.self_improvement_outlined), selectedIcon: Icon(Icons.self_improvement), label: 'Adhkar'),
          NavigationDestination(icon: Icon(Icons.public_outlined), selectedIcon: Icon(Icons.public), label: 'Browser'),
        ],
      ),
    );
  }

  Widget _bodyFor(String route) {
    if (route == 'imuslim://dashboard') {
      return DashboardScreen(onNavigate: (String r) => _navigate(r));
    }
    if (route.startsWith('imuslim://app/')) {
      return _appPage(route.substring('imuslim://app/'.length));
    }
    if (route.startsWith('imuslim://search')) {
      final Uri uri = Uri.parse(route);
      return SearchScreen(
        key: ValueKey<String>(route),
        initialQuery: uri.queryParameters['q'] ?? '',
        onNavigate: (String r) => _navigate(r),
      );
    }
    if (route == shellWebDestination || route.startsWith('http')) {
      return const BrowserScreen();
    }
    return ErrorState(error: 'Unknown shell route: $route');
  }

  Widget _appPage(String name) {
    switch (name) {
      case 'quran':
        return const QuranHomeScreen();
      case 'hadith':
        return const HadithHomeScreen();
      case 'adhkar':
        return const AdhkarScreen();
      case 'salah':
        return const SalahScreen();
      case 'calendar':
      case 'hijri': // legacy alias kept for old tabs
        return const CalendarScreen();
      case 'qibla':
        return const QiblaScreen();
      case 'khatm':
        return const KhatmScreen();
      case 'productivity':
        return const ProductivityScreen();
      case 'bookmarks':
        return const BookmarksScreen();
      case 'browser':
        return const BrowserScreen();
      case 'search':
        return SearchScreen(onNavigate: (String r) => _navigate(r));
      case 'settings':
        return const SettingsScreen();
      case 'misc':
        return const MiscScreen();
      default:
        return ErrorState(error: 'No app named "$name" (honest routing).');
    }
  }

  int _navIndexFor(String route) {
    if (route == 'imuslim://dashboard') {
      return 0;
    }
    if (route == 'imuslim://app/quran') {
      return 1;
    }
    if (route == 'imuslim://app/salah') {
      return 2;
    }
    if (route == 'imuslim://app/adhkar') {
      return 3;
    }
    if (route == shellWebDestination || route.startsWith('http')) {
      return 4;
    }
    // Other app surfaces keep the Home highlight (they are reachable from the
    // dashboard grid, which the Home tab shows).
    return 0;
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.tabs,
    required this.activeIndex,
    required this.onSelect,
    required this.onClose,
  });

  final List<String> tabs;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onClose;

  static String labelFor(String route) {
    if (route == 'imuslim://dashboard') {
      return 'Dashboard';
    }
    if (route.startsWith('imuslim://app/')) {
      final String name = route.substring('imuslim://app/'.length);
      return name[0].toUpperCase() + name.substring(1);
    }
    if (route.startsWith('imuslim://search')) {
      final String q = Uri.tryParse(route)?.queryParameters['q'] ?? '';
      return q.isEmpty ? 'Search' : 'Search: $q';
    }
    if (route == shellWebDestination) {
      return 'Reader browser';
    }
    final Uri? uri = Uri.tryParse(route);
    return uri?.host.isEmpty == false ? uri!.host : route;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      height: 44,
      child: Row(
        children: <Widget>[
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              itemCount: tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 4),
              itemBuilder: (BuildContext context, int index) {
                final bool selected = index == activeIndex;
                return ChoiceChip(
                  label: Text(labelFor(tabs[index])),
                  selected: selected,
                  visualDensity: VisualDensity.compact,
                  onSelected: (bool _) => onSelect(index),
                  avatar: selected
                      ? Icon(Icons.tab_selected, size: 14, color: theme.colorScheme.primary)
                      : const Icon(Icons.tab_unselected, size: 14),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
