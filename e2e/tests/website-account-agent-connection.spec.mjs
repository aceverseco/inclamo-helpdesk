// Scenarios of behavior contract `website-account-agent-connection`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The accounts are made by the operator's command (e2e/operator/server.mjs) and two
// on the sign-up page; the websites and the people are invented and of this run. A
// stranger is a request with no session. The store app is the stand-in of
// e2e/stand-in-app, which is told of the articles, hands over the pages of a site
// and connects the stand-in agent (e2e/stand-in-agent).
//
// Seven accounts, made where they are first needed; each may have its site moved
// three times in a day:
//   hazel   writes and deletes articles, its site cannot be read, its agent goes
//           from chat to chat, and its page is looked at while the app is down
//           and while the agent is paused;
//   rowan   has its help center looked at, opened and closed, and is suspended at
//           the end;
//   sage    signs up with a site of nine pages, and has it moved three times;
//   linden  empties its help center, names another site, and connects a store at
//           the end;
//   bakery  signs up with a page on a social network and no site;
//   willow  has no website until later;
//   aspen   has no website, and its chat says who answers in it.
import { test, expect } from '@playwright/test';
import { storeApp, websiteAccounts } from '../lib/app.mjs';
import { standIn, shopperOn, conversationWith } from '../lib/agent.mjs';
import { bench, eventually, proxy, signIn } from '../lib/helpdesk.mjs';
import { newWebsiteAccount, setAccountStatusInConsole } from '../lib/operator.mjs';
import { openSignUp, signUpByEmail, signUpHelpdeskUrl, visitFrom } from '../lib/signUp.mjs';
import { voiceVisitor } from '../lib/voice.mjs';
import { counts, helpdeskUrl, published, storeBrowser, toConversation, toHome, visitor, websiteInbox, widgetConfig } from '../lib/website.mjs';

// Each run of the command starts the helpdesk's code anew.
test.describe.configure({ mode: 'serial', timeout: 240_000 });

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// Unique per worker as well: a worker started again after a failure makes people of its own.
const once = Date.now().toString(36);
// What a change may take until the app is told of it.
const TOLD = { timeout: 120_000 };
// The words of the article, which no stranger may see.
const WORDS = 'We deliver on weekdays from nine to six.';
// What the agent answers of it.
const ANSWER = 'Yes, on weekdays from nine to six.';
const made = {};

// --- helpers of this file ---------------------------------------------------

// A website account with one published article, in a category, in the help center
// it was made with.
async function accountWithArticle(name) {
  const site = await newWebsiteAccount(name);
  const { payload: portals } = (await site.account.get('/portals')).body;
  expect(portals).toHaveLength(1);
  const [portal] = portals;
  expect(portal).toMatchObject({ archived: true, name: new URL(site.website).host });
  const category = await site.account.post(`/portals/${portal.slug}/categories`, { category: { name: 'Delivery', slug: 'delivery', locale: 'en' } });
  expect(category.status).toBe(200);
  const [person] = (await site.account.get('/agents')).body;
  const article = await site.account.post(`/portals/${portal.slug}/articles`, {
    article: { title: `Delivery ${name}`, content: WORDS, status: 'published', locale: 'en', category_id: category.body.payload.id, author_id: person.id },
  });
  expect(article.status).toBe(200);
  made[name] = { ...site, portal, personId: person.id, article: article.body.payload };
  return made[name];
}

// An account with its help center and its person, kept for the tests that follow.
async function keep(name, site) {
  const { payload: [portal] } = (await site.account.get('/portals')).body;
  const [person] = (await site.account.get('/agents')).body;
  made[name] = { ...site, portal, personId: person.id };
  return made[name];
}

// A person who signs up by e-mail and types `website` into the page.
async function signedUp(page, name, website) {
  const [email, password] = [`e2e-${run}-${once}-${name}@example.test`, `Own-${once}-Passw0rd!`];
  await visitFrom(page);
  const { accountId, api } = await signUpByEmail(page, email, { website, password, name: `E2E ${name}` });
  const account = api.within(accountId);
  const [inbox] = (await account.get('/inboxes')).body.payload;
  return keep(name, { email, password, accountId, website: `https://${website}`, account, inbox });
}

// The page of the AI agent, as its administrator sees it. Each opening asks the app
// how its side is doing, once a minute at most.
async function agentPage(page, site) {
  await page.goto(`/app/accounts/${site.accountId}/settings/ai-agent`);
  const block = page.getByTestId('inclamo-website-agent');
  await expect(block).toBeVisible({ timeout: 45_000 });
  return block;
}
const asPerson = (page, site) => signIn(page, { email: site.email, password: site.password });
const confirm = (page, name) => page.getByRole('dialog').getByRole('button', { name, exact: true }).click();

