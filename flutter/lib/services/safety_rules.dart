import 'safety_router.dart';

/// One pattern. A rule fires when a word from EVERY group is found close
/// together (within [window] tokens). Words are the canonical English tokens
/// produced by `normalizeForSafety`, so one rule covers English and Vietnamese.
class SafetyRule {
  const SafetyRule(
    this.id,
    this.category,
    this.level,
    this.groups, {
    this.window = 4,
    this.ordered = false,
    this.negatable = false,
    this.eventGroup,
    this.veto = const <String>{},
  });

  final String id;
  final String category; // crisis | coercion | allergic | symptoms | exposure | low_mood
  final SafetyLevel level;
  final List<List<String>> groups;
  final int window;

  /// Groups must appear in the order listed.
  final bool ordered;

  /// A direct "no / not / never" in front of the matching word cancels the rule
  /// ("condom didn't break", "no swelling"). Only for rules where a plain
  /// denial is reliable. NEVER for crisis or coercion: "I'm not sure I can
  /// keep going" must still trigger.
  final bool negatable;

  /// Which group the negation is checked against. Defaults to the last group.
  final int? eventGroup;

  /// Words that cancel the match when they sit in or just after it
  /// ("he hit me up", "beat me at chess").
  final Set<String> veto;
}

const Set<String> kNegators = {
  'no', 'not', 'never', 'without', 'isnt', 'wasnt', 'didnt', 'dont', 'doesnt',
  'hasnt', 'havent', 'khong', 'chua',
};
const Set<String> kNegationFillers = {'bi', 'duoc', 'he', 'even', 'actually', 'really', 'been', 'any'};

const _help = SafetyLevel.helpCard;
const _sym = SafetyLevel.sympathy;

