// Scenarios of behavior contract `meta-post-bindings`: the gallery of
// published posts and Reels, and the one product or link chosen for each. Each
// describe is a requirement, each test one of its scenarios;
// scripts/check-e2e-coverage.mjs relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: it lists what a test publishes,
// in Meta's own shape, and tells every call it received. The tests work in the
// account "E2E Meta" of e2e/setup.rb, where the administrator sees both Pages,
// the agent works in the inbox of the first (a Page with an Instagram account)
// and a third member has no inbox at all. The products are the development
// store's, connected to that account for this file.
//
// The helpdesk keeps what it read from Meta for a minute, so a test that has
// just published something presses Refresh. Nothing in this file may send
// anything: that is checked after every test.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, proxy, bench, runTag, users } from '../lib/helpdesk.mjs';
import { accountNamed, helpdeskUrl } from '../lib/website.mjs';
import { openStore } from '../lib/store.mjs';
import { meta, facebookPost, reel, instagramPost, facebook, instagram, LAMPS, OUTLET } from '../lib/meta.mjs';

const run = runTag('mpb');
// Marks the captions and links of this file, also when it runs twice on one stack.
const once = Date.now().toString(36);
const caption = words => `${words} ${once}`;
const link = path => `https://shop.example.com/${path}-${once}`;
// Older than everything the tests publish, and more than the gallery shows at once.
const OLDER_POSTS = 30;
const older = Array.from({ length: OLDER_POSTS }, (_, index) =>
  facebookPost({ caption: caption(`Archive ${index + 1}`), date: new Date(Date.now() - (index + 2) * 86_400_000) }));

let account;
let everywhere; // the administrator's API with whole addresses, for another account
let admin;
let agent;
let stranger; // a member of the account without an inbox
let store;
let products;

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async ({ playwright }) => {
  test.setTimeout(600_000);
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  everywhere = await apiAs(request, users.admin);
  account = await accountNamed(everywhere, 'E2E Meta');
  admin = within(everywhere);
  agent = within(await apiAs(request, users.agent));
  stranger = within(await apiAs(request, users.secondAdmin));

  // Meta gives the first Page's posts in uneven answers: ten, none, five, then as asked.
  await meta.start({ sizes: [10, 0, 5] });
  await meta.publish(...older);

  await proxy.reset();
  await admin.delete('/inclamo/shopify/connection');
  await connectStore();
  store = await openStore(run);
  products = await store.storefrontProducts();
});

test.afterEach(async () => {
  const { requests, methods } = await meta.requests();
  expect(Object.keys(methods), 'the helpdesk only ever read from Meta').toEqual(['GET']);
  expect(requests.filter(request => ['unknown', 'token_in_url'].includes(request.outcome))).toEqual([]);
  expect((await admin.get('/conversations/meta?status=all')).body.meta.all_count, 'no conversation appeared').toBe(0);
  expect((await admin.get('/contacts')).body.meta.count, 'no contact appeared').toBe(0);
});

test.afterAll(async () => {
  for (const binding of ['product', 'link']) {
    for (const entry of (await admin.get(`/inclamo/meta/publications?fresh=1&binding=${binding}`)).body.publications) {
      await admin.delete(bindingPath(entry.ref, entry.binding.revision));
    }
  }
  await admin.delete('/inclamo/shopify/connection');
  const removed = await store.clean();
  expect(removed.kept).toEqual([]);
});

// --- helpers of this file ---------------------------------------------------

// The API of a signed-in user inside this file's account. The shared one
// (apiAs) belongs to the account of the other files, so paths go in whole.
function within(api) {
  const whole = path => `${helpdeskUrl()}/api/v1/accounts/${account}${path}`;
  return {
    userId: api.userId,
    get: path => api.get(whole(path)),
    post: (path, data) => api.post(whole(path), data),
    put: (path, data) => api.put(whole(path), data),
    patch: (path, data) => api.patch(whole(path), data),
    delete: path => api.delete(whole(path)),
  };
}

async function connectStore() {
  const connected = await admin.post('/inclamo/shopify/connection', bench());
  expect(connected.status, JSON.stringify(connected.body)).toBe(201);
}

