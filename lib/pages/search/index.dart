// Search — Shariah-conscious corpus search + the user-triggered web search
// hook. Corpora search runs in TWO honest, labeled modes:
//   1. inside the engine VM (__birrCorpusSearch over resident corpora, with
//      measured tookMs and residency state from __birrCorpusState), and
//   2. in-Dart over the same bundled corpora with the identical normalization
//      (documented deliberate redundancy so search never waits for the VM).
// The web hook navigates to a real search endpoint and opens it through the
// engine reader pipeline. No WebView, no invented results.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/corpora_repository.dart';
import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../state/providers.dart';
import '../widgets.dart';
import '../browser/index.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery = '', this.onNavigate});

  final String initialQuery;
  final void Function(String route)? onNavigate;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

enum _SearchMode { vm, dart }

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialQuery);
  _SearchMode _mode = _SearchMode.vm;
  Map<String, dynamic>? _vmResult;
  List<Map<String, dynamic>> _dartResults = <Map<String, dynamic>>[];
  String? _error;
  bool _searching = false;
  String _lastQuery = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final String query = _controller.text.trim();
    if (query.isEmpty) {
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _lastQuery = query;
    });
    try {
      if (_mode == _SearchMode.vm) {
        await EngineHost.instance.load();
        // Corpora residency is ensured by the repository load (sha256 gate +
        // chunked VM upload); the search reports residency honestly.
        await ref.read(corporaProvider.future);
        final EngineBridge bridge = ref.read(engineBridgeProvider);
        final Map<String, dynamic> result = await bridge.corpusSearch(query, limit: 50);
        if (!mounted) {
          return;
        }
        setState(() {
          _vmResult = result;
          _dartResults = <Map<String, dynamic>>[];
        });
      } else {
        final CorporaRepository repo = await ref.read(corporaProvider.future);
        final List<Map<String, dynamic>> quran = repo.searchQuran(query, limit: 30);
        final List<Map<String, dynamic>> hadith =
            repo.searchHadith(query, null, 30);
        if (!mounted) {
          return;
        }
        setState(() {
          _vmResult = null;
          _dartResults = <Map<String, dynamic>>[...quran, ...hadith];
        });
      }
    } catch (Object e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = e;
        _vmResult = null;
        _dartResults = <Map<String, dynamic>>[];
      });
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  void _webSearch() {
    final String query = _controller.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Type a query first')));
      return;
    }
    // Real, user-triggered web navigation through the engine reader pipeline.
    final String url = 'https://duckduckgo.com/html/?q=${Uri.encodeComponent(query)}';
    if (widget.onNavigate != null) {
      widget.onNavigate!(url);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (BuildContext context) => BrowserScreen(initialUrl: url),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<Map<String, dynamic>> residency = ref.watch(corpusStateProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _run(),
              decoration: InputDecoration(
                hintText: 'Search the Qur\'an and Hadith (Arabic normalization)',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  tooltip: 'Search',
                  onPressed: _run,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: <Widget>[
                ChoiceChip(
                  label: const Text('Engine VM'),
                  selected: _mode == _SearchMode.vm,
                  onSelected: (bool selected) =>
                      setState(() => _mode = selected ? _SearchMode.vm : _SearchMode.dart),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Dart twin'),
                  selected: _mode == _SearchMode.dart,
                  onSelected: (bool selected) =>
                      setState(() => _mode = selected ? _SearchMode.dart : _SearchMode.vm),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.public, size: 18),
                  label: const Text('Web (reader mode)'),
                  onPressed: _webSearch,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: residency.maybeWhen(
                data: (Map<String, dynamic> map) => Text(
                  'VM residency: ${map['quran']} ayat | '
                  '${(map['hadith'] as List<dynamic>? ?? <dynamic>[]).map((dynamic h) => '${h['name']} ${h['hadiths']}').join(', ')} | '
                  'normalization: diacritics, tatweel, alef/ya/ta-marbuta folds',
                  style: theme.textTheme.bodySmall,
                ),
                orElse: () => const SizedBox.shrink(),
              ),
            ),
          ),
          Expanded(
            child: _searching
                ? LoadingView(
                    caption: _mode == _SearchMode.vm
                        ? 'Scanning resident corpora inside the VM'
                        : 'Scanning the bundled corpora in Dart')
                : _error != null
                    ? ErrorState(error: _error!, onRetry: _run)
                    : _lastQuery.isEmpty
                        ? const EmptyState(
                            icon: Icons.travel_explore,
                            message: 'Type a query and search. Results come only from the '
                                'bundled real corpora or the engine VM scan.')
                        : _mode == _SearchMode.vm
                            ? _VmResults(result: _vmResult, query: _lastQuery)
                            : _DartResults(results: _dartResults, query: _lastQuery),
          ),
        ],
      ),
    );
  }
}

class _VmResults extends StatelessWidget {
  const _VmResults({required this.result, required this.query});

  final Map<String, dynamic>? result;
  final String query;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (result == null) {
      return const SizedBox.shrink();
    }
    final List<dynamic> quran = result!['quran'] as List<dynamic>? ?? <dynamic>[];
    final List<dynamic> hadith = result!['hadith'] as List<dynamic>? ?? <dynamic>[];
    if (quran.isEmpty && hadith.isEmpty) {
      return EmptyState(
          message: 'No match for "$query" in the resident corpora (engine VM scan).');
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          'Engine VM scan: ${quran.length} ayat + ${hadith.length} hadith | '
          'took ${result!['tookMs']} ms | truncated: ${result!['truncated']}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        for (final dynamic r in quran)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Chip(
                    label: Text('${r['chapter']}:${r['verse']}'),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(height: 8),
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(r['text'].toString(),
                        style: const TextStyle(fontSize: 18, height: 1.9)),
                  ),
                ],
              ),
            ),
          ),
        for (final dynamic r in hadith)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('${r['collection']} ${r['hadithnumber']}'
                      '${(r['section'] as String?)?.isNotEmpty == true ? ' | ${r['section']}' : ''}',
                      style: theme.textTheme.labelLarge
                          ?.copyWith(color: theme.colorScheme.primary)),
                  const SizedBox(height: 6),
                  Text(r['text'].toString(), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _DartResults extends StatelessWidget {
  const _DartResults({required this.results, required this.query});

  final List<Map<String, dynamic>> results;
  final String query;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return EmptyState(
          message: 'No match for "$query" in the bundled corpora (Dart twin scan).');
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: results.length,
      itemBuilder: (BuildContext context, int index) {
        final Map<String, dynamic> r = results[index];
        final bool isQuran = r.containsKey('chapter');
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  isQuran
                      ? 'Qur\'an ${r['chapter']}:${r['verse']} | Dart twin scan (same normalization as the VM)'
                      : '${r['collection']} ${r['hadithnumber']}'
                          '${(r['section'] as String?)?.isNotEmpty == true ? ' | ${r['section']}' : ''} | Dart twin scan',
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: Theme.of(context).colorScheme.primary),
                ),
                const SizedBox(height: 6),
                if (isQuran)
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(r['text'].toString(),
                        style: const TextStyle(fontSize: 18, height: 1.9)),
                  )
                else
                  Text(r['text'].toString(),
                      style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        );
      },
    );
  }
}
