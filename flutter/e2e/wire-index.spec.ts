import { test, expect } from './fixtures/flutter-fixture.js';

test.describe('Web WireIndex prototype screen directory', () => {
  test('renders 72-screen directory and category headers', async ({ flutter }) => {
    await flutter.goto('/');

    await expect(flutter.getText('All screens (72)')).toBeVisible();

    // Verify main section headers exist in index
    await expect(flutter.getText('ONBOARDING SETUP')).toBeVisible();
    await expect(flutter.getText('HOME STATES')).toBeVisible();
    await expect(flutter.getText('DOSE FLOW')).toBeVisible();
    await expect(flutter.getText('SCHEDULE')).toBeVisible();
    await expect(flutter.getText('SETTINGS')).toBeVisible();
  });

  test('jumps directly to selected screen and navigates back with browser back', async ({
    page,
    flutter,
  }) => {
    await flutter.goto('/');

    // Click 'Welcome' in onboarding section
    await flutter.tap('Welcome');
    await expect(
      flutter.getText('Take your PrEP on time, with a friend.'),
    ).toBeVisible();

    // Use browser back
    await page.goBack();
    await flutter.waitForFlutterReady();
    await flutter.enableSemantics();
    await expect(flutter.getText('All screens (72)')).toBeVisible();

    // Click 'Home: dose due'
    await flutter.tap('Home: dose due');
    await expect(flutter.getText('Home: dose due')).toBeVisible();

    // Return to index
    await page.goBack();
    await flutter.waitForFlutterReady();
    await flutter.enableSemantics();
    await expect(flutter.getText('All screens (72)')).toBeVisible();
  });

  test('demo reset action resets store and navigates to home', async ({ flutter }) => {
    await flutter.goto('/');

    await flutter.tap('Start the demo over');
    await expect(flutter.getText('Home: dose due')).toBeVisible();
  });
});
