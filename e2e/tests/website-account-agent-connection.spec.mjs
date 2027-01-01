// Scenarios of behavior contract `website-account-agent-connection`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The accounts are made by the operator's command (e2e/operator/server.mjs); the
// websites and the people are invented and of this run. A stranger is a request
// with no session. The store app is the stand-in of e2e/stand-in-app, which is told
// of the articles and connects the stand-in agent (e2e/stand-in-agent).
//
// Two accounts, made where they are first needed:
//   hazel  writes and deletes articles; its agent goes from chat to chat;
//   rowan  has its help center looked at, and is suspended at the end.
import { test, expect } from '@playwright/test';
import { storeApp, websiteAccounts } from '../lib/app.mjs';
import { standIn, shopperOn, conversationWith } from '../lib/agent.mjs';
import { eventually } from '../lib/helpdesk.mjs';
import { newWebsiteAccount, setAccountStatusInConsole } from '../lib/operator.mjs';
import { helpdeskUrl, published, websiteInbox } from '../lib/website.mjs';

// Each run of the command starts the helpdesk's code anew.
test.describe.configure({ mode: 'serial', timeout: 240_000 });

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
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

// The requests about an account, once the last of them is as `accept` wants it.
const last = requests => requests.at(-1) || {};
const lastTold = async (site, accept) => last(await eventually(() => websiteAccounts.told(site.accountId), requests => accept(last(requests)), TOLD));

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

test.describe("The published articles of the account are the agent's only source", () => {
  test('An article is published', async () => {
    const hazel = await accountWithArticle('hazel');
    await lastTold(hazel, ({ articles }) => articles?.length === 1);
    const from = Date.now();

    const answer = await hazel.account.post(`/portals/${hazel.portal.slug}/articles`, {
      article: { title: 'Opening hours', content: 'Nine to six.', status: 'published', locale: 'en', author_id: hazel.personId },
    });
    expect(answer.status).toBe(200);
    hazel.second = answer.body.payload;

    const request = await lastTold(hazel, ({ articles }) => articles?.length === 2);
    expect(request).toMatchObject({ state: 'active', language: 'en', status: 200 });
    expect(request.articles).toEqual([
      { id: hazel.second.id, title: 'Opening hours', content: 'Nine to six.' },
      { id: hazel.article.id, title: 'Delivery hazel', content: WORDS },
    ]);
    expect(Date.parse(request.at) - from).toBeLessThan(120_000);
    expect(JSON.stringify(request)).not.toContain(hazel.email);
  });

  test('The last article is deleted', async () => {
    const { hazel } = made;
    const address = ({ id }) => `/portals/${hazel.portal.slug}/articles/${id}`;
    expect((await hazel.account.delete(address(hazel.second))).status).toBe(200);
    await lastTold(hazel, ({ articles }) => articles?.length === 1);

    expect((await hazel.account.delete(address(hazel.article))).status).toBe(200);

    expect(await lastTold(hazel, ({ articles }) => articles?.length === 0)).toMatchObject({ state: 'active', status: 200, articles: [] });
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

test.describe('The app connects the agent of a website account', () => {
  test('The only inbox is made anew', async ({ browser }) => {
    test.setTimeout(900_000);
    const { hazel } = made;
    await standIn.answers(hazel.accountId, { text: ANSWER });
    const connected = await websiteAccounts.agent(hazel.accountId);
    expect([connected.status, connected.body]).toMatchObject([201, { state: 'connected', outcome: 'connected', inbox_ids: [hazel.inbox.id] }]);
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
