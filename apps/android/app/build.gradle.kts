import java.io.ByteArrayOutputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

/** The key that releases are signed with. Git ignores the file, and without it they are signed for this computer alone. */
val releaseKey = Properties().apply {
    rootProject.file("key.properties").takeIf { it.exists() }?.reader()?.use(::load)
}

android {
    namespace = "com.raindrop.client"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }
    ndkVersion = "30.0.16248370"

    defaultConfig {
        applicationId = "com.raindrop.raindrop_client"
        // The call's foreground service and notification channels need Android 8.
        minSdk = 26
        targetSdk = 37
        // A release is told its own. Android takes no update whose code is not a higher one.
        versionCode = providers.environmentVariable("RAINDROP_BUILD").orNull?.toInt() ?: 1
        versionName = providers.environmentVariable("RAINDROP_VERSION").getOrElse("0.1.0")
        ndk {
            // No 32-bit x86: no current device or emulator needs it.
            abiFilters += rustTargets.keys
        }
        // The Firebase project that pushes come through, which the publisher names. Without one there are none.
        for ((name, property) in listOf("project" to "projectId", "app" to "appId", "key" to "apiKey", "sender" to "senderId")) {
            val given = providers.gradleProperty("raindrop.fcm.$property")
                .orElse(providers.environmentVariable("RAINDROP_FCM_${property.uppercase()}"))
            resValue("string", "fcm_$name", given.getOrElse(""))
        }
    }

    if (releaseKey.isNotEmpty()) {
        signingConfigs.create("release") {
            storeFile = rootProject.file(releaseKey.getProperty("storeFile"))
            storePassword = releaseKey.getProperty("storePassword")
            keyAlias = releaseKey.getProperty("keyAlias")
            keyPassword = releaseKey.getProperty("keyPassword")
        }
    }
    buildTypes.named("release") {
        signingConfig = signingConfigs.getByName(if (releaseKey.isEmpty) "debug" else "release")
    }

    buildFeatures {
        compose = true
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        warningsAsErrors = true
    }
}

