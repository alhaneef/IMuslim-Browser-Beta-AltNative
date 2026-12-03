// BismiLLAH Ar-Rahman Ar-Roheem.
// IMuslim Browser — Edition B (Flutter native). Browser chrome + fully
// integrated Islamic suite. Rendering is 100% native Flutter; the web
// pipeline is BirrBrowserEngine in flutter_js. No WebView. No mock data.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_js/flutter_js.dart';
import 'theme.dart';
import 'engine/engine_host.dart';
import 'apps/quran.dart';
import 'apps/hadith.dart';
import 'apps/adhkar.dart';
import 'apps/salah.dart';
import 'apps/hijri.dart';
import 'apps/qibla.dart';
import 'apps/khatm.dart';
import 'apps/productivity.dart';
import 'apps/search.dart';
import 'apps/browsing.dart';

final engineProvider = FutureProvider<EngineHost>((ref) async {
  final host = EngineHost(getJavascriptRuntime());
  await host.start();
  return host;
});

void main() {
  runApp(const ProviderScope(child: IMuslimApp()));
}

class IMuslimApp extends StatelessWidget {
  const IMuslimApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IMuslim Browser',
      theme: Sakina.light(),
      darkTheme: Sakina.dark(),
      home: const BrowserHome(),
    );
  }
}

class BrowserHome extends StatefulWidget {
  const BrowserHome({super.key});
  @override
  State<BrowserHome> createState() => _BrowserHomeState();
}

class _BrowserHomeState extends State<BrowserHome> {
  final omnibox = TextEditingController();
  int tabIndex = 0;
  final tabs = <OpenTab>[OpenTab(url: 'imuslim://dashboard')];

  void navigate(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      if (trimmed.startsWith('imuslim://')) {
        tabs[tabIndex] = OpenTab(url: trimmed);
      } else if (trimmed.contains('.') && !trimmed.contains(' ')) {
        final url = trimmed.startsWith('http') ? trimmed : 'https://$trimmed';
        tabs[tabIndex] = OpenTab(url: url);
      } else {
        tabs[tabIndex] = OpenTab(url: 'imuslim://search?q=${Uri.encodeComponent(trimmed)}');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tab = tabs[tabIndex];
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: omnibox,
          textInputAction: TextInputAction.go,
          onSubmitted: navigate,
          decoration: const InputDecoration(hintText: 'Bismillah — search or enter address', border: InputBorder.none),
        ),
        actions: [
          IconButton(onPressed: () => navigate(omnibox.text), icon: const Icon(Icons.arrow_forward), tooltip: 'Navigate'),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: Row(children: [
            for (var i = 0; i < tabs.length; i++)
              TextButton(
                onPressed: () => setState(() => tabIndex = i),
                child: Text('Tab ${i + 1}', style: TextStyle(color: i == tabIndex ? Sakina.primary : Sakina.dark)),
              ),
            IconButton(onPressed: () => setState(() { tabs.add(OpenTab(url: 'imuslim://dashboard')); tabIndex = tabs.length - 1; }), icon: const Icon(Icons.add)),
          ]),
        ),
        Expanded(
          child: tab.url == 'imuslim://dashboard'
              ? Dashboard(onNavigate: navigate)
              : tab.url.startsWith('imuslim://app/')
                  ? _appRoute(tab.url)
                  : tab.url.startsWith('imuslim://search')
                      ? SearchScreen(query: Uri.parse(tab.url).queryParameters['q'] ?? '', onNavigate: navigate)
                      : BrowseScreen(url: tab.url, onNavigate: navigate),
        ),
      ]),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: 0,
        onTap: (i) => navigate(['imuslim://app/quran', 'imuslim://app/salah', 'imuslim://app/adhkar', 'imuslim://app/khatm', 'imuslim://app/productivity'][i]),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.menu_book), label: 'Quran'),
          BottomNavigationBarItem(icon: Icon(Icons.schedule), label: 'Salah'),
          BottomNavigationBarItem(icon: Icon(Icons.self_improvement), label: 'Adhkar'),
          BottomNavigationBarItem(icon: Icon(Icons.track_changes), label: 'Khatm'),
          BottomNavigationBarItem(icon: Icon(Icons.checklist), label: 'Deeds'),
        ],
      ),
    );
  }

  Widget _appRoute(String url) {
    final name = url.split('app/').last;
    switch (name) {
      case 'quran': return const QuranScreen();
      case 'hadith': return const HadithScreen();
      case 'adhkar': return const AdhkarScreen();
      case 'salah': return const SalahScreen();
      case 'hijri': return const HijriCalendarScreen();
      case 'qibla': return const QiblaScreen();
      case 'khatm': return const KhatmScreen();
      case 'productivity': return const ProductivityScreen();
      default: return Dashboard(onNavigate: navigate);
    }
  }
}

class OpenTab { final String url; OpenTab({required this.url}); }

class Dashboard extends ConsumerWidget {
  final void Function(String) onNavigate;
  const Dashboard({super.key, required this.onNavigate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(engineProvider);
    return engine.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Bismillah: engine failed integrity — $e')),
      data: (host) => ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Bismillah Ar-Rahman Ar-Raheem', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        FutureBuilder<Map<String, dynamic>>(
          future: _hijriToday(host),
          builder: (c, snap) => Text(
            snap.hasData ? 'Hijri: ${snap.data!['hd']} ${snap.data!['hm']} ${snap.data!['hy']} AH (engine Umm al-Qura)' : 'Hijri: computing...',
            style: const TextStyle(fontSize: 16)),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final app in const [
            ('Quran', Icons.menu_book, 'imuslim://app/quran'),
            ('Hadith', Icons.book, 'imuslim://app/hadith'),
            ('Adhkar', Icons.self_improvement, 'imuslim://app/adhkar'),
            ('Salah', Icons.schedule, 'imuslim://app/salah'),
            ('Hijri', Icons.calendar_month, 'imuslim://app/hijri'),
            ('Qibla', Icons.explore, 'imuslim://app/qibla'),
            ('Khatm + Azm', Icons.track_changes, 'imuslim://app/khatm'),
            ('Deeds', Icons.checklist, 'imuslim://app/productivity'),
          ])
            ActionChip(
              label: Text(app.$1),
              avatar: Icon(app.$2, color: Sakina.primary),
              onPressed: () => onNavigate(app.$3),
            ),
        ]),
        const SizedBox(height: 20),
        Text('The engine: BirrBrowserEngine runs in a standalone JS VM — QuickJS. No WebView, Alhamdulillah.',
            style: TextStyle(color: Sakina.dark.withValues(alpha: 0.7))),
      ]),
    );
  }

  Future<Map<String, dynamic>> _hijriToday(EngineHost host) async {
    final now = DateTime.now();
    return host.toHijri(now.year, now.month, now.day);
  }
}
