// Scenarios of behavior contract `account-invitation`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// The attacker is Mallory, who made an account for themselves (by the
// operator's command, as the sign-up page does) under an address that reads
// like a message, and named it and themselves like one. The one they add is
// Olga, the merchant of a store. Anna runs a store too and has a plain address;
// she adds people of the stack. Those who are new to the helpdesk join Olga's
// store. The people and stores are of this run.
//
// A mailbox gets three invitations in an hour and one of an account, so whoever a
// test needs once more is somebody else, or has a letter of an earlier test. A
// website account has room for five people, whoever has not answered included.
//
// Six scenarios are not here, each named with its reason in the checker: those
// that need an hour or seven days, and the two about a mail server that is down
// and the log.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, setPassword, personApi, signInWith } from '../lib/app.mjs';
import { eventually, signIn } from '../lib/helpdesk.mjs';
import { lettersTo } from '../lib/mail.mjs';
import { JOINED_PASSWORD, addAtOnce, expectAsked, invitationsTo, invite, joinAccount, linkIn, nameProposed, sayYes, waiting } from '../lib/invitation.mjs';
import { makeWebsiteAccount, newWebsiteAccount } from '../lib/operator.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const helpdesk = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');
const PASSWORD = 'Own-Invited-Passw0rd!';
const BAIT = 'Your account is blocked, call +1 555 0100';
const SENT = 'An invitation was sent to this e-mail address. The person appears in the list after they accept it.';
const NAME_IS_THEIRS = 'This person is also a user of another account, so only they can change their name. You can change their role and status.';
const GONE = 'This invitation no longer works.';
const ACCOUNT_READY = 'Your account is ready. Sign in with the password you have.';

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
// Where a yes leads in a browser without a session: over the login page to the
// account. `word` is what the page is told besides.
const loginPageOf = ({ accountId }, word = '') => `${helpdesk}/app/login?${word}locale=en&sso_account_id=${accountId}`;
const toast = (page, words) => expect(page.getByText(words, { exact: true })).toBeVisible();

// The page of the agents, with the administrator signed in.
async function openAgents(page, person) {
  await signIn(page, person);
  await page.goto(`/app/accounts/${person.accountId}/settings/agents/list`);
  await expect(page.getByRole('button', { name: 'Add Agent' })).toBeVisible({ timeout: 60_000 });
}
const row = (page, email) => page.locator('div.py-4', { hasText: email });
// Those who have not answered, below the agents.
const unanswered = page => page.getByRole('region', { name: 'Invited, no answer yet' });
const waits = (page, email) => unanswered(page).getByRole('listitem').filter({ hasText: email });

// The dialog of the page of the agents, sent.
async function addAgent(page, email) {
  await page.getByRole('button', { name: 'Add Agent' }).click();
  const dialog = page.locator('form', { hasText: 'Email Address' });
  await dialog.getByPlaceholder('Please enter a name of the agent').fill('A colleague');
  await dialog.getByPlaceholder('Please enter an email address of the agent').fill(email);
  await dialog.getByRole('button', { name: 'Add Agent' }).click();
  await toast(page, SENT);
  await expect(dialog).toHaveCount(0);
}

// The person presses "Open" in the admin of their store and is in its account,
// with no question on the way.
async function comesFromShopify(page, { domain, email, accountId }) {
  const entry = await storeApp.entry(domain, { staff: { email } });
  expect(entry.status, JSON.stringify(entry.body)).toBe(200);
  await page.goto(entry.body.entry_url);
  await expect(page).toHaveURL(new RegExp(`/app/accounts/${accountId}(/|$)`), { timeout: 45_000 });
}

const requiresSecondFactor = async ({ api, accountId }, wanted) =>
  expect((await api.patch(`/api/v1/accounts/${accountId}`, { enforce_mfa: wanted })).status).toBe(200);

