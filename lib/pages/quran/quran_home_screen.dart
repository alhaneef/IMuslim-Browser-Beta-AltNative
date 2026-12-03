// Qur'an reader: 114 real surahs from the bundled chapters.json, Uthmani
// ayat from the bundled uthmani.json, full-text search, bookmarks + history.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../data/corpora_repository.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class QuranHomeScreen extends ConsumerStatefulWidget {
  const QuranHomeScreen({super.key});

  @override
  ConsumerState<QuranHomeScreen> createState() => _QuranHomeScreenState();
}

class _QuranHomeScreenState extends ConsumerState<QuranHomeScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final AsyncValue<CorporaRepository> corpora = ref.watch(corporaProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Qur\'an')),
      body: corpora.when(
        loading: () => const LoadingView(caption: 'Verifying corpora sha256 and loading real data'),
        error: (Object e, StackTrace _) => ErrorState(error: e, onRetry: () => ref.invalidate(corporaProvider)),
        data: (CorporaRepository repo) {
          final List<QuranChapter> chapters = repo.chapters;
          final List<Map<String, dynamic>> searchResults =
              _query.trim().isEmpty ? <Map<String, dynamic>>[] : repo.searchQuran(_query, limit: 40);
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search the Qur\'an (real bundled Uthmani text)',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() => _query = ''),
                          ),
                  ),
                  onChanged: (String v) => setState(() => _query = v),
                  textInputAction: TextInputAction.search,
                ),
              ),
              Expanded(
                child: _query.trim().isEmpty
                    ? _SurahList(repo: repo, chapters: chapters)
                    : _SearchResults(repo: repo, results: searchResults, query: _query),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SurahList extends ConsumerWidget {
  const _SurahList({required this.repo, required this.chapters});

  final CorporaRepository repo;
  final List<QuranChapter> chapters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.builder(
      itemCount: chapters.length,
      itemBuilder: (BuildContext context, int index) {
        final QuranChapter c = chapters[index];
        return Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: SizedBox(
              width: 40,
              child: Text(
                '${c.id}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            title: Text(c.transliteration, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              '${c.type} | ${c.totalVerses} ayat | ${c.translation}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              c.name,
              style: const TextStyle(fontSize: 20),
              textDirection: TextDirection.rtl,
            ),
            onTap: () => _openSurah(context, ref, c),
          ),
        );
      },
    );
  }

  void _openSurah(BuildContext context, WidgetRef ref, QuranChapter c) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (BuildContext context) => SurahScreen(chapter: c),
    ));
  }
}

class _SearchResults extends ConsumerWidget {
  const _SearchResults({required this.repo, required this.results, required this.query});

  final CorporaRepository repo;
  final List<Map<String, dynamic>> results;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (results.isEmpty) {
      return const EmptyState(message: 'No ayat match this query in the bundled Uthmani text.');
    }
    return ListView.builder(
      itemCount: results.length,
      itemBuilder: (BuildContext context, int index) {
        final Map<String, dynamic> r = results[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Chip(
                      label: Text('${r['chapter']}:${r['verse']}'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (r['exact'] == true) ...<Widget>[
                      const SizedBox(width: 8),
                      const Chip(label: Text('prefix match'), visualDensity: VisualDensity.compact),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    r['text'].toString(),
                    style: const TextStyle(fontSize: 18, height: 1.9),
                  ),
                ),
                TextButton(
                  onPressed: () => _open(context, ref, r),
                  child: Text('Open ${repo.chapterById(r['chapter'] as int)?.transliteration ?? ''}'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _open(BuildContext context, WidgetRef ref, Map<String, dynamic> r) {
    final QuranChapter? c = repo.chapterById(r['chapter'] as int);
    if (c != null) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (BuildContext context) => SurahScreen(chapter: c, highlightVerse: r['verse'] as int),
      ));
    }
  }
}

class SurahScreen extends ConsumerStatefulWidget {
  const SurahScreen({super.key, required this.chapter, this.highlightVerse});

  final QuranChapter chapter;
  final int? highlightVerse;

  @override
  ConsumerState<SurahScreen> createState() => _SurahScreenState();
}

class _SurahScreenState extends ConsumerState<SurahScreen> {
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final QuranChapter c = widget.chapter;
    final AsyncValue<CorporaRepository> corpora = ref.watch(corporaProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text('${c.id}. ${c.transliteration}'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Bookmark surah',
            icon: const Icon(Icons.bookmark_add_outlined),
            onPressed: () => _bookmark(context),
          ),
        ],
      ),
      body: corpora.when(
        loading: () => const LoadingView(),
        error: (Object e, StackTrace _) => ErrorState(error: e, onRetry: () => ref.invalidate(corporaProvider)),
        data: (CorporaRepository repo) {
          final List<Ayah> ayat = repo.ayatByChapter[c.id] ?? <Ayah>[];
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: ayat.length + 1,
            itemBuilder: (BuildContext context, int index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        c.name,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.rtl,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${c.translation} | ${c.type} | ${c.totalVerses} ayat',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                );
              }
              final Ayah a = ayat[index - 1];
              final bool highlighted = widget.highlightVerse == a.verse;
              return Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onLongPress: () => _bookmarkAyah(context, a),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              '${c.id}:${a.verse}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: highlighted
                                    ? theme.colorScheme.secondary
                                    : theme.colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.bookmark_border, size: 18),
                              tooltip: 'Bookmark ayah',
                              onPressed: () => _bookmarkAyah(context, a),
                            ),
                          ],
                        ),
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Text(
                            a.text,
                            style: const TextStyle(fontSize: 20, height: 2.0),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _bookmark(BuildContext context) async {
    final QuranChapter c = widget.chapter;
    await addBookmark(
      kind: 'quran',
      ref: 'surah:${c.id}',
      label: 'Surah ${c.transliteration} (${c.id})',
      detail: '${c.translation} | ${c.totalVerses} ayat',
    );
    ref.invalidate(bookmarksProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Bookmarked Surah ${c.transliteration}')),
      );
    }
  }

  Future<void> _bookmarkAyah(BuildContext context, Ayah a) async {
    await addBookmark(
      kind: 'quran',
      ref: 'ayah:${a.chapter}:${a.verse}',
      label: '${a.chapter}:${a.verse}',
      detail: a.text.length > 80 ? a.text.substring(0, 80) : a.text,
    );
    ref.invalidate(bookmarksProvider);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Bookmarked ${a.chapter}:${a.verse}')));
    }
  }
}
