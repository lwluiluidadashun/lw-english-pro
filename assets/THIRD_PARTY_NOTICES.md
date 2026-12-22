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

## 运行时依赖（Flutter / Dart 生态）

本应用基于 Flutter 构建，其依赖项各自遵循其原有许可（BSD-3-Clause / MIT / Apache-2.0 等）。
完整依赖清单与许可见工程内 `pubspec.lock` 与各依赖包的 `LICENSE` 文件。
