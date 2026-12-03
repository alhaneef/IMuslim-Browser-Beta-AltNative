// BismiLLAH Ar-Rahman Ar-Roheem.
// IMuslim Browser — Edition B (Flutter native). Native chrome + engine in JS VM.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'theme.dart';
import 'pages/all_pages.dart';

void main() { runApp(const ProviderScope(child: IMuslimApp())); }

class IMuslimApp extends StatelessWidget {
  const IMuslimApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IMuslim Browser',
      theme: Sakina.light(),
      darkTheme: Sakina.dark(),
      routes: {
        '/': (_) => Scaffold(appBar: AppBar(title: const Text('IMuslim Browser — Bismillah')), body: const DashboardPage()),
        '/app/quran': (_) => const Scaffold(body: QuranPage()),
        '/app/hadith': (_) => const Scaffold(body: HadithPage()),
        '/app/adhkar': (_) => const Scaffold(body: AdhkarPage()),
        '/app/salah': (_) => const Scaffold(body: SalahPage()),
        '/app/calendar': (_) => const Scaffold(body: CalendarPage()),
        '/app/qibla': (_) => const Scaffold(body: QiblaPage()),
        '/app/khatm': (_) => const Scaffold(body: KhatmAzmPage()),
        '/app/productivity': (_) => const Scaffold(body: ProductivityPage()),
        '/app/bookmarks': (_) => const Scaffold(body: BookmarksPage()),
        '/app/settings': (_) => const Scaffold(body: SettingsPage()),
      },
    );
  }
}
