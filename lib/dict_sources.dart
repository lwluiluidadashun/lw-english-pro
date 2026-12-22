import 'package:url_launcher/url_launcher.dart';

/// 在线词典源：标注免费 / 需付费，一键在浏览器打开查询页
class DictSource {
  final String id;
  final String name;
  final String desc;
  final String urlTemplate; // 含 {w} 占位符
  final bool paid;
  final String priceNote; // 付费说明
  final String? badge;

  const DictSource({
    required this.id,
    required this.name,
    required this.desc,
    required this.urlTemplate,
    this.paid = false,
    this.priceNote = '',
    this.badge,
  });

  String urlFor(String word) {
    final w = Uri.encodeComponent(word.trim());
    return urlTemplate.replaceAll('{w}', w);
  }
}

class DictSources {
  /// 免费可查（无需付费）
  static const List<DictSource> free = [
    DictSource(
      id: 'cambridge',
      name: '剑桥在线词典',
      desc: 'Cambridge Dictionary，音标英美分开、例句与搭配丰富',
      urlTemplate: 'https://dictionary.cambridge.org/dictionary/english-chinese/{w}',
      badge: '推荐',
    ),
    DictSource(
      id: 'merriam',
      name: 'Merriam-Webster',
      desc: '美式权威词典，释义精炼，含词源与用法辨析',
      urlTemplate: 'https://www.merriam-webster.com/dictionary/{w}',
    ),
    DictSource(
      id: 'youdao',
      name: '有道词典',
      desc: '中英互查，例句多，适合快速确认中文意思',
      urlTemplate: 'https://dict.youdao.com/result?word={w}&lang=en',
    ),
    DictSource(
      id: 'dictcn',
      name: '词典网',
      desc: '中文释义详细，兼顾词组与惯用法',
      urlTemplate: 'https://dict.cn/{w}',
    ),
    DictSource(
      id: 'collinsfree',
      name: '柯林斯（免费版）',
      desc: 'Collins 基础版可免费查；完整版需订阅',
      urlTemplate: 'https://www.collinsdictionary.com/dictionary/english/{w}',
    ),
    DictSource(
      id: 'longman',
      name: '朗文 Longman（免费版）',
      desc: 'LDOCE 基础查词免费；发音音频与完整词条需订阅',
      urlTemplate: 'https://www.ldoceonline.com/dictionary/{w}',
    ),
    DictSource(
      id: 'eudic',
      name: '欧路词典',
      desc: '多词典聚合，可切换牛津/朗文等词库',
      urlTemplate: 'https://www.eudic.net/eudic/4/{w}',
    ),
    DictSource(
      id: 'youdaoWeb',
      name: '有道单词书',
      desc: '四六级、考研、雅思托福分频词书与例句',
      urlTemplate: 'https://dict.youdao.com/result?word={w}&lang=en',
    ),
  ];

  /// 付费 / 需订阅（标注清楚，避免误以为免费）
  static const List<DictSource> paid = [
    DictSource(
      id: 'oxford',
      name: '牛津学习词典 Oxford',
      desc: '牛津系列，被评为最贴合母语者用法的学习型词典',
      urlTemplate: 'https://www.oxfordlearnersdictionaries.com/definition/{w}',
      paid: true,
      priceNote: '完整版需订阅 Oxford（机构或个人账号），部分词条免费预览',
    ),
    DictSource(
      id: 'oxfordadv',
      name: '牛津英语词典（advanced）',
      desc: 'Oxford Advanced Learner\'s Dictionary，学术与书面语见长',
      urlTemplate: 'https://www.oxfordlearnersdictionaries.com/definition/english/{w}',
      paid: true,
      priceNote: '需 Oxford 账号订阅，部分内容可试用',
    ),
    DictSource(
      id: 'collins',
      name: '柯林斯完整版 Collins',
      desc: 'Collins Cobuild，含搭配与语料库',
      urlTemplate: 'https://www.collinsdictionary.com/dictionary/english/{w}',
      paid: true,
      priceNote: '网页可免费查，完整版词典与音频需购买订阅',
    ),
    DictSource(
      id: 'longmanfull',
      name: '朗文完整版 Longman',
      desc: 'LDOCE 全本，含语料库、搭配与写作指南',
      urlTemplate: 'https://www.ldoceonline.com/dictionary/{w}',
      paid: true,
      priceNote: '完整词条与音频需订阅 Longman 账号',
    ),
    DictSource(
      id: 'macmillan',
      name: '麦克米伦 Macmillan',
      desc: 'Macmillan Dictionary，学术英语与同义辨析见长',
      urlTemplate: 'https://www.macmillanihe.com/dictionary/english/{w}',
      paid: true,
      priceNote: '网页版可查，完整版需订阅',
    ),
    DictSource(
      id: 'cambridgepaid',
      name: '剑桥完整版 Cambridge',
      desc: 'Cambridge Dictionary 完整词条，含词频与语料',
      urlTemplate: 'https://dictionary.cambridge.org/dictionary/english/{w}',
      paid: true,
      priceNote: '基础查询免费；完整词库需购买 Cambridge 授权',
    ),
  ];

  static List<DictSource> get all => [...free, ...paid];

  /// 打开词典查询页
  static Future<bool> open(DictSource s, String word) async {
    final w = word.trim();
    if (w.isEmpty) return false;
    final uri = Uri.tryParse(s.urlFor(w));
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