const articlesOf = async site => (await site.account.get(`/portals/${site.portal.slug}/articles`)).body.payload;
const write = async (site, title, content, status = 'published') => {
  const answer = await site.account.post(`/portals/${site.portal.slug}/articles`, { article: { title, content, status, locale: 'en', author_id: site.personId } });
  expect(answer.status).toBe(200);
  return answer.body.payload;
};
const change = async (site, { id }, article) => expect((await site.account.patch(`/portals/${site.portal.slug}/articles/${id}`, { article })).status).toBe(200);
const remove = async (site, { id }) => expect((await site.account.delete(`/portals/${site.portal.slug}/articles/${id}`)).status).toBe(200);

// The app has heard of the wish that waits, and answers it.
async function siteRead(site, read, asked = null) {
  await lastTold(site, ({ move_site: wish }) => Boolean(wish) && wish !== asked);
  const { move_site: wish } = (await websiteAccounts.told(site.accountId)).findLast(entry => entry.move_site);
  const answer = await websiteAccounts.sitePages(site.accountId, read);
  expect([answer.status, answer.body]).toMatchObject([200, { outcome: 'taken' }]);
  return wish;
}

// Pages of a site, in numbers; those of `changed` have another text than before.
const pages = (numbers, changed = []) =>
  numbers.map(number => ({ ref: `/page-${number}`, title: `Page ${number}`, content: `The ${changed.includes(number) ? 'new ' : ''}text of page ${number}.` }));
// The live texts of an account's articles by their titles.
const textsOf = async site => Object.fromEntries((await articlesOf(site)).map(({ title, content }) => [title, content]));
const texts = read => Object.fromEntries(read.map(({ title, content }) => [title, content]));
// The administrator presses the button, and the page says that the site is read.
async function pressMove(page, site) {
  await asPerson(page, site);
  const block = await agentPage(page, site);
  await block.getByTestId('inclamo-website-move-button').click();
  await expect(block).toHaveAttribute('data-move', 'reading');
}

// The requests about an account, once the last of them is as `accept` wants it.
const last = requests => requests.at(-1) || {};
const lastTold = async (site, accept) => last(await eventually(() => websiteAccounts.told(site.accountId), requests => accept(last(requests)), TOLD));

// The app connects the agent, which answers every visitor with `text`.
async function connectAgent(site, text) {
  await standIn.answers(site.accountId, { text });
  const connected = await websiteAccounts.agent(site.accountId);
  expect([connected.status, connected.body]).toMatchObject([201, { state: 'connected', outcome: 'connected', inbox_ids: [site.inbox.id] }]);
}

// The agent stands in this inbox alone, once it does, and answers a visitor there.
async function expectAgentIn(browser, site, inbox) {
  await eventually(() => websiteAccounts.agentStatus(site.accountId), ({ body }) => String(body.inbox_ids) === String(inbox.id), { timeout: 300_000 });
  const question = `Do you deliver? ${inbox.name}, ${run}`;
  const shopper = await shopperOn(browser, inbox);
  try {
    await shopper.write(question);
    await shopper.agentBubble(ANSWER).first().waitFor({ timeout: 45_000 });
    expect((await site.account.get(`/conversations/${(await conversationWith(site.account, question)).id}`)).body.status).toBe('pending');
  } finally {
    await shopper.close();
  }
}

// Every public address of a help center.
const addresses = ({ portal, article }) => [
  '', '/en', '/en/search?query=deliver', '/en/articles', '/en/articles.json', '/en/categories/delivery', '/sitemap.xml',
  `/articles/${article.slug}`, `/articles/${article.slug}.md`,
].map(path => `/hc/${portal.slug}${path}`);

const asStranger = (path, options) => fetch(new URL(path, helpdeskUrl()), options);

async function expectNothingShown(site) {
  for (const path of addresses(site)) {
    const answer = await asStranger(path);
    expect(answer.status, path).toBe(404);
    const body = await answer.text();
    for (const word of [WORDS, site.article.title]) expect(body, path).not.toContain(word);
  }
}

// The page of the chat and its configuration, as a visitor's browser gets them.
async function chatOf(site) {
  const page = await asStranger(`/widget?website_token=${site.inbox.website_token}`);
  const config = await asStranger('/api/v1/widget/config', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ website_token: site.inbox.website_token }),
  });
  return { statuses: [page.status, config.status], page: await page.text(), config: await config.json() };
}

// The chat on a page of its own, in a browser that may have been there before.
async function openLink(context, link) {
  const page = await context.newPage();
  await page.goto(link);
  return page;
}
async function begin(page, text) {
  await page.getByRole('button', { name: /^Start Conversation/i }).first().click();
  await say(page, text);
}
async function say(page, text) {
  await page.locator('#chat-input').fill(text);
  await page.locator('#chat-input').press('Enter');
  await expect(page.getByText(text, { exact: true }).first()).toBeVisible();
}
const answerOf = (page, text) => page.locator('.agent-message-wrap .chat-bubble.agent').filter({ hasText: text }).first();

