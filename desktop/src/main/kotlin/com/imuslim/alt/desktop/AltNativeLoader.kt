/**
 * AltNativeLoader.kt — loads libaltquickjs-desktop for the desktop shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Resolution order (honest about which path was taken):
 *   1. java.library.path via System.loadLibrary — the `gradle run` and CI
 *      launcher paths set this;
 *   2. extraction from the fat jar's /natives/<os-arch>/ directory into a
 *      per-user temp directory, then System.load — the jpackage / plain
 *      `java -jar` path.
 *
 * A failure is thrown, never swallowed: the shell shows an honest failure
 * screen and never substitutes another JS engine (no WebView anywhere).
 */
package com.imuslim.alt.desktop

object AltNativeLoader {

    const val LIBRARY_NAME: String = "altquickjs-desktop"

    private var loadedPath: String? = null

    /** "linux-x64" / "mac-x64" / "win-x64" (jar-internal natives dir name). */
    fun platformArch(): String {
        val os = System.getProperty("os.name", "").lowercase()
        val osName = when {
            os.contains("win") -> "win"
            os.contains("mac") || os.contains("darwin") -> "mac"
            else -> "linux"
        }
        val arch = System.getProperty("os.arch", "amd64").lowercase()
        val archName = if (arch == "x86_64" || arch == "amd64") "x64" else arch
        return "${osName}-${archName}"
    }

    fun nativeFileName(): String {
        val os = System.getProperty("os.name", "").lowercase()
        return when {
            os.contains("win") -> "$LIBRARY_NAME.dll"
            os.contains("mac") || os.contains("darwin") -> "lib$LIBRARY_NAME.dylib"
            else -> "lib$LIBRARY_NAME.so"
        }
    }

    /**
     * Loads the library. Returns the human-readable resolution path
     * ("System.loadLibrary" or the extracted file path) for the boot log.
     */
    fun load(): String {
        loadedPath?.let { return it }
        // 1. plain System.loadLibrary (java.library.path)
        try {
            System.loadLibrary(LIBRARY_NAME)
            loadedPath = "System.loadLibrary($LIBRARY_NAME) via java.library.path"
            return loadedPath!!
        } catch (_: UnsatisfiedLinkError) {
            // fall through to extraction
        }
        // 2. extract from the jar and load
        val resource = "/natives/${platformArch()}/${nativeFileName()}"
        val stream = AltNativeLoader::class.java.getResourceAsStream(resource)
            ?: throw UnsatisfiedLinkError(
                "$LIBRARY_NAME was neither on java.library.path nor inside the jar at $resource"
            )
        val extractionDir = java.nio.file.Path.of(
            System.getProperty("java.io.tmpdir"),
            "imuslim-alt-desktop-natives-" + System.getProperty("user.name", "user").replace(Regex("[^A-Za-z0-9._-]"), "_"),
        )
        java.nio.file.Files.createDirectories(extractionDir)
        val target = extractionDir.resolve(nativeFileName())
        stream.use { input ->
            java.nio.file.Files.copy(input, target, java.nio.file.StandardCopyOption.REPLACE_EXISTING)
        }
        System.load(target.toAbsolutePath().toString())
        loadedPath = target.toAbsolutePath().toString()
        return loadedPath!!
    }
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
