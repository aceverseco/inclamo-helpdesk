// Scenarios of behavior contract `meta-comment-handoff`: who answers a shopper's
// comments, the AI agent, the team or one person. Each describe is a
// requirement, each test one of its scenarios; scripts/check-e2e-coverage.mjs
// relies on the names.
//
// The agent is the stand-in of e2e/stand-in-agent, which decides what a test
// says; Meta is the stand-in of e2e/stand-in-meta. Every test connects both anew
// in the account "E2E Comments" and removes them afterwards
// (e2e/lib/comments.mjs).
import { test, expect } from '@playwright/test';
import { meta, person } from '../lib/meta.mjs';
import {
  AUTOMATIC, MARKER, agent, openHelpdesk, disconnectAll, postOf, asks, detailOf, threadOnce, listOf, repliesUnder, doneAtMeta, expectNoConversation,
  connectAgent, questionAbout, decide, prepared, draftCard, owner, words, threadCard, filterBy, openThreads, openThread, send, photograph,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 420_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

// --- Explicit transfer controls ownership ---------------------------------------------

test.describe('Explicit transfer controls ownership', () => {
  test('One-time intervention', async ({ page }) => {
    const { shop, post } = await postOf('Intervention');
    await connectAgent(shop);
    const anna = person('Anna Example');
    const first = await asks(post, 'Is it wireless?', anna);
    const question = await questionAbout('Is it wireless?');
    await openThreads(page);
    await openThread(page, first.thread);
    await words(page).fill('It is, and it charges in an hour');
    expect((await send(page)).status).toBe(201);

    // The answer of the person stands: the agent's comes too late, and the comments are still its own.
    await expect(owner(page)).toHaveAttribute('data-owner', 'ai');
    const late = await decide(question, 'It needs no cable');
    expect([late.status, late.body.error]).toEqual([409, 'turn_not_open']);
    expect(await detailOf(first.thread)).toMatchObject({ status: 'answered', owner: { kind: 'ai' }, draft: null });

    // What the shopper asks next is its to answer, and it knows what was said.
    const next = await asks(post, 'And waterproof?', anna);
    expect(next.thread.id).toBe(first.thread.id);
    const following = await questionAbout('And waterproof?');
    expect(following.comments.map(({ text }) => text)).toEqual(['And waterproof?']);
    expect(following.earlier.map(({ from, text }) => [from, text])).toEqual([['shopper', 'Is it wireless?'], ['store', 'It is, and it charges in an hour']]);
    expect(await repliesUnder(post, shop)).toEqual([{ under: first.external, text: 'It is, and it charges in an hour' }]);
  });

  test('Takeover of a waiting reply', async ({ page }) => {
    const { shop, post } = await postOf('Taken over', AUTOMATIC);
    await connectAgent(shop);
    const ahead = await asks(post, 'Is it red?', person('Anna Example'));
    const behind = await asks(post, 'Is it blue?', person('Boris Example'));
    await prepared('Is it red?', 'As red as a cherry', 'waiting');
    await threadOnce(ahead.thread, ({ status }) => status === 'answered');
    await prepared('Is it blue?', 'As blue as the sea', 'waiting');
    const { draft } = await threadOnce(behind.thread, ({ draft: one }) => one?.problem === 'limit_reached');

    await openThreads(page);
    await openThread(page, behind.thread);
    await page.getByTestId('comment-take').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect(owner(page)).toContainText('Handled by you');
    await expect(draftCard(page)).toHaveCount(0);
    await page.getByTestId('comment-return').click();
    await expect(owner(page)).toHaveAttribute('data-owner', 'ai');

    // The AI has the comments again and is asked anew; what it had written before never goes.
    const anew = await questionAbout('Is it blue?');
    await page.waitForTimeout(Math.max(0, new Date(draft.due_at).getTime() - Date.now()) + 30_000);
    expect(await repliesUnder(post, shop)).toEqual([{ under: ahead.external, text: `As red as a cherry ${MARKER}` }]);
    const refused = await agent.post(`/inclamo/meta/comment-turns/${draft.turn_id}/approve`, { operation_id: 'late-1', text: draft.text });
    expect([refused.status, refused.body.error]).toEqual([409, 'taken_over']);
    expect((await decide(anew, 'It is, like the sky')).body).toEqual({ state: 'waiting' });
    await threadOnce(behind.thread, ({ status }) => status === 'answered');
    expect(await doneAtMeta()).toHaveLength(2);
    expect((await repliesUnder(post, shop)).at(-1)).toEqual({ under: behind.external, text: `It is, like the sky ${MARKER}` });
  });
});

// --- Only human work reaches the team -----------------------------------------------------

test.describe('Only human work reaches the team', () => {
  test('Urgent complaint', async ({ page }, info) => {
    const { shop, post } = await postOf('Complaint', AUTOMATIC);
    await connectAgent(shop);
    const complaint = await asks(post, 'It broke on the first day, I am furious!');
    const other = await asks(post, 'Is it green?', person('Boris Example'));
    expect(await decide(await questionAbout('It broke on the first day, I am furious!'), { category: 'complaint', disposition: 'reply', text: 'We are sorry to hear that' }))
      .toMatchObject({ status: 201, body: { state: 'handed' } });

    // Whatever the agent would say, a complaint is the team's.
    await openThreads(page);
    await filterBy(page, 'handed').click();
    await expect(page.getByTestId('comment-thread')).toHaveCount(1);
    await expect(threadCard(page, complaint.thread).getByTestId('comment-status')).toHaveText('Urgent');
    await openThread(page, complaint.thread);
    await expect(owner(page)).toHaveAttribute('data-owner', 'team');
    await expect(page.getByTestId('comment-urgent')).toBeVisible();
    await expect(page.getByTestId('comment-handed-why')).toContainText('Complaints always go to your team');
    await expect(draftCard(page)).toHaveCount(0);
    await photograph(page, info, 'comments-handed');
    expect((await listOf()).counts).toMatchObject({ all: 2, needs_reply: 2, handed: 1 });
    expect(await detailOf(other.thread)).toMatchObject({ owner: { kind: 'ai' }, urgent: false });
    expect(await doneAtMeta()).toEqual([]);

    // With an answer it is nobody's work any more; that it became no conversation,
    // with no time to answer it in, is checked after every test.
    await words(page).fill('We are sorry. Write to us and we will replace it');
    expect((await send(page)).status).toBe(201);
    await expect(threadCard(page, complaint.thread)).toHaveCount(0);
    await expect(page.getByTestId('comment-urgent')).toHaveCount(0);
    expect((await listOf()).counts).toMatchObject({ handed: 0, answered: 1 });
    expect(await repliesUnder(post, shop)).toEqual([{ under: complaint.external, text: 'We are sorry. Write to us and we will replace it' }]);
  });

  test('Spam', async ({ page }) => {
    const { shop, post } = await postOf('Spam');
    await connectAgent(shop);
    const spam = await asks(post, 'Buy my watches');
    expect(await decide(await questionAbout('Buy my watches'), { category: 'spam', disposition: 'reply', text: 'No, thank you' })).toMatchObject({ status: 201, body: { state: 'skipped' } });

    // Nobody is called, and whoever opens it reads why it has no answer.
    expect((await listOf()).counts).toMatchObject({ all: 1, drafts: 0, handed: 0 });
    await openThreads(page);
    await openThread(page, spam.thread);
    await expect(owner(page)).toHaveAttribute('data-owner', 'ai');
    await expect(page.getByTestId('comment-left-why')).toHaveText('The AI took this for spam and left it without a reply.');
    expect(await doneAtMeta()).toEqual([]);
    expect(await repliesUnder(post, shop)).toEqual([]);
  });
});