// A browser says where it opens a page over https and on localhost, and the
// helpdesks under test are on neither: this browser is told to trust them. Only the
// whole Chromium obeys that, not the headless shell of the other tests.
const trusting = (playwright, ...links) =>
  playwright.chromium.launch({ channel: 'chromium', args: [`--unsafely-treat-insecure-origin-as-secure=${links.map(link => new URL(link).origin).join(',')}`] });

test.describe("The published articles of the account are the agent's only source", () => {
  test('An article is published', async () => {
    const hazel = await accountWithArticle('hazel');
    await lastTold(hazel, ({ articles }) => articles?.length === 1);
    const from = Date.now();

    hazel.second = await write(hazel, 'Opening hours', 'Nine to six.');

    const request = await lastTold(hazel, ({ articles }) => articles?.length === 2);
    expect(request).toMatchObject({ state: 'active', language: 'en', status: 200 });
    expect(request.articles).toEqual([
      { id: hazel.second.id, title: 'Opening hours', content: 'Nine to six.' },
      { id: hazel.article.id, title: 'Delivery hazel', content: WORDS },
    ]);
    expect(Date.parse(request.at) - from).toBeLessThan(120_000);
    expect(JSON.stringify(request)).not.toContain(hazel.email);
  });

  test('An edit is not published yet', async ({ page }) => {
    const { hazel } = made;
    const sets = async () => (await websiteAccounts.told(hazel.accountId)).filter(({ articles }) => articles).length;
    const before = await sets();

    // What the editor sends while somebody types into a published article.
    const typed = await hazel.account.patch(`/portals/${hazel.portal.slug}/articles/${hazel.second.id}`, { article: { draft_content: 'Ten to five.' } });
    expect(typed.status).toBe(200);
    await new Promise(resolve => setTimeout(resolve, TOLD.timeout));

    expect(await sets()).toBe(before);
    await asPerson(page, hazel);
    // The app has not said yet that it has an agent for the account.
    await expect((await agentPage(page, hazel)).getByTestId('inclamo-website-articles')).toHaveText('2 articles are published. 1 has unpublished changes.');
  });

  test('The last article is deleted', async () => {
    const { hazel } = made;
    await remove(hazel, hazel.second);
    await lastTold(hazel, ({ articles }) => articles?.length === 1);

    await remove(hazel, hazel.article);

    expect(await lastTold(hazel, ({ articles }) => articles?.length === 0)).toMatchObject({ state: 'active', status: 200, articles: [] });
  });
});

test.describe('What does not fit is left out whole and by name', () => {
  test('More text than fits', async ({ page }) => {
    const { hazel } = made;
    const terms = await write(hazel, 'Terms', 'a'.repeat(20_000));
    const more = await write(hazel, 'More terms', 'b'.repeat(4_900));
    const prices = await write(hazel, 'Prices', 'c'.repeat(20_000));

    const { articles } = await lastTold(hazel, told => told.articles?.[0]?.id === prices.id);

    expect(articles.map(({ id }) => id)).toEqual([prices.id, more.id]);
    await asPerson(page, hazel);
    const block = await agentPage(page, hazel);
    await expect(block.getByTestId('inclamo-website-no-room')).toHaveText('The AI agent does not use these articles, there is too much text: Terms. Shorten an article or unpublish one.');
    await block.getByRole('link', { name: 'Terms', exact: true }).click();
    await expect(page).toHaveURL(new RegExp(`/articles/.*${terms.id}`));

    for (const article of [terms, more, prices]) await remove(hazel, article);
  });
});

test.describe('Every website account has a help center that is closed to strangers', () => {
  test('A stranger looks for the articles', async () => {
    await expectNothingShown(await accountWithArticle('rowan'));
  });

  test('The closed help center is attached to the chat', async () => {
    const { rowan } = made;
    await published(rowan.account, rowan.inbox.id, value => {
      value.native.portal_id = rowan.portal.id;
      value.settings.links = [
        { id: 'delivery', label: 'How we deliver', kind: 'article', article_id: rowan.article.id, enabled: true },
        { id: 'site', label: 'To our website', kind: 'url', url: rowan.website, enabled: true },
      ];
    });

    const { statuses, page, config } = await chatOf(rowan);

    expect(statuses).toEqual([200, 200]);
    expect(page).toContain('To our website');
    for (const word of [rowan.portal.slug, rowan.article.slug, 'How we deliver']) {
      expect(page).not.toContain(word);
      expect(JSON.stringify(config)).not.toContain(word);
    }
    expect(config.website_channel_config.portal).toBeNull();
  });
});

