import groovy.json.JsonSlurper
import java.net.URI

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val operationsApplicationId = "com.nags.operations.flutter"
val remotePushOrigin = providers.gradleProperty("nagsRemotePushApiOrigin").orNull
if (remotePushOrigin != null) {
    val uri = runCatching { URI(remotePushOrigin) }.getOrNull()
    require(uri != null && uri.scheme == "https" && !uri.host.isNullOrBlank() &&
        uri.userInfo == null && uri.query == null && uri.fragment == null &&
        uri.path.isEmpty() && uri.port in -1..65_535 && uri.port != 443 &&
        uri.host == uri.host.lowercase()
    ) { "Use a canonical HTTPS API origin to enable NAGS remote push." }
    val projectId = providers.gradleProperty("nagsRemotePushProjectId").orNull
    require(!projectId.isNullOrBlank()) { "Supply the approved Firebase project for remote push." }
    val clientFile = file("google-services.json")
    require(clientFile.isFile) { "Provision a matching Android Firebase client file to enable remote push." }
    val json = runCatching { JsonSlurper().parse(clientFile) as? Map<*, *> }.getOrNull()
    val clients = json?.get("client") as? List<*>
    require((json?.get("project_info") as? Map<*, *>)?.get("project_id") == projectId &&
        clients.orEmpty().any {
            val client = (it as? Map<*, *>)?.get("client_info") as? Map<*, *>
            (client?.get("android_client_info") as? Map<*, *>)?.get("package_name") ==
                operationsApplicationId
        }
    ) { "The Firebase client does not match the approved project and Flutter app." }
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.nags.operations.flutter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    buildFeatures.buildConfig = true

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = operationsApplicationId
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "REMOTE_PUSH_ORIGIN", "\"" + remotePushOrigin.orEmpty() + "\"")
        manifestPlaceholders["nagsRemotePushEnabled"] = (remotePushOrigin != null).toString()
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation(platform("com.google.firebase:firebase-bom:35.1.0"))
    implementation("com.google.firebase:firebase-messaging")
    implementation("androidx.work:work-runtime-ktx:2.12.0")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
