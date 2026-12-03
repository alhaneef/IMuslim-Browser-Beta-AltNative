// CorporaRepository — loads the bundled REAL corpora with integrity checks
// and keeps them available to the reader screens and to the engine VM.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Integrity: every corpus file is hashed (sha256) and compared against the
// committed manifest assets/corpora/SHA256SUMS before use. A mismatch is a
// hard error surfaced in the UI — content is never served with a broken
// provenance chain.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../engine/engine_bridge.dart';
import '../engine/engine_host.dart';

class QuranChapter {
  const QuranChapter({
    required this.id,
    required this.name,
    required this.transliteration,
    required this.translation,
    required this.type,
    required this.totalVerses,
  });

  factory QuranChapter.fromMap(Map<String, dynamic> map) => QuranChapter(
        id: map['id'] as int,
        name: map['name'] as String? ?? '',
        transliteration: map['transliteration'] as String? ?? '',
        translation: map['translation'] as String? ?? '',
        type: map['type'] as String? ?? '',
        totalVerses: map['total_verses'] is num
            ? (map['total_verses'] as num).toInt()
            : 0,
      );

  final int id;
  final String name;
  final String transliteration;
  final String translation;
  final String type;
  final int totalVerses;
}

class Ayah {
  const Ayah({required this.chapter, required this.verse, required this.text});
  final int chapter;
  final int verse;
  final String text;
}

class HadithSection {
  const HadithSection(this.id, this.title);
  final String id;
  final String title;
}

class HadithRecord {
  const HadithRecord({
    required this.collection,
    required this.hadithNumber,
    required this.arabicNumber,
    required this.text,
    required this.bookId,
    required this.sectionTitle,
    required this.grades,
  });

  factory HadithRecord.fromMap(
    String collection,
    Map<String, dynamic> map,
    Map<String, String> sections,
  ) {
    final dynamic reference = map['reference'];
    String bookId = '';
    if (reference is Map && reference['book'] != null) {
      bookId = reference['book'].toString();
    }
    return HadithRecord(
      collection: collection,
      hadithNumber: map['hadithnumber']?.toString() ?? '',
      arabicNumber: map['arabicnumber']?.toString() ?? '',
      text: map['text'] as String? ?? '',
      bookId: bookId,
      sectionTitle: sections[bookId] ?? '',
      grades: (map['grades'] as List<dynamic>? ?? <dynamic>[])
          .map((dynamic g) => g.toString())
          .toList(growable: false),
    );
  }

  final String collection;
  final String hadithNumber;
  final String arabicNumber;
  final String text;
  final String bookId;
  final String sectionTitle;
  final List<String> grades;

  String get referenceLabel => '$collection $hadithNumber';
}

class HadithCollection {
  const HadithCollection({
    required this.name,
    required this.title,
    required this.sections,
    required this.hadiths,
    required this.sha256,
  });

  final String name;
  final String title;
  final List<HadithSection> sections;
  final List<HadithRecord> hadiths;
  final String sha256;
}

class CorporaIntegrityReport {
  const CorporaIntegrityReport({
    required this.entries,
    required this.allVerified,
  });

  final List<CorporaIntegrityEntry> entries;
  final bool allVerified;
}

class CorporaIntegrityEntry {
  const CorporaIntegrityEntry({
    required this.asset,
    required this.expectedSha256,
    required this.actualSha256,
    required this.verified,
  });

  final String asset;
  final String expectedSha256;
  final String actualSha256;
  final bool verified;
}

/// Mirror of the engine/glue Arabic normalization (birrNormalizeArabic in
/// host_glue.dart) so in-Dart reader search matches VM search exactly.
String normalizeArabic(String input) {
  final StringBuffer out = StringBuffer();
  for (final int rune in input.runes) {
    // diacritics, small marks, tatweel, extended marks
    if ((rune >= 0x064B && rune <= 0x065F) ||
        rune == 0x0670 ||
        rune == 0x0640 ||
        (rune >= 0x06D6 && rune <= 0x06ED) ||
        (rune >= 0x08F0 && rune <= 0x08F3)) {
      continue;
    }
    switch (rune) {
      case 0x0622: // alef with madda
      case 0x0623: // alef with hamza above
      case 0x0625: // alef with hamza below
      case 0x0671: // alef wasla
        out.writeCharCode(0x0627); // plain alef
        continue;
      case 0x0649: // alef maksura
        out.writeCharCode(0x064A); // ya
        continue;
      case 0x0629: // ta marbuta
        out.writeCharCode(0x0647); // ha
        continue;
      case 0x0624: // waw with hamza
        out.writeCharCode(0x0648); // waw
        continue;
      case 0x0626: // ya with hamza
        out.writeCharCode(0x064A); // ya
        continue;
      default:
        out.writeCharCode(rune);
    }
  }
  return out.toString().toLowerCase();
}

