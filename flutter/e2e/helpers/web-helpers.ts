import { FlutterHelper, expect } from '../fixtures/flutter-fixture.js';

/**
 * Completes the onboarding flow from the welcome screen to 'Home: first day'.
 */
export async function completeOnboarding(flutter: FlutterHelper) {
  await flutter.tap('Continue without signing in');
  await flutter.tap('Continue');
  await flutter.tap('Next');
  await flutter.tap('Next');
  await flutter.tap('Start with Gaâmtachi');
  await expect(flutter.getText('Home: first day')).toBeVisible();
}

/**
 * Sets up daily pill regimen with the specified bottle count.
 */
export async function setupDailyPill(flutter: FlutterHelper, pills: string = '30') {
  await flutter.tap('Set up my PrEP');
  await flutter.tap('A pill every day');
  await flutter.tap('Continue');
  await flutter.fill('Pills in the bottle', pills);
  await flutter.tap('Save and start');
  await expect(flutter.getText('Home: dose due')).toBeVisible();
}

/**
 * Logs an on-time daily dose from the dose due screen.
 */
export async function logDoseOnTime(flutter: FlutterHelper) {
  await flutter.tap('I took it');
  await expect(flutter.getText('Dose logged')).toBeVisible();
}

/**
 * Performs mood check-in after dose logged.
 */
export async function performMoodCheckIn(flutter: FlutterHelper) {
  await flutter.tap('Mood check-in');
  await expect(flutter.getText('Mood check-in')).toBeVisible();
  await flutter.tap('Done, +2 coins');
  await expect(flutter.getText('Home: dose due')).toBeVisible();
}
