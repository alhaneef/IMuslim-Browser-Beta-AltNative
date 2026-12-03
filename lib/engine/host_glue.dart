// HostGlue — JavaScript glue installed into the engine VM after the bundle.
// Bismillah Ar-Rahman Ar-Raheem.
//
// This glue:
//  1. wires the host bindings the engine expects from a native host:
//     httpFetch (WHATWG fetch subset over the Dart HttpClient channel),
//     durable storage (Hive channel), now (Dart clock), log (Dart logger);
//  2. implements the page pipeline: fetch via the engine's own fetchDocument
//     (BirrEngine.bfetch), decode bytes per charset, parse with the engine's
//     TreeBuilder, extract title/headings/blocks/links for native rendering;
//  3. hosts the corpus registry + engine-hosted corpus search used by the
//     Shariah-conscious search page (Qur'an + Bukhari + Muslim scan inside
//     the VM, never in a WebView);
//  4. exposes the async-task mailbox (__birrStart / __birrPending) so Dart
//     can drive promise-returning engine calls deterministically.
//
// No WebView, no React, no mock data: everything here operates on the real
// bundled corpora and real network responses.
class HostGlue {
  HostGlue._();

  static const String source = r'''
/* BismiLLAH Ar-Rahman Ar-Raheem. IMuslim Browser Edition B host glue. */
'use strict';

/* ---------------- base64 + text decoding (QuickJS has no atob) ---------- */
function birrBase64Decode(input) {
  var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var clean = String(input).replace(/[\r\n\t =]/g, '');
  var out = new Uint8Array(Math.floor(clean.length / 4) * 3);
  var o = 0;
  var buffer = 0;
  var bits = 0;
  for (var i = 0; i < clean.length; i++) {
    var v = chars.indexOf(clean.charAt(i));
    if (v < 0) { throw new Error('invalid base64 input at index ' + i); }
    buffer = (buffer << 6) | v;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o] = (buffer >> bits) & 0xFF;
      o += 1;
    }
  }
  return out.subarray(0, o);
}

function birrReadByte(bytes, i) {
  return i >= 0 && i < bytes.length ? bytes[i] : -1;
}

function birrUtf8Decode(bytes) {
  var out = '';
  var i = 0;
  while (i < bytes.length) {
    var b0 = bytes[i];
    if (b0 < 0x80) { out += String.fromCharCode(b0); i += 1; continue; }
    if (b0 < 0xC0) { out += '\uFFFD'; i += 1; continue; }
    if (b0 < 0xE0) {
      var b1 = birrReadByte(bytes, i + 1);
      if (b1 < 0x80 || b1 >= 0xC0) { out += '\uFFFD'; i += 1; continue; }
      out += String.fromCharCode(((b0 & 0x1F) << 6) | (b1 & 0x3F));
      i += 2;
      continue;
    }
    if (b0 < 0xF0) {
      var b1 = birrReadByte(bytes, i + 1);
      var b2 = birrReadByte(bytes, i + 2);
      if (b1 < 0x80 || b1 >= 0xC0 || b2 < 0x80 || b2 >= 0xC0) { out += '\uFFFD'; i += 1; continue; }
      out += String.fromCharCode(((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F));
      i += 3;
      continue;
    }
    var b1 = birrReadByte(bytes, i + 1);
    var b2 = birrReadByte(bytes, i + 2);
    var b3 = birrReadByte(bytes, i + 3);
    if (b1 < 0x80 || b1 >= 0xC0 || b2 < 0x80 || b2 >= 0xC0 || b3 < 0x80 || b3 >= 0xC0) {
      out += '\uFFFD';
      i += 1;
      continue;
    }
    var cp = ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F);
    cp -= 0x10000;
    out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
    i += 4;
  }
  return out;
}

function birrLatin1Decode(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i++) { out += String.fromCharCode(bytes[i]); }
  return out;
}

function birrDecodeBody(bytes, contentType) {
  var match = /charset=([\w\-]+)/i.exec(String(contentType || ''));
  var charset = (match && match[1] ? match[1] : 'utf-8').toLowerCase();
  if (charset === 'utf-8' || charset === 'utf8') { return birrUtf8Decode(bytes); }
  if (charset === 'iso-8859-1' || charset === 'latin1' || charset === 'windows-1252' || charset === 'ascii') {
    return birrLatin1Decode(bytes);
  }
  return birrUtf8Decode(bytes);
}

/* ------------------------- host channel access ------------------------- */
globalThis.__birrSend = (function () {
  if (typeof sendMessage === 'function') {
    return function (channel, payload) { return sendMessage(channel, payload); };
  }
  return function (channel) {
    return Promise.reject(new Error('birr host channel "' + channel + '" unavailable in this VM'));
  };
})();

function birrParseHostReply(raw) {
  if (typeof raw === 'string') { return JSON.parse(raw); }
  return raw;
}

globalThis.__birrHostNow = function () {
  return globalThis.__birrSend('birrClock', '{}').then(function (raw) {
    var data = birrParseHostReply(raw);
    return data && typeof data.epochMs === 'number' ? data.epochMs : Date.now();
  }).catch(function () { return Date.now(); });
};

globalThis.__birrHostLog = function (level, message) {
  try {
    globalThis.__birrSend('birrLog', JSON.stringify({ level: String(level || 'info'), message: String(message || '') }));
  } catch (e) { /* logging must never break engine work */ }
  return true;
};

globalThis.__birrKvGet = function (key) {
  return globalThis.__birrSend('birrKv', JSON.stringify({ op: 'get', key: String(key || '') })).then(function (raw) {
    var data = birrParseHostReply(raw);
    return data && data.found ? data.value : null;
  });
};

globalThis.__birrKvSet = function (key, value) {
  return globalThis.__birrSend('birrKv', JSON.stringify({ op: 'set', key: String(key || ''), value: String(value === null || value === undefined ? '' : value) })).then(function () { return true; });
};

/* ------------- WHATWG fetch subset over the Dart transport -------------- */
/* The engine's fetchDocument (BirrEngine.bfetch) drives this fetch per hop:
   redirect policy, method policy, timeouts and body limits stay in the
   engine; the Dart side performs the actual HTTP with platform TLS. */
function BirrHeaderList(pairs) { this.pairs = pairs || []; }
BirrHeaderList.prototype.get = function (name) {
  var lower = String(name).toLowerCase();
  for (var i = 0; i < this.pairs.length; i++) {
    if (String(this.pairs[i][0]).toLowerCase() === lower) { return this.pairs[i][1]; }
  }
  return null;
};
BirrHeaderList.prototype.forEach = function (callback) {
  for (var i = 0; i < this.pairs.length; i++) { callback(this.pairs[i][1], this.pairs[i][0]); }
};

function BirrBodyStream(bytes) {
  this._bytes = bytes;
  this._consumed = false;
}
BirrBodyStream.prototype.getReader = function () {
  var self = this;
  return {
    read: function () {
      if (self._consumed) { return Promise.resolve({ done: true, value: undefined }); }
      self._consumed = true;
      return Promise.resolve({ done: false, value: self._bytes });
    },
    cancel: function () { self._consumed = true; return Promise.resolve(); }
  };
};

globalThis.fetch = function (url, opts) {
  opts = opts || {};
  var request = {
    url: String(url),
    method: opts.method || 'GET',
    headers: opts.headers || {},
    body: opts.body ? String(opts.body) : null
  };
  return globalThis.__birrSend('birrHttp', JSON.stringify(request)).then(function (raw) {
    var data = birrParseHostReply(raw);
    if (!data || data.error) {
      throw new Error((data && data.message) ? data.message : 'host transport failed');
    }
    var bytes = birrBase64Decode(data.bodyBase64 || '');
    return {
      status: data.status || 0,
      statusText: data.statusText || '',
      url: data.finalUrl || String(url),
      headers: new BirrHeaderList(data.headers || []),
      body: new BirrBodyStream(bytes),
      arrayBuffer: function () {
        var ab = new ArrayBuffer(bytes.length);
        var view = new Uint8Array(ab);
        for (var i = 0; i < bytes.length; i++) { view[i] = bytes[i]; }
        return Promise.resolve(ab);
      }
    };
  });
};

/* ------------------------- page pipeline -------------------------------- */
globalThis.__birrPage = { current: null };

function birrCollapse(text) {
  return String(text).replace(/[\t\n\r\f\v ]+/g, ' ').trim();
}

var BIRR_SKIP_TAGS = { head: 1, style: 1, script: 1, noscript: 1, template: 1, svg: 1 };
var BIRR_BLOCK_TAGS = { p: 1, li: 1, blockquote: 1, pre: 1, h1: 1, h2: 1, h3: 1, h4: 1, h5: 1, h6: 1, dd: 1, dt: 1, figcaption: 1, td: 1, th: 1 };
var BIRR_HEADING_TAGS = { h1: 2, h2: 3, h3: 4, h4: 5, h5: 6, h6: 7 };
var BIRR_LIST_TAGS = { ul: 1, ol: 1 };

function birrIsElement(node) { return node && node.kind === 1 && node.ns === ''; }
function birrIsText(node) { return node && node.kind === 2; }

function birrAttr(node, local) {
  if (!birrIsElement(node)) { return null; }
  for (var i = 0; i < node.attrs.length; i++) {
    if (node.attrs[i].local === local) { return node.attrs[i].value; }
  }
  return null;
}

function birrChildElement(node, name) {
  if (!node) { return null; }
  for (var i = 0; i < node.children.length; i++) {
    var child = node.children[i];
    if (birrIsElement(child) && child.name === name) { return child; }
  }
  return null;
}

function birrCollectText(node, skipTags) {
  if (!node) { return ''; }
  if (birrIsText(node)) { return node.data; }
  if (birrIsElement(node)) {
    if (skipTags && skipTags[node.name]) { return ''; }
    if (node.tmplContent) { return birrCollectText(node.tmplContent, skipTags); }
    var out = '';
    for (var i = 0; i < node.children.length; i++) { out += birrCollectText(node.children[i], skipTags); }
    return out;
  }
  return '';
}

function birrWalkBlocks(node, ctx, listType) {
  if (!node) { return; }
  if (birrIsText(node)) { return; }
  if (!birrIsElement(node)) {
    for (var c = 0; c < node.children.length; c++) { birrWalkBlocks(node.children[c], ctx, listType); }
    return;
  }
  var name = node.name;
  if (BIRR_SKIP_TAGS[name]) { return; }
  if (node.tmplContent) { birrWalkBlocks(node.tmplContent, ctx, listType); }
  if (name === 'a' && birrAttr(node, 'href') !== null) {
    var href = birrAttr(node, 'href');
    try {
      var parsed = BirrEngine.parseUrl(href, ctx.baseUrl);
      var absolute = BirrEngine.serializeUrl(parsed);
      var linkText = birrCollapse(birrCollectText(node, BIRR_SKIP_TAGS));
      if (absolute && ctx.links.length < 500) { ctx.links.push({ href: absolute, text: linkText }); }
    } catch (e) { /* unresolvable href: skip honestly */ }
  }
  if (BIRR_HEADING_TAGS[name]) {
    var headingText = birrCollapse(birrCollectText(node, BIRR_SKIP_TAGS));
    if (headingText) { ctx.headings.push({ level: BIRR_HEADING_TAGS[name] - 1, text: headingText }); }
    for (var h = 0; h < node.children.length; h++) { birrWalkBlocks(node.children[h], ctx, listType); }
    return;
  }
  if (BIRR_BLOCK_TAGS[name]) {
    var blockText = birrCollapse(birrCollectText(node, BIRR_SKIP_TAGS));
    if (blockText && ctx.blocks.length < 2000) {
      ctx.blocks.push({ type: name === 'li' ? 'listItem' : (name === 'blockquote' ? 'quote' : (name === 'pre' ? 'code' : 'paragraph')), listType: name === 'li' ? (listType || 'ul') : null, text: blockText });
    }
    for (var b = 0; b < node.children.length; b++) { birrWalkBlocks(node.children[b], ctx, listType); }
    return;
  }
  var nextList = BIRR_LIST_TAGS[name] ? name : listType;
  for (var i = 0; i < node.children.length; i++) { birrWalkBlocks(node.children[i], ctx, nextList); }
}

function birrExtractDom(html, baseUrl) {
  var parsed = BirrEngine.TreeBuilder.parse(String(html), { scripting: true });
  var doc = parsed.doc;
  var htmlEl = birrChildElement(doc, 'html');
  var headEl = birrChildElement(htmlEl, 'head');
  var bodyEl = birrChildElement(htmlEl, 'body');
  var titleEl = birrChildElement(headEl, 'title');
  var ctx = { baseUrl: String(baseUrl || ''), headings: [], blocks: [], links: [] };
  birrWalkBlocks(bodyEl, ctx, null);
  var dir = birrAttr(htmlEl, 'dir') || birrAttr(bodyEl, 'dir') || 'ltr';
  var lang = birrAttr(htmlEl, 'lang') || '';
  if (dir !== 'rtl' && lang && lang.toLowerCase().indexOf('ar') === 0) { dir = 'rtl'; }
  return {
    title: titleEl ? birrCollapse(birrCollectText(titleEl, null)) : '',
    dir: dir,
    lang: lang,
    headings: ctx.headings,
    blocks: ctx.blocks,
    links: ctx.links,
    parseErrors: parsed.errors.length
  };
}

globalThis.__birrPageExtract = function (html, baseUrl) {
  return birrExtractDom(html, String(baseUrl || ''));
};

globalThis.__birrPageFetch = function (arg) {
  var url = String(arg && arg.url ? arg.url : '');
  return BirrEngine.bfetch(url, { timeoutMs: 20000, maxBodyBytes: 5242880 }).then(function (res) {
    var contentType = res.headers && res.headers['content-type'] ? res.headers['content-type'] : '';
    var html = birrDecodeBody(res.body, contentType);
    var page = birrExtractDom(html, res.finalUrl || url);
    page.url = url;
    page.finalUrl = res.finalUrl || url;
    page.status = res.status;
    page.contentType = contentType;
    page.redirected = !!res.redirected;
    page.error = null;
    globalThis.__birrPage.current = page;
    return JSON.stringify(page);
  }).catch(function (err) {
    var page = {
      url: url, finalUrl: url, status: 0, contentType: '', redirected: false,
      title: '', dir: 'ltr', lang: '', headings: [], blocks: [], links: [], parseErrors: 0,
      error: (err && err.message) ? err.message : String(err)
    };
    globalThis.__birrPage.current = page;
    return JSON.stringify(page);
  });
};

/* ------------------------- URL helpers ---------------------------------- */
globalThis.__birrParseUrl = function (input) {
  return BirrEngine.parseUrl(String(input));
};

globalThis.__birrResolveUrl = function (arg) {
  var parsed = BirrEngine.parseUrl(String(arg.href), String(arg.base || ''));
  return BirrEngine.serializeUrl(parsed);
};

/* --------------------- engine-hosted corpus search ---------------------- */
globalThis.__birrCorpora = { quran: null, hadith: {} };

globalThis.__birrLoadQuran = function (chaptersJson, ayatJson) {
  var chapters = JSON.parse(chaptersJson).chapters;
  var ayat = JSON.parse(ayatJson);
  var flat = [];
  var keys = Object.keys(ayat);
  keys.sort(function (a, b) { return Number(a) - Number(b); });
  for (var k = 0; k < keys.length; k++) {
    var list = ayat[keys[k]];
    for (var i = 0; i < list.length; i++) { flat.push(list[i]); }
  }
  globalThis.__birrCorpora.quran = { chapters: chapters, ayat: flat };
  return flat.length;
};

/* Chunked Qur'an residency (used by the Dart corpus repository so no single
   eval exceeds QuickJS source-size limits). */
globalThis.__birrQuranBegin = function (chaptersJson) {
  var chapters = JSON.parse(chaptersJson).chapters;
  globalThis.__birrCorpora.quran = { chapters: chapters, ayat: [] };
  return chapters.length;
};

globalThis.__birrQuranChunk = function (ayatJson) {
  var q = globalThis.__birrCorpora.quran;
  if (!q) { return -1; }
  var list = JSON.parse(ayatJson);
  for (var i = 0; i < list.length; i++) { q.ayat.push(list[i]); }
  return q.ayat.length;
};

globalThis.__birrHadithBegin = function (name, metadataJson) {
  var metadata = JSON.parse(metadataJson);
  globalThis.__birrCorpora.hadith[String(name)] = { name: String(name), sections: metadata.sections || {}, hadiths: [], done: false };
  return true;
};

globalThis.__birrHadithChunk = function (name, chunkJson) {
  var collection = globalThis.__birrCorpora.hadith[String(name)];
  if (!collection) { return 0; }
  var chunk = JSON.parse(chunkJson);
  for (var i = 0; i < chunk.length; i++) { collection.hadiths.push(chunk[i]); }
  return collection.hadiths.length;
};

globalThis.__birrHadithFinish = function (name) {
  var collection = globalThis.__birrCorpora.hadith[String(name)];
  if (!collection) { return 0; }
  collection.done = true;
  return collection.hadiths.length;
};

globalThis.__birrCorpusState = function () {
  var hadithNames = Object.keys(globalThis.__birrCorpora.hadith);
  var hadith = [];
  for (var i = 0; i < hadithNames.length; i++) {
    var collection = globalThis.__birrCorpora.hadith[hadithNames[i]];
    hadith.push({ name: collection.name, hadiths: collection.hadiths.length, done: collection.done });
  }
  return { quran: globalThis.__birrCorpora.quran ? globalThis.__birrCorpora.quran.ayat.length : 0, hadith: hadith };
};

function birrNormalizeArabic(text) {
  return String(text)
    .replace(/[\u064B-\u065F\u0670\u0640\u06D6-\u06ED\u08F0-\u08F3]/g, '')
    .replace(/[\u0622\u0623\u0625\u0671]/g, '\u0627')
    .replace(/\u0649/g, '\u064A')
    .replace(/\u0629/g, '\u0647')
    .replace(/\u0624/g, '\u0648')
    .replace(/\u0626/g, '\u064A')
    .toLowerCase();
}

globalThis.__birrCorpusSearch = function (query, limit) {
  var started = Date.now();
  var normalized = birrNormalizeArabic(query);
  var max = typeof limit === 'number' && limit > 0 ? Math.min(limit, 200) : 50;
  var result = {
    query: String(query || ''),
    normalized: normalized,
    tookMs: 0,
    quran: [],
    hadith: [],
    loaded: globalThis.__birrCorpusState(),
    truncated: false
  };
  if (normalized.length === 0) { result.tookMs = Date.now() - started; return JSON.stringify(result); }
  var quran = globalThis.__birrCorpora.quran;
  if (quran) {
    for (var i = 0; i < quran.ayat.length; i++) {
      var ayah = quran.ayat[i];
      var norm = birrNormalizeArabic(ayah.text);
      var idx = norm.indexOf(normalized);
      if (idx >= 0) {
        result.quran.push({ chapter: ayah.chapter, verse: ayah.verse, text: ayah.text, position: idx, exact: idx === 0 });
        if (result.quran.length >= max) { result.truncated = true; break; }
      }
    }
    result.quran.sort(function (a, b) { return (b.exact - a.exact) || (a.position - b.position); });
    if (result.quran.length > max) { result.quran.length = max; }
  }
  var collectionNames = Object.keys(globalThis.__birrCorpora.hadith);
  for (var c = 0; c < collectionNames.length; c++) {
    var collection = globalThis.__birrCorpora.hadith[collectionNames[c]];
    for (var h = 0; h < collection.hadiths.length; h++) {
      var record = collection.hadiths[h];
      var normHadith = birrNormalizeArabic(record.text || '');
      if (normHadith.length === 0) { continue; }
      var idxHadith = normHadith.indexOf(normalized);
      if (idxHadith >= 0) {
        var bookId = record.reference && record.reference.book !== undefined && record.reference.book !== null ? record.reference.book : null;
        var section = bookId !== null && collection.sections[String(bookId)] ? collection.sections[String(bookId)] : '';
        result.hadith.push({
          collection: collection.name,
          hadithnumber: String(record.hadithnumber),
          arabicnumber: record.arabicnumber !== undefined && record.arabicnumber !== null ? String(record.arabicnumber) : null,
          sectionId: bookId,
          section: section,
          text: String(record.text || '').slice(0, 600),
          position: idxHadith,
          exact: idxHadith === 0
        });
        if (result.hadith.length >= max) { result.truncated = true; break; }
      }
    }
    result.hadith.sort(function (a, b) { return (b.exact - a.exact) || (a.position - b.position); });
    if (result.hadith.length > max) { result.hadith.length = max; }
  }
  result.tookMs = Date.now() - started;
  return JSON.stringify(result);
};

/* ------------------- intl: hijri / salah / qibla / shape ----------------- */
/* These bridges expose the engine's BIntl algorithms to Dart through the
   JSON bridge. computeSalahTimes can legitimately return NaN minutes for
   polar events; JSON.stringify maps NaN to null and the Dart bridge maps
   null back to an undefined (absent) prayer time. No reimplementation in
   Dart of any of these algorithms happens for browsing or app flows. */
globalThis.__birrToHijri = function (arg) {
  return BirrEngine.toHijri({ y: arg.y | 0, m: arg.m | 0, d: arg.d | 0 });
};

globalThis.__birrFromHijri = function (arg) {
  return BirrEngine.fromHijri(arg.hy | 0, arg.hm | 0, arg.hd | 0);
};

globalThis.__birrHijriMonthLength = function (arg) {
  return BirrEngine.hijriMonthLength(arg.hy | 0, arg.hm | 0);
};

globalThis.__birrUmmAlQuraRange = function () {
  return BirrEngine.ummAlQuraGregorianRange();
};

globalThis.__birrComputeSalahTimes = function (arg) {
  return BirrEngine.computeSalahTimes(arg);
};

globalThis.__birrComputeWithIqamah = function (arg) {
  return BirrEngine.computeWithIqamah(arg.input, arg.iqamah);
};

globalThis.__birrQiblaBearing = function (arg) {
  return BirrEngine.qiblaBearing(arg.lat, arg.lon);
};

globalThis.__birrQiblaBearingMagnetic = function (arg) {
  return BirrEngine.qiblaBearingMagnetic(arg.lat, arg.lon, arg.declinationDeg);
};

globalThis.__birrShapeArabic = function (text) {
  return BirrEngine.shapeArabic(String(text));
};

/* ----------------------- async task mailbox ----------------------------- */
globalThis.__birrPending = {};

globalThis.__birrStart = function (id, fnName, argJson) {
  globalThis.__birrPending[id] = { status: 'pending', result: '', error: '' };
  var fn = globalThis[fnName];
  var arg = null;
  try { arg = argJson === null ? null : JSON.parse(argJson); } catch (e) {
    globalThis.__birrPending[id] = { status: 'error', result: '', error: 'bad task arg JSON: ' + e.message };
    return false;
  }
  if (typeof fn !== 'function') {
    globalThis.__birrPending[id] = { status: 'error', result: '', error: 'unknown engine task: ' + fnName };
    return false;
  }
  Promise.resolve().then(function () { return fn(arg); }).then(function (value) {
    globalThis.__birrPending[id] = {
      status: 'done',
      result: typeof value === 'string' ? value : JSON.stringify(value),
      error: ''
    };
  }).catch(function (err) {
    globalThis.__birrPending[id] = {
      status: 'error', result: '',
      error: (err && err.message) ? err.message : String(err)
    };
  });
  return true;
};

globalThis.__birrPendingState = function (id) {
  var state = globalThis.__birrPending[id];
  if (!state) { return { status: 'missing', result: '', error: 'no such task' }; }
  return state;
};

globalThis.__birrEngineInfo = function () {
  return {
    name: BirrEngine.ENGINE_NAME,
    version: BirrEngine.ENGINE_VERSION,
    exports: Object.keys(BirrEngine).length,
    vm: (typeof QuickJS !== 'undefined') ? 'quickjs' : ((typeof jsc !== 'undefined') ? 'javascriptcore' : 'js-engine')
  };
};

true;
''';
}
