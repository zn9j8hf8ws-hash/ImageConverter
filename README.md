# 图片格式转换 App 源码（v2.1.0）

一个 macOS 原生小工具：批量改图片格式、改尺寸、加 logo 水印。

原本（v1.0）只能改格式，源码已于 2026-12-08 从 Codex 会话记录恢复，并在此基础上重写。

## 文件

| 文件 | 作用 |
| --- | --- |
| `ImageConverter.swift` | AppKit 界面：拖拽、缩略图网格、参数设置、进度条、logo 预览 |
| `converter.py` | 实际处理逻辑：缩放、压 logo、编码，由 Swift 通过 `python3` 调用 |
| `Info.plist` | Bundle 配置（CFBundleIconFile = AppIcon） |
| `build/converter_app` | 编译产物（= App 内 Contents/MacOS/ImageConverter） |
| `build/AppIcon.icns` | 从 `~/Documents/应用图标/格式转换.png` 生成的全套图标 |

## Logo 模板

模板存放在用户目录，可随时手工增删：

```
~/Library/Application Support/图片格式转换/logos/*.png
```

- App 不内置任何 logo，模板全部来自该目录；可在界面里用「自定义...」选图后保存为模板
- 下拉每次展开都会重新扫描该目录，往文件夹里丢一个 PNG，不用重启就能选
- 在界面里用「自定义...」选图后，会询问是否保存为模板，保存时统一转成 PNG 存进该目录
- 下拉右侧的 ✕ 只对「当前选中的模板」生效，删除会连同文件一起删；**只能删 logos 目录内的文件**，自定义选的目录外文件不会被删

## 命令行用法

```bash
converter.py <format|keep> <size|-> <quality> <logo|-> <mode> <file1> [file2 ...]
```

- `format`：目标扩展名，`keep` 保持原格式
- `size`：正方形边长（`800` 或 `800x800`），`-` 不改尺寸
- `quality`：JPG / WebP 质量 50–100（PNG 等无损格式忽略）
- `logo`：PNG 路径，`-` 不加；贴图固定距左 20px、距顶 20px，按原始像素不缩放
- `mode`：非正方形图处理方式：`crop` 居中裁剪 / `blur` 模糊背景 / `stretch` 边缘拉伸 / `white` 白边

处理顺序：**按 EXIF 摆正 → 缩放到目标尺寸 → 叠加 logo → 一次编码**

输出协议（stdout，每行一条）：

```
PROGRESS:<已处理>:<总数>
OK:<源文件名>:<输出文件名>
NONE:<源文件名>:<原因>
SKIP:<源文件名>:<原因>
DONE:<成功>:<跳过>
```

## 输出规则

- 输出到**原图所在目录**
- 改了尺寸 → 文件名加 `_800x800`；加了 logo → 再加 `_logo`
- 后缀跟随目标格式；重名自动追加 `_1`、`_2`
- 尺寸不变、格式不变、且不加 logo → 报「无需处理」，不产生文件
- 非正方形图填了尺寸时按「非方图」下拉处理成正方形：
  - 裁剪：居中裁成最大正方形再缩放（不补边、无损内容裁掉）
  - 模糊背景（默认）：整张图放大铺满并高斯模糊作底，中间贴等比缩小后的原图
  - 边缘拉伸：取最外 2–3 个像素平均色，逐行/逐列向外铺满两侧
  - 白边：补纯白色
- 尺寸留空时不缩放、不补边，只改格式 / 加 logo
- 透明图转 JPG 时铺白底，不会变黑

## 构建

```bash
cd /Users/liu/Documents/图片格式转换

# 1. 编译（模块名必须是 converter_app）
swiftc -O -o build/converter_app \
    -framework AppKit -framework UniformTypeIdentifiers ImageConverter.swift

# 2. 生成图标（源图 1024×1024）
rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
SRC="$HOME/Documents/应用图标/格式转换.png"
for s in 16 32 64 128 256 512 1024; do
  sips -z $s $s "$SRC" --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
done
cp build/AppIcon.iconset/icon_32x32.png     build/AppIcon.iconset/icon_16x16@2x.png
cp build/AppIcon.iconset/icon_64x64.png     build/AppIcon.iconset/icon_32x32@2x.png
cp build/AppIcon.iconset/icon_256x256.png   build/AppIcon.iconset/icon_128x128@2x.png
cp build/AppIcon.iconset/icon_512x512.png   build/AppIcon.iconset/icon_256x256@2x.png
cp build/AppIcon.iconset/icon_1024x1024.png build/AppIcon.iconset/icon_512x512@2x.png
rm -f build/AppIcon.iconset/icon_64x64.png build/AppIcon.iconset/icon_1024x1024.png
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns

# 3. 装进 App
APP="/Applications/图片格式转换.app"
cp build/converter_app "$APP/Contents/MacOS/ImageConverter"
cp converter.py        "$APP/Contents/Resources/converter.py"
cp build/AppIcon.icns  "$APP/Contents/Resources/AppIcon.icns"
cp Info.plist          "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/MacOS/ImageConverter" "$APP/Contents/Resources/converter.py"
xattr -d com.apple.quarantine "$APP" 2>/dev/null || true
touch "$APP"
```

## 运行依赖

- 系统 `python3` + Pillow **11.3 及以上**（Pillow 自带 AVIF 读写，无需额外插件）
- 当前实际生效的解释器是 `/Applications/Xcode.app/.../usr/bin/python3`（3.9.6 + Pillow 11.3.0）
- 注意：App 通过 `/usr/bin/env python3` 找解释器，取决于启动时的 PATH。若 Xcode 被卸载或该 Pillow 被清掉，所有格式都会报「缺模块」

## 已知限制

- 未签名、未公证，只在本机可用；拷到别的机器会被 Gatekeeper 拦截
- GIF 动图只处理第一帧，缩放后变静态图（当前按「照样处理」执行）
- 质量滑块对 PNG / BMP / TIFF / GIF 无效，选中这些格式时界面会置灰
- 缩略图上的 logo 预览只反映位置和大小比例，看不清 logo 细节
