// Scenarios of behavior contract `meta-comment-actions`: what a person does in
// public with one comment of a shopper, a reply, hiding, showing again and
// deleting. Each describe is a requirement, each test one of its scenarios;
// scripts/check-e2e-coverage.mjs relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: it carries the actions out, tells
// what stands under a post now and which calls it received, and can refuse a
// call or carry it out without an answer. Every test connects Pages of its own
// in the account "E2E Comments" and removes them afterwards
// (e2e/lib/comments.mjs).
import { test, expect } from '@playwright/test';
import { meta, person, facebookPost, instagramPost, ALL_PERMISSIONS } from '../lib/meta.mjs';
import {
  admin, agent, openHelpdesk, disconnectAll, started, listOf, detailOf, taken, refresh, doneAtMeta, expectNoConversation,
  threadCard, item, composer, words, filterBy, openThreads, openThread, send,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 180_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

const problem = page => page.getByTestId('comment-problem');
const expectTarget = (page, comment) => expect(composer(page)).toHaveAttribute('data-target', String(comment.id));

// A Page with one post, and the comments Anna wrote under it as the helpdesk has them.
async function asked(name, ...texts) {
  const shop = await started(name);
  const post = facebookPost({ on: shop, caption: `A lamp of ${name}` });
  await meta.publish(post);
  const anna = person('Anna Example');
  const ids = [];
  for (const text of texts) ids.push(await meta.comment(post, { by: anna, text }));
  const { thread } = await taken(texts.at(-1));
  return { shop, post, ids, thread, comments: (await detailOf(thread)).comments };
}
// What the store says under a publication now: [{ under, text }].
const repliesUnder = async (publication, by) => (await meta.comments(publication)).filter(comment => comment.by === by).map(({ under, text }) => ({ under, text }));

// --- A public reply identifies its true audience --------------------------------

test.describe('A public reply identifies its true audience', () => {
  test('Nested target on a restricted source', async ({ page }, info) => {
    const shop = await started('Nested');
    const photo = instagramPost({ on: shop, caption: 'A lantern by the lake' });
    await meta.publish(photo);
    const first = await meta.comment(photo, { by: person('anna.example'), text: 'Lovely colour' });
    const text = `@${shop.username} is it waterproof?`;
    await meta.comment(photo, { by: person('boris.example'), under: first, text });
    const target = await taken(text);

    // Before anything is sent the page says who speaks, to whom, before whom, and where it lands.
    await openThreads(page);
    await openThread(page, target.thread);
    await expectTarget(page, target);
    for (const said of ['Public', shop.name, text]) await expect(page.getByTestId('comment-audience')).toContainText(said);
    await expect(page.getByTestId('comment-place')).toContainText('under the first comment');
    await expect(page.getByTestId('comment-place')).toContainText('@boris.example');
    await expect(item(page, target).getByTestId('comment-elsewhere')).toBeVisible();
    await page.screenshot({ path: info.outputPath('comments-place.png') });
    expect(await doneAtMeta()).toEqual([]);

    await words(page).fill('Yes, it is made for the garden');
    const { status, body } = await send(page);
    expect(status).toBe(201);
    const reply = body.thread.comments.at(-1);
    expect(reply).toMatchObject({ own: true, text: '@boris.example Yes, it is made for the garden', sent_by: { id: agent.userId } });
    await expect(item(page, reply)).toContainText('Public');
    await expect(item(page, reply)).toContainText(reply.sent_by.name);
    expect(await repliesUnder(photo, shop.instagram)).toEqual([{ under: first, text: reply.text }]);
    expect(await doneAtMeta()).toEqual([`POST /${first}/replies`]);
  });

  test('Revocation while editing', async ({ page }) => {
    const { shop, post, ids, thread } = await asked('Revoked', 'Is it dimmable?');
    const answer = 'It is, with any dimmer';
    await openThreads(page);
    await openThread(page, thread);
    await words(page).fill(answer);

    await meta.grant(shop.token, { scopes: ALL_PERMISSIONS.filter(name => name !== 'pages_manage_engagement') });
    const refused = await send(page);
    expect([refused.status, refused.body.error]).toEqual([422, 'permission_missing']);
    await expect(problem(page)).toHaveText(refused.body.message);
    await expect(page.getByTestId('comment-not-allowed')).toBeVisible();
    await expect(words(page)).toHaveValue(answer);
    expect(await doneAtMeta()).toEqual([]);
    expect((await detailOf(thread)).status).toBe('needs_reply');

    // Once the access is renewed the same words go out.
    await meta.grant(shop.token, { scopes: ALL_PERMISSIONS });
    expect((await send(page)).status).toBe(201);
    await expect(words(page)).toHaveValue('');
    expect(await repliesUnder(post, shop.page)).toEqual([{ under: ids[0], text: answer }]);
  });

  test('Meta does not say whether the reply was published', async ({ page }, info) => {
    const { shop, post, ids, thread } = await asked('Unknown', 'Is there a smaller one?');
    const answer = 'There is, in our shop';
    await openThreads(page);
    await openThread(page, thread);
    await words(page).fill(answer);
    await meta.answers(shop.page, 'reply', 'lost');
    const lost = await send(page);
    await meta.answers(shop.page, 'reply', null);
    expect([lost.status, lost.body.error]).toEqual([409, 'outcome_unknown']);

    // It is said that it may be out, and nothing goes out again before a look at the comments.
    await expect(page.getByTestId('comment-doubt')).toContainText(lost.body.message);
    await expect(words(page)).toHaveValue(answer);
    await expect(page.getByTestId('comment-send')).toHaveAttribute('aria-disabled', 'true');
    await page.screenshot({ path: info.outputPath('comments-doubt.png') });
    await page.getByTestId('comment-doubt-refresh').click();

    // The look finds it, and the words are not left to be sent twice.
    await expect(page.locator('[data-testid="comment-item"][data-kind="store"]')).toContainText(answer, { timeout: 45_000 });
    await expect(words(page)).toHaveValue('');
    await expect(page.getByTestId('comment-doubt')).toHaveCount(0);
    const after = await detailOf(thread);
    expect(after.status).toBe('answered');
    expect(after.comments.filter(comment => comment.own)).toMatchObject([{ text: answer, sent_by: { id: agent.userId } }]);
    expect(await repliesUnder(post, shop.page)).toEqual([{ under: ids[0], text: answer }]);
    expect(await doneAtMeta()).toEqual([`POST /${ids[0]}/comments`]);
  });
});

// --- Public content stays separate from private data ------------------------------

test.describe('Public content stays separate from private data', () => {
  test('Order macro at closing time', async ({ page }) => {
    const { shop, post, ids, thread } = await asked('Closed hours', 'Where is my order?');
    // The inbox greets, says that it is closed, and asks how it went: in private messages.
    const hours = Array.from({ length: 7 }, (_, day) => ({ day_of_week: day, closed_all_day: true, open_all_day: false }));
    const inbox = await admin.patch(`/inboxes/${shop.inbox}`, {
      greeting_enabled: true, greeting_message: 'Hello from the workshop', working_hours_enabled: true, out_of_office_message: 'We are closed', working_hours: hours, csat_survey_enabled: true,
    });
    expect(inbox).toMatchObject({ status: 200, body: { greeting_enabled: true, working_hours_enabled: true, csat_survey_enabled: true } });

    await openThreads(page);
    await openThread(page, thread);
    for (const [text, error] of [
      ['{{contact.first_name}}, order {{order.number}} is on its way, we wrote to {{contact.email}}', 'text_variables'],
      ['We wrote to anna@example.com', 'text_contact_details'],
      ['Call us at +1 500 555 0006', 'text_contact_details'],
      ['Your order #1004 is on its way', 'text_order'],
    ]) {
      await words(page).fill(text);
      const refused = await send(page);
      expect([refused.status, refused.body.error], text).toEqual([422, error]);
      await expect(problem(page)).toHaveText(refused.body.message);
      await expect(words(page)).toHaveValue(text);
    }
    expect(await doneAtMeta()).toEqual([]);
    expect((await detailOf(thread)).comments).toHaveLength(1);

    // What everyone may read goes out as it was written, and nothing follows it.
    const answer = 'Write to us in private messages, or see https://shop.example.com/delivery';
    await words(page).fill(answer);
    expect((await send(page)).status).toBe(201);
    await refresh();
    expect(await repliesUnder(post, shop.page)).toEqual([{ under: ids[0], text: answer }]);
    expect(await doneAtMeta()).toEqual([`POST /${ids[0]}/comments`]);
  });
});

// --- Moderation targets a single comment --------------------------------------------

test.describe('Moderation targets a single comment', () => {
  test('Hide and restore', async ({ page }) => {
    const { post, ids, thread, comments: [rude, sibling] } = await asked('Hidden', 'This lamp is ugly', 'But how much is it?');
    const hiddenAtMeta = async () => (await meta.comments(post)).map(({ id, hidden }) => [id, hidden]);
    await openThreads(page);
    await openThread(page, thread);

    await item(page, rude).getByTestId('comment-hide').click();
    await expect(item(page, rude)).toHaveAttribute('data-state', 'hidden');
    await expect(item(page, sibling)).toHaveAttribute('data-state', 'visible');
    expect(await hiddenAtMeta()).toEqual([[ids[0], true], [ids[1], false]]);
    await expect(item(page, rude).getByTestId('comment-reply')).toHaveCount(0);
    await filterBy(page, 'hidden').click();
    await expect(threadCard(page, thread)).toBeVisible();

    await item(page, rude).getByTestId('comment-show').click();
    await expect(item(page, rude)).toHaveAttribute('data-state', 'visible');
    await expect(threadCard(page, thread)).toHaveCount(0);
    expect(await hiddenAtMeta()).toEqual([[ids[0], false], [ids[1], false]]);

    // Two calls about one comment, and nobody was answered.
    expect(await doneAtMeta()).toEqual([`POST /${ids[0]}`, `POST /${ids[0]}`]);
    expect((await listOf()).counts).toEqual({ all: 1, needs_reply: 1, answered: 0, hidden: 0 });
    expect((await detailOf(thread)).comments.map(comment => comment.answered_at)).toEqual([null, null]);
  });

  test('Delete refused', async ({ page }) => {
    const { shop, post, ids, thread, comments: [unwanted, sibling] } = await asked('Undeletable', 'Buy my watches', 'Is it made of brass?');
    const dialog = page.getByTestId('comment-confirm');
    const standing = async () => (await meta.comments(post)).map(({ id }) => id);
    await openThreads(page);
    await openThread(page, thread);

    // A no deletes nothing and asks nobody.
    await item(page, unwanted).getByTestId('comment-delete').click();
    await expect(dialog).toContainText('Buy my watches');
    await expect(dialog).toContainText('This cannot be undone');
    await page.getByTestId('comment-confirm-no').click();
    await expect(dialog).toHaveCount(0);
    expect(await doneAtMeta()).toEqual([]);

    // Facebook refuses: the comment stays, with the reason beside it.
    await meta.answers(shop.page, 'delete', 'refused');
    await item(page, unwanted).getByTestId('comment-delete').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect(item(page, unwanted).getByTestId('comment-refusal')).toContainText('did not accept this');
    await expect(item(page, unwanted)).toHaveAttribute('data-state', 'visible');
    await expect(item(page, unwanted)).toContainText('Buy my watches');
    expect(await standing()).toEqual(ids);

    await meta.answers(shop.page, 'delete', null);
    await item(page, unwanted).getByTestId('comment-delete').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect(item(page, unwanted)).toHaveAttribute('data-state', 'deleted');
    await expect(item(page, unwanted)).not.toContainText('Buy my watches');
    await expect(item(page, unwanted).getByTestId('comment-refusal')).toHaveCount(0);
    await expect(item(page, sibling)).toHaveAttribute('data-state', 'visible');
    expect(await standing()).toEqual([ids[1]]);
    expect(await doneAtMeta()).toEqual([`DELETE /${ids[0]}`, `DELETE /${ids[0]}`]);
  });

  test('Comment deleted while the reply was written', async ({ page }) => {
    const { shop, post, ids, thread, comments: [stays, goes] } = await asked('Too late', 'Is it heavy?', 'Never mind');
    const answer = 'About two kilograms';
    await openThreads(page);
    await openThread(page, thread);
    await expectTarget(page, goes);
    await words(page).fill(answer);
    await meta.remove(ids[1]);
    const refused = await send(page);
    expect([refused.status, refused.body.error]).toEqual([409, 'comment_deleted']);

    // The words stay to be copied, and cannot be sent to what is gone nor by themselves to another comment.
    await expect(item(page, goes)).toHaveAttribute('data-state', 'deleted');
    await expect(page.getByTestId('comment-target-lost')).toBeVisible();
    await expectTarget(page, goes);
    await expect(words(page)).toHaveValue(answer);
    await expect(page.getByTestId('comment-send')).toHaveAttribute('aria-disabled', 'true');
    expect(await repliesUnder(post, shop.page)).toEqual([]);
    await item(page, stays).getByTestId('comment-reply').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expectTarget(page, stays);
    await words(page).fill(answer);
    expect((await send(page)).status).toBe(201);
    expect(await repliesUnder(post, shop.page)).toEqual([{ under: ids[0], text: answer }]);
  });
});