kotlin {
    compilerOptions {
        allWarningsAsErrors = true
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.biometric:biometric:1.4.0")
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-compose:1.7.0")
    implementation("androidx.camera:camera-lifecycle:1.7.0")
    implementation("androidx.media3:media3-exoplayer:1.11.2")
    implementation("androidx.media3:media3-ui:1.11.2")
    implementation("androidx.navigation3:navigation3-ui:1.2.2")
    implementation("androidx.compose.material3:material3")
    implementation("com.google.android.gms:play-services-auth-blockstore:16.4.0")
    // The last whose phones have tokens, which is how the push gateway names them. After it they have installation ids.
    implementation("com.google.firebase:firebase-messaging:25.0.2")
    implementation("net.java.dev.jna:jna:5.19.1@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    // WebRTC's Java half, which `raindrop_media` calls.
    implementation(files(layout.buildDirectory.file("rust/libwebrtc.jar")).builtBy("cargoBuild"))
}

// ── What the apps share ────────────────────────────────────────────────────────────────────────────────────────────

/** The typeface, and the symbols as the drawings that Android knows. */
abstract class SharedAssets : DefaultTask() {
    @get:InputFile abstract val typeface: RegularFileProperty
    @get:InputDirectory abstract val symbols: DirectoryProperty
    @get:OutputDirectory abstract val resources: DirectoryProperty

    @TaskAction
    fun make() {
        val out = resources.get().asFile.apply { deleteRecursively() }
        typeface.get().asFile.copyTo(out.resolve("font/commissioner.ttf"))
        val drawings = out.resolve("drawable").apply { mkdirs() }
        val path = Regex(" d=\"([^\"]+)\"")
        for (symbol in symbols.get().asFile.listFiles { file -> file.extension == "svg" }.orEmpty()) {
            val drawn = path.find(symbol.readText())!!.groupValues[1]
            drawings.resolve("symbol_${symbol.nameWithoutExtension}.xml").writeText(
                """
                <vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp"
                    android:height="24dp" android:viewportWidth="24" android:viewportHeight="24">
                    <path android:fillColor="#FF000000" android:pathData="$drawn" />
                </vector>
                """.trimIndent(),
            )
        }
    }
}

val sharedAssets = tasks.register<SharedAssets>("sharedAssets") {
    val assets = rootProject.layout.projectDirectory.dir("../../assets")
    typeface = assets.file("fonts/Commissioner.ttf")
    symbols = assets.dir("symbols")
}

// ── The Rust core ──────────────────────────────────────────────────────────────────────────────────────────────

/** The ABIs the app ships, and what Rust calls them. `-Praindrop.abi=arm64-v8a` builds one, for a quick try. */
val rustTargets: Map<String, String>
    get() {
        val all = mapOf(
            "arm64-v8a" to "aarch64-linux-android",
            "armeabi-v7a" to "armv7-linux-androideabi",
            "x86_64" to "x86_64-linux-android",
        )
        val one = providers.gradleProperty("raindrop.abi").orNull ?: return all
        return all.filterKeys { it == one }
    }

abstract class CargoBuild : DefaultTask() {
    @get:Inject abstract val exec: ExecOperations
    @get:Inject abstract val files: FileSystemOperations
    @get:Internal abstract val workspace: DirectoryProperty
    @get:Input abstract val targets: MapProperty<String, String>
    @get:Input abstract val release: Property<Boolean>
    @get:Input abstract val ndk: Property<String>
    @get:OutputDirectory abstract val libraries: DirectoryProperty
    @get:OutputDirectory abstract val bindings: DirectoryProperty
    @get:OutputFile abstract val webrtc: RegularFileProperty

    @TaskAction
    fun build() {
        val root = workspace.get().asFile
        val target = root.resolve("target/android")
        val profile = if (release.get()) listOf("--release") else emptyList()
        exec.exec {
            workingDir = root
            environment("ANDROID_NDK_HOME", ndk.get())
            commandLine(
                listOf("cargo", "ndk", "--platform", "26") + targets.get().keys.flatMap { listOf("-t", it) } +
                    listOf("-o", libraries.get().asFile.path, "build", "--target-dir", target.path) +
                    listOf("-p", "raindrop_ffi", "-p", "raindrop_media") + profile +
                    // The functions' names are read from it below. Gradle strips what it packs.
                    listOf("--config", "profile.release.strip=\"none\""),
            )
        }
        for ((abi, name) in targets.get()) {
            for (library in libraries.get().dir(abi).asFile.listFiles().orEmpty()) refuseUnknown(library, name)
        }
        // Any of them: the Java half is the same for every ABI.
        val jar = target.walkTopDown().first { it.name == "libwebrtc.jar" }
        jar.copyTo(webrtc.get().asFile, overwrite = true)

        val built = targets.get().values.first()
        val library = target.resolve("$built/${if (release.get()) "release" else "debug"}/libraindrop_ffi.so")
        files.delete { delete(bindings) }
        exec.exec {
            workingDir = root
            commandLine(
                "cargo", "run", "-q", "-p", "raindrop_bindgen", "--",
                "generate", library.path, "--language", "kotlin", "--no-format", "--out-dir", bindings.get().asFile.path,
            )
        }
    }

    /** What a library needs has to come with the app or be a part of Android. Otherwise it is only missed on a phone. */
    private fun refuseUnknown(library: File, target: String) {
        val tools = File(ndk.get(), "toolchains/llvm/prebuilt").listFiles().orEmpty().single { it.isDirectory }
        val told = ByteArrayOutputStream()
        exec.exec {
            commandLine(tools.resolve("bin/llvm-readelf").path, "--needed-libs", library.path)
            standardOutput = told
        }
        val system = tools.resolve("sysroot/usr/lib/${target.replace("armv7", "arm")}/26")
        val missing = told.toString().lines().map(String::trim).filter { it.endsWith(".so") }
            .filterNot { system.resolve(it).exists() || library.resolveSibling(it).exists() }
        if (missing.isNotEmpty()) throw GradleException("${library.name} needs $missing, which no phone has")
    }
}

val cargoBuild = tasks.register<CargoBuild>("cargoBuild") {
    workspace = rootProject.layout.projectDirectory.dir("../..")
    targets = rustTargets
    release = gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }
    ndk = androidComponents.sdkComponents.ndkDirectory.map { it.asFile.path }
    libraries = layout.buildDirectory.dir("rust/jniLibs")
    bindings = layout.buildDirectory.dir("rust/kotlin")
    webrtc = layout.buildDirectory.file("rust/libwebrtc.jar")
    // Cargo knows best whether anything changed.
    outputs.upToDateWhen { false }
}

androidComponents.onVariants { variant ->
    variant.sources.res?.addGeneratedSourceDirectory(sharedAssets, SharedAssets::resources)
    variant.sources.jniLibs?.addGeneratedSourceDirectory(cargoBuild, CargoBuild::libraries)
    variant.sources.kotlin?.addGeneratedSourceDirectory(cargoBuild, CargoBuild::bindings)
}
