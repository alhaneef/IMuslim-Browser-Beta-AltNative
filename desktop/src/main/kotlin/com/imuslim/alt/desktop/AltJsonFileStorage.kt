/**
 * AltJsonFileStorage.kt — persistent key/value store of the desktop shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * A single JSON document per user (atomic write: temp file + atomic move)
 * anchored under the user's home directory:
 *
 *   ~/.imuslim-alt-desktop/storage.json
 *
 * This is the desktop equivalent of the Android edition's SQLite-backed
 * AltHostStorage: durable string keys, string values, exact-prefix key
 * listing in BINARY (compareTo) order. All access is synchronized — the JS
 * engine thread and the fetch IO thread both touch it.
 */
package com.imuslim.alt.desktop

import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.util.TreeMap

class AltJsonFileStorage(directoryName: String = ".imuslim-alt-desktop") {

    private val storageDir: Path = Path.of(System.getProperty("user.home"), directoryName)
    private val storageFile: Path = storageDir.resolve("storage.json")
    private val lock = Any()
    private var loaded = false
    private val data = TreeMap<String, String>()

    fun get(key: String): String? = synchronized(lock) {
        loadIfNeeded()
        data[key]
    }

    fun set(key: String, value: String) = synchronized(lock) {
        loadIfNeeded()
        data[key] = value
        persist()
    }

    fun remove(key: String) = synchronized(lock) {
        loadIfNeeded()
        if (data.remove(key) != null) persist()
    }

    /** Keys sharing the exact prefix, in binary (compareTo) order. */
    fun keys(prefix: String): List<String> = synchronized(lock) {
        loadIfNeeded()
        if (prefix.isEmpty()) {
            data.keys.toList()
        } else {
            data.keys.filter { it.startsWith(prefix) }
        }
    }

    /** Count of persisted entries (diagnostics/tests). */
    fun size(): Int = synchronized(lock) {
        loadIfNeeded()
        data.size
    }

    private fun loadIfNeeded() {
        if (loaded) return
        loaded = true
        if (!Files.isRegularFile(storageFile)) return
        val text = try {
            String(Files.readAllBytes(storageFile), StandardCharsets.UTF_8)
        } catch (e: Exception) {
            System.err.println("[alt-storage] could not read ${storageFile}: ${e.message} — starting empty")
            return
        }
        if (text.isBlank()) return
        val parsed = try {
            AltJson.parseObject(text)
        } catch (e: Exception) {
            System.err.println("[alt-storage] ${storageFile} is corrupt (${e.message}) — starting empty")
            return
        }
        for ((key, value) in parsed) {
            val stringValue = value as? String ?: continue
            data[key] = stringValue
        }
    }

    private fun persist() {
        try {
            Files.createDirectories(storageDir)
            val json = AltJson.write(data)
            val temp = Files.createTempFile(storageDir, "storage-", ".tmp")
            Files.write(temp, json.toByteArray(StandardCharsets.UTF_8))
            try {
                Files.move(temp, storageFile, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            } catch (atomicUnsupported: java.nio.file.AtomicMoveNotSupportedException) {
                Files.move(temp, storageFile, StandardCopyOption.REPLACE_EXISTING)
            }
        } catch (e: Exception) {
            System.err.println("[alt-storage] persist failed: ${e.message}")
        }
    }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
