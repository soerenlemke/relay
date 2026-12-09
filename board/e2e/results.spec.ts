// Results at phone and desktop width: task commits with a diff view, only
// for known commits, and the "Try it" checklist that remembers who ticked.
import { expect, test } from '@playwright/test';
import { login, repoCommits, setState, sideCommit } from './setup.ts';

test.beforeEach(() => setState());

test('a task links to its diff; the diff shows its files', async ({ page }) => {
  await login(page, 'vic');
  await page.goto('/#/results');
  const tasks = page.getByTestId('results-050');
  await expect(tasks).toContainText('1 round(s), 12.5 min, 0.42 USD');
  await tasks.getByTestId('diff-link-050-t2').click();
  const diff = page.getByTestId('diff');
  await expect(diff).toContainText('feat: Checkout step 2 (spec 050, task 2)');
  await expect(diff.locator('summary')).toContainText('src/checkout.ts');
  await expect(diff.locator('.dl.add').first()).toBeVisible();
});

test('a commit that is not in the state gets 404', async ({ page }) => {
  await login(page, 'vic');
  // A real commit on another branch, which relay state does not list.
  const side = sideCommit();
  const unknown = await page.request.get(`/api/diff/${side}`);
  expect(unknown.status()).toBe(404);
  const known = await page.request.get(`/api/diff/${repoCommits()[0]!.sha}`);
  expect(known.status()).toBe(200);
  await page.goto(`/#/results/${side.slice(0, 7)}`);
  await expect(page.locator('main')).toContainText('Not a commit of the integration branch');
});

test('ticking a manual check persists across reload and shows who ticked it', async ({ page }) => {
  await login(page, 'ann');
  await page.goto('/#/results');
  const list = page.getByTestId('try-050');
  const box = list.getByRole('checkbox', { name: /try checkout step 2 by hand/ });
  await box.check();
  await expect(page.getByTestId('check-050-t2#1')).toContainText('ticked by ann');
  await page.reload();
  await expect(page.getByTestId('try-050').getByRole('checkbox', { name: /try checkout step 2 by hand/ })).toBeChecked();
  await expect(page.getByTestId('check-050-t2#1')).toContainText('ticked by ann');
  // Clean up for the other viewport.
  await page.getByTestId('try-050').getByRole('checkbox', { name: /try checkout step 2 by hand/ }).uncheck();
  await expect(page.getByTestId('check-050-t2#1')).toContainText('unticked by ann');
});

test('a viewer sees the ticks but cannot change them', async ({ page }) => {
  await login(page, 'vic');
  await page.goto('/#/results');
  await expect(page.getByTestId('try-050').getByRole('checkbox').first()).toBeDisabled();
  await expect(page.getByTestId('pr-link')).toHaveAttribute('href', 'https://github.com/acme/demo-shop/pull/7');
});
