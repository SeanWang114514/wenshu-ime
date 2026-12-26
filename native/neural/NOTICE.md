# native/neural — 第三方来源与许可声明

本目录中的文件来自三处，许可分别如下。发布或再分发时请保留本文件、`LICENSE` 与
`third_party/lua-5.4.9/LICENSE`。

## 1. 推理引擎（chinese-ime-lm / msime 工程）

以下文件逐字复制自 `D:\VibeCoding\temp-msime\engine\neural\`，未改动算法代码：

| 文件 | 来源 |
| --- | --- |
| `sentence_model.h` | 上游 `engine/neural/sentence_model.h` |
| `sentence_model.cpp` | 上游 `engine/neural/sentence_model.cpp` |
| `json.h` | 上游 `engine/neural/json.h` |
| `int8_linear_avx2.h` | 上游 `engine/neural/int8_linear_avx2.h` |
| `int8_linear_avx2.cpp` | 上游 `engine/neural/int8_linear_avx2.cpp` |

上游项目：**chinese-ime-lm**（<https://github.com/metasequoiaime/chinese-ime-lm>），
release `rerank-v2-safetensors`。上游 C++ 推理代码是该项目 Apache-2.0 参考实现
（`reference/`）的移植；模型权重在 safetensors 的 `__metadata__["license"]` 中标注为
**Apache-2.0**。_weights 未重新训练_：仓库中的
`packaging/assets/neural/sentence-model.safetensors`（`rerank-6x256.safetensors`, keyboard 预设）
和 `sentence-model-desktop.safetensors`（`rerank-8x448.safetensors`, desktop 预设）由上游
ONNX Runtime 文件经 `scripts/convert-rerank-model.py` 转换而来。

训练数据来源（按上游 NOTICE）：中文 C4（ODC-BY，<https://huggingface.co/datasets/allenai/c4>）、
FineWeb-2 cmn_Hani（ODC-BY，<https://huggingface.co/datasets/HuggingFaceFW/fineweb-2>）、
LCCC（MIT，<https://github.com/thu-coai/CDial-GPT>），以及 chinese-ime-lm 项目用
DeepSeek deepseek-v4-pro 生成的单侧合成对话（DeepSeek 服务条款，输出归用户所有并可用于训练其他模型，
<https://cdn.deepseek.com/policies/en-US/deepseek-terms-of-use.html>）；合成部分已标记。

## 2. Lua 5.4.9 头文件

`third_party/lua-5.4.9/` 中的 `lua.h`、`luaconf.h`、`lauxlib.h`、`lualib.h` 来自官方
Lua 5.4.9 源码包（<https://www.lua.org/ftp/lua-5.4.9.tar.gz>，
sha256 `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`），
与官方 `src/` 下四个文件逐字节一致。许可见 `third_party/lua-5.4.9/LICENSE`（MIT：
Copyright © 1994–2026 Lua.org, PUC-Rio）。只作为编译期声明使用，没有把 Lua 实现链接进本模块：
Lua C API 从已安装的 `rime.dll` 按符号名导入。

## 3. 本模块新增代码

`wenshu_neural.cpp`（Lua 包装）、`luahost.cpp`（仅测试宿主）与 `tests/*.lua` 是为文枢输入法新增的代码；
本目录作为文枢仓库的一部分，按仓库许可分发：`LICENSE`（GNU GPL v3，与
`packaging/assets/neural/MSIME-WINDOWS-LICENSE.txt` 相同）。

## 4. 构建产物

`dev/temp/neural/` 下的 dll/exe/obj/测试输出是本机构建与验证产物，不属于源码交付内容。构建脚本
`dev/scripts/build-neural.ps1` 只读取 `C:\Program Files\Wenshu\rime.dll`，不修改已安装输入法，
不联网安装工具，不推送远程仓库。
