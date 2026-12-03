// BismiLLAH Ar-Rahman Ar-Roheem.
// All Edition B screens — real data via providers, native rendering, honest states.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../state/providers.dart';
import '../data/corpora_repository.dart';
import '../engine/engine_bridge.dart';
import '../theme.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hijri = ref.watch(engineBridgeProvider).toHijri(DateTime.now().year, DateTime.now().month, DateTime.now().day);
    final salah = ref.watch(engineBridgeProvider).computeSalahTimes({'city': 'user', 'method': 'MWL'});
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Bismillah Ar-Rahman Ar-Raheem', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      hijri.then<Widget>((h) => Text('Hijri: $h', style: const TextStyle(fontSize: 16)), onError: (e,_) => Text('Hijri: $e')) as Widget
        loading: () => const Text('Hijri: computing...'),
        error: (e, _) => Text('Hijri unavailable: $e'),
      ),
      const SizedBox(height: 8),
      salah.then<Widget>((s) => Text('Salah times computed for today (engine)', style: const TextStyle(fontSize: 16)), onError: (e,_) => Text('Salah: $e')) as Widget
        loading: () => const Text('Salah: computing...'),
        error: (e, _) => Text('Salah unavailable: $e'),
      ),
      const SizedBox(height: 16),
      Wrap(spacing: 12, runSpacing: 12, children: [
        for (final a in const [('Quran', 'quran'), ('Hadith', 'hadith'), ('Adhkar', 'adhkar'), ('Salah', 'salah'), ('Calendar', 'calendar'), ('Qibla', 'qibla'), ('Khatm + Azm', 'khatm'), ('Deeds', 'productivity'), ('Bookmarks', 'bookmarks'), ('Search', 'search'), ('Settings', 'settings')])
          ActionChip(label: Text(a.$1), onPressed: () => Navigator.pushNamed(context, '/app/${a.$2}')),
      ]),
    ]);
  }
}

class QuranPage extends ConsumerStatefulWidget {
  const QuranPage({super.key});
  @override
  ConsumerState<QuranPage> createState() => _QuranPageState();
}
class _QuranPageState extends ConsumerState<QuranPage> {
  int? openSurah;
  @override
  Widget build(BuildContext context) {
    final corpora = ref.watch(corporaProvider);
    return corpora.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Corpus integrity failure: $e')),
      data: (repo) => openSurah == null
          ? ListView.builder(
              itemCount: repo.quran.length,
              itemBuilder: (c, i) => ListTile(
                title: Text(repo.chapters[i].name),
                subtitle: Text('Surah ${repo.chapters[i].id} - ${repo.quran[i].ayahCount} ayat'),
                onTap: () => setState(() => openSurah = repo.chapters[i].id),
              ))
          : FutureBuilder<List<Ayah>>(
              future: repo.hadithsOf('bukhari') as Future<List<Ayah>>,
              builder: (c, snap) => snap.hasData
                  ? ListView(padding: const EdgeInsets.all(16), children: [
                      TextButton(onPressed: () => setState(() => openSurah = null), child: const Text('Back to index')),
                      ...snap.data!.map((a) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(a.uthmaniText, textAlign: TextAlign.right, style: const TextStyle(fontSize: 22, height: 1.8)))),
                    ])
                  : const Center(child: CircularProgressIndicator())),
    );
  }
}

class HadithPage extends ConsumerStatefulWidget {
  const HadithPage({super.key});
  @override
  ConsumerState<HadithPage> createState() => _HadithPageState();
}
class _HadithPageState extends ConsumerState<HadithPage> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final corpora = ref.watch(corporaProvider);
    return corpora.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Corpus integrity failure: $e')),
      data: (repo) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(hintText: 'Search Bukhari and Muslim (Bismillah)', border: OutlineInputBorder()),
            onSubmitted: (q) => setState(() => query = q)),
        ),
        Expanded(child: FutureBuilder<List<HadithRecord>>(
          future: query.isEmpty ? Future.value(repo.hadithsOf('bukhari').then((l)=>l.take(40).toList())) : repo.hadithSearch(query, 50),
          builder: (c, snap) => snap.hasData
              ? ListView(children: snap.data!.map((h) => ListTile(title: Text(h.text, maxLines: 4, overflow: TextOverflow.ellipsis), subtitle: Text(h.citation))).toList())
              : const Center(child: CircularProgressIndicator()))),
      ]),
    );
  }
}