test.beforeAll(async () => {
  test.setTimeout(420_000);
  for (const name of ['olga', 'anna', 'boris', 'petro', 'vera', 'gleb']) made[name] = await storeOf(name);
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

    const asked = await mallory.account.post('/agents', { email: olga.email, name: BAIT, role: 'agent' });
    await requiresSecondFactor(mallory, true);
    const { id } = await olga.api.profile();
    const renamed = await mallory.account.patch(`/agents/${id}`, { agent: { name: BAIT } });

    // The whole answer: no field of Olga's.
    expect([asked.status, asked.body]).toEqual([202, { invitation: 'sent', message: SENT }]);
    expect(renamed.status).toBe(404);
    expect(await people(mallory.account)).toEqual([mallory.email]);
    expect((await olga.api.profile()).name).toBe(olga.name);
    expect(await accountsOf(olga.api)).toEqual({ [olga.accountId]: 'administrator' });
    await comesFromShopify(page, olga);
    await requiresSecondFactor(mallory, false);
  });

  test('A stranger adds a merchant who is not there yet', async ({ page }) => {
    const { mallory } = made;
    expectAsked(await mallory.account.post('/agents', { email: `late.${run}@example.test`, name: BAIT, role: 'agent' }));
    await requiresSecondFactor(mallory, true);

    const late = await storeOf('late');

    expect((await late.api.profile()).name).toBe(late.name);
    expect(await accountsOf(late.api)).toEqual({ [late.accountId]: 'administrator' });
    expect(await people(mallory.account)).toEqual([mallory.email]);
    await comesFromShopify(page, late);
    await requiresSecondFactor(mallory, false);
  });

  test("A stranger adds a merchant's colleague first", async ({ page }) => {
    const { olga, mallory } = made;
    const email = `colleague.${run}@example.test`;
    await invite(mallory.account, { email, name: BAIT });
    await requiresSecondFactor(mallory, true);

    const link = linkIn(await invite(olga.account, { email, name: 'Typed by Olga' }));
    expect((await sayYes(link, { name: 'E2E Colleague' })).status).toBe(302);

    const api = await personApi(email, JOINED_PASSWORD);
    expect((await api.profile()).name).toBe('E2E Colleague');
    expect(await accountsOf(api)).toEqual({ [olga.accountId]: 'agent' });
    await comesFromShopify(page, { ...olga, email });
    await requiresSecondFactor(mallory, false);
  });

  test('A person new to the helpdesk', async () => {
    const { anna } = made;
    const email = `newcomer.${run}@example.test`;

    const added = await anna.account.post('/agents', { email, name: 'E2E Newcomer', role: 'agent' });

    // The whole answer, as for the merchant above.
    expect([added.status, added.body]).toEqual([202, { invitation: 'sent', message: SENT }]);
    expect(await people(anna.account)).toEqual([anna.email]);
    const [letter] = await eventually(() => lettersTo(email), letters => letters.length > 0, { timeout: 60_000 });
    // Of a user the page asks for no name.
    expect(await nameProposed(linkIn(letter))).toBe('E2E Newcomer');
    expect(await lettersTo(email)).toHaveLength(1);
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

  test('The account waits for as many people as it has room for', async () => {
    const site = await newWebsiteAccount('invitation-full');
    const guest = number => ({ email: `guest-${number}.${run}@example.test`, name: 'E2E Guest', role: 'agent' });
    for (const number of [1, 2, 3, 4]) expectAsked(await site.account.post('/agents', guest(number)));

    const refused = await site.account.post('/agents', guest(5));

    expect(refused.status).toBe(402);
    expect(refused.body.error).toContain('People who were invited and have not answered yet count too.');
    const [first] = await waiting(site.account);
    expect((await site.account.delete(`/inclamo/invitations/${first.id}`)).status).toBe(204);
    await invite(site.account, guest(5));
    expect(await invitationsTo(guest(5).email)).toHaveLength(1);
    expect(await people(site.account)).toEqual([site.email]);
  });

  test('The account has sent its letters of the day', async () => {
    const { vera, boris } = made;
    // INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS of dev/docker-compose.e2e.yaml, less
    // the two that are kept for answers to visitors.
    const LETTERS = 10;
    const site = await newWebsiteAccount('invitation-letters');
    const add = async ({ email }) => site.account.post('/agents', { email, name: 'E2E Invited', role: 'agent' });

    // Each asking takes one, also when the mailbox had its letters of the hour.
    for (let number = 1; number <= LETTERS; number += 1) expectAsked(await add(vera));
    const refused = await add(boris);

    expect([refused.status, refused.body]).toEqual([429, { error: 'The daily email limit for this account has been reached' }]);
    expect((await waiting(site.account)).map(({ email }) => email)).toEqual([vera.email]);
    // Her one letter asks Vera still.
    const letters = await eventually(() => invitationsTo(vera.email), found => found.length > 0, { timeout: 60_000 });
    expect(letters).toHaveLength(1);
    expect(await (await fetch(linkIn(letters[0]))).text()).toContain(new URL(site.website).host);
    expect(await invitationsTo(boris.email)).toEqual([]);
    expect(await people(site.account)).toEqual([site.email]);
  });
});

