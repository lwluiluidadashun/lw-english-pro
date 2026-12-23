# 局部语义图内容包许可与来源记录（v2.31.0）

> **v2.31.0 起语义图有两条通道，许可口径不同，本文件按通道分列：**
> - **精图通道**（12 个词）＝人工逐条核验的静态内容包，本文「精图通道」各节描述它。
> - **词典推导通道**（其余词）＝运行时由离线词库原文确定性推导，本文「词典推导通道」一节描述它。
>
> ECDICT 的 MIT 版权与许可声明见 `assets/THIRD_PARTY_NOTICES.md`（随 APK 打包）。

## 精图通道

- **内容包**：`assets/semantic_graph/<word>_graph.json`（每个词一个文件）
- **索引**：`assets/semantic_graph/index.json`（词 → 资产文件路径；运行时按词查表）
- **收录词（12 个）**：effect / movement / education / life / focus / study / learn / move / health / energy / decide / pressure
  - v2.28.0 首批 6 个；v2.30.0 扩到 12 个（新增 learn / move / health / energy / decide / pressure）
- **生成日期**：2026-12-20（初稿）／2026-12-21（核验定稿 + 扩词定稿）
- **审核状态**：全部 `manual_draft = false`、`review_status = approved`，并带 `reviewed_by = local-review`、`reviewed_at = 2026-12-21` 核验留痕
- **每个词的内容量**：9 条一层关系 + 1 条辨析（3 个要点，各带例句）；总节点 10 ≤ 12（上限）

### 精图内容来源

| 字段 | 来源 | 许可 / 说明 |
|---|---|---|
| 关系（每词 9 条，共 108 条） | 项目自编（manual_draft），2026-12-21 逐条核验 | 自编内容，随项目自用；**不含任何第三方词典释义文本** |
| 辨析（每词 1 条，共 12 条） | 项目自编（manual_draft），2026-12-21 逐条核验 | 同上；例句为项目自写例句 |
| 中心词简释 `briefMeaning` | **留空（null）** | 精图中心节点不放词典释义原文，故其许可口径可断言「不含第三方词典文本」 |
| 英美音标 | 标准 IPA 拼写 | 音标为语言事实标注，非第三方词典文本 |
| 考试标签 | 本地离线词库 `assets/dict_v3.json` 的 `g` 字段（ECDICT，MIT） | **只参考其考试标签口径**（如高考/四级分组方式），不搬用 ECDICT 的释义文本 |
| 关系成立性核对依据 | 联网核对剑桥词典 / 牛津学习者词典 / Merriam-Webster / 有道词典 / 新东方 / 海词词典 等公开词条（2026-12-21） | **只用于判断「这条关系是否成立」「搭配是否地道」「义项范围如何限定」，不复制、不搬运任何第三方释义或例句原文**；中文简释（`target_gloss`）与例句均为本项目自撰 |

### 精图核验方式与标准（2026-12-21）

每条关系必须同时满足三条才由 `pending` 改为 `approved`：

1. **关系在权威词典/语料里确实存在**（近义/对照/词族/易混/搭配任一成立），查不到就不收录；
2. **`sense_scope` 能明确限定义项**，不跨义项乱连（多义词必须写清「只在某义项上成立」）；
3. **`target_gloss` 与本地离线词库的释义不冲突**。

不满足者一律留 `pending` 或不收录，**不硬凑、不静默改口径**。

---

## 词典推导通道（v2.31.0 新增）

搜到词典里任何一个词（当前 **58,261 个**）都能点开一张图。精图没收录的词走**词典推导通道**：
运行时从本地离线词库原文**确定性推导**出一张图，不联网、不接 AI、不人工现写。

### 与精图的关系（不得混淆）

| 维度 | 精图通道 | 词典推导通道 |
|---|---|---|
| 覆盖 | 12 个词 | 其余词典里的词 |
| `review_status` | `approved`（已人工逐条核验） | `pending`（**未人工核验**） |
| `reviewed_by` / `reviewed_at` | `local-review` / `2026-12-21` | **留空**（无核验留痕，不假装已核验） |
| `manual_draft` | `false` | `false`（内容源自词典原文，非自编草稿） |
| 关系类型 | 9 种关系 + 1 组辨析 | **词族 / 派生词 / 同根词 / 搭配 / 形近易混** |
| 辨析 | 每词 1 组（3 要点 + 例句） | **恒为空**（辨析必须人工写，不推） |
| App 徽章 | 「已核验 N/N」 | 「词典推导 · 未人工核验」 |

**明确不产的关系类型**：`synonym` / `related` / `contrast`
—— 离线词库没有可靠的同义/反义字段，**没有就说不推，不臆造**。

