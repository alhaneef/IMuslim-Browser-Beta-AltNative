// Bookmarks and history (sqflite), covering Qur'an, Hadith and pages.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key});

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmarks and History'),
        bottom: TabBar(
          controller: _controller,
          tabs: const <Widget>[Tab(text: 'Bookmarks'), Tab(text: 'History')],
        ),
      ),
      body: TabBarView(
        controller: _controller,
        children: const <Widget>[_BookmarksTab(), _HistoryTab()],
      ),
    );
  }
}

IconData _kindIcon(String kind) {
  switch (kind) {
    case 'quran':
      return Icons.menu_book;
    case 'hadith':
      return Icons.collections_bookmark;
    default:
      return Icons.public;
  }
}

class _BookmarksTab extends ConsumerWidget {
  const _BookmarksTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Map<String, Object?>>> bookmarks = ref.watch(bookmarksProvider);
    return bookmarks.when(
      loading: () => const LoadingView(caption: 'Reading sqflite rows'),
      error: (Object e, StackTrace _) =>
          ErrorState(error: e, onRetry: () => ref.invalidate(bookmarksProvider)),
      data: (List<Map<String, Object?>> rows) {
        if (rows.isEmpty) {
          return const EmptyState(
              message: 'No bookmarks yet. Long-press an ayah or use the bookmark buttons.');
        }
        return ListView.builder(
          itemCount: rows.length,
          itemBuilder: (BuildContext context, int index) {
            final Map<String, Object?> row = rows[index];
            final DateTime at = DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int);
            return Card(
              child: ListTile(
                leading: Icon(_kindIcon(row['kind'] as String)),
                title: Text(row['label'] as String,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: (row['detail'] as String).isEmpty
                    ? Text('${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} | ref: ${row['ref']}')
                    : Text('${row['detail']} | ref: ${row['ref']}',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  tooltip: 'Delete bookmark',
                  onPressed: () async {
                    await deleteBookmark(row['id'] as int);
                    ref.invalidate(bookmarksProvider);
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _HistoryTab extends ConsumerWidget {
  const _HistoryTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Map<String, Object?>>> history = ref.watch(historyProvider);
    return history.when(
      loading: () => const LoadingView(caption: 'Reading sqflite rows'),
      error: (Object e, StackTrace _) =>
          ErrorState(error: e, onRetry: () => ref.invalidate(historyProvider)),
      data: (List<Map<String, Object?>> rows) {
        if (rows.isEmpty) {
          return const EmptyState(message: 'No history rows yet.');
        }
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text('${rows.length} most recent rows (cap 200)',
                      style: Theme.of(context).textTheme.bodySmall),
                  TextButton.icon(
                    icon: const Icon(Icons.clear_all, size: 18),
                    label: const Text('Clear history'),
                    onPressed: () async {
                      await clearHistory();
                      ref.invalidate(historyProvider);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (BuildContext context, int index) {
                  final Map<String, Object?> row = rows[index];
                  final DateTime at =
                      DateTime.fromMillisecondsSinceEpoch(row['visited_at'] as int);
                  return ListTile(
                    dense: true,
                    leading: Icon(_kindIcon(row['kind'] as String), size: 20),
                    title: Text(row['label'] as String,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${row['ref']} | ${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
