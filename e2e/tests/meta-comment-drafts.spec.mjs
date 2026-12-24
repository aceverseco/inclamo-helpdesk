// Scenarios of behavior contract `meta-comment-drafts`: a public reply the AI
// agent has prepared, and what a person makes of it. Each describe is a
// requirement, each test one of its scenarios; scripts/check-e2e-coverage.mjs
// relies on the names.
//
// The agent is the stand-in of e2e/stand-in-agent, which prepares what a test
// says; Meta is the stand-in of e2e/stand-in-meta, which tells what stands under
// a post now. Every test connects both anew in the account "E2E Comments" and
// removes them afterwards (e2e/lib/comments.mjs).
import { test, expect } from '@playwright/test';
import { users } from '../lib/helpdesk.mjs';
import { helpdeskUrl } from '../lib/website.mjs';
import { meta, person } from '../lib/meta.mjs';
import {
  MARKER, admin, agent, openHelpdesk, disconnectAll, postOf, asks, detailOf, listOf, repliesUnder, doneAtMeta, expectNoConversation,
  connectAgent, questionAbout, decide, prepared, draftCard, owner, item, words, threadCard, filterBy, openThreads, openThread, send, publish, photograph,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 240_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

const text = page => page.getByTestId('comment-draft-text');
const TURNS = '/inclamo/meta/comment-turns';

// A post with one question, to which the agent has prepared this reply.
async function drafted(name, question, reply) {
  const { shop, post } = await postOf(name);
  await connectAgent(shop);
  const comment = await asks(post, question);
  await prepared(question, reply);
  return { shop, post, comment };
}

// --- A draft names its audience and leaves only with a person's consent ----------

test.describe("A draft names its audience and leaves only with a person's consent", () => {
  test('Draft changed and published', async ({ page }, info) => {
    const { shop, post, comment } = await drafted('Changed draft', 'Does it fold?', 'It folds flat in a moment');
    await openThreads(page);
    await filterBy(page, 'drafts').click();
    await expect(threadCard(page, comment.thread).getByTestId('comment-status')).toHaveText('AI draft');
    await openThread(page, comment.thread);

    // Who speaks, to whom, before whom, and what will stand at the end.
    await expect(draftCard(page)).toHaveAttribute('data-target', String(comment.id));
    for (const said of ['Public', shop.name, 'Does it fold?']) await expect(page.getByTestId('comment-audience')).toContainText(said);
    await expect(text(page)).toHaveValue('It folds flat in a moment');
    await expect(page.getByTestId('comment-draft-marker')).toHaveText(MARKER);
    await expect(owner(page)).toContainText('Handled by the AI agent');
    await photograph(page, info, 'comments-draft');
    expect(await doneAtMeta()).toEqual([]);

    await text(page).fill('Yes, it folds flat and fits under a bed');
    const { status, body } = await publish(page);
    expect(status, JSON.stringify(body)).toBe(200);
    const reply = body.thread.comments.at(-1);
    expect(reply).toMatchObject({ own: true, by_ai: true, text: `Yes, it folds flat and fits under a bed ${MARKER}`, sent_by: { id: agent.userId } });
    expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: reply.text }]);
    await expect(item(page, reply)).toContainText(`${reply.sent_by.name}, AI draft`);
    await expect(draftCard(page)).toHaveCount(0);
    await expect(threadCard(page, comment.thread)).toHaveCount(0);

    // Whoever published it did not take the thread over.
    expect(await detailOf(comment.thread)).toMatchObject({ status: 'answered', owner: { kind: 'ai' }, draft: null });
    expect((await listOf()).counts).toMatchObject({ answered: 1, drafts: 0, handed: 0 });
  });

  test('Own words instead of the draft', async ({ page }) => {
    const { shop, post, comment } = await drafted('Own words', 'Is it loud?', 'It is as quiet as a mouse');
    const other = await asks(post, 'Is it slow?', person('Boris Example'));
    await prepared('Is it slow?', 'It takes its time');
    const { draft } = await detailOf(comment.thread);

    await openThreads(page);
    await openThread(page, comment.thread);
    await page.getByTestId('comment-draft-write').click();
    await expect(page.getByTestId('comment-draft-aside')).toContainText('It goes away when you send your own reply');
    await words(page).fill('You will not hear it');
    const sent = await send(page);
    expect(sent.status).toBe(201);
    expect(sent.body.thread).toMatchObject({ status: 'answered', owner: { kind: 'ai' }, draft: null });
    await expect(page.getByTestId('comment-draft-aside')).toHaveCount(0);

    // A draft that is turned down is gone, and the question still waits for somebody.
    await openThread(page, other.thread);
    await expect(text(page)).toHaveValue('It takes its time');
    await expect(page.getByTestId('comment-draft-reject')).not.toHaveAttribute('aria-disabled', 'true');
    await page.getByTestId('comment-draft-reject').click();
    await expect(draftCard(page)).toHaveCount(0);
    await expect(words(page)).toBeVisible();
    const turnedDown = await detailOf(other.thread);
    expect(turnedDown).toMatchObject({ status: 'needs_reply', owner: { kind: 'ai' }, draft: null });

    // Neither of them can leave later.
    const late = await agent.post(`${TURNS}/${draft.turn_id}/approve`, { operation_id: 'late-1', text: draft.text });
    expect([late.status, late.body.error]).toEqual([409, 'answered_meanwhile']);
    expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: 'You will not hear it' }]);
    expect(await doneAtMeta()).toEqual([`POST /${comment.external}/comments`]);
  });

  test('Concurrent approval', async ({ page, browser }) => {
    const { shop, post, comment } = await drafted('Two reviewers', 'Is it sharp?', 'It is, so mind your fingers');
    const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
    try {
      const other = await context.newPage();
      await openThreads(page);
      await openThreads(other, users.admin);
      for (const one of [page, other]) {
        await openThread(one, comment.thread);
        await expect(text(one)).toHaveValue('It is, so mind your fingers');
      }

      const answers = await Promise.all([publish(page), publish(other)]);

      // Both are shown the one reply that is out, and nobody can publish another.
      const out = `It is, so mind your fingers ${MARKER}`;
      expect(answers.map(({ status }) => status), JSON.stringify(answers.map(({ body }) => body.error))).toEqual([200, 200]);
      for (const { body } of answers) expect(body.thread.comments.filter(one => one.own).map(one => one.text)).toEqual([out]);
      for (const one of [page, other]) {
        await expect(one.locator('[data-testid="comment-item"][data-kind="store"]')).toContainText(out);
        await expect(draftCard(one)).toHaveCount(0);
      }
      expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: out }]);
      expect(await doneAtMeta()).toEqual([`POST /${comment.external}/comments`]);
    } finally {
      await context.close();
    }
  });
});

