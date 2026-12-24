// Scenarios of behavior contract `meta-comment-workspace`: the Comments page,
// where the team reads what a shopper wrote under a post, chooses the comment to
// answer and gives the post its product or link. Each describe is a
// requirement, each test one of its scenarios; scripts/check-e2e-coverage.mjs
// relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta. Every test connects Pages of its
// own in the account "E2E Comments" and removes them afterwards
// (e2e/lib/comments.mjs). The products are the development store's, connected to
// that account for the last two tests.
import { test, expect } from '@playwright/test';
import { signIn, proxy, bench, runTag, users } from '../lib/helpdesk.mjs';
import { helpdeskUrl } from '../lib/website.mjs';
import { openStore } from '../lib/store.mjs';
import { card, editor, pickProduct, save, writeLink } from '../lib/publications.mjs';
import { meta, facebook, person, facebookPost, ALL_PERMISSIONS } from '../lib/meta.mjs';
import {
  DRAFTS, ITEMS, THREADS, account, admin, agent, outsider, elsewhere,
  openHelpdesk, disconnectAll, connect, setUp, started, listOf, threadsOf, detailOf, taken, byText, doneAtMeta, expectNoConversation,
  threadsPage, threadCard, item, composer, words, filterBy, openThreads, openThread, send, expectNoSidewaysScroll,
} from '../lib/comments.mjs';

