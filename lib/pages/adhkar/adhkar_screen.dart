// Adhkar: authentic morning/evening sets from the bundled asset with real
// Arabic (from the bundled Uthmani corpus) where the corpusRef resolves,
// translation/transliteration with citations otherwise, and sqflite-persisted
// day counters.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/adhkar_loader.dart';
import '../../data/app_db.dart';
import '../../data/corpora_repository.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class AdhkarScreen extends ConsumerStatefulWidget {
  const AdhkarScreen({super.key});

  @override
  ConsumerState<AdhkarScreen> createState() => _AdhkarScreenState();
}

class _AdhkarScreenState extends ConsumerState<AdhkarScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _controller =
      TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Adhkar'),
        bottom: TabBar(
          controller: _controller,
          tabs: const <Widget>[
            Tab(text: 'Morning'),
            Tab(text: 'Evening'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _controller,
        children: const <Widget>[
          _AdhkarSetView(setProvider: morningAdhkarProvider),
          _AdhkarSetView(setProvider: eveningAdhkarProvider),
        ],
      ),
    );
  }
}

class _AdhkarSetView extends ConsumerWidget {
  const _AdhkarSetView({required this.setProvider});

  final FutureProvider<AdhkarSet> setProvider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<AdhkarSet> setAsync = ref.watch(setProvider);
    final AsyncValue<CorporaRepository> corpora = ref.watch(corporaProvider);
    return setAsync.when(
      loading: () => const LoadingView(caption: 'Loading the bundled authentic set'),
      error: (Object e, StackTrace _) =>
          ErrorState(error: e, onRetry: () => ref.invalidate(setProvider)),
      data: (AdhkarSet set) => corpora.when(
        loading: () => const LoadingView(caption: 'Verifying corpora for Arabic text'),
        error: (Object e, StackTrace _) =>
            ErrorState(error: e, onRetry: () => ref.invalidate(corporaProvider)),
        data: (CorporaRepository repo) => _SetBody(set: set, repo: repo),
      ),
    );
  }
}

class _SetBody extends ConsumerWidget {
  const _SetBody({required this.set, required this.repo});

  final AdhkarSet set;
  final CorporaRepository repo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Map<String, int>> counters = ref.watch(adhkarCountersProvider(set.setId));
    return PageBody(
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(set.title, style: Theme.of(context).textTheme.titleMedium),
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: Text(set.titleAr, style: const TextStyle(fontSize: 18)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  set.sourceNote,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                counters.maybeWhen(
                  data: (Map<String, int> map) {
                    final int total = set.items.fold<int>(0, (int acc, AdhkarItem i) => acc + i.count);
                    final int done = set.items.fold<int>(
                        0, (int acc, AdhkarItem i) => acc + (map[i.id] ?? 0).clamp(0, i.count));
                    return LinearProgressIndicator(value: total == 0 ? 0 : done / total);
                  },
                  orElse: () => const SizedBox(height: 4),
                ),
              ],
            ),
          ),
        ),
        ...set.items.map((AdhkarItem item) => _AdhkarCard(set: set, item: item, repo: repo)),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _AdhkarCard extends ConsumerWidget {
  const _AdhkarCard({required this.set, required this.item, required this.repo});

  final AdhkarSet set;
  final AdhkarItem item;
  final CorporaRepository repo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<Map<String, int>> counters = ref.watch(adhkarCountersProvider(set.setId));
    final int count = counters.asData?.value[item.id] ?? 0;
    final String? arabic = AdhkarLoader().resolveCorpusArabic(repo, item.corpusRef);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  item.source,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                Text(
                  'x${item.count}',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            if (arabic != null) ...<Widget>[
              const SizedBox(height: 10),
              Directionality(
                textDirection: TextDirection.rtl,
                child: Text(
                  arabic,
                  style: const TextStyle(fontSize: 19, height: 2.0),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              item.transliteration,
              style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 13.5),
            ),
            const SizedBox(height: 6),
            Text(item.translation, style: const TextStyle(fontSize: 14.5, height: 1.5)),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.repeat),
                    label: Text(count == 0
                        ? 'Count (0/${item.count})'
                        : (count >= item.count ? 'Completed' : 'Count ($count/${item.count})')),
                    onPressed: () => _bump(ref, context),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Reset today',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: () async {
                    await incrementAdhkarCounter(set.setId, item.id, -count);
                    ref.invalidate(adhkarCountersProvider(set.setId));
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _bump(WidgetRef ref, BuildContext context) async {
    await incrementAdhkarCounter(set.setId, item.id, 1);
    ref.invalidate(adhkarCountersProvider(set.setId));
    final AsyncValue<Map<String, int>> counters = ref.read(adhkarCountersProvider(set.setId));
    final int count = counters.asData?.value[item.id] ?? 1;
    if (count == item.count && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Completed: ${item.id.replaceFirst('${set.setId}-', '')}'),
      ));
    }
  }
}