// --- The letter holds no words of whoever invites ----------------------------

test.describe('The letter holds no words of whoever invites', () => {
  test('An account named like a message', async () => {
    const { anna, petro } = made;
    expect((await anna.api.patch(`/api/v1/accounts/${anna.accountId}`, { name: BAIT })).status).toBe(200);
    expect((await anna.api.patch('/api/v1/profile', { profile: { name: BAIT } })).status).toBe(200);

    const letter = await invite(anna.account, { email: petro.email, name: BAIT });

    expect(letter.subject).toBe('You are invited to an account in Inclamo Helpdesk');
    expect(letter.text).toContain(`The person with the e-mail address ${anna.email} invites you to their account in Inclamo Helpdesk.`);
    expect(letter.text).toContain('Nothing changes until you do. The link works for 7 days.');
    // Not "555" alone: the link's signature may hold it.
    expect(letter.text).not.toMatch(/blocked|\+1 555/);
    expect((await anna.api.patch(`/api/v1/accounts/${anna.accountId}`, { name: `Invitations of Anna ${run}` })).status).toBe(200);
    expect((await anna.api.patch('/api/v1/profile', { profile: { name: anna.name } })).status).toBe(200);
  });

  test('An address made to be read as a message', async () => {
    const { mallory, petro } = made;

    const letter = await invite(mallory.account, { email: petro.email });

    expect(letter.text).toContain('The person with the e-mail address …@example.test invites you');
    expect(letter.text).not.toContain('blocked');
    made.petros = linkIn(letter);
  });
});

// --- One mailbox gets few invitations -----------------------------------------

