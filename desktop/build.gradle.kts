// BismiLLAH Ar-Rahman Ar-Raheem.
//
// IMuslim Browser — AltNative DESKTOP shell, Kotlin JVM Gradle build.
//
// Edition law (see desktop/README.md and FEATURES.md):
//   - rendering is 100% Swing (no JEditorPane, no HTML rendering of any kind,
//     no WebView2 / WebKitGTK / WKWebView anywhere in the build graph);
//   - all scripting runs in QuickJS compiled from upstream unpatched C sources
//     into `altquickjs_desktop` (JNI) — see src/main/cpp/ALT-QUICKJS-VENDOR-DESKTOP.md;
//   - transport is java.net.http.HttpClient (platform-audited TLS, manual
//     redirects driven by this shell's own policy);
//   - the staged bundle resources (engine bundle + app bundle + real corpora)
//     live in resources/ and are pinned by resources/integrity-manifest.json,
//     re-verified at startup (AltIntegrityGate) and re-hashed from the built
//     jar by the verifyPackagedJar task.
//
// Distribution: the `application` plugin builds a fat jar; jpackage turns it
// into a Windows exe installer, a Linux app-image (wrapped into an AppImage
// by appimagetool), and a macOS dmg. No third-party Gradle plugins.

import org.gradle.internal.os.OperatingSystem
import java.nio.file.Files

plugins {
    kotlin("jvm") version "1.9.24"
    application
}

group = "com.imuslim.alt"
version = "0.1.0-alpha-AltEdition"

repositories {
    mavenCentral()
}

java {
    toolchain {
        languageVersion.set(JavaLanguageVersion.of(21))
    }
}

application {
    mainClass.set("com.imuslim.alt.desktop.MainKt")
    applicationDefaultJvmArgs = listOf("-Xms64m", "-Xmx1g")
}

// ---------------------------------------------------------------------------
// Platform detection (build host)
// ---------------------------------------------------------------------------

val isWindows = OperatingSystem.current().isWindows
val isMac = OperatingSystem.current().isMacOsX

val jniOsArch: String = run {
    val osName = when {
        isWindows -> "win"
        isMac -> "mac"
        else -> "linux"
    }
    val arch = System.getProperty("os.arch", "amd64").lowercase()
    val archName = if (arch == "x86_64" || arch == "amd64") "x64" else arch
    "$osName-$archName"
}

val nativeLibName = when {
    isWindows -> "altquickjs-desktop.dll"
    isMac -> "libaltquickjs-desktop.dylib"
    else -> "libaltquickjs-desktop.so"
}

val jniOutputDir = layout.buildDirectory.dir("jni")
val jniLibFile = jniOutputDir.map { it.dir(jniOsArch).file(nativeLibName) }

// ---------------------------------------------------------------------------
// Sources and resources (staged runtime assets are the truth)
// ---------------------------------------------------------------------------

sourceSets {
    main {
        resources {
            // Staged runtime assets (engine bundle, AltNative app bundle, real
            // corpora, descriptor, integrity manifest) — staged by
            // scripts/stage-desktop-resources.sh from the android assets.
            srcDir(layout.projectDirectory.dir("resources"))
        }
    }
}

tasks.processResources {
    doFirst {
        val manifest = layout.projectDirectory.file("resources/integrity-manifest.json").asFile
        if (!manifest.isFile) {
            throw GradleException(
                "resources/integrity-manifest.json is missing — run " +
                    "scripts/stage-desktop-resources.sh first."
            )
        }
    }
}

// ---------------------------------------------------------------------------
// JNI native library (upstream QuickJS + alt_desktop_jni.c) built via CMake
// ---------------------------------------------------------------------------

val jniSources = layout.projectDirectory.dir("src/main/cpp")
val quickjsSources = jniSources.dir("quickjs")

tasks.register("checkVendoredQuickjs") {
    group = "alt"
    description = "Verifies the vendored upstream QuickJS sources exist (staged by scripts/vendor-quickjs.sh)."
    doFirst {
        val required = listOf(
            "quickjs.c", "quickjs.h", "quickjs-atom.h", "quickjs-opcode.h",
            "cutils.c", "cutils.h", "libregexp.c", "libregexp.h", "libregexp-opcode.h",
            "libunicode.c", "libunicode.h", "libunicode-table.h", "list.h",
            "dtoa.c", "dtoa.h",
        )
        val missing = required.filterNot { quickjsSources.file(it).asFile.isFile }
        if (missing.isNotEmpty()) {
            throw GradleException(
                "Vendored QuickJS sources missing: ${missing.joinToString()}. " +
                    "Vendor them at the pinned commit with " +
                    "scripts/vendor-quickjs.sh desktop/src/main/cpp/quickjs " +
                    "(CI does this automatically). The AltNative edition never " +
                    "substitutes a WebView-based JS VM."
            )
        }
    }
}

