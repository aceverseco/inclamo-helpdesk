// Scenarios of behavior contract `account-invitation`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// The attacker is Mallory, who made an account for themselves (by the
// operator's command, as the sign-up page does) under an address that reads
// like a message, and named it and themselves like one. The one they add is
// Olga, the merchant of a store. Anna runs a store too and has a plain address;
// she adds people of the stack. The people and stores are of this run.
//
// Three scenarios are not here, each named with its reason in the checker: the
// one of seven days, and the two about a mail server that is down and the log.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, setPassword, personApi, signInWith } from '../lib/app.mjs';
import { eventually, signIn } from '../lib/helpdesk.mjs';
import { lettersTo } from '../lib/mail.mjs';
import { invite, sayYes, joinAccount, linkIn } from '../lib/invitation.mjs';
import { makeWebsiteAccount, newWebsiteAccount } from '../lib/operator.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const helpdesk = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');
const PASSWORD = 'Own-Invited-Passw0rd!';
const BAIT = 'Your account is blocked, call +1 555 0100';
const SENT = 'An invitation was sent to this e-mail address. The person appears in the list after they accept it.';
const NAME_IS_THEIRS = 'This person is also a user of another account, so only they can change their name. You can change their role and status.';
const GONE = 'This invitation no longer works.';

// What the tests learn on the way and later ones use.
const made = {};

test.describe.configure({ mode: 'serial', timeout: 180_000 });

// --- helpers of this file ---------------------------------------------------

// A store with its account, and its merchant, who set a password: { domain,
// email, password, accountId, api, account }.
async function storeOf(name) {
  const domain = `e2e-${run}-invitation-${name}.myshopify.com`;
  const admin = { email: `${name}.${run}@example.test`, name: `E2E ${name}` };
  const answer = await storeApp.provision(domain, { shop: { name: `Invitations ${name} ${run}` }, admin });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, PASSWORD)).toBe(200);
  const api = await personApi(admin.email, PASSWORD);
  return { ...admin, domain, password: PASSWORD, accountId: answer.body.account_id, api, account: api.within(answer.body.account_id) };
}

// Anna's store, whose limit of users the store app states.
const statedLimit = userLimit =>
  storeApp.provision(made.anna.domain, {
    body: {
      contract: 2,
      shop: { domain: made.anna.domain, name: 'Invitations', locale: 'en', timezone: 'Etc/UTC' },
      admin: { email: made.anna.email, name: made.anna.name, email_verified: true },
      userLimit,
      password_setup: false,
    },
  });

const people = async account => (await account.get('/agents')).body.map(member => member.email).sort();
const accountsOf = async api => Object.fromEntries((await api.accounts()).map(account => [account.id, account.role]));
const notice = page => page.locator('#invitation-notice');
const accept = page => page.getByRole('button', { name: 'Accept the invitation' });
const toast = (page, words) => expect(page.getByText(words, { exact: true })).toBeVisible();

// The page of the agents, with the administrator signed in.
async function openAgents(page, person) {
  await signIn(page, person);
  await page.goto(`/app/accounts/${person.accountId}/settings/agents/list`);
  await expect(page.getByRole('button', { name: 'Add Agent' })).toBeVisible({ timeout: 60_000 });
}
const row = (page, email) => page.locator('div.py-4', { hasText: email });

test.beforeAll(async () => {
  test.setTimeout(300_000);
  Object.assign(made, { olga: await storeOf('olga'), anna: await storeOf('anna'), boris: await storeOf('boris') });
  const email = `your.account.is.blocked.${run}@example.test`;
  const answer = await makeWebsiteAccount({ email, website: `e2e-${run}-mallory.example`, language: 'en' });
  expect(answer.status, answer.stderr).toBe(0);
  expect(await setPassword(answer.link, PASSWORD)).toBe(200);
  const api = await personApi(email, PASSWORD);
  made.mallory = { email, password: PASSWORD, accountId: answer.accountId, api, account: api.within(answer.accountId) };
});

// --- Nobody joins an account without their own yes ---------------------------