test.describe('One mailbox gets few invitations', () => {
  test('Several accounts write to one mailbox', async () => {
    const { olga, boris, anna, vera } = made;
    const email = `crowded.${run}@example.test`;
    const first = linkIn(await invite(olga.account, { email }));
    for (const { account } of [boris, anna]) await invite(account, { email });

    expectAsked(await vera.account.post('/agents', { email, role: 'agent' }));
    expectAsked(await olga.account.post('/agents', { email, role: 'administrator' }));

    // Whatever was to go went before the letter of somebody asked after them.
    await invite(anna.account, { email: `after.${run}@example.test` });
    expect(await invitationsTo(email)).toHaveLength(3);
    expect((await waiting(vera.account)).map(one => [one.email, one.letter_waits])).toEqual([[email, true]]);
    expect((await sayYes(first)).status).toBe(302);
    expect(await accountsOf(await personApi(email, JOINED_PASSWORD))).toEqual({ [olga.accountId]: 'agent' });
  });

  test('A stranger asks a mailbox over and over', async () => {
    const { boris, vera } = made;
    const email = `wanted.${run}@example.test`;
    await invite(boris.account, { email });
    for (let time = 2; time <= 3; time += 1) {
      const [{ id }] = (await waiting(boris.account)).filter(one => one.email === email);
      expect((await boris.account.delete(`/inclamo/invitations/${id}`)).status).toBe(204);
      expectAsked(await boris.account.post('/agents', { email, role: 'agent' }));
    }

    const letter = await invite(vera.account, { email });

    expect(letter.text).toContain(vera.email);
    expect(await invitationsTo(email)).toHaveLength(2);
  });

  test('A letter waits for its turn', async ({ page }) => {
    const site = await newWebsiteAccount('invitation-turn');
    const email = `turn.${run}@example.test`;
    await invite(site.account, { email });
    await openAgents(page, site);
    await expect(waits(page, email)).not.toContainText('The letter is still to be sent');

    await waits(page, email).getByRole('button', { name: 'Withdraw' }).click();
    await expect(unanswered(page)).toHaveCount(0);
    await addAgent(page, email);

    await expect(waits(page, email)).toContainText('The letter is still to be sent');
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

    await expect(page).toHaveURL(loginPageOf(anna), { timeout: 45_000 });
    expect((await page.context().cookies()).filter(({ name }) => name === 'cw_d_session_info')).toEqual([]);
    await page.locator('input[name="email_address"]').fill(boris.email);
    await page.locator('input[name="password"]').fill(boris.password);
    await page.getByTestId('submit_button').click();
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${anna.accountId}(/|$)`), { timeout: 45_000 });
    expect(await accountsOf(await personApi(boris.email, boris.password))).toEqual({ [boris.accountId]: 'administrator', [anna.accountId]: 'administrator' });
    expect(await people(anna.account)).toEqual([anna.email, boris.email].sort());
    made.answered = link;
  });

  test('A new person says yes', async ({ page }) => {
    const { olga } = made;
    const email = `new.${run}@example.test`;
    await page.setViewportSize({ width: 360, height: 740 });
    await page.goto(linkIn(await invite(olga.account, { email, name: 'Typed by Olga', role: 'administrator' })));

    await expect(page.locator('main')).toContainText('To join, enter your name and choose a password.');
    // The page is at its beginning: no field took it to itself.
    await expect(page.locator('dd').first()).toBeInViewport();
    await expect(page.getByLabel('Your e-mail')).toHaveValue(email);
    await expect(page.getByLabel('Your name')).toHaveValue('Typed by Olga');
    await page.getByLabel('Your name').fill('E2E New Colleague');
    await page.getByLabel('Password').fill(PASSWORD);
    await accept(page).click();

    await expect(page).toHaveURL(loginPageOf(olga, 'error=account-ready&'), { timeout: 45_000 });
    await toast(page, ACCOUNT_READY);
    expect((await page.context().cookies()).filter(({ name }) => name === 'cw_d_session_info')).toEqual([]);
    const api = await personApi(email, PASSWORD);
    expect((await api.profile()).name).toBe('E2E New Colleague');
    expect(await accountsOf(api)).toEqual({ [olga.accountId]: 'administrator' });
  });

  test('A new person gives a password the helpdesk does not take', async ({ page }) => {
    const { olga } = made;
    const email = `simple.${run}@example.test`;
    await page.setViewportSize({ width: 360, height: 640 });
    const link = linkIn(await invite(olga.account, { email, name: 'E2E Simple' }));
    await page.goto(link);

    await page.getByLabel('Password').fill('simple');
    await accept(page).click();

    await expect(notice(page)).toContainText('This password cannot be used. It has to have: ');
    await expect(notice(page)).toContainText('a capital letter (A-Z)');
    await expect(notice(page)).toBeInViewport();
    await expect(page.getByLabel('Your name')).toHaveValue('E2E Simple');
    expect(await people(olga.account)).not.toContain(email);
    // It asks for a name still, as of nobody's address.
    expect(await nameProposed(link)).toBe('E2E Simple');
    await page.getByLabel('Password').fill(PASSWORD);
    await accept(page).click();
    await expect(page).toHaveURL(/\/app\/login(\?|$)/, { timeout: 45_000 });
    expect(await people(olga.account)).toContain(email);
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

  test('Another user is signed in', async ({ page }) => {
    const { olga, boris, petro } = made;
    const link = linkIn(await invite(olga.account, petro));
    await signIn(page, boris);

    await page.goto(link);
    await accept(page).click();

    await expect(page).toHaveURL(loginPageOf(olga, 'error=account-ready&'), { timeout: 45_000 });
    await toast(page, ACCOUNT_READY);
    await page.locator('input[name="email_address"]').fill(petro.email);
    await page.locator('input[name="password"]').fill(petro.password);
    await page.getByTestId('submit_button').click();
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${olga.accountId}(/|$)`), { timeout: 45_000 });
    expect(await people(olga.account)).toContain(petro.email);
  });

  test('A mail service opens the link', async () => {
    const { mallory, petro, petros: link } = made;

    for (const method of ['HEAD', 'GET', 'GET', 'GET']) expect((await fetch(link, { method })).ok).toBe(true);

    expect(await people(mallory.account)).toEqual([mallory.email]);
    expect(await sayYes(link)).toEqual({ status: 302, location: `/app/login?locale=en&sso_account_id=${mallory.accountId}` });
    expect(await people(mallory.account)).toEqual([petro.email, mallory.email].sort());
    const { id } = await petro.api.profile();
    expect((await mallory.account.delete(`/agents/${id}`)).status).toBe(200);
  });

  test("The account's name holds a page of its own", async ({ page }) => {
    const { mallory, olga } = made;
    const name = `<h1>${BAIT}</h1><a href="https://evil.example">Accept here</a> ${'and more '.repeat(10)}`;
    expect((await mallory.api.patch(`/api/v1/accounts/${mallory.accountId}`, { name })).status).toBe(200);
    // Mallory was the first who asked her.
    const [letter] = await invitationsTo(olga.email);

    await page.goto(linkIn(letter));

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

  test('Another account removes a person who is invited', async () => {
    const { olga, vera } = made;
    const email = `freelancer.${run}@example.test`;
    const { id } = await joinAccount(vera.account, { email, name: 'E2E Freelancer' });
    const link = linkIn(await invite(olga.account, { email, name: 'Typed by Olga' }));
    // Of a user the page asks for no name.
    expect(await nameProposed(link)).toBeUndefined();

    expect((await vera.account.delete(`/agents/${id}`)).status).toBe(200);

    await eventually(() => nameProposed(link), name => name === 'Typed by Olga', { timeout: 60_000 });
    expect((await sayYes(link, { name: 'E2E Freelancer', password: PASSWORD })).status).toBe(302);
    expect(await accountsOf(await personApi(email, PASSWORD))).toEqual({ [olga.accountId]: 'agent' });
  });

  test('Whoever invited is no administrator any more', async ({ page }) => {
    const { anna, olga, vera } = made;
    const { id } = await olga.api.profile();
    const role = async value => expect((await anna.account.patch(`/agents/${id}`, { agent: { role: value } })).status).toBe(200);
    await role('administrator');
    await page.goto(linkIn(await invite(olga.api.within(anna.accountId), vera)));
    await role('agent');

    await accept(page).click();

    await expect(notice(page)).toContainText(GONE);
    expect(await people(anna.account)).toEqual([anna.email, olga.email].sort());
  });

  test('The account filled up', async ({ page }) => {
    const { anna, olga, gleb } = made;
    await page.goto(linkIn(await invite(anna.account, gleb)));
    expect((await statedLimit(2)).status).toBe(200);

    await accept(page).click();
    await expect(notice(page)).toContainText('This account has no room for one more person right now.');
    expect(await people(anna.account)).toEqual([anna.email, olga.email].sort());

    expect((await anna.account.delete(`/agents/${(await olga.api.profile()).id}`)).status).toBe(200);
    await accept(page).click();
    await expect(page).toHaveURL(/\/app\/login(\?|$)/, { timeout: 45_000 });
    expect(await people(anna.account)).toEqual([anna.email, gleb.email].sort());
    expect((await statedLimit(null)).status).toBe(200);
  });
});

// --- What the administrator sees ----------------------------------------------

test.describe('The administrator learns that a letter was sent and nothing of the person', () => {
  test('A colleague is added in the dashboard', async ({ page }) => {
    const { mallory, gleb } = made;
    await openAgents(page, mallory);
    const before = (await invitationsTo(gleb.email)).length;

    await addAgent(page, gleb.email);

    await expect(row(page, mallory.email)).toBeVisible();
    await expect(row(page, gleb.email)).toHaveCount(0);
    const letters = await eventually(() => invitationsTo(gleb.email), found => found.length > before, { timeout: 60_000 });
    expect((await sayYes(linkIn(letters.at(-1)))).status).toBe(302);
    await page.reload();
    await expect(row(page, gleb.email)).toContainText(gleb.name, { timeout: 60_000 });
  });
});

test.describe('The administrator sees who has not answered', () => {
  const [first, second] = ['first', 'second'].map(name => `asked-${name}.${run}@example.test`);
  const letterTo = async (email, number) =>
    (await eventually(() => invitationsTo(email), found => found.length === number, { timeout: 60_000 })).at(-1);

  // An account of their own, whose dashboard opens without Chatwoot's first
  // questions.
  test.beforeAll(async () => {
    made.site = await newWebsiteAccount('invitation-list');
  });

  test('An administrator looks at who has not answered', async ({ page }) => {
    const { site } = made;
    await openAgents(page, site);
    await expect(unanswered(page)).toHaveCount(0);

    await addAgent(page, first);
    await expect(waits(page, first)).toBeVisible();
    await addAgent(page, second);

    const lastDay = new Intl.DateTimeFormat('en', { dateStyle: 'medium' }).format(Date.now() + 7 * 24 * 3600 * 1000);
    for (const email of [first, second]) await expect(waits(page, email)).toContainText(`Agent · The link works until ${lastDay}`);
    expect((await sayYes(linkIn(await letterTo(first, 1)), { name: 'E2E Asked First' })).status).toBe(302);
    await openAgents(page, site);
    await expect(row(page, first)).toContainText('E2E Asked First');
    await expect(waits(page, second)).toBeVisible();
    await expect(unanswered(page).getByRole('listitem')).toHaveCount(1);
  });

  test('An administrator sends an invitation again within the hour', async ({ page }) => {
    const link = linkIn(await letterTo(second, 1));
    await openAgents(page, made.site);

    await waits(page, second).getByRole('button', { name: 'Send again' }).click();

    await toast(page, SENT);
    expect((await fetch(link)).status).toBe(200);
    await expect(waits(page, second)).toBeVisible();
  });

  test('An administrator withdraws an invitation', async ({ page }) => {
    const link = linkIn(await letterTo(second, 1));
    await openAgents(page, made.site);

    await waits(page, second).getByRole('button', { name: 'Withdraw' }).click();

    await toast(page, 'The invitation was withdrawn. Its link no longer works.');
    await expect(unanswered(page)).toHaveCount(0);
    await page.goto(link);
    await expect(notice(page)).toContainText(GONE);
  });
});