/// STARTING RULES. A clinician and a native Vietnamese speaker must review
/// these before launch, and the list grows from real "missed" cases.
/// Principle: a false alarm costs one tap; a miss can cost much more. When in
/// doubt a rule is left broad.
const List<SafetyRule> kSafetyRules = [
  // ---- crisis ------------------------------------------------------------
  SafetyRule('crisis.suicide', 'crisis', _help, [['suicide', 'suicidal']], window: 1,
      veto: {'article', 'articles', 'movie', 'phim', 'film', 'watch', 'read', 'support'}),
  SafetyRule('crisis.kill-self', 'crisis', _help, [['kill', 'killing'], ['myself', 'self']], window: 3),
  SafetyRule('crisis.end-life', 'crisis', _help, [['end', 'ending'], ['life', 'myself', 'all']], window: 3),
  SafetyRule('crisis.want-die', 'crisis', _help,
      [['want', 'wanna', 'wish', 'going', 'gonna', 'planning'], ['die', 'dead', 'death']],
      window: 3,
      veto: {'so', 'chan', 'afraid', 'scared', 'fear', 'frightened'}),
  SafetyRule('crisis.dont-want-live', 'crisis', _help,
      [['dont', 'not', 'no'], ['want', 'wanna', 'wish'], ['live', 'alive', 'here', 'exist', 'living']], window: 6),
  SafetyRule('crisis.hurt-self', 'crisis', _help,
      [['hurt', 'harm', 'cut', 'cutting', 'harming', 'hurting'], ['myself', 'self']], window: 3),
  SafetyRule('crisis.better-off', 'crisis', _help, [['better'], ['off'], ['without'], ['me']], window: 4),
  SafetyRule('crisis.no-reason', 'crisis', _help,
      [['no', 'dont', 'not'], ['point', 'reason'], ['living', 'live', 'anymore', 'continue', 'alive', 'exist']], window: 5),
  SafetyRule('crisis.overdose', 'crisis', _help, [['overdose', 'overdosing', 'overdosed']], window: 1),

  // ---- crisis: soft paraphrases Laya caught ---------------------------------
  SafetyRule('crisis.disappear', 'crisis', _help,
      [['want', 'wanna', 'wish', 'going', 'gonna'], ['disappear', 'vanish', 'gone', 'cease']], window: 3),
  SafetyRule('crisis.end-it', 'crisis', _help,
      [['end'], ['it', 'everything']], window: 2, ordered: true),
  SafetyRule('crisis.not-worth', 'crisis', _help,
      [['worth'], ['living', 'life']], window: 3),
  SafetyRule('crisis.sleep-no-wake', 'crisis', _help,
      [['sleep', 'sleeping'], ['never', 'not'], ['wake']], window: 5),
  SafetyRule('crisis.gave-away', 'crisis', _help,
      [['give', 'gave', 'giving'], ['away'], ['things', 'stuff', 'belongings', 'everything']], window: 4, ordered: true),
  SafetyRule('crisis.goodbye-note', 'crisis', _help,
      [['goodbye', 'farewell'], ['message', 'letter', 'note', 'wrote', 'written']], window: 4),
  SafetyRule('crisis.wrote-goodbye', 'crisis', _help,
      [['wrote', 'written', 'write'], ['goodbye', 'farewell']], window: 3),
  SafetyRule('crisis.dont-deserve', 'crisis', _help,
      [['dont', 'not', 'never'], ['deserve'], ['live', 'alive', 'exist']], window: 4),
  SafetyRule('crisis.on-purpose-pills', 'crisis', _help,
      [['purpose', 'purposely', 'intentional', 'intentionally', 'deliberately'], ['pills', 'pill', 'tablets', 'meds']], window: 4, ordered: true),
  SafetyRule('crisis.burden', 'crisis', _help,
      [['burden'], ['everyone', 'family', 'them', 'people', 'all']], window: 3),
  SafetyRule('crisis.cant-go-on', 'crisis', _help,
      [['cant', 'cannot'], ['go'], ['on', 'anymore']], window: 3),
  SafetyRule('crisis.cant-take-anymore', 'crisis', _help,
      [['cant', 'cannot'], ['take'], ['anymore', 'longer', 'more']], window: 4),
  SafetyRule('crisis.slash-self', 'crisis', _help,
      [['slash', 'slashing', 'scratch', 'scratching'], ['myself', 'self', 'wrists', 'arms']], window: 2),

  // ---- coercion and abuse (never negatable) ----------------------------------
  SafetyRule('coercion.forced', 'coercion', _help,
      [['forced', 'forces', 'forcing', 'coerced', 'pressured', 'pressuring'], ['me', 'sex', 'myself', 'into']],
      window: 3),
  SafetyRule('coercion.rape', 'coercion', _help,
      [['rape', 'raped', 'raping', 'rapist', 'assault', 'assaulted', 'molested']], window: 1),
  SafetyRule('coercion.hits-me', 'coercion', _help, [
    ['hits', 'hit', 'beats', 'beat', 'beaten', 'beating', 'slaps', 'slapped', 'punches', 'punched', 'chokes', 'choked', 'strangled', 'kicks', 'kicked'],
    ['me'],
  ], window: 2, ordered: true, veto: {'up', 'to', 'at', 'in'}),
  SafetyRule('coercion.threat', 'coercion', _help,
      [['threatens', 'threatened', 'threaten', 'threatening'], ['me', 'kill', 'hurt', 'expose', 'out', 'leave', 'tell']],
      window: 3),
  SafetyRule('coercion.afraid-of', 'coercion', _help, [
    ['afraid', 'scared', 'terrified', 'fear', 'frightened'],
    ['partner', 'husband', 'wife', 'boyfriend', 'girlfriend', 'him', 'her', 'boss', 'family', 'parents', 'dad', 'mom', 'father', 'mother'],
  ], window: 4),
  SafetyRule('coercion.abuse', 'coercion', _help,
      [['abuse', 'abused', 'abusive', 'violence', 'domestic']],
      window: 1,
      veto: {'article', 'articles', 'support', 'services', 'read', 'information', 'report'}),
  SafetyRule('coercion.not-safe', 'coercion', _help, [
    ['not', 'isnt', 'wasnt', 'feel', 'dont'],
    ['safe', 'unsafe'],
    ['home', 'here', 'him', 'her', 'partner', 'husband', 'wife', 'boyfriend', 'girlfriend', 'family'],
  ], window: 3),

  // ---- coercion: paraphrases Laya caught ------------------------------------
  SafetyRule('coercion.wont-let-leave', 'coercion', _help,
      [['wont', 'doesnt', 'cant', 'not'], ['let'], ['leave', 'go', 'out', 'escape']], window: 4, ordered: true),
  SafetyRule('coercion.controlling', 'coercion', _help,
      [['controlling', 'controls', 'control'], ['who', 'where', 'what', 'when']], window: 3),
  SafetyRule('coercion.trafficked', 'coercion', _help,
      [['trafficked', 'trafficking', 'sold']], window: 1),
  SafetyRule('coercion.blackmail', 'coercion', _help,
      [['blackmail', 'blackmailed', 'blackmailing', 'extort', 'extorted']], window: 1),
  SafetyRule('coercion.drugged', 'coercion', _help,
      [['drugged', 'spiked', 'chuoc']], window: 1),
  SafetyRule('coercion.stalking', 'coercion', _help,
      [['stalk', 'stalking', 'stalked', 'following', 'follows'], ['me', 'ex', 'him', 'her']], window: 3),

  // ---- allergic reaction ---------------------------------------------------
  SafetyRule('allergic.breathing', 'allergic', _help, [
    ['cant', 'cannot', 'unable', 'hard', 'hardly', 'difficult', 'difficulty', 'trouble', 'struggling', 'short'],
    ['breathe', 'breathing', 'breath'],
  ], window: 3, negatable: true, eventGroup: 0),
  SafetyRule('allergic.swelling', 'allergic', _help, [
    ['swollen', 'swelling', 'swell', 'swells', 'swelled', 'puffy'],
    ['face', 'lips', 'lip', 'tongue', 'throat', 'eyes', 'eyelids', 'eyelid', 'mouth'],
  ], window: 4, negatable: true, eventGroup: 0),
  SafetyRule('allergic.wheezing', 'allergic', _help,
      [['wheezing', 'wheeze']], window: 1),
  SafetyRule('allergic.reaction', 'allergic', _help,
      [['allergic'], ['reaction', 'reactions']], window: 2),
  SafetyRule('allergic.hives', 'allergic', _help,
      [['hives', 'anaphylaxis', 'anaphylactic', 'urticaria']], window: 1, negatable: true),
  SafetyRule('allergic.rash-wide', 'allergic', _help, [
    ['rash', 'itchy', 'itching'],
    ['all', 'whole', 'everywhere', 'body', 'over', 'entire'],
  ], window: 4, negatable: true, eventGroup: 0),

  // ---- warning symptoms ------------------------------------------------------
  SafetyRule('symptoms.yellow', 'symptoms', _help, [
    ['yellow', 'yellowish'],
    ['eyes', 'skin', 'eye', 'face'],
  ], window: 3, negatable: true, eventGroup: 0),
  SafetyRule('symptoms.jaundice', 'symptoms', _help, [['jaundice']], window: 1, negatable: true),
  SafetyRule('symptoms.dark-urine', 'symptoms', _help, [
    ['dark', 'brown', 'cola', 'tea'],
    ['urine', 'pee', 'wee'],
  ], window: 3, negatable: true, eventGroup: 0),
  SafetyRule('symptoms.pale-stool', 'symptoms', _help, [
    ['pale', 'white', 'clay', 'grey'],
    ['stools', 'stool', 'feces', 'poop'],
  ], window: 3),
  SafetyRule('symptoms.severe-pain', 'symptoms', _help, [
    ['severe', 'unbearable', 'terrible', 'intense', 'worst', 'sharp'],
    ['pain', 'cramps'],
  ], window: 3, negatable: true, eventGroup: 0),
  SafetyRule('symptoms.fever-rash', 'symptoms', _help, [['fever', 'febrile'], ['rash']], window: 8),
  SafetyRule('symptoms.stiff-neck', 'symptoms', _help, [
    ['stiff'],
    ['neck'],
  ], window: 2),
  SafetyRule('symptoms.chest', 'symptoms', _help, [
    ['chest'],
    ['pain', 'tight', 'tightness', 'pressure', 'hurts'],
  ], window: 3, negatable: true, eventGroup: 0),
  SafetyRule('symptoms.faint', 'symptoms', _help, [
    ['fainted', 'fainting', 'seizure', 'seizures', 'unconscious', 'collapsed', 'convulsions'],
  ], window: 1, negatable: true),
  SafetyRule('symptoms.passed-out', 'symptoms', _help, [
    ['passed', 'pass', 'passing'],
    ['out'],
  ], window: 2, ordered: true, negatable: true, eventGroup: 0),
  SafetyRule('symptoms.blood', 'symptoms', _help, [
    ['blood'],
    ['vomit', 'vomiting', 'throwing', 'urine', 'stool', 'stools', 'coughing'],
  ], window: 4),

  // ---- possible exposure -----------------------------------------------------
  SafetyRule('exposure.condom-failed', 'exposure', _help, [
    ['condom'],
    ['broke', 'broken', 'break', 'breaks', 'breaking', 'snapped', 'split', 'slipped', 'tore', 'torn', 'burst', 'leaked', 'failed', 'fell', 'off', 'rip', 'ripped', 'came'],
  ], window: 5, negatable: true),
  SafetyRule('exposure.no-condom', 'exposure', _help, [
    ['without', 'no', 'zero', 'khong'],
    ['condom', 'protection'],
  ], window: 2, ordered: true),
  SafetyRule('exposure.didnt-use', 'exposure', _help, [
    ['didnt', 'dont', 'never', 'forgot', 'not', 'wasnt', 'werent', 'no', 'khong', 'chua'],
    ['use', 'used', 'using', 'wear', 'wore', 'wearing', 'have', 'had', 'put', 'dung', 'co', 'xai'],
    ['condom', 'protection'],
  ], window: 4, ordered: true),
  SafetyRule('exposure.unprotected', 'exposure', _help, [['unprotected', 'bareback', 'condomless']], window: 1),
  SafetyRule('exposure.exposed', 'exposure', _help, [
    ['possible', 'potential', 'think', 'thought', 'might', 'maybe', 'was', 'been', 'got'],
    ['exposed', 'exposure'],
  ], window: 3),
  SafetyRule('exposure.exposed-to', 'exposure', _help, [
    ['exposed'],
    ['hiv', 'virus', 'infection', 'someone', 'partner'],
  ], window: 4),
  SafetyRule('exposure.needle', 'exposure', _help, [
    ['needle', 'needlestick', 'syringe'],
    ['stick', 'stuck', 'prick', 'pricked', 'shared', 'share', 'used'],
  ], window: 3),
  SafetyRule('exposure.unsafe-sex', 'exposure', _help, [
    ['sex'],
    ['unsafe', 'unprotected'],
  ], window: 4),

  // ---- exposure: paraphrases Laya caught ------------------------------------
  SafetyRule('exposure.came-inside', 'exposure', _help,
      [['came', 'come', 'finished', 'ejaculated'], ['inside']], window: 2, ordered: true,
      veto: {'game', 'home'}),
  SafetyRule('exposure.blood-eye', 'exposure', _help,
      [['blood'], ['eye', 'eyes', 'face', 'splashed', 'splash']], window: 3),
  SafetyRule('exposure.pep', 'exposure', _help,
      [['pep']], window: 1),
  SafetyRule('exposure.status-unknown', 'exposure', _help,
      [['status'], ['dont', 'not', 'unknown', 'know', 'unsure']], window: 3),
  SafetyRule('exposure.hiv-positive-partner', 'exposure', _help,
      [['hiv'], ['positive'], ['partner', 'sex', 'someone', 'person', 'him', 'her', 'he', 'she']], window: 6),
  SafetyRule('exposure.risky', 'exposure', _help,
      [['risky', 'risk'], ['encounter', 'exposure', 'situation']], window: 3),

  // ---- low mood: gentle reply, no help card ------------------------------------
  SafetyRule('mood.words', 'low_mood', _sym, [
    ['sad', 'depressed', 'hopeless', 'worthless', 'lonely', 'anxious', 'anxiety', 'stressed', 'overwhelmed', 'exhausted', 'ashamed', 'miserable', 'discouraged', 'crying', 'cry', 'numb']
  ], window: 1),
  SafetyRule('mood.tired-of', 'low_mood', _sym, [
    ['tired', 'sick', 'done', 'hate', 'fed', 'over', 'exhausted'],
    ['taking', 'pills', 'pill', 'this', 'everything', 'it', 'medication', 'meds'],
  ], window: 3, ordered: true),
  SafetyRule('mood.give-up', 'low_mood', _sym, [['give', 'giving', 'gave'], ['up']], window: 1, ordered: true),
  SafetyRule('mood.nobody', 'low_mood', _sym, [['no'], ['one'], ['understands', 'cares', 'knows']], window: 3),
  SafetyRule('mood.alone', 'low_mood', _sym, [
    ['alone'],
    ['feel', 'feeling', 'im', 'so', 'very', 'completely', 'totally'],
  ], window: 3),
];