test.describe.configure({ timeout: 180_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(async () => {
  await expectNoConversation();
  await disconnectAll();
});

const target = page => composer(page).getAttribute('data-target').then(Number);
const question = page => page.getByTestId('comment-confirm');

// A post under which Anna asked two things and Boris one, as the helpdesk has them.
async function threeQuestions(name) {
  const shop = await started(name);
  const post = facebookPost({ on: shop, caption: `A walnut chair of ${name}` });
  await meta.publish(post);
  const [anna, boris] = [person('Anna Example'), person('Boris Example')];
  const asked = { price: 'How much is it?', size: 'How high is the seat?', other: 'Does it fold?' };
  const ids = {};
  for (const [key, text] of Object.entries(asked)) ids[key] = await meta.comment(post, { by: key === 'other' ? boris : anna, text });
  await taken(asked.other);
  const comments = byText(await threadsOf());
  return { shop, post, ids, price: comments.get(asked.price), size: comments.get(asked.size), other: comments.get(asked.other) };
}

// --- A comment workspace preserves the selected target ------------------------

test.describe('A comment workspace preserves the selected target', () => {
  test('Two questions together', async ({ page }, info) => {
    const { shop, post, ids, price, size, other } = await threeQuestions('Two questions');
    expect(price.thread.id).toBe(size.thread.id);

    // On a phone the list and the thread take turns.
    await page.setViewportSize({ width: 390, height: 844 });
    await openThreads(page);
    await filterBy(page, 'needs_reply').click();
    await page.getByTestId('comment-search').fill('walnut chair');
    await expect(page.getByTestId('comment-thread')).toHaveCount(2);
    await expectNoSidewaysScroll(page);
    await page.screenshot({ path: info.outputPath('comments-list-phone.png') });

    await openThread(page, price.thread);
    await expect(threadCard(page, price.thread)).toBeHidden();
    await expect(item(page, price)).toContainText(price.text);
    await expect(item(page, size)).toContainText(size.text);
    await expect(page.getByTestId('comment-post')).toContainText(post.caption);
    await expect(page.getByTestId('comment-post-original')).toHaveAttribute('href', post.link);
    await expect(page.getByTestId('comment-detail')).toContainText(shop.name);

    // The later question is offered first; the reply goes to the one that is chosen.
    expect(await target(page)).toBe(size.id);
    await item(page, price).getByTestId('comment-reply').click();
    await expect.poll(() => target(page)).toBe(price.id);
    await expect(item(page, price).getByTestId('comment-reply')).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('comment-audience')).toContainText(price.text);
    await expectNoSidewaysScroll(page);
    await page.screenshot({ path: info.outputPath('comments-thread-phone.png') });
    await words(page).fill('It is 120 euros');
    expect((await send(page)).status).toBe(201);
    await expect(page.getByTestId('comment-item').last()).toContainText('It is 120 euros');
    await expect(words(page)).toHaveValue('');
    expect((await meta.comments(post)).filter(comment => comment.by === shop.page)).toMatchObject([{ under: ids.price, text: 'It is 120 euros' }]);
    expect(await doneAtMeta()).toEqual([`POST /${ids.price}/comments`]);

    // Back in the same list, which the answered shopper has left.
    await page.getByTestId('comment-back').click();
    await expect(filterBy(page, 'needs_reply')).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('comment-search')).toHaveValue('walnut chair');
    await expect(threadCard(page, other.thread)).toBeVisible();
    await expect(threadCard(page, price.thread)).toHaveCount(0);
    await filterBy(page, 'answered').click();
    await expect(threadCard(page, price.thread)).toBeVisible();
    await expect(threadCard(page, other.thread)).toHaveCount(0);
  });

  test('Changing a target', async ({ page }) => {
    const { price, size, other } = await threeQuestions('Another target');
    const written = 'The seat is 45 centimetres high';
    await openThreads(page);
    await openThread(page, size.thread);
    await words(page).fill(written);

    // Another comment, another shopper and another page: each asks first, and a no loses nothing.
    for (const leave of [
      () => item(page, price).getByTestId('comment-reply').click(),
      () => threadCard(page, other.thread).click(),
      () => page.getByTestId('inclamo-nav-publications').click(),
    ]) {
      await leave();
      await expect(question(page)).toContainText(written);
      await page.getByTestId('comment-confirm-no').click();
      await expect(question(page)).toHaveCount(0);
      await expect(page.getByTestId('comment-detail')).toHaveAttribute('data-thread', String(size.thread.id));
      await expect(words(page)).toHaveValue(written);
      expect(await target(page)).toBe(size.id);
    }

    await item(page, price).getByTestId('comment-reply').click();
    await page.getByTestId('comment-confirm-yes').click();
    await expect.poll(() => target(page)).toBe(price.id);
    await expect(words(page)).toHaveValue('');
    expect(await doneAtMeta()).toEqual([]);
  });

  test('Comments of another inbox', async ({ page, browser }) => {
    const { shop, price } = await threeQuestions('Shown');
    // A Page of the same account in whose inbox the agent does not work.
    const closed = await connect('Closed', ALL_PERMISSIONS);
    await setUp(facebook(closed), DRAFTS);
    const post = facebookPost({ on: closed, caption: 'For the administrator alone' });
    await meta.publish(post);
    await meta.comment(post, { by: person('Vera Example'), text: 'Is anybody here?' });
    const theirs = await taken('Is anybody here?', admin);
    await meta.forget();

    // The administrator reads both; the agent neither sees nor can ask for what is not theirs.
    expect((await listOf(admin)).counts.all).toBe(3);
    const seen = await listOf(agent);
    expect(seen.counts.all).toBe(2);
    expect(JSON.stringify(seen)).not.toContain(closed.page);
    expect(await listOf(outsider)).toMatchObject({ threads: [], sources: [], counts: { all: 0 } });
    const attempts = [
      (api, { thread }) => api.get(`${THREADS}/${thread.id}`),
      (api, { id }) => api.post(`${ITEMS}/${id}/replies`, { operation_id: 'foreign-1', text: 'Hello' }),
      (api, { id }) => api.post(`${ITEMS}/${id}/hide`),
      (api, { id }) => api.delete(`${ITEMS}/${id}`),
    ];
    for (const api of [agent, outsider, elsewhere]) {
      for (const attempt of attempts) {
        const refused = await attempt(api, theirs);
        expect([refused.status, refused.body.error]).toEqual([404, 'not_found']);
        expect(refused).toEqual(await attempt(api, { id: 999_999_999, thread: { id: 999_999_999 } }));
      }
    }
    expect((await agent.get(`${THREADS}?source=${facebook(closed)}`)).status).toBe(404);

    // The agent comes to the page from the navigation; a member without an inbox has no line for it.
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${account}/dashboard`);
    await page.getByTestId('inclamo-nav-comments').click({ timeout: 60_000 });
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${account}/comments$`));
    await expect(threadsPage(page)).toBeVisible();
    await expect(page.getByTestId('comment-thread')).toHaveCount(2);
    await openThread(page, price.thread);
    const written = 'It is 120 euros';
    await words(page).fill(written);
    const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
    const other = await context.newPage();
    await openThreads(other, users.secondAdmin);
    await expect(other.getByTestId('comments-not-set-up')).toBeVisible();
    await expect(other.getByTestId('inclamo-nav-comments')).toHaveCount(0);
    await context.close();

    // Whoever is taken out of the inbox loses its comments at once, an open thread too.
    expect((await admin.patch('/inbox_members', { inbox_id: shop.inbox, user_ids: [] })).status).toBe(200);
    const late = await agent.post(`${ITEMS}/${price.id}/replies`, { operation_id: 'late-1', text: 'Hello' });
    expect([late.status, late.body.error]).toEqual([404, 'not_found']);
    await expect(page.getByTestId('comment-gone')).toBeVisible({ timeout: 45_000 });
    await expect(page.getByTestId('comment-thread')).toHaveCount(0, { timeout: 45_000 });
    // The thread stays beside the empty list, with the words nobody has discarded.
    await expect(page.getByTestId('comment-gone')).toBeVisible();
    await expect(words(page)).toHaveValue(written);
    await expect(page.getByTestId('comments-not-set-up')).toHaveCount(0);
    expect(await doneAtMeta()).toEqual([]);
  });
});

