/**
 * AltPackagedJarVerifier.kt — packaged-jar integrity proof of the desktop
 * shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Re-hashes EVERY integrity-manifest entry from the bytes actually inside the
 * built fat jar and prints the evidence table. Exit code 0 = all entries
 * verified from the jar bytes; exit 1 = any missing/mismatched entry (the
 * Gradle verifyPackagedJar task turns that into a build failure, so no
 * unverified jar can reach jpackage/AppImage packaging or a release).
 *
 * Usage: java -cp <jar> com.imuslim.alt.desktop.AltPackagedJarVerifierKt <jar-path>
 */
package com.imuslim.alt.desktop

import java.util.zip.ZipFile
import kotlin.system.exitProcess

object AltPackagedJarVerifier {

    class Report(val lines: List<String>, val allVerified: Boolean, val verifiedCount: Int, val totalEntries: Int)

    fun readManifestText(jarFile: java.io.File): String? {
        ZipFile(jarFile).use { zip ->
            val entry = zip.getEntry("integrity-manifest.json") ?: return null
            return zip.getInputStream(entry).readBytes().decodeToString()
        }
    }

    fun verify(jarFile: java.io.File, manifestJson: String): Report {
        val manifest = AltJson.parseObject(manifestJson)
        val entries = AltJson.asList(manifest["entries"]) ?: emptyList()
        val lines = mutableListOf<String>()
        var verified = 0
        var allOk = true
        ZipFile(jarFile).use { zip ->
            for (raw in entries) {
                val entry = AltJson.asMap(raw) ?: continue
                val path = AltJson.asString(entry["path"]) ?: continue
                val expected = AltJson.asString(entry["sha256"]) ?: continue
                val expectedBytes = AltJson.asLong(entry["bytes"], -1L)
                val zipEntry = zip.getEntry(path)
                if (zipEntry == null) {
                    lines.add("MISSING    $path")
                    allOk = false
                    continue
                }
                val bytes = zip.getInputStream(zipEntry).use { stream -> stream.readBytes() }
                val sizeOk = expectedBytes < 0 || bytes.size.toLong() == expectedBytes
                val actual = AltIntegrityGate.sha256Hex(bytes)
                val hashOk = actual.equals(expected, ignoreCase = true)
                if (sizeOk && hashOk) {
                    verified += 1
                    lines.add("VERIFIED   $path  ${bytes.size} bytes  sha256 $actual")
                } else {
                    allOk = false
                    lines.add(
                        "MISMATCH   $path  expected $expected ($expectedBytes bytes), " +
                            "jar has $actual (${bytes.size} bytes)"
                    )
                }
            }
        }
        return Report(lines, allOk && verified == entries.size, verified, entries.size)
    }
}

fun main(args: Array<String>) {
    if (args.isEmpty()) {
        System.err.println("usage: AltPackagedJarVerifierKt <jar-path>")
        exitProcess(2)
    }
    val jarFile = java.io.File(args[0])
    if (!jarFile.isFile) {
        System.err.println("no such jar: $jarFile")
        exitProcess(2)
    }
    val manifestJson = AltPackagedJarVerifier.readManifestText(jarFile)
    if (manifestJson == null) {
        System.err.println("integrity-manifest.json not found inside $jarFile")
        exitProcess(1)
    }
    println("verifyPackagedJar — $jarFile (${jarFile.length()} bytes)")
    val report = AltPackagedJarVerifier.verify(jarFile, manifestJson)
    for (line in report.lines) println("  $line")
    if (!report.allVerified) {
        System.err.println("packaged-jar integrity proof FAILED (${report.verifiedCount}/${report.totalEntries})")
        exitProcess(1)
    }
    println("verifyPackagedJar — ALL ${report.verifiedCount} ENTRIES VERIFIED FROM THE BUILT JAR BYTES")
    exitProcess(0)
}

/*
 * BismiLLAH Ar-Rahman Ar-Raheem —
 * SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH,
 * Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH.
 * Astaghfirullaaha wa atoobu ilayh.
 */
