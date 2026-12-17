// 资源导航纯函数测试：清单完整性、分类过滤、URL 合法性、搜索。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:engpro/resources.dart';

void main() {
  test('清单非空且每条都有名称/URL/分类', () {
    final all = allResources();
    expect(all.isNotEmpty, true);
    for (final r in all) {
      expect(r.name.isNotEmpty, true);
      expect(r.url.isNotEmpty, true);
      expect(r.note.isNotEmpty, true);
      expect(r.category, isNotNull);
    }
  });

  test('所有 URL 都是 http/https', () {
    for (final r in allResources()) {
      expect(r.url.startsWith('https://') || r.url.startsWith('http://'), true,
          reason: '${r.name} 的 URL 非法: ${r.url}');
    }
  });

  test('按分类过滤', () {
    final ted = resourcesByCategory(ResourceCategory.ted);
    expect(ted.isNotEmpty, true);
    expect(ted.every((r) => r.category == ResourceCategory.ted), true);
  });

  test('搜索按名称与说明匹配，忽略大小写', () {
    final r = searchResources('TED');
    expect(r.isNotEmpty, true);
    expect(searchResources('ted').length, r.length);
    expect(searchResources('不存在的关键词').isEmpty, true);
  });

  test('分类列表包含主要几类', () {
    final cats = allResources().map((r) => r.category).toSet();
    expect(cats.contains(ResourceCategory.ted), true);
    expect(cats.contains(ResourceCategory.youtube), true);
    expect(cats.contains(ResourceCategory.bilibili), true);
    expect(cats.contains(ResourceCategory.news), true);
  });
}
