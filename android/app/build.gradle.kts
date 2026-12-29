plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// reader.js dùng chung với bản iOS.
val sharedAssets = layout.buildDirectory.dir("sharedAssets")
val copyReader = tasks.register<Copy>("copyReader") {
    from("../../Resources/reader.js")
    into(sharedAssets)
}

android {
    namespace = "com.canhan.egov"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.canhan.egov"
        minSdk = 26
        // 34: dịch vụ chạy ngầm không bị Android 15 giới hạn 6 giờ mỗi ngày.
        targetSdk = 34
        versionCode = 1
        versionName = "1.0.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        resourceConfigurations += listOf("vi")
    }
    signingConfigs {
        val key = System.getenv("EGOV_KEY_FILE")
        if (!key.isNullOrEmpty()) create("release") {
            storeFile = file(key)
            storeType = "pkcs12"
            storePassword = System.getenv("EGOV_KEY_PASSWORD")
            keyAlias = "egov"
            keyPassword = System.getenv("EGOV_KEY_PASSWORD")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // Không có khoá riêng (máy kiểm thử) thì ký tạm bằng khoá debug.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    sourceSets["main"].assets.srcDir(sharedAssets)
    lint { checkReleaseBuilds = false }
}

tasks.named("preBuild") { dependsOn(copyReader) }

dependencies {
    val compose = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(compose)
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}
