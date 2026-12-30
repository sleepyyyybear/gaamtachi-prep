import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/event_repository.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  test('raw pet and Advisor chat survives local restore', () async {
    final repo = InMemoryEventRepository();
    final store = AppStore(seedDemo: false, repo: repo);
    store.setConsent('advisor', true);

    store.sendPet('A private pet chat question');
    await store.sendAdvisor('A private Advisor chat question');
    await store.flush();

    final storedMessages = (await repo.loadAll())
        .where(
          (event) =>
              event.type.name == 'chatSent' &&
              event.payload['recordType'] == 'message',
        )
        .map((event) => event.payload['text'])
        .toList();
    expect(storedMessages, contains('A private pet chat question'));
    expect(storedMessages, contains('A private Advisor chat question'));

    final restored = AppStore(seedDemo: false, repo: repo);
    await restored.hydrate();

    expect(
      restored.petChat.map((message) => [message.who, message.text]),
      store.petChat.map((message) => [message.who, message.text]),
    );
    expect(
      restored.aiChat.map((message) => [message.who, message.text]),
      store.aiChat.map((message) => [message.who, message.text]),
    );

    store.dispose();
    restored.dispose();
  });
}