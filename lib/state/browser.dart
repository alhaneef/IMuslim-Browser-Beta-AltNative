// Browser chrome state: tabs, downloads service.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Tabs drive the reader-mode pipeline: each tab holds the engine-produced
// page JSON and renders natively. Navigation history per tab is an explicit
// stack (the engine owns URL policy; the tab owns traversal). Downloads are
// real transfers over the host transport (dart:io HttpClient, platform TLS)
// recorded in sqflite.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../data/app_db.dart';
import '../engine/engine_bridge.dart';

class BrowserTab {
  BrowserTab({
    required this.id,
    this.url = '',
    this.title = 'New tab',
    this.page,
    this.loading = false,
    this.error,
  });

  final String id;
  String url;
  String title;
  Map<String, dynamic>? page;
  bool loading;
  String? error;

  final List<String> backStack = <String>[];
  final List<String> forwardStack = <String>[];
}

class TabsState {
  const TabsState({
    required this.tabs,
    required this.activeIndex,
  });

  final List<BrowserTab> tabs;
  final int activeIndex;

  BrowserTab get active => tabs[activeIndex];

  TabsState copyWith({List<BrowserTab>? tabs, int? activeIndex}) => TabsState(
        tabs: tabs ?? this.tabs,
        activeIndex: activeIndex ?? this.activeIndex,
      );
}

class TabsController extends StateNotifier<TabsState> {
  TabsController(this._bridge) : super(TabsState(tabs: <BrowserTab>[BrowserTab(id: _newId())], activeIndex: 0));

  final EngineBridge _bridge;
  static int _counter = 0;

  static String _newId() {
    _counter += 1;
    return 'tab-$_counter-${DateTime.now().microsecondsSinceEpoch}';
  }

  void newTab() {
    final List<BrowserTab> tabs = state.tabs.toList()..add(BrowserTab(id: _newId()));
    state = state.copyWith(tabs: tabs, activeIndex: tabs.length - 1);
  }

  void closeTab(int index) {
    final List<BrowserTab> tabs = state.tabs.toList();
    if (tabs.length <= 1) {
      tabs[0] = BrowserTab(id: _newId());
      state = state.copyWith(tabs: tabs, activeIndex: 0);
      return;
    }
    tabs.removeAt(index);
    int active = state.activeIndex;
    if (active >= tabs.length) {
      active = tabs.length - 1;
    }
    state = state.copyWith(tabs: tabs, activeIndex: active);
  }

  void setActive(int index) {
    if (index >= 0 && index < state.tabs.length) {
      state = state.copyWith(activeIndex: index);
    }
  }

  /// Validate input through the engine URL parser (typed errors surfaced).
  Future<Map<String, dynamic>> parseInput(String input) async {
    return _bridge.parseUrl(input);
  }

  /// Resolve a link against the current page base through the engine.
  Future<String> resolveHref(String href, String base) {
    return _bridge.resolveUrl(href, base);
  }

  /// Fetch + parse a page inside the engine VM, then record history.
  Future<void> load(String url, {bool pushBack = true}) async {
    final BrowserTab tab = state.active;
    final String target = url.trim();
    if (target.isEmpty) {
      return;
    }
    if (pushBack && tab.url.isNotEmpty) {
      tab.backStack.add(tab.url);
      tab.forwardStack.clear();
    }
    tab.url = target;
    tab.loading = true;
    tab.error = null;
    tab.title = target;
    state = state.copyWith();

    try {
      final Map<String, dynamic> page = await _bridge.fetchPage(target);
      tab.page = page;
      tab.title =
          page['title'] is String && (page['title'] as String).isNotEmpty
              ? page['title'] as String
              : target;
      tab.error = page['error'] is String && (page['error'] as String).isNotEmpty
          ? page['error'] as String
          : null;
      await addHistory(kind: 'page', ref: target, label: tab.title);
    } catch (Object error) {
      tab.page = null;
      tab.error = error.toString();
    } finally {
      tab.loading = false;
      state = state.copyWith();
    }
  }

