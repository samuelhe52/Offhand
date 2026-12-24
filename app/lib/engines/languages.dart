import '../desktop.dart';

/// What a cloud speech service can be told to listen for.
final speechLanguages =
    ('zh yue en ja ko ar bg bs ca cs da de el es fa fi fr hi hr hu id it mk '
            'ms nl pl pt ro ru sk sv th tr uk ur vi')
        .split(' ');

/// What Voice translate can write.
final translationLanguages =
    ('en zh-Hans zh-Hant yue ja ko fr de es pt-BR pt-PT it ru ar hi bn ur id '
            'ms th vi fil tr fa he pl nl sv nb da fi el cs sk hu ro bg uk hr sr sl '
            'lt lv et sw ta te mr gu pa kn ml my km lo mn ne')
        .split(' ');

String languageName(Desktop desktop, String code) {
  final names = _names[code];
  return names == null ? code : desktop.t(names.$1, names.$2);
}

/// The name, and what the language calls itself.
String languageLabel(Desktop desktop, String code) {
  final name = languageName(desktop, code);
  final own = _names[code]?.$3 ?? name;
  return own == name ? name : '$name · $own';
}

/// In English, in Chinese and in the language itself, as browsers name them.
const _names = {
  'ar': ('Arabic', '阿拉伯语', 'العربية'),
  'bg': ('Bulgarian', '保加利亚语', 'български'),
  'bn': ('Bangla', '孟加拉语', 'বাংলা'),
  'bs': ('Bosnian', '波斯尼亚语', 'bosanski'),
  'ca': ('Catalan', '加泰罗尼亚语', 'català'),
  'cs': ('Czech', '捷克语', 'čeština'),
  'da': ('Danish', '丹麦语', 'dansk'),
  'de': ('German', '德语', 'Deutsch'),
  'el': ('Greek', '希腊语', 'Ελληνικά'),
  'en': ('English', '英语', 'English'),
  'es': ('Spanish', '西班牙语', 'español'),
  'et': ('Estonian', '爱沙尼亚语', 'eesti'),
  'fa': ('Persian', '波斯语', 'فارسی'),
  'fi': ('Finnish', '芬兰语', 'suomi'),
  'fil': ('Filipino', '菲律宾语', 'Filipino'),
  'fr': ('French', '法语', 'français'),
  'gu': ('Gujarati', '古吉拉特语', 'ગુજરાતી'),
  'he': ('Hebrew', '希伯来语', 'עברית'),
  'hi': ('Hindi', '印地语', 'हिन्दी'),
  'hr': ('Croatian', '克罗地亚语', 'hrvatski'),
  'hu': ('Hungarian', '匈牙利语', 'magyar'),
  'id': ('Indonesian', '印度尼西亚语', 'Indonesia'),
  'it': ('Italian', '意大利语', 'italiano'),
  'ja': ('Japanese', '日语', '日本語'),
  'km': ('Khmer', '高棉语', 'ខ្មែរ'),
  'kn': ('Kannada', '卡纳达语', 'ಕನ್ನಡ'),
  'ko': ('Korean', '韩语', '한국어'),
  'lo': ('Lao', '老挝语', 'ລາວ'),
  'lt': ('Lithuanian', '立陶宛语', 'lietuvių'),
  'lv': ('Latvian', '拉脱维亚语', 'latviešu'),
  'mk': ('Macedonian', '马其顿语', 'македонски'),
  'ml': ('Malayalam', '马拉雅拉姆语', 'മലയാളം'),
  'mn': ('Mongolian', '蒙古语', 'монгол'),
  'mr': ('Marathi', '马拉地语', 'मराठी'),
  'ms': ('Malay', '马来语', 'Melayu'),
  'my': ('Burmese', '缅甸语', 'မြန်မာ'),
  'nb': ('Norwegian Bokmål', '书面挪威语', 'norsk bokmål'),
  'ne': ('Nepali', '尼泊尔语', 'नेपाली'),
  'nl': ('Dutch', '荷兰语', 'Nederlands'),
  'pa': ('Punjabi', '旁遮普语', 'ਪੰਜਾਬੀ'),
  'pl': ('Polish', '波兰语', 'polski'),
  'pt': ('Portuguese', '葡萄牙语', 'português'),
  'pt-BR': ('Brazilian Portuguese', '巴西葡萄牙语', 'português (Brasil)'),
  'pt-PT': ('European Portuguese', '欧洲葡萄牙语', 'português europeu'),
  'ro': ('Romanian', '罗马尼亚语', 'română'),
  'ru': ('Russian', '俄语', 'русский'),
  'sk': ('Slovak', '斯洛伐克语', 'slovenčina'),
  'sl': ('Slovenian', '斯洛文尼亚语', 'slovenščina'),
  'sr': ('Serbian', '塞尔维亚语', 'српски'),
  'sv': ('Swedish', '瑞典语', 'svenska'),
  'sw': ('Swahili', '斯瓦希里语', 'Kiswahili'),
  'ta': ('Tamil', '泰米尔语', 'தமிழ்'),
  'te': ('Telugu', '泰卢固语', 'తెలుగు'),
  'th': ('Thai', '泰语', 'ไทย'),
  'tr': ('Turkish', '土耳其语', 'Türkçe'),
  'uk': ('Ukrainian', '乌克兰语', 'українська'),
  'ur': ('Urdu', '乌尔都语', 'اردو'),
  'vi': ('Vietnamese', '越南语', 'Tiếng Việt'),
  'yue': ('Cantonese', '粤语', '粵語'),
  'zh': ('Chinese', '中文', '中文'),
  'zh-Hans': ('Simplified Chinese', '简体中文', '简体中文'),
  'zh-Hant': ('Traditional Chinese', '繁体中文', '繁體中文'),
};
