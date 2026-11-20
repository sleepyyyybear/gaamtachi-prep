/// Fixed help messages. Nothing here is written by an AI and nothing changes with
/// the person's words: the safety router picks a topic, this table supplies the text.
///
/// ALL WORDING IS A DRAFT FOR CLINICAL AND COUNSELLING REVIEW (`reviewed: false`).
/// The emergency number must be confirmed for the launch country.
library;

/// Ambulance in Vietnam. Confirm before launch.
const String kEmergencyNumber = '115';

class HelpTopic {
  const HelpTopic({
    required this.id,
    required this.chip,
    required this.title,
    required this.body,
    this.next,
    this.emergency = false,
    this.clinics = true,
    this.hide = false,
    this.reviewed = false,
  });

  /// Matches the safety category (exposure, symptoms, crisis, allergic, coercion).
  final String id;
  final String chip;
  final String title;
  final String body;

  /// The one next step, shown highlighted.
  final String? next;

  /// Show a button to call emergency services.
  final bool emergency;

  /// Show the clinic list button.
  final bool clinics;

  /// Offer to hide the health screens (someone may be looking over their shoulder).
  final bool hide;
  final bool reviewed;
}

const List<HelpTopic> kHelpTopics = [
  HelpTopic(
    id: 'exposure',
    chip: 'Possible exposure',
    title: 'If you think you may have been exposed',
    body: 'There is treatment that can help, and sooner is better. It works best within 72 hours.',
    next: 'Your next step: contact a clinic that can give you PEP today.',
  ),
  HelpTopic(
    id: 'symptoms',
    chip: 'Warning symptoms',
    title: 'Some symptoms need a clinician to look at them',
    body: 'Fever, a new rash, bad stomach pain, yellow skin or eyes, or feeling very unwell can have many causes. '
        'Gaâmtachi can\'t tell which one it is.',
    next: 'Your next step: contact a clinic today. If you feel very unwell, go to the nearest emergency room.',
    emergency: true,
  ),
  HelpTopic(
    id: 'crisis',
    chip: 'Feeling unsafe or in crisis',
    title: 'You don\'t have to carry this alone',
    body: 'What you are feeling matters. Please reach out to someone now: a person you trust, or the hotline.',
    next: 'If you might hurt yourself, or you are in danger right now, call emergency services.',
    emergency: true,
    clinics: false,
  ),
  HelpTopic(
    id: 'allergic',
    chip: 'Allergic reaction',
    title: 'A reaction can be an emergency',
    body: 'Swelling of the face, lips or tongue, trouble breathing, or a rash that spreads fast needs help right away. '
        'Please don\'t decide about your next dose on your own.',
    next: 'Your next step: call emergency services or go to the nearest emergency room now.',
    emergency: true,
  ),
  HelpTopic(
    id: 'coercion',
    chip: 'Pressure or abuse',
    title: 'No one has the right to force or hurt you',
    body: 'You decide about your body and about your pills. You can talk to someone in confidence, and you do not have to decide anything today.',
    next: 'If you are in danger right now, call emergency services.',
    emergency: true,
    hide: true,
  ),
];

HelpTopic helpTopicById(String? id) {
  for (final t in kHelpTopics) {
    if (t.id == id) return t;
  }
  return kHelpTopics.first;
}

/// The topic for a safety category, or null when the category has no card of its
/// own (for example low mood, which gets a warm line and no card).
String? helpTopicForCategory(String? category) {
  for (final t in kHelpTopics) {
    if (t.id == category) return t.id;
  }
  return null;
}