test.describe('Only the account opens its help center, and a suspension closes it', () => {
  test('The help center is opened', async ({ page }) => {
    const { rowan } = made;
    const site = new URL(rowan.website).host;
    const readByStranger = async words => {
      const answer = await asStranger(`/hc/${rowan.portal.slug}/en/articles.json`);
      return answer.status === 200 && (await answer.text()).includes(words);
    };
    const first = await siteRead(rowan, { pages: [{ ref: '/returns', title: 'Returns', content: 'Within thirty days.' }] });
    await asPerson(page, rowan);

    // The list of articles says "Published" of both, and who reads them.
    await page.goto(`/app/accounts/${rowan.accountId}/portals/${rowan.portal.slug}/en/articles`);
    await expect(page.getByTestId('inclamo-help-center-closed')).toHaveText('Your help center is closed: only your team can open these articles.', { timeout: 45_000 });

    const block = await agentPage(page, rowan);
    const helpCenter = block.getByTestId('inclamo-website-help-center');
    await expect(block.getByTestId('inclamo-website-move')).toHaveText('Site pages moved into articles: 1.');
    await block.getByRole('switch', { name: 'The help center is open to everyone' }).click();
    const address = `${new URL(helpdeskUrl()).host}/hc/${rowan.portal.slug}`;
    await expect(page.getByTestId('inclamo-website-question')).toHaveText(
      `Anyone will be able to read your 2 published articles at ${address}, with the author's name. Open it only if the texts are yours.`
    );
    expect(await readByStranger(WORDS)).toBe(false);
    await confirm(page, 'Open the help center');

    await expect(helpCenter).toHaveAttribute('data-open', 'true');
    await expect(block.getByTestId('inclamo-website-address')).toHaveText(address);
    expect([await readByStranger('Delivery rowan'), await readByStranger('Returns')]).toEqual([true, true]);

    // What is moved now is public at once, so that is asked about too.
    await block.getByRole('button', { name: `Move ${site} into articles` }).click();
    await expect(page.getByTestId('inclamo-website-question')).toContainText(`anyone will be able to read the pages of ${site} there at once`);
    await confirm(page, 'Continue');
    await expect(block).toHaveAttribute('data-move', 'reading');
    await siteRead(rowan, { pages: [{ ref: '/warranty', title: 'Warranty', content: 'Two years.' }] }, first);
    expect(await readByStranger('Warranty')).toBe(true);

    await block.getByRole('switch', { name: 'The help center is open to everyone' }).click();
    await expect(helpCenter).toHaveAttribute('data-open', 'false');
    await expectNothingShown(rowan);
  });

  test("A complaint about a stranger's site", async ({ browser }) => {
    const { rowan } = made;
    const opened = await rowan.account.patch(`/portals/${rowan.portal.slug}`, { portal: { archived: false } });
    expect(opened.status).toBe(200);
    const shown = await asStranger(`/hc/${rowan.portal.slug}/articles/${rowan.article.slug}`);
    expect(shown.status).toBe(200);
    expect(await shown.text()).toContain(WORDS);

    await setAccountStatusInConsole(browser, rowan.accountId, 'suspended');

    await expectNothingShown(rowan);
    expect((await chatOf(rowan)).statuses).toEqual([401, 401]);
  });
});

test.describe('A site is moved into articles only when somebody asks', () => {
  test('A person signs up with a site', async ({ page }) => {
    const sage = await signedUp(page, 'sage', `e2e-${run}-${once}-sage.example`);
    const read = pages([1, 2, 3, 4, 5, 6, 7, 8, 9]);

    sage.wish = await siteRead(sage, { pages: read });

    const articles = await articlesOf(sage);
    expect(articles).toHaveLength(9);
    expect(await textsOf(sage)).toEqual(texts(read));
    for (const article of articles) expect(article).toMatchObject({ status: 'published', author: { id: sage.personId } });
    expect(sage.portal.archived).toBe(true);
    await expectNothingShown({ portal: sage.portal, article: articles[0] });
  });

  test('The site cannot be read', async ({ page }) => {
    const { hazel } = made;
    const site = new URL(hazel.website).host;

    await siteRead(hazel, { reason: 'moved', leads_to: 'shop.example.com' });

    expect(await articlesOf(hazel)).toEqual([]);
    await asPerson(page, hazel);
    const block = await agentPage(page, hazel);
    await expect(block.getByTestId('inclamo-website-move')).toHaveText(
      `${site} leads to shop.example.com. Enter that address in the settings of your website chat and move the site again.`
    );
    await expect(block.getByTestId('inclamo-website-articles')).toContainText('Write articles about what you offer');
    await expect(block.getByRole('link', { name: 'Edit articles' })).toBeVisible();
  });

  test('A late answer', async ({ page }) => {
    const { sage } = made;
    await pressMove(page, sage);
    await lastTold(sage, ({ move_site: wish }) => Boolean(wish) && wish !== sage.wish);

    const late = await websiteAccounts.sitePages(sage.accountId, { pages: pages([1, 2], [1, 2]), move_site: sage.wish });

    expect([late.status, late.body]).toMatchObject([409, { error: 'move_superseded' }]);
    expect(await textsOf(sage)).toEqual(texts(pages([1, 2, 3, 4, 5, 6, 7, 8, 9])));
  });
});

