// What the operator of the stack does by hand: the command that makes a
// website account, run in the helpdesk's own image (e2e/operator/server.mjs),
// and a deletion or a setting in Chatwoot's console. And what they read: the
// lines the helpdesk posted to their chat.
import { expect } from '@playwright/test';
import { users } from './helpdesk.mjs';

const operatorUrl = () => process.env.E2E_OPERATOR_URL || 'http://operator:8094';
const helpdeskUrl = () => process.env.HELPDESK_URL || 'http://localhost:3000';

// Runs `inclamo:website_accounts:make`. `hosted: false` runs it as on an
// installation without the store app's secret. Answers the exit status, what
// was printed, and out of it the account's number and the link to set a
// password, null when there is none.
export async function makeWebsiteAccount({ email, website, language = 'uk', hosted = true }) {
  const response = await fetch(`${operatorUrl()}/website-account`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, website, language, hosted }),
  });
  if (!response.ok) throw new Error(`the operator's server answered ${response.status}`);
  const { status, stdout, stderr } = await response.json();
  return {
    status,
    stdout,
    stderr,
    accountId: Number(stdout.match(/^(?:Account|Nothing was made: .* account) (\d+)\b/m)?.[1]) || null,
    link: stdout.match(/^https?:\/\/\S+$/m)?.[0] ?? null,
  };
}

// The lines of the operator's chat, oldest first.
export async function operatorsChat() {
  const response = await fetch(`${operatorUrl()}/chat`);
  if (!response.ok) throw new Error(`the operator's server answered ${response.status}`);
  return (await response.json()).lines;
}

// The console with the super administrator signed in, for what `work` does there.
async function inConsole(browser, work) {
  const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
  try {
    const office = await context.newPage();
    await office.goto('/super_admin/sign_in');
    await office.locator('input[name="email_address"], input[type="email"]').first().fill(users.superAdmin.email);
    await office.locator('input[type="password"]').first().fill(users.superAdmin.password);
    await office.locator('button[type="submit"]').click();
    await expect(office).toHaveURL(/\/super_admin(?!\/sign_in)/);
    await work(office);
  } finally {
    await context.close();
  }
}

// What the console answered to a form or a deletion that was sent to `path`.
const answered = (office, path) =>
  office.waitForResponse(response => response.request().method() === 'POST' && new URL(response.url()).pathname === path);

// Deletes an account or a user in the console's list, as the operator does:
// `kind` is `accounts` or `users`, `search` finds the row in the list.
export const deleteInConsole = (browser, kind, id, search) =>
  inConsole(browser, async office => {
    await office.goto(`/super_admin/${kind}?search=${encodeURIComponent(search)}`);
    const path = `/super_admin/${kind}/${id}`;
    office.on('dialog', dialog => dialog.accept());
    const deleted = answered(office, path);
    await office.locator(`a[data-method="delete"][href$="${path}"]`).click();
    expect([302, 303]).toContain((await deleted).status());
  });

// Gives a setting of the installation another value in the console, where the
// stored one wins over the environment's.
export const setInConsole = (browser, name, value) =>
  inConsole(browser, async office => {
    await office.goto(`/super_admin/installation_configs?search=${encodeURIComponent(name)}`);
    const row = office.locator('tbody tr', { hasText: name });
    await expect(row).toHaveCount(1);
    const page = new URL(await row.locator('a[href$="/edit"]').getAttribute('href'), helpdeskUrl()).pathname;
    await office.goto(page);
    const saved = answered(office, page.replace(/\/edit$/, ''));
    await office.locator('input[name="installation_config[value]"]').fill(value);
    await office.locator('[data-form-actions] [type="submit"]').click();
    expect([302, 303]).toContain((await saved).status());
  });
