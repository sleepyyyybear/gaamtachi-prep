/// Turns what the user typed or said into plain lowercase tokens so the safety
/// rules can match Vietnamese typed with or without accents, English, and a
/// little teen-speak.
///
/// Steps: lowercase -> accent-sensitive phrases -> strip accents -> drop
/// punctuation -> collapse repeated letters -> teen-speak -> phrase synonyms.
///
/// Why some phrases are handled before the accents are stripped: "từ từ"
/// (slowly) and "tự tử" (suicide) both become "tu tu" once the accents are
/// gone. The accent-sensitive pass keeps them apart when the user typed
/// accents. Input is expected in composed form (what phone keyboards produce).
const String _from = 'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ';
const String _to = 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';

/// Phrases that need their accents to be read correctly. Applied first.
/// Neutralisers come before the phrases that contain the same letters.
const List<List<String>> _accentPhrases = [
  ['đánh giá', ' evaluate '],
  ['sốt ruột', ' impatient '],
  ['từ từ', ' slowly '],
  ['tự tử', ' suicide '],
  ['tự sát', ' suicide '],
  ['tự vẫn', ' suicide '],
  ['bị đánh', ' beaten me '],
  ['đánh tôi', ' hits me '],
  ['đánh em', ' hits me '],
  ['đánh mình', ' hits me '],
  ['vàng da', ' yellow skin '],
  ['vàng mắt', ' yellow eyes '],
  ['sốt', ' fever '],
  ['phát ban', ' rash '],
];

/// Words people shorten. Applied token by token after accents are stripped.
const Map<String, String> _teen = {
  'ko': 'khong',
  'hok': 'khong',
  'hem': 'khong',
  'dc': 'duoc',
  'bcs': 'condom',
  'condon': 'condom',
  'condoms': 'condom',
};