tasks.register<Exec>("cmakeConfigure") {
    group = "alt"
    description = "Configures the JNI library build (cmake -S cpp -B build/jni/<os-arch>)."
    dependsOn("checkVendoredQuickjs")
    val javaHome = System.getenv("JAVA_HOME") ?: System.getProperty("java.home")
    val outDir = jniOutputDir.get().dir(jniOsArch).asFile
    // Extra generator/toolchain arguments, '|'-separated, e.g.
    // -Palt.cmake.args="-G|MinGW Makefiles" (the release-desktop workflow
    // passes this on Windows, where upstream QuickJS requires a GCC-family
    // compiler rather than MSVC).
    val extraCmakeArgs = (findProperty("alt.cmake.args") as String?)
        ?.split('|')?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
    inputs.dir(jniSources)
    outputs.file(outDir.resolve("CMakeCache.txt"))
    commandLine(
        listOf(
            "cmake", "-S", jniSources.asFile.absolutePath, "-B", outDir.absolutePath,
            "-DJAVA_HOME=$javaHome",
            "-DCMAKE_BUILD_TYPE=Release",
            "-DALT_LIB_OUT=${outDir.absolutePath}",
        ) + extraCmakeArgs
    )
}

tasks.register<Exec>("buildJni") {
    group = "alt"
    description = "Compiles the configured JNI library (cmake --build)."
    dependsOn("cmakeConfigure")
    val outDir = jniOutputDir.get().dir(jniOsArch).asFile
    // Sources are inputs too: an Exec task skips itself when only its declared
    // output exists, so a changed C source would otherwise leave a stale .so.
    inputs.dir(jniSources)
    outputs.file(outDir.resolve(nativeLibName))
    commandLine("cmake", "--build", outDir.absolutePath, "--config", "Release")
}

// ---------------------------------------------------------------------------
// Fat jar (the single distribution unit fed to jpackage)
// ---------------------------------------------------------------------------

tasks.jar {
    // The jar bundles the JNI library from buildJni's output — declare it
    // (dependsOn alone does not invalidate the jar when the .so changes).
    dependsOn("buildJni")
    inputs.file(jniLibFile)
    manifest {
        attributes(
            "Main-Class" to "com.imuslim.alt.desktop.MainKt",
            "Implementation-Title" to "IMuslim Browser AltNative Desktop",
            "Implementation-Version" to project.version,
        )
    }
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE
    from(configurations.runtimeClasspath.get().map { if (it.isDirectory) it else zipTree(it) })
    // The native library rides inside the jar; AltNativeLoader extracts it at
    // startup when java.library.path does not already carry it (jpackage puts
    // it next to the launcher; gradle run uses -Djava.library.path).
    from(jniOutputDir.map { it.dir(jniOsArch) }) {
        include(nativeLibName)
        into("natives/$jniOsArch")
    }
    archiveFileName.set("imuslim-alt-desktop.jar")
}

tasks.named("assemble") {
    dependsOn("buildJni")
}

tasks.named<JavaExec>("run") {
    dependsOn("buildJni")
    jvmArgs("-Djava.library.path=${jniOutputDir.get().dir(jniOsArch).asFile.absolutePath}")
}

// ---------------------------------------------------------------------------
// Headless smoke gate: boots the real bundles in the real JNI QuickJS with
// the real Swing applier (no window) and drives every screen. Run explicitly:
//   gradle headlessSmoke
// ---------------------------------------------------------------------------

tasks.register<JavaExec>("headlessSmoke") {
    group = "alt"
    description = "Pre-release smoke gate: integrity + JNI QuickJS + real bundles + real applier (headless)."
    dependsOn(tasks.jar)
    mainClass.set("com.imuslim.alt.desktop.AltHeadlessSmokeKt")
    classpath(sourceSets["main"].runtimeClasspath, tasks.jar.get().archiveFile)
    systemProperty("java.awt.headless", "true")
    jvmArgs("-Xmx1g")
}

// ---------------------------------------------------------------------------
// Packaged-jar integrity proof: re-hash EVERY integrity-manifest entry from
// the bytes actually inside the built jar and print the table. The build
// fails if any entry mismatches.
// ---------------------------------------------------------------------------

tasks.register<JavaExec>("verifyPackagedJar") {
    group = "alt"
    description = "Re-hashes every integrity-manifest entry from the built jar bytes (integrity proof)."
    dependsOn(tasks.jar)
    mainClass.set("com.imuslim.alt.desktop.AltPackagedJarVerifierKt")
    classpath(tasks.jar.get().archiveFile)
    val jarFile = tasks.jar.get().archiveFile
    args(jarFile.get().asFile.absolutePath)
}