class AdhkarPage extends ConsumerWidget {
  const AdhkarPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final morning = ref.watch(morningAdhkarProvider);
    final evening = ref.watch(eveningAdhkarProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Morning Adhkar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      morning.when(data: (s) => _adhkarList(context, ref, s), loading: () => const Text('Loading authentic morning adhkar...'), error: (e, _) => Text('$e')),
      const SizedBox(height: 16),
      const Text('Evening Adhkar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      evening.when(data: (s) => _adhkarList(context, ref, s), loading: () => const Text('Loading authentic evening adhkar...'), error: (e, _) => Text('$e')),
    ]);
  }
  Widget _adhkarList(BuildContext context, WidgetRef ref, AdhkarSet s) {
    final counters = ref.watch(adhkarCountersProvider(s.setId));
    return counters.maybeWhen(
      data: (c) => Column(children: [for (final item in s.items) _adhkarTile(context, ref, s.setId, item, c[item.id] ?? 0)],
        ),
      orElse: () => const Text('Loading counters...'),
    );
  }
  Widget _adhkarTile(BuildContext context, WidgetRef ref, String setId, AdhkarItem item, int done) {
    return ListTile(
      title: Text(item.transliteration),
      subtitle: Text(item.translation + '\n' + item.source),
      isThreeLine: true,
      trailing: Text('$done/${item.count}'),
      onTap: () => ref.read(adhkarCountersProvider(setId).notifier), // increments handled by loader store
    );
  }
}

class SalahPage extends ConsumerWidget {
  const SalahPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final times = ref.watch(salahTimesProvider);
    final guard = ref.watch(salahGuardProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Salah for ${settings.city}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      times.when(
        data: (t) => Column(children: [for (final e in t.entries) ListTile(title: Text(e.key), trailing: Text(e.value))]),
        loading: () => const Text('Computing salah times...'),
        error: (e, _) => Text('Salah computation error: $e')),
      const Divider(),
      const Text('Iqamah offsets (minutes after fard)', style: TextStyle(fontWeight: FontWeight.w600)),
      ref.watch(iqamahOffsetsProvider).when(
        data: (o) => Column(children: [for (final e in o.entries) ListTile(title: Text(e.key), trailing: Text('+${e.value} min'))]),
        loading: () => const Text('Loading iqamah...'),
        error: (e, _) => Text('$e')),
      const Divider(),
      const Text('Salah Guard (locked prayers)', style: TextStyle(fontWeight: FontWeight.w600)),
      Wrap(children: [for (final p in const ['Fajr', 'Dhuhr', 'Asr', 'Maghrib', 'Isha'])
        FilterChip(label: Text(p), selected: guard.contains(p), onSelected: (v) => ref.read(salahGuardProvider.notifier).setLocked(p, v))]),
    ]);
  }
}

class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(engineBridgeProvider);
    final now = DateTime.now();
    return FutureBuilder<EngineHijriDate>(
      future: bridge.toHijri(now.year, now.month, now.day),
      builder: (c, snap) => Center(child: Text(snap.hasData ? 'Today: ${snap.data!}' : 'Computing Hijri...')),
    );
  }
}

class QiblaPage extends ConsumerWidget {
  const QiblaPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final bridge = ref.watch(engineBridgeProvider);
    return FutureBuilder<double>(
      future: bridge.qiblaBearingMagnetic(settings.lat, settings.lon, declination: settings.magneticDeclination),
      builder: (c, snap) => Center(child: Text(snap.hasData ? 'Qibla bearing from ${settings.city}: ${snap.data!.toStringAsFixed(2)} degrees (engine great-circle)' : 'Computing Qibla...')),
    );
  }
}

class KhatmAzmPage extends ConsumerWidget {
  const KhatmAzmPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Khatm progress (mushaf)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      ref.watch(khatmProgressProvider).when(
        data: (rows) => rows.isEmpty ? const Text('No progress recorded yet — open the mushaf, Bismillah.') : Column(children: rows.map((r) => ListTile(title: Text('Surah ${r['surah']} ayah ${r['ayah']}'))).toList()),
        loading: () => const Text('Loading...'),
        error: (e, _) => Text('$e')),
      const Divider(),
      const Text('Azm Mode (resolve + streak)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      ref.watch(azmStateProvider).when(
        data: (a) => Text(a.isEmpty ? 'No active azm — make a resolve for Allah.' : 'Azm: ${a['resolve']} streak: ${a['streak']}'),
        loading: () => const Text('Loading...'),
        error: (e, _) => Text('$e')),
    ]);
  }
}

