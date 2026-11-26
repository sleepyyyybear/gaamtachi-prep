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

/**
 * Refills pills from the Home screen low-supply card.
 */
export async function refillPills(flutter: FlutterHelper, pills: string = '30') {
  await flutter.tap('I picked up more pills');
  await flutter.fill('Pills picked up', pills);
  await flutter.tap('Add them');
}

/**
 * Logs an honest skip from the Home screen.
 */
export async function logHonestSkip(flutter: FlutterHelper) {
  await flutter.tap('I skipped');
  await expect(flutter.getText('Honest skip')).toBeVisible();
  await expect(flutter.getText('Thanks for being honest')).toBeVisible();
  await flutter.tap('Done');
  await expect(flutter.getText('Home: dose due')).toBeVisible();
}

/**
 * Sets up the 2-1-1 event-driven regimen for MSM.
 */
export async function setup211Regimen(flutter: FlutterHelper, pills: string = '12') {
  await flutter.tap('Set up my PrEP');
  await flutter.tap('Pills around sex (2-1-1)');
  await flutter.tap('Continue');
  await flutter.tap('I confirm I am a man who has sex with men');
  await flutter.fill('Pills on hand', pills);
  await flutter.tap('Save');
  await expect(flutter.getText('Home: 2-1-1')).toBeVisible();
}

/**
 * Sets up the injectable PrEP regimen.
 */
export async function setupInjectionRegimen(flutter: FlutterHelper) {
  await flutter.tap('Set up my PrEP');
  await flutter.tap('An injection at a clinic');
  await flutter.tap('Continue');
  await flutter.tap('Choose a date');
  await flutter.tap('OK');
  await flutter.tap('Choose a date');
  await flutter.tap('OK');
  await flutter.tap('Save and start');
  await expect(flutter.getText('Home: injection')).toBeVisible();
}

/**
 * Pauses an active PrEP schedule.
 */
export async function pauseSchedule(flutter: FlutterHelper) {
  await flutter.tap('My PrEP: edit, pause or stop');
  await expect(flutter.getText('My PrEP')).toBeVisible();
  await flutter.tap('Pause');
  await flutter.tap('Yes, pause');
  await expect(flutter.getText('Home: schedule paused')).toBeVisible();
}

/**
 * Resumes a paused PrEP schedule.
 */
export async function resumeSchedule(flutter: FlutterHelper) {
  await flutter.tap('Start again');
  await flutter.tap('Start tonight');
  await expect(flutter.getText('Home: dose due')).toBeVisible();
}

/**
 * Stops an active PrEP schedule.
 */
export async function stopSchedule(flutter: FlutterHelper) {
  await flutter.tap('My PrEP: edit, pause or stop');
  await flutter.tap('Stop');
  await flutter.tap('Stop my schedule');
  await expect(flutter.getText('Home: first day')).toBeVisible();
}

/**
 * Toggles in-app camouflage mode on and off.
 */
export async function toggleCamouflage(flutter: FlutterHelper) {
  await flutter.tap('Hide the health screens');
  await expect(flutter.getText('Feed')).toBeVisible();
  await flutter.tap('Unlock');
  await expect(flutter.getText('Home: dose due')).toBeVisible();
}