test.describe("A move never takes a person's work", () => {
  test('A second move', async ({ page }) => {
    const { sage } = made;
    const byTitle = Object.fromEntries((await articlesOf(sage)).map(article => [article.title, article]));
    await change(sage, byTitle['Page 1'], { content: 'Our own words.' });
    await change(sage, byTitle['Page 2'], { status: 'draft' });
    await remove(sage, byTitle['Page 3']);

    // The answer to the wish of the button that was pressed above.
    sage.wish = await siteRead(sage, { pages: pages([1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 5]) }, sage.wish);

    const articles = await articlesOf(sage);
    expect(await textsOf(sage)).toEqual({ ...texts(pages([2])), 'Page 1': 'Our own words.', ...texts(pages([4, 5, 6, 7, 8, 9], [4, 5])) });
    expect(articles.find(({ title }) => title === 'Page 2').status).toBe('draft');
    expect(articles.find(({ title }) => title === 'Page 4').id).toBe(byTitle['Page 4'].id);
    await asPerson(page, sage);
    await expect((await agentPage(page, sage)).getByTestId('inclamo-website-move')).toHaveText(
      'Site pages moved into articles: 6. Articles your team changed, unpublished or deleted were left alone: 3.'
    );
  });

  test('Somebody is typing', async ({ page }) => {
    const { sage } = made;
    const typedInto = async () => (await articlesOf(sage)).find(({ title }) => title === 'Page 6');
    await pressMove(page, sage);
    await change(sage, await typedInto(), { draft_content: 'Half a sentence' });

    await siteRead(sage, { pages: pages([6, 7], [6, 7]) }, sage.wish);

    expect(await typedInto()).toMatchObject({ status: 'published', content: 'The text of page 6.', draft_content: 'Half a sentence' });
    expect((await textsOf(sage))['Page 7']).toBe('The new text of page 7.');
  });

  test('The help center was emptied', async ({ page }) => {
    const linden = await keep('linden', await newWebsiteAccount('linden'));
    linden.wish = await siteRead(linden, { pages: pages([1, 2]) });
    for (const article of await articlesOf(linden)) await remove(linden, article);
    expect(await articlesOf(linden)).toEqual([]);

    await pressMove(page, linden);
    linden.wish = await siteRead(linden, { pages: pages([1, 2]) }, linden.wish);

    expect(await textsOf(linden)).toEqual(texts(pages([1, 2])));
    await expect((await agentPage(page, linden)).getByTestId('inclamo-website-move')).toHaveText('Site pages moved into articles: 2.');
  });

  test('Another site with the same paths', async ({ page }) => {
    const { linden } = made;
    const old = await articlesOf(linden);
    const website = `https://e2e-${run}-${once}-linden-two.example`;
    expect((await linden.account.patch(`/inboxes/${linden.inbox.id}`, { channel: { website_url: website } })).status).toBe(200);

    await pressMove(page, linden);
    await siteRead(linden, { pages: pages([1, 2], [1, 2]) }, linden.wish);

    const now = await articlesOf(linden);
    expect(now).toHaveLength(4);
    for (const article of old) expect(now.find(({ id }) => id === article.id)).toMatchObject({ title: article.title, content: article.content, status: 'published' });
    const added = now.filter(({ id }) => !old.some(article => article.id === id));
    expect(added.map(({ content }) => content).sort()).toEqual(['The new text of page 1.', 'The new text of page 2.']);
    const block = await agentPage(page, linden);
    await expect(block.getByTestId('inclamo-website-move')).toHaveText('Site pages moved into articles: 2.');
    await expect(block.getByTestId('inclamo-website-not-found')).toHaveText(
      'We did not read these pages this time, so their articles stay as they were: Page 1, Page 2. If a page is gone, delete its article.'
    );
  });
});

test.describe('The app connects the agent of a website account', () => {
  test('The only inbox is made anew', async ({ browser }) => {
    test.setTimeout(900_000);
    const { hazel } = made;
    await connectAgent(hazel, ANSWER);
    const newChat = name => websiteInbox(hazel.account, name, { website_url: hazel.website });
    const deleted = async inbox => expect((await hazel.account.delete(`/inboxes/${inbox.id}`)).status).toBe(200);

    // The old one goes first.
    await deleted(hazel.inbox);
    const second = await newChat('Second chat');
    await expectAgentIn(browser, hazel, second);

    // The new one comes first, and is the team's until then.
    const third = await newChat('Third chat');
    await deleted(second);
    await expectAgentIn(browser, hazel, third);

    expect((await standIn.inboxChanges(hazel.accountId)).at(-1).inbox_ids).toEqual([third.id]);
  });

  test("A store's account", async () => {
    const admin = { email: `e2e-${run}-not-a-website@example.test`, name: 'E2E Merchant' };
    const domain = `e2e-${run}-not-a-website.myshopify.com`;
    const store = await storeApp.provision(domain, { shop: { name: `Not a website ${run}` }, admin });
    expect(store.status).toBe(201);
    const id = store.body.account_id;

    for (const answer of [await websiteAccounts.agent(id), await websiteAccounts.agentStatus(id), await websiteAccounts.agentDisconnect(id)]) {
      expect([answer.status, answer.body]).toEqual([404, { error: 'no_account' }]);
    }

    expect((await storeApp.agentStatus(domain)).body).toMatchObject({ state: 'never_connected', inbox_ids: [] });
  });
});