// ---------------------------------------------------------------------------
// jpackage installers (JDK 21 ships jpackage on all three platforms)
// ---------------------------------------------------------------------------

val iconsDir = layout.projectDirectory.dir("icons")

fun jpackageArgs(type: String, extra: List<String>): List<String> {
    val jarFile = tasks.jar.get().archiveFile.get().asFile
    return mutableListOf<String>().apply {
        addAll(
            listOf(
                "--name", "IMuslimBrowser",
                "--app-version", project.version.toString(),
                "--vendor", "IMuslim Browser (AltNative Edition)",
                "--description", "IMuslim Browser — AltNative browser shell (Swing + QuickJS, no WebView)",
                "--input", jarFile.parentFile.absolutePath,
                "--main-jar", jarFile.name,
                "--dest", layout.buildDirectory.dir("jpackage").get().asFile.absolutePath,
                "--type", type,
                "--java-options", "-Xmx1g",
            )
        )
        addAll(extra)
    }
}

tasks.register<Exec>("jpackageWin") {
    group = "alt"
    description = "jpackage Windows exe installer (requires WiX on the build host; CI windows-latest has it)."
    dependsOn(tasks.jar)
    val extra = if (iconsDir.file("imuslim.ico").asFile.isFile) {
        listOf("--icon", iconsDir.file("imuslim.ico").asFile.absolutePath,
            "--win-shortcut", "--win-menu", "--win-dir-chooser")
    } else {
        listOf("--win-shortcut", "--win-menu", "--win-dir-chooser")
    }
    commandLine(listOf("${System.getProperty("java.home")}/bin/jpackage") + jpackageArgs("exe", extra))
}

tasks.register<Exec>("jpackageLinuxAppImage") {
    group = "alt"
    description = "jpackage Linux app-image directory (input for the AppImage wrapper)."
    dependsOn(tasks.jar)
    commandLine(
        listOf("${System.getProperty("java.home")}/bin/jpackage") + jpackageArgs("app-image", emptyList())
    )
}

tasks.register<Exec>("jpackageMacDmg") {
    group = "alt"
    description = "jpackage macOS dmg (icon converted from PNG by makeMacIcon on macOS runners)."
    dependsOn(tasks.jar)
    dependsOn("makeMacIcon")
    // The icon argument is decided at EXECUTION time (doFirst), AFTER
    // makeMacIcon has run: the conversion is cosmetic and non-fatal, so the
    // --icon flag is passed only when the icns actually exists.
    doFirst {
        val args = mutableListOf(
            "${System.getProperty("java.home")}/bin/jpackage",
        ) + jpackageArgs("dmg", emptyList())
        val icns = iconsDir.file("imuslim.icns").asFile
        if (icns.isFile) {
            args.addAll(listOf("--icon", icns.absolutePath))
        } else {
            println("jpackageMacDmg: no icns available (conversion skipped) — building with the default icon")
        }
        commandLine(args)
    }
}

// ---------------------------------------------------------------------------
// Linux AppImage wrapper: assembleAppImageDir builds the AppDir —
//   AppRun                       -> usr/imuslim/bin/IMuslimBrowser
//   IMuslimBrowser.desktop       (Exec=AppRun)
//   imuslim.png + .DirIcon       (icon + symlink)
//   usr/imuslim/...              (the jpackage app-image payload)
// makeAppImage runs appimagetool over it (with --appimage-extract-and-run so
// it works without FUSE — CI runners and this sandbox alike).
// ---------------------------------------------------------------------------

val appImageDir = layout.buildDirectory.dir("appimage/AppDir")

