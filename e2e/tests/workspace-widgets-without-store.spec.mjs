// Scenarios of behavior contract `workspace-widgets` about an account without
// a store. Each describe is a requirement, each test one of its scenarios;
// scripts/check-e2e-coverage.mjs relies on the names. The others are in
// workspace-widgets.spec.mjs, which runs against a stack of its own with
// accounts of a store.
//
// The account is made by the operator's command (e2e/operator). The first test
// connects it to the development store and takes it off again.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, openCustomerPane, manageTab, openManageSection, bench, users } from '../lib/helpdesk.mjs';
import { writtenOnWebsite } from '../lib/agent.mjs';
import { newWebsiteAccount, agentJoins, agentLeaves } from '../lib/operator.mjs';
import { within } from '../lib/website.mjs';

const SIDEBAR = 'conversation-sidebar';
let site;
let agent;
let conversationId;

test.describe.configure({ timeout: 150_000 });

test.beforeAll(async ({ browser, playwright }) => {
  test.setTimeout(300_000);
  site = await newWebsiteAccount('widgets');
  await agentJoins(site);
  const request = await playwright.request.newContext({ baseURL: process.env.HELPDESK_URL });
  agent = within(await apiAs(request, users.agent), site.accountId);
  conversationId = await writtenOnWebsite(browser, site.account, site.inbox, `Is the grey one in stock? ${Date.now().toString(36)}`);
});

test.afterAll(async () => {
  if (agent) await agentLeaves(site, agent.userId);
});

// The person's own layout with these cards in the sidebar.
async function arrange(api, ids) {
  const { layout, revision } = (await api.get('/inclamo/workspace_layout')).body;
  layout.placements[SIDEBAR] = ids.map(id => ({ id, collapsed: false }));
  const saved = await api.patch('/inclamo/workspace_layout', { layout, revision });
  expect(saved.status, JSON.stringify(saved.body)).toBe(200);
}

const sidebar = page => page.locator(`[data-widget-host="${SIDEBAR}"]`);
const editor = page => page.getByTestId('widget-layout-editor');
const shown = page => sidebar(page).locator('[data-widget]').evaluateAll(cards => cards.map(card => card.dataset.widget));

async function openConversation(page) {
  await page.goto(`/app/accounts/${site.accountId}/conversations/${conversationId}`);
  await openCustomerPane(page);
}
async function openCatalog(page) {
  const configure = page.locator('.reference-customer-pane').getByTestId('configure-widgets').first();
  await expect(configure).toBeEnabled({ timeout: 45_000 });
  await configure.click();
  await editor(page).waitFor();
}

test.describe('Catalog and supported placements', () => {
  test('Catalog of an account without a store', async ({ page }) => {
    // The layout the person had: the orders first, the statistics last.
    const places = ['orders', 'customer-profile', 'purchase-statistics'];
    await arrange(site.account, places);
    await signIn(page, site);

    // Neither listed nor offered, in the person's own layout and in the administrator's.
    await openConversation(page);
    await expect.poll(() => shown(page), { timeout: 45_000 }).toEqual(['customer-profile']);
    await openCatalog(page);
    await expect(editor(page).locator('li')).toHaveText([/Customer/, /SLA overview/, /Notifications/]);
    await expect(editor(page)).not.toContainText(/\bOrders\b|Purchase statistics/);
    await page.goto(`/app/accounts/${site.accountId}/settings/workspace-widgets`);
    await expect(editor(page).locator('li')).toHaveText([/Customer/, /SLA overview/, /Notifications/], { timeout: 45_000 });
    await expect(editor(page)).not.toContainText(/\bOrders\b|Purchase statistics/);

    const connected = await site.account.post('/inclamo/shopify/connection', bench());
    expect(connected.status, JSON.stringify(connected.body)).toBe(201);
    try {
      await openConversation(page);
      await expect.poll(() => shown(page), { timeout: 45_000 }).toEqual(places);
      await openCatalog(page);
      await expect(editor(page).locator('li')).toHaveText([/Orders/, /Customer/, /Purchase statistics/, /SLA overview/, /Notifications/]);
    } finally {
      await site.account.delete('/inclamo/shopify/connection');
    }
  });
});

test.describe('Optional widgets preserve essential workflows', () => {
  test('Manage in an account without a store', async ({ page }) => {
    // With no card left in the sidebar, Manage is where an account with a store has its orders.
    await arrange(agent, []);
    const { name } = (await agent.get(`/conversations/${conversationId}`)).body.meta.sender;
    await signIn(page, users.agent);
    await openConversation(page);
    await expect(sidebar(page).getByText('No widgets here.', { exact: false })).toBeVisible({ timeout: 45_000 });

    const manage = await manageTab(page);

    await expect(manage.locator('.customer-profile')).toContainText(name);
    await openManageSection(page, 'Conversation Actions');
    for (const label of ['Assigned Agent', 'Conversation Labels']) await expect(manage.getByText(label, { exact: true })).toBeVisible();
    for (const title of ['Contact Notes', 'Contact Attributes', 'Attachments', 'Previous Conversations']) {
      await expect(manage.locator('button.drag-handle').filter({ hasText: title })).toBeVisible();
    }
    await expect(manage.getByTestId('inclamo-orders-section')).toHaveCount(0);
    await expect(manage).not.toContainText(/shopify/i);
  });
});