test.describe('The person sees what the agent answers from and why it is silent', () => {
  test('Everything is a draft', async ({ page }) => {
    const { hazel } = made;
    hazel.drafts = [];
    for (const title of ['Payment', 'Returns', 'Contacts']) hazel.drafts.push(await write(hazel, title, `About ${title}.`, 'draft'));
    await asPerson(page, hazel);

    const block = await agentPage(page, hazel);

    await expect(block).toHaveAttribute('data-status', 'no_article');
    await expect(block.getByTestId('inclamo-website-articles')).toHaveText(
      'Write articles about what you offer, prices, hours and address, and publish them. The AI agent starts by itself. 3 are drafts: it does not use those.'
    );
  });

  test('The app is down', async ({ page }) => {
    const { hazel } = made;
    const [payment] = hazel.drafts;
    expect((await hazel.account.patch(`/portals/${hazel.portal.slug}/articles/${payment.id}`, { article: { status: 'published' } })).status).toBe(200);
    await lastTold(hazel, ({ articles }) => articles?.length === 1);
    await websiteAccounts.set([hazel.accountId], {
      agent: { state: 'answers', until: null },
      allowance: { tickets: { used: 12, of: 50 }, replies: { used: 64, of: 800 }, voice_minutes: { used: 7, of: 30 }, until: null },
    });
    await asPerson(page, hazel);
    const allowance = page.getByTestId('inclamo-website-allowance');
    // What the app said is kept for a minute.
    await expect(async () => {
      await agentPage(page, hazel);
      await expect(allowance).toHaveText('AI tickets this month: 12 of 50. AI replies this month: 64 of 800. Voice minutes this month: 7 of 30.', { timeout: 2_000 });
    }).toPass({ timeout: 90_000, intervals: [10_000] });

    await websiteAccounts.set([hazel.accountId], { answer: 'unavailable' });
    try {
      await expect(async () => {
        await agentPage(page, hazel);
        await expect(allowance).toHaveCount(0, { timeout: 2_000 });
      }).toPass({ timeout: 90_000, intervals: [10_000] });

      const block = page.getByTestId('inclamo-website-agent');
      await expect(block.getByTestId('inclamo-website-articles')).toHaveText('Articles the AI agent can answer from: 1. 2 are drafts: it does not use those.');
      await expect(block.getByTestId('inclamo-website-move')).toContainText('leads to shop.example.com');
      await expect(block.getByRole('switch', { name: 'The help center is open to everyone' })).toBeEnabled();
    } finally {
      await websiteAccounts.set([hazel.accountId]);
    }
  });

  test('The agent is paused', async ({ page }) => {
    // Three answers of the app, each kept for a minute.
    test.setTimeout(360_000);
    const { hazel } = made;
    const now = new Date();
    const until = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1, 12)).toISOString();
    await asPerson(page, hazel);
    const why = page.getByTestId('inclamo-website-why');
    const expectWhy = async (limit, text) => {
      await websiteAccounts.set([hazel.accountId], { agent: { state: 'paused', until, paused_by: limit } });
      // What the app said is kept for a minute.
      await expect(async () => {
        await expect(await agentPage(page, hazel)).toHaveAttribute('data-status', 'paused', { timeout: 2_000 });
        await expect(why).toHaveText(text, { timeout: 2_000 });
      }).toPass({ timeout: 90_000, intervals: [10_000] });
    };

    try {
      await page.goto(`/app/accounts/${hazel.accountId}/settings/ai-agent`);
      const day = await page.evaluate(moment => new Date(moment).toLocaleDateString('en', { day: 'numeric', month: 'long' }), until);
      await expectWhy('account', `This month's AI tickets are used up. Until ${day} new chats go to your team, and the AI agent goes on in the chats it has begun.`);
      await expectWhy('replies', `This month's AI replies are used up. Until ${day} the AI agent answers in no chat, and your team answers.`);
      await expectWhy('everyone', `All free accounts share one monthly AI limit, and it is reached. Until ${day} the AI agent answers nobody, and your team answers.`);
      await expect(page.getByTestId('inclamo-website-articles')).toContainText('Articles the AI agent can answer from: 1.');
    } finally {
      await websiteAccounts.set([hazel.accountId]);
    }
  });
});

