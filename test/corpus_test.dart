// Corpus tests — REAL bundled data, sha256-provenance, honest counts.
// Bismillah Ar-Rahman Ar-Raheem.
//
// CI-run: these tests execute in GitHub Actions with `flutter test` (pinned
// Flutter 3.24.0). The authoring sandbox has no Flutter SDK; every claim they
// verify is measured there, not locally. Measured ground truth (python, from
// the committed files):
//   Qur'an: 114 surahs, 6236 ayat, per-chapter counts match chapters.json.
//   Bukhari: 7589 records / 98 sections; Muslim: 7563 records / 57 sections.
//   Adhkar: morning 16 items (241 total counts), evening 18 items (245).
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

import 'package:imuslim_browser/data/corpora_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> asset(String path) => rootBundle.loadString(path);

  test('Quran corpus: exactly 114 surahs from the real chapters.json', () async {
    final Map<String, dynamic> root =
        jsonDecode(await asset('assets/corpora/quran/chapters.json')) as Map<String, dynamic>;
    final List<dynamic> chapters = root['chapters'] as List<dynamic>;
    expect(chapters.length, 114, reason: 'the real mushaf has 114 surahs');
    expect((chapters.first as Map<String, dynamic>)['id'], 1);
    expect((chapters.first as Map<String, dynamic>)['transliteration'], 'Al-Faatiha');
    expect((chapters.last as Map<String, dynamic>)['id'], 114);
    expect((chapters.last as Map<String, dynamic>)['transliteration'], 'An-Naas');
  });

  test('Quran corpus: 6236 ayat, per-chapter counts match chapters.json', () async {
    final Map<String, dynamic> chaptersRoot =
        jsonDecode(await asset('assets/corpora/quran/chapters.json')) as Map<String, dynamic>;
    final Map<String, dynamic> uthmani =
        jsonDecode(await asset('assets/corpora/quran/uthmani.json')) as Map<String, dynamic>;
    expect(uthmani.length, 114, reason: 'the Uthmani text covers all 114 surahs');
    int total = 0;
    for (final dynamic c in chaptersRoot['chapters'] as List<dynamic>) {
      final Map<String, dynamic> chapter = c as Map<String, dynamic>;
      final String key = (chapter['id'] as int).toString();
      final List<dynamic> ayat = uthmani[key] as List<dynamic>;
      expect(ayat.length, chapter['total_verses'],
          reason: 'surah ${chapter['id']} (${chapter['transliteration']})');
      total += ayat.length;
    }
    expect(total, 6236, reason: 'the real Uthmani text has 6236 ayat');
    // Known surah sizes from the real file (measured, not invented).
    expect((uthmani['1'] as List<dynamic>).length, 7); // al-Fatiha
    expect((uthmani['2'] as List<dynamic>).length, 286); // al-Baqarah
    expect((uthmani['114'] as List<dynamic>).length, 6); // an-Nas
    final Map<String, dynamic> fatiha1 =
        (uthmani['1'] as List<dynamic>).first as Map<String, dynamic>;
    expect(fatiha1['verse'], 1);
    expect(fatiha1['text'], isNotEmpty);
  });

  test('Hadith corpora: real Bukhari/Muslim record counts and sections', () async {
    final Map<String, dynamic> bukhari =
        jsonDecode(await asset('assets/corpora/hadith/bukhari.json')) as Map<String, dynamic>;
    final Map<String, dynamic> muslim =
        jsonDecode(await asset('assets/corpora/hadith/muslim.json')) as Map<String, dynamic>;
    expect(bukhari['metadata']['name'], 'Sahih al Bukhari');
    expect(muslim['metadata']['name'], 'Sahih Muslim');
    final List<dynamic> bukhariHadiths = bukhari['hadiths'] as List<dynamic>;
    final List<dynamic> muslimHadiths = muslim['hadiths'] as List<dynamic>;
    expect(bukhariHadiths.length, 7589, reason: 'measured from the committed file');
    expect(muslimHadiths.length, 7563, reason: 'measured from the committed file');
    expect((bukhari['metadata']['sections'] as Map<String, dynamic>).length, 98);
    expect((muslim['metadata']['sections'] as Map<String, dynamic>).length, 57);
    // Every record carries a unique hadithnumber (measured).
    final Set<String> bukhariIds =
        bukhariHadiths.map((dynamic h) => (h as Map<String, dynamic>)['hadithnumber'].toString()).toSet();
    final Set<String> muslimIds =
        muslimHadiths.map((dynamic h) => (h as Map<String, dynamic>)['hadithnumber'].toString()).toSet();
    expect(bukhariIds.length, bukhariHadiths.length);
    expect(muslimIds.length, muslimHadiths.length);
    // Honesty ledger: some committed records have empty text fields (they are
    // skipped by search, never padded with invented content).
    final int bukhariEmpty = bukhariHadiths
        .where((dynamic h) => ((h as Map<String, dynamic>)['text'] as String?)!.trim().isEmpty)
        .length;
    final int muslimEmpty = muslimHadiths
        .where((dynamic h) => ((h as Map<String, dynamic>)['text'] as String?)!.trim().isEmpty)
        .length;
    expect(bukhariEmpty, 9, reason: 'honest empty records are kept, not faked');
    expect(muslimEmpty, 203, reason: 'honest empty records are kept, not faked');
  });

  test('Corpora manifest: every committed corpus file matches its sha256', () async {
    final String manifest = await asset('assets/corpora/SHA256SUMS');
    final Map<String, String> expected = <String, String>{};
    for (final String line in manifest.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final List<String> parts = trimmed.split(RegExp(r'\s+'));
      expected[parts[1]] = parts[0];
    }
    expect(expected.keys, containsAll(<String>[
      'assets/corpora/quran/chapters.json',
      'assets/corpora/quran/uthmani.json',
      'assets/corpora/hadith/bukhari.json',
      'assets/corpora/hadith/muslim.json',
    ]));
    for (final MapEntry<String, String> e in expected.entries) {
      final String bytes = await asset(e.key);
      expect(sha256.convert(utf8.encode(bytes)).toString(), e.value,
          reason: '$e.key must match the committed manifest');
    }
  });

  test('Adhkar sets: authentic structure with citations and counts', () async {
    final Map<String, dynamic> morning =
        jsonDecode(await asset('assets/adhkar/morning.json')) as Map<String, dynamic>;
    final Map<String, dynamic> evening =
        jsonDecode(await asset('assets/adhkar/evening.json')) as Map<String, dynamic>;
    expect(morning['set'], 'morning');
    expect(evening['set'], 'evening');
    final List<dynamic> morningItems = morning['items'] as List<dynamic>;
    final List<dynamic> eveningItems = evening['items'] as List<dynamic>;
    expect(morningItems.length, 16);
    expect(eveningItems.length, 18);
    int morningTotal = 0;
    for (final dynamic i in morningItems) {
      final Map<String, dynamic> item = i as Map<String, dynamic>;
      expect(item['id'], isNotEmpty);
      expect(item['source'], isNotEmpty, reason: 'every adhkar item cites its source');
      expect(item['transliteration'] ?? item['translation'], isNotEmpty);
      expect(item['count'], greaterThanOrEqualTo(1));
      morningTotal += item['count'] as int;
    }
    int eveningTotal = 0;
    for (final dynamic i in eveningItems) {
      final Map<String, dynamic> item = i as Map<String, dynamic>;
      expect(item['id'], isNotEmpty);
      expect(item['source'], isNotEmpty);
      expect(item['count'], greaterThanOrEqualTo(1));
      eveningTotal += item['count'] as int;
    }
    expect(morningTotal, 241, reason: 'measured sum of morning counts');
    expect(eveningTotal, 245, reason: 'measured sum of evening counts');
    // corpusRef entries point only into the bundled Qur'an corpus.
    for (final Map<String, dynamic> set in <Map<String, dynamic>>[morning, evening]) {
      for (final dynamic i in set['items'] as List<dynamic>) {
        final dynamic ref = (i as Map<String, dynamic>)['corpusRef'];
        if (ref != null) {
          expect(ref['type'], 'quran');
          final int chapter = ref['chapter'] as int;
          expect(chapter, inInclusiveRange(1, 114));
        }
      }
    }
  });

  test('Arabic normalization twin: folds diacritics, tatweel and hamza forms',
      () async {
    // The in-Dart twin must match the VM's birrNormalizeArabic exactly.
    expect(normalizeArabic('ٱلْحَمْدُ لِلَّهِ'), contains('الحمد'));
    expect(normalizeArabic('ٱلْحَمْدُ لِلَّهِ').contains(RegExp(r'[\u064B-\u065F\u0640]')), isFalse,
        reason: 'diacritics and tatweel are stripped');
    expect(normalizeArabic('أَعُوذُ'), startsWith('اعوذ'), reason: 'alef-hamza folds to alef');
    expect(normalizeArabic('مِنَ ٱلشَّيْطَٰنِ'), contains('الشيطان'));
    expect(normalizeArabic('رَبِّ'), isNot(contains('\u064B')), reason: 'no small marks remain');
  });

  test('HadithRecord parsing twin: sections resolve and labels render', () async {
    final Map<String, dynamic> bukhari =
        jsonDecode(await asset('assets/corpora/hadith/bukhari.json')) as Map<String, dynamic>;
    final Map<String, dynamic> metadata =
        bukhari['metadata'] as Map<String, dynamic>;
    final Map<String, String> sections = <String, String>{
      for (final MapEntry<String, dynamic> e
          in (metadata['sections'] as Map<String, dynamic>).entries)
        e.key: e.value.toString(),
    };
    final List<dynamic> hadiths = bukhari['hadiths'] as List<dynamic>;
    final HadithRecord first = HadithRecord.fromMap(
        'Bukhari', hadiths.first as Map<String, dynamic>, sections);
    expect(first.collection, 'Bukhari');
    expect(first.hadithNumber, isNotEmpty);
    expect(first.referenceLabel, 'Bukhari ${first.hadithNumber}');
  });
}
