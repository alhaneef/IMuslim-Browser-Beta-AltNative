// Hijri-first calendar: months are Hijri, computed by the ENGINE through the
// JS host (fromHijri / hijriMonthLength / toHijri). Umm al-Qura source with
// tabular fallback outside 1924-08-01..2077-11-16, labeled per day.
// Bismillah Ar-Rahman Ar-Raheem.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/engine_bridge.dart';
import '../../engine/engine_host.dart';
import '../../state/providers.dart';
import '../widgets.dart';

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  int _hy = 0;
  int _hm = 0;
  Map<String, dynamic>? _monthStart;
  int? _monthLength;
  String? _error;
  bool _loading = false;
  int? _selectedDay;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initFromToday());
  }

  Future<void> _initFromToday() async {
    final DateTime now = DateTime.now();
    setState(() => _loading = true);
    try {
      final EngineHijriDate hijri = await ref
          .read(engineBridgeProvider)
          .toHijri(now.year, now.month, now.day);
      if (!mounted) {
        return;
      }
      _hy = hijri.hy;
      _hm = hijri.hm;
      _selectedDay = hijri.hd;
      await _loadMonth();
    } catch (Object e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMonth() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await EngineHost.instance.load();
      final EngineBridge bridge = ref.read(engineBridgeProvider);
      final Map<String, int> start = await bridge.fromHijri(_hy, _hm, 1);
      final int length = await bridge.hijriMonthLength(_hy, _hm);
      final EngineHijriDate check = await bridge.toHijri(start['y']!, start['m']!, start['d']!);
      if (!mounted) {
        return;
      }
      setState(() {
        _monthStart = start;
        _monthLength = length;
        _loading = false;
        if (check.hy != _hy || check.hm != _hm) {
          // Round-trip mismatch means the requested month does not exist
          // (day 1 invalid); surface honestly instead of inventing data.
          _error = 'Month $hmName $_hy AH could not be resolved by the engine.';
          _monthStart = null;
        }
      });
    } catch (Object e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  String get hmName {
    const List<String> names = <String>[
      'Muharram', 'Safar', 'Rabi al-Awwal', 'Rabi al-Thani', 'Jumada al-Ula',
      'Jumada al-Akhirah', 'Rajab', 'Shaban', 'Ramadan', 'Shawwal',
      'Dhu al-Qadah', 'Dhu al-Hijjah',
    ];
    return (_hm >= 1 && _hm <= 12) ? names[_hm - 1] : '?';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('$hmName $_hy AH'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Today',
            icon: const Icon(Icons.today),
            onPressed: _initFromToday,
          ),
        ],
      ),
      body: PageBody(
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: _prevMonth,
              ),
              Text('Hijri-first, engine-computed', style: theme.textTheme.bodySmall),
              IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: _nextMonth,
              ),
            ],
          ),
          if (_loading)
            const LoadingView(caption: 'Computing the month in the engine VM')
          else if (_error != null)
            ErrorState(error: _error!, onRetry: _loadMonth)
          else if (_monthStart != null)
            _MonthGrid(
              hy: _hy,
              hm: _hm,
              length: _monthLength!,
              start: _monthStart!,
              selectedDay: _selectedDay,
              onSelect: (int day) => setState(() => _selectedDay = day),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _prevMonth() {
    setState(() {
      _hm -= 1;
      if (_hm < 1) {
        _hm = 12;
        _hy -= 1;
      }
    });
    _loadMonth();
  }

  void _nextMonth() {
    setState(() {
      _hm += 1;
      if (_hm > 12) {
        _hm = 1;
        _hy += 1;
      }
    });
    _loadMonth();
  }
}

class _MonthGrid extends ConsumerWidget {
  const _MonthGrid({
    required this.hy,
    required this.hm,
    required this.length,
    required this.start,
    required this.selectedDay,
    required this.onSelect,
  });

  final int hy;
  final int hm;
  final int length;
  final Map<String, int> start;
  final int? selectedDay;
  final ValueChanged<int> onSelect;

  /// The engine's dayOfWeekIndex is 0=Sunday (measured: 2026-12-02, a
  /// Wednesday, returns index 3), so the column labels start at Sunday.
  static const List<String> _weekdayLabels = <String>[
    'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    // Day 1 weekday index comes from the engine's toHijri of the month start.
    return FutureBuilder<EngineHijriDate>(
      future: ref
          .watch(engineBridgeProvider)
          .toHijri(start['y']!, start['m']!, start['d']!),
      builder: (BuildContext context, AsyncSnapshot<EngineHijriDate> snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final int firstWeekday = snap.data!.dayOfWeekIndex; // 0=Monday per engine
        final int cells = firstWeekday + length;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      '1 ${_MonthGrid.hmNameOf(hm)} $hy AH',
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      '${start['y']}-${start['m'].toString().padLeft(2, '0')}-${start['d'].toString().padLeft(2, '0')} | $length days | source: ${snap.data!.source}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    childAspectRatio: 1.0,
                  ),
                  itemCount: cells,
                  itemBuilder: (BuildContext context, int index) {
                    if (index < firstWeekday) {
                      final int w = index;
                      return Center(
                        child: Text(
                          _weekdayLabels[w],
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      );
                    }
                    final int day = index - firstWeekday + 1;
                    final bool selected = selectedDay == day;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => onSelect(day),
                      child: Container(
                        margin: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: selected
                              ? theme.colorScheme.primary.withValues(alpha: 0.2)
                              : null,
                          border: Border.all(
                            color: theme.colorScheme.outline.withValues(alpha: 0.3),
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Text('$day'),
                      ),
                    );
                  },
                ),
                if (selectedDay != null)
                  _DayDetail(hy: hy, hm: hm, hd: selectedDay!),
              ],
            ),
          ),
        );
      },
    );
  }

  static String hmNameOf(int hm) {
    const List<String> names = <String>[
      'Muharram', 'Safar', 'Rabi al-Awwal', 'Rabi al-Thani', 'Jumada al-Ula',
      'Jumada al-Akhirah', 'Rajab', 'Shaban', 'Ramadan', 'Shawwal',
      'Dhu al-Qadah', 'Dhu al-Hijjah',
    ];
    return (hm >= 1 && hm <= 12) ? names[hm - 1] : '?';
  }
}

class _DayDetail extends StatelessWidget {
  const _DayDetail({required this.hy, required this.hm, required this.hd});

  final int hy;
  final int hm;
  final int hd;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return FutureBuilder<(Map<String, int>, EngineHijriDate)>(
      future: () async {
        final EngineBridge bridge = const EngineBridge();
        final Map<String, int> gregorian = await bridge.fromHijri(hy, hm, hd);
        final EngineHijriDate hijri =
            await bridge.toHijri(gregorian['y']!, gregorian['m']!, gregorian['d']!);
        return (gregorian, hijri);
      }(),
      builder: (BuildContext context,
          AsyncSnapshot<(Map<String, int>, EngineHijriDate)> snap) {
        if (!snap.hasData) {
          return const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final Map<String, int> g = snap.data!.$1;
        final EngineHijriDate h = snap.data!.$2;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Divider(),
              Text(
                '$hd ${_MonthGrid.hmNameOf(hm)} $hy AH | ${h.dayOfWeek}',
                style: theme.textTheme.titleMedium,
              ),
              Text(
                'Gregorian: ${g['y']}-${g['m'].toString().padLeft(2, '0')}-${g['d'].toString().padLeft(2, '0')} | round-trip source: ${h.source}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }
}
