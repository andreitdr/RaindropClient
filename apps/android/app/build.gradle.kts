plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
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
        versionCode = 1
        versionName = "0.1.0"
        ndk {
            // No 32-bit x86: no current device or emulator needs it.
            abiFilters += rustTargets.keys
        }
    }

    buildFeatures {
        compose = true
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
    implementation("androidx.compose.material3:material3")
    implementation("net.java.dev.jna:jna:5.19.1@aar")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    // WebRTC's Java half, which `raindrop_media` calls.
    implementation(files(layout.buildDirectory.file("rust/libwebrtc.jar")).builtBy("cargoBuild"))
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
                    listOf("-p", "raindrop_ffi", "-p", "raindrop_media") + profile,
            )
        }
        // Any of them: the Java half is the same for every ABI.
        val jar = target.walkTopDown().first { it.name == "libwebrtc.jar" }
        jar.copyTo(webrtc.get().asFile, overwrite = true)

        exec.exec {
            workingDir = root
            commandLine("cargo", "build", "-p", "raindrop_ffi")
        }
        val library = listOf("libraindrop_ffi.dylib", "libraindrop_ffi.so", "raindrop_ffi.dll")
            .map { root.resolve("target/debug/$it") }
            .first { it.exists() }
        files.delete { delete(bindings) }
        exec.exec {
            workingDir = root
            commandLine(
                "cargo", "run", "-q", "-p", "raindrop_ffi", "--bin", "uniffi-bindgen", "--",
                "generate", library.path, "--language", "kotlin", "--no-format", "--out-dir", bindings.get().asFile.path,
            )
        }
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
    variant.sources.jniLibs?.addGeneratedSourceDirectory(cargoBuild, CargoBuild::libraries)
    variant.sources.kotlin?.addGeneratedSourceDirectory(cargoBuild, CargoBuild::bindings)
}
