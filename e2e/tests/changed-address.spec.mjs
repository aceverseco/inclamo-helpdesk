// Scenarios of behavior contract `changed-address`, grouped by requirement. Each
// test is named after its scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// Everybody here is the merchant of a store of their own, made by the store app
// and of this run, except the one a store is made for in the second test: nobody
// in the helpdesk has their address before.
import { test, expect } from '@playwright/test';
import { storeApp, setPassword, personApi, signInWith, openLetter } from '../lib/app.mjs';
import { signedIn, sessionOf, roles } from '../lib/google.mjs';
import { eventually, signIn } from '../lib/helpdesk.mjs';
import { lettersTo } from '../lib/mail.mjs';
import { deleteInConsole } from '../lib/operator.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
// A worker started again after a failure makes people of its own.
const once = Date.now().toString(36);
const helpdesk = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');
const PASSWORD = 'Own-Address-Passw0rd!';
const SIGN_IN_FIRST =
  'Was it you who asked to change your email address? Sign in with the address you have used until now, and open the link from the email again in the same browser.';
const UNTIL_THEN = 'Open its link in this browser to finish the change. Until then your old address works.';
const NOT_YOU = 'You did not ask for it? Close this page. Nothing changes.';
const TOO_MANY = 'Too many emails were sent to this address within the last hour. Try again in an hour.';
const NO_ACCOUNT = 'You are in no account now, so your email address cannot be changed. Create an account or join one first.';

test.describe.configure({ mode: 'serial', timeout: 180_000 });

// --- helpers of this file ---------------------------------------------------

const address = name => `${name}.${run}.${once}@example.test`;

// A store with its account, and its merchant, who set a password: { email,
// name, password, accountId, shop, api }.
async function storeOf(name, admin = { email: address(name), name: `E2E ${name}` }) {
  const shop = `Addresses ${name} ${run} ${once}`;
  const answer = await storeApp.provision(`e2e-${run}-${once}-address-${name}.myshopify.com`, { shop: { name: shop }, admin });
  expect(answer.status, JSON.stringify(answer.body)).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, PASSWORD)).toBe(200);
  const accountId = answer.body.account_id;
  const api = await personApi(admin.email, PASSWORD);
  // Chatwoot asks a new account for its details before it shows the dashboard.
  expect((await api.within(accountId).patch('/onboarding', { onboarding_step: 'account_details' })).status).toBe(200);
  return { ...admin, shop, password: PASSWORD, accountId, api };
}

const askFor = (person, email) => person.api.patch('/api/v1/profile', { profile: { email } });
const emailOf = async person => (await person.api.profile()).email;

const LINK = /https?:\/\/[^\s)\]>"]*confirmation_token=[\w-]+/;
const letterTo = async email => (await eventually(() => lettersTo(email), letters => letters.some(({ text }) => LINK.test(text)), { timeout: 60_000 })).at(-1);
const linkFor = async email => (await letterTo(email)).text.match(LINK)[0];

// What the link shows where the person who asked is not signed in.
async function expectWords(page) {
  await expect(page.getByRole('heading', { name: 'A new email address' })).toBeVisible();
  await expect(page.getByText(SIGN_IN_FIRST)).toBeVisible();
  await expect(page.getByText(NOT_YOU)).toBeVisible();
}

// --- A changed address takes effect where its person is signed in ------------

test.describe('A changed address takes effect where its person is signed in', () => {
  test('A person changes their address', async ({ page, browser }) => {
    const anna = await storeOf('anna');
    const wanted = address('anna.new');
    await signIn(page, anna);
    await page.goto(`/app/accounts/${anna.accountId}/profile/settings`);
    const field = page.getByLabel('Your email address');
    await expect(field).toHaveValue(anna.email, { timeout: 45_000 });
    await field.fill(wanted);
    await page.getByRole('button', { name: 'Update Profile' }).click();
    await expect(page.getByText(`We sent an email to ${wanted}. ${UNTIL_THEN}`)).toBeVisible();
    await expect(field).toHaveValue(anna.email);

    const link = await linkFor(wanted);
    const phone = await browser.newPage();
    await phone.goto(link);
    await expectWords(phone);
    await phone.getByRole('link', { name: 'Go to the sign-in page' }).click();
    await expect(phone).toHaveURL(/\/app\/login/, { timeout: 45_000 });
    await phone.close();
    expect((await signInWith(wanted, PASSWORD)).status).toBe(401);
    expect((await signedIn(page, anna.accountId, helpdesk)).email).toBe(anna.email);

    await page.goto(link);
    await expect(page).not.toHaveURL(/confirmation/, { timeout: 45_000 });
    expect(await signedIn(page, anna.accountId, helpdesk)).toMatchObject({ email: wanted, name: anna.name });
    expect((await signInWith(wanted, PASSWORD)).status).toBe(200);
    expect((await signInWith(anna.email, PASSWORD)).status).toBe(401);
  });

  test('The owner of the address asked for nothing', async ({ page }) => {
    const mallory = await storeOf('mallory');
    const olga = { email: address('olga'), name: 'E2E olga' };
    expect((await askFor(mallory, olga.email)).status).toBe(200);
    const link = await linkFor(olga.email);

    // A mail scanner, the page's own request without its person, and Olga.
    for (const method of ['HEAD', 'GET']) expect((await fetch(link, { method })).status).toBe(200);
    expect(await openLetter(new URL(link).searchParams.get('confirmation_token'))).toBe(422);
    await page.goto(link);
    await expectWords(page);
    expect(await sessionOf(page, helpdesk)).toBeNull();

    const store = await storeOf('olga', olga);
    expect(roles(await store.api.profile())).toEqual([[store.accountId, 'administrator']]);
    expect((await store.api.members(store.accountId)).map(member => member.email)).toEqual([olga.email]);
    const profile = await mallory.api.profile();
    expect(profile.email).toBe(mallory.email);
    expect(roles(profile)).toEqual([[mallory.accountId, 'administrator']]);
  });

  test('Somebody else is signed in', async ({ page }) => {
    const [boris, vera] = [await storeOf('boris'), await storeOf('vera')];
    const wanted = address('boris.new');
    expect((await askFor(boris, wanted)).status).toBe(200);
    const link = await linkFor(wanted);

    await signIn(page, vera);
    await page.goto(link);
    await expectWords(page);
    expect([await emailOf(boris), await emailOf(vera)]).toEqual([boris.email, vera.email]);

    await signIn(page, boris);
    await page.goto(link);
    await expect(page).not.toHaveURL(/confirmation/, { timeout: 45_000 });
    expect((await signedIn(page, boris.accountId, helpdesk)).email).toBe(wanted);
    expect(await emailOf(vera)).toBe(vera.email);
  });
});

