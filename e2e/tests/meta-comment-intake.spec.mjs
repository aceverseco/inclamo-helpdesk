// Scenarios of behavior contract `meta-comment-intake`: which comments under
// the posts and Reels of a Facebook Page and its Instagram account come into the
// helpdesk, once each, and what is known of them. Each describe is a
// requirement, each test one of its scenarios; scripts/check-e2e-coverage.mjs
// relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: comments are written, edited and
// deleted there, and it tells the helpdesk of them only when a test says so,
// signed as Meta signs. Every test connects Pages of its own in the account
// "E2E Comments" and removes them afterwards (e2e/lib/comments.mjs). The helpdesk
// also asks Meta by itself every two minutes, so nothing here counts on its not
// having asked.
import { test, expect } from '@playwright/test';
import { eventually } from '../lib/helpdesk.mjs';
import { meta, facebook, instagram, person, facebookPost, instagramPost } from '../lib/meta.mjs';
import {
  DRAFTS, ITEMS, agent, openHelpdesk, disconnectAll, setUp, staffed, started, listOf, threadsOf, detailOf, refresh, takenIn, taken, byText,
  doneAtMeta, expectNoConversation, openThreads, openThread, threadCard,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 180_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

const MONTH = 30 * 86_400_000;
const textsOf = thread => thread.comments.map(comment => comment.text);
// Meta's notices are followed in the background: waits for what one has changed.
const followed = accept => eventually(() => threadsOf(), accept, { timeout: 60_000 });
// Whether the helpdesk read this comment by itself, as only a notice of it makes it do.
const readAlone = async comment => (await meta.requests()).requests.some(call => call.method === 'GET' && call.path.endsWith(`/${comment}`));

// --- Ingestion uses the source activation boundary ---------------------------

test.describe('Ingestion uses the source activation boundary', () => {
  test('Old publication, new comment', async () => {
    const shop = await staffed('Old posts');
    const anna = person('Anna Example');
    const published = new Date(Date.now() - MONTH);
    const publications = [
      facebookPost({ on: shop, caption: 'The lamp we began with', date: published }),
      instagramPost({ on: shop, caption: 'The same lamp by day', date: published }),
    ];
    await meta.publish(...publications);
    const early = [];
    for (const publication of publications) early.push(await meta.comment(publication, { by: anna, text: `Written before the start under ${publication.id}` }));
    for (const id of [facebook(shop), instagram(shop)]) await setUp(id, DRAFTS);
    await meta.forget();

    const fresh = [];
    for (const [index, publication] of publications.entries()) {
      const comment = await meta.comment(publication, { by: anna, text: `Written after it under ${publication.id}` });
      fresh.push(comment);
      // Meta repeats the same notice, sends another of the same comment, and one of the comment from before.
      const now = Date.now();
      for (const sent_at of [now, now, now + 1_000]) expect(await meta.notify(comment, { sent_at: new Date(sent_at).toISOString() })).toBe(200);
      expect(await meta.notify(early[index])).toBe(200);
    }
    await followed(threads => threads.length === 2);
    for (const comment of [...fresh, ...early]) await expect.poll(() => readAlone(comment), { timeout: 60_000 }).toBe(true);
    // The same comments again, now among all that Meta lists.
    await refresh();
    const { sources } = await refresh();
    expect(sources).toMatchObject([facebook(shop), instagram(shop)].map(id => ({ id, problem: null, refreshed_at: expect.any(String) })));

    expect((await listOf()).counts).toEqual({ all: 2, needs_reply: 2, answered: 0, hidden: 0, drafts: 0, handed: 0 });
    const threads = await threadsOf();
    for (const publication of publications) {
      const [thread, ...more] = threads.filter(one => one.source === publication.source);
      expect(more).toEqual([]);
      expect(thread).toMatchObject({ author: { name: 'Anna Example' }, status: 'needs_reply', post: { publication: { id: publication.id, caption: publication.caption, permalink: publication.link } } });
      expect(textsOf(thread)).toEqual([`Written after it under ${publication.id}`]);
    }
    expect(JSON.stringify(threads)).not.toContain('Written before the start');
    expect(await doneAtMeta()).toEqual([]);
  });

  test('Forged or misdirected event', async () => {
    const shop = await started('Forged');
    const post = facebookPost({ on: shop, caption: 'A brass lamp' });
    const photo = instagramPost({ on: shop, caption: 'A brass lamp at home' });
    // A Page nobody connected here.
    const stranger = await meta.page('Somewhere else');
    const theirPost = facebookPost({ on: stranger, caption: 'Nobody here knows this post' });
    await meta.publish(post, photo, theirPost);
    const asked = await meta.comment(post, { by: person('Anna Example'), text: 'Is it brass?' });
    const liked = await meta.comment(photo, { by: person('anna.example'), text: 'I want one' });
    const theirs = await meta.comment(theirPost, { by: person('Boris Example'), text: 'Said to somebody else' });
    await takenIn(threads => threads.length === 2);
    await meta.forget();

    for (const signed of ['wrong', 'empty', 'not']) {
      expect(await meta.notify(asked, { verb: 'remove', signed }), signed).toBe(400);
      expect(await meta.notify(liked, { signed }), signed).toBe(401);
    }
    // Signed well, about a source nobody set up, and about a comment that is not this source's.
    expect(await meta.notify(theirs)).toBe(200);
    expect(await meta.notify(theirs, { source: shop.page })).toBe(200);
    await expect.poll(() => readAlone(theirs), { timeout: 60_000 }).toBe(true);

    // What is true comes in after all of these.
    await meta.change(asked, { text: 'Is it solid brass?' });
    expect(await meta.notify(asked, { verb: 'edited' })).toBe(200);
    const threads = await followed(now => byText(now).has('Is it solid brass?'));
    expect(threads.map(thread => thread.comments.map(({ text, state }) => [text, state])).sort()).toEqual([[['I want one', 'visible']], [['Is it solid brass?', 'visible']]]);
    expect(await readAlone(liked)).toBe(false);
    expect(await doneAtMeta()).toEqual([]);
  });
});

// --- Each buyer and publication share one thread ------------------------------

test.describe('Each buyer and publication share one thread', () => {
  test('Two posts and two people', async ({ page }, info) => {
    const shop = await started('Two people');
    const chair = facebookPost({ on: shop, caption: 'A walnut chair' });
    const table = facebookPost({ on: shop, caption: 'A walnut table' });
    await meta.publish(chair, table);
    const [anna, namesake] = [person('Anna Example'), person('Anna Example')];
    const asked = ['How much is it?', 'How high is the seat?', 'Do you deliver to Lviv?'];
    for (const text of asked) await meta.comment(chair, { by: anna, text });
    await meta.comment(table, { by: anna, text: 'Is the table as dark?' });
    await meta.comment(chair, { by: namesake, text: 'Does it come in oak?' });

    const threads = await takenIn(now => now.flatMap(textsOf).length === 5);
    expect(threads.map(textsOf).sort()).toEqual([['Does it come in oak?'], asked, ['Is the table as dark?']]);
    expect(threads.map(thread => thread.author.name)).toEqual(['Anna Example', 'Anna Example', 'Anna Example']);
    const comments = [...byText(threads).values()];
    expect(new Set(comments.map(comment => comment.id)).size).toBe(5);
    for (const comment of comments) {
      expect(comment).toMatchObject({ kind: 'question', own: false, state: 'visible', answered_at: null, parent_id: null, reply_place: { under_id: comment.id, prefix: null }, permalink: expect.stringContaining('https://www.facebook.com/') });
    }

    // Meta does not name everybody. Two such comments may be two people's.
    for (const text of ['Said without a name', 'And another one']) await meta.comment(chair, { text });
    const all = byText(await takenIn(now => now.flatMap(textsOf).length === 7));
    const [first, second] = [all.get('Said without a name'), all.get('And another one')];
    expect(first.thread.id).not.toBe(second.thread.id);
    expect(first.thread.author.name).toBeNull();
    // They can be answered as any other.
    expect((await agent.post(`${ITEMS}/${second.id}/replies`, { operation_id: 'nobody-1', text: 'Thank you' })).status).toBe(201);

    await openThreads(page);
    await expect(page.getByTestId('comment-thread')).toHaveCount(5);
    await expect(threadCard(page, first.thread)).toContainText('Name not shown');
    await openThread(page, all.get(asked[0]).thread);
    await expect(page.getByTestId('comment-item')).toHaveCount(3);
    await expect(page.getByTestId('comment-item')).toContainText(asked);
    await expect(page.getByTestId('comment-post')).toContainText('A walnut chair');
    await page.screenshot({ path: info.outputPath('comments-threads.png') });

    // What Meta does not give is said above the list, which keeps what it has.
    await meta.answers(shop.page, 'published_posts', 'outage');
    const problem = page.locator(`[data-testid="comment-source-problem"][data-source="${facebook(shop)}"]`);
    await expect(async () => {
      await page.getByTestId('comment-refresh').click();
      await expect(problem).toHaveAttribute('data-problem', 'unavailable', { timeout: 5_000 });
    }).toPass({ timeout: 60_000 });
    await expect(page.getByTestId('comment-thread')).toHaveCount(5);
    await expect(page.getByTestId('comment-item')).toHaveCount(3);
  });

  test('Deletion before a retry', async () => {
    const shop = await started('Deleted');
    const post = facebookPost({ on: shop, caption: 'A lamp for the hall' });
    await meta.publish(post);
    const anna = person('Anna Example');
    const gone = await meta.comment(post, { by: anna, text: 'My address is a secret' });
    const stays = await meta.comment(post, { by: anna, text: 'How bright is it?' });
    const target = await taken('My address is a secret');
    const { id } = target.thread;
    const early = new Date(Date.now() - 1_000).toISOString();
    const states = async () => (await detailOf({ id })).comments.map(({ text, state }) => [text, state]);

    // Meta tells of the deletion while its own list still shows the comment, then again of its writing.
    expect(await meta.notify(gone, { verb: 'remove' })).toBe(200);
    await eventually(states, ([[, state]]) => state === 'deleted', { timeout: 60_000 });
    expect(await meta.notify(gone, { sent_at: early })).toBe(200);
    // One that was deleted before the helpdesk had read it.
    const unread = await meta.comment(post, { by: person('Boris Example'), text: 'Deleted at once' });
    expect(await meta.notify(unread, { verb: 'remove' })).toBe(200);
    // Whatever Meta lists, up to a comment written after all of this.
    await meta.change(stays, { text: 'How bright is it, please?' });
    await meta.comment(post, { by: anna, text: 'And how heavy?' });
    await taken('And how heavy?');
    await refresh();
    expect(await states()).toEqual([[null, 'deleted'], ['How bright is it, please?', 'visible'], ['And how heavy?', 'visible']]);
    const threads = await takenIn(now => !byText(now).has('Deleted at once'));
    expect(threads.map(thread => thread.id)).toEqual([id]);
    expect(JSON.stringify(threads)).not.toContain('secret');

    const refused = await agent.post(`${ITEMS}/${target.id}/replies`, { operation_id: 'late-1', text: 'Of course' });
    expect([refused.status, refused.body.error]).toEqual([409, 'comment_deleted']);
    expect(await doneAtMeta()).toEqual([]);
  });
});

// --- Only eligible shopper comments wait for an answer --------------------------

test.describe('Only eligible shopper comments wait for an answer', () => {
  test('Mixed discussion', async () => {
    const shop = await started('Discussion');
    const photo = instagramPost({ on: shop, caption: 'A blue mug' });
    const post = facebookPost({ on: shop, caption: 'The same mug' });
    await meta.publish(photo, post);

    // On Instagram every answer stands under the first comment and names whom it is for.
    const [anna, boris] = [person('anna.example'), person('boris.example')];
    const first = await meta.comment(photo, { by: anna, text: 'Is it in stock?' });
    const question = await taken('Is it in stock?');
    expect(question).toMatchObject({ kind: 'question', answered_at: null });
    // The same press of the button arrives twice.
    for (let arrival = 0; arrival < 2; arrival += 1) {
      const sent = await agent.post(`${ITEMS}/${question.id}/replies`, { operation_id: 'mixed-1', text: 'Yes, it is' });
      expect(sent.status, JSON.stringify(sent.body)).toBe(201);
    }
    // The rest is said on Instagram itself, by the store too.
    await meta.comment(photo, { by: 'store', under: first, text: '@anna.example and in green' });
    await meta.comment(photo, { by: boris, under: first, text: '@anna.example I have one, it is lovely' });
    await meta.comment(photo, { by: anna, under: first, text: `@${shop.username} how much is the green one?` });
    await meta.comment(photo, { by: anna, under: first, text: '@boris.example does it scratch?' });

    // On Facebook an answer stands under the comment it is for.
    const [vera, taras] = [person('Vera Example'), person('Taras Example')];
    const asked = await meta.comment(post, { by: vera, text: 'Can it go in the dishwasher?' });
    await meta.comment(post, { by: 'store', under: asked, text: 'It can' });
    await meta.comment(post, { by: taras, under: asked, text: 'Mine lost its colour' });
    await meta.comment(post, { by: vera, under: asked, text: 'At what temperature?' });

    const threads = await takenIn(now => byText(now).has('At what temperature?') && byText(now).has('@boris.example does it scratch?'));
    const said = (text, about) => threads.find(thread => textsOf(thread).includes(text))?.comments.map(comment => about.map(name => comment[name]));
    expect(said('Is it in stock?', ['text', 'kind'])).toEqual([
      ['Is it in stock?', 'question'],
      ['Yes, it is', 'store'],
      ['@anna.example and in green', 'store'],
      [`@${shop.username} how much is the green one?`, 'question'],
      ['@boris.example does it scratch?', 'aside'],
    ]);
    expect(said('@anna.example I have one, it is lovely', ['text', 'kind'])).toEqual([['@anna.example I have one, it is lovely', 'aside']]);
    expect(said('It can', ['text', 'kind'])).toEqual([['Can it go in the dishwasher?', 'question'], ['It can', 'store'], ['At what temperature?', 'question']]);
    expect(said('Mine lost its colour', ['text', 'kind'])).toEqual([['Mine lost its colour', 'aside']]);

    // Only what was said to the store since its last answer waits for one.
    const waiting = threads.flatMap(thread => thread.comments).filter(comment => comment.kind === 'question' && !comment.answered_at).map(comment => comment.text);
    expect(waiting.sort()).toEqual([`@${shop.username} how much is the green one?`, 'At what temperature?'].sort());
    expect((await listOf()).counts).toEqual({ all: 4, needs_reply: 2, answered: 0, hidden: 0, drafts: 0, handed: 0 });

    // The helpdesk's own reply is one comment, whoever tells of it, and it is known who sent it.
    const own = byText(threads);
    const [reply] = (await meta.comments(photo)).filter(comment => comment.text === 'Yes, it is');
    expect(await meta.notify(reply.id)).toBe(200);
    await expect.poll(() => readAlone(reply.id), { timeout: 60_000 }).toBe(true);
    await refresh();
    const after = await detailOf(own.get('Yes, it is').thread);
    expect(after.comments.filter(comment => comment.own).map(({ text, sent_by }) => [text, sent_by?.id ?? null])).toEqual([['Yes, it is', agent.userId], ['@anna.example and in green', null]]);
    expect(await doneAtMeta()).toEqual([`POST /${first}/replies`]);
  });
});