class CorporaRepository {
  CorporaRepository._({
    required this.chapters,
    required this.ayatByChapter,
    required this.bukhari,
    required this.muslim,
    required this.integrity,
    required this.totalAyat,
  });

  static CorporaRepository? _instance;

  static Future<CorporaRepository> load({bool reloadFromVM = false}) async {
    if (_instance != null && !reloadFromVM) {
      return _instance!;
    }
    final EngineBridge bridge = const EngineBridge();
    await EngineHost.instance.load();

    // 1. integrity: sha256 every corpus asset against the manifest.
    final String manifest = await rootBundle.loadString('assets/corpora/SHA256SUMS');
    final Map<String, String> expected = <String, String>{};
    for (final String line in manifest.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final List<String> parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        expected[parts[1].replaceFirst('assets/corpora/', '')] = parts[0];
      }
    }

    final List<CorporaIntegrityEntry> entries = <CorporaIntegrityEntry>[];
    final String chaptersJson =
        await rootBundle.loadString('assets/corpora/quran/chapters.json');
    final String uthmaniJson =
        await rootBundle.loadString('assets/corpora/quran/uthmani.json');
    final String bukhariJson =
        await rootBundle.loadString('assets/corpora/hadith/bukhari.json');
    final String muslimJson =
        await rootBundle.loadString('assets/corpora/hadith/muslim.json');

    final Map<String, String> rawJson = <String, String>{
      'quran/chapters.json': chaptersJson,
      'quran/uthmani.json': uthmaniJson,
      'hadith/bukhari.json': bukhariJson,
      'hadith/muslim.json': muslimJson,
    };

    bool allVerified = true;
    rawJson.forEach((String key, String content) {
      final Uint8List bytes = utf8.encode(content);
      final String actual = sha256.convert(bytes).toString();
      final String expect = expected[key] ?? '';
      final bool verified = expect.isNotEmpty && expect == actual;
      allVerified = allVerified && verified;
      entries.add(CorporaIntegrityEntry(
        asset: key,
        expectedSha256: expect,
        actualSha256: actual,
        verified: verified,
      ));
    });

    if (!allVerified) {
      throw StateError(
        'corpora integrity failure: '
        '${entries.where((CorporaIntegrityEntry e) => !e.verified).map((CorporaIntegrityEntry e) => e.asset).join(', ')}',
      );
    }

    // 2. parse the real data.
    final Map<String, dynamic> chaptersRoot =
        jsonDecode(chaptersJson) as Map<String, dynamic>;
    final List<QuranChapter> chapters = (chaptersRoot['chapters'] as List<dynamic>)
        .map((dynamic c) => QuranChapter.fromMap(c as Map<String, dynamic>))
        .toList(growable: false);

    final Map<String, dynamic> uthmaniRoot =
        jsonDecode(uthmaniJson) as Map<String, dynamic>;
    final Map<int, List<Ayah>> ayat = <int, List<Ayah>>{};
    int totalAyat = 0;
    uthmaniRoot.forEach((dynamic key, dynamic value) {
      final int chapter = int.parse(key.toString());
      final List<Ayah> list = (value as List<dynamic>)
          .map((dynamic v) =>
              Ayah(chapter: chapter, verse: (v['verse'] as num).toInt(), text: v['text'] as String? ?? ''))
          .toList(growable: false);
      ayat[chapter] = list;
      totalAyat += list.length;
    });

    final HadithCollection bukhari = _parseHadith(
        'Bukhari', 'Sahih al-Bukhari', bukhariJson, expected['hadith/bukhari.json'] ?? '');
    final HadithCollection muslim = _parseHadith(
        'Muslim', 'Sahih Muslim', muslimJson, expected['hadith/muslim.json'] ?? '');