> **v2.32.0 补记（为什么「形近易混」能推、近义/反义仍然不推）**：
> ①`confusable`（形近易混）**有可靠离线来源**——ECDICT 官方 `resemble.txt` 形近词表（MIT），
> 1,331 组、3,650 词，其中**组内至少两个词都在本项目词库**的 **1,293 组 / 3,505 词**已导入
> `assets/semantic_graph/confusable.json`（随包 2.0 MB）；每组自带词典原文的中文辨析句。
> ②`synonym` / `contrast` **没有可靠离线来源**：实测 Princeton WordNet 3.1 对本项目词库的覆盖是
> 近义 34.2%、反义 37.5%、形近 12.4%，**但摊平到词级后质量不可用**——WordNet 的指针是**义项级**的
> （实测样例：`a` 的"同义词"是 adenine/amp/ampere/angstrom，`aa` 的"反义词"是 ngo），
> 摊到词级就成了跨义项的噪音。**宁可不做，也不产看着像近义实则荒谬的节点。**

### 形近易混表（`assets/semantic_graph/confusable.json`）的来源与口径

| 项 | 说明 |
|---|---|
| 来源 | ECDICT 官方 `resemble.txt`（MIT，skywind3000/ECDICT），形近词组 + 中文辨析原文 |
| 构建脚本 | `D:/2026-12-13-17-52-18/build_confusable.py`（幂等，可重跑） |
| 收录口径 | 只保留**组内 ≥2 个词都在离线词库 `DICT`** 的组 ⇒ 图上不留点不开的节点 |
| 规模 | 原始 1,331 组 / 3,650 词 ⇒ **收录 1,293 组 / 3,505 词**，JSON 2.0 MB |
| 关系类型 | `confusable`（易混）—— 与精图的「易混」同一类型，不同来源层级 |
| 审核状态 | 一律 `pending` + 空核验留痕 + source 标「词典推导」；**不冒充已核验** |
| 简释 | 该词自己的辨析句（词典原文），没有则退回组说明 |

**覆盖不是全量**：形近表只覆盖 3,505 个词（约占词库 6%），**没覆盖的词就没有易混节点**——
这是数据本身的覆盖度，不是功能缺失，UI 上不得暗示"全库都有"。

### 实际用到的 ECDICT 字段（逐项照实列出）

| 来源字段 | 推成什么 | 许可说明 |
|---|---|---|
| `x` 字段（词形变化原始串，如 `s:goods/r:better/t:best`） | `word_family` 关系的目标词 + 中文类型标签（「复数」「比较级」「最高级」「原级」「过去式」「过去分词」「第三人称单数」，**标签为项目自撰**） | ECDICT(MIT) 的事实性数据 |
| 词表（58,261 词） | 派生词与同根词的**存在性校验**（只做过滤，不产出内容） | ECDICT(MIT) 词条清单 |
| 短语库（887 条，如 `good at` / `good for`） | `collocation` 关系的目标短语 | ECDICT(MIT) |
| `t` 字段（中文释义，多行） | **仅取首行** → 中心词 `briefMeaning` | ECDICT(MIT) 释义原文首行 —— **这是本通道唯一携带词典释义文本之处** |
| `p` 字段 | 中心词音标 | ECDICT(MIT) |
| `g` 字段 | 考试标签 | ECDICT(MIT) |
| `resemble.txt`（形近词表，**独立文件**） | `confusable` 形近易混关系的目标词 + 该词的辨析句 | ECDICT(MIT) |

### ⚠ v2.31.0 修正记录（留档）

v2.31.0 初稿时，推导通道的 `license` 字段写的是「词典推导（随项目自用，**不含第三方词典文本**）」，
并有测试断言 `contains('不含第三方词典文本')` 把它钉住。

**这个说法是假的**：推导图中心节点的 `briefMeaning` 取的就是词库 `t` 字段首行（中文释义原文），
上面那张表里逐项列出的 `x` / 短语 / `t` / `p` / `g` 也全部来自 ECDICT。

处置（v2.31.0 交付前改完）：

1. `license` 改为如实表述：`词典推导（基于 ECDICT(MIT) 离线词库；含词库释义首行，不含第三方释义全文与例句）`；
2. 对应测试改为断言「含 ECDICT / 含 MIT，且**不含**『不含第三方词典文本』」——反向钉住，别再写回去；
3. 新增 `assets/THIRD_PARTY_NOTICES.md`，照录 ECDICT 的 MIT 版权与许可全文，随 APK 打包；
4. 设置页「关于」区块标注 ECDICT 为 MIT 许可。

**精图的 `license` 不变**（「自编草稿，随项目自用，不含第三方词典文本」）：精图中心节点 `briefMeaning` 留空、
关系简释与例句均为项目自撰，该断言对精图依然成立。

---

## 明确不包含

- 未抓取、未复制 **欧路 / 牛津 / 朗文** 的释义、例句或关系数据。
- 未搬用任何竞品（Word Atlas / DIY-MKG / WordDefiner / OpenGloss / Open English WordNet）的内容资产。
  - Word Atlas 的词库由 AI 生成且未逐条人工审校，**只参考 schema 字段命名，不搬数据**。
  - Open English WordNet（CC-BY 4.0）仅列为后续数据源候选，当前版本未使用、未打包。
- 不含 AI 现场生成的正式关系；AI 结果（若将来启用）只能进入候选层，`pending` 并经人工审核后才可改为 `approved`。
- App 运行时不联网、不生成关系、不自动展开第二层：内容包是纯离线只读资源。

