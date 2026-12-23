# 第三方开源许可声明（Third-Party Notices）

本文件随 App 一同打包（`assets/THIRD_PARTY_NOTICES.md`），列明本应用内含 / 使用的第三方开源内容及其许可条款。

---

## ECDICT（离线词典）

- **项目**：[ECDICT](https://github.com/skywind3000/ECDICT) — 免费开源的英汉词典数据库
- **作者**：Skywind（skywind3000@gmail.com）
- **许可**：MIT License
- **本应用中的使用位置**：`assets/dict_v3.json`（随 APK 打包的离线词库），以及由它在运行时确定性推导出的
  「词典推导」语义图内容（词族 / 派生词 / 搭配关系、中心词简释首行、音标、考试标签）
- **另含**：`assets/semantic_graph/confusable.json` —— 由 ECDICT 官方 `resemble.txt`（形近词组 + 中文辨析，
  同样 MIT 许可）构建而来，用于「词典推导」语义图的**形近易混**关系
- **使用方式**：完全离线、只读，不联网请求 ECDICT 任何接口；不向 ECDICT 作者发送任何数据

### MIT License（原文照录）

```
MIT License

Copyright (c) 2013-2021 Skywind (skywind3000@gmail.com)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

---

## 语义图「精图」内容包（`assets/semantic_graph/*.json`）

- **作者**：本项目自编
- **许可**：随项目自用（不含任何第三方词典释义文本或例句原文）
- **核验依据**：2026-12-21 联网核对剑桥词典 / 牛津学习者词典 / Merriam-Webster / 有道词典 / 海词词典 等公开词条，
  **仅用于判断关系是否成立、搭配是否地道、义项范围如何限定**，不复制、不搬运其释义或例句原文；
  中文简释与例句均为本项目自撰
- **详见**：`assets/semantic_graph/LICENSES.md`

---

## 精选短语 / 搭配包（`assets/semantic_graph/collocations.json`）

- **项目**：[open-learner-dict](https://github.com/greypapl/open-learner-dict) — 开源结构化英汉双解词典
- **作者**：greypapl / open-learner-dict contributors
- **许可**：**Creative Commons Attribution-ShareAlike 4.0 International（CC BY-SA 4.0）**
- **本应用中的使用位置**：`assets/semantic_graph/collocations.json`（16,264 条精选短语与搭配，
  取自该项目的 `phrases.csv` + `collocations.csv`，经护栏过滤：2–6 词、成分词在常用词库、无专业领域标记），
  并入运行时短语索引，用于语义图「常用搭配」节点与词族分区
- **使用方式**：完全离线、只读；不联网请求该项目任何接口，不向作者发送任何数据
- **署名与许可原文**：`assets/semantic_graph/LICENSES.md`（已附 CC BY-SA 4.0 声明与来源链接）
- **相同方式共享（ShareAlike）**：本数据包及其衍生内容以 CC BY-SA 4.0 对外提供；
  本应用其余代码与资源的许可不受此条款约束
- **来源校验**：v1.1.0 release `open-learner-dict-1.1.0-csv.zip`，SHA256
  `1efb25009ff238eb7d7a3415768c3d186c1fc2cd38e4e2dbd30956cc7c0baedd`（与上游 SHA256SUMS.txt 一致）

---

## 搭配使用频率表（`assets/semantic_graph/phrase_freq.json`）

- **项目**：[wordfreq](https://github.com/rspeer/wordfreq) — 多语种词频数据库
- **作者**：Robyn Speer（Robyn.Speer@linguistics.com）
- **版本**：3.1.1（PyPI `wordfreq`；数据快照对应 2021 年前后的语言使用情况）
- **许可**：
  - **代码**：Apache License 2.0（本应用**不包含其代码**——仅在构建期以 Python 脚本调用）
  - **数据文件**：Creative Commons Attribution-ShareAlike 4.0 International（CC BY-SA 4.0）
    - 许可原文：https://creativecommons.org/licenses/by-sa/4.0/legalcode
- **本应用中的使用位置**：`assets/semantic_graph/phrase_freq.json`（16,498 条搭配的 zipf 频率×100 整数，
  覆盖 legacy 887 条 + 精选包 16,264 条并集），用于语义图「常用搭配」节点的排序口径
  （使用频率高的固定搭配在前）与词条弹窗「常用短语」列表排序
- **加工**：构建期用 `zipf_frequency(phrase, 'en')` 对每条搭配取值（16498 条 100% 有值，无 0 值条目），
  乘 100 取整后落盘；**未随包携带 wordfreq 的任何原始数据文件**
- **上游语料与署名要求**（wordfreq 上游 README 明列，本项目一并照录）：
  - Google Books Ngram Viewer —— 上游要求标注来源并附链接 http://books.google.com/ngrams
  - SUBTLEX 词频表（Brysbaert 等）—— 上游要求署名作者并说明 SUBTLEX 可自由获取
  - OPUS OpenSubtitles 2018 —— 上游要求署名 OpenSubtitles
  - Wikipedia / Leeds Internet Corpus / ParaCrawl —— CC 授权语料
- **引用格式**：Robyn Speer. (2022). rspeer/wordfreq: v3.0 (v3.0.2). Zenodo. https://doi.org/10.5281/zenodo.7199437
- **相同方式共享（ShareAlike）**：本频率表及其衍生内容以 CC BY-SA 4.0 对外提供；
  本应用其余代码与资源的许可不受此条款约束
- **使用方式**：完全离线、只读；不联网请求 wordfreq 任何服务，不向作者发送任何数据

---

## 运行时依赖（Flutter / Dart 生态）

本应用基于 Flutter 构建，其依赖项各自遵循其原有许可（BSD-3-Clause / MIT / Apache-2.0 等）。
完整依赖清单与许可见工程内 `pubspec.lock` 与各依赖包的 `LICENSE` 文件。
