# 随包的第二套离线模型

模型均以原始 ONNX 内容随软件提供。文件名按本地加载路径调整。软件在 PC 的 CPU 上运行推理。

## YOLOv9-T 车牌定位

作者 ankandrew 在 Open Image Models 发布了该模型。原始文件为 `yolo-v9-t-640-license-plates-end2end.onnx`，本机文件为 `yolov9-t-plate.onnx`，SHA-256 为 `c3c1026ca7d0585dd88084d68182dd897113712fa734ae1557ca70174440c076`。[发布原件](https://github.com/ankandrew/open-image-models/releases/download/assets/yolo-v9-t-640-license-plates-end2end.onnx)

仓库采用 MIT 许可，随附 `LICENSE-OpenImageModels.txt` 为仓库许可全文。作者在关于权重的讨论中说明仓库采用 MIT，并表示训练代码的 GPL 条款对权重是否适用尚不确定。该回复没有单独明确权重的商业许可。[仓库许可](https://github.com/ankandrew/open-image-models/blob/main/LICENSE) · [作者说明](https://github.com/ankandrew/open-image-models/issues/14)

## PP-OCRv4 中文文字识别

PaddlePaddle/PaddleOCR 提供原始模型，RapidAI/RapidOCR 转换并发布了 ONNX 文件。RapidOCR 在版本 v3.10.0 模型清单中登记的 `ch_PP-OCRv4_rec_mobile.onnx` 以 Apache License 2.0 提供。本机文件为 `ppocrv4-ch-rec.onnx`，SHA-256 为 `48fc40f24f6d2a207a2b1091d3437eb3cc3eb6b676dc3ef9c37384005483683b`。输入按中文字行模型的方式归一化，推理时从文件中读取字符表。Apache License 2.0 全文见本目录的 `LICENSE-HyperLPR.txt`。[模型原件](https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv4/rec/ch_PP-OCRv4_rec_mobile.onnx) · [模型许可与归属](https://github.com/RapidAI/RapidOCR/blob/main/python/MODEL_LICENSES.md) · [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)