## 状态升级规则

1. 内容包的每条关系 / 辨析都带 `review_status`；未核验一律 `pending`，App 显示「待核验」。
2. 经人工逐条核对后，才允许把 `review_status` 改为 `approved`；修改时同步更新本文件与 `generated_at`。
3. `approved` 必须同时带 `reviewed_by` / `reviewed_at` 留痕（校验器强制：缺失即报错），**不得长期停留在无署名草稿状态**。
4. 若某条关系被判定不成立，改为 `rejected` 并说明原因，不直接静默删除。
5. `manual_draft` 与 `review_status` **相互独立**：`manual_draft` 表达「来源是我们自编、非权威词典」，`review_status` 表达「核验进度」；两者不绑定（v2.28.0 起解绑）。
6. `weight` 只控制显示排序（1–100 整数），不代表权威或重要程度结论。
7. **加词流程**：新增一个 `<word>_graph.json` → 在 `index.json` 里加一行 → 跑 `tool/semantic_graph/validate_graph.dart` 校验 → 无需改动 UI 代码。
8. **推导通道的升级规则**：推导图一律 `pending` + 空核验留痕，**不会自己变 `approved`**；
   只有人工逐条核对后，才可由人工另建精图内容包接管该词（走第 7 条加词流程）。
   推导层不提供「一键转正」按钮——避免 `pending` 被批量洗成 `approved`。
9. **口径变更须同步四处**：本文件、`lib/semantic_graph_derived.dart` 的 `kDerivedLicense`、
   `test/semantic_graph_derived_test.dart` 的断言、`assets/THIRD_PARTY_NOTICES.md`；
   只改一处＝口径漂移。

---

## 精选短语 / 搭配包 `collocations.json`（v2.37.0 新增）

- **来源项目**：[open-learner-dict](https://github.com/greypapl/open-learner-dict)（v1.1.0）
- **作者**：greypapl / open-learner-dict contributors
- **许可**：**CC BY-SA 4.0**（署名 + 相同方式共享，允许商用）
  - 许可原文：https://creativecommons.org/licenses/by-sa/4.0/legalcode
  - 本项目随包声明：`assets/THIRD_PARTY_NOTICES.md`
- **取用范围**：release `open-learner-dict-1.1.0-csv.zip` 中的 `csv/phrases.csv`（13,153 条）
  与 `csv/collocations.csv`（5,016 条）；SHA256
  `1efb25009ff238eb7d7a3415768c3d186c1fc2cd38e4e2dbd30956cc7c0baedd`（与上游 SHA256SUMS.txt 逐位一致）
- **加工**：护栏过滤（2–6 词、成分词在常用词库、释义无专业领域标记）后 16,264 条，
  转成 `{短语: {t: 中文释义, type, src}}` 结构；中文释义来自该项目原文，未改写
- **相同方式共享声明**：本 `collocations.json` 及其衍生内容以 CC BY-SA 4.0 提供；
  本应用其余资源与代码不受此条款约束
- **使用方式**：完全离线、只读，不联网、不向作者发送任何数据

---

## 搭配使用频率表 `phrase_freq.json`（v2.41.0 新增）

- **来源**：[wordfreq](https://github.com/rspeer/wordfreq) v3.1.1，作者 Robyn Speer
- **许可**：代码 Apache-2.0（本应用不含其代码）；**数据文件 CC BY-SA 4.0**
  - 许可原文：https://creativecommons.org/licenses/by-sa/4.0/legalcode
  - 随包声明：`assets/THIRD_PARTY_NOTICES.md`
- **取用范围**：构建期用 `zipf_frequency(phrase, 'en')` 对全部 16,498 条搭配取值
  （legacy 887 + 精选包 16,264，去重后并集），实测 **100% 有值、无 0 值条目**；
  乘 100 取整落盘为 `{短语: 频率}`，**不随包携带 wordfreq 原始数据文件**
- **用途**：仅用于**排序口径**——语义图「常用搭配」节点按频率降序赋权
  （使用频率高的固定搭配在前），以及词条弹窗「常用短语」列表排序。
  **不进入任何用户可见的释义文本**
- **为何不能用 ECDICT 的 f 字段**：主词库 DICT 有 f（词频排名），
  但**短语表 PH 的 f 全部是 10000000**（实测 887/887 一致）⇒ 短语本身无词频，必须另取源
- **上游语料署名**（wordfreq 上游 README 明列）：
  Google Books Ngram Viewer（附链接 http://books.google.com/ngrams）、
  SUBTLEX 词频表（署名 Brysbaert 等）、OPUS OpenSubtitles 2018（署名 OpenSubtitles）、
  Wikipedia / Leeds Internet Corpus / ParaCrawl
- **相同方式共享声明**：本 `phrase_freq.json` 及其衍生内容以 CC BY-SA 4.0 提供；
  本应用其余资源与代码不受此条款约束
- **口径同步点**（改口径须四处同步）：本文件、`assets/THIRD_PARTY_NOTICES.md`、
  `lib/dict.dart` 的 `_phraseFreq` 注释、`test/semantic_graph_freq_test.dart` 的资产断言
