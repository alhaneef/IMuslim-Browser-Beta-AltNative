/**
 * AltJson.kt — the desktop shell's own minimal JSON reader/writer.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Written fresh for this shell (no third-party JSON dependency, no other
 * edition's code). Supports exactly RFC 8259's grammar as needed by the
 * NativeDOM patch protocol and the host bridge:
 *   - values: object (LinkedHashMap), array (ArrayList), string, number
 *     (Long when integral, Double otherwise), boolean, null
 *   - parse(): strict recursive descent; throws AltJsonException with position
 *   - write()/quote(): escapes control characters, quotes and backslashes so
 *     Arabic ayat and URL payloads survive byte-exact
 */
package com.imuslim.alt.desktop

class AltJsonException(message: String) : Exception(message)

object AltJson {

    // ------------------------------------------------------------------
    // Parsing
    // ------------------------------------------------------------------

    fun parse(text: String): Any? {
        val cursor = Parser(text)
        cursor.skipWhitespace()
        val value = cursor.readValue()
        cursor.skipWhitespace()
        if (!cursor.atEnd()) {
            throw AltJsonException("trailing content at offset ${cursor.pos}")
        }
        return value
    }

    fun parseObject(text: String): Map<String, Any?> {
        val value = parse(text)
        return value as? Map<String, Any?>
            ?: throw AltJsonException("expected a JSON object, got ${typeName(value)}")
    }

    fun parseArray(text: String): List<Any?> {
        val value = parse(text)
        return value as? List<Any?>
            ?: throw AltJsonException("expected a JSON array, got ${typeName(value)}")
    }

    private class Parser(private val text: String) {
        var pos = 0

        fun atEnd(): Boolean = pos >= text.length

        fun skipWhitespace() {
            while (pos < text.length) {
                val c = text[pos]
                if (c == ' ' || c == '\t' || c == '\n' || c == '\r') pos += 1 else break
            }
        }

        fun readValue(): Any? {
            if (atEnd()) throw AltJsonException("unexpected end of input")
            return when (val c = text[pos]) {
                '{' -> readObject()
                '[' -> readArray()
                '"' -> readString()
                't' -> readLiteral("true", true)
                'f' -> readLiteral("false", false)
                'n' -> readLiteral("null", null)
                else -> {
                    if (c == '-' || (c in '0'..'9')) readNumber()
                    else throw AltJsonException("unexpected character '$c' at offset $pos")
                }
            }
        }

        private fun readObject(): Map<String, Any?> {
            expect('{')
            val result = LinkedHashMap<String, Any?>()
            skipWhitespace()
            if (peek() == '}') {
                pos += 1
                return result
            }
            while (true) {
                skipWhitespace()
                val key = readString()
                skipWhitespace()
                expect(':')
                skipWhitespace()
                result[key] = readValue()
                skipWhitespace()
                when (peek()) {
                    ',' -> {
                        pos += 1
                        continue
                    }
                    '}' -> {
                        pos += 1
                        return result
                    }
                    else -> throw AltJsonException("expected ',' or '}' at offset $pos")
                }
            }
        }

        private fun readArray(): List<Any?> {
            expect('[')
            val result = ArrayList<Any?>()
            skipWhitespace()
            if (peek() == ']') {
                pos += 1
                return result
            }
            while (true) {
                skipWhitespace()
                result.add(readValue())
                skipWhitespace()
                when (peek()) {
                    ',' -> {
                        pos += 1
                        continue
                    }
                    ']' -> {
                        pos += 1
                        return result
                    }
                    else -> throw AltJsonException("expected ',' or ']' at offset $pos")
                }
            }
        }

        private fun readString(): String {
            expect('"')
            val builder = StringBuilder()
            while (true) {
                if (atEnd()) throw AltJsonException("unterminated string at offset $pos")
                val c = text[pos]
                pos += 1
                when (c) {
                    '"' -> return builder.toString()
                    '\\' -> builder.append(readEscape())
                    else -> {
                        if (c < ' ') {
                            throw AltJsonException("raw control character in string at offset ${pos - 1}")
                        }
                        builder.append(c)
                    }
                }
            }
        }

        private fun readEscape(): Char {
            if (atEnd()) throw AltJsonException("unterminated escape at offset $pos")
            val c = text[pos]
            pos += 1
            return when (c) {
                '"' -> '"'
                '\\' -> '\\'
                '/' -> '/'
                'b' -> '\b'
                'f' -> '\u000C'
                'n' -> '\n'
                'r' -> '\r'
                't' -> '\t'
                'u' -> {
                    if (pos + 4 > text.length) throw AltJsonException("incomplete \\u escape at offset $pos")
                    val hex = text.substring(pos, pos + 4)
                    pos += 4
                    val code = hex.toIntOrNull(16)
                        ?: throw AltJsonException("invalid \\u escape '$hex' at offset $pos")
                    code.toChar()
                }
                else -> throw AltJsonException("invalid escape '\\$c' at offset $pos")
            }
        }

