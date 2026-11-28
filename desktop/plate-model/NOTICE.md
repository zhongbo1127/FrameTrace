# 离线中文车牌模型

实体号牌四角定位及中文号牌序列识别使用 HyperLPR3 的 20230229 模型。项目作者为 Jingyu Yan、Jack Yu 和 XiaoXiao，Python 包由 HyperInspire 发布。随附模型来自作者在 hyperlpr3 0.1.3 包中配置的发行地址，按上游 Apache License 2.0 随包分发。许可全文见本目录下的 LICENSE-HyperLPR.txt。

- 项目与许可：[HyperLPR](https://github.com/szad670401/HyperLPR)、[Apache License 2.0](https://github.com/szad670401/HyperLPR/blob/master/LICENSE)。
- 模型来源：[上游模型地址配置](https://github.com/szad670401/HyperLPR/blob/master/Prj-Python/hyperlpr3/config/settings.py)、[作者发布的模型包](http://hyperlpr.tunm.top/raw/20230229.zip)、[版本对应的 PyPI 包](https://pypi.org/project/hyperlpr3/0.1.3/)。
- 发布模型压缩包 SHA-256 为 ce1cb895dc754a1bf6b50f99f4d745c0a8e1bcd5fecd02ca9b66ad7c24dae15e。
- 四角检测 y5fu_640x_sim.onnx 的 SHA-256 为 0306de937471b87f56eb3f5620815e7e7058f8ab7428e0734fc64627cc4d716c。
- 号牌识读 rpv3_mdict_160_r3.onnx 的 SHA-256 为 8fb08b5db2adeccf43b05006bbbf409e4659d08d72e46a62631c00ff751eaeb3。

帧迹本地实现保留上游识别字符表、模型输入及输出约定，新增姿态搜索、透视矫正、原片时间戳取样、多帧时空关联和本地进度回传。模型文件保持原样。两个模型从本文件夹直接读取，推理使用 ONNX Runtime CPU。开发者可以用上述校验值核对模型来源，使用软件时无需联网。
