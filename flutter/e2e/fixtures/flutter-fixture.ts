import { test as base, expect, Page, Locator } from '@playwright/test';

export class FlutterHelper {
  constructor(public readonly page: Page) {}

  /**
   * Navigates to a route, waits for the Flutter web engine to boot,
   * and enables the accessibility/semantics tree.
   */
  async goto(route: string = '/') {
    const url = route.startsWith('/') ? route : `/${route}`;
    await this.page.goto(url);
    await this.waitForFlutterReady();
    await this.enableSemantics();
  }

  /**
   * Waits for Flutter Web elements to mount on the DOM.
   */
  async waitForFlutterReady() {
    await this.page.waitForSelector('flutter-view, flt-glass-pane, canvas', {
      state: 'attached',
      timeout: 30000,
    });
    // Brief settle time for the engine pipeline
    await this.page.waitForTimeout(500);
  }

  /**
   * Activates Flutter's Semantics tree so accessible roles (buttons, text, inputs)
   * are populated into the DOM.
   */
  async enableSemantics() {
    await this.page.evaluate(() => {
      const placeholder = document.querySelector('flt-semantics-placeholder');
      if (placeholder) {
        (placeholder as HTMLElement).click();
      }
    });

    const placeholder = this.page.locator('flt-semantics-placeholder');
    if ((await placeholder.count()) > 0) {
      await placeholder.first().click({ force: true }).catch(() => {});
    }

    await this.page.waitForTimeout(300);
  }

  /**
   * Locates a button by accessible name or aria-label.
   */
  getButton(name: string | RegExp): Locator {
    return this.page.getByRole('button', { name });
  }

  /**
   * Locates a text field by label text.
   */
  getField(label: string | RegExp): Locator {
    return this.page.getByLabel(label);
  }

  /**
   * Locates static text or labels in the semantics tree.
   */
  getText(text: string | RegExp): Locator {
    return this.page.getByText(text);
  }

  /**
   * Taps a button or link matching the given name/text.
   */
  async tap(name: string | RegExp) {
    const btn = this.getButton(name);
    if ((await btn.count()) > 0) {
      await btn.first().scrollIntoViewIfNeeded().catch(() => {});
      await btn.first().click();
      await this.page.waitForTimeout(300);
      return;
    }
    const text = this.getText(name);
    if ((await text.count()) > 0) {
      await text.first().scrollIntoViewIfNeeded().catch(() => {});
      await text.first().click();
      await this.page.waitForTimeout(300);
      return;
    }
    const link = this.page.getByRole('link', { name });
    if ((await link.count()) > 0) {
      await link.first().scrollIntoViewIfNeeded().catch(() => {});
      await link.first().click();
      await this.page.waitForTimeout(300);
      return;
    }
  }

  /**
   * Fills an input field matching the label.
   */
  async fill(label: string | RegExp, value: string) {
    let field = this.getField(label);
    if ((await field.count()) === 0) {
      field = this.page.getByPlaceholder(label);
    }
    if ((await field.count()) === 0) {
      field = this.page.getByRole('textbox', { name: label });
    }
    await field.first().scrollIntoViewIfNeeded().catch(() => {});
    await field.first().fill(value);
    await this.page.waitForTimeout(100);
  }

  /**
   * Measures the rendered app column width inside WWebFrame.
   */
  async getAppWidth(): Promise<number> {
    return await this.page.evaluate(() => {
      const view = document.querySelector('flutter-view, flt-glass-pane');
      if (view) {
        const rect = view.getBoundingClientRect();
        return rect.width;
      }
      return window.innerWidth;
    });
  }

  /**
   * Reads all localStorage keys.
   */
  async getLocalStorageKeys(): Promise<string[]> {
    return await this.page.evaluate(() => Object.keys(localStorage));
  }

  /**
   * Reads a localStorage value.
   */
  async getLocalStorageValue(key: string): Promise<string | null> {
    return await this.page.evaluate((k) => localStorage.getItem(k), key);
  }

  /**
   * Clears browser localStorage.
   */
  async clearLocalStorage() {
    await this.page.evaluate(() => localStorage.clear());
  }
}

export const test = base.extend<{ flutter: FlutterHelper }>({
  flutter: async ({ page }, use) => {
    const helper = new FlutterHelper(page);
    await use(helper);
  },
});

export { expect };