        private fun readNumber(): Any {
            val start = pos
            if (peek() == '-') pos += 1
            while (!atEnd() && text[pos] in '0'..'9') pos += 1
            var integral = true
            if (!atEnd() && text[pos] == '.') {
                integral = false
                pos += 1
                while (!atEnd() && text[pos] in '0'..'9') pos += 1
            }
            if (!atEnd() && (text[pos] == 'e' || text[pos] == 'E')) {
                integral = false
                pos += 1
                if (!atEnd() && (text[pos] == '+' || text[pos] == '-')) pos += 1
                while (!atEnd() && text[pos] in '0'..'9') pos += 1
            }
            val raw = text.substring(start, pos)
            if (raw.isEmpty() || raw == "-") {
                throw AltJsonException("malformed number at offset $start")
            }
            return if (integral) {
                raw.toLongOrNull() ?: raw.toDouble()
            } else {
                raw.toDoubleOrNull() ?: throw AltJsonException("malformed number '$raw' at offset $start")
            }
        }

        private fun readLiteral(word: String, value: Any?): Any? {
            if (pos + word.length > text.length || text.substring(pos, pos + word.length) != word) {
                throw AltJsonException("invalid literal at offset $pos")
            }
            pos += word.length
            return value
        }

        private fun peek(): Char {
            if (atEnd()) throw AltJsonException("unexpected end of input")
            return text[pos]
        }

        private fun expect(c: Char) {
            if (atEnd() || text[pos] != c) {
                throw AltJsonException("expected '$c' at offset $pos")
            }
            pos += 1
        }
    }

    // ------------------------------------------------------------------
    // Writing
    // ------------------------------------------------------------------

    fun write(value: Any?): String {
        val builder = StringBuilder()
        writeTo(builder, value)
        return builder.toString()
    }

    private fun writeTo(builder: StringBuilder, value: Any?) {
        when (value) {
            null -> builder.append("null")
            is String -> quoteTo(builder, value)
            is Boolean -> builder.append(if (value) "true" else "false")
            is Int, is Long -> builder.append(value.toString())
            is Double -> builder.append(formatDouble(value))
            is Float -> builder.append(formatDouble(value.toDouble()))
            is Map<*, *> -> {
                builder.append('{')
                var first = true
                for ((key, item) in value) {
                    if (!first) builder.append(',')
                    first = false
                    quoteTo(builder, key.toString())
                    builder.append(':')
                    writeTo(builder, item)
                }
                builder.append('}')
            }
            is List<*> -> {
                builder.append('[')
                var first = true
                for (item in value) {
                    if (!first) builder.append(',')
                    first = false
                    writeTo(builder, item)
                }
                builder.append(']')
            }
            is Array<*> -> writeTo(builder, value.toList())
            else -> quoteTo(builder, value.toString())
        }
    }

    private fun formatDouble(value: Double): String {
        if (value.isNaN() || value.isInfinite()) return "null"
        // Keep integral doubles compact and round-trip safe.
        if (value == value.toLong().toDouble() && kotlin.math.abs(value) < 9.007199254740992E15) {
            return value.toLong().toString()
        }
        return value.toString()
    }

    /** JSON-quoted string (used to build safe eval wrappers for events/URLs). */
    fun quote(text: String): String {
        val builder = StringBuilder()
        quoteTo(builder, text)
        return builder.toString()
    }

    private fun quoteTo(builder: StringBuilder, text: String) {
        builder.append('"')
        for (c in text) {
            when (c) {
                '"' -> builder.append("\\\"")
                '\\' -> builder.append("\\\\")
                '\n' -> builder.append("\\n")
                '\r' -> builder.append("\\r")
                '\t' -> builder.append("\\t")
                '\b' -> builder.append("\\b")
                '\u000C' -> builder.append("\\f")
                else -> {
                    if (c < ' ') {
                        builder.append("\\u").append(String.format("%04x", c.code))
                    } else {
                        builder.append(c)
                    }
                }
            }
        }
        builder.append('"')
    }

    // ------------------------------------------------------------------
    // Typed access helpers
    // ------------------------------------------------------------------

    fun typeName(value: Any?): String = when (value) {
        null -> "null"
        is Map<*, *> -> "object"
        is List<*> -> "array"
        is String -> "string"
        is Boolean -> "boolean"
        is Number -> "number"
        else -> value.javaClass.simpleName
    }

    fun asMap(value: Any?): Map<String, Any?>? = value as? Map<String, Any?>

    fun asList(value: Any?): List<Any?>? = value as? List<Any?>

    fun asString(value: Any?): String? = value as? String

    fun asNumber(value: Any?): Double? = (value as? Number)?.toDouble()

    fun asLong(value: Any?, fallback: Long): Long = (value as? Number)?.toLong() ?: fallback

    fun asInt(value: Any?, fallback: Int): Int = (value as? Number)?.toInt() ?: fallback

    fun asDouble(value: Any?, fallback: Double): Double = (value as? Number)?.toDouble() ?: fallback

    fun asBoolean(value: Any?, fallback: Boolean): Boolean = (value as? Boolean) ?: fallback
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
