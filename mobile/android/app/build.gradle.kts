import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

val dartDefines: Map<String, String> = (project.findProperty("dart-defines") as String?)
    ?.split(",")
    ?.mapNotNull { entry ->
        runCatching {
            String(Base64.getDecoder().decode(entry.trim()))
        }.getOrNull()?.split("=", limit = 2)?.takeIf { it.size == 2 }
    }
    ?.associate { it[0] to it[1] }
    ?: emptyMap()

val enableFirebaseAnalytics: Boolean =
    dartDefines["ENABLE_ANALYTICS"]?.lowercase()?.toBooleanStrictOrNull() ?: false

val releaseSigningPropertiesFile = rootProject.file("key.properties")
val releaseSigningProperties = Properties().apply {
    if (releaseSigningPropertiesFile.isFile) {
        releaseSigningPropertiesFile.inputStream().use { input -> load(input) }
    }
}
val releaseSigningFields = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val releaseSigningConfigured = releaseSigningFields.all { field ->
    !releaseSigningProperties.getProperty(field).isNullOrBlank()
}
val validateReleaseSigning = tasks.register("validateReleaseSigning") {
    doLast {
        val missing = releaseSigningFields.filter { field ->
            releaseSigningProperties.getProperty(field).isNullOrBlank()
        }
        if (missing.isNotEmpty()) {
            throw GradleException(
                "Release signing is not configured. Set ${missing.joinToString()} in " +
                    "mobile/android/key.properties using the owner-controlled upload key. " +
                    "See mobile/android/key.properties.example."
            )
        }
        val keystore = rootProject.file(releaseSigningProperties.getProperty("storeFile"))
        if (!keystore.isFile) {
            throw GradleException(
                "The release keystore configured in mobile/android/key.properties was not found."
            )
        }
    }
}

tasks.configureEach {
    if (name.endsWith("Release") &&
        (name.startsWith("package") || name.startsWith("bundle") || name.startsWith("assemble"))) {
        dependsOn(validateReleaseSigning)
    }
}

android {
    namespace = "com.cric.turf_score"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Application ID matches Firebase google-services.json
        applicationId = "com.cric.turf_score"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["enableFirebaseAnalytics"] = enableFirebaseAnalytics.toString()
    }

    signingConfigs {
        if (releaseSigningConfigured) {
            create("release") {
                storeFile = rootProject.file(releaseSigningProperties.getProperty("storeFile"))
                storePassword = releaseSigningProperties.getProperty("storePassword")
                keyAlias = releaseSigningProperties.getProperty("keyAlias")
                keyPassword = releaseSigningProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles("proguard-rules.pro")
            if (releaseSigningConfigured) {
                signingConfig = signingConfigs.getByName("release")
            }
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
