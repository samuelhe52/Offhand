import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// The few words prism_ui's own components show.
class UiStringsDelegate extends LocalizationsDelegate<UiLocalizations> {
  const UiStringsDelegate({required this.chinese});

  final bool chinese;

  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture(_UiStrings(chinese ? _chinese : _english));
  @override
  bool shouldReload(UiStringsDelegate old) => chinese != old.chinese;

  static String _english(String english, String _) => english;
  static String _chinese(String _, String chinese) => chinese;
}

class _UiStrings implements UiLocalizations {
  const _UiStrings(this.t);

  final String Function(String english, String chinese) t;

  @override
  String get back => t('Back', '返回');
  @override
  String get cancel => t('Cancel', '取消');
  @override
  String get clearSearch => t('Clear search', '清除搜索');
  @override
  String get close => t('Close', '关闭');
  @override
  String get copy => t('Copy', '拷贝');
  @override
  String get cut => t('Cut', '剪切');
  @override
  String get dialog => t('Dialog', '对话框');
  @override
  String get hidePassword => t('Hide password', '隐藏密码');
  @override
  String get more => t('More', '更多');
  @override
  String get noSearchResults => t('No results', '没有结果');
  @override
  String get paste => t('Paste', '粘贴');
  @override
  String get reset => t('Reset', '重置');
  @override
  String get select => t('Select', '选择');
  @override
  String get search => t('Search', '搜索');
  @override
  String get selectAll => t('Select all', '全选');
  @override
  String get showLess => t('Show less', '收起');
  @override
  String get showMore => t('Show more', '展开');
  @override
  String get showPassword => t('Show password', '显示密码');
  @override
  String get sort => t('Sort', '排序');
  @override
  String get submit => t('Done', '完成');
}
