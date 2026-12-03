// Salah screen: prayer times computed by the ENGINE (computeSalahTimes /
// computeWithIqamah through the JS host), configurable madhab (method +
// Asr school), real city presets or device GPS, a per-mosque Iqamah editor
// and the Salah Guard window lock. Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/mushaf.dart';
import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../data/app_db.dart';
import '../../state/providers.dart';
import '../widgets.dart';

const List<String> salahMethodKeys = <String>[
  'MWL', 'ISNA', 'Egypt', 'Makkah', 'Karachi', 'Dubai', 'Kuwait',
  'Qatar', 'Singapore', 'Turkey', 'Tehran',
];

class SalahScreen extends ConsumerStatefulWidget {
  const SalahScreen({super.key});

  @override
  ConsumerState<SalahScreen> createState() => _SalahScreenState();
}

class _SalahScreenState extends ConsumerState<SalahScreen> {
  DateTime _selectedDate = DateTime.now();
  Map<String, EngineSalahTimes>? _times;
  String? _error;
  String _computeSource = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsProvider.notifier).load();
      ref.read(salahGuardProvider.notifier).load();
      _recompute();
    });
  }

  Future<void> _recompute() async {
    final AppSettings settings = ref.read(settingsProvider);
    setState(() {
      _error = null;
      _times = null;
      _computeSource = 'computing in the engine VM';
    });
    try {
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      await EngineHost.instance.load();
      final int asrFactor = settings.hanafiAsr ? 2 : 1;
      final Map<String, EngineSalahTimes> result = await bridge.computeWithIqamah(
        <String, dynamic>{
          'lat': settings.lat,
          'lon': settings.lon,
          'timezoneMinutes': settings.timezoneMinutes,
          'date': <String, int>{
            'y': _selectedDate.year,
            'm': _selectedDate.month,
            'd': _selectedDate.day,
          },
          'method': settings.method,
          'asrFactor': asrFactor,
          'highLatRule': 'night-middle',
          'elevationM': 0,
          'ramadan': settings.ramadanMode,
        },
        <String, dynamic>{
          'fajrMinAfter': (await _iqamahOffset('fajr', 20)),
          'sunriseMinAfter': (await _iqamahOffset('sunrise', 15)),
          'dhuhrMinAfter': (await _iqamahOffset('dhuhr', 20)),
          'asrMinAfter': (await _iqamahOffset('asr', 20)),
          'maghribMinAfter': (await _iqamahOffset('maghrib', 10)),
          'ishaMinAfter': (await _iqamahOffset('isha', 20)),
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _times = result;
        _computeSource = 'computed by BirrEngine.computeWithIqamah in the JS VM';
      });
    } catch (Object e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = e.toString();
        _computeSource = '';
      });
    }
  }

  Future<int> _iqamahOffset(String prayer, int fallback) async {
    final Map<String, int> offsets = await loadIqamahOffsets();
    return offsets[prayer] ?? fallback;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Salah'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Pick date',
            icon: const Icon(Icons.calendar_month),
            onPressed: _pickDate,
          ),
        ],
      ),
      body: PageBody(
        children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.location_on_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${settings.cityName} | ${settings.lat.toStringAsFixed(4)}, ${settings.lon.toStringAsFixed(4)} | UTC+${settings.timezoneMinutes ~/ 60}',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        icon: const Icon(Icons.location_city, size: 18),
                        label: const Text('City preset'),
                        onPressed: _pickCity,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.gps_fixed, size: 18),
                        label: const Text('Use device GPS'),
                        onPressed: _useGps,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_error != null)
            ErrorState(error: _error!, onRetry: _recompute)
          else if (_times == null)
            const LoadingView(caption: 'Computing in the engine VM')
          else ...<Widget>[
            _PrayerCard(
              title: 'Base adhan times (${settings.method}${settings.hanafiAsr ? ', Hanafi Asr' : ''})',
              times: _times!['base']!,
              date: _selectedDate,
              source: _computeSource,
              onEditIqamah: _editIqamah,
              onSettingsChanged: _recompute,
            ),
            const SizedBox(height: 4),
            _NextPrayerCard(times: _times!),
            const SizedBox(height: 4),
            const _SalahGuardCard(),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(1924, 8, 1),
      lastDate: DateTime(2077, 11, 16),
    );
    if (picked != null) {
      _selectedDate = picked;
      _recompute();
    }
  }

  Future<void> _pickCity() async {
    final CityPreset? preset = await showModalBottomSheet<CityPreset>(
      context: context,
      builder: (BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: cityPresets
              .map((CityPreset p) => ListTile(
                    title: Text(p.name),
                    subtitle: Text(
                        '${p.lat.toStringAsFixed(4)}, ${p.lon.toStringAsFixed(4)} | UTC+${p.timezoneMinutes ~/ 60} | ${p.method}'),
                    onTap: () => Navigator.of(context).pop(p),
                  ))
              .toList(),
        ),
      ),
    );
    if (preset != null) {
      await ref.read(settingsProvider.notifier).setCity(
            preset.name,
            preset.lat,
            preset.lon,
            preset.timezoneMinutes,
          );
      await ref.read(settingsProvider.notifier).setMethod(preset.method);
      _recompute();
    }
  }

  Future<void> _useGps() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Location services are off; use a city preset.')));
        }
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Location permission denied; use a city preset.')));
        }
        return;
      }
      final Position position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium),
      );
      final int tzMinutes = DateTime.now().timeZoneOffset.inMinutes;
      await ref.read(settingsProvider.notifier).setCity(
            'Device location',
            position.latitude,
            position.longitude,
            tzMinutes,
          );
      _recompute();
    } catch (Object e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('GPS failed: $e')));
      }
    }
  }

  Future<void> _editIqamah() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext sheetContext) => _IqamahEditor(
        onSaved: () {
          Navigator.of(sheetContext).pop();
          _recompute();
          ref.invalidate(iqamahOffsetsProvider);
        },
      ),
    );
  }
}