const PUBLICATIONS = '/inclamo/meta/publications';
const MORE = `${PUBLICATIONS}/more`;
const BINDING = '/inclamo/meta/binding';
const bindingPath = (ref, revision) => `${BINDING}?publication=${encodeURIComponent(ref)}${revision === undefined ? '' : `&revision=${revision}`}`;
const keyOf = entry => `${entry.source}/${entry.id}`;

// A publication as the helpdesk lists it to a member, read from Meta anew.
async function listed(api, publication) {
  const { status, body } = await api.get(`${PUBLICATIONS}?fresh=1&query=${encodeURIComponent(publication.caption)}`);
  expect(status, JSON.stringify(body)).toBe(200);
  const entry = body.publications.find(one => keyOf(one) === publication.key);
  expect(entry, `${publication.caption} is listed`).toBeTruthy();
  return entry;
}

// The choice as it is held now.
const bindingOf = async (api, publication) => (await api.get(bindingPath((await listed(api, publication)).ref))).body.binding;

// A choice made through the API, from the state the helpdesk holds.
async function choose(api, publication, choice) {
  const { ref, binding } = await listed(api, publication);
  const saved = await api.put(BINDING, { publication: ref, revision: binding.revision, ...choice });
  expect(saved.status, JSON.stringify(saved.body)).toBe(200);
  return saved.body.binding;
}

const cards = page => page.getByTestId('publication-card');
const card = (page, publication) => page.locator(`[data-testid="publication-card"][data-publication="${publication.key}"]`);
const editor = page => page.getByTestId('publication-editor');
const problem = (page, source) => page.locator(`[data-testid="publications-source-problem"][data-source="${source}"]`);

// Waits until the gallery shows its answer to what `act` asks for. Refresh does
// nothing while a list is still being read, so the next step must not come sooner.
async function answered(page, asked, act, path = PUBLICATIONS) {
  const answer = page.waitForResponse(response => {
    const url = new URL(response.url());
    return url.pathname.endsWith(path) && asked(url.searchParams);
  }, { timeout: 60_000 });
  await act();
  expect((await answer).status()).toBe(200);
  await expect(cards(page).or(page.getByTestId('publications-empty')).first()).toBeVisible();
  await expect(page.locator('[aria-busy="true"], [data-testid="publications-more"][aria-disabled="true"]')).toHaveCount(0);
}
const refresh = page => answered(page, query => query.get('fresh') === '1', () => page.getByTestId('publications-refresh').click());
const filter = (page, name) => answered(page, query => query.get('binding') === name, () => page.getByTestId(`publications-filter-${name}`).click());

async function openGallery(page, user) {
  await signIn(page, user);
  await answered(page, () => true, () => page.goto(`/app/accounts/${account}/posts`));
  await refresh(page);
}

// A second person at a screen of their own.
async function anotherPerson(browser, user, open = openGallery) {
  const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
  const page = await context.newPage();
  await open(page, user);
  return { page, close: () => context.close() };
}

async function openEditor(page, publication) {
  await card(page, publication).getByTestId('publication-bind').click();
  await expect(editor(page)).toBeVisible();
}

async function save(page) {
  await page.getByTestId('publication-save').click();
}

async function writeLink(page, url) {
  await editor(page).getByTestId('publication-kind-link').click();
  await editor(page).getByTestId('publication-url').fill(url);
}

// The store's search shows a product it has just made only after a moment:
// the search is made again until it finds the product.
async function pickProduct(page, product) {
  const query = editor(page).getByTestId('inclamo-product-query');
  const choice = editor(page).locator(`[data-testid="inclamo-product-choice"][data-product-id="${product.id}"]`);
  await expect(async () => {
    const found = page.waitForResponse(response => {
      const url = new URL(response.url());
      return url.pathname.endsWith('/inclamo/meta/products') && url.searchParams.get('query') === product.sku;
    }, { timeout: 30_000 });
    await query.fill('');
    await query.fill(product.sku);
    await found;
    await expect(choice).toBeVisible({ timeout: 2_000 });
  }).toPass({ timeout: 120_000, intervals: [3_000] });
  await choice.click();
}

