plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val localPreview = providers.gradleProperty("relinkSignLocalPreview").orNull == "true"

android {
    buildFeatures.aidl = true
    namespace = "app.rp.relink"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    val dshRuntime = rootProject.file("../build/android-runtime/package")
    val checkDshRuntime = tasks.register("checkDshRuntime") {
        doLast {
            val required = listOf(
                "jni/arm64-v8a/librelink_archive.so",
                "jni/arm64-v8a/librelink_glibc_portable.so",
                "jni/arm64-v8a/librelink_node.so",
                "jni/arm64-v8a/librelink_rg.so",
                "assets/dsh/licenses/libarchive/COPYING.txt",
                "assets/dsh/licenses/libarchive/NOTICE.txt",
                "assets/dsh/archives.properties", "assets/dsh/revision",
                "assets/dsh/rootfs.archive", "assets/dsh/node.archive",
                "assets/dsh/git.archive", "assets/dsh/host.archive",
            )
            for (path in required) {
                check(dshRuntime.resolve(path).length() > 0) {
                    "Missing $path. Run python tool/pack_android_dsh.py first."
                }
            }
        }
    }
    tasks.named("preBuild") { dependsOn(checkDshRuntime) }
    sourceSets.named("main") {
        assets.srcDir(dshRuntime.resolve("assets"))
        jniLibs.srcDir(dshRuntime.resolve("jni"))
    }
    sourceSets.named("debug") {
        java.srcDir("src/cua/kotlin")
        assets.srcDir("src/cua/assets")
    }
    sourceSets.named("profile") {
        java.srcDirs("src/debug/java", "src/debug/kotlin")
        aidl.srcDir("src/debug/aidl")
    }
    androidResources.noCompress.add("archive")
    packaging.jniLibs.useLegacyPackaging = true
    packaging.jniLibs.keepDebugSymbols += "**/librelink_*.so"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.relink.app"
        minSdk = 27
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        getByName("profile") {
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            if (localPreview) {
                signingConfig = signingConfigs.getByName("debug")
            }
        }
    }
}

androidComponents {
    onVariants { variant ->
        if (variant.buildType != "release" || localPreview) {
            variant.applicationId.set("app.rp.preview.flutterdev")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    for (variant in listOf("debug", "profile")) {
        add(variant + "Implementation", "dev.rikka.shizuku:api:13.1.5")
        add(variant + "Implementation", "dev.rikka.shizuku:provider:13.1.5")
    }
    implementation("androidx.webkit:webkit:1.16.0")
    implementation("androidx.media3:media3-exoplayer:1.9.2")
}

flutter {
    source = "../.."
}
