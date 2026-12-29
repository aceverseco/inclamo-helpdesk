// The scenario of behavior contract `conversation-order-panel` about an
// account that has no store at all; the others are in
// order-panel-reading.spec.mjs and order-panel-actions.spec.mjs. The describe
// is the requirement, the test its scenario; scripts/check-e2e-coverage.mjs
// relies on the names. The account is made by the operator's command
// (e2e/operator).
import { test, expect } from '@playwright/test';
import { signIn, openCustomerPane, manageTab } from '../lib/helpdesk.mjs';
import { writtenOnWebsite } from '../lib/agent.mjs';
import { newWebsiteAccount } from '../lib/operator.mjs';

test.describe('The panel is a section of the conversation sidebar', () => {
  test('No store at all', async ({ browser, page }) => {
    // The run of the command, which starts the helpdesk's code anew, is in it.
    test.setTimeout(300_000);
    const site = await newWebsiteAccount('panel');
    const id = await writtenOnWebsite(browser, site.account, site.inbox, `Do you repair these? ${Date.now().toString(36)}`);
    const pane = page.locator('.reference-customer-pane');
    const expectNoOrders = async () => {
      await expect(page.getByTestId('inclamo-orders-section')).toHaveCount(0);
      for (const action of ['inclamo-connect-open', 'inclamo-connect-app']) await expect(page.getByTestId(action)).toHaveCount(0);
      await expect(pane).not.toContainText(/shopify/i);
    };

    await signIn(page, site);
    await page.goto(`/app/accounts/${site.accountId}/conversations/${id}`);
    await openCustomerPane(page);

    const cards = page.locator('[data-widget-host="conversation-sidebar"] .inclamo-widget-heading');
    await expect(cards).toHaveText([/Customer/], { timeout: 45_000 });
    await expectNoOrders();
    await manageTab(page);
    await expectNoOrders();
  });
});
