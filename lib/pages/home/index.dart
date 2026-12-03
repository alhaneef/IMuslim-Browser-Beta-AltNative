// Dashboard — the home surface: Hijri-first date (engine toHijri), the next
// iqamah countdown (engine computeWithIqamah with the persisted per-mosque
// offsets), the Salah Guard state, the full app grid, and the live engine
// status (VM identity, bundle sha, corpus residency).
// Bismillah Ar-Rahman Ar-Raheem.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_db.dart';
import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../state/providers.dart';
import '../widgets.dart';

/// The full app grid (imuslim://app/<route> names; the shell owns routing).
const List<(String, String, IconData, String)> dashboardApps =
    <(String, String, IconData, String)>[
  ('quran', 'Quran', Icons.menu_book, '114 surahs, real Uthmani text'),
  ('hadith', 'Hadith', Icons.book, 'Bukhari and Muslim, real corpora'),
  ('adhkar', 'Adhkar', Icons.self_improvement, 'Morning and evening sets'),
  ('salah', 'Salah', Icons.schedule, 'Engine times + Iqamah + Guard'),
  ('calendar', 'Calendar', Icons.calendar_month, 'Hijri-first month grid'),
  ('qibla', 'Qibla', Icons.explore, 'Engine bearing + compass'),
  ('khatm', 'Khatm + Azm', Icons.track_changes, 'Mushaf progress, streaks'),
  ('productivity', 'Deeds', Icons.checklist, 'Todos and notes'),
  ('bookmarks', 'Bookmarks', Icons.bookmarks, 'Saved ayat, pages, hadith'),
  ('browser', 'Reader browser', Icons.public, 'Engine fetch, native render'),
  ('search', 'Search', Icons.travel_explore, 'Corpora search + web hook'),
  ('settings', 'Settings', Icons.settings, 'City, method, theme, declination'),
  ('misc', 'About + ledger', Icons.info_outline, 'Engine identity, honesty'),
];

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key, required this.onNavigate});

  final void Function(String route) onNavigate;

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  Timer? _ticker;
  EngineHijriDate? _hijri;
  Map<String, EngineSalahTimes>? _times;
  String? _hijriError;
  String? _salahError;
  int _refreshedAtMs = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsProvider.notifier).load();
      ref.read(salahGuardProvider.notifier).load();
      _refresh();
    });
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        setState(() {});
        _refreshIfStale();
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _refreshIfStale() async {
    if (DateTime.now().millisecondsSinceEpoch - _refreshedAtMs > 90000) {
      await _refresh();
    }
  }

  Future<void> _refresh() async {
    _refreshedAtMs = DateTime.now().millisecondsSinceEpoch;
    final DateTime now = DateTime.now();
    try {
      await EngineHost.instance.load();
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      final EngineHijriDate hijri = await bridge.toHijri(now.year, now.month, now.day);
      if (!mounted) {
        return;
      }
      setState(() {
        _hijri = hijri;
        _hijriError = null;
      });
    } catch (Object e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _hijriError = e.toString();
        _hijri = null;
      });
    }

    try {
      await EngineHost.instance.load();
      final AppSettings settings = ref.read(settingsProvider);
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      final Map<String, int> offsets = await loadIqamahOffsets();
      final Map<String, EngineSalahTimes> times = await bridge.computeWithIqamah(
        <String, dynamic>{
          'lat': settings.lat,
          'lon': settings.lon,
          'timezoneMinutes': settings.timezoneMinutes,
          'date': <String, int>{'y': now.year, 'm': now.month, 'd': now.day},
          'method': settings.method,
          'asrFactor': settings.hanafiAsr ? 2 : 1,
          'highLatRule': 'night-middle',
          'elevationM': 0,
          'ramadan': settings.ramadanMode,
        },
        <String, dynamic>{
          'fajrMinAfter': offsets['fajr'] ?? 20,
          'sunriseMinAfter': offsets['sunrise'] ?? 15,
          'dhuhrMinAfter': offsets['dhuhr'] ?? 20,
          'asrMinAfter': offsets['asr'] ?? 20,
          'maghribMinAfter': offsets['maghrib'] ?? 10,
          'ishaMinAfter': offsets['isha'] ?? 20,
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _times = times;
        _salahError = null;
      });
    } catch (Object e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _salahError = e.toString();
        _times = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = ref.watch(settingsProvider);
    final Set<String> guardLocked = ref.watch(salahGuardProvider);
    final DateTime now = DateTime.now();
    final int nowMinutes = now.hour * 60 + now.minute;

    (String, int?)? next;
    if (_times != null) {
      const List<(String, String)> order = <(String, String)>[
        ('fajr', 'Fajr'), ('sunrise', 'Sunrise'), ('dhuhr', 'Dhuhr'),
        ('asr', 'Asr'), ('maghrib', 'Maghrib'), ('isha', 'Isha'),
      ];
      for (final (String, String) row in order) {
        final int? at = _times!['iqamah']![row.$1];
        if (at != null && at > nowMinutes) {
          next = (row.$2, at);
          break;
        }
      }
      next ??= ('Fajr (tomorrow)', _times!['iqamah']!['fajr']);
    }

    return PageBody(
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('Bismillah Ar-Rahman Ar-Raheem',
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text('IMuslim Browser — Edition B (AltNative)',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                if (_hijriError != null)
                  ErrorState(error: _hijriError!, onRetry: _refresh)
                else if (_hijri == null)
                  const LoadingView(caption: 'Converting today through the engine VM')
                else ...<Widget>[
                  Text(
                    '${_hijri!.hd} ${_hijri!.monthName} ${_hijri!.hy} AH',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Directionality(
                    textDirection: TextDirection.rtl,
                    child: Text(_hijri!.monthNameAr, style: const TextStyle(fontSize: 16)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_hijri!.dayOfWeek} | '
                    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} CE | '
                    'source: ${_hijri!.source} (engine toHijri, Umm al-Qura with tabular fallback)',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _salahError != null
                ? ErrorState(error: _salahError!, onRetry: _refresh)
                : _times == null
                    ? const LoadingView(caption: 'Computing salah times in the engine VM')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const Icon(Icons.timer_outlined, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  next != null && next.$2 != null
                                      ? 'Next: ${next.$1} at ${_times!['iqamah']!.hhmm(_timeKeyFor(next.$1))} | in ${_countdown((next.$2! - nowMinutes + 1440) % 1440)}'
                                      : 'Iqamah times undefined at this latitude',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${settings.cityName} | method ${settings.method}${settings.hanafiAsr ? ' | Hanafi Asr' : ''} | '
                            'adhan Fajr ${_times!['base']!.hhmm('fajr')} / Maghrib ${_times!['base']!.hhmm('maghrib')} | '
                            'computed by BirrEngine.computeWithIqamah (device clock)',
                            style: theme.textTheme.bodySmall,
                          ),
                          if (guardLocked.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                Icon(Icons.lock_outline,
                                    size: 16, color: theme.colorScheme.secondary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Salah Guard armed for: ${guardLocked.join(', ')}',
                                    style: theme.textTheme.bodySmall
                                        ?.copyWith(color: theme.colorScheme.secondary),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          TextButton(
                            onPressed: () => widget.onNavigate('imuslim://app/salah'),
                            child: const Text('Open the Salah screen'),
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
                Text('Applications', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.9,
                  ),
                  itemCount: dashboardApps.length,
                  itemBuilder: (BuildContext context, int index) {
                    final (String, String, IconData, String) app = dashboardApps[index];
                    return InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.onNavigate('imuslim://app/${app.$1}'),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: theme.colorScheme.outline.withValues(alpha: 0.35)),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(app.$3, size: 22, color: theme.colorScheme.primary),
                            const SizedBox(height: 4),
                            Text(app.$2,
                                style: theme.textTheme.titleSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            Text(app.$4,
                                style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        const _EngineStatusCard(),
        const SizedBox(height: 24),
      ],
    );
  }

  String _timeKeyFor(String label) {
    final String lower = label.split(' ').first.toLowerCase();
    return <String, String>{
      'fajr': 'fajr', 'sunrise': 'sunrise', 'dhuhr': 'dhuhr',
      'asr': 'asr', 'maghrib': 'maghrib', 'isha': 'isha',
    }[lower] ?? 'fajr';
  }

  String _countdown(int minutes) {
    final int m = minutes.clamp(0, 1440);
    return '${m ~/ 60} h ${m % 60} min';
  }
}

class _EngineStatusCard extends ConsumerWidget {
  const _EngineStatusCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<Map<String, dynamic>> info = ref.watch(engineInfoProvider);
    final AsyncValue<String> sha = ref.watch(engineShaProvider);
    final AsyncValue<Map<String, dynamic>> corpus = ref.watch(corpusStateProvider);
    final bool releaseProfile = ref.watch(isReleaseProfileProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.memory, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('Engine status (live, no WebView)', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            info.when(
              loading: () => const LinearProgressIndicator(minHeight: 2),
              error: (Object e, StackTrace _) => Text(
                'VM boot failed (honest state): $e',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
              data: (Map<String, dynamic> map) => Text(
                '${map['name']} v${map['version']} | ${map['exports']} exports | VM: ${map['vm']} | '
                '${releaseProfile ? 'release profile' : 'debug profile'}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            sha.maybeWhen(
              data: (String value) => Text('bundle sha256: $value',
                  style: theme.textTheme.bodySmall),
              orElse: () => const SizedBox.shrink(),
            ),
            corpus.maybeWhen(
              data: (Map<String, dynamic> map) => Text(
                'VM corpus residency: ${map['quran']} ayat, '
                '${(map['hadith'] as List<dynamic>? ?? <dynamic>[]).map((dynamic h) => '${h['name']} ${h['hadiths']}').join(', ')}',
                style: theme.textTheme.bodySmall,
              ),
              orElse: () => const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
