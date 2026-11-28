# 帧迹 · FrameTrace

把行车记录仪里出现过的车牌变成可以点击的时间点。在 Windows 电脑上导入一段录像，选中一个号码，就能回到这辆车出现的画面。视频和识别结果都留在本机。

Find where a vehicle appears in your dashcam footage. Import a recording on a Windows PC, select a plate, and jump to the frames where it was seen. The video and recognition results stay on your computer.

**Windows 11 x64** · **简体中文 / English** · [下载 Windows 版 / Download for Windows](https://github.com/zhongbo1127/FrameTrace/releases/latest)

![English player showing a color-matched plate box, timeline flags and three sightings in the included synthetic video](docs/images/frametrace-player.png)

*随包合成示例：两块车牌，三次出现。 / The bundled synthetic clip contains two plates across three sightings.*

[中文介绍](#zh) · [English overview](#en) · [从源码构建 / Build from source](#build)

<a id="zh"></a>

## 中文介绍

### 可以用它做什么

- **回看行车录像。** 拖入 MP4、MOV 等常见视频，或直接导入 TeslaCam 文件夹。需要转换的编码会在本机生成兼容预览。切换摄像头或分段后，右栏只显示当前文件的结果，时间从该段的 00:00 算起。
- **从号码找到画面。** 右栏可以搜索车牌，查看它每次出现的时间段和用于核对的原始帧。画面中的框、右栏标题和进度条上的首次出现小旗共用一种颜色。点击小旗会暂停并跳转。
- **回看没读清的牌。** 检测器找到疑似牌面、但字符证据不足时，时间轴上会出现问号。点击问号可回到代表帧，虚线框指出需要查看的位置。
- **离线分析。** 模型、解码器和 CPU 推理组件均随包提供，无需第三方 AI 账号或独立显卡。识别范围为常见的中国大陆七位普通号牌和八位新能源号牌。界面可随时切换中英文，识别结果会保留。

### 它是怎样开发出来的

第一步是做好回放和定位。TeslaCam 会把一次行程拆成多个文件和机位，因此每一条识别记录都关联到具体文件和原片时间。确认号码至少需要三个不同原始帧的读数支持，并逐位核对字符。同一帧经过旋转、增强或多个引擎处理，仍只计一票。

实拍暴露了整帧缩小和单行读字的局限。帧迹加入 HyperLPR3 与 YOLOv9-T 两套定位模型，对难读区域放大复查，并用 PP-OCRv4 辅助读字。在一段白天公交样片中，原先读出了两块车牌，公交车的双排黄牌一直漏读。将上下两行展开、由两个识读器复核后，这块黄牌在三个原始帧上得到确认，同一段录像最终读出了三块牌。

夜拍、斜拍和雨雾样片也改变了复核方式。播放器按原片方向对齐车牌框，识别器会尝试旋转、低光增强和局部对比度增强。一次团雾测试中，两行字幕曾被标为疑似车牌。复用 OCR 结果过滤字幕后，这两个误标消失，约 8.17 秒处真正被模糊处理的车牌仍能通过问号回看。过曝、遮挡或距离太远时，仍可能漏读。

### 第一次使用

从发行页下载 `FrameTrace-Windows-x64.zip`，完整解压后打开 `帧迹.exe` 或 `FrameTrace.exe`。可以先导入随包 **示例录像** 文件夹中的 MP4，再点击一面小旗体验回看。窗口顶部可选择「简体中文」或「English」，软件会记住选择。[中文使用说明](desktop/使用说明.txt)

<a id="en"></a>

## English overview

### What you can do

- **Review dashcam recordings.** Drop in common video files such as MP4 or MOV, or import a TeslaCam folder. FrameTrace creates a compatible local preview when the codec requires one. Selecting a different camera or segment updates the sidebar. Each file has its own timeline starting at 00:00.
- **Go from a plate number to the footage.** Search the sidebar for a number to see each sighting and the source frames that support it. A box in the video shares its color with the sidebar heading and a flag at the first sighting. Click the flag to pause at that frame.
- **Inspect unread plates.** A question mark marks a likely plate whose characters could not be confirmed. Click it to review a representative frame. A dashed outline shows where to look.
- **Work offline.** The download includes the models, decoder and CPU inference runtime. No AI service account or dedicated GPU is required. Both interface languages recognize common seven-character mainland Chinese plates and eight-character new-energy plates. You can switch languages while reviewing a recording.

### How it was developed

The first problem was getting back to the right frame. TeslaCam splits a drive across files and camera views, so each sighting is tied to its source file and timestamp. Confirming a number requires agreement across at least three distinct source frames, with evidence for each character. Rotating, enhancing or reading one frame with several models still gives it only one vote.

Road footage exposed the limits of shrinking a whole frame and reading every plate as a single line. FrameTrace now uses HyperLPR3 and YOLOv9-T to locate plates, zooms in on difficult regions and uses PP-OCRv4 as a second reader. An early scan of a daylight bus clip found two plates and missed the bus’s two-line yellow plate. After the two rows were laid out as one line, both readers agreed across three original frames. The same clip yielded three confirmed plates.

Night, tilted-camera and bad-weather clips shaped the review tools. The player aligns boxes with the video’s display orientation, and the reader can try rotated views, low-light enhancement and local contrast enhancement. In one fog clip, two subtitles picked up question marks. Filtering them using the OCR text removed both false markers and retained the blurred plate at about 8.17 seconds for manual review. Glare, occlusion and distant plates can still prevent a reliable reading.

### First run

Download `FrameTrace-Windows-x64.zip` from Releases, extract the whole archive and open `FrameTrace.exe`. Import the MP4 in the included **示例录像** folder and click a timeline flag. Choose **English** or **简体中文** from the menu at the top. FrameTrace remembers the selection. [English user guide](desktop/USAGE.en.txt)

<a id="build"></a>

## 从源码构建 / Build from source

在 Windows 11 x64 上，使用 64 位 Windows PowerShell 5.1 和 .NET Framework 4.x C# 编译器。在仓库根目录执行下列命令，先从对应版本的发行包还原依赖，再运行测试并构建。 / On Windows 11 x64, use 64-bit Windows PowerShell 5.1 and the .NET Framework 4.x C# compiler. From the repository root, restore dependencies from the matching release ZIP, run the recognition tests, then build.

```powershell
.\Restore-Dependencies.ps1 -Archive "$env:USERPROFILE\Downloads\FrameTrace-Windows-x64.zip"
.\desktop\plate-runtime\python.exe -I -B .\desktop\tests\test_plate_validation.py
.\desktop\Build-Release.ps1
```

还原脚本逐文件校验 SHA-256，也可通过 `-Sha256` 验证整个压缩包，或通过 `-ReleaseUrl` 指定 HTTPS 发行文件地址。 / The restore script verifies each dependency against its pinned SHA-256. Use `-Sha256` to verify the entire ZIP or `-ReleaseUrl` to supply an HTTPS asset URL. [Dependency checksums](dependencies.lock)

第三方组件来源与许可 / Third-party sources and notices: [HyperLPR3](desktop/plate-model/NOTICE.md) · [YOLOv9-T and PP-OCRv4](desktop/plate-model/NOTICE-Ensemble.md) · [Python and ONNX Runtime](desktop/plate-runtime/NOTICE.md) · [FFmpeg](desktop/media-tools/NOTICE.md)