  Future<bool> goBack() async {
    final BrowserTab tab = state.active;
    if (tab.backStack.isEmpty) {
      return false;
    }
    final String previous = tab.backStack.removeLast();
    tab.forwardStack.add(tab.url);
    await load(previous, pushBack: false);
    return true;
  }

  Future<bool> goForward() async {
    final BrowserTab tab = state.active;
    if (tab.forwardStack.isEmpty) {
      return false;
    }
    final String next = tab.forwardStack.removeLast();
    tab.backStack.add(tab.url);
    await load(next, pushBack: false);
    return true;
  }

  void reload() {
    final String url = state.active.url;
    if (url.isNotEmpty) {
      load(url, pushBack: false);
    }
  }

  /// Engine page extract when the tab holds parsed content.
  Map<String, dynamic>? get activePage => state.active.page;
}

final StateNotifierProvider<TabsController, TabsState> tabsProvider =
    StateNotifierProvider<TabsController, TabsState>(
        (Ref ref) => TabsController(ref.watch(engineBridgeProvider)));

// ---------------------------------------------------------------------------
// Shell-to-browser navigation. The home shell (omnibox, web-search hooks)
// validates input through the engine URL parser, then hands the absolute URL
// to the ONE browser surface through this request provider; BrowserScreen
// listens and loads. The id lets the browser ignore duplicate requests.
// ---------------------------------------------------------------------------

class BrowserNavigationRequest {
  const BrowserNavigationRequest({required this.id, required this.url});
  final int id;
  final String url;
}

int browserNavigationRequestId = 0;

final StateProvider<BrowserNavigationRequest?> browserNavRequestProvider =
    StateProvider<BrowserNavigationRequest?>((Ref ref) => null);

// ---------------------------------------------------------------------------
// Downloads: real bytes over the host transport, recorded in sqflite.
// ---------------------------------------------------------------------------

class DownloadsService {
  const DownloadsService();

  /// Fetch [url] with the same transport binding the engine uses (platform
  /// TLS through dart:io), write the bytes under the app's documents
  /// directory, and record the transfer in the downloads table.
  Future<String> download(String url) async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory('${base.path}/downloads');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final String name = 'download-${DateTime.now().millisecondsSinceEpoch}'
        '${_extensionOf(url)}';
    final String path = '${dir.path}/$name';
    final int rowId = await recordDownloadStart(url: url, path: path);

    final HttpClient client = HttpClient()
      ..userAgent = 'IMuslimBrowser/0.1.0 (Edition B AltNative; BirrBrowserEngine host)'
      ..connectionTimeout = const Duration(seconds: 20)
      ..autoUncompress = true;
    try {
      final HttpClientRequest request = await client.getUrl(Uri.parse(url));
      final HttpClientResponse response = await request.close().timeout(
            const Duration(seconds: 60),
          );
      final String mime = response.headers.value('content-type') ?? '';
      final List<int> bytes = <int>[];
      await for (final List<int> chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 64 * 1024 * 1024) {
          await recordDownloadFinish(rowId,
              bytes: bytes.length, mime: mime, status: 'failed:too-large');
          return 'failed: body exceeds the 64 MiB transfer cap';
        }
      }
      await File(path).writeAsBytes(bytes, flush: true);
      final int code = response.statusCode;
      final bool ok = code >= 200 && code < 300;
      await recordDownloadFinish(rowId,
          bytes: bytes.length, mime: mime, status: ok ? 'done' : 'failed:http-$code');
      return ok ? path : 'failed: HTTP $code';
    } catch (Object error) {
      await recordDownloadFinish(rowId,
          bytes: 0, mime: '', status: 'failed:${error.runtimeType}');
      return 'failed: $error';
    } finally {
      client.close(force: true);
    }
  }

  static String _extensionOf(String url) {
    final String clean = url.split('?').first.split('#').first;
    final int dot = clean.lastIndexOf('.');
    final int slash = clean.lastIndexOf('/');
    if (dot > slash && dot >= 0 && clean.length - dot <= 8) {
      return clean.substring(dot);
    }
    return '';
  }
}

final Provider<DownloadsService> downloadsServiceProvider =
    Provider<DownloadsService>((Ref ref) => const DownloadsService());
