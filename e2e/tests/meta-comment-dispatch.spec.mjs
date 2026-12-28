// Scenarios of behavior contract `meta-comment-dispatch`: replies the AI agent
// may send by itself, which wait while a limit holds and go once it does not.
// Each describe is a requirement, each test one of its scenarios;
// scripts/check-e2e-coverage.mjs relies on the names.
//
// The limits of the test installation let one reply of an account go a minute
// after the other (INCLAMO_META_COMMENT_LIMITS in dev/docker-compose.e2e.yaml).
// The agent is the stand-in of e2e/stand-in-agent, Meta the one of
// e2e/stand-in-meta. Every test connects both anew in the account "E2E Comments"
// and removes them afterwards (e2e/lib/comments.mjs): how much the AI has sent
// goes with them.
import { test, expect } from '@playwright/test';
import { signIn, users } from '../lib/helpdesk.mjs';
import { standIn } from '../lib/agent.mjs';
import { meta, facebook, person, facebookPost, ALL_PERMISSIONS } from '../lib/meta.mjs';
import {
  AUTOMATIC, COMMENTS, MARKER, account, agent, openHelpdesk, disconnectAll, staffed, setUp, postOf, asks, detailOf, threadOnce, repliesUnder, doneAtMeta,
  expectNoConversation, connectAgent, prepared, draftCard, owner, threadCard, item, openThreads, openThread, publish, photograph,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 420_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

const waitingWhy = page => page.getByTestId('comment-draft-why');
const byItself = ({ status }) => status === 'answered';
const texts = async (post, shop) => (await repliesUnder(post, shop)).map(({ text }) => text);

// --- Temporary limits preserve work -------------------------------------------------

test.describe('Temporary limits preserve work', () => {
  test('Two replies at once', async ({ page }, info) => {
    // An administrator lets the AI answer questions about products without a check.
    const shop = await staffed('By itself');
    const post = facebookPost({ on: shop, caption: 'A lamp that answers' });
    await meta.publish(post);
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${account}/settings/comments`);
    await page.locator(`[data-testid="comments-source"][data-source="${facebook(shop)}"]`).getByTestId('comments-setup').click({ timeout: 45_000 });
    await page.getByTestId('comments-mode-automatic').check();
    await photograph(page, info, 'comments-wizard-automatic');
    await page.getByTestId('comments-category-product_question').check();
    await page.getByTestId('comments-next').click();
    await photograph(page, info, 'comments-wizard-review');
    await expect(page.getByTestId('comments-confirm')).not.toHaveAttribute('aria-disabled', 'true');
    const started = page.waitForResponse(response => new URL(response.url()).pathname.endsWith(COMMENTS) && response.request().method() === 'POST');
    await page.getByTestId('comments-confirm').click();
    expect((await started).status()).toBe(201);

    await connectAgent(shop);
    const first = await asks(post, 'Is it dimmable?', person('Anna Example'));
    const second = await asks(post, 'Is it washable?', person('Boris Example'));
    await prepared('Is it dimmable?', 'It is, with any dimmer', 'waiting');
    await threadOnce(first.thread, byItself);
    await prepared('Is it washable?', 'It is, with a wet cloth', 'waiting');

    // The second keeps its place, and says what it waits for and until when.
    const held = await threadOnce(second.thread, ({ draft }) => draft?.problem === 'limit_reached');
    expect(new Date(held.draft.due_at).getTime()).toBeGreaterThan(Date.now());
    await openThreads(page);
    await openThread(page, second.thread);
    await expect(threadCard(page, second.thread).getByTestId('comment-status')).toHaveText('Reply waits');
    await expect(draftCard(page)).toHaveAttribute('data-state', 'waiting');
    await expect(waitingWhy(page)).toContainText('as many replies by itself as the installation allows for now');
    await expect(waitingWhy(page)).toContainText('It will be published by itself after');
    await expect(page.getByTestId('comment-draft-waiting-text')).toHaveText(`It is, with a wet cloth ${MARKER}`);
    await expect(page.getByTestId('comment-draft-publish')).toHaveCount(0);
    await photograph(page, info, 'comments-waiting');
    expect(await texts(post, shop)).toEqual([`It is, with any dimmer ${MARKER}`]);

    // Then it goes, once, without anybody's approval.
    const { comments } = await threadOnce(second.thread, byItself, 150_000);
    expect(comments.at(-1)).toMatchObject({ own: true, by_ai: true, sent_by: null, text: `It is, with a wet cloth ${MARKER}` });
    await expect(item(page, comments.at(-1))).toContainText('AI agent', { timeout: 45_000 });
    await expect(draftCard(page)).toHaveCount(0);
    expect(await repliesUnder(post, shop)).toEqual([
      { under: first.external, text: `It is, with any dimmer ${MARKER}` }, { under: second.external, text: `It is, with a wet cloth ${MARKER}` },
    ]);
    expect(await doneAtMeta()).toHaveLength(2);
  });
});

// --- Eligibility is checked at dispatch ---------------------------------------------

test.describe('Eligibility is checked at dispatch', () => {
  test('Work changes while waiting', async ({ page }) => {
    const { shop, post } = await postOf('Changing', AUTOMATIC);
    const closing = await staffed('Closing');
    await setUp(facebook(closing), AUTOMATIC);
    const elsewhere = facebookPost({ on: closing, caption: 'A lamp of another Page' });
    await meta.publish(elsewhere);
    await connectAgent(shop);
    const asked = {};
    for (const [key, on, text] of [
      ['ahead', post, 'Is it round?'], ['deleted', post, 'Is it oval?'], ['taken', post, 'Is it square?'], ['closed', elsewhere, 'Is it flat?'], ['valid', post, 'Is it tall?'],
    ]) asked[key] = await asks(on, text, person(`${key} Example`));

    await prepared('Is it round?', 'As round as the moon', 'waiting');
    await threadOnce(asked.ahead.thread, byItself);
    for (const text of ['Is it oval?', 'Is it square?', 'Is it flat?', 'Is it tall?']) await prepared(text, `Thank you, we are glad you ask: ${text}`, 'waiting');

    // Behind the first, one is deleted, one taken over, and a Page takes its permission back.
    await openThreads(page);
    await openThread(page, asked.taken.thread);
    await expect(draftCard(page)).toHaveAttribute('data-state', 'waiting');
    await page.getByTestId('comment-take').click();
    await expect(page.getByTestId('comment-confirm')).toContainText('will not be published');
    await page.getByTestId('comment-confirm-yes').click();
    await expect(owner(page)).toHaveAttribute('data-owner', 'person');
    await expect(draftCard(page)).toHaveCount(0);
    await meta.remove(asked.deleted.external);
    expect(await meta.notify(asked.deleted.external, { verb: 'remove' })).toBe(200);
    await meta.grant(closing.token, { scopes: ALL_PERMISSIONS.filter(name => name !== 'pages_manage_engagement') });

    // Only the last one goes; the others say why not.
    await threadOnce(asked.valid.thread, byItself, 180_000);
    expect(await texts(post, shop)).toEqual([`As round as the moon ${MARKER}`, `Thank you, we are glad you ask: Is it tall? ${MARKER}`]);
    expect((await detailOf(asked.deleted.thread)).comments).toMatchObject([{ state: 'deleted', text: null }]);
    expect(await detailOf(asked.taken.thread)).toMatchObject({ owner: { kind: 'person', id: agent.userId }, draft: null, status: 'needs_reply' });
    const closed = await threadOnce(asked.closed.thread, ({ draft }) => draft?.state === 'draft');
    expect(closed.draft).toMatchObject({ problem: 'permission_missing', text: 'Thank you, we are glad you ask: Is it flat?' });
    await openThread(page, asked.closed.thread);
    await expect(page.getByTestId('comment-draft-notice')).toContainText('Facebook does not let the helpdesk reply here');
    expect(await repliesUnder(elsewhere, closing)).toEqual([]);

    // Once the access is back a person publishes it, and no limit holds them.
    await meta.grant(closing.token, { scopes: ALL_PERMISSIONS });
    expect((await publish(page)).status).toBe(200);
    expect(await texts(elsewhere, closing)).toEqual([`Thank you, we are glad you ask: Is it flat? ${MARKER}`]);
  });

  test('Unknown outcome', async ({ page }) => {
    const { shop, post } = await postOf('Lost answer', AUTOMATIC);
    await connectAgent(shop);
    const comment = await asks(post, 'Is it safe?');
    await meta.answers(shop.page, 'reply', 'lost');
    // The page looks for the comments as it opens, and the helpdesk now and then: for now they are not given.
    await meta.answers(shop.page, 'published_posts', 'outage');
    await prepared('Is it safe?', 'It is safe for children', 'waiting');
    await threadOnce(comment.thread, ({ comments }) => comments[0].pending?.state === 'unknown');
    await meta.answers(shop.page, 'reply', null);
    await openThreads(page);
    await openThread(page, comment.thread);
    const doubt = page.getByTestId('comment-pending');
    await expect(doubt).toContainText('Meta did not say whether it published the reply');

    // It is out: a look at the comments tells, and nothing is sent again.
    await meta.answers(shop.page, 'published_posts', null);
    await expect(async () => {
      await page.getByTestId('comment-refresh').click();
      await expect(doubt).toHaveCount(0, { timeout: 5_000 });
    }).toPass({ timeout: 60_000 });
    const known = await threadOnce(comment.thread, byItself);
    expect(known.comments.filter(one => one.own)).toMatchObject([{ by_ai: true, text: `It is safe for children ${MARKER}` }]);
    expect(await repliesUnder(post, shop)).toEqual([{ under: comment.external, text: `It is safe for children ${MARKER}` }]);
    expect(await doneAtMeta()).toEqual([`POST /${comment.external}/comments`]);
    expect((await standIn.commentTurns(account)).filter(({ turn }) => turn.comments.some(({ id }) => id === comment.id))).toHaveLength(1);
  });
});
