# 足迹运行检查清单

> 更新时间：2026-06-04
>
> 这份清单按当前机器和项目状态整理，用来判断「足迹」现在能跑到哪一步、还缺哪些工具，以及这次跑通经验能否复用到后续新项目。

---

## 0. 当前结论

| 项目 | 当前状态 | 影响 |
|---|---|---|
| 项目代码 | 已就位：`/Users/lin/Documents/Travel` | 可继续开发 |
| Flutter SDK | 已安装：Homebrew cask `flutter 3.44.1` | 可用 |
| Dart | 已随 Flutter 可用，用户终端显示 Dart `3.12.1` | 可用 |
| 依赖 | `flutter pub get` 已成功 | 可用 |
| 静态检查 | `flutter analyze` 已显示 `No issues found` | 代码检查通过 |
| 原生工程 | 已有 `android/`、`ios/`、`macos/`、`web/` | 不需要再全量 `flutter create .` |
| macOS 运行 | 已跑通 | 当前主开发目标 |
| Chrome/Web 运行 | 已跑通 Web 预览模式 | 可用于界面预览，系统相册/本地保存为降级提示 |
| iOS 运行 | Xcode 已安装，但 Simulator runtime 未完全验证 | 后续真机/模拟器阶段再处理 |
| Android 运行 | Android SDK、Android Studio、JDK 未就绪 | 暂不能跑 Android |
| 高德地图 Key | 可选 | 不配置时应走占位/预览地图 |

macOS 备注：项目最低部署版本已调整为 macOS 11.0，并在 `pubspec.yaml` 里关闭 Swift Package Manager，当前 macOS 构建优先走 CocoaPods。这是为了满足 `gal` 插件的最低系统版本要求。

Web 备注：项目已为 Web 增加预览降级。相册导入、海报保存/分享、本地文件读取等依赖系统能力的功能，在 Web 上不会直接使用原生实现，而是显示占位提示或图片占位，避免 `dart:io`、`photo_manager`、`gal` 阻塞 Chrome 编译。

---

## 1. 依赖镜像设置

国内网络下建议每次新终端先设置镜像：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

如果要永久生效：

```bash
echo 'export PUB_HOSTED_URL=https://pub.flutter-io.cn' >> ~/.zshrc
echo 'export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn' >> ~/.zshrc
source ~/.zshrc
```

验证依赖：

```bash
cd "/Users/lin/Documents/Travel"
flutter pub get
flutter analyze
```

当前已验证：`flutter pub get` 成功，`flutter analyze` 无问题。

---

## 2. macOS 运行方式

用 macOS 桌面版验证完整初版界面和本地数据流：

```bash
cd "/Users/lin/Documents/Travel"
flutter run -d macos
```

预期看到：

1. 启动页「足迹」
2. 首次引导页
3. 权限申请页
4. 主地图页，未配置高德 Key 时显示占位/预览状态

如果终端报错，把从 `Launching lib/main.dart...` 到错误结尾的完整内容贴给 Codex。

---

## 3. Chrome/Web 运行说明

Web 预览模式已经跑通，启动命令：

```bash
cd "/Users/lin/Documents/Travel"
flutter run -d chrome
```

Web 当前定位是“界面和基础流程预览”，不是完整移动端能力替代：

- 地图页使用本地足迹预览地图，不加载高德原生插件。
- 相册导入页显示 Web 占位提示，不直接访问系统相册。
- 海报保存/分享页显示 Web 占位提示，不直接保存到系统相册。
- 本地图片路径在 Web 上无法读取时显示占位图；macOS 仍可读取本地文件。

这套降级可以保证 Chrome 启动和主要页面预览，但正式 Web 版若要支持照片上传、图片取色、海报下载，需要再做浏览器文件 API 版本。

---

## 4. iOS 工具链状态

已具备：

- Xcode 已安装：`/Applications/Xcode.app`
- `xcode-select -p` 指向：`/Applications/Xcode.app/Contents/Developer`
- CocoaPods 已安装并可用于 macOS 构建

缺失/异常：

- Simulator runtime 当前不可用，`flutter doctor` 曾提示无法获取 Simulator runtimes

验证 CocoaPods：

```bash
pod --version
```

初始化 Xcode：

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
xcrun simctl list runtimes
```

之后再跑 iOS：

```bash
cd "/Users/lin/Documents/Travel"
open -a Simulator
flutter devices
flutter run -d "iPhone 15"
```

首次 iOS 构建会自动执行 CocoaPods 依赖安装，可能需要 5-10 分钟。

---

## 5. Android 工具链状态

当前缺失：

- 未发现 Android SDK：`~/Library/Android/sdk` 不存在
- 未发现 `adb`、`sdkmanager`、`avdmanager`
- Java Runtime 未安装，`java -version` 报 `Unable to locate a Java Runtime`

安装 JDK 17：

```bash
brew install --cask zulu@17
echo 'export JAVA_HOME=$(/usr/libexec/java_home -v 17)' >> ~/.zshrc
source ~/.zshrc
java -version
```

安装 Android Studio：

```bash
brew install --cask android-studio
```

打开 Android Studio 后：

1. 进入 SDK Manager
2. 安装 Android SDK Platform
3. 安装 Android SDK Platform-Tools
4. 安装 Android Emulator
5. 在 Device Manager 创建并启动一个模拟器

然后执行：

```bash
flutter doctor --android-licenses
flutter doctor -v
flutter devices
flutter run -d emulator-5554
```

---

## 6. 高德地图 Key

初版不强制配置高德 Key。不配置时，地图页应降级为占位/预览状态，不应该阻塞 App 启动。

配置方式：

```bash
flutter run -d macos --dart-define=AMAP_KEY=你的key
```

iOS/Android 真机地图还需要对应平台 Key 和原生配置：

- iOS：`ios/Runner/Info.plist`
- Android：`android/app/src/main/AndroidManifest.xml`

注意：高德原生地图主要面向 iOS/Android；macOS/Web 初版应以预览地图或占位地图为主。

---

## 7. 常见问题

### `Got socket error trying to find package ... at https://pub.dev`

