# 随附的本地媒体工具

此目录的 ffmpeg.exe 和 ffprobe.exe 供 Windows x64 使用。它们在本机读取和处理用户选定的视频。此次构建关闭网络协议，只启用文件与管道输入输出。应用通过独立进程调用这些工具。

## 版本与来源

FFmpeg 8.1.3，版权属于 FFmpeg 开发者。此构建的 FFmpeg 许可为 GNU Lesser General Public License 2.1 或更高版本。工具基于官方发布源代码直接编译。上游源代码、构建时的单行头文件兼容改动、完整配置和重建命令附在 source 目录。开发界面和 OCR 不链接 FFmpeg 库。

- 上游项目与源码发布页：[FFmpeg 官方发布](https://ffmpeg.org/releases/)。
- 对应压缩包：[ffmpeg-8.1.3.tar.xz](https://ffmpeg.org/releases/ffmpeg-8.1.3.tar.xz)，SHA-256 为 7138d28c96d9d3e3af4ee3d8cad72741f8ffb40da90c1112235dea3ecd3178a3。
- 编译工具为 w64devkit x64 v2.11.0，下载文件 SHA-256 为 54c2bb9962e8a30c8270e34c5efc3d5fee579f53087fa7d435b95fbba2af7b2b。[编译器项目](https://github.com/skeeto/w64devkit/releases/tag/v2.11.0)
- FFmpeg 完整许可见 COPYING.LGPLv2.1。MinGW-w64 运行库许可与归属见 COPYING.MinGW-w64-runtime.txt。

## 从附带源码重建

在 Windows 的 w64devkit shell 中解压 source/ffmpeg-8.1.3.tar.xz，进入解压后的 ffmpeg-8.1.3 目录，再用 sh 执行随附的 build.sh。最终的 ffmpeg.exe 和 ffprobe.exe 可替换此目录中的对应工具。工具不需要在使用前下载资源。


