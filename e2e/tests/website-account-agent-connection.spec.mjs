// Scenarios of behavior contract `website-account-agent-connection`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The accounts are made by the operator's command (e2e/operator/server.mjs); the
// websites and the people are invented and of this run. A stranger is a request
// with no session.
import { test, expect } from '@playwright/test';
import { newWebsiteAccount, setAccountStatusInConsole } from '../lib/operator.mjs';
import { helpdeskUrl, published } from '../lib/website.mjs';

// Each run of the command starts the helpdesk's code anew.
test.describe.configure({ mode: 'serial', timeout: 240_000 });

// The words of the article, which no stranger may see.
const WORDS = 'We deliver on weekdays from nine to six.';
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
  made[name] = { ...site, portal, article: article.body.payload };
  return made[name];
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
