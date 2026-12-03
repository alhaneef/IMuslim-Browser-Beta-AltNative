// Qibla compass: bearing computed by the ENGINE (qiblaBearing true north,
// qiblaBearingMagnetic for declination-corrected display), device heading
// from flutter_compass, drawn with a native CustomPainter dial.
// Bismillah Ar-Rahman Ar-Raheem.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class QiblaScreen extends ConsumerStatefulWidget {
  const QiblaScreen({super.key});

  @override
  ConsumerState<QiblaScreen> createState() => _QiblaScreenState();
}

class _QiblaScreenState extends ConsumerState<QiblaScreen> {
  double? _bearingTrue;
  double? _bearingMagnetic;
  String? _error;
  String _source = '';
  late final TextEditingController _declinationController =
      TextEditingController(text: ref.read(settingsProvider).magneticDeclination.toString());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(settingsProvider.notifier).load().then((AppSettings loaded) {
        _declinationController.text = loaded.magneticDeclination.toString();
        _compute();
      });
    });
  }

  @override
  void dispose() {
    _declinationController.dispose();
    super.dispose();
  }

  Future<void> _compute() async {
    final AppSettings settings = ref.read(settingsProvider);
    setState(() {
      _error = null;
      _source = 'computing in the engine VM';
    });
    try {
      await EngineHost.instance.load();
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      final double trueBearing = await bridge.qiblaBearing(settings.lat, settings.lon);
      final double magnetic = await bridge.qiblaBearingMagnetic(
        settings.lat, settings.lon, settings.magneticDeclination,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _bearingTrue = trueBearing;
        _bearingMagnetic = magnetic;
        _source = 'BirrEngine.qiblaBearing in the JS VM for ${settings.cityName}';
      });
    } catch (Object e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _source = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppSettings settings = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Qibla')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            shrinkWrap: true,
            children: <Widget>[
              if (_error != null)
                ErrorState(error: _error!, onRetry: _compute)
              else if (_bearingTrue == null)
                const LoadingView(caption: 'Computing the bearing in the engine VM')
              else ...<Widget>[
                StreamBuilder<CompassEvent>(
                  stream: FlutterCompass.events,
                  builder: (BuildContext context, AsyncSnapshot<CompassEvent> snap) {
                    final double? heading = snap.data?.heading;
                    return Column(
                      children: <Widget>[
                        SizedBox(
                          width: 300,
                          height: 300,
                          child: _CompassDial(
                            qiblaBearing: _bearingMagnetic ?? _bearingTrue!,
                            heading: heading,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          heading == null
                              ? 'Device heading unavailable (no magnetometer or permission); the dial shows the bearing from true north.'
                              : 'Rotate until the needle meets the arrow.',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Computed values (real)', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          'True north bearing: ${_bearingTrue!.toStringAsFixed(9)} degrees',
                          style: theme.textTheme.bodyLarge,
                        ),
                        Text(
                          'Magnetic bearing (declination ${settings.magneticDeclination.toStringAsFixed(1)}): ${_bearingMagnetic!.toStringAsFixed(9)} degrees',
                          style: theme.textTheme.bodyLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(_source, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Magnetic declination (degrees, east positive)',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _declinationController,
                          keyboardType:
                              const TextInputType.numberWithOptions(signed: true, decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Declination for ${settings.cityName}',
                            helperText: 'Supplied by the user from a real source (e.g., NOAA WMM); never invented here',
                          ),
                          controller: TextEditingController(
                            text: settings.magneticDeclination.toString(),
                          ),
                          onSubmitted: (String value) async {
                            final double? decl = double.tryParse(value.trim());
                            if (decl != null) {
                              await ref
                                  .read(settingsProvider.notifier)
                                  .setMagneticDeclination(decl);
                              _compute();
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompassDial extends StatelessWidget {
  const _CompassDial({required this.qiblaBearing, required this.heading});

  final double qiblaBearing;
  final double? heading;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DialPainter(qiblaBearing: qiblaBearing, heading: heading ?? 0),
      child: const SizedBox.expand(),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({required this.qiblaBearing, required this.heading});

  final double qiblaBearing;
  final double heading;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double radius = math.min(size.width, size.height) / 2 - 12;
    final ThemeData theme = ThemeData.fallback(useMaterial3: true);
    final ColorScheme scheme = theme.colorScheme;

    final Paint ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = scheme.outline;
    canvas.drawCircle(center, radius, ring);

    // Rotate the whole dial by -heading so the top is where the device points.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-heading * math.pi / 180.0);
    canvas.translate(-center.dx, -center.dy);

    final TextPainter tp = TextPainter(textDirection: TextDirection.ltr);
    final List<(String, double)> cardinal = <(String, double)>[
      ('N', 0), ('E', 90), ('S', 180), ('W', 270),
    ];
    for (final (String, double) c in cardinal) {
      final double rad = (c.$2 - 90) * math.pi / 180.0;
      final Offset p = center +
          Offset(math.cos(rad), math.sin(rad)) * (radius - 18);
      tp.text = TextSpan(
        text: c.$1,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
      );
      tp.layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }

    // Qibla needle (points at the true bearing on the rotated dial).
    final double qiblaRad = (qiblaBearing - 90) * math.pi / 180.0;
    final Offset tip = center +
        Offset(math.cos(qiblaRad), math.sin(qiblaRad)) * (radius - 30);
    final Paint needle = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = scheme.secondary;
    canvas.drawLine(center, tip, needle);
    canvas.drawCircle(tip, 6, needle..style = PaintingStyle.fill);

    // Fixed arrow at the top: rotate the device until the needle touches it.
    final Paint arrow = Paint()
      ..style = PaintingStyle.fill
      ..color = scheme.primary;
    final Path path = Path()
      ..moveTo(center.dx, center.dy - radius + 2)
      ..lineTo(center.dx - 8, center.dy - radius + 18)
      ..lineTo(center.dx + 8, center.dy - radius + 18)
      ..close();
    canvas.drawPath(path, arrow);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DialPainter oldDelegate) =>
      oldDelegate.qiblaBearing != qiblaBearing || oldDelegate.heading != heading;
}
