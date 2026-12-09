// Overview at phone and desktop width: state line and queue from the stub,
// live updates without reload, the brake with confirmation, viewers without buttons.
import { expect, test } from '@playwright/test';
import { actionCalls, login, setState } from './setup.ts';

test.beforeEach(() => setState());

test('shows the state line and the queue from the stub and updates live', async ({ page }) => {
  await login(page, 'ann');
  await expect(page.getByTestId('state-line')).toHaveText(/^Run on mvp: spec 051, task 4 of 12, since \d\d:\d\d$/);
  const queue = page.getByTestId('queue');
  await expect(queue).toContainText('051 on mvp');
  await expect(queue).toContainText('052, 053 on mvp');
  await expect(page.getByTestId('count-done')).toHaveText('6/21');
  await expect(page.getByTestId('count-waiting')).toHaveText('2');
  await expect(page.getByTestId('live-dot')).toHaveClass(/live/);

  // The stub's output changes: the page follows without a reload.
  setState((s) => {
    s.locks = [];
    s.queue[0]!.state = 'done';
    s.queue[1]!.state = 'running';
  });
  await expect(page.getByTestId('state-line')).toHaveText('Idle', { timeout: 10_000 });
  await expect(queue.locator('li.running')).toContainText('052, 053');
});

test('the brake asks first, calls stop and shows stopped', async ({ page }) => {
  await login(page, 'ann');
  await page.getByTestId('brake').click();
  await expect(page.getByText('Stop all runs before their next task?')).toBeVisible();
  expect(actionCalls()).toEqual([]);
  await page.getByRole('button', { name: 'Yes, emergency stop' }).click();
  await expect(page.getByTestId('stop-state')).toContainText('Stopped by ann', { timeout: 10_000 });
  expect(actionCalls()).toContainEqual(['stop', '-By:ann']);
});

test('cancel keeps the brake off', async ({ page }) => {
  await login(page, 'ann');
  await page.getByTestId('brake').click();
  await page.getByRole('button', { name: 'Cancel' }).click();
  await expect(page.getByTestId('brake')).toBeVisible();
  expect(actionCalls()).toEqual([]);
});

test('a viewer sees the same page without action buttons', async ({ page }) => {
  await login(page, 'vic');
  await expect(page.getByTestId('state-line')).toContainText('Run on mvp');
  await expect(page.getByTestId('queue')).toContainText('051 on mvp');
  await expect(page.locator('main button')).toHaveCount(0);
  await expect(page.getByRole('form', { name: 'Add specs' })).toHaveCount(0);
});

test('the layout fits the width, with the tabs in reach', async ({ page }, info) => {
  await login(page, 'ann');
  const width = await page.evaluate(() => document.documentElement.scrollWidth);
  expect(width).toBeLessThanOrEqual(page.viewportSize()!.width);
  const nav = await page.getByRole('navigation', { name: 'Views' }).boundingBox();
  if (info.project.name === 'phone') expect(nav!.y).toBeGreaterThan(700);
  else expect(nav!.y).toBeLessThan(150);
});