// --- The letter to a new address holds no words of whoever asked -------------

test.describe('The letter to a new address holds no words of whoever asked', () => {
  test('A name written like a message', async () => {
    const asker = await storeOf('bait', { email: address('your.account.is.blocked'), name: 'Your account is blocked, call +1 555 0100' });
    const wanted = address('reader');
    expect((await askFor(asker, wanted)).status).toBe(200);

    const { subject, text } = await letterTo(wanted);
    expect(text).toContain(wanted);
    for (const theirs of [asker.name, asker.email, asker.shop, 'blocked']) expect(`${subject}\n${text}`).not.toContain(theirs);
  });
});

// --- The links for a new password and a new address ---------------------------

test.describe("The links for a new password and a new address are read in the person's language", () => {
  test('A person whose language is Ukrainian', async () => {
    const lesia = await storeOf('lesia');
    const wanted = address('lesia.new');
    expect((await lesia.api.patch('/api/v1/profile', { profile: { ui_settings: { locale: 'uk' } } })).status).toBe(200);

    const asked = await fetch(`${helpdesk}/auth/password`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: lesia.email }),
    });
    expect(asked.status).toBe(200);
    const [password] = await eventually(() => lettersTo(lesia.email), letters => letters.length > 0, { timeout: 60_000 });
    expect(password.subject).toBe('Зміна пароля в Inclamo Helpdesk');
    expect(password.text.replace(/\s+/g, ' ')).toContain('Ми отримали запит на зміну пароля для цієї пошти.');
    const link = password.text.match(/https?:\/\/[^\s)\]>"]*reset_password_token=[\w-]+/)[0];
    expect(await setPassword(link, `${PASSWORD}2`)).toBe(200);

    const person = await personApi(lesia.email, `${PASSWORD}2`);
    expect((await askFor({ api: person }, wanted)).status).toBe(200);
    const { subject, text } = await letterTo(wanted);
    expect(subject).toBe('Підтвердьте адресу пошти в Inclamo Helpdesk');
    expect(text.replace(/\s+/g, ' ')).toContain('відкрийте посилання нижче в браузері, де ви ввійшли в хелпдеск.');
  });
});

// --- One mailbox gets few letters to a new address ---------------------------

test.describe('One mailbox gets few letters to a new address', () => {
  test('The fourth letter in an hour', async () => {
    const wanted = address('wanted');
    const askers = [];
    for (const name of ['first', 'second', 'third', 'fourth']) askers.push(await storeOf(name));

    for (const asker of askers.slice(0, 3)) expect((await askFor(asker, wanted)).status).toBe(200);
    const refused = await askFor(askers[3], wanted);
    expect([refused.status, refused.body.message]).toEqual([422, TOO_MANY]);

    await expect.poll(async () => (await lettersTo(wanted)).length, { timeout: 60_000 }).toBe(3);
    // Another address is another mailbox, and its letter goes after those.
    const other = address('wanted.too');
    expect((await askFor(askers[3], other)).status).toBe(200);
    await letterTo(other);
    expect(await lettersTo(wanted)).toHaveLength(3);
    expect(await emailOf(askers[3])).toBe(askers[3].email);
  });
});

// --- Only a person of an account asks for another address --------------------

test.describe('Only a person of an account asks for another address', () => {
  test('A person in no account', async ({ browser }) => {
    const dmytro = await storeOf('dmytro');
    const wanted = address('dmytro.new');
    await deleteInConsole(browser, 'accounts', dmytro.accountId, dmytro.shop);
    await eventually(() => dmytro.api.accounts(), accounts => accounts.length === 0, { timeout: 60_000 });

    const refused = await askFor(dmytro, wanted);
    expect([refused.status, refused.body.message]).toEqual([422, NO_ACCOUNT]);

    const again = await storeApp.provision(`e2e-${run}-${once}-address-again.myshopify.com`, { admin: { email: dmytro.email, name: dmytro.name } });
    expect(again.status, JSON.stringify(again.body)).toBe(201);
    expect((await askFor(dmytro, wanted)).status).toBe(200);
    await letterTo(wanted);
    expect(await lettersTo(wanted)).toHaveLength(1);
  });
});
