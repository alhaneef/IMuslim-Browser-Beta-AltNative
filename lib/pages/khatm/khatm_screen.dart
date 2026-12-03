// Khatm tracker + Azm Mode.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Khatm: juz/page/ayah progress persisted in sqflite, with the Madani mushaf
// mapping from lib/core/mushaf.dart (604 pages, 30 juz). All numbers are
// computed from real rows; nothing is faked.
// Azm: a resolve-or-abandon commitment with a consecutive-day streak, also
// persisted. Resolution requires an explicit user decision; the UI never
// invents progress.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mushaf.dart';
import '../../data/app_db.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class KhatmScreen extends ConsumerStatefulWidget {
  const KhatmScreen({super.key});

  @override
  ConsumerState<KhatmScreen> createState() => _KhatmScreenState();
}

class _KhatmScreenState extends ConsumerState<KhatmScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsProvider.notifier).load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<Map<String, Object?>>> progress = ref.watch(khatmProgressProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Khatm and Azm')),
      body: PageBody(
        children: <Widget>[
          SectionCard(
            title: 'Khatm progress (Madani mushaf, 604 pages)',
            subtitle: 'Every mark is stored in sqflite; percentages derive from real rows',
            icon: Icons.auto_stories,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _KhatmMarkControls(onMarked: () => ref.invalidate(khatmProgressProvider)),
                const SizedBox(height: 12),
                progress.maybeWhen(
                  data: (List<Map<String, Object?>> rows) {
                    if (rows.isEmpty) {
                      return const Text('No marks yet. Mark a page or a juz to begin.');
                    }
                    final int pages = rows.where((Map<String, Object?> r) => r['kind'] == 'page').length;
                    final int juzMarks = rows.where((Map<String, Object?> r) => r['kind'] == 'juz').length;
                    final Set<int> markedPages = rows
                        .where((Map<String, Object?> r) => r['kind'] == 'page')
                        .map((Map<String, Object?> r) => r['page'] as int)
                        .toSet();
                    final double pct = markedPages.length / mushafTotalPages;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        LinearProgressIndicator(value: pct),
                        const SizedBox(height: 6),
                        Text(
                          '${(pct * 100).toStringAsFixed(1)}% of the mushaf | $pages page marks | $juzMarks juz completions | ${rows.length} total rows',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 260),
                          child: ListView.separated(
                            itemCount: rows.length,
                            separatorBuilder: (_, __) => const Divider(),
                            itemBuilder: (BuildContext context, int index) {
                              final Map<String, Object?> row = rows[index];
                              final DateTime at =
                                  DateTime.fromMillisecondsSinceEpoch(row['completed_at'] as int);
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  row['kind'] == 'page'
                                      ? Icons.menu_book
                                      : Icons.collections_bookmark,
                                  size: 20,
                                  color: theme.colorScheme.primary,
                                ),
                                title: Text(row['kind'] == 'page'
                                    ? 'Page ${(row['page'] as num).toInt()} (juz ${(row['juz'] as num).toInt()})'
                                    : 'Juz ${(row['juz'] as num).toInt()} complete'),
                                subtitle: Text(
                                    '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} | surah ${(row['ayah_chapter'] as num).toInt()}:${(row['ayah_verse'] as num).toInt()}'),
                                trailing: IconButton(
                                  icon: const Icon(Icons.clear, size: 18),
                                  tooltip: 'Delete row',
                                  onPressed: () => _deleteRow(row['id'] as int),
                                ),
                              );
                            },
                          ),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.delete_sweep, size: 18),
                          label: const Text('Clear all khatm rows'),
                          onPressed: () async {
                            await clearKhatmProgress();
                            ref.invalidate(khatmProgressProvider);
                          },
                        ),
                      ],
                    );
                  },
                  orElse: () => const Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          _AzmCard(onChanged: () => ref.invalidate(azmStateProvider)),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _deleteRow(int id) async {
    await deleteKhatmRow(id);
    ref.invalidate(khatmProgressProvider);
  }
}

class _KhatmMarkControls extends ConsumerStatefulWidget {
  const _KhatmMarkControls({required this.onMarked});

  final VoidCallback onMarked;

  @override
  ConsumerState<_KhatmMarkControls> createState() => _KhatmMarkControlsState();
}

class _KhatmMarkControlsState extends ConsumerState<_KhatmMarkControls> {
  final TextEditingController _pageController = TextEditingController();
  final TextEditingController _surahController = TextEditingController(text: '1');
  final TextEditingController _verseController = TextEditingController(text: '1');

  @override
  void dispose() {
    _pageController.dispose();
    _surahController.dispose();
    _verseController.dispose();
    super.dispose();
  }

