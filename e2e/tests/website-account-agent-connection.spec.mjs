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
//   hazel  writes and deletes articles, its site cannot be read, its agent goes
//          from chat to chat, and its page is looked at while the app is down;
//   rowan  has its help center looked at, opened and closed, and is suspended at
//          the end.
import { test, expect } from '@playwright/test';
import { storeApp, websiteAccounts } from '../lib/app.mjs';
import { standIn, shopperOn, conversationWith } from '../lib/agent.mjs';
import { eventually, signIn } from '../lib/helpdesk.mjs';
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
const remove = async (site, { id }) => expect((await site.account.delete(`/portals/${site.portal.slug}/articles/${id}`)).status).toBe(200);

// The app has heard of the wish that waits, and answers it.
async function siteRead(site, read, asked = null) {
  await lastTold(site, ({ move_site: wish }) => Boolean(wish) && wish !== asked);
  const { move_site: wish } = (await websiteAccounts.told(site.accountId)).findLast(entry => entry.move_site);
  const answer = await websiteAccounts.sitePages(site.accountId, read);
  expect([answer.status, answer.body]).toMatchObject([200, { outcome: 'taken' }]);
  return wish;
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
    await expect((await agentPage(page, hazel)).getByTestId('inclamo-website-articles')).toHaveText(
      'The AI agent answers from 2 articles. 1 has unpublished changes: it does not use that.'
    );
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
    await expect(block.getByTestId('inclamo-website-no-room')).toHaveText('No room for: Terms. Shorten an article or unpublish one.');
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
    await expect(page.getByTestId('inclamo-help-center-closed')).toHaveText('Only your team and the AI agent see these articles.', { timeout: 45_000 });

    const block = await agentPage(page, rowan);
    const helpCenter = block.getByTestId('inclamo-website-help-center');
    await expect(block.getByTestId('inclamo-website-move')).toHaveText('1 page is an article now.');
    await block.getByRole('switch', { name: 'Open the help center' }).click();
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

    await block.getByRole('switch', { name: 'Open the help center' }).click();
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
  test('The site cannot be read', async ({ page }) => {
    const { hazel } = made;
    const site = new URL(hazel.website).host;

    await siteRead(hazel, { reason: 'moved', leads_to: 'shop.example.com' });

    expect(await articlesOf(hazel)).toEqual([]);
    await asPerson(page, hazel);
    const block = await agentPage(page, hazel);
    await expect(block.getByTestId('inclamo-website-move')).toHaveText(
      `${site} leads to shop.example.com. Name that address in your website chat and move the site again.`
    );
    await expect(block.getByTestId('inclamo-website-articles')).toContainText('Write articles about what you offer');
    await expect(block.getByRole('link', { name: 'Edit articles' })).toBeVisible();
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
      allowance: { tickets: { used: 12, of: 50 }, voice_minutes: { used: 7, of: 30 }, until: null },
    });
    await asPerson(page, hazel);
    const allowance = page.getByTestId('inclamo-website-allowance');
    // What the app said is kept for a minute.
    await expect(async () => {
      await agentPage(page, hazel);
      await expect(allowance).toHaveText('AI tickets: 12 of 50 used. Voice minutes in the website chat: 7 of 30 used.', { timeout: 2_000 });
    }).toPass({ timeout: 90_000, intervals: [10_000] });

    await websiteAccounts.set([hazel.accountId], { answer: 'unavailable' });
    try {
      await expect(async () => {
        await agentPage(page, hazel);
        await expect(allowance).toHaveCount(0, { timeout: 2_000 });
      }).toPass({ timeout: 90_000, intervals: [10_000] });

      const block = page.getByTestId('inclamo-website-agent');
      await expect(block.getByTestId('inclamo-website-articles')).toHaveText('The AI agent answers from 1 article. 2 are drafts: it does not use those.');
      await expect(block.getByTestId('inclamo-website-move')).toContainText('leads to shop.example.com');
      await expect(block.getByRole('switch', { name: 'Open the help center' })).toBeEnabled();
    } finally {
      await websiteAccounts.set([hazel.accountId]);
    }
  });
});