// --- A draft that no longer holds is not published --------------------------------

test.describe('A draft that no longer holds is not published', () => {
  test('Another link under a draft', async ({ page }) => {
    const { shop, post, comment } = await drafted('Another link', 'Where can I read more?', 'Thank you for your interest');
    await openThreads(page);
    await openThread(page, comment.thread);
    await text(page).fill('Thank you, here is all about it');

    // A colleague gives the post a link while the draft is being changed.
    const url = 'https://shop.example.com/read-more';
    const { ref, publication } = comment.thread.post;
    const saved = await admin.put('/inclamo/meta/binding', { publication: ref, revision: publication.binding?.revision ?? 0, url });
    expect(saved.status, JSON.stringify(saved.body)).toBe(200);
    await expect(page.getByTestId('comment-draft-notice')).toContainText('can no longer be published', { timeout: 45_000 });
    await expect(text(page)).toHaveValue('Thank you, here is all about it');
    await expect(page.getByTestId('comment-draft-publish')).toHaveCount(0);

    // The agent is asked anew, with the link; the words of the person go only when they say so.
    const anew = await questionAbout('Where can I read more?');
    expect(anew.post.link).toBe(url);
    expect(await decide(anew, `Here is more: ${url}`)).toMatchObject({ status: 201, body: { state: 'draft' } });
    await expect(page.getByTestId('comment-draft-notice')).toContainText('another draft', { timeout: 45_000 });
    await expect(page.getByTestId('comment-draft-drop')).not.toHaveAttribute('aria-disabled', 'true');
    await page.getByTestId('comment-draft-drop').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect(text(page)).toHaveValue(`Here is more: ${url}`);
    expect(await doneAtMeta()).toEqual([]);
    expect((await publish(page)).status).toBe(200);
    expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: `Here is more: ${url} ${MARKER}` }]);
  });

  test('Meta refuses the reply', async ({ page }) => {
    const { shop, post, comment } = await drafted('Refused', 'Does it float?', 'It floats like a cork');
    await openThreads(page);
    await openThread(page, comment.thread);
    await text(page).fill('It floats, even in the rain');
    await meta.answers(shop.page, 'reply', 'refused');
    const refused = await publish(page);
    expect([refused.status, refused.body.error]).toEqual([422, 'meta_refused']);

    // The draft is there with the words of the person, and says why it is not out.
    await expect(page.getByTestId('comment-draft-problem')).toContainText(refused.body.message);
    await expect(text(page)).toHaveValue('It floats, even in the rain');
    expect(await detailOf(comment.thread)).toMatchObject({ status: 'needs_reply', draft: { text: 'It floats, even in the rain', state: 'draft', problem: 'meta_refused' } });
    expect(await repliesUnder(post, shop)).toEqual([]);

    await meta.answers(shop.page, 'reply', null);
    expect((await publish(page)).status).toBe(200);
    expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: `It floats, even in the rain ${MARKER}` }]);
  });
});
