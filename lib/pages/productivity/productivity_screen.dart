// Productivity: Todo and Notes, persisted in sqflite. Real user data only.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class ProductivityScreen extends ConsumerStatefulWidget {
  const ProductivityScreen({super.key});

  @override
  ConsumerState<ProductivityScreen> createState() => _ProductivityScreenState();
}

class _ProductivityScreenState extends ConsumerState<ProductivityScreen>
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
        title: const Text('Productivity'),
        bottom: TabBar(
          controller: _controller,
          tabs: const <Widget>[Tab(text: 'Todos'), Tab(text: 'Notes')],
        ),
      ),
      body: TabBarView(
        controller: _controller,
        children: const <Widget>[_TodosTab(), _NotesTab()],
      ),
    );
  }
}

class _TodosTab extends ConsumerStatefulWidget {
  const _TodosTab();

  @override
  ConsumerState<_TodosTab> createState() => _TodosTabState();
}

class _TodosTabState extends ConsumerState<_TodosTab> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _note = TextEditingController();
  int _priority = 1;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<Map<String, Object?>>> todos = ref.watch(todosProvider);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                controller: _title,
                decoration: const InputDecoration(hintText: 'New todo title'),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _note,
                      decoration: const InputDecoration(hintText: 'Note (optional)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SegmentedButton<int>(
                    segments: const <ButtonSegment<int>>[
                      ButtonSegment<int>(value: 0, label: Text('Low')),
                      ButtonSegment<int>(value: 1, label: Text('Med')),
                      ButtonSegment<int>(value: 2, label: Text('High')),
                    ],
                    selected: <int>{_priority},
                    onSelectionChanged: (Set<int> s) => setState(() => _priority = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add_task, size: 18),
                label: const Text('Add todo'),
                onPressed: _add,
              ),
            ],
          ),
        ),
        Expanded(
          child: todos.when(
            loading: () => const LoadingView(caption: 'Reading sqflite rows'),
            error: (Object e, StackTrace _) =>
                ErrorState(error: e, onRetry: () => ref.invalidate(todosProvider)),
            data: (List<Map<String, Object?>> rows) {
              if (rows.isEmpty) {
                return const EmptyState(message: 'No todos yet.');
              }
              return ListView.builder(
                itemCount: rows.length,
                itemBuilder: (BuildContext context, int index) {
                  final Map<String, Object?> row = rows[index];
                  final bool done = (row['done'] as num).toInt() == 1;
                  final int priority = (row['priority'] as num).toInt();
                  final DateTime created =
                      DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int);
                  return Card(
                    child: ListTile(
                      leading: Checkbox(
                        value: done,
                        onChanged: (bool? v) async {
                          await setTodoDone(row['id'] as int, v == true);
                          ref.invalidate(todosProvider);
                        },
                      ),
                      title: Text(
                        row['title'] as String,
                        style: done
                            ? TextStyle(decoration: TextDecoration.lineThrough,
                                color: theme.colorScheme.onSurfaceVariant)
                            : null,
                      ),
                      subtitle: Text(
                        'priority ${priority == 2 ? 'high' : priority == 0 ? 'low' : 'medium'} | created ${created.year}-${created.month.toString().padLeft(2, '0')}-${created.day.toString().padLeft(2, '0')}'
                        '${(row['note'] as String).isNotEmpty ? ' | ${row['note']}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        tooltip: 'Delete',
                        onPressed: () async {
                          await deleteTodo(row['id'] as int);
                          ref.invalidate(todosProvider);
                        },
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _add() async {
    final String text = _title.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Write a title first')));
      return;
    }
    await insertTodo(title: text, note: _note.text.trim(), priority: _priority);
    _title.clear();
    _note.clear();
    ref.invalidate(todosProvider);
  }
}

class _NotesTab extends ConsumerStatefulWidget {
  const _NotesTab();

  @override
  ConsumerState<_NotesTab> createState() => _NotesTabState();
}

class _NotesTabState extends ConsumerState<_NotesTab> {
  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Map<String, Object?>>> notes = ref.watch(notesProvider);
    return notes.when(
      loading: () => const LoadingView(caption: 'Reading sqflite rows'),
      error: (Object e, StackTrace _) =>
          ErrorState(error: e, onRetry: () => ref.invalidate(notesProvider)),
      data: (List<Map<String, Object?>> rows) => Stack(
        children: <Widget>[
          if (rows.isEmpty)
            const EmptyState(message: 'No notes yet.')
          else
            ListView.builder(
              itemCount: rows.length,
              itemBuilder: (BuildContext context, int index) {
                final Map<String, Object?> row = rows[index];
                final DateTime updated =
                    DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int);
                return Card(
                  child: ListTile(
                    title: Text(row['title'] as String,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      (row['body'] as String).length > 120
                          ? '${(row['body'] as String).substring(0, 120)}...'
                          : row['body'] as String,
                    ),
                    isThreeLine: false,
                    onTap: () => _edit(row),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 20),
                          tooltip: 'Delete',
                          onPressed: () async {
                            await deleteNote(row['id'] as int);
                            ref.invalidate(notesProvider);
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          Positioned(
            right: 16,
            bottom: 16,
            child: FilledButton.icon(
              icon: const Icon(Icons.note_add),
              label: const Text('New note'),
              onPressed: () => _edit(null),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(Map<String, Object?>? row) async {
    final TextEditingController title =
        TextEditingController(text: row?['title'] as String? ?? '');
    final TextEditingController body =
        TextEditingController(text: row?['body'] as String? ?? '');
    final bool saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              controller: title,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: body,
              maxLines: 8,
              minLines: 3,
              decoration: const InputDecoration(labelText: 'Body'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.of(sheetContext).pop(true),
              child: Text(row == null ? 'Save note' : 'Update note'),
            ),
          ],
        ),
      ),
    );
    final String newTitle = title.text.trim();
    final String newBody = body.text.trim();
    title.dispose();
    body.dispose();
    if (saved == true) {
      if (row == null) {
        await insertNote(title: newTitle, body: newBody);
      } else {
        await updateNote(row['id'] as int, title: newTitle, body: newBody);
      }
      ref.invalidate(notesProvider);
    }
  }
}