test.describe('An account can be made without a website', () => {
  test('Only a page on Instagram', async ({ page, browser }) => {
    const HOURS = 'We bake from seven to noon, every day but Monday.';
    await visitFrom(page);
    await openSignUp(page);
    const [website, none] = [page.getByLabel('Your website'), page.getByLabel('I have no website')];
    await none.check();
    await expect(website).toBeDisabled();
    await none.uncheck();
    await expect(website).toBeEnabled();

    const bakery = await signedUp(page, 'bakery', 'instagram.com/my-bakery');

    // Their first page is the setup, with the link of the chat and no code for a site.
    const chat = page.getByTestId('chat-link');
    await expect(chat).toBeVisible({ timeout: 45_000 });
    await expect(page.getByTestId('chat-code')).toHaveCount(0);
    const link = await chat.getAttribute('href');
    expect(new URL(link).searchParams.get('website_token')).toBe(bakery.inbox.website_token);
    expect(bakery.portal).toMatchObject({ archived: true, name: 'E2E bakery' });
    expect(await lastTold(bakery, ({ outcome }) => Boolean(outcome))).toMatchObject({ site_url: null, move_site: null, articles: [] });

    const hours = await write(bakery, 'Opening hours', HOURS);
    expect((await lastTold(bakery, ({ articles }) => articles?.length === 1)).articles).toEqual([{ id: hours.id, title: 'Opening hours', content: HOURS }]);
    await connectAgent(bakery, HOURS);
    const visitors = await browser.newContext({ viewport: { width: 420, height: 760 } });
    try {
      const visitor = await openLink(visitors, link);
      await expect(visitor.getByRole('button', { name: /^Start Conversation/i }).first()).toBeVisible({ timeout: 45_000 });
      await expect(visitor.getByRole('button', { name: 'Talk to us', exact: true })).toHaveCount(0);
      await begin(visitor, `When are you open? ${run}`);
      await expect(answerOf(visitor, HOURS)).toBeVisible({ timeout: 45_000 });
    } finally {
      await visitors.close();
    }
  });

  test('The visitor comes back by the link', async ({ page, playwright }) => {
    const willow = await keep('willow', await newWebsiteAccount('willow', { host: '' }));
    await connectAgent(willow, ANSWER);
    await asPerson(page, willow);
    await page.goto(`/app/accounts/${willow.accountId}/settings/setup`);
    await expect(page.getByTestId('chat-link')).toBeVisible({ timeout: 45_000 });
    const link = await page.getByTestId('chat-link').getAttribute('href');

    const visitors = await trusting(playwright, link);
    try {
      const context = await visitors.newContext({ viewport: { width: 420, height: 760 } });
      const [question, more] = [`Do you deliver on Sunday? ${run}`, `And on Saturday? ${run}`];
      const reply = `Sundays only by agreement. ${run}`;
      const first = await openLink(context, link);
      await begin(first, question);
      await expect(answerOf(first, ANSWER)).toBeVisible({ timeout: 45_000 });
      await first.reload();
      await toConversation({ page: first, widget: first });
      await expect(first.getByText(question, { exact: true }).first()).toBeVisible();
      await first.close();

      const { id } = await conversationWith(willow.account, question);
      expect((await willow.account.post(`/conversations/${id}/toggle_status`, { status: 'open' })).status).toBe(200);
      expect((await willow.account.post(`/conversations/${id}/messages`, { content: reply })).status).toBe(200);

      const second = await openLink(context, link);
      await toConversation({ page: second, widget: second });
      await expect(second.getByText(question, { exact: true }).first()).toBeVisible();
      for (const text of [ANSWER, reply]) await expect(answerOf(second, text)).toBeVisible();
      await say(second, more);
      expect((await conversationWith(willow.account, more)).id).toBe(id);
      expect((await counts(willow.account, willow.inbox.id)).conversations).toBe(1);
    } finally {
      await visitors.close();
    }
  });

  test('A site later', async ({ page, playwright }) => {
    const { willow } = made;
    const host = `my-bakery-${run}-${once}.example`;
    const voice = async () => (await widgetConfig(willow.account, willow.inbox.id)).voice;
    const button = page.getByTestId('inclamo-website-move-button');
    await asPerson(page, willow);
    await agentPage(page, willow);
    await expect(button).toHaveCount(0);
    expect(await voice()).toMatchObject({ rollout: false, connected: true });

    expect((await willow.account.patch(`/inboxes/${willow.inbox.id}`, { channel: { website_url: `https://${host}` } })).status).toBe(200);

    expect(await lastTold(willow, ({ site_url: site }) => site === `https://${host}`)).toMatchObject({ move_site: null });
    await agentPage(page, willow);
    await expect(button).toHaveText(`Move ${host} into articles`);
    expect(await articlesOf(willow)).toEqual([]);
    expect(await voice()).toMatchObject({ rollout: true, connected: true });
    // A browser of its own, which lets a made-up site load the chat (storeBrowser):
    // with "test.use" this whole file would run after the sign-up's own tests, which
    // leave nothing of the day's accounts.
    const visitors = await playwright.chromium.launch(storeBrowser.launchOptions);
    try {
      await expect((await voiceVisitor(visitors, willow.inbox)).talk).toBeVisible();
    } finally {
      await visitors.close();
    }
  });
});

