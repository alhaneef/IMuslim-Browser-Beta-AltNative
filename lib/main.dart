// IMuslim Browser, Edition B (AltNative) — entry point.
// Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu
// laa shareeka laH, wa ash-hadu anna Muhammadan AbduHu wa RasooluH.
// Laa hawla wa laa quwwata illaa biLLAAH.
// Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa
// Rabbul-'Arshil-'Azeem. Astaghfirullaaha wa atoobu ilayh.
//
// Edition B: everything the user sees is rendered by native Flutter widgets.
// BirrBrowserEngine runs inside flutter_js (QuickJS/JavaScriptCore) — a
// JavaScript VM, never a WebView. This first boot surface reports the real
// state of the engine VM, the bundle identity and the persisted store.
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as sqflite_ffi;

import 'engine/engine_bridge.dart';
import 'engine/engine_host.dart';
import 'theme/sakina_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux) {
    // Edition B storage law: sqflite everywhere; the FFI factory backs the
    // Windows/Linux builds (Android/iOS use the platform sqlite directly).
    sqflite_ffi.sqfliteFfiInit();
    databaseFactory = sqflite_ffi.databaseFactoryFfi;
  }
  runApp(const ProviderScope(child: IMuslimApp()));
}

class IMuslimApp extends StatelessWidget {
  const IMuslimApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IMuslim Browser (Edition B)',
      debugShowCheckedModeBanner: false,
      theme: buildSakinaTheme(Brightness.light),
      darkTheme: buildSakinaTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const EngineBootScreen(),
    );
  }
}

/// Real boot state of the engine VM: loaded, errored, or still loading.
final Provider<EngineBridge> engineBridgeProvider =
    Provider<EngineBridge>((Ref ref) => const EngineBridge());

final FutureProvider<Map<String, dynamic>> engineInfoProvider =
    FutureProvider<Map<String, dynamic>>((FutureProviderRef ref) async {
  final EngineBridge bridge = ref.watch(engineBridgeProvider);
  await EngineHost.instance.load();
  return bridge.engineInfo();
});

final FutureProvider<String> engineShaProvider =
    FutureProvider<String>((FutureProviderRef ref) async {
  final String recorded =
      (await rootBundle.loadString('assets/engine/birr-engine.sha256')).trim();
  return recorded;
});

class EngineBootScreen extends ConsumerWidget {
  const EngineBootScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Map<String, dynamic>> info = ref.watch(engineInfoProvider);
    final ThemeData theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('IMuslim Browser, Edition B')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: info.when(
              loading: () => Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                    'Booting BirrBrowserEngine inside the JS VM',
                    style: theme.textTheme.bodyLarge,
                  ),
                ],
              ),
              error: (Object error, StackTrace stack) => _EngineErrorCard(
                error: error.toString(),
                onRetry: () => ref.invalidate(engineInfoProvider),
              ),
              data: (Map<String, dynamic> data) => _EngineStatusCard(info: data),
            ),
          ),
        ),
      ),
    );
  }
}

class _EngineStatusCard extends ConsumerWidget {
  const _EngineStatusCard({required this.info});

  final Map<String, dynamic> info;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final HostRuntimeStats stats = EngineHost.instance.stats;
    final AsyncValue<String> sha = ref.watch(engineShaProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Engine VM', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                _kv('Name', info['name']?.toString() ?? ''),
                _kv('Version', info['version']?.toString() ?? ''),
                _kv('VM backend', info['vm']?.toString() ?? ''),
                _kv('Exports', info['exports']?.toString() ?? ''),
                _kv('Bundle bytes', stats.bundleBytes.toString()),
                _kv('Load time', '${stats.loadMillis} ms'),
                _kv('Recorded SHA-256', sha.asData?.value ?? '...'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Flutter renders every surface natively. The engine runs in a '
          'standalone JavaScript VM (flutter_js) — never in a WebView.',
          style: theme.textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _kv(String key, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(key),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _EngineErrorCard extends StatelessWidget {
  const _EngineErrorCard({required this.error, required this.onRetry});

  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.error_outline, color: theme.colorScheme.error, size: 32),
            const SizedBox(height: 8),
            Text('The engine VM failed to boot', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(error, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