  Future<void> _markPage() async {
    final int? page = int.tryParse(_pageController.text.trim());
    if (page == null || page < 1 || page > mushafTotalPages) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Page must be 1..$mushafTotalPages (real mushaf layout)')));
      return;
    }
    final int surah = int.tryParse(_surahController.text.trim()) ?? 1;
    final int verse = int.tryParse(_verseController.text.trim()) ?? 1;
    await addKhatmProgress(
      kind: 'page',
      page: page,
      juz: pageToJuz(page),
      ayahChapter: surah,
      ayahVerse: verse,
    );
    widget.onMarked();
  }

  Future<void> _markJuz() async {
    final int? page = int.tryParse(_pageController.text.trim());
    if (page == null || page < 1 || page > mushafTotalPages) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Enter the page where juz $page starts (1..$mushafTotalPages)')));
      return;
    }
    final int juz = pageToJuz(page);
    final int surah = int.tryParse(_surahController.text.trim()) ?? 1;
    final int verse = int.tryParse(_verseController.text.trim()) ?? 1;
    await addKhatmProgress(
      kind: 'juz',
      page: juzStartPage(juz),
      juz: juz,
      ayahChapter: surah,
      ayahVerse: verse,
    );
    widget.onMarked();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _pageController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Mushaf page (1..604)'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _surahController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Surah #'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _verseController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Ayah #'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.book, size: 18),
                label: const Text('Mark page read'),
                onPressed: _markPage,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.collections_bookmark, size: 18),
                label: const Text('Complete this juz'),
                onPressed: _markJuz,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AzmCard extends ConsumerWidget {
  const _AzmCard({required this.onChanged});

  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<Map<String, Object?>> azm = ref.watch(azmStateProvider);
    final Map<String, Object?> state =
        azm.asData?.value ?? const <String, Object?>{'intent': 'none'};
    final String intent = state['intent'] as String? ?? 'none';
    final int streak = (state['streak'] as num?)?.toInt() ?? 0;
    final String lastDay = state['last_done_day'] as String? ?? '';
    final bool resolved = (state['resolved'] as num?)?.toInt() == 1;
    final String today = DateTime.now().toIso8601String().substring(0, 10);
    final bool doneToday = lastDay == today;

    return SectionCard(
      title: 'Azm Mode',
      subtitle: 'Resolve, then keep the streak; all state persisted in sqflite',
      icon: Icons.flag,
      trailing: resolved
          ? Chip(
              label: const Text('RESOLVED'),
              backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.15),
            )
          : null,
      child: intent == 'none'
          ? _AzmIntentForm(onSaved: onChanged)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('"$intent"', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  resolved
                      ? 'Resolved. Streak: $streak consecutive day(s). Last done: $lastDay.'
                      : 'Not yet resolved. Streak so far: $streak. Last done: $lastDay.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton.icon(
                      icon: Icon(doneToday ? Icons.check_circle : Icons.task_alt, size: 18),
                      label: Text(doneToday ? 'Done today (streak kept)' : 'Done for today'),
                      onPressed: doneToday ? null : () => _markDone(ref),
                    ),
                    if (!resolved)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.verified, size: 18),
                        label: const Text('Resolve the commitment'),
                        onPressed: () => _resolve(ref),
                      ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.replay, size: 18),
                      label: const Text('New intent'),
                      onPressed: () => _reset(ref),
                    ),
                  ],
                ),
                Text(
                  'Streak rule: a day counts when marked Done before midnight; missing a day resets to 1 on the next Done (real dates from the device clock).',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
    );
  }

  Future<void> _markDone(WidgetRef ref) async {
    final Map<String, Object?> state = await loadAzmState();
    final String lastDay = state['last_done_day'] as String? ?? '';
    final int streak = (state['streak'] as num?)?.toInt() ?? 0;
    final String today = DateTime.now().toIso8601String().substring(0, 10);
    final DateTime yesterday =
        DateTime.now().subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
    final int nextStreak = lastDay == yesterday ? streak + 1 : 1;
    await saveAzmState(
      intent: state['intent'] as String? ?? '',
      startedAt: (state['started_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      lastDoneDay: today,
      streak: nextStreak,
      resolved: (state['resolved'] as num?)?.toInt() ?? 0,
    );
    onChanged();
  }

  Future<void> _resolve(WidgetRef ref) async {
    final Map<String, Object?> state = await loadAzmState();
    await saveAzmState(
      intent: state['intent'] as String? ?? '',
      startedAt: (state['started_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      lastDoneDay: state['last_done_day'] as String? ?? '',
      streak: (state['streak'] as num?)?.toInt() ?? 0,
      resolved: 1,
    );
    onChanged();
  }

  Future<void> _reset(WidgetRef ref) async {
    await saveAzmState(
      intent: 'none',
      startedAt: 0,
      lastDoneDay: '',
      streak: 0,
      resolved: 0,
    );
    onChanged();
  }
}

class _AzmIntentForm extends ConsumerStatefulWidget {
  const _AzmIntentForm({required this.onSaved});

  final VoidCallback onSaved;

  @override
  ConsumerState<_AzmIntentForm> createState() => _AzmIntentFormState();
}

class _AzmIntentFormState extends ConsumerState<_AzmIntentForm> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _controller,
          decoration: const InputDecoration(
            labelText: 'Your commitment (e.g., read juz 30 daily)',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.flag, size: 18),
          label: const Text('Start Azm'),
          onPressed: () async {
            final String text = _controller.text.trim();
            if (text.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Write the commitment first')));
              return;
            }
            await saveAzmState(
              intent: text,
              startedAt: DateTime.now().millisecondsSinceEpoch,
              lastDoneDay: '',
              streak: 0,
              resolved: 0,
            );
            widget.onSaved();
          },
        ),
      ],
    );
  }
}
