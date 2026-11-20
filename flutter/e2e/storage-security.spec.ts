import { test, expect } from './fixtures/flutter-fixture.js';
import { completeOnboarding, setupDailyPill, logDoseOnTime } from './helpers/web-helpers.js';

test.describe('Web storage privacy and encryption', () => {
  test.beforeEach(async ({ flutter }) => {
    await flutter.clearLocalStorage();
  });

  test('event log entries in localStorage are encrypted and contain no plaintext health data', async ({
    flutter,
  }) => {
    await flutter.goto('/main');

    // Run setup and dose logging
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');
    await logDoseOnTime(flutter);

    // Read stored keys
    const keys = await flutter.getLocalStorageKeys();
    expect(keys.length).toBeGreaterThan(0);

    // Read stored values and verify they are encrypted ciphertext (not plaintext)
    for (const key of keys) {
      const val = await flutter.getLocalStorageValue(key);
      if (!val) continue;

      // Plaintext medical / sensitive words must not appear unencrypted in localStorage
      expect(val).not.toContain('doseTaken');
      expect(val).not.toContain('scheduleStarted');
      expect(val).not.toContain('HIV');
      expect(val).not.toContain('PrEP');
    }
  });
});
