// Misc — About + the honest ledger. The app states plainly what it is, where
// every datum comes from (Law 4: bundled real corpora, computation, or the
// user's own persisted input), what is verified, and which capabilities exist
// only in CI. No claims without a measurement.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../widgets.dart';

class MiscScreen extends ConsumerWidget {
  const MiscScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<Map<String, dynamic>> info = ref.watch(engineInfoProvider);
    final AsyncValue<String> sha = ref.watch(engineShaProvider);
    final bool releaseProfile = ref.watch(isReleaseProfileProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('About and honest ledger')),
      body: PageBody(
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('Bismillah Ar-Rahman Ar-Raheem',
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text('IMuslim Browser — Edition B (AltNative), version 0.1.0+1',
                      style: theme.textTheme.bodyLarge),
                  const SizedBox(height: 6),
                  Text(
                    'A native Flutter browser and Islamic suite. Rendering is 100% '
                    'Flutter widgets. Browsing works in reader mode: BirrBrowserEngine '
                    'fetches and parses pages inside a standalone JavaScript VM '
                    '(flutter_js: QuickJS on Android/Windows/Linux, JavaScriptCore on '
                    'iOS/macOS) and Flutter draws the extracted text and structure. '
                    'There is no WebView anywhere, no React, no CSS shipped to users, '
                    'and no scripting of fetched pages.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.memory, size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Text('Engine identity (live)', style: theme.textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  info.when(
                    loading: () => const LinearProgressIndicator(minHeight: 2),
                    error: (Object e, StackTrace _) => Text(
                      'VM boot failed (honest state; retries on next load): $e',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.error),
                    ),
                    data: (Map<String, dynamic> map) => Text(
                      '${map['name']} ${map['version']} | ${map['exports']} exports | '
                      'VM: ${map['vm']} | ${releaseProfile ? 'release profile' : 'debug profile'}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  sha.maybeWhen(
                    data: (String value) => Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('bundle sha256: $value',
                          style: theme.textTheme.bodySmall),
                    ),
                    orElse: () => const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
          SectionCard(
            title: 'Where every datum comes from (Law 4)',
            subtitle: 'No mock data, no dummy data, no fake seeds — enforced by design',
            icon: Icons.rule_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bullet(theme, 'The bundled real corpora: Qur\'an Uthmani text, Sahih '
                    'al-Bukhari, Sahih Muslim, and authentic adhkar sets with citations, '
                    'each sha256-checked against the committed manifest before use.'),
                _bullet(theme, 'Computation: the engine\'s Hijri (Umm al-Qura with labeled '
                    'tabular fallback), Salah (published method table), Qibla (great-circle '
                    'bearing) and URL/page parsing — all inside the VM; pure-Dart twins in '
                    'lib/core serve tests and an explicitly labeled offline fallback.'),
                _bullet(theme, 'Your own persisted input in the single SQLite database '
                    '(todos, notes, bookmarks, khatm marks, azm streaks, adhkar counters, '
                    'iqamah offsets, downloads, history).'),
                _bullet(theme, 'If a screen cannot produce real content it shows an honest '
                    'empty or error state instead of inventing anything.'),
              ],
            ),
          ),
          SectionCard(
            title: 'Honest ledger (CI-only capabilities)',
            subtitle: 'Recorded in docs/HONESTY-LEDGER.md; nothing here is silently implied',
            icon: Icons.fact_check_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bullet(theme, 'Signed Android APK, Windows portable zip, unsigned iOS IPA '
                    'and Linux AppImage are produced by GitHub Actions workflows from pinned '
                    'Flutter 3.24.0; this repository hosts the sources and workflows, not the '
                    'installables.'),
                _bullet(theme, 'The Dart test suite runs in CI (flutter test); no Flutter SDK '
                    'exists in the authoring sandbox, so CI is the place where tests actually '
                    'execute. VM-dependent checks skip with an explicit printed reason when a '
                    'native JS runtime is unavailable.'),
                _bullet(theme, 'The engine\'s measured behavior (bundle sha256, Hijri anchors, '
                    'Salah values, Qibla bearing, IDNA limitation) is recorded with dates in '
                    'docs/ENGINE-INTEGRATION.md and cross-checked in docs/VERIFICATION.md.'),
                _bullet(theme, 'The engine rejects non-ASCII (IDNA) hosts with a typed error '
                    'surfaced verbatim; it is never papered over with a substitute parser.'),
              ],
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('Repository layout (for auditors)', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  _mono(theme, 'lib/engine    flutter_js VM host, engine bridge, host glue + bindings'),
                  _mono(theme, 'lib/state     Riverpod providers (settings, tabs, corpora, counters)'),
                  _mono(theme, 'lib/pages     native Flutter screens (reader browser, Quran, ...)'),
                  _mono(theme, 'lib/core      pure-Dart twins (Hijri, Salah, Qibla, mushaf) for tests'),
                  _mono(theme, 'lib/data      single sqflite store + sha256-gated corpora repository'),
                  _mono(theme, 'assets        pinned engine bundle, real corpora, authentic adhkar'),
                  _mono(theme, 'docs          binding architecture, engine measurements, verification'),
                  const SizedBox(height: 8),
                  Text(
                    'Astaghfirullaaha wa atoobu ilayh.',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _bullet(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Icon(Icons.circle, size: 6, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }

  Widget _mono(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(text,
          style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
    );
  }
}
