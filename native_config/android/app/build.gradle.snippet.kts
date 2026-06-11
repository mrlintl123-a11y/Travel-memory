// android/app/build.gradle (app 模块) 关键配置参考
// 实际文件在 `flutter create .` 之后生成，请把以下字段合并进去

android {
    namespace = "com.travel.mate"

    // 关键：photo_manager / geolocator / amap_flutter_map 都要求 >= 21
    defaultConfig {
        applicationId = "com.travel.mate"
        minSdk = 23                  // photo_manager 推荐 23
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
}
