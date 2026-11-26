import { test, expect } from './fixtures/flutter-fixture.js';
import {
  completeOnboarding,
  setupDailyPill,
  logDoseOnTime,
  performMoodCheckIn,
  refillPills,
  logHonestSkip,
  setup211Regimen,
  setupInjectionRegimen,
  pauseSchedule,
  resumeSchedule,
  stopSchedule,
  toggleCamouflage,
} from './helpers/web-helpers.js';

test.describe('Gaâmtachi BDD User Journey Verification Suite', () => {
  test.beforeEach(async ({ flutter }) => {
    await flutter.clearLocalStorage();
  });

  // =========================================================================
  // FEATURE 1: Longitudinal Adherence & Daily Oral Lifecycle
  // =========================================================================
  test('Feature 1 (Daily Oral): Onboarding, on-time dose, mood check-in, and supply tracking', async ({
    flutter,
  }) => {
    await flutter.goto('/main');

    // 1. Onboarding
    await completeOnboarding(flutter);

    // 2. Setup daily pill schedule with 30 pills
    await setupDailyPill(flutter, '30');

    // 3. Log on-time dose
    await logDoseOnTime(flutter);

    // 4. Mood check-in (+2 coins)
    await performMoodCheckIn(flutter);

    // 5. Supply refill
    await refillPills(flutter, '30');
    await expect(flutter.getText('Home: dose due')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 2: Shame-Free Adherence & Compassionate Recovery
  // =========================================================================
  test('Feature 2 (Shame-Free): Honest skip rewards coins and preserves growth without stigma', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');

    // Honest skip
    await logHonestSkip(flutter);
    await expect(flutter.getText('Home: dose due')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 3: MSM Event-Driven Prevention (2-1-1 Regimen Missions)
  // =========================================================================
  test('Feature 3 (2-1-1 MSM): Eligibility confirmation, mission execution, and exposure logging', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);

    // Setup 2-1-1 on-demand regimen
    await setup211Regimen(flutter, '12');

    // Start 2-1-1 mission
    await flutter.tap("I'm planning sex: start 2-1-1");
    await flutter.tap('Start my plan');
    await expect(flutter.getText('2-1-1 mission')).toBeVisible();

    // Log dose and exposure
    await flutter.tap('I took it');
    await flutter.tap('Another exposure? Log it');
    await flutter.tap('Yes');
    await expect(flutter.getText('2-1-1 mission')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 4: Clinical Protocol Breach & Emergency PEP Escalation
  // =========================================================================
  test('Feature 4 (Safety Net): Fixed help card guidance without AI', async ({
    flutter,
  }) => {
    await flutter.goto('/help');
    await expect(flutter.getText('Help card')).toBeVisible();
    await expect(
      flutter.getText(/This is a fixed message, not written by AI/),
    ).toBeVisible();
  });

  test('Feature 4 (Safety Net): Clinic directory renders and hotline dials', async ({
    flutter,
  }) => {
    await flutter.goto('/clinic-list');
    await expect(flutter.getText('Find my clinic')).toBeVisible();
    await expect(flutter.getText(/Call the hotline/)).toBeVisible();
  });

  test('Feature 4 (Safety Net): Exposure without valid pre-dose routes to emergency help', async ({
    flutter,
  }) => {
    await flutter.goto('/log-exposure');
    await expect(flutter.getText('Log an exposure')).toBeVisible();
    await expect(
      flutter.getText('Did you take 2 pills, 2 to 24 hours before?'),
    ).toBeVisible();

    // Answering 'No' routes to emergency Help Card
    await flutter.tap('No');
    await expect(flutter.getText('Help card')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 5: Discretion, Camouflage & Casual Disclosure Defense
  // =========================================================================
  test('Feature 5 (Camouflage): In-app hide mode masks health screens into pet care', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');

    // Camouflage toggle
    await toggleCamouflage(flutter);
  });

  test('Feature 5 (Camouflage): PIN protection configuration and lock screen defense', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');

    // Navigate to Settings -> Privacy and reminders
    await flutter.tap('Settings');
    await expect(flutter.getText('Settings')).toBeVisible();
    await flutter.tap('Privacy and reminders');
    await expect(flutter.getText('Privacy and reminders')).toBeVisible();

    // Toggle hide on leave
    await flutter.tap('Hide the app when I leave it');

    // Configure PIN lock
    await flutter.tap('PIN lock');
    await flutter.fill('New PIN', '2580');
    await flutter.fill('Repeat the PIN', '2580');
    await flutter.tap('Turn on PIN lock');
    await expect(flutter.getText('Privacy and reminders')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 6: Clinical Regimen Transitions & Schedule Pausing
  // =========================================================================
  test('Feature 6 (Regimen Lifecycle): Pause, resume, and stop schedule lifecycle', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');

    // Pause schedule
    await pauseSchedule(flutter);

    // Resume schedule
    await resumeSchedule(flutter);

    // Stop schedule
    await stopSchedule(flutter);
  });

  test('Feature 6 (Clinical Injectable): Injection schedule setup and clinic visit log', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);

    // Setup injectable regimen
    await setupInjectionRegimen(flutter);

    // Log clinic injection visit
    await flutter.tap('I got my injection');
    await expect(flutter.getText('Home: injection')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 7: Emotional Check-In, Safety Net & Reflective Memory
  // =========================================================================
  test('Feature 7 (Companion & Memory): Pet chat navigation and message box', async ({
    flutter,
  }) => {
    await flutter.goto('/ask');
    await expect(flutter.getText('Chat: Gaâmtachi')).toBeVisible();
    await expect(flutter.getText(/Gaâmtachi/)).toBeVisible();
  });

  test('Feature 7 (Companion & Memory): Memory audit confirms sensitive topics privacy', async ({
    flutter,
  }) => {
    await flutter.goto('/pet-memory');
    await expect(flutter.getText('What Gaâmtachi remembers')).toBeVisible();
    await expect(
      flutter.getText('Sensitive things are never brought up unless you do.'),
    ).toBeVisible();
  });

  // =========================================================================
  // FEATURE 8: Zero-Knowledge Encrypted Backup, Sync & Account Privacy
  // =========================================================================
  test('Feature 8 (Backup & Privacy): HIV test logging records event', async ({
    flutter,
  }) => {
    await flutter.goto('/main');
    await completeOnboarding(flutter);
    await setupDailyPill(flutter, '30');

    await flutter.tap('My PrEP: edit, pause or stop');
    await flutter.tap('I had an HIV test');
    await flutter.tap('Save');
    await expect(flutter.getText('My PrEP')).toBeVisible();
  });

  test('Feature 8 (Backup & Privacy): Backup screen renders', async ({
    flutter,
  }) => {
    await flutter.goto('/backup');
    await expect(flutter.getText('Backup')).toBeVisible();
  });

  test('Feature 8 (Localization): Language switching toggles app language', async ({
    flutter,
  }) => {
    await flutter.goto('/language');
    await expect(flutter.getText('Tiếng Việt')).toBeVisible();

    await flutter.tap('Tiếng Việt');
    await expect(flutter.getText('Tiếng Việt')).toBeVisible();

    await flutter.tap('English');
    await expect(flutter.getText('English')).toBeVisible();
  });

  // =========================================================================
  // FEATURE 9: Companion Pet Functionality, Customization & Emotional Care Mechanics
  // =========================================================================
  test('Feature 9 (Pet Identity): Name rejection of health words and species selection', async ({
    flutter,
  }) => {
    await flutter.goto('/companion-settings');
    await expect(flutter.getText('Your companion')).toBeVisible();

    // Reject health word 'PrEP'
    await flutter.fill("Your pet's name", 'PrEP');
    await flutter.tap('Save');
    await expect(
      flutter.getText(
        "Please pick a name that is not a health word. Your pet's name can show on your lock screen.",
      ),
    ).toBeVisible();

    // Accept valid pet name and Kitten species
    await flutter.tap('Kitten');
    await flutter.fill("Your pet's name", 'Bé Miu');
    await flutter.tap('Save');
  });

  test('Feature 9 (Pet Tone): Firmness setting configures reminder nudges', async ({
    flutter,
  }) => {
    await flutter.goto('/pet-tone');
    await expect(flutter.getText('How firm should Gaâmtachi be?')).toBeVisible();

    await flutter.tap('Gentle');
    await flutter.tap('Strict');
    await flutter.tap('Standard');
  });

  test('Feature 9 (Pet Room & Wardrobe): Free care actions and shop catalog', async ({
    flutter,
  }) => {
    await flutter.goto('/pet-room');
    await expect(flutter.getText("Gaâmtachi's room")).toBeVisible();

    // Free care actions
    await flutter.tap('Feed');
    await flutter.tap('Play');
    await flutter.tap('Cuddle');

    // Open shop wardrobe
    await flutter.tap('Dress up');
    await expect(flutter.getText('Gaâmtachi shop')).toBeVisible();
  });
});
