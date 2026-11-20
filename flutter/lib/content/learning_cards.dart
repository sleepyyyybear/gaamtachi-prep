/// The learning cards. Short, plain, one idea each.
///
/// ALL WORDING IS A DRAFT FOR CLINICAL REVIEW (`reviewed: false`, `source: null`).
/// A card is shown in a release build only after a clinician has reviewed it, has filled in
/// its source, and has flipped `reviewed`. Until then the Learning card screen says there
/// are no cards (see `AppStore.learningCards`). Nothing here depends on the person's words.
class LearningCard {
  const LearningCard({
    required this.id,
    required this.topic,
    required this.title,
    required this.body,
    this.source,
    this.reviewed = false,
  });

  final String id;

  /// The small heading above the title.
  final String topic;
  final String title;
  final String body;

  /// "Guideline name · version". Null until a reviewer fills it in.
  final String? source;
  final bool reviewed;
}

const List<LearningCard> kLearningCards = [
  LearningCard(
    id: 'late-dose',
    topic: 'Taking it every day',
    title: 'A few hours late still counts',
    body:
        'A daily pill taken a few hours late still counts. Log it when you take it, and Gaâmtachi will be glad you\'re here. Not sure about a longer delay? Ask your clinic.',
  ),
  LearningCard(
    id: 'first-days',
    topic: 'The first days',
    title: 'Small side effects often settle',
    body:
        'Some people feel a little stomach upset or a headache in the first days. For many people it settles. If it worries you, or it does not settle, a clinic can help. Please talk to a clinic before you stop.',
  ),
  LearningCard(
    id: 'testing',
    topic: 'Looking after yourself',
    title: 'Testing is part of the routine',
    body:
        'Regular HIV tests are part of PrEP care. Gaâmtachi only keeps the date you tested, never the result. A clinic can answer questions about a result.',
  ),
  LearningCard(
    id: 'refill',
    topic: 'Your supply',
    title: 'Pick up before it runs out',
    body:
        'Pick up your next supply a little before the bottle is empty. If getting to a clinic is hard, tell them early so they can help you plan.',
  ),
  LearningCard(
    id: 'other-medicines',
    topic: 'Other medicines',
    title: 'Tell a pharmacist what else you take',
    body:
        'Tell a clinic or a pharmacist about any other medicine, herbal remedy or supplement you take, so they can check that it is fine to take together.',
  ),
  LearningCard(
    id: 'kind',
    topic: 'Being kind to yourself',
    title: 'A missed day is not a failure',
    body:
        'Missing a dose does not make you a bad person. Log it honestly, and Gaâmtachi will be glad you are here. If you are unsure what to do next, a clinic can tell you.',
  ),
  LearningCard(
    id: 'travel',
    topic: 'Going away',
    title: 'Take enough with you',
    body:
        'If you are travelling, take enough pills for the whole trip and a few extra, in your hand luggage. Keep them in their own bottle.',
  ),
];
