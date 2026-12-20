import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localPropertiesFile.reader(Charsets.UTF_8).use { reader ->
        localProperties.load(reader)
    }
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { stream ->
        keystoreProperties.load(stream)
    }
}

val sdkDirPath: String? = localProperties.getProperty("sdk.dir")
val installedNdkVersion: String? = sdkDirPath?.let { path ->
    file("$path/ndk")
        .listFiles()
        ?.filter { it.isDirectory }
        ?.map { it.name }
        ?.sorted()
        ?.lastOrNull()
}
val installedPlatforms: Set<String> = sdkDirPath?.let { path ->
    file("$path/platforms")
        .listFiles()
        ?.filter { it.isDirectory }
        ?.map { it.name }
        ?.toSet()
} ?: emptySet()
val preferredCompileSdkPlatform: String? = if ("android-${flutter.compileSdkVersion}" in installedPlatforms) {
    null
} else {
    installedPlatforms.sorted().lastOrNull()
}

android {
    namespace = "com.nearo.app_69"
    if (preferredCompileSdkPlatform != null) {
        val numericSdk = preferredCompileSdkPlatform.removePrefix("android-").toIntOrNull()
        if (numericSdk != null) {
            compileSdk = numericSdk
        } else {
            compileSdkVersion(preferredCompileSdkPlatform)
        }
    } else {
        compileSdk = flutter.compileSdkVersion
    }

    val flutterNdkInstalled = sdkDirPath?.let { file("$it/ndk/${flutter.ndkVersion}").isDirectory } ?: false
    ndkVersion = if (flutterNdkInstalled || installedNdkVersion == null) {
        flutter.ndkVersion
    } else {
        installedNdkVersion
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.nearo.app_69"
        minSdk = 26 // Android 8.0+
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = "1.95"
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        debug {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Redirect Flutter build intermediates outside Windows OneDrive Cloud Files folders:
// Dart 3.14 Directory.list(followLinks: false) yields phantom `..` entries on OneDrive
// reparse-point directories, causing flutter assemble's install_code_assets target to fail
// while pruning `native_assets/..`.
val flutterGradleUserHome = project.gradle.gradleUserHomeDir
val flutterProjectKey = rootProject.projectDir.absolutePath
    .hashCode()
    .toUInt()
    .toString(16)
    .padStart(8, '0')
extensions.findByType(com.android.build.api.variant.ApplicationAndroidComponentsExtension::class.java)
    ?.onVariants { variant ->
        val taskName = "compileFlutterBuild${variant.name.replaceFirstChar { it.uppercaseChar() }}"
        tasks.matching { it.name == taskName }.configureEach {
            if (this is com.flutter.gradle.tasks.FlutterTask) {
                val currentPath = intermediateDir?.absolutePath ?: ""
                if (currentPath.contains("OneDrive", ignoreCase = true)) {
                    val localDir = flutterGradleUserHome
                        .resolve("flutter-intermediates")
                        .resolve(flutterProjectKey)
                        .resolve(variant.name)
                    localDir.mkdirs()
                    intermediateDir = localDir
                }
            }
        }
    }