class _PrayerCard extends ConsumerWidget {
  const _PrayerCard({
    required this.title,
    required this.times,
    required this.date,
    required this.source,
    required this.onEditIqamah,
    required this.onSettingsChanged,
  });

  final String title;
  final EngineSalahTimes times;
  final DateTime date;
  final String source;
  final VoidCallback onEditIqamah;
  final VoidCallback onSettingsChanged;

  static const List<(String, String)> _rows = <(String, String)>[
    ('fajr', 'Fajr'),
    ('sunrise', 'Sunrise'),
    ('dhuhr', 'Dhuhr'),
    ('asr', 'Asr'),
    ('maghrib', 'Maghrib'),
    ('isha', 'Isha'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = ref.watch(settingsProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleMedium),
                IconButton(
                  tooltip: 'Iqamah editor (per-mosque offsets)',
                  icon: const Icon(Icons.edit_time_outlined),
                  onPressed: onEditIqamah,
                ),
              ],
            ),
            const SizedBox(height: 4),
            ..._rows.map(((String, String) row) {
              final String key = row.$1;
              final String label = row.$2;
              final bool lockedForThis =
                  ref.watch(salahGuardProvider).contains(key) &&
                      key != 'sunrise';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 96,
                      child: Text(label, style: theme.textTheme.bodyLarge),
                    ),
                    Expanded(
                      child: Text(
                        times.hhmm(key),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (lockedForThis)
                      const Icon(Icons.lock_outline, size: 18, color: Colors.orange),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
            if (times.flags['fajrHighLatAdjusted'] == true ||
                times.flags['ishaHighLatAdjusted'] == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  'High-latitude rule applied (night-middle)',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.secondary),
                ),
              ),
            Text(
              '$source | ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} | madhab: ${settings.hanafiAsr ? 'Asr = Hanafi (factor 2)' : 'Asr = Shafi (factor 1)'}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String m in salahMethodKeys)
                  ChoiceChip(
                    label: Text(m),
                    selected: settings.method == m,
                    onSelected: (bool selected) async {
                      if (selected) {
                        await ref.read(settingsProvider.notifier).setMethod(m);
                        onSettingsChanged();
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hanafi Asr (factor 2)'),
              subtitle: const Text('Asr shadow factor 2 instead of 1'),
              value: settings.hanafiAsr,
              onChanged: (bool v) async {
                await ref.read(settingsProvider.notifier).setHanafiAsr(v);
                onSettingsChanged();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ramadan mode'),
              subtitle: const Text('Applies the Ramadan Isha interval for Makkah/Qatar methods'),
              value: settings.ramadanMode,
              onChanged: (bool v) async {
                await ref.read(settingsProvider.notifier).setRamadanMode(v);
                onSettingsChanged();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _NextPrayerCard extends StatelessWidget {
  const _NextPrayerCard({required this.times});

  final Map<String, EngineSalahTimes> times;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int nowMinutes = DateTime.now().hour * 60 + DateTime.now().minute;
    final EngineSalahTimes iqamah = times['iqamah']!;
    const List<(String, String)> order = <(String, String)>[
      ('fajr', 'Fajr'),
      ('sunrise', 'Sunrise'),
      ('dhuhr', 'Dhuhr'),
      ('asr', 'Asr'),
      ('maghrib', 'Maghrib'),
      ('isha', 'Isha'),
    ];
    String? nextKey;
    String? nextLabel;
    int? nextAt;
    for (final (String, String) row in order) {
      final int? at = iqamah[row.$1];
      if (at != null && at > nowMinutes) {
        nextKey = row.$1;
        nextLabel = row.$2;
        nextAt = at;
        break;
      }
    }
    if (nextKey == null) {
      final (String, String) row = order.first;
      nextKey = row.$1;
      nextLabel = row.$2;
      nextAt = iqamah[row.$1];
    }
    final int? until = nextAt == null ? null : ((nextAt - nowMinutes + 1440) % 1440);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: <Widget>[
            const Icon(Icons.timer_outlined, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Next (iqamah): $nextLabel at ${iqamah.hhmm(nextKey)}',
                      style: theme.textTheme.titleMedium),
                  Text(
                    until == null
                        ? 'iqamah time undefined at this latitude'
                        : '${until ~/ 60} h ${until % 60} min remaining (device clock)',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SalahGuardCard extends ConsumerWidget {
  const _SalahGuardCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Set<String> locked = ref.watch(salahGuardProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('Salah Guard', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Locks the browser chrome from the adhan time until the iqamah '
              'time of the prayers you enable (persisted).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final String prayer in const <String>[
                  'fajr', 'dhuhr', 'asr', 'maghrib', 'isha'
                ])
                  FilterChip(
                    label: Text(prayer[0].toUpperCase() + prayer.substring(1)),
                    selected: locked.contains(prayer),
                    onSelected: (bool selected) async {
                      await ref.read(salahGuardProvider.notifier).setLocked(prayer, selected);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IqamahEditor extends ConsumerStatefulWidget {
  const _IqamahEditor({required this.onSaved});

  final VoidCallback onSaved;

  @override
  ConsumerState<_IqamahEditor> createState() => _IqamahEditorState();
}

class _IqamahEditorState extends ConsumerState<_IqamahEditor> {
  final Map<String, TextEditingController> _controllers = <String, TextEditingController>{};
  Map<String, int> _saved = <String, int>{};
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _saved = await loadIqamahOffsets();
    for (final String prayer in const <String>[
      'fajr', 'sunrise', 'dhuhr', 'asr', 'maghrib', 'isha'
    ]) {
      _controllers[prayer] = TextEditingController(
        text: '${_saved[prayer] ?? _defaultFor(prayer)}',
      );
    }
    setState(() => _loaded = true);
  }

  static int _defaultFor(String prayer) => switch (prayer) {
        'sunrise' => 15,
        'maghrib' => 10,
        _ => 20,
      };

  @override
  void dispose() {
    for (final TextEditingController c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: !_loaded
          ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text('Iqamah offsets (per-mosque)', style: theme.textTheme.titleMedium),
                Text(
                  'Minutes after the engine-computed adhan time. Persisted in sqflite.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                for (final String prayer in const <String>[
                  'fajr', 'sunrise', 'dhuhr', 'asr', 'maghrib', 'isha'
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 96,
                          child: Text(
                            prayer[0].toUpperCase() + prayer.substring(1),
                            style: theme.textTheme.bodyLarge,
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _controllers[prayer],
                            keyboardType:
                                const TextInputType.numberWithOptions(signed: false),
                            decoration: const InputDecoration(
                              suffixText: 'min after adhan',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    for (final String prayer in _controllers.keys) {
                      final int? value = int.tryParse(_controllers[prayer]!.text);
                      if (value != null) {
                        await upsertIqamah(prayer, value);
                      }
                    }
                    widget.onSaved();
                  },
                  child: const Text('Save and recompute through the engine'),
                ),
              ],
            ),
    );
  }
}
