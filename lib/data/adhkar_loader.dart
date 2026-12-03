// AdhkarLoader — loads the bundled authentic adhkar sets (real texts with
// citations, shipped as assets). Bismillah Ar-Rahman Ar-Raheem.
//
// The bundled JSON carries transliteration + translation + source citation
// per item and, where applicable, a corpusRef into the bundled Qur'an
// corpora so the Arabic can be shown from the real Uthmani text. Items whose
// Arabic source is a hadith outside the bundled collections are shown with
// their transliteration/translation and full citation only — never a guessed
// or invented Arabic text.
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'corpora_repository.dart';

class AdhkarItem {
  const AdhkarItem({
    required this.id,
    required this.transliteration,
    required this.translation,
    required this.source,
    required this.count,
    this.corpusRef,
  });

  factory AdhkarItem.fromMap(Map<String, dynamic> map) {
    final dynamic ref = map['corpusRef'];
    return AdhkarItem(
      id: map['id'] as String? ?? '',
      transliteration: map['transliteration'] as String? ?? '',
      translation: map['translation'] as String? ?? '',
      source: map['source'] as String? ?? '',
      count: map['count'] is num ? (map['count'] as num).toInt() : 1,
      corpusRef: ref is Map<String, dynamic>
          ? <String, dynamic>{for (final MapEntry<String, dynamic> e in ref.entries) e.key: e.value}
          : null,
    );
  }

  final String id;
  final String transliteration;
  final String translation;
  final String source;
  final int count;
  final Map<String, dynamic>? corpusRef;
}

class AdhkarSet {
  const AdhkarSet({
    required this.setId,
    required this.title,
    required this.titleAr,
    required this.sourceNote,
    required this.items,
  });

  final String setId;
  final String title;
  final String titleAr;
  final String sourceNote;
  final List<AdhkarItem> items;
}

class AdhkarLoader {
  const AdhkarLoader();

  Future<AdhkarSet> loadMorning() => _load('assets/adhkar/morning.json');
  Future<AdhkarSet> loadEvening() => _load('assets/adhkar/evening.json');

  Future<AdhkarSet> _load(String asset) async {
    final Map<String, dynamic> root =
        jsonDecode(await rootBundle.loadString(asset)) as Map<String, dynamic>;
    return AdhkarSet(
      setId: root['set'] as String? ?? '',
      title: root['title'] as String? ?? '',
      titleAr: root['titleAr'] as String? ?? '',
      sourceNote: root['sourceNote'] as String? ?? '',
      items: (root['items'] as List<dynamic>)
          .map((dynamic i) => AdhkarItem.fromMap(i as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  /// Resolves an item's corpusRef against the real bundled corpora.
  /// Returns the real Arabic text, or null when the reference is outside the
  /// bundled corpora (honest empty instead of invented text).
  String? resolveCorpusArabic(
    CorporaRepository corpora,
    Map<String, dynamic>? corpusRef,
  ) {
    if (corpusRef == null || corpusRef['type'] != 'quran') {
      return null;
    }
    final int chapter = corpusRef['chapter'] is num ? (corpusRef['chapter'] as num).toInt() : 0;
    final int verse = corpusRef['verse'] is num ? (corpusRef['verse'] as num).toInt() : 0;
    if (chapter < 1 || chapter > 114) {
      return null;
    }
    final StringBuffer buffer = StringBuffer();
    if (verse == 0) {
      // whole-surah reference (e.g., the mu'awwidhat)
      final List<Ayah>? list = corpora.ayatByChapter[chapter];
      if (list == null) {
        return null;
      }
      for (int i = 0; i < list.length; i++) {
        if (i > 0) {
          buffer.write(' ');
        }
        buffer.write(list[i].text);
      }
      return buffer.toString();
    }
    final Ayah? ayah = corpora.ayah(chapter, verse);
    return ayah?.text;
  }
}