// Nothing is wider than the window, neither the page nor what scrolls inside it.
async function expectNoSidewaysScroll(page, inner) {
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  expect(await inner.evaluate(element => element.scrollWidth - element.clientWidth)).toBeLessThanOrEqual(0);
  const box = await inner.boundingBox();
  expect(box.x).toBeGreaterThanOrEqual(0);
  expect(box.x + box.width).toBeLessThanOrEqual(page.viewportSize().width);
}

// --- Published posts have a source-scoped gallery ---------------------------

test.describe('Published posts have a source-scoped gallery', () => {
  test('Two posts with identical captions', async ({ page }, info) => {
    const words = caption('The brass lamp is back');
    const bound = facebookPost({ caption: words, image: 'brass-lamp' });
    await meta.publish(bound);
    await choose(agent, bound, { url: link('brass-lamp') });

    const answers = [];
    page.on('response', response => response.url().includes('/inclamo/meta/') && answers.push(response.text().catch(() => '')));
    await openGallery(page, users.agent);
    await expect(card(page, bound)).toHaveAttribute('data-binding', 'link');

    // The same words and picture again; the same words in a Reel that is only
    // scheduled and in an ad; and one Reel Meta lists twice, by its post too.
    const twin = facebookPost({ caption: words, image: 'brass-lamp' });
    const scheduled = reel({ caption: words, published: false });
    const advert = instagramPost({ caption: words, product: 'AD' });
    const listedTwice = reel({ caption: caption('How the brass lamp is made'), alsoPost: true });
    const expired = instagramPost({ caption: caption('A picture that is gone'), image: 'gone-picture' });
    await meta.publish(twin, scheduled, advert, listedTwice, expired);
    await refresh(page);

    await expect(card(page, twin)).toHaveAttribute('data-binding', 'unbound');
    await expect(card(page, bound)).toHaveAttribute('data-binding', 'link');
    await expect(card(page, bound)).toContainText(link('brass-lamp').replace('https://', ''));
    expect(await bindingOf(agent, twin)).toMatchObject({ revision: 0, product: null, url: null });
    await expect(card(page, listedTwice)).toHaveCount(1);

    // A card shows its picture and leads to the original; an expired picture leaves a placeholder.
    await expect.poll(() => card(page, twin).getByTestId('publication-preview').evaluate(image => image.naturalWidth)).toBeGreaterThan(0);
    await expect(card(page, expired).getByTestId('publication-placeholder')).toBeVisible();
    for (const one of [twin, listedTwice, expired]) await expect(card(page, one).getByTestId('publication-original')).toHaveAttribute('href', one.link);
    await page.screenshot({ path: info.outputPath('posts-gallery.png') });

    // Of the four with these words the search finds the two that are published posts.
    await answered(page, query => query.get('query') === words, () => page.getByTestId('publications-search').fill(words));
    await expect(cards(page)).toHaveCount(2);
    await filter(page, 'unbound');
    await expect(cards(page)).toHaveCount(1);
    await expect(card(page, twin)).toBeVisible();
    await filter(page, 'link');
    await expect(cards(page)).toHaveCount(1);
    await expect(card(page, bound)).toBeVisible();
    await filter(page, 'product');
    await expect(page.getByTestId('publications-empty')).toBeVisible();
    await expect(cards(page)).toHaveCount(0);

    // Every publication can be reached, each once, through Meta's short and empty answers.
    await answered(page, query => !query.get('query'), () => page.getByTestId('publications-search').fill(''));
    await filter(page, 'all');
    await expect(card(page, older[0])).toBeVisible();
    await expect(card(page, older.at(-1))).toHaveCount(0);
    const more = page.getByTestId('publications-more');
    for (let asked = 0; asked < 10 && (await more.isVisible()); asked += 1) await answered(page, () => true, () => more.click(), MORE);
    await expect(more).toHaveCount(0);
    await expect(card(page, older.at(-1))).toBeVisible();
    const keys = await cards(page).evaluateAll(elements => elements.map(element => element.dataset.publication));
    expect(new Set(keys).size).toBe(keys.length);
    expect(keys).toEqual(expect.arrayContaining([bound, twin, listedTwice, expired, ...older].map(one => one.key)));
    expect(keys).not.toContain(scheduled.key);
    expect(keys).not.toContain(advert.key);
    // Of many Pages the place in the list is longer than an address may be: it is read all the same.
    expect(await agent.post(MORE, { cursor: 'a'.repeat(20_000) })).toMatchObject({ status: 422, body: { error: 'invalid_cursor' } });

    // Meta's own link to the next page holds the Page's token: it stays with the helpdesk.
    expect((await Promise.all(answers)).join('\n')).not.toContain('e2e-page-token');
  });

  test('Partial access', async ({ page, browser }) => {
    const post = facebookPost({ caption: caption('A lamp for the hall') });
    const photo = instagramPost({ caption: caption('The hall by night') });
    const other = facebookPost({ caption: caption('Outlet: last chairs'), on: OUTLET });
    await meta.publish(post, photo, other);

    await openGallery(page, users.agent);
    await expect(card(page, post)).toBeVisible();
    await expect(card(page, photo)).toBeVisible();

    try {
      for (const [answer, status] of [['token', 'reconnect'], ['permission', 'permission'], ['rate_limit', 'rate_limited'], ['outage', 'unavailable']]) {
        await meta.answers(LAMPS.page, 'published_posts', answer);
        await meta.answers(LAMPS.page, 'video_reels', answer);
        await refresh(page);
        await expect(problem(page, facebook(LAMPS))).toHaveAttribute('data-status', status);
        await expect(problem(page, facebook(LAMPS))).toHaveText(/\S/);
        await expect(problem(page, instagram(LAMPS))).toHaveCount(0);
        await expect(card(page, photo)).toBeVisible();
      }
      // The working source is still worked with.
      await openEditor(page, photo);
      await writeLink(page, link('hall-lamp'));
      await save(page);
      await expect(editor(page)).toBeHidden();
      await expect(card(page, photo)).toHaveAttribute('data-binding', 'link');

      // Posts without the Reels: the Page is read, and what is missing is said.
      await meta.answers(LAMPS.page, 'published_posts', null);
      const partly = (await agent.get(`${PUBLICATIONS}?fresh=1`)).body;
      expect(partly.sources.find(source => source.id === facebook(LAMPS))).toMatchObject({ status: 'ok', missing: ['reels'] });
      expect(partly.publications.map(keyOf)).toContain(post.key);
    } finally {
      for (const list of ['published_posts', 'video_reels']) await meta.answers(LAMPS.page, list, null);
    }
    await refresh(page);
    await expect(problem(page, facebook(LAMPS))).toHaveCount(0);
    await expect(card(page, post)).toBeVisible();

    // The agent learns nothing of the Page whose inbox they do not work in.
    const seen = (await agent.get(PUBLICATIONS)).body;
    expect(seen.sources.map(source => source.id).sort()).toEqual([facebook(LAMPS), instagram(LAMPS)].sort());
    expect(JSON.stringify(seen)).not.toContain(OUTLET.page);
    await expect(card(page, other)).toHaveCount(0);
    const administrator = await anotherPerson(browser, users.admin);
    await expect(card(administrator.page, other)).toBeVisible();
    await expect(card(administrator.page, post)).toBeVisible();
    await administrator.page.getByTestId('publications-source').selectOption(facebook(OUTLET));
    await expect(card(administrator.page, post)).toHaveCount(0);
    await expect(card(administrator.page, other)).toBeVisible();
    await administrator.close();

    // A member without an inbox: no entry, an empty page, and nothing to ask for by address.
    const denied = await anotherPerson(browser, users.secondAdmin, async (screen, user) => {
      await signIn(screen, user);
      const inboxes = screen.waitForResponse(response => new URL(response.url()).pathname.endsWith(`/accounts/${account}/inboxes`), { timeout: 60_000 });
      await screen.goto(`/app/accounts/${account}/posts`);
      expect((await (await inboxes).json()).payload).toEqual([]);
    });
    await expect(denied.page.getByTestId('publications-empty')).toBeVisible({ timeout: 45_000 });
    await expect(cards(denied.page)).toHaveCount(0);
    await expect(denied.page.getByTestId('inclamo-nav-publications')).toHaveCount(0);
    await denied.close();
    expect((await stranger.get(PUBLICATIONS)).body).toMatchObject({ publications: [], sources: [] });
    const { ref } = await listed(agent, photo);
    for (const path of [`${PUBLICATIONS}?source=${facebook(LAMPS)}`, bindingPath(ref)]) expect((await stranger.get(path)).status, path).toBe(404);

    // Access is asked for on every call: an agent taken out of the inbox loses it at once.
    const inbox = (await admin.get('/inboxes')).body.payload.find(entry => entry.page_id === LAMPS.page);
    try {
      expect((await admin.patch('/inbox_members', { inbox_id: inbox.id, user_ids: [] })).status).toBe(200);
      expect((await agent.get(bindingPath(ref))).status).toBe(404);
      expect((await agent.get(PUBLICATIONS)).body).toMatchObject({ publications: [], sources: [] });
    } finally {
      await admin.patch('/inbox_members', { inbox_id: inbox.id, user_ids: [agent.userId] });
    }
    expect((await agent.get(bindingPath(ref))).status).toBe(200);
  });
});