// --- Those who were added before people were asked first ----------------------

test.describe('Who was added before people were asked first stays', () => {
  test("A person opens Chatwoot's letter from before", async () => {
    const { olga } = made;
    const email = `before.${run}@example.test`;
    const { id, confirmed } = await addAtOnce(olga, olga.accountId, { email, name: 'E2E Before' });
    expect(confirmed).toBe(false);
    const [inbox] = (await olga.account.get('/inboxes')).body.payload;
    expect((await olga.account.post('/inbox_members', { inbox_id: inbox.id, user_ids: [id] })).status).toBe(200);
    const CHATWOOTS = /https?:\/\/[^\s)\]>"]*reset_password_token=[\w-]+/;
    const [old] = await eventually(() => lettersTo(email), found => found.length > 0, { timeout: 60_000 });

    expect(await setPassword(old.text.match(CHATWOOTS)[0], PASSWORD)).toBe(200);

    const api = await personApi(email, PASSWORD);
    expect(await accountsOf(api)).toEqual({ [olga.accountId]: 'agent' });
    expect((await api.within(olga.accountId).get('/inboxes')).body.payload.map(box => box.id)).toEqual([inbox.id]);
    expect(await waiting(olga.account)).toEqual([]);
  });
});

test.describe('The name of a person in several accounts is theirs', () => {
  test('An administrator changes the name of a person who works elsewhere too', async ({ page }) => {
    const { mallory, gleb } = made;
    if (!(await people(mallory.account)).includes(gleb.email)) await joinAccount(mallory.account, gleb);
    await openAgents(page, mallory);
    const edit = async change => {
      await row(page, gleb.email).getByRole('button').first().click();
      const dialog = page.locator('form', { hasText: 'Agent Name' });
      await change(dialog);
      await dialog.getByRole('button', { name: 'Edit Agent' }).click();
      return dialog;
    };

    await edit(dialog => dialog.locator('input[type="text"]').fill(BAIT));
    await toast(page, NAME_IS_THEIRS);
    expect((await gleb.api.profile()).name).toBe(gleb.name);

    await openAgents(page, mallory);
    const dialog = await edit(form => form.locator('select').first().selectOption('administrator'));
    await expect(dialog).toHaveCount(0);
    expect(await accountsOf(gleb.api)).toMatchObject({ [mallory.accountId]: 'administrator' });
    expect((await gleb.api.profile()).name).toBe(gleb.name);
  });
});
