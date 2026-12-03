// Riverpod providers shared by every screen.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Providers only orchestrate; all computation stays in the engine (through
// EngineBridge) or in the data layer (sqflite, bundled corpora). No provider
// invents content.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/adhkar_loader.dart';
import '../data/app_db.dart';
import '../data/corpora_repository.dart';
import '../engine/engine_bridge.dart';
import '../engine/engine_host.dart';

final Provider<EngineBridge> engineBridgeProvider =
    Provider<EngineBridge>((Ref ref) => const EngineBridge());

/// Boots the VM (idempotent) and reports the engine's own identity.
final FutureProvider<Map<String, dynamic>> engineInfoProvider =
    FutureProvider<Map<String, dynamic>>((FutureProviderRef ref) async {
  final EngineBridge bridge = ref.watch(engineBridgeProvider);
  await EngineHost.instance.load();
  return bridge.engineInfo();
});

/// The recorded bundle hash (assets/engine/birr-engine.sha256), which the
/// test suite re-computes in CI.
final FutureProvider<String> engineShaProvider =
    FutureProvider<String>((FutureProviderRef ref) async {
  return (await rootBundle.loadString('assets/engine/birr-engine.sha256')).trim();
});

/// Real bundled corpora with sha256-verified provenance + VM residency.
final FutureProvider<CorporaRepository> corporaProvider =
    FutureProvider<CorporaRepository>((FutureProviderRef ref) {
  return CorporaRepository.load();
});

/// VM corpus residency state (honest display in the search screen).
final FutureProvider<Map<String, dynamic>> corpusStateProvider =
    FutureProvider<Map<String, dynamic>>((FutureProviderRef ref) async {
  final EngineBridge bridge = ref.watch(engineBridgeProvider);
  await EngineHost.instance.load();
  return bridge.corpusState();
});

final Provider<AdhkarLoader> adhkarLoaderProvider =
    Provider<AdhkarLoader>((Ref ref) => const AdhkarLoader());

final FutureProvider<AdhkarSet> morningAdhkarProvider =
    FutureProvider<AdhkarSet>((FutureProviderRef ref) {
  return ref.watch(adhkarLoaderProvider).loadMorning();
});

final FutureProvider<AdhkarSet> eveningAdhkarProvider =
    FutureProvider<AdhkarSet>((FutureProviderRef ref) {
  return ref.watch(adhkarLoaderProvider).loadEvening();
});

// ---------------------------------------------------------------------------
// App settings (persisted in sqflite `settings`; no defaults that pretend to
// be user data: the location default is the real published Lagos preset from
// lib/core/mushaf.dart cityPresets, chosen at first run and shown in UI).
// ---------------------------------------------------------------------------

class AppSettings {
  const AppSettings({
    required this.method,
    required this.hanafiAsr,
    required this.cityName,
    required this.lat,
    required this.lon,
    required this.timezoneMinutes,
    required this.themeMode,
    required this.ramadanMode,
    required this.magneticDeclination,
    required this.loaded,
  });

  const AppSettings.initial()
      : method = 'MWL',
        hanafiAsr = false,
        cityName = 'Lagos',
        lat = 6.5244,
        lon = 3.3792,
        timezoneMinutes = 60,
        themeMode = 'system',
        ramadanMode = false,
        magneticDeclination = 0.0,
        loaded = false;

  final String method;
  final bool hanafiAsr;
  final String cityName;
  final double lat;
  final double lon;
  final int timezoneMinutes;
  final String themeMode;
  final bool ramadanMode;
  final double magneticDeclination;
  final bool loaded;

  AppSettings copyWith({
    String? method,
    bool? hanafiAsr,
    String? cityName,
    double? lat,
    double? lon,
    int? timezoneMinutes,
    String? themeMode,
    bool? ramadanMode,
    double? magneticDeclination,
    bool? loaded,
  }) {
    return AppSettings(
      method: method ?? this.method,
      hanafiAsr: hanafiAsr ?? this.hanafiAsr,
      cityName: cityName ?? this.cityName,
      lat: lat ?? this.lat,
      lon: lon ?? this.lon,
      timezoneMinutes: timezoneMinutes ?? this.timezoneMinutes,
      themeMode: themeMode ?? this.themeMode,
      ramadanMode: ramadanMode ?? this.ramadanMode,
      magneticDeclination: magneticDeclination ?? this.magneticDeclination,
      loaded: loaded ?? this.loaded,
    );
  }
}

class SettingsController extends StateNotifier<AppSettings> {
  SettingsController() : super(const AppSettings.initial());

