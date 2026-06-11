# 足迹打开方式

> 项目路径：`/Users/lin/Documents/Travel`

## macOS 桌面版

开发调试启动：

```bash
cd "/Users/lin/Documents/Travel"
flutter run -d macos
```

如果已经构建过，也可以直接打开本地 App：

```bash
open "/Users/lin/Documents/Travel/build/macos/Build/Products/Debug/travel_mate.app"
```

如果 `open` 路径打不开，说明构建产物被清理过，重新执行：

```bash
cd "/Users/lin/Documents/Travel"
flutter run -d macos
```

## Chrome / Web 预览版

开发调试启动：

```bash
cd "/Users/lin/Documents/Travel"
flutter run -d chrome
```

启动成功后，终端会显示类似：

```text
http://localhost:xxxxx
```

这个 `localhost` 地址就是 Web 访问地址。每次端口可能不同，以终端显示为准。

## Web 静态构建路径

如需生成 Web 静态文件：

```bash
cd "/Users/lin/Documents/Travel"
flutter build web
```

生成目录：

```text
/Users/lin/Documents/Travel/build/web/
```

入口文件：

```text
/Users/lin/Documents/Travel/build/web/index.html
```

注意：Flutter Web 不建议直接双击 `index.html` 打开。开发阶段优先使用 `flutter run -d chrome`。
