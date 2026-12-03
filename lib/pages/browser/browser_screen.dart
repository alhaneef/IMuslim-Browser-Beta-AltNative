// Browser chrome: tabs, omnibox, navigation, reader-mode rendering, downloads.
// Bismillah Ar-Rahman Ar-Raheem.
//
// The engine (inside the flutter_js VM) fetches and parses every page and
// owns URL policy; Flutter renders the extracted structure natively. There
// is no WebView in any form. The omnibox is honest: what it shows is what
// the engine parsed and fetched, and typed engine errors are surfaced.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../state/browser.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class BrowserScreen extends ConsumerStatefulWidget {
  const BrowserScreen({super.key, this.initialUrl});

  /// When set, the browser loads this URL once on first mount (used by the
  /// web-search hook when no shell navigation callback is available).
  final String? initialUrl;

  @override
  ConsumerState<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends ConsumerState<BrowserScreen> {
  final TextEditingController _omnibox = TextEditingController();
  String? _guardLockedBy;
  int _lastHandledRequestId = -1;

  @override
  void dispose() {
    _omnibox.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      ref.read(salahGuardProvider.notifier).load();
      final String? initial = widget.initialUrl;
      if (initial != null && initial.isNotEmpty) {
        await _go(initial);
      }
      // A shell navigation may have fired before this surface mounted; handle
      // any pending request exactly once (id-guarded, see build's ref.listen).
      _handleNavRequest(ref.read(browserNavRequestProvider));
      await _checkGuard();
    });
  }

  void _handleNavRequest(BrowserNavigationRequest? request) {
    if (request != null && request.id != _lastHandledRequestId) {
      _lastHandledRequestId = request.id;
      _go(request.url);
    }
  }

  /// Salah Guard: computes today's adhan/iqamah times through the engine and
  /// locks the omnibox while any enabled prayer window is open.
  Future<void> _checkGuard() async {
    final Set<String> locked = ref.read(salahGuardProvider);
    if (locked.isEmpty) {
      if (mounted) {
        setState(() => _guardLockedBy = null);
      }
      return;
    }
    try {
      await EngineHost.instance.load();
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      final AppSettings settings = ref.read(settingsProvider);
      final DateTime now = DateTime.now();
      final Map<String, EngineSalahTimes> times = await bridge.computeWithIqamah(
        <String, dynamic>{
          'lat': settings.lat,
          'lon': settings.lon,
          'timezoneMinutes': settings.timezoneMinutes,
          'date': <String, int>{
            'y': now.year, 'm': now.month, 'd': now.day,
          },
          'method': settings.method,
          'asrFactor': settings.hanafiAsr ? 2 : 1,
          'highLatRule': 'night-middle',
          'elevationM': 0,
          'ramadan': settings.ramadanMode,
        },
        <String, dynamic>{
          'fajrMinAfter': 20, 'sunriseMinAfter': 15, 'dhuhrMinAfter': 20,
          'asrMinAfter': 20, 'maghribMinAfter': 10, 'ishaMinAfter': 20,
        },
      );
      final int nowMinutes = now.hour * 60 + now.minute;
      final Map<String, int> persisted = await _loadIqamah();
      String? blocking;
      for (final String prayer in locked) {
        final int? adhan = times['base'][prayer];
        final int iqamah = persisted[prayer] ??
            ((adhan ?? 0) + _defaultIqamah(prayer));
        if (adhan != null && nowMinutes >= adhan && nowMinutes <= iqamah) {
          blocking = prayer;
          break;
        }
      }
      if (mounted) {
        setState(() => _guardLockedBy = blocking);
      }
    } catch (_) {
      // Engine failure never silently unlocks; without times we keep the
      // last state and the user can check the Salah screen.
    }
  }

  Future<Map<String, int>> _loadIqamah() => loadIqamahOffsets();

  static int _defaultIqamah(String prayer) => switch (prayer) {
        'sunrise' => 15,
        'maghrib' => 10,
        _ => 20,
      };

  Future<void> _go(String input) async {
    final TabsController tabs = ref.read(tabsProvider.notifier);
    if (_guardLockedBy != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Salah Guard: navigation locked until iqamah ($_guardLockedBy).'),
      ));
      return;
    }
    try {
      await tabs.parseInput(input);
    } catch (Object e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Engine URL parse error: $e'),
      ));
      return;
    }
    await tabs.load(input);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TabsState tabs = ref.watch(tabsProvider);
    final BrowserTab tab = tabs.active;
    // Requests handed over by the home shell / web-search hooks.
    ref.listen<BrowserNavigationRequest?>(browserNavRequestProvider,
        (BrowserNavigationRequest? previous, BrowserNavigationRequest? next) {
      _handleNavRequest(next);
    });
    _omnibox.value = TextEditingValue(
      text: tab.url,
      selection: TextSelection.collapsed(offset: tab.url.length),
    );

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: <Widget>[
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back),
              onPressed: tab.backStack.isEmpty
                  ? null
                  : () => ref.read(tabsProvider.notifier).goBack(),
            ),
            IconButton(
              tooltip: 'Forward',
              icon: const Icon(Icons.arrow_forward),
              onPressed: tab.forwardStack.isEmpty
                  ? null
                  : () => ref.read(tabsProvider.notifier).goForward(),
            ),
            Expanded(
              child: TextField(
                controller: _omnibox,
                enabled: _guardLockedBy == null,
                textInputAction: TextInputAction.go,
                onSubmitted: _go,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: _guardLockedBy != null
                      ? 'Locked by Salah Guard ($_guardLockedBy)'
                      : 'Search or enter address (engine-parsed)',
                  prefixIcon: Icon(
                    _guardLockedBy != null ? Icons.lock_outline : Icons.language,
                    size: 20,
                  ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Reload (re-fetch through the engine)',
              icon: const Icon(Icons.refresh),
              onPressed: tab.url.isEmpty
                  ? null
                  : () => ref.read(tabsProvider.notifier).reload(),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Tabs',
            icon: Badge(
              label: Text('${tabs.tabs.length}'),
              child: const Icon(Icons.tab),
            ),
            onPressed: () => _showTabs(context),
          ),
          IconButton(
            tooltip: 'Downloads',
            icon: const Icon(Icons.download_outlined),
            onPressed: () => _showDownloads(context),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (tab.loading)
            LinearProgressIndicator(color: theme.colorScheme.primary),
          Expanded(child: _TabBody(tab: tab, onNavigate: _go, onLinkTap: _openLink)),
        ],
      ),
    );
  }

  Future<void> _openLink(String href) async {
    final TabsController tabs = ref.read(tabsProvider.notifier);
    final BrowserTab tab = tabs.state.active;
    if (tab.url.isEmpty) {
      return;
    }
    try {
      final String absolute = await tabs.resolveHref(href, tab.url);
      if (absolute.startsWith('javascript:')) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Reader mode does not execute scripts; link skipped honestly.'),
        ));
        return;
      }
      await _go(absolute);
    } catch (Object e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Engine could not resolve link: $e')),
      );
    }
  }

  void _showTabs(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) => Consumer(
        builder: (BuildContext context, WidgetRef ref, _) {
          final TabsState tabs = ref.watch(tabsProvider);
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text('Tabs (${tabs.tabs.length})',
                          style: Theme.of(context).textTheme.titleMedium),
                      TextButton.icon(
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New tab'),
                        onPressed: () {
                          ref.read(tabsProvider.notifier).newTab();
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                    ],
                  ),
                ),
                for (int i = 0; i < tabs.tabs.length; i++)
                  ListTile(
                    leading: Icon(
                      i == tabs.activeIndex
                          ? Icons.tab_selected
                          : Icons.tab_unselected,
                    ),
                    title: Text(
                      tabs.tabs[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      tabs.tabs[i].url.isEmpty ? '(empty)' : tabs.tabs[i].url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => ref.read(tabsProvider.notifier).closeTab(i),
                    ),
                    onTap: () {
                      ref.read(tabsProvider.notifier).setActive(i);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showDownloads(BuildContext context) {
    ref.invalidate(downloadsProvider);
    showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) => Consumer(
        builder: (BuildContext context, WidgetRef ref, _) {
          final AsyncValue<List<Map<String, Object?>>> downloads =
              ref.watch(downloadsProvider);
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text('Downloads', style: Theme.of(context).textTheme.titleMedium),
                      TextButton.icon(
                        icon: const Icon(Icons.download, size: 18),
                        label: const Text('Download current URL'),
                        onPressed: ref.read(tabsProvider).active.url.isEmpty
                            ? null
                            : () async {
                                final String url = ref.read(tabsProvider).active.url;
                                final String result = await ref
                                    .read(downloadsServiceProvider)
                                    .download(url);
                                if (sheetContext.mounted) {
                                  ScaffoldMessenger.of(sheetContext).showSnackBar(
                                    SnackBar(content: Text(result.startsWith('/')
                                        ? 'Saved: $result'
                                        : result)),
                                  );
                                }
                                ref.invalidate(downloadsProvider);
                              },
                      ),
                    ],
                  ),
                ),
                downloads.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (Object e, StackTrace _) => Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('$e'),
                  ),
                  data: (List<Map<String, Object?>> rows) {
                    if (rows.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No downloads yet.')),
                      );
                    }
                    return Column(
                      children: rows
                          .map((Map<String, Object?> row) => ListTile(
                                dense: true,
                                leading: const Icon(Icons.description_outlined),
                                title: Text(row['path'] as String,
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '${row['status']} | ${(row['bytes'] as num).toInt()} bytes | ${row['mime']}'),
                              ))
                          .toList(),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.tab, required this.onNavigate, required this.onLinkTap});

  final BrowserTab tab;
  final ValueChanged<String> onNavigate;
  final ValueChanged<String> onLinkTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (tab.url.isEmpty) {
      return _StartPage(onNavigate: onNavigate);
    }
    if (tab.loading) {
      return const LoadingView(caption: 'Fetching and parsing inside the engine VM');
    }
    if (tab.error != null) {
      return ErrorState(error: tab.error!, onRetry: () => onNavigate(tab.url));
    }
    final Map<String, dynamic>? page = tab.page;
    if (page == null) {
      return const EmptyState(message: 'Nothing parsed yet.');
    }
    final bool rtl = page['dir'] == 'rtl';
    final List<dynamic> headings = page['headings'] as List<dynamic>? ?? <dynamic>[];
    final List<dynamic> blocks = page['blocks'] as List<dynamic>? ?? <dynamic>[];
    final List<dynamic> links = page['links'] as List<dynamic>? ?? <dynamic>[];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          page['title']?.toString() ?? tab.url,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'status ${page['status']} | finalUrl: ${page['finalUrl']} | parse errors: ${page['parseErrors']}',
          style: theme.textTheme.labelSmall,
        ),
        const SizedBox(height: 12),
        Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (final dynamic h in headings)
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Text(
                    h['text'].toString(),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: switch (h['level'] as num?) {
                        2 => 22,
                        3 => 19,
                        4 => 17,
                        _ => 16,
                      },
                    ),
                  ),
                ),
              for (final dynamic b in blocks)
                _Block(block: b, theme: theme),
            ],
          ),
        ),
        if (links.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text('Links on page (${links.length}, capped 500)', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          ...links.take(100).map((dynamic l) {
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link, size: 18),
              title: Text(
                (l['text'] as String?)?.isEmpty == true ? l['href'] as String : l['text'] as String,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(l['href'] as String,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => onLinkTap(l['href'] as String),
            );
          }),
        ],
      ],
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.block, required this.theme});

  final Map<String, dynamic> block;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final String type = block['type'] as String? ?? 'paragraph';
    final String text = block['text'] as String? ?? '';
    switch (type) {
      case 'listItem':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 7, right: 8),
                child: Icon(
                  block['listType'] == 'ol' ? Icons.circle_outlined : Icons.fiber_manual_record,
                  size: 8,
                  color: theme.colorScheme.primary,
                ),
              ),
              Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
            ],
          ),
        );
      case 'quote':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: theme.colorScheme.secondary, width: 3)),
            color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          ),
          child: Text(text, style: theme.textTheme.bodyLarge),
        );
      case 'code':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          width: double.infinity,
          color: theme.colorScheme.surfaceContainerHighest,
          child: Text(text, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
        );
      default:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(text, style: theme.textTheme.bodyLarge),
        );
    }
  }
}

class _StartPage extends StatelessWidget {
  const _StartPage({required this.onNavigate});

  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<(String, String, IconData)> shortcuts = <(String, String, IconData)>[
      ('https://example.com', 'example.com (engine fetch test)', Icons.public),
      ('https://www.gutenberg.org', 'Project Gutenberg (text-heavy reader test)', Icons.local_library),
      ('https://al-quran.info', 'al-quran.info', Icons.menu_book),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Icon(Icons.travel_explore, size: 44, color: theme.colorScheme.primary),
              const SizedBox(height: 8),
              Text(
                'Reader mode through BirrBrowserEngine',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'The engine fetches and parses pages inside the JS VM; Flutter renders the text natively. No WebView exists in this app.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              ...shortcuts.map(((String, String, IconData) s) => Card(
                    child: ListTile(
                      leading: Icon(s.$3),
                      title: Text(s.$2),
                      subtitle: Text(s.$1),
                      onTap: () => onNavigate(s.$1),
                    ),
                  )),
            ],
          ),
        ),
      ),
    );
  }
}