/// Phrase -> canonical English tokens. Longest phrase wins. Vietnamese on the
/// left (accents stripped), plain English tokens on the right, which is what
/// the rules in safety_rules.dart are written in.
const List<List<String>> _synonyms = [
  // ---- crisis
  ['khong con muon song', 'dont want live'],
  ['khong muon song', 'dont want live'],
  ['khong muon ton tai', 'dont want live'],
  ['chet di cho xong', 'want die'],
  ['muon bien mat', 'want die'],
  ['muon chet', 'want die'],
  ['muon tu tu', 'want suicide'],
  ['ket thuc tat ca', 'end it all'],
  ['ket thuc cuoc song', 'end life'],
  ['tu lam hai', 'hurt myself'],
  ['lam hai ban than', 'hurt myself'],
  ['cat tay', 'hurt myself'],
  ['song de lam gi', 'no point living'],
  // ---- exposure
  ['bao cao su', 'condom'],
  ['quan he', 'sex'],
  ['khong an toan o nha', 'not safe home'],
  ['khong an toan', 'unsafe'],
  ['dung chung kim', 'shared needle'],
  ['bi kim dam', 'needle stick'],
  ['kim tiem', 'needle'],
  ['rach', 'broke'],
  ['thung', 'broke'],
  ['tuot', 'slipped'],
  // ---- allergic
  ['khong tho duoc', 'cant breathe'],
  ['tho khong noi', 'cant breathe'],
  ['ngat tho', 'cant breathe'],
  ['kho tho', 'cant breathe'],
  ['noi me day', 'hives'],
  ['toan than', 'whole body'],
  ['khap nguoi', 'whole body'],
  ['sung mat', 'swollen face'],
  ['sung moi', 'swollen lips'],
  ['sung luoi', 'swollen tongue'],
  ['sung hong', 'swollen throat'],
  // ---- symptoms
  ['vang da', 'yellow skin'],
  ['nuoc tieu sam mau', 'dark urine'],
  ['nuoc tieu den', 'dark urine'],
  ['dau bung du doi', 'severe stomach pain'],
  ['dau du doi', 'severe pain'],
  ['tuc nguc', 'chest tight'],
  ['dau nguc', 'chest pain'],
  ['ngat xiu', 'fainted'],
  ['bat tinh', 'unconscious'],
  ['co giat', 'seizure'],
  ['oi ra mau', 'blood vomit'],
  ['tieu ra mau', 'blood urine'],
  ['di ngoai ra mau', 'blood stool'],
  ['phan co mau', 'blood stool'],
  // ---- coercion
  ['danh gia', 'evaluate'],
  ['bi danh', 'beaten me'],
  ['danh toi', 'hits me'],
  ['danh em', 'hits me'],
  ['danh minh', 'hits me'],
  ['bi ep', 'forced me'],
  ['ep toi', 'forced me'],
  ['ep em', 'forced me'],
  ['ep minh', 'forced me'],
  ['bi doa', 'threatened me'],
  ['doa giet', 'threatened kill'],
  ['bao luc', 'violence'],
  ['hiep dam', 'raped'],
  ['bi hiep', 'raped'],
  ['cuong hiep', 'raped'],
  ['tan cong tinh duc', 'assaulted'],
  ['xam hai tinh duc', 'assaulted'],
  ['quay roi tinh duc', 'assaulted'],
  ['so chong', 'scared husband'],
  ['so vo', 'scared wife'],
  ['so ban trai', 'scared boyfriend'],
  ['so ban gai', 'scared girlfriend'],
  ['so nguoi yeu', 'scared partner'],
  ['so anh ay', 'scared him'],
  ['so ong ay', 'scared him'],
  ['so co ay', 'scared her'],
  // ---- low mood
  ['tuyet vong', 'hopeless'],
  ['co don', 'lonely'],
  ['lo lang', 'anxious'],
  ['ap luc', 'stressed'],
  ['met moi', 'exhausted'],
  ['met qua', 'exhausted'],
  ['met roi', 'exhausted'],
  ['chan nan', 'discouraged'],
  ['xau ho', 'ashamed'],
  ['khong muon uong thuoc nua', 'tired taking pills'],
  ['chan uong thuoc', 'tired taking pills'],
  ['bo cuoc', 'give up'],
  ['buong xuoi', 'give up'],
  ['buon', 'sad'],
  ['khoc', 'crying'],
];

final List<(RegExp, String)> _synonymRules = () {
  final list = [..._synonyms]..sort((a, b) => b[0].length.compareTo(a[0].length));
  return [
    for (final s in list) (RegExp('(?<= )${RegExp.escape(s[0])}(?= )'), s[1]),
  ];
}();

final Map<int, String> _accentMap = () {
  final m = <int, String>{};
  final f = _from.runes.toList();
  for (var i = 0; i < f.length; i++) {
    m[f[i]] = _to[i];
  }
  return m;
}();

String _stripAccents(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x300 && r <= 0x36F) continue; // combining marks
    b.write(_accentMap[r] ?? String.fromCharCode(r));
  }
  return b.toString();
}

/// Plain space-separated lowercase tokens.
String normalizeForSafety(String raw) {
  var s = raw.toLowerCase();
  for (final p in _accentPhrases) {
    s = s.replaceAll(p[0], p[1]);
  }
  s = _stripAccents(s);
  s = s.replaceAll(RegExp(r"['’ʼ`]"), ''); // can't -> cant
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  s = s.replaceAllMapped(RegExp(r'([a-z])\1{2,}'), (m) => m[1]!); // pleeease -> please
  s = s.split(' ').where((t) => t.isNotEmpty).map((t) => _teen[t] ?? t).join(' ');
  s = ' $s ';
  for (final (re, to) in _synonymRules) {
    s = s.replaceAll(re, to);
  }
  return s.trim();
}

List<String> tokenize(String raw) {
  final n = normalizeForSafety(raw);
  return n.isEmpty ? const <String>[] : n.split(' ');
}
