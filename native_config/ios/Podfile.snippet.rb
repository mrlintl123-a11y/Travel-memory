# ios/Podfile 关键配置参考
# amap_flutter_map 要求 iOS 11+，photo_manager / geolocator 要求 iOS 12+

platform :ios, '13.0'   # 顶部这一行
use_frameworks!

# iOS 9+ 兼容（高德瓦片图）已在 Info.plist 配置 NSAllowsArbitraryLoads
# iOS 14+ 还需要在 Info.plist 加
#   NSPhotoLibraryUsageDescription
#   NSLocationWhenInUseUsageDescription
# （已在 native_config/ios/Info.plist.snippet.xml 准备好）

post_install do |installer|
  installer.pods_project.targets.each do |target|
    flutter_additional_ios_build_settings(target)
    target.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '13.0'
    end
  end
end