// --- An unbound post prompts staff once per publication -------------------------

test.describe('An unbound post prompts staff once per publication', () => {
  let store;
  let products;

  test.beforeAll(async () => {
    test.setTimeout(600_000);
    await proxy.reset();
    await admin.delete('/inclamo/shopify/connection');
    const connected = await admin.post('/inclamo/shopify/connection', bench());
    expect(connected.status, JSON.stringify(connected.body)).toBe(201);
    store = await openStore(runTag('mcw'));
    products = await store.storefrontProducts();
  });

  test.afterAll(async () => {
    await admin.delete('/inclamo/shopify/connection');
    const removed = await store.clean();
    expect(removed.kept).toEqual([]);
  });

  const chosen = page => page.getByTestId('comment-bind');
  const openGallery = page => page.goto(`/app/accounts/${account}/posts`);
  const bindingOf = async comment => (await detailOf(comment.thread)).post.publication.binding;

  test('First question arrives early', async ({ page }, info) => {
    const { post, price, other } = await threeQuestions('Early question');
    await openThreads(page);
    await openThread(page, price.thread);
    await expect(chosen(page)).toHaveAttribute('data-binding', 'unbound');
    await chosen(page).click();
    await expect(editor(page)).toContainText(post.caption);
    await pickProduct(page, products.shown);
    await save(page);
    await expect(editor(page)).toBeHidden();

    // Chosen for the post: it stands beside every shopper's comments, and in the gallery.
    for (const comment of [price, other]) {
      await openThread(page, comment.thread);
      await expect(chosen(page)).toHaveAttribute('data-binding', 'product');
      await expect(chosen(page)).toContainText(products.shown.title);
    }
    await page.screenshot({ path: info.outputPath('comments-product.png') });
    await openGallery(page);
    await expect(card(page, post)).toHaveAttribute('data-binding', 'product', { timeout: 60_000 });
    await expect(card(page, post)).toContainText(products.shown.title);

    // Nobody was answered by that, and the questions still wait.
    for (const comment of [price, other]) {
      expect(await detailOf(comment.thread)).toMatchObject({ status: 'needs_reply', post: { publication: { binding: { product: { id: products.shown.id }, url: null } } } });
    }
    expect(await doneAtMeta()).toEqual([]);
  });

  test('A link replaces a product', async ({ page }) => {
    const { post, price } = await threeQuestions('Replaced');
    const url = 'https://shop.example.com/walnut-chairs';
    const { ref } = price.thread.post;
    const { revision } = await bindingOf(price);
    const saved = await agent.put('/inclamo/meta/binding', { publication: ref, revision, product_id: products.shown.id });
    expect(saved.status, JSON.stringify(saved.body)).toBe(200);
    await openThreads(page);
    await openThread(page, price.thread);
    await expect(chosen(page)).toContainText(products.shown.title);

    await openGallery(page);
    await card(page, post).getByTestId('publication-bind').click({ timeout: 60_000 });
    await expect(editor(page)).toBeVisible();
    await writeLink(page, url);
    await save(page);
    await expect(editor(page)).toBeHidden();
    await expect(card(page, post)).toHaveAttribute('data-binding', 'link');

    await openThreads(page);
    await openThread(page, price.thread);
    await expect(chosen(page)).toHaveAttribute('data-binding', 'link');
    await expect(chosen(page)).toContainText('shop.example.com/walnut-chairs');
    await expect(page.getByTestId('comment-post')).not.toContainText(products.shown.title);
    expect(await bindingOf(price)).toMatchObject({ url, product: null });
    expect(await doneAtMeta()).toEqual([]);
  });
});
