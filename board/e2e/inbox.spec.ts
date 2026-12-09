// Inbox at phone and desktop width: approving a gate, accepting a
// recommendation, answering, the badge count, done items with their person.
import { expect, test } from '@playwright/test';
import { actionCalls, login, setState } from './setup.ts';

test.beforeEach(() =>
  setState((s) => {
    // A second open question and an answered one (not counted).
    s.questions.push({ spec: '052', task: 2, key: '052-t2', text: 'open question: Which colour?', answers: [], line: '', lines: [] });
    s.questions.push({ spec: '051', task: 3, key: '051-t3', text: 'open question: Old one? Recommendation: yes.', answers: ['answer from bob (2026-01-01 10:00): yes'], line: '', lines: [] });
  }),
);

test('the badge counts gates plus open questions', async ({ page }) => {
  await login(page, 'ann');
  await expect(page.getByTestId('inbox-badge')).toHaveText('3');
  await page.getByRole('link', { name: /Inbox/ }).click();
  await expect(page.getByTestId('inbox').locator('> li')).toHaveCount(3);
  await expect(page.getByTestId('gate-051-t2')).toContainText('package.json');
});

test('approving a gate asks first and calls gate-approve with its spec-task', async ({ page }) => {
  await login(page, 'ann');
  await page.goto('/#/inbox');
  const gate = page.getByTestId('gate-051-t2');
  await gate.getByRole('button', { name: 'Approve' }).click();
  expect(actionCalls()).toEqual([]);
  await gate.getByRole('button', { name: 'Yes, approve' }).click();
  await expect(page.getByTestId('done-today')).toContainText('Gate 051-t2 approved by ann', { timeout: 10_000 });
  expect(actionCalls()).toContainEqual(['approve', '051-t2', '-By:ann']);
  await expect(page.getByTestId('inbox-badge')).toHaveText('2');
});

test('accept calls question-accept; an answer with text calls question-answer', async ({ page }) => {
  await login(page, 'ann');
  await page.goto('/#/inbox');
  await page.getByTestId('question-052-t1').getByRole('button', { name: 'Accept recommendation' }).click();
  await expect(page.getByTestId('done-today')).toContainText('052-t1 answered by ann', { timeout: 10_000 });
  expect(actionCalls()).toContainEqual(['answer', '052-t1', '-Second:Recommendation accepted', '-By:ann']);

  const other = page.getByTestId('question-052-t2');
  await other.getByRole('button', { name: 'Answer' }).click();
  await other.getByLabel('Your answer').fill('Green, like the logo');
  await other.getByRole('button', { name: 'Send answer' }).click();
  await expect(page.getByTestId('done-today')).toContainText('052-t2 answered by ann', { timeout: 10_000 });
  expect(actionCalls()).toContainEqual(['answer', '052-t2', '-Second:Green, like the logo', '-By:ann']);
  await expect(page.getByTestId('inbox-badge')).toHaveText('1');
});

test('a viewer sees the inbox without buttons', async ({ page }) => {
  await login(page, 'vic');
  await page.goto('/#/inbox');
  await expect(page.getByTestId('inbox').locator('> li')).toHaveCount(3);
  await expect(page.locator('main button')).toHaveCount(0);
});