tasks.register<Copy>("assembleAppImageDir") {
    group = "alt"
    description = "Assembles the AppDir (AppRun -> usr/imuslim/bin/IMuslimBrowser, .desktop, icon, .DirIcon)."
    dependsOn("jpackageLinuxAppImage")
    // jpackage payload lives under usr/imuslim per the release contract.
    from(layout.buildDirectory.dir("jpackage/IMuslimBrowser"))
    into(appImageDir.map { it.dir("usr/imuslim") })
    doLast {
        val dir = appImageDir.get().asFile
        val appRun = dir.resolve("AppRun")
        appRun.writeText(
            "#!/bin/sh\n" +
                "# AppRun for IMuslim Browser AltNative (generated by the Gradle build).\n" +
                "HERE=\"\$(dirname \"\$0\")\"\n" +
                "exec \"\$HERE/usr/imuslim/bin/IMuslimBrowser\" \"\$@\"\n"
        )
        appRun.setExecutable(true, false)
        val payloadBin = dir.resolve("usr/imuslim/bin/IMuslimBrowser")
        if (!payloadBin.isFile) {
            throw GradleException(
                "jpackage app-image payload missing: $payloadBin " +
                    "(the jpackageLinuxAppImage task must run first)"
            )
        }
        payloadBin.setExecutable(true, false)
        // Icon: generated PNG (scripts/make-desktop-icon.py), at the AppDir root.
        val png = dir.resolve("imuslim.png")
        iconsDir.file("imuslim.png").asFile.copyTo(png, overwrite = true)
        // .DirIcon is a symlink to the icon (appimagetool convention).
        val dirIcon = dir.resolve(".DirIcon")
        if (Files.isSymbolicLink(dirIcon.toPath()) || dirIcon.exists()) {
            dirIcon.delete()
        }
        Files.createSymbolicLink(dirIcon.toPath(), dir.toPath().resolve("imuslim.png"))
        dir.resolve("IMuslimBrowser.desktop").writeText(
            listOf(
                "[Desktop Entry]",
                "Name=IMuslim Browser",
                "Comment=AltNative browser shell (Swing + QuickJS, no WebView)",
                "Exec=AppRun",
                "Icon=imuslim",
                "Type=Application",
                "Categories=Network;",
                "Terminal=false",
                "",
            ).joinToString("\n")
        )
    }
}

tasks.register<Exec>("makeAppImage") {
    group = "alt"
    description = "Runs appimagetool over the assembled AppDir to produce the Linux AppImage."
    dependsOn("assembleAppImageDir")
    val tool = (findProperty("alt.appimagetool") as String?) ?: "tools/appimagetool-x86_64.AppImage"
    val out = layout.buildDirectory.file("dist/IMuslim-Browser-${project.version}-linux-x86_64.AppImage").get().asFile
    outputs.file(out)
    val toolFile = File(tool)
    doFirst {
        out.parentFile.mkdirs()
        if (!toolFile.isFile) {
            throw GradleException(
                "appimagetool not found at '$tool'. Pass -Palt.appimagetool=<path> " +
                    "(download https://github.com/AppImage/appimagetool/releases/download/" +
                    "continuous/appimagetool-x86_64.AppImage; CI does this automatically)."
            )
        }
        if (!toolFile.canExecute()) toolFile.setExecutable(true)
    }
    // --appimage-extract-and-run: run the tool without FUSE (works everywhere).
    commandLine(toolFile.absolutePath, "--appimage-extract-and-run",
        appImageDir.get().asFile.absolutePath, out.absolutePath)
}

tasks.register("jpackageAll") {
    group = "alt"
    description = "Builds the installer for the CURRENT platform (workflow picks per matrix OS)."
    dependsOn(
        when {
            isWindows -> listOf("jpackageWin")
            isMac -> listOf("jpackageMacDmg")
            else -> listOf("makeAppImage")
        }
    )
}

tasks.register("makeMacIcon") {
    group = "alt"
    description = "Converts icons/imuslim.png into icons/imuslim.icns via iconset + iconutil (macOS only)."
    onlyIf { isMac }
    val iconsDirFile = iconsDir.asFile
    outputs.file(iconsDirFile.resolve("imuslim.icns"))
    doLast {
        val iconset = layout.buildDirectory.dir("iconset").get().asFile
        iconset.deleteRecursively()
        iconset.mkdirs()
        val png = iconsDirFile.resolve("imuslim.png")
        val sizes = listOf(
            "16x16" to 16, "16x16@2x" to 32, "32x32" to 32, "32x32@2x" to 64,
            "128x128" to 128, "128x128@2x" to 256, "256x256" to 256,
            "256x256@2x" to 512, "512x512" to 512, "512x512@2x" to 1024,
        )
        for ((name, size) in sizes) {
            val target = iconset.resolve("icon_$name.png")
            png.copyTo(target, overwrite = true)
            val p = ProcessBuilder("sips", "-z", size.toString(), size.toString(), target.absolutePath)
                .redirectErrorStream(true)
            val proc = p.start()
            proc.inputStream.readBytes()
            if (proc.waitFor() != 0) {
                throw GradleException("sips failed for $name (exit ${proc.exitValue()})")
            }
        }
        val p2 = ProcessBuilder(
            "iconutil", "-c", "icns", iconset.absolutePath,
            "-o", iconsDirFile.resolve("imuslim.icns").absolutePath,
        ).redirectErrorStream(true)
        val proc2 = p2.start()
        val out2 = proc2.inputStream.readBytes().decodeToString()
        if (proc2.waitFor() != 0) {
            logger.lifecycle("makeMacIcon: iconutil failed (icon skipped): $out2")
        }
    }
}