  Future<void> load() async {
    if (state.loaded) {
      return;
    }
    final String? method = await getSetting('salah_method');
    final String? asr = await getSetting('asr_school');
    final String? city = await getSetting('city_name');
    final String? latS = await getSetting('city_lat');
    final String? lonS = await getSetting('city_lon');
    final String? tzS = await getSetting('city_tz_minutes');
    final String? theme = await getSetting('theme_mode');
    final String? ramadan = await getSetting('ramadan_mode');
    final String? declS = await getSetting('magnetic_declination');
    state = AppSettings(
      method: method ?? 'MWL',
      hanafiAsr: asr == 'hanafi',
      cityName: city ?? 'Lagos',
      lat: double.tryParse(latS ?? '') ?? 6.5244,
      lon: double.tryParse(lonS ?? '') ?? 3.3792,
      timezoneMinutes: int.tryParse(tzS ?? '') ?? 60,
      themeMode: theme ?? 'system',
      ramadanMode: ramadan == 'yes',
      magneticDeclination: double.tryParse(declS ?? '') ?? 0.0,
      loaded: true,
    );
  }

  Future<void> setMethod(String method) async {
    state = state.copyWith(method: method);
    await setSetting('salah_method', method);
  }

  Future<void> setHanafiAsr(bool hanafi) async {
    state = state.copyWith(hanafiAsr: hanafi);
    await setSetting('asr_school', hanafi ? 'hanafi' : 'shafi');
  }

  Future<void> setCity(String name, double lat, double lon, int tzMinutes) async {
    state = state.copyWith(cityName: name, lat: lat, lon: lon, timezoneMinutes: tzMinutes);
    await setSetting('city_name', name);
    await setSetting('city_lat', lat.toString());
    await setSetting('city_lon', lon.toString());
    await setSetting('city_tz_minutes', tzMinutes.toString());
    await saveMosqueProfile(name: name, lat: lat, lon: lon, timezoneMinutes: tzMinutes);
  }

  Future<void> setThemeMode(String mode) async {
    state = state.copyWith(themeMode: mode);
    await setSetting('theme_mode', mode);
  }

  Future<void> setRamadanMode(bool value) async {
    state = state.copyWith(ramadanMode: value);
    await setSetting('ramadan_mode', value ? 'yes' : 'no');
  }

  Future<void> setMagneticDeclination(double value) async {
    state = state.copyWith(magneticDeclination: value);
    await setSetting('magnetic_declination', value.toString());
  }
}

final StateNotifierProvider<SettingsController, AppSettings> settingsProvider =
    StateNotifierProvider<SettingsController, AppSettings>(
        (Ref ref) => SettingsController());

// ---------------------------------------------------------------------------
// Salah Guard locks (sqflite-persisted set of prayers whose window locks the
// browser chrome while the iqamah window is open).
// ---------------------------------------------------------------------------

class SalahGuardController extends StateNotifier<Set<String>> {
  SalahGuardController() : super(<String>{});

  Future<void> load() async {
    state = await loadSalahGuardLocked();
  }

  Future<void> setLocked(String prayer, bool locked) async {
    await setSalahGuardLocked(prayer, locked);
    state = await loadSalahGuardLocked();
  }
}

final StateNotifierProvider<SalahGuardController, Set<String>> salahGuardProvider =
    StateNotifierProvider<SalahGuardController, Set<String>>(
        (Ref ref) => SalahGuardController());

/// Iqamah offsets persisted per prayer (minutes after the adhan time).
final FutureProvider<Map<String, int>> iqamahOffsetsProvider =
    FutureProvider<Map<String, int>>((FutureProviderRef ref) async {
  return loadIqamahOffsets();
});

/// Adhkar counters for a set, today (sqflite-persisted, day-keyed).
final FutureProviderFamily<Map<String, int>, String> adhkarCountersProvider =
    FutureProviderFamily<Map<String, int>, String>((FutureProviderRef ref, String setId) {
  return loadAdhkarCounters(setId);
});

/// Khatm progress rows.
final FutureProvider<List<Map<String, Object?>>> khatmProgressProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadKhatmProgress();
});

/// Azm state row.
final FutureProvider<Map<String, Object?>> azmStateProvider =
    FutureProvider<Map<String, Object?>>((FutureProviderRef ref) {
  return loadAzmState();
});

/// Todos list (open by default).
final FutureProvider<List<Map<String, Object?>>> todosProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadTodos();
});

/// Notes list.
final FutureProvider<List<Map<String, Object?>>> notesProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadNotes();
});

/// Bookmarks list.
final FutureProvider<List<Map<String, Object?>>> bookmarksProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadBookmarks();
});

/// History list.
final FutureProvider<List<Map<String, Object?>>> historyProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadHistory();
});

/// Downloads list.
final FutureProvider<List<Map<String, Object?>>> downloadsProvider =
    FutureProvider<List<Map<String, Object?>>>((FutureProviderRef ref) {
  return loadDownloads();
});

/// True when the app runs against a release VM (honest telemetry display).
final Provider<bool> isReleaseProfileProvider = Provider<bool>((Ref ref) {
  return !kDebugMode;
});
