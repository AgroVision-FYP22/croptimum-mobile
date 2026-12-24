plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// -PpestBundleDir=<absolute path> lets several checkouts share one prepared bundle.
val pestBundle = file(providers.gradleProperty("pestBundleDir").orNull ?: "pest_bundle")
val includeLocalSlm = providers.gradleProperty("includeLocalSlm")
    .orNull?.toBooleanStrictOrNull() ?: true
// Local simulator/debug builds may opt out with -PincludePestBundle=false.
val includePestBundle = providers.gradleProperty("includePestBundle")
    .orNull?.toBooleanStrictOrNull() ?: true
if (includePestBundle) {
    // "ready" is written last, so a bundle without it is incomplete.
    val missing = listOf(
        "runtime.aar",
        "sqlite.aar",
        "assets/pest/vision.onnx",
        "assets/pest/references.f16",
        "assets/pest/order.txt",
        "assets/pest/catalog.json",
        "assets/pest/documents.sqlite",
        "assets/pest/hashes.json",
        "ready",
    ).filterNot { pestBundle.resolve(it).isFile }
    if (missing.isNotEmpty()) {
        throw GradleException(
            """
            |The Pest Agent bundle in $pestBundle is incomplete. Missing: ${missing.joinToString()}.
            |Get croptimum-pest-model-int8.zip (it contains vision.onnx) from the team, then run from the repository root:
            |  python3 ml/prepare_pest_bundle.py --model-source PATH_TO_ZIP
            |For a debug build without Pest, pass --android-project-arg=includePestBundle=false to flutter.
            """.trimMargin(),
        )
    }
}

// Flutter puts its own libraries in the APK only for the platforms it was asked
// to build, but packages every plugin's libraries for all of its ABIs. An ABI
// folder without libflutter.so installs on such a device and then crashes.
val requestedAbis = providers.gradleProperty("target-platform").orNull
    ?.split(",")
    ?.mapNotNull {
        mapOf(
            "android-arm" to "armeabi-v7a",
            "android-arm64" to "arm64-v8a",
            "android-x64" to "x86_64",
        )[it]
    }
    .orEmpty()
val splitPerAbi = providers.gradleProperty("split-per-abi").orNull.toBoolean()

// A Pest-disabled build is for local debug runs only. Disable the release
// variant itself (rather than inspecting requested task names, which a task
// such as `assemble` slips past) so no release artifact can be produced
// without the Pest Agent bundle.
androidComponents {
    beforeVariants(selector().withBuildType("release")) { variantBuilder ->
        if (!includePestBundle) {
            variantBuilder.enable = false
        }
    }
}

android {
    namespace = "org.croptimum.croptimum_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets.getByName("main") {
        java.srcDir(if (includePestBundle) "src/pest/java" else "src/noPest/java")
        if (includePestBundle) assets.srcDir(pestBundle.resolve("assets"))
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.croptimum.croptimum_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Flutter's plugin has already set all three ABIs here. ABI splits reject filters.
        if (requestedAbis.isNotEmpty() && !splitPerAbi) {
            ndk {
                abiFilters.clear()
                abiFilters += requestedAbis
            }
        }
        if (includeLocalSlm) {
            externalNativeBuild.cmake {
                // The local language model has no 32-bit build.
                val slmAbis = listOf("arm64-v8a", "x86_64")
                abiFilters += slmAbis.filter { it in requestedAbis }.ifEmpty { slmAbis }
                // The arm64 build has several C++ libraries, which must share one runtime.
                arguments += "-DANDROID_STL=c++_shared"
                providers.gradleProperty("localSlmLlamaSource").orNull?.let {
                    arguments += "-DFETCHCONTENT_SOURCE_DIR_LLAMA_CPP=$it"
                }
                if (providers.gradleProperty("localSlmEmulatorAvx2").orNull == "true") {
                    arguments += "-DCROPTIMUM_SLM_X86_AVX2=ON"
                }
            }
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    if (includeLocalSlm) {
        // slm.cpp never loads the SVE and SME levels.
        packaging.jniLibs.excludes += "**/libggml-cpu-android_armv9*.so"
        externalNativeBuild.cmake {
            path = file("src/main/cpp/slm/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

if (includePestBundle) {
    dependencies {
        implementation(files(pestBundle.resolve("runtime.aar"), pestBundle.resolve("sqlite.aar")))
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
