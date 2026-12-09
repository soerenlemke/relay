// Specs at phone and desktop width: filter and search, the detail with its
// questions, approving a draft with the decision text, and spec HTML shown as text.
import { expect, test } from '@playwright/test';
import { actionCalls, login, setState } from './setup.ts';

test.beforeEach(() => setState());

test('filter and search narrow the list', async ({ page }) => {
  await login(page, 'vic');
  await page.goto('/#/specs');
  const list = page.getByTestId('spec-list');
  await expect(list.locator('> li')).toHaveCount(4);
  await page.getByRole('button', { name: /^Draft/ }).click();
  await expect(list.locator('> li')).toHaveCount(1);
  await expect(list).toContainText('053 - Reviews <b>bold</b>');
  await page.getByRole('button', { name: /^All/ }).click();
  await page.getByLabel('Search').fill('wish');
  await expect(list.locator('> li')).toHaveCount(1);
  await expect(list).toContainText('052 - Wishlist');
});

test('approve sends the decision text and spec number; the status updates live', async ({ page }) => {
  await login(page, 'ann');
  await page.goto('/#/specs/053');
  await expect(page.getByTestId('spec-status')).toContainText('draft');
  await expect(page.getByTestId('spec-questions')).toContainText('Recommendation: local storage.');
  const decision = page.getByTestId('decision');
  await expect(decision).toHaveValue('All open questions with their recommendation');
  await decision.fill('All open questions with their recommendation, but use IndexedDB');
  await page.getByRole('button', { name: 'Approve spec' }).click();
  expect(actionCalls()).toEqual([]);
  await page.getByRole('button', { name: 'Yes, approve' }).click();
  await expect(page.getByTestId('spec-status')).toContainText('approved', { timeout: 10_000 });
  expect(actionCalls()).toContainEqual([
    'spec-approve',
    '053',
    '-Decision:All open questions with their recommendation, but use IndexedDB',
    '-By:ann',
  ]);
  await expect(page.getByRole('button', { name: 'Approve spec' })).toHaveCount(0);
});

test('a spec containing <script> shows it as text', async ({ page }) => {
  await login(page, 'ann');
  await page.goto('/#/specs/053');
  const text = page.getByTestId('spec-text');
  await expect(text).toContainText('<script>window.specScriptRan = true</script>');
  await expect(text.locator('script')).toHaveCount(0);
  expect(await page.evaluate(() => (window as unknown as { specScriptRan?: boolean }).specScriptRan)).toBeUndefined();
  await expect(page.locator('h1.spec-heading')).toHaveText('053 - Reviews <b>bold</b>');
});

test('a viewer cannot approve', async ({ page }) => {
  await login(page, 'vic');
  await page.goto('/#/specs/053');
  await expect(page.getByTestId('spec-status')).toContainText('draft');
  await expect(page.getByRole('button', { name: 'Approve spec' })).toHaveCount(0);
});