test.describe("The page a chat's link opens says who answers and who handles the messages", () => {
  const PROCESSED = 'Inclamo processes your messages for this business, and a cookie lets this browser find your conversation again.';
  const linkOf = (site, origin = helpdeskUrl()) => `${new URL(origin).origin}/widget?website_token=${site.inbox.website_token}`;
  const notice = page => page.getByRole('note');
  const phone = { viewport: { width: 360, height: 640 } };

  test('Only people answer', async ({ playwright }) => {
    const aspen = await keep('aspen', await newWebsiteAccount('aspen', { host: '' }));
    const visitors = await trusting(playwright, linkOf(aspen));
    try {
      const context = await visitors.newContext(phone);
      const page = await openLink(context, linkOf(aspen));

      // This helpdesk has no address of a privacy policy, and so there is no link.
      await expect(notice(page)).toHaveText(PROCESSED, { timeout: 45_000 });
      await expect(notice(page).getByRole('link')).toHaveCount(0);
      await expect(page.locator('a.branding--link')).toContainText('Inclamo');
      expect((await context.cookies(linkOf(aspen))).map(({ name }) => name)).toContain(`inclamo_chat_${aspen.inbox.website_token}`);
    } finally {
      await visitors.close();
    }
  });

  test('An AI answers in the chat', async ({ playwright }) => {
    const { aspen } = made;
    await connectAgent(aspen, ANSWER);
    // The helpdesk people sign up on has the address of a privacy policy.
    const link = linkOf(aspen, signUpHelpdeskUrl());
    const visitors = await trusting(playwright, linkOf(aspen), link);
    try {
      const page = await openLink(await visitors.newContext(phone), linkOf(aspen));
      await expect(notice(page)).toHaveText(`An AI answers in this chat. ${PROCESSED}`, { timeout: 45_000 });
      await begin(page, `Do you deliver? ${run}`);
      await expect(answerOf(page, ANSWER)).toBeVisible({ timeout: 45_000 });
      const input = page.locator('#chat-input');
      for (const part of [notice(page), input]) await expect(part).toBeInViewport({ ratio: 0.95 });
      const [words, header, composer] = await Promise.all([notice(page), page.locator('header'), input].map(part => part.boundingBox()));
      expect(words.y + words.height).toBeLessThanOrEqual(header.y);
      expect(header.y + header.height).toBeLessThan(composer.y);

      const ukrainian = await openLink(await visitors.newContext(phone), `${link}&locale=uk`);
      await expect(notice(ukrainian)).toHaveText(
        'У цьому чаті відповідає ШІ. Inclamo обробляє ваші повідомлення для цього бізнесу, а завдяки файлу cookie цей браузер знову знайде вашу розмову. Політика конфіденційності',
        { timeout: 45_000 }
      );
      await expect(notice(ukrainian).getByRole('link', { name: 'Політика конфіденційності' })).toHaveAttribute('href', 'https://terms.example.test/uk/privacy');
    } finally {
      await visitors.close();
    }
  });

  test('The same chat on a site', async ({ playwright }) => {
    const visitors = await playwright.chromium.launch(storeBrowser.launchOptions);
    try {
      const shopper = await visitor(visitors, made.aspen.inbox);
      await shopper.launcher.click();
      await toHome(shopper);
      await expect(shopper.widget.getByRole('note')).toHaveCount(0);
    } finally {
      await visitors.close();
    }
  });
});

// Here at the end, since it suspends its account.
test.describe('Every website account has a help center that is closed to strangers', () => {
  test('A store is connected by hand', async ({ browser }) => {
    test.setTimeout(600_000);
    const { linden } = made;
    const [article] = await articlesOf(linden);
    const site = { portal: linden.portal, article };
    await connectAgent(linden, ANSWER);
    const store = await linden.account.post('/inclamo/shopify/connection', bench());
    expect(store.status, JSON.stringify(store.body)).toBe(201);
    try {
      await expectNothingShown(site);
      await expectAgentIn(browser, linden, linden.inbox);
      const added = await write(linden, 'Payment', 'By card and in cash.');
      expect((await lastTold(linden, ({ articles }) => articles?.[0]?.id === added.id)).articles).toHaveLength(5);

      expect((await linden.account.patch(`/portals/${linden.portal.slug}`, { portal: { archived: false } })).status).toBe(200);
      expect((await asStranger(`/hc/${linden.portal.slug}/articles/${article.slug}`)).status).toBe(200);
      await setAccountStatusInConsole(browser, linden.accountId, 'suspended');
      await expectNothingShown(site);
      await setAccountStatusInConsole(browser, linden.accountId, 'active');
    } finally {
      await proxy.reset();
      await linden.account.delete('/inclamo/shopify/connection');
    }
  });
});