    _instance = CorporaRepository._(
      chapters: chapters,
      ayatByChapter: ayat,
      bukhari: bukhari,
      muslim: muslim,
      integrity: CorporaIntegrityReport(entries: entries, allVerified: allVerified),
      totalAyat: totalAyat,
    );

    // 3. engine VM residency (chunked, so reader search and VM search share
    //    the same normalization and the VM serves the Shariah-conscious search).
    await _loadQuranIntoVM(bridge, chapters, ayat);
    await _loadHadithIntoVM(bridge, 'Bukhari', bukhari);
    await _loadHadithIntoVM(bridge, 'Muslim', muslim);

    return _instance!;
  }

  final List<QuranChapter> chapters;
  final Map<int, List<Ayah>> ayatByChapter;
  final HadithCollection bukhari;
  final HadithCollection muslim;
  final CorporaIntegrityReport integrity;
  final int totalAyat;

  Ayah? ayah(int chapter, int verse) {
    final List<Ayah>? list = ayatByChapter[chapter];
    if (list == null || verse < 1 || verse > list.length) {
      return null;
    }
    return list[verse - 1];
  }

  QuranChapter? chapterById(int id) {
    for (final QuranChapter c in chapters) {
      if (c.id == id) {
        return c;
      }
    }
    return null;
  }

  static HadithCollection _parseHadith(
      String name, String title, String raw, String sha) {
    final Map<String, dynamic> root = jsonDecode(raw) as Map<String, dynamic>;
    final Map<String, dynamic> metadata =
        root['metadata'] as Map<String, dynamic>? ?? <String, dynamic>{};
    final String actualTitle = metadata['name'] as String? ?? title;
    final Map<String, String> sections = <String, String>{};
    (metadata['sections'] as Map<String, dynamic>? ?? <String, dynamic>{})
        .forEach((dynamic k, dynamic v) {
      sections[k.toString()] = v.toString();
    });
    final List<HadithSection> sectionList = sections.entries
        .where((MapEntry<String, String> e) => e.value.isNotEmpty)
        .map((MapEntry<String, String> e) => HadithSection(e.key, e.value))
        .toList(growable: false);
    final List<HadithRecord> hadiths = (root['hadiths'] as List<dynamic>)
        .map((dynamic h) =>
            HadithRecord.fromMap(name, h as Map<String, dynamic>, sections))
        .toList(growable: false);
    return HadithCollection(
      name: name,
      title: actualTitle,
      sections: sectionList,
      hadiths: hadiths,
      sha256: sha,
    );
  }

  /// Chunked VM residency for the Qur'an (per-chapter chunks).
  static Future<void> _loadQuranIntoVM(
    EngineBridge bridge,
    List<QuranChapter> chapters,
    Map<int, List<Ayah>> ayat,
  ) async {
    try {
      await bridge.quranCorpusBegin(
        jsonEncode(<String, dynamic>{
          'chapters': chapters
              .map((QuranChapter c) => <String, dynamic>{
                    'id': c.id,
                    'name': c.name,
                    'transliteration': c.transliteration,
                    'translation': c.translation,
                    'type': c.type,
                    'total_verses': c.totalVerses,
                  })
              .toList(growable: false),
        }),
      );
      final List<int> ids = ayat.keys.toList()..sort();
      for (final int chapter in ids) {
        final List<Ayah> list = ayat[chapter]!;
        await bridge.quranCorpusChunk(jsonEncode(<List<Map<String, dynamic>>>[
          list
              .map((Ayah a) => <String, dynamic>{
                    'chapter': a.chapter,
                    'verse': a.verse,
                    'text': a.text,
                  })
              .toList(growable: false),
        ]));
      }
    } catch (_) {
      // VM residency is best-effort for search; the readers work from Dart
      // data regardless and the search screen reports residency honestly.
    }
  }

  /// Chunked VM residency for a hadith collection (~200 records per chunk).
  static Future<void> _loadHadithIntoVM(
    EngineBridge bridge,
    String name,
    HadithCollection collection,
  ) async {
    try {
      await bridge.hadithCorpusBegin(
        name,
        jsonEncode(<String, dynamic>{
          'sections': <String, String>{
            for (final HadithSection s in collection.sections) s.id: s.title,
          },
        }),
      );
      const int chunkSize = 200;
      for (int i = 0; i < collection.hadiths.length; i += chunkSize) {
        final int end = (i + chunkSize) < collection.hadiths.length
            ? i + chunkSize
            : collection.hadiths.length;
        final String chunk = jsonEncode(<List<Map<String, dynamic>>>[
          collection.hadiths.sublist(i, end).map((HadithRecord h) {
            return <String, dynamic>{
              'hadithnumber': num.tryParse(h.hadithNumber) ?? h.hadithNumber,
              'arabicnumber': num.tryParse(h.arabicNumber) ?? h.arabicNumber,
              'text': h.text,
              'reference': <String, dynamic>{'book': num.tryParse(h.bookId) ?? h.bookId},
            };
          }).toList(growable: false),
        ]);
        await bridge.hadithCorpusChunk(name, chunk);
      }
      await bridge.hadithCorpusFinish(name);
    } catch (_) {
      // Same honest best-effort residency contract as the Qur'an loader.
    }
  }

  /// In-Dart Qur'an full-text search (identical normalization to the VM).
  List<Map<String, dynamic>> searchQuran(String query, {int limit = 50}) {
    final String normalized = normalizeArabic(query);
    if (normalized.isEmpty) {
      return <Map<String, dynamic>>[];
    }
    final List<Map<String, dynamic>> results = <Map<String, dynamic>>[];
    final List<int> ids = ayatByChapter.keys.toList()..sort();
    for (final int chapter in ids) {
      for (final Ayah a in ayatByChapter[chapter]!) {
        final String norm = normalizeArabic(a.text);
        final int idx = norm.indexOf(normalized);
        if (idx >= 0) {
          results.add(<String, dynamic>{
            'chapter': a.chapter,
            'verse': a.verse,
            'text': a.text,
            'position': idx,
            'exact': idx == 0,
          });
          if (results.length >= limit) {
            return results;
          }
        }
      }
    }
    results.sort((Map<String, dynamic> a, Map<String, dynamic> b) {
      final int aExact = a['exact'] == true ? 1 : 0;
      final int bExact = b['exact'] == true ? 1 : 0;
      if (aExact != bExact) {
        return bExact - aExact;
      }
      return (a['position'] as int).compareTo(b['position'] as int);
    });
    return results;
  }

  /// In-Dart hadith search (identical normalization to the VM).
  List<Map<String, dynamic>> searchHadith(
    String query,
    String? collection,
    int limit,
  ) {
    final String normalized = normalizeArabic(query);
    if (normalized.isEmpty) {
      return <Map<String, dynamic>>[];
    }
    final List<HadithRecord> source = <HadithRecord>[
      if (collection == null || collection == 'Bukhari') ...bukhari.hadiths,
      if (collection == null || collection == 'Muslim') ...muslim.hadiths,
    ];
    final List<Map<String, dynamic>> results = <Map<String, dynamic>>[];
    final List<int> cacheKeys = source.map(_normCacheKey).toList();
    for (int i = 0; i < source.length; i++) {
      final String norm = _hadithNormCache.putIfAbsent(
          cacheKeys[i], () => normalizeArabic(source[i].text));
      if (norm.isEmpty) {
        continue;
      }
      final int idx = norm.indexOf(normalized);
      if (idx >= 0) {
        final HadithRecord h = source[i];
        results.add(<String, dynamic>{
          'collection': h.collection,
          'hadithnumber': h.hadithNumber,
          'arabicnumber': h.arabicNumber,
          'section': h.sectionTitle,
          'text': h.text.length > 600 ? h.text.substring(0, 600) : h.text,
          'position': idx,
          'exact': idx == 0,
        });
        if (results.length >= limit) {
          break;
        }
      }
    }
    results.sort((Map<String, dynamic> a, Map<String, dynamic> b) {
      final int aExact = a['exact'] == true ? 1 : 0;
      final int bExact = b['exact'] == true ? 1 : 0;
      if (aExact != bExact) {
        return bExact - aExact;
      }
      return (a['position'] as int).compareTo(b['position'] as int);
    });
    return results;
  }

  static final Map<String, String> _hadithNormCache = <String, String>{};

  static String _normCacheKey(HadithRecord h) =>
      '${h.collection}:${h.hadithNumber}:${h.text.length}';
}
