// Settings — every persisted preference through SettingsController (sqflite
// behind it): city (real published presets or custom coordinates), salah
// method, Hanafi Asr, theme mode, Ramadan mode, magnetic declination. Also
// the live data-integrity view (corpora sha256 report, engine bundle sha) and
// honest maintenance actions.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mushaf.dart';
import '../../data/app_db.dart';
import '../../data/corpora_repository.dart';
import '../../state/providers.dart';
import '../widgets.dart';

const List<String> salahMethodKeys = <String>[
  'MWL', 'ISNA', 'Egypt', 'Makkah', 'Karachi', 'Dubai', 'Kuwait',
  'Qatar', 'Singapore', 'Turkey', 'Tehran',
];

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _declinationController =
      TextEditingController(
          text: ref.read(settingsProvider).magneticDeclination.toString());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(settingsProvider.notifier).load();
      _declinationController.text =
          ref.read(settingsProvider).magneticDeclination.toString();
    });
  }

  @override
  void dispose() {
    _declinationController.dispose();
    super.dispose();
  }

  Future<void> _pickCity() async {
    final CityPreset? preset = await showModalBottomSheet<CityPreset>(
      context: context,
      builder: (BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'City presets (real published coordinates; the method column is '
                'the convention commonly published for that location)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            for (final CityPreset p in cityPresets)
              ListTile(
                title: Text(p.name),
                subtitle: Text(
                    '${p.lat.toStringAsFixed(4)}, ${p.lon.toStringAsFixed(4)} | '
                    'UTC+${p.timezoneMinutes ~/ 60} | ${p.method}'),
                onTap: () => Navigator.of(context).pop(p),
              ),
          ],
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
    }
  }

  Future<void> _customLocation() async {
    final TextEditingController lat = TextEditingController(
        text: ref.read(settingsProvider).lat.toString());
    final TextEditingController lon = TextEditingController(
        text: ref.read(settingsProvider).lon.toString());
    final TextEditingController tz = TextEditingController(
        text: ref.read(settingsProvider).timezoneMinutes.toString());
    final TextEditingController name = TextEditingController(
        text: ref.read(settingsProvider).cityName);
    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Custom location'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            TextField(
              controller: lat,
              keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
              decoration: const InputDecoration(labelText: 'Latitude (-90..90)'),
            ),
            TextField(
              controller: lon,
              keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
              decoration: const InputDecoration(labelText: 'Longitude (-180..180)'),
            ),
            TextField(
              controller: tz,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              decoration: const InputDecoration(
                  labelText: 'UTC offset in minutes (e.g., 60 = UTC+1)'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      ),
    );
    if (saved == true) {
      final double? latV = double.tryParse(lat.text.trim());
      final double? lonV = double.tryParse(lon.text.trim());
      final int? tzV = int.tryParse(tz.text.trim());
      if (latV == null || lonV == null || tzV == null || latV.abs() > 90 || lonV.abs() > 180) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Invalid coordinates; nothing saved (honest rejection)')));
        }
        return;
      }
      await ref
          .read(settingsProvider.notifier)
          .setCity(name.text.trim().isEmpty ? 'Custom location' : name.text.trim(), latV, lonV, tzV);
    }
    lat.dispose();
    lon.dispose();
    tz.dispose();
    name.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = ref.watch(settingsProvider);
    final AsyncValue<CorporaRepository> corpora = ref.watch(corporaProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: PageBody(
        children: <Widget>[
          SectionCard(
            title: 'Location',
            subtitle: 'Used by the engine for salah times and the qibla bearing',
            icon: Icons.location_on_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  '${settings.cityName} | ${settings.lat.toStringAsFixed(4)}, '
                  '${settings.lon.toStringAsFixed(4)} | UTC${settings.timezoneMinutes >= 0 ? '+' : ''}${settings.timezoneMinutes ~/ 60}',
                  style: theme.textTheme.bodyLarge,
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
                      icon: const Icon(Icons.edit_location_alt, size: 18),
                      label: const Text('Custom coordinates'),
                      onPressed: _customLocation,
                    ),
                  ],
                ),
              ],
            ),
          ),
          SectionCard(
            title: 'Salah computation',
            subtitle: 'Method table and Asr school are passed to the engine',
            icon: Icons.schedule,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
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
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hanafi Asr (shadow factor 2)'),
                  value: settings.hanafiAsr,
                  onChanged: (bool v) =>
                      ref.read(settingsProvider.notifier).setHanafiAsr(v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ramadan mode'),
                  subtitle: const Text(
                      'Ramadan Isha interval for interval-based methods (Makkah/Qatar)'),
                  value: settings.ramadanMode,
                  onChanged: (bool v) =>
                      ref.read(settingsProvider.notifier).setRamadanMode(v),
                ),
              ],
            ),
          ),
          SectionCard(
            title: 'Appearance',
            subtitle: 'Sakina theme, light and dark',
            icon: Icons.palette_outlined,
            child: SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'system', label: Text('System'), icon: Icon(Icons.brightness_auto)),
                ButtonSegment<String>(value: 'light', label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
                ButtonSegment<String>(value: 'dark', label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
              ],
              selected: <String>{
                <String>{'system', 'light', 'dark'}.contains(settings.themeMode)
                    ? settings.themeMode
                    : 'system'
              },
              onSelectionChanged: (Set<String> selection) =>
                  ref.read(settingsProvider.notifier).setThemeMode(selection.first),
            ),
          ),
          SectionCard(
            title: 'Magnetic declination',
            subtitle: 'East positive; supplied by the user from a real source '
                '(e.g., NOAA WMM). Applied by the engine qiblaBearingMagnetic.',
            icon: Icons.explore_outlined,
            child: TextField(
              controller: _declinationController,
              keyboardType:
                  const TextInputType.numberWithOptions(signed: true, decimal: true),
              decoration: InputDecoration(
                labelText: 'Declination (degrees)',
                helperText: 'Current: ${settings.magneticDeclination}',
                suffixIcon: IconButton(
                  icon: const Icon(Icons.save_outlined),
                  tooltip: 'Save declination',
                  onPressed: () async {
                    final double? decl = double.tryParse(_declinationController.text.trim());
                    if (decl == null) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text('Not a number; nothing saved')));
                      }
                      return;
                    }
                    await ref.read(settingsProvider.notifier).setMagneticDeclination(decl);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Saved: $decl degrees')));
                    }
                  },
                ),
              ),
            ),
          ),
          SectionCard(
            title: 'Data integrity (live report)',
            subtitle: 'Corpora are sha256-checked against the committed manifest '
                'on every load; a mismatch is a hard error, never served',
            icon: Icons.verified_outlined,
            child: corpora.maybeWhen(
              data: (CorporaRepository repo) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    repo.integrity.allVerified
                        ? 'All corpus files verified against assets/corpora/SHA256SUMS'
                        : 'INTEGRITY FAILURE (content is never served in this state)',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: repo.integrity.allVerified
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...repo.integrity.entries.map(
                    (CorporaIntegrityEntry e) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        e.verified ? Icons.check_circle_outline : Icons.error_outline,
                        size: 18,
                        color: e.verified
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                      title: Text(e.asset),
                      subtitle: Text('sha256 ${e.actualSha256.substring(0, 16)}...',
                          style: theme.textTheme.labelSmall),
                    ),
                  ),
                  const _EngineShaLine(),
                ],
              ),
              loading: () => const LinearProgressIndicator(minHeight: 2),
              error: (Object e, StackTrace _) => Text('$e',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.error)),
            ),
          ),
          SectionCard(
            title: 'Maintenance',
            subtitle: 'Destructive actions are explicit and immediate',
            icon: Icons.cleaning_services_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                OutlinedButton.icon(
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('Clear browser history (sqflite)'),
                  onPressed: () async {
                    await clearHistory();
                    ref.invalidate(historyProvider);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('History cleared')));
                    }
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Settings, khatm, azm, todos, notes, bookmarks, iqamah offsets, '
                  'Salah Guard locks, adhkar counters and downloads all persist in '
                  'the single SQLite database imuslim_browser.db.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _EngineShaLine extends ConsumerWidget {
  const _EngineShaLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    return ref.watch(engineShaProvider).maybeWhen(
          data: (String sha) => Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('engine bundle sha256: $sha',
                style: theme.textTheme.labelSmall),
          ),
          orElse: () => const SizedBox.shrink(),
        );
  }
}
