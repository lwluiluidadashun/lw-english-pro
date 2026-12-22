/// 资源页的「可达源」常量与开源资源说明。
/// 只放实测可达、匿名无签名的 feed 端点；不再内置 11 条打不开的官网/频道书签。
/// 开源资源只作文字说明，引导在电脑上下载好文件后用「本地导入」进 App，不摆假链接。
library;

/// 2026-12-17 实测（工作机，多轮）：popular 稳定 code=0，一次拉回 50 条带 BV 号的真单条；
/// ranking(知识区排行) 偶发 -352 风控（同一 UA 时好时坏），失败时页面如实提示并只用 popular 条目 + 缓存，不留空白页。
/// WBI 签名接口(/x/space/wbi/arc/search)、空间接口(/x/space/arc/search) 匿名会 -352/-799，不用。
/// 境外源（YouTube/TED/BBC/acast/LibriVox/archive.org）实测全部超时，一律不内置为源。
/// 例外：开放素材 feed 挂在自域下载页（手机端已在用、工作机多次回读 200），
/// 由 parseGenericFeed 解析；feed 内容里的外链可达性由真机验，不是内置源 URL。
const List<String> kBuiltInFeedUrls = [
  'https://api.bilibili.com/x/web-interface/popular?ps=50&pn=1',
  'https://api.bilibili.com/x/web-interface/ranking/v2?rid=36&type=all',
];

/// 2026-12-17 19:14 实测（工作机）：`/x/web-interface/wbi/search/type` 匿名 GET 5/5 code=0、
/// 20 条/页、numResults=1000/numPages=50；`data.result` 里全是带 BV 号的真单条。
/// 与 feed 端点结构不同（result 而非 list、标题带高亮、duration 为分:秒），故单独常量 +
/// parseBiliSearch 分流，不塞进 kBuiltInFeedUrls 让 parseBiliFeed 误判成空源。
/// 注意：其余 /wbi/ 端点仍需签名，护栏只对此精确路径开白名单。
const String kBuiltInSearchFeedUrl =
    'https://api.bilibili.com/x/web-interface/wbi/search/type?search_type=video&keyword=%E8%8B%B1%E8%AF%AD&page=1';

/// 自域受控开放素材 feed：手机端下载页同域（多次线上回读 200），内容由我们自己生成并逐条实测。
/// 加素材只改这个 JSON，不用改 App、不用发版；源护栏只放行 kOpenFeedHost 的 /feed/*.json。
const String kOpenFeedHost = 'engpro-download.app.workbuddy.host';
/// 静态站分享码网关对所有路径生效（含 /feed/ 子目录）：不带 sharecode 一律
/// 403「链接不完整」，带 ?sharecode= 才 200（2026-12-18 15:02 线上回读实证）。
/// 网关按 URL 拦截，与 UA/Referer 无关，所以 App 内 _refresh 与 feed 里的
/// 自域媒体直链都必须拼上它，否则源永远超时兜底、点了也下不动。
const String kOpenShareCode = 'TZL2ZFQEYA';
const String kBuiltInOpenFeedUrl =
    'https://$kOpenFeedHost/feed/open_materials.json?sharecode=$kOpenShareCode';

const Map<String, String> kBiliRequestHeaders = {
  // 实测：带自定义 EngPro/2.7 后缀时 ranking 端点返回 -352 风控，用完整浏览器 UA 两个端点都 code=0。
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 12; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
  'Referer': 'https://www.bilibili.com/',
};

class SourceInfo {
  final String name;
  final String detail;
  const SourceInfo(this.name, this.detail);
}

/// 给页面看的文字说明（不含可点 URL，避免又变成书签列表）。
const List<SourceInfo> kReachableSources = [
  SourceInfo('B站热门 / 知识区排行', '热门端点稳定可达、排行端点偶发风控 -352 会如实提示；拉回来的每条都是带 BV 号的单条视频，点「导入」可真下载'),
  SourceInfo('B站搜索（英语）', '匿名搜索端点实测可达，按关键词拿回带 BV 号的真单条；本地条目搜不到时会自动用它补结果'),
  SourceInfo('OpenSLR（LibriSpeech）', '约 1000 小时英语朗读音频 + 逐段对齐文本，CC BY 4.0；电脑下载后本地导入最实用'),
  SourceInfo('hf-mirror / GitHub', '项目模型与开源清单走这两个通道，实测可达；只放说明不托管内容'),
  SourceInfo('境外站点', 'TED / YouTube / BBC / LibriVox / archive.org 实测超时不可达，不内置成假链接'),
];

/// 真存在、可自由使用的开源/公共领域学习资源；电脑上下载好，再用本地导入。
const List<String> kOpenResourceNotes = [
  'LibriSpeech（OpenSLR 12，CC BY 4.0）：约 1000 小时英语朗读音频 + 逐段对齐文本，本机实测可达',
  'LibriVox（公共领域有声书）、Mozilla Common Voice（CC0）：素材本身开源可用',
  'GitHub 开源清单：awesome-english、awesome-english-ebooks（含音频周刊）、language-learning、RSS-FEED-LINK-ENGLISH-PODCAST',
  'TED Talks Daily、BBC Learning English 等播客 RSS 带 mp3 直链，但本机实测不可达',
  '境外站点实测不可达：在能上网的电脑下载成文件，再用「导入本地视频/音频」进 App，断网也能精听',
];

const String kLocalImportHint =
    '自己下载到本地最稳妥：资料库右上「＋」→ 导入本地视频/音频 → 再导入 SRT/VTT 字幕，即可逐句精听、点词查词、自动生成字幕或 OCR。';