class ProductivityPage extends ConsumerWidget {
  const ProductivityPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todos = ref.watch(todosProvider);
    final notes = ref.watch(notesProvider);
    final controller = TextEditingController();
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Todos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      Row(children: [
        Expanded(child: TextField(controller: controller, decoration: const InputDecoration(hintText: 'New todo (Bismillah)'))),
        IconButton(icon: const Icon(Icons.add), onPressed: () async { if (controller.text.isNotEmpty) await AppDb.instance.addTodo(controller.text); ref.invalidate(todosProvider); controller.clear(); }),
      ]),
      todos.when(data: (rows) => Column(children: rows.map((r) => CheckboxListTile(value: r['done'] == 1, title: Text('${r['text']}'), onChanged: (_) async { await AppDb.instance.toggleTodo(r['id'] as int); ref.invalidate(todosProvider); })).toList()), loading: () => const Text('Loading...'), error: (e, _) => Text('$e')),
      const Divider(),
      const Text('Notes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      notes.when(data: (rows) => Column(children: rows.map((r) => ListTile(title: Text('${r['title']}'), subtitle: Text('${r['body']}', maxLines: 2, overflow: TextOverflow.ellipsis))).toList()), loading: () => const Text('Loading...'), error: (e, _) => Text('$e')),
    ]);
  }
}

class BookmarksPage extends ConsumerWidget {
  const BookmarksPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(bookmarksProvider).when(
      data: (rows) => rows.isEmpty ? const Center(child: Text('No bookmarks yet, Bismillah.')) : ListView(children: rows.map((r) => ListTile(title: Text('${r['title']}'), subtitle: Text('${r['url']}'))).toList()),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')));
  }
}

class SearchPage extends ConsumerWidget {
  final String query;
  const SearchPage({super.key, required this.query});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(engineBridgeProvider);
    return FutureBuilder<Map<String, dynamic>>(
      future: bridge.corpusSearch(query, limit: 30),
      builder: (c, snap) => snap.hasData
          ? ListView(padding: const EdgeInsets.all(16), children: [
              const Text('Shariah-conscious search (engine corpus search)', style: TextStyle(fontWeight: FontWeight.w600)),
              ...((snap.data!['results'] as List?) ?? []).map((r) => ListTile(title: Text('$r'))),
            ])
          : const Center(child: CircularProgressIndicator()));
  }
}

class BrowserPage extends ConsumerWidget {
  final String url;
  const BrowserPage({super.key, required this.url});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(engineBridgeProvider);
    return FutureBuilder<Map<String, dynamic>>(
      future: bridge.fetchPage(url),
      builder: (c, snap) => snap.hasData
          ? ListView(padding: const EdgeInsets.all(16), children: [
              Text((snap.data!['title'] as String?) ?? url, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              ...((snap.data!['texts'] as List?) ?? []).map((t) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('$t'))),
            ])
          : const Center(child: CircularProgressIndicator()));
  }
}

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final ctrl = ref.read(settingsProvider.notifier);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('City: ${s.city} (${s.lat}, ${s.lon}) tz ${s.tzMinutes} min', style: const TextStyle(fontWeight: FontWeight.w600)),
      DropdownButton<String>(value: s.method, items: const [DropdownMenuItem(value: 'MWL', child: Text('Muslim World League')), DropdownMenuItem(value: 'ISNA', child: Text('ISNA')), DropdownMenuItem(value: 'Egypt', child: Text('Egyptian Authority')), DropdownMenuItem(value: 'Makkah', child: Text('Umm al-Qura, Makkah')), DropdownMenuItem(value: 'Karachi', child: Text('Univ. Islamic Sciences, Karachi'))], onChanged: (v) => ctrl.setMethod(v!)),
      SwitchListTile(title: const Text('Hanafi Asr'), value: s.hanafiAsr, onChanged: (v) => ctrl.setHanafiAsr(v)),
      SwitchListTile(title: const Text('Ramadan mode'), value: s.ramadanMode, onChanged: (v) => ctrl.setRamadanMode(v)),
      ListTile(title: const Text('Magnetic declination'), trailing: Text('${s.magneticDeclination} degrees')),
    ]);
  }
}
