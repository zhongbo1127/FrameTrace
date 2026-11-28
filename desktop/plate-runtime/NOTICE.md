# 本地车牌模型运行组件

此目录向 Windows x64 版提供私有的 Python 解释器、图像处理库及 CPU 推理运行时。所有运行组件均在发布前准备好。程序启动时通过 python311._pth 仅加载本目录和 packages，终端用户无需安装任何 Python 包。

| 组件 | 上游与版本 | 随包许可 |
| --- | --- | --- |
| CPython Windows embeddable package | [Python 3.11.9](https://www.python.org/downloads/release/python-3119/) | LICENSE.txt |
| NumPy 及轮包中的 OpenBLAS 等组件 | [NumPy 1.26.4](https://pypi.org/project/numpy/1.26.4/) | packages/numpy-1.26.4.dist-info/LICENSE.txt |
| OpenCV Python headless | [4.11.0.86](https://pypi.org/project/opencv-python-headless/4.11.0.86/) | packages/cv2/LICENSE.txt 和 LICENSE-3RD-PARTY.txt |
| ONNX Runtime CPU | [1.20.1](https://pypi.org/project/onnxruntime/1.20.1/) | packages/onnxruntime/LICENSE、ThirdPartyNotices.txt 和 Privacy.md |
| Microsoft Visual C++ x64 Redistributable | Visual Studio 2022 Build Tools 的 Visual C++ 14.44.35112 Redistributable 目录 | DLL 保留 Microsoft 签名及版权信息。[Microsoft 再分发说明](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files) |

编译或发布人员可运行 build_runtime.py 重建此目录。脚本的参数 --out 指定新的运行目录，--cache 指定轮包及 Python 压缩包下载缓存，--crt-dir 指向已安装的 Visual Studio Redistributable 中的 x64/Microsoft.VC143.CRT。artifacts.json 记录各二进制原始下载 URL 和 SHA-256，脚本会在解压前检查摘要。发布目录从 wheel 中选取 NumPy 运算、OpenCV 图像处理和 ONNX Runtime 推理文件。测试、编译头文件、未使用的训练工具以及 OpenCV 的额外 FFmpeg 插件不属于这个推理环境。

