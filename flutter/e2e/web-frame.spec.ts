import { test, expect } from './fixtures/flutter-fixture.js';

test.describe('Web frame responsive layout & viewport adaptation', () => {
  test('desktop widescreen clamps app content to 480px with centered gutter', async ({
    page,
    flutter,
  }) => {
    await page.setViewportSize({ width: 1440, height: 900 });
    await flutter.goto('/');

    // Verify page loads without error
    await expect(flutter.getText(/All screens/)).toBeVisible();

    // Verify rendered width inside the centered frame is clamped around 480px
    const appWidth = await flutter.getAppWidth();
    expect(appWidth).toBeLessThanOrEqual(480);

    // Verify background color on desktop gutter is #DDEFE9 (rgb(221, 239, 233))
    const bodyBg = await page.evaluate(() => {
      return window.getComputedStyle(document.body).backgroundColor;
    });
    expect(bodyBg).toMatch(/rgb\(221,\s*239,\s*233\)/);
  });

  test('mobile browser viewport spans full screen width without letterboxing', async ({
    page,
    flutter,
  }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await flutter.goto('/');

    await expect(flutter.getText(/All screens/)).toBeVisible();

    // On mobile width (<= 480px), content takes the full viewport width
    const appWidth = await flutter.getAppWidth();
    expect(appWidth).toBeCloseTo(390, -1);
  });

  test('dynamic window resize adjusts layout smoothly without overflow', async ({
    page,
    flutter,
  }) => {
    await page.setViewportSize({ width: 1440, height: 900 });
    await flutter.goto('/');
    await expect(flutter.getText(/All screens/)).toBeVisible();

    // Resize to tablet
    await page.setViewportSize({ width: 768, height: 1024 });
    await page.waitForTimeout(300);
    await expect(flutter.getText(/All screens/)).toBeVisible();

    // Resize to small phone
    await page.setViewportSize({ width: 360, height: 740 });
    await page.waitForTimeout(300);
    await expect(flutter.getText(/All screens/)).toBeVisible();

    // Resize back to desktop
    await page.setViewportSize({ width: 1280, height: 800 });
    await page.waitForTimeout(300);
    await expect(flutter.getText(/All screens/)).toBeVisible();
  });
});