test.describe('Nobody joins an account without their own yes', () => {
  test('A stranger adds a merchant', async ({ page }) => {
    const { olga, mallory } = made;

    const secondFactor = async wanted =>
      expect((await mallory.api.patch(`/api/v1/accounts/${mallory.accountId}`, { enforce_mfa: wanted })).status).toBe(200);

    const asked = await mallory.account.post('/agents', { email: olga.email, name: BAIT, role: 'agent' });
    await secondFactor(true);
    const { id } = await olga.api.profile();
    const renamed = await mallory.account.patch(`/agents/${id}`, { agent: { name: BAIT } });

    // The whole answer: no field of Olga's.
    expect([asked.status, asked.body]).toEqual([202, { invitation: 'sent', message: SENT }]);
    expect(renamed.status).toBe(404);
    expect(await people(mallory.account)).toEqual([mallory.email]);
    expect((await olga.api.profile()).name).toBe(olga.name);
    expect(await accountsOf(olga.api)).toEqual({ [olga.accountId]: 'administrator' });
    const entry = await storeApp.entry(olga.domain, { staff: { email: olga.email } });
    expect(entry.status, JSON.stringify(entry.body)).toBe(200);
    await page.goto(entry.body.entry_url);
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${olga.accountId}(/|$)`), { timeout: 45_000 });
    await secondFactor(false);
  });

  test('A person new to the helpdesk', async () => {
    const { anna } = made;
    const email = `newcomer.${run}@example.test`;

    const added = await anna.account.post('/agents', { email, name: 'E2E Newcomer', role: 'agent' });

    expect([added.status, added.body.email, added.body.confirmed]).toEqual([200, email, false]);
    expect(await people(anna.account)).toContain(email);
    const [letter] = await eventually(() => lettersTo(email), letters => letters.length > 0, { timeout: 60_000 });
    expect(letter.text).not.toContain('/inclamo/invitation');
    expect((await anna.account.delete(`/agents/${added.body.id}`)).status).toBe(200);
  });

  test('An installation without the store app', async () => {
    const { olga, anna } = made;
    // The same accounts and people, served by the process without the secret.
    const { headers } = await signInWith(anna.email, anna.password);
    const call = (method, path, body) =>
      fetch(`${unprovisionedUrl()}/api/v1/accounts/${anna.accountId}${path}`, {
        method,
        headers: { ...headers, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
      });

    const added = await call('POST', '/agents', { email: olga.email, name: 'E2E Olga', role: 'agent' });

    expect(added.status).toBe(200);
    const { id, confirmed } = await added.json();
    expect(confirmed).toBe(true);
    expect(await people(anna.account)).toContain(olga.email);
    expect((await call('DELETE', `/agents/${id}`)).status).toBe(200);
    expect(await accountsOf(olga.api)).toEqual({ [olga.accountId]: 'administrator' });
  });

  test('The account has sent its letters of the day', async () => {
    const { olga, boris } = made;
    // INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS of dev/docker-compose.e2e.yaml, less
    // the two that are kept for answers to visitors.
    const LETTERS = 10;
    const site = await newWebsiteAccount('invitation-letters');
    const add = async ({ email }) => site.account.post('/agents', { email, name: 'E2E Invited', role: 'agent' });
    const asked = async ({ email }) => (await lettersTo(email)).filter(({ text }) => text.includes('/inclamo/invitation/')).map(linkIn);
    const before = await asked(boris);

    const statuses = [];
    for (let number = 1; number <= LETTERS; number += 1) statuses.push((await add(olga)).status);
    expect(statuses).toEqual(Array(LETTERS).fill(202));
    const refused = await add(boris);

    expect([refused.status, refused.body]).toEqual([429, { error: 'The daily email limit for this account has been reached' }]);
    // The last of them asks Olga still.
    const pages = async () => Promise.all((await asked(olga)).map(async link => (await fetch(link)).text()));
    await expect.poll(async () => (await pages()).some(page => page.includes(new URL(site.website).host)), { timeout: 60_000 }).toBe(true);
    expect(await asked(boris)).toEqual(before);
    expect(await people(site.account)).toEqual([site.email]);
  });
});

// --- The letter holds no words of whoever invites ----------------------------

test.describe('The letter holds no words of whoever invites', () => {
  test('An account named like a message', async () => {
    const { anna, boris } = made;
    expect((await anna.api.patch(`/api/v1/accounts/${anna.accountId}`, { name: BAIT })).status).toBe(200);
    expect((await anna.api.patch('/api/v1/profile', { profile: { name: BAIT } })).status).toBe(200);

    const letter = await invite(anna.account, { email: boris.email, name: BAIT });

    expect(letter.subject).toBe('You are invited to an account in Inclamo Helpdesk');
    expect(letter.text).toContain(`The person with the e-mail address ${anna.email} invites you to their account in Inclamo Helpdesk.`);
    expect(letter.text).toContain('Nothing changes until you do. The link works for 7 days.');
    expect(letter.text).not.toMatch(/blocked|555/);
    expect((await anna.api.patch(`/api/v1/accounts/${anna.accountId}`, { name: `Invitations of Anna ${run}` })).status).toBe(200);
    expect((await anna.api.patch('/api/v1/profile', { profile: { name: anna.name } })).status).toBe(200);
  });

  test('An address made to be read as a message', async () => {
    const { mallory, boris } = made;

    const letter = await invite(mallory.account, { email: boris.email });

    expect(letter.text).toContain('The person with the e-mail address …@example.test invites you');
    expect(letter.text).not.toContain('blocked');
  });
});

// --- The page asks, and the press of its button is the yes --------------------

test.describe('The page asks, and the press of its button is the yes', () => {
  test('A person says yes', async ({ page }) => {
    const { anna, boris } = made;
    const link = linkIn(await invite(anna.account, { email: boris.email, role: 'administrator' }));
    expect(link.startsWith(`${helpdesk}/inclamo/invitation/`)).toBe(true);

    await page.goto(link);
    await expect(page.getByRole('heading', { name: 'Invitation to an account' })).toBeVisible();
    await expect(page.locator('dd')).toHaveText([`Invitations of Anna ${run}`, anna.email, 'Administrator']);
    await expect(page.locator('main')).toContainText('The account may require you to sign in with a second factor');
    await accept(page).click();

    await expect(page).toHaveURL(/\/app\/login(\?|$)/, { timeout: 45_000 });
    expect((await page.context().cookies()).filter(({ name }) => name === 'cw_d_session_info')).toEqual([]);
    expect(await accountsOf(await personApi(boris.email, boris.password))).toEqual({ [boris.accountId]: 'administrator', [anna.accountId]: 'administrator' });
    expect(await people(anna.account)).toEqual([anna.email, boris.email].sort());
    made.answered = link;
  });

  test('A person who is signed in', async ({ page }) => {
    const { anna, olga } = made;
    const link = linkIn(await invite(anna.account, olga));
    await signIn(page, olga);

    await page.goto(link);
    await accept(page).click();

    await expect(page).toHaveURL(new RegExp(`/app/accounts/${anna.accountId}(/|$)`), { timeout: 45_000 });
    expect(await olga.api.opens(anna.accountId)).toBe(200);
  });

  test('A mail service opens the link', async () => {
    const { mallory, boris } = made;
    const link = linkIn(await invite(mallory.account, boris));

    for (const method of ['HEAD', 'GET', 'GET', 'GET']) expect((await fetch(link, { method })).ok).toBe(true);

    expect(await people(mallory.account)).toEqual([mallory.email]);
    expect(await sayYes(link)).toEqual({ status: 302, location: expect.stringContaining(`/app/accounts/${mallory.accountId}/`) });
    expect(await people(mallory.account)).toEqual([boris.email, mallory.email].sort());
    const { id } = await boris.api.profile();
    expect((await mallory.account.delete(`/agents/${id}`)).status).toBe(200);
  });

  test("The account's name holds a page of its own", async ({ page }) => {
    const { mallory, olga } = made;
    const name = `<h1>${BAIT}</h1><a href="https://evil.example">Accept here</a> ${'and more '.repeat(10)}`;
    expect((await mallory.api.patch(`/api/v1/accounts/${mallory.accountId}`, { name })).status).toBe(200);
    const link = linkIn(await invite(mallory.account, olga));

    await page.goto(link);

    await expect(page.locator('dd').first()).toHaveText(`${name.slice(0, 57)}...`);
    await expect(page.locator('dd').nth(1)).toHaveText(mallory.email);
    await expect(page.locator('h1')).toHaveCount(1);
    await expect(page.locator('main a')).toHaveCount(0);
  });
});

// --- An invitation works once, for a while, and only while it stands ----------

test.describe('An invitation works once, for a while, and only while it stands', () => {
  test('An administrator removes a person who said yes', async ({ page }) => {
    const { anna, boris } = made;
    const { id } = await boris.api.profile();
    expect((await anna.account.delete(`/agents/${id}`)).status).toBe(200);

    await page.goto(made.answered);

    await expect(notice(page)).toContainText(GONE);
    await expect(accept(page)).toHaveCount(0);
    expect(await accountsOf(boris.api)).toEqual({ [boris.accountId]: 'administrator' });
  });

  test('Whoever invited is no administrator any more', async ({ page }) => {
    const { anna, olga, boris } = made;
    const { id } = await olga.api.profile();
    const role = async value => expect((await anna.account.patch(`/agents/${id}`, { agent: { role: value } })).status).toBe(200);
    await role('administrator');
    await page.goto(linkIn(await invite(olga.api.within(anna.accountId), boris)));
    await role('agent');

    await accept(page).click();

    await expect(notice(page)).toContainText(GONE);
    expect(await people(anna.account)).toEqual([anna.email, olga.email].sort());
  });

  test('The account filled up', async ({ page }) => {
    const { anna, olga, boris } = made;
    await page.goto(linkIn(await invite(anna.account, boris)));
    expect((await statedLimit(2)).status).toBe(200);

    await accept(page).click();
    await expect(notice(page)).toContainText('This account has no room for one more person right now.');
    expect(await people(anna.account)).toEqual([anna.email, olga.email].sort());

    expect((await anna.account.delete(`/agents/${(await olga.api.profile()).id}`)).status).toBe(200);
    await accept(page).click();
    await expect(page).toHaveURL(/\/app\/login(\?|$)/, { timeout: 45_000 });
    expect(await people(anna.account)).toEqual([anna.email, boris.email].sort());
    expect((await statedLimit(null)).status).toBe(200);
  });

  test('The same person is invited again', async () => {
    const { anna, olga } = made;
    const first = linkIn(await invite(anna.account, olga));
    const second = linkIn(await invite(anna.account, { ...olga, role: 'administrator' }));

    expect((await fetch(first)).status).toBe(410);
    expect((await sayYes(second)).status).toBe(302);
    expect((await accountsOf(olga.api))[anna.accountId]).toBe('administrator');
  });
});

// --- What the administrator sees ----------------------------------------------

test.describe('The administrator learns that a letter was sent and nothing of the person', () => {
  test('A colleague is added in the dashboard', async ({ page }) => {
    const { mallory, boris } = made;
    await openAgents(page, mallory);

    await page.getByRole('button', { name: 'Add Agent' }).click();
    const dialog = page.locator('form', { hasText: 'Email Address' });
    await dialog.getByPlaceholder('Please enter a name of the agent').fill('A colleague');
    await dialog.getByPlaceholder('Please enter an email address of the agent').fill(boris.email);
    const before = (await lettersTo(boris.email)).length;
    await dialog.getByRole('button', { name: 'Add Agent' }).click();

    await toast(page, SENT);
    await expect(dialog).toHaveCount(0);
    await expect(row(page, mallory.email)).toBeVisible();
    await expect(row(page, boris.email)).toHaveCount(0);
    const letters = await eventually(() => lettersTo(boris.email), found => found.length > before, { timeout: 60_000 });
    expect((await sayYes(linkIn(letters.at(-1)))).status).toBe(302);
    await page.reload();
    await expect(row(page, boris.email)).toContainText(boris.name, { timeout: 60_000 });
  });
});

test.describe('The name of a person in several accounts is theirs', () => {
  test('An administrator changes the name of a person who works elsewhere too', async ({ page }) => {
    const { mallory, boris } = made;
    if (!(await people(mallory.account)).includes(boris.email)) await joinAccount(mallory.account, boris);
    await openAgents(page, mallory);
    const edit = async change => {
      await row(page, boris.email).getByRole('button').first().click();
      const dialog = page.locator('form', { hasText: 'Agent Name' });
      await change(dialog);
      await dialog.getByRole('button', { name: 'Edit Agent' }).click();
      return dialog;
    };

    await edit(dialog => dialog.locator('input[type="text"]').fill(BAIT));
    await toast(page, NAME_IS_THEIRS);
    expect((await boris.api.profile()).name).toBe(boris.name);

    await openAgents(page, mallory);
    const dialog = await edit(form => form.locator('select').first().selectOption('administrator'));
    await expect(dialog).toHaveCount(0);
    expect(await accountsOf(boris.api)).toMatchObject({ [mallory.accountId]: 'administrator' });
    expect((await boris.api.profile()).name).toBe(boris.name);
  });
});
