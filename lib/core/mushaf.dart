// Madani mushaf mapping + city coordinate presets (real published data).
// Bismillah Ar-Rahman Ar-Raheem.
//
// Madani mushaf layout: 604 pages. Page 1 holds Surah al-Fatiha and the
// start of al-Baqarah; from page 2 onward every juz spans exactly 20 pages
// (juz 2 starts on page 22, juz 3 on page 42, ... juz 30 on page 582), the
// last juz running to page 604. The mapping below is the arithmetic derived
// from that published layout and is enforced in test/engine_test.dart.
library;

const int mushafTotalPages = 604;
const int mushafTotalJuz = 30;
const int mushafPagesPerJuz = 20;
const int mushafFirstJuzStartPage = 2;

int pageToJuz(int page) {
  if (page < 1) {
    throw ArgumentError.value(page, 'page', 'page must be >= 1');
  }
  if (page > mushafTotalPages) {
    throw ArgumentError.value(page, 'page', 'page must be <= $mushafTotalPages');
  }
  if (page < mushafFirstJuzStartPage) {
    return 1;
  }
  final int juz = 1 + (page - mushafFirstJuzStartPage) ~/ mushafPagesPerJuz;
  return juz > mushafTotalJuz ? mushafTotalJuz : juz;
}

int juzStartPage(int juz) {
  if (juz < 1 || juz > mushafTotalJuz) {
    throw ArgumentError.value(juz, 'juz', 'juz must be 1..30');
  }
  if (juz == 1) {
    return 1;
  }
  return mushafFirstJuzStartPage + (juz - 1) * mushafPagesPerJuz;
}

/// Cumulative ayat before a chapter (from the bundled chapters.json total
/// verse counts; computed, not hardcoded).
int ayahNumberFromChapterVerse(List<int> chapterVerseCounts, int chapter, int verse) {
  if (chapter < 1 || chapter > chapterVerseCounts.length) {
    throw ArgumentError.value(chapter, 'chapter', 'outside 1..${chapterVerseCounts.length}');
  }
  int before = 0;
  for (int c = 1; c < chapter; c++) {
    before += chapterVerseCounts[c - 1];
  }
  return before + verse;
}

/// Real city coordinates (published values, used by Qibla and Salah setup).
class CityPreset {
  const CityPreset(this.name, this.lat, this.lon, this.timezoneMinutes, this.method);
  final String name;
  final double lat;
  final double lon;
  final int timezoneMinutes;
  final String method;
}

const List<CityPreset> cityPresets = <CityPreset>[
  CityPreset('Makkah', 21.4225, 39.8262, 180, 'Makkah'),
  CityPreset('Madinah', 24.4686, 39.6142, 180, 'Makkah'),
  CityPreset('Lagos', 6.5244, 3.3792, 60, 'MWL'),
  CityPreset('Cairo', 30.0444, 31.2357, 120, 'Egypt'),
  CityPreset('Istanbul', 41.0082, 28.9784, 180, 'Turkey'),
  CityPreset('Dubai', 25.2048, 55.2708, 240, 'Dubai'),
  CityPreset('Doha', 25.2854, 51.5310, 180, 'Qatar'),
  CityPreset('Karachi', 24.8607, 67.0011, 300, 'Karachi'),
  CityPreset('Jakarta', -6.2088, 106.8456, 420, 'Kuwait'),
  CityPreset('Kuala Lumpur', 3.1390, 101.6869, 480, 'Singapore'),
  CityPreset('London', 51.5072, -0.1276, 0, 'MWL'),
  CityPreset('New York', 40.7128, -74.0060, -300, 'ISNA'),
  CityPreset('Toronto', 43.6532, -79.3832, -300, 'ISNA'),
  CityPreset('Moscow', 55.7558, 37.6173, 180, 'MWL'),
  CityPreset('Addis Ababa', 9.0320, 38.7469, 180, 'MWL'),
  CityPreset('Nairobi', -1.2864, 36.8172, 180, 'MWL'),
];
