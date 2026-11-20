import { test, expect } from './fixtures/flutter-fixture.js';
import {
  completeOnboarding,
  setupDailyPill,
  logDoseOnTime,
  performMoodCheckIn,
} from './helpers/web-helpers.js';

test.describe('Web full user journey in responsive frame', () => {
  test.beforeEach(async ({ flutter }) => {
    await flutter.clearLocalStorage();
  });

  test('onboarding, daily dose setup, dose log, check-in, and camouflage', async ({
    flutter,
  }) => {
    // Navigate directly to Welcome screen
    await flutter.goto('/main');

    // 1. Onboarding
    await completeOnboarding(flutter);

    // 2. Setup daily pill schedule
    await setupDailyPill(flutter, '30');

    // 3. Log daily dose on time
    await logDoseOnTime(flutter);

    // 4. Mood check-in
    await performMoodCheckIn(flutter);

    // 5. Navigate companion tabs
    await flutter.tap('Gaâmtachi');
    await expect(flutter.getText(/Gaâmtachi's room/)).toBeVisible();

    await flutter.tap('Settings');
    await expect(flutter.getText('Settings')).toBeVisible();

    await flutter.tap('Home');
    await expect(flutter.getText('Home: dose due')).toBeVisible();

    // 6. Test camouflage overlay
    await flutter.tap('Hide the health screens');
    await expect(flutter.getText('Feed')).toBeVisible();

    await flutter.tap('Unlock');
    await expect(flutter.getText('Home: dose due')).toBeVisible();
  });
});
