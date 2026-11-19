/// Word lists for the pet-name check (see lib/domain/pet_name.dart).
///
/// Every entry is written the way `PetNameFilter.fold` writes text: lowercase, no accents,
/// letters only. test/pet_name_test.dart fails if an entry is not in that form.
///
/// What is deliberately NOT here: words about identity or orientation (gay, lesbian, trans,
/// queer, bi). Many people who use this app are in those groups, and a name like "Pride"
/// must never be refused. Only insults, slurs, sexual words and hate symbols are listed.
/// Ambiguous everyday words are left out on purpose: "tit" (small), "lon" (big, a can), "deo"
/// (flexible), "diem" (a girl's name), "cho" (dog). A refused harmless name is worse than a
/// rude name that slips through, because the pet name is private to the user.
///
/// Add to these lists from the clinical and community review; keep the notes above in mind.
library;

/// Matched anywhere in the letters of the name (spaces and marks removed), so "f u c k" and
/// "đ ụ m ẹ" are caught. Only long, unmistakable strings belong here.
const List<String> kBlockedContains = [
  'fuck',
  'shit',
  'bitch',
  'bastard',
  'cunt',
  'whore',
  'slut',
  'nigger',
  'nigga',
  'faggot',
  'retard',
  'rapist',
  'hitler',
  'porn',
  'asshole',
  'dickhead',
  'ditme',
  'ditmay',
  'ditcon',
  'dume',
  'dumay',
  'dumemay',
  'concac',
  'concak',
  'cailon',
  'vailon',
  'deomay',
  'occho',
  'chetme',
  'mayngu',
  'thangcho',
  'khonnan',
  'ngungoc',
];

/// Matched only as a whole word, because short strings sit inside harmless words ("ass" in
/// "Assam", "cum" in "cumin", "sex" in "Sexton"). Single letters spaced apart are joined first,
/// so "d m m" is read as "dmm".
const List<String> kBlockedWords = [
  'ass',
  'dick',
  'cock',
  'pussy',
  'tits',
  'penis',
  'vagina',
  'anal',
  'cum',
  'sex',
  'sexy',
  'nude',
  'nudes',
  'rape',
  'nazi',
  'kkk',
  'wtf',
  'stfu',
  'fag',
  'fags',
  'dyke',
  'tranny',
  'dm',
  'dmm',
  'dmn',
  'dcm',
  'dcmm',
  'dkm',
  'vcl',
  'vkl',
  'vl',
  'vcc',
  'cc',
  'cl',
  'clgt',
  'cmm',
  'dit',
  'cac',
  'cak',
  'loz',
  'lz',
  'ngu',
  'bede',
];

/// Harmless words that contain a blocked string. They are removed before the "contains" check
/// (the Scunthorpe problem).
const List<String> kInnocentContains = [
  'scunthorpe',
  'shitake',
  'shiitake',
  'shitzu',
  'editme',
  'retardant',
  'classic',
];

/// Health words. Not rude, but a pet name can show on the lock screen in a reminder, so these
/// get their own, kinder message: pick a name that does not reveal health information.
const List<String> kHealthWords = [
  'hiv',
  'aids',
  'prep',
  'pep',
  'arv',
  'sti',
  'std',
  'truvada',
  'descovy',
  'tdf',
  'ftc',
];