说明当前终端没有走国内镜像。先执行：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
flutter pub get
```

### `flutter analyze --no-pub` 通过，但 `flutter analyze` 卡在依赖

代码本身没问题，是联网解析依赖失败。先设置镜像，再跑完整命令。

### `pod: command not found`

通常是 CocoaPods 未安装或没有链接进 PATH。当前机器已处理过；如果未来新终端再次出现，先检查：

```bash
command -v pod
pod --version
brew link --overwrite cocoapods
```

### `Unable to locate Android SDK`

Android Studio / Android SDK 未安装或 Flutter 未配置 SDK 路径。先安装 Android Studio，再跑：

```bash
flutter doctor -v
```

### `Unable to locate a Java Runtime`

安装 JDK 17：

```bash
brew install --cask zulu@17
```

### `Dart library 'dart:io' is not available on this platform`

这是 Web 编译限制。本项目当前已对已有相册导入、海报保存/分享、本地图片读取做了 Web 预览降级。后续如果新增页面再次直接引用 `dart:io`、`photo_manager`、`gal`、`path_provider` 等移动/桌面能力，需要继续使用条件导入或 Web 占位实现。

### Swift Package Manager 插件提示

类似：

```text
The following plugins do not support Swift Package Manager...
```

这是 Flutter 对未来版本的兼容提醒，目前不是阻塞错误。

### `gal requires minimum platform version 11.0`

这是 macOS 最低部署版本问题，不是 Flutter SDK 版本问题。项目已将：

- `macos/Podfile` 调整为 `platform :osx, '11.0'`
- `macos/Runner.xcodeproj/project.pbxproj` 调整为 `MACOSX_DEPLOYMENT_TARGET = 11.0`
- `pubspec.yaml` 调整为 `flutter.config.enable-swift-package-manager: false`

修改后需要重新生成缓存：

```bash
flutter clean
flutter pub get
flutter run -d macos
```

---

## 8. 当前建议顺序

1. 日常开发优先跑 `flutter run -d macos`，验证完整本地功能。
2. 做布局和视觉检查时跑 `flutter run -d chrome`，验证 Web 预览模式。
3. 提交前跑 `dart format lib` 和 `flutter analyze --no-pub`。
4. 需要 iOS 真机/模拟器时，再验证 Simulator runtime 和签名。
5. 需要 Android 时，先安装 JDK 17、Android Studio 和 Android SDK。

---

## 9. 本次跑通复盘

### 已解决的问题

1. Flutter SDK 已安装并能完成依赖解析。
2. 国内依赖源问题已通过 `PUB_HOSTED_URL` 和 `FLUTTER_STORAGE_BASE_URL` 规避。
3. CocoaPods 已安装并链接，macOS 插件可以进入构建。
4. `gal` 插件要求 macOS 11.0，项目已把 macOS deployment target 从 10.15 升到 11.0。
5. 项目已关闭 Swift Package Manager，当前 macOS 构建统一走 CocoaPods，减少 SPM 与旧插件兼容问题。
6. 高德 Flutter 插件与当前 Flutter 版本存在 `hashValues` 兼容问题，桌面/Web 主链路已移除高德直接编译依赖。
7. Web 已通过条件导入和占位页处理 `dart:io`、系统相册、保存到相册、海报分享等平台差异。

### 以后新项目是否能一次跑通

不能保证任何新项目都“一次性无脑跑通”，但这次已经把本机 Flutter 开发环境的基础问题解决了。以后新 Flutter 项目通常会更顺，尤其是：

- Flutter / Dart 已可用。
- Homebrew 和 CocoaPods 已可用。
- 国内镜像配置流程已明确。
- macOS 桌面运行流程已验证。
- Web 平台的常见限制已经明确。

新项目仍然可能因为依赖不同而需要单独适配：

- 如果用了系统相册、文件系统、相机、地图、蓝牙、推送等原生插件，要确认它们是否支持 Web/macOS。
- 如果插件最低平台版本高于模板默认值，要调整 `MACOSX_DEPLOYMENT_TARGET` 或 iOS deployment target。
- 如果插件不支持 Swift Package Manager，可以在 `pubspec.yaml` 中关闭 SPM，先走 CocoaPods。
- 如果要跑 Android，仍需安装 JDK 17、Android Studio 和 Android SDK。

### 新 Flutter 项目推荐启动模板

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn

flutter create my_app
cd my_app
flutter pub get
flutter analyze
flutter run -d chrome
flutter run -d macos
```

如果新项目包含 macOS 原生插件，建议预先检查：

```bash
pod --version
flutter doctor -v
```

如果遇到 Swift Package Manager 插件兼容问题，可先在 `pubspec.yaml` 中加入：

```yaml
flutter:
  config:
    enable-swift-package-manager: false
```

然后重新生成：

```bash
flutter clean
flutter pub get
flutter run -d macos
```