// --- Staff choose one current product or link -------------------------------

test.describe('Staff choose one current product or link', () => {
  test('Choose a product before the first question', async ({ page, browser }, info) => {
    const post = facebookPost({ caption: caption('Our new mug, straight from the kiln'), image: 'mug' });
    await meta.publish(post);

    // The administrator has the gallery open all along.
    const second = await anotherPerson(browser, users.admin);
    await expect(card(second.page, post)).toHaveAttribute('data-binding', 'unbound');
    await second.page.evaluate(() => { window.openedOnce = true; });

    // The agent comes to it from the navigation.
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${account}/dashboard`);
    await answered(page, () => true, () => page.getByTestId('inclamo-nav-publications').click({ timeout: 60_000 }));
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${account}/posts$`));
    await refresh(page);
    await openEditor(page, post);
    await expect(editor(page)).toContainText(post.caption);
    await expect(editor(page)).toContainText((await listed(agent, post)).account_name);
    await pickProduct(page, products.shown);
    await expect(editor(page).getByTestId('publication-chosen')).toContainText(products.shown.title);
    await expect(editor(page)).toContainText(post.caption);
    await expectNoSidewaysScroll(page, editor(page));
    await page.screenshot({ path: info.outputPath('posts-editor.png') });
    await save(page);
    await expect(editor(page)).toBeHidden();
    await expect(card(page, post)).toHaveAttribute('data-binding', 'product');
    await expect(card(page, post)).toContainText(products.shown.title);

    // The administrator's screen takes it over by itself, neither reloaded nor refreshed.
    await expect(card(second.page, post)).toHaveAttribute('data-binding', 'product', { timeout: 45_000 });
    await expect(card(second.page, post)).toContainText(products.shown.title);
    expect(await second.page.evaluate(() => window.openedOnce)).toBe(true);
    await second.close();

    await page.reload();
    await expect(card(page, post)).toHaveAttribute('data-binding', 'product', { timeout: 60_000 });
    await expect(card(page, post)).toContainText(products.shown.title);
    expect(await bindingOf(admin, post)).toMatchObject({ revision: 1, url: null, product: { id: products.shown.id, title: products.shown.title, state: 'active' }, updated_by: { id: agent.userId } });

    // Both widths: the gallery and the editor fit, and the editor's buttons are at hand.
    await expectNoSidewaysScroll(page, page.getByTestId('publications-page'));
    await page.setViewportSize({ width: 390, height: 844 });
    await expect(card(page, post)).toBeVisible();
    await expectNoSidewaysScroll(page, page.getByTestId('publications-page'));
    await page.screenshot({ path: info.outputPath('posts-gallery-phone.png') });
    await openEditor(page, post);
    await expectNoSidewaysScroll(page, editor(page));
    await expect(page.getByTestId('publication-save')).toBeInViewport();
    await page.screenshot({ path: info.outputPath('posts-editor-phone.png') });
    await page.getByTestId('publication-cancel').click();
    await expect(editor(page)).toBeHidden();
  });

  test('Invalid choice', async ({ page }) => {
    const post = facebookPost({ caption: caption('A lamp with a link already') });
    const foreign = facebookPost({ caption: caption('Outlet: one sofa left'), on: OUTLET });
    const pending = reel({ caption: caption('A Reel Meta is still working on'), postId: null });
    await meta.publish(post, foreign, pending);
    const kept = await choose(agent, post, { url: link('first-lamp') });
    await choose(admin, foreign, { url: link('outlet-only') });

    // In the editor an address that is no web link is explained, and the dialog stays.
    await openGallery(page, users.agent);
    await openEditor(page, post);
    await writeLink(page, `ftp://files.example.com/${once}`);
    await save(page);
    await expect(page.getByTestId('publication-error')).toHaveText(/\S/);
    await expect(editor(page)).toBeVisible();
    await page.getByTestId('publication-cancel').click();
    await expect(card(page, post)).toHaveAttribute('data-binding', 'link');

    // The server judges for itself, whatever a client sends.
    const { ref } = await listed(agent, post);
    for (const [choice, error] of [
      [{ product_id: products.shown.id, url: link('both') }, 'one_choice_required'],
      [{}, 'one_choice_required'],
      [{ url: `ftp://files.example.com/${once}` }, 'invalid_url'],
      [{ url: 'javascript:alert(1)' }, 'invalid_url'],
      [{ url: 'shop.example.com/lamp' }, 'invalid_url'],
      [{ url: 'https://user:secret@shop.example.com/lamp' }, 'invalid_url'],
      [{ product_id: 'gid://shopify/Customer/1' }, 'invalid_product'],
      [{ product_id: 'gid://shopify/Product/1' }, 'product_not_found'],
    ]) {
      const refused = await agent.put(BINDING, { publication: ref, revision: kept.revision, ...choice });
      expect([refused.status, refused.body.error], JSON.stringify(choice)).toEqual([422, error]);
    }
    expect(await bindingOf(agent, post)).toMatchObject({ revision: kept.revision, url: link('first-lamp'), product: null });

    // Out of reach is answered as unknown, before anything else about the request is judged.
    const { ref: closed } = await listed(admin, foreign);
    const attempts = [
      publication => agent.get(bindingPath(publication)),
      publication => agent.put(BINDING, { publication, revision: 99, url: 'ftp://files.example.com' }),
      publication => agent.put(BINDING, { publication, revision: 1, product_id: products.shown.id }),
      publication => agent.delete(bindingPath(publication, 1)),
    ];
    for (const attempt of attempts) {
      const refused = await attempt(closed);
      expect([refused.status, refused.body.error]).toEqual([404, 'publication_not_found']);
      expect(refused).toEqual(await attempt('made-up'));
    }
    // Nor does a publication of this account exist in another, even for the same administrator.
    const elsewhere = await accountNamed(everywhere, 'E2E Setup');
    const moved = await everywhere.get(`${helpdeskUrl()}/api/v1/accounts/${elsewhere}${bindingPath(closed)}`);
    expect([moved.status, moved.body.error]).toEqual([404, 'publication_not_found']);
    expect(await bindingOf(admin, foreign)).toMatchObject({ revision: 1, url: link('outlet-only') });
    // The store is searched only by those who may see the source.
    const search = await stranger.get(`/inclamo/meta/products?source=${facebook(LAMPS)}&query=${products.shown.sku}`);
    expect([search.status, search.body.error]).toEqual([404, 'source_not_found']);

    // A Reel whose post id Meta has not given yet is shown, and nothing can be chosen for it.
    expect(await listed(agent, pending)).toMatchObject({ type: 'reel', bindable: false, ref: null });
    await expect(card(page, pending)).toBeVisible();
    await expect(card(page, pending).getByTestId('publication-bind')).toHaveCount(0);
  });

  test('Catalogue unavailable', async ({ page }) => {
    const post = instagramPost({ caption: caption('No store yet, but a lamp') });
    await meta.publish(post);
    try {
      expect((await admin.delete('/inclamo/shopify/connection')).status).toBe(204);
      expect((await agent.get(PUBLICATIONS)).body.catalogue).toMatchObject({ available: false, error: 'not_connected' });

      await openGallery(page, users.agent);
      await openEditor(page, post);
      await editor(page).getByTestId('publication-kind-product').click();
      await expect(editor(page).getByTestId('publication-catalogue-problem')).toHaveText(/\S/);
      await writeLink(page, link('no-store'));
      await save(page);
      await expect(editor(page)).toBeHidden();
      await expect(card(page, post)).toHaveAttribute('data-binding', 'link');
      expect(await bindingOf(agent, post)).toMatchObject({ revision: 1, url: link('no-store'), product: null });
    } finally {
      await connectStore();
    }
  });
});

