// Hadith library: Sahih al-Bukhari and Sahih Muslim from the bundled real
// corpora, with sections, search, bookmarks and history.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../data/corpora_repository.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class HadithHomeScreen extends ConsumerStatefulWidget {
  const HadithHomeScreen({super.key});

  @override
  ConsumerState<HadithHomeScreen> createState() => _HadithHomeScreenState();
}

class _HadithHomeScreenState extends ConsumerState<HadithHomeScreen> {
  String _collection = 'Bukhari';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<CorporaRepository> corpora = ref.watch(corporaProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Hadith')),
      body: corpora.when(
        loading: () => const LoadingView(caption: 'Verifying corpora sha256 and loading real data'),
        error: (Object e, StackTrace _) =>
            ErrorState(error: e, onRetry: () => ref.invalidate(corporaProvider)),
        data: (CorporaRepository repo) {
          final HadithCollection collection =
              _collection == 'Bukhari' ? repo.bukhari : repo.muslim;
          final List<Map<String, dynamic>> searchResults =
              _query.trim().isEmpty ? <Map<String, dynamic>>[] : repo.searchHadith(_query, _collection, 40);
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: SegmentedButton<String>(
                  segments: const <ButtonSegment<String>>[
                    ButtonSegment<String>(value: 'Bukhari', label: Text('Bukhari'), icon: Icon(Icons.menu_book)),
                    ButtonSegment<String>(value: 'Muslim', label: Text('Muslim'), icon: Icon(Icons.menu_book_outlined)),
                  ],
                  selected: <String>{_collection},
                  onSelectionChanged: (Set<String> s) => setState(() => _collection = s.first),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: TextField(
                  decoration: InputDecoration(
                    hintText: 'Search $_collection (real bundled corpus)',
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
              if (_query.trim().isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(
                    '${collection.hadiths.length} hadiths, ${collection.sections.length} sections, sha256-verified',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Expanded(
                child: _query.trim().isEmpty
                    ? _HadithList(collection: collection)
                    : _HadithSearchResults(results: searchResults),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HadithList extends StatelessWidget {
  const _HadithList({required this.collection});

  final HadithCollection collection;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: collection.hadiths.length,
      itemBuilder: (BuildContext context, int index) {
        final HadithRecord h = collection.hadiths[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Chip(
                      label: Text(h.referenceLabel),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (h.sectionTitle.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          h.sectionTitle,
                          style: Theme.of(context).textTheme.labelSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    const Spacer(),
                    _BookmarkButton(record: h),
                  ],
                ),
                const SizedBox(height: 8),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    h.text,
                    style: const TextStyle(fontSize: 16, height: 2.0),
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BookmarkButton extends ConsumerWidget {
  const _BookmarkButton({required this.record});

  final HadithRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.bookmark_border, size: 18),
      tooltip: 'Bookmark hadith',
      onPressed: () async {
        await addBookmark(
          kind: 'hadith',
          ref: 'hadith:${record.collection}:${record.hadithNumber}',
          label: record.referenceLabel,
          detail: record.text.length > 80 ? record.text.substring(0, 80) : record.text,
        );
        ref.invalidate(bookmarksProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Bookmarked ${record.referenceLabel}')),
          );
        }
      },
    );
  }
}

class _HadithSearchResults extends StatelessWidget {
  const _HadithSearchResults({required this.results});

  final List<Map<String, dynamic>> results;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) {
      return const EmptyState(message: 'No hadiths match this query in the bundled corpus.');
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
                      label: Text('${r['collection']} ${r['hadithnumber']}'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (r['exact'] == true)
                      const Chip(label: Text('prefix match'), visualDensity: VisualDensity.compact),
                  ],
                ),
                if ((r['section'] as String? ?? '').isNotEmpty)
                  Text(r['section'] as String, style: Theme.of(context).textTheme.labelSmall),
                const SizedBox(height: 8),
                Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    r['text'].toString(),
                    style: const TextStyle(fontSize: 15, height: 1.9),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