// --- One binding applies to the entire publication ---------------------------

test.describe('One binding applies to the entire publication', () => {
  test('Replacement while another editor is open', async ({ page, browser }, info) => {
    const post = facebookPost({ caption: caption('The mug we all argue about') });
    await meta.publish(post);
    const before = await choose(agent, post, { product_id: products.shown.id });

    await openGallery(page, users.agent);
    await expect(card(page, post)).toHaveAttribute('data-binding', 'product');
    const second = await anotherPerson(browser, users.admin);
    await openEditor(second.page, post);
    await writeLink(second.page, link('autumn-sale'));

    // The agent has the editor open and another link ready when the administrator saves.
    await openEditor(page, post);
    await writeLink(page, link('winter-sale'));
    await save(second.page);
    await expect(editor(second.page)).toBeHidden();
    await expect(card(second.page, post)).toHaveAttribute('data-binding', 'link');
    await save(page);

    // Refused: the dialog stays and shows what was chosen meanwhile.
    await expect(page.getByTestId('publication-conflict')).toContainText(link('autumn-sale').replace('https://', ''));
    await expect(editor(page)).toBeVisible();
    await page.screenshot({ path: info.outputPath('posts-conflict.png') });
    expect(await bindingOf(admin, post)).toMatchObject({ revision: before.revision + 1, url: link('autumn-sale'), product: null, updated_by: { id: admin.userId } });
    await page.getByTestId('publication-cancel').click();
    for (const screen of [page, second.page]) {
      await expect(card(screen, post)).toHaveAttribute('data-binding', 'link', { timeout: 45_000 });
      await expect(card(screen, post)).toContainText(link('autumn-sale').replace('https://', ''));
    }
    await second.close();

    // The same through the API: the refusal carries the current choice and changes nothing.
    const { ref } = await listed(agent, post);
    const current = await bindingOf(agent, post);
    for (const refused of [
      await agent.put(BINDING, { publication: ref, revision: before.revision, url: link('winter-sale') }),
      await agent.delete(bindingPath(ref, before.revision)),
    ]) {
      expect([refused.status, refused.body.error]).toEqual([409, 'binding_conflict']);
      expect(refused.body.binding).toEqual(current);
    }
    expect(await bindingOf(agent, post)).toEqual(current);
  });

  test('Remove the selection', async ({ page }) => {
    const post = facebookPost({ caption: caption('A lamp we no longer sell') });
    const neighbour = facebookPost({ caption: caption('A lamp we still sell') });
    await meta.publish(post, neighbour);
    const before = await choose(agent, post, { url: link('old-lamp') });
    await choose(agent, neighbour, { url: link('current-lamp') });

    await openGallery(page, users.agent);
    await filter(page, 'link');
    await openEditor(page, post);
    await page.getByTestId('publication-remove').click();
    await expect(editor(page)).toBeHidden();

    // It leaves the list of links and is found among those without a choice.
    await expect(card(page, post)).toHaveCount(0);
    await expect(card(page, neighbour)).toHaveAttribute('data-binding', 'link');
    await filter(page, 'unbound');
    await expect(card(page, post)).toHaveAttribute('data-binding', 'unbound');
    await expect(card(page, neighbour)).toHaveCount(0);

    // The cleared choice keeps counting its changes, so an old form cannot bring the link back.
    expect(await bindingOf(agent, post)).toMatchObject({ revision: before.revision + 1, url: null, product: null });
    const { ref } = await listed(agent, post);
    expect((await agent.put(BINDING, { publication: ref, revision: before.revision, url: link('old-lamp') })).status).toBe(409);
    expect(await bindingOf(agent, neighbour)).toMatchObject({ url: link('current-lamp') });
  });
});
