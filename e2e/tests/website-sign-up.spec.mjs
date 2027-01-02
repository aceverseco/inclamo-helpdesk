// Scenarios of behavior contract `website-sign-up`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// The page is open in one process of the stack, which has request limits on
// and lets people make few accounts in a day (dev/docker-compose.e2e.yaml), on
// the database of the others. Google and the captcha service are stand-ins
// (e2e/stand-in-google, e2e/stand-in-captcha), and the operator's chat is that
// of e2e/operator. The websites and the people are invented and of this run;
// the gmail.com addresses can be nobody's: Google gives out none with a
// hyphen. The email of the person a stranger invited is one that e2e/setup.rb
// registered and nobody confirmed, so what the stranger had of it can be tried
// afterwards.
//
// One network address may make five attempts in half an hour, so each test is a
// visitor from an address of its own.
//
// Signing up by e-mail has a file of its own, website-sign-up-email.spec.mjs,
// which has to run before this one: the last test here uses the day's accounts
// up, and one asks for a letter only to be told so. The files run by their names.
//
// Three scenarios are not here, each named with its reason in the checker: a
// missing key of the captcha, a failure half-way, and the operator's look in
// the log. That no letter is sent, and what is kept about the terms accepted,
// is shown by the backend specs: no address of the helpdesk shows either.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, setPassword, personApi, signInWith, registered } from '../lib/app.mjs';
import { google, googleHelpdeskUrl, comeWithGoogle, signedIn, turnedAway, roles } from '../lib/google.mjs';
import { expectAsked, invite as askToJoin, joinAccount, linkIn, nameProposed, waiting } from '../lib/invitation.mjs';
import { operatorsChat, setInConsole, signInStatus } from '../lib/operator.mjs';
import {
  A_DAY, IN_UKRAINIAN, PAGE_SAYS, SIGN_UP_BY_EMAIL, SIGN_UP_LINK, SIGN_UP_PAGE, SIGN_UP_START, arrivedAt, atGoogle, captcha, choose, fillIn,
  forgetSession, goOn, goOnByEmail, isCaptchas, newAddress, onSignUpPage, openSignUp, signUpHelpdeskUrl, signUpLetters, signUpQuickly,
  signUpWithGoogle, visitFrom,
} from '../lib/signUp.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const person = (name, at = 'gmail.com') => ({ email: `e2e-${run}-signup-${name}@${at}`, name: `E2E Sign-up ${name}` });
const website = name => `e2e-${run}-signup-${name}.example`;
const password = name => `Own-${name}-Passw0rd!`;
const helpdesk = signUpHelpdeskUrl();
const hosted = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');
const LOGIN_SAYS_OTHER_MAILBOX = 'Google does not run the mailbox of this address. Please sign in with your password.';

// The accounts of the run that several tests use, made once.
const made = {};

test.describe.configure({ mode: 'serial', timeout: 180_000 });

test.beforeAll(async () => {
  expect((await google.status()).configured, 'the stand-in for Google holds the client of the stack').toBe(true);
  expect((await captcha.status()).configured, 'the stand-in for hCaptcha holds the keys of the stack').toBe(true);
});

test.beforeEach(async ({ page }) => {
  await visitFrom(page);
});

// --- helpers of this file ---------------------------------------------------

const websiteField = page => page.locator('input[name="sign_up[website]"]');
const tick = page => page.locator('input[name="sign_up[terms]"]');
const statusOf = async (address, options = {}) => (await fetch(address, { redirect: 'manual', ...options })).status;
const profileStatus = headers => statusOf(`${hosted}/api/v1/profile`, { headers });
const askedOfGoogle = async () => (await google.attempts()).length;
const seconds = count => new Promise(resolve => { setTimeout(resolve, count * 1000); });

// The addresses do not exist and no page leads there.
async function expectNoSignUp(page, installation) {
  expect(await statusOf(`${installation}${SIGN_UP_PAGE}`)).toBe(404);
  for (const way of [SIGN_UP_START, SIGN_UP_BY_EMAIL, SIGN_UP_LINK]) {
    expect(await statusOf(`${installation}${way}`, { method: 'POST' }), way).toBe(404);
  }
  const asked = [];
  page.on('request', request => asked.push(request.url()));
  await page.goto(`${installation}/app/login`);
  await expect(page.locator('input[name="password"]')).toBeVisible({ timeout: 45_000 });
  await page.waitForLoadState('networkidle');
  await expect(page.getByTestId('inclamo-website-sign-up')).toHaveCount(0);
  expect(asked.filter(isCaptchas)).toEqual([]);
}

// A store with its account, and its merchant, who set a password.
async function storeOf(name, merchant = person(name)) {
  const answer = await storeApp.provision(`e2e-${run}-signup-${name}.myshopify.com`, { shop: { name: `Sign-up ${name} ${run}` }, admin: merchant });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(name))).toBe(200);
  return { accountId: answer.body.account_id, merchant, api: await personApi(merchant.email, password(name)) };
}

// Somebody else's website account, whose administrator adds people to it.
async function strangersAccount(name) {
  const { accountId, api, landed } = await signUpQuickly(person(name).email, website(name));
  expect(accountId, landed).not.toBeNull();
  return { accountId, api };
}

const within = ({ api, accountId }) => api.within(accountId);
// The link of the letter a person gets whom the account's administrator adds.
const invite = async (account, somebody) => linkIn(await askToJoin(within(account), somebody));

const accountOf = async (api, accountId) => (await api.get(`/api/v1/accounts/${accountId}`)).body;

// --- Website sign-up is closed unless the operator opens it -----------------

test.describe('Website sign-up is closed unless the operator opens it', () => {
  test('A self-hosted installation', async ({ page }) => {
    // The process without the store app's secret was given the page's settings
    // too: the switches, the captcha's keys, the terms and the mail server.
    expect(await statusOf(`${helpdesk}${SIGN_UP_PAGE}`)).toBe(200);

    await expectNoSignUp(page, unprovisionedUrl());
  });

  test('The switch is turned off again', async ({ page }) => {
    const { email } = person('early');
    const { accountId } = await signUpQuickly(email, website('early'));
    expect(accountId).not.toBeNull();

    // As after the switch is taken away: a process with the same Google client,
    // on the same database, whose operator did not open sign-up.
    const closed = googleHelpdeskUrl();
    await expectNoSignUp(page, closed);
    await comeWithGoogle(page, email, {}, closed);

    expect(roles(await signedIn(page, accountId, closed))).toEqual([[accountId, 'administrator']]);
  });
});

// --- Chatwoot's own sign-up stays closed on a hosted installation -----------

test.describe("Chatwoot's own sign-up stays closed on a hosted installation", () => {
  test('The stored setting is turned on', async ({ browser }) => {
    const { email, name } = person('walk-in');
    const register = (installation, version, body) =>
      statusOf(`${installation}/api/${version}/accounts`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

    await setInConsole(browser, 'ENABLE_ACCOUNT_SIGNUP', 'true');
    try {
      // The setting is on for the database both read: an installation of one's
      // own takes a registration in, and finds this one empty.
      expect(await register(unprovisionedUrl(), 'v1', {})).not.toBe(404);

      for (const version of ['v1', 'v2']) {
        expect(await register(hosted, version, { account_name: 'Walk-in', user_full_name: name, email, password: password('walk-in') }), version).toBe(404);
      }
      // And the sign-in library's own.
      const library = { name, email, password: password('walk-in'), password_confirmation: password('walk-in'), confirm_success_url: hosted };
      expect(await statusOf(`${hosted}/auth`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(library) })).toBe(404);
      expect((await signInWith(email, password('walk-in'))).status).toBe(401);
    } finally {
      await setInConsole(browser, 'ENABLE_ACCOUNT_SIGNUP', 'false');
    }
    expect(await register(unprovisionedUrl(), 'v1', {})).toBe(404);
  });
});

// --- The sign-up page is ours -----------------------------------------------

test.describe('The sign-up page is ours', () => {
  test('A visitor with a Ukrainian browser', async ({ browser }) => {
    const { email } = person('ukrainian');
    const context = await browser.newContext({ locale: 'uk-UA' });
    try {
      const page = await context.newPage();
      await visitFrom(page);
      await openSignUp(page);

      await expect(page.locator('html')).toHaveAttribute('lang', 'uk');
      await expect(page).toHaveTitle('Створіть акаунт Inclamo Helpdesk');
      await expect(page.getByRole('heading', { name: 'Створіть акаунт Inclamo Helpdesk' })).toBeVisible();
      await expect(page.getByLabel('Ваш сайт')).toBeVisible();
      // The operator has the terms and the privacy policy in Ukrainian too.
      await expect(page.getByRole('link', { name: 'умови використання' })).toHaveAttribute('href', 'https://terms.example.test/uk/website');
      await expect(page.getByRole('link', { name: 'політику конфіденційності' })).toHaveAttribute('href', 'https://terms.example.test/uk/privacy');
      // There is a way to the other language and back, and none to Chatwoot.
      await page.getByRole('link', { name: 'English' }).click();
      await expect(page.getByRole('heading', { name: 'Create your Inclamo Helpdesk account' })).toBeVisible();
      await page.getByRole('link', { name: 'Українська' }).click();
      await expect(page.locator('html')).toHaveAttribute('lang', 'uk');
      expect(await page.content()).not.toMatch(/chatwoot/i);

      await google.account(email);
      await fillIn(page, { website: website('ukrainian') });
      await goOn(page);
      await choose(page, email);

      const { accountId, api } = await arrivedAt(page);
      expect(await accountOf(api, accountId)).toMatchObject({ name: website('ukrainian'), locale: 'uk' });
    } finally {
      await context.close();
    }
  });

  test('What the free AI gives', async ({ page }) => {
    await openSignUp(page);
    await expect(page.locator('main p:has-text("Free for") + p')).toHaveText(PAGE_SAYS.freeAi);
    await expect(page.getByText(PAGE_SAYS.free, { exact: true })).toBeVisible();

    await page.getByRole('link', { name: 'Українська' }).click();
    await expect(page.locator('main p:has-text("Безкоштовно") + p')).toHaveText(IN_UKRAINIAN.freeAi);
    await expect(page.getByText(IN_UKRAINIAN.free, { exact: true })).toBeVisible();
  });

  test("The website's address does not read", async ({ page }) => {
    const before = await askedOfGoogle();
    await openSignUp(page);
    await fillIn(page, { website: 'my little shop' });
    await goOn(page);

    await onSignUpPage(page, PAGE_SAYS.website);
    await expect(websiteField(page)).toHaveValue('my little shop');
    await expect(tick(page)).toBeChecked();
    expect(await askedOfGoogle()).toBe(before);
  });
});

// --- The terms are accepted before and the acceptance is kept ---------------

test.describe('The terms are accepted before and the acceptance is kept', () => {
  test('The tick is missing', async ({ page }) => {
    const before = await askedOfGoogle();
    await openSignUp(page);
    await expect(page.getByRole('link', { name: 'the terms' })).toHaveAttribute('href', 'https://terms.example.test/website');
    await expect(page.getByRole('link', { name: 'the privacy policy' })).toHaveAttribute('href', 'https://terms.example.test/privacy');
    await expect(tick(page)).not.toBeChecked();
    await fillIn(page, { website: website('unticked'), terms: false });

    // The browser itself holds the form back and points at the tick.
    await goOn(page);
    await expect(page).toHaveURL(`${helpdesk}${SIGN_UP_PAGE}`);
    expect(await tick(page).evaluate(box => box.validity.valueMissing)).toBe(true);

    // A form sent without it all the same is not taken either.
    await page.locator(`form[action="${SIGN_UP_START}"]`).evaluate(form => { form.noValidate = true; });
    await goOn(page);
    await onSignUpPage(page, PAGE_SAYS.terms);
    await expect(websiteField(page)).toHaveValue(website('unticked'));
    expect(await askedOfGoogle()).toBe(before);
  });

  test('The terms changed while the page was open', async ({ page }) => {
    const before = await askedOfGoogle();
    await openSignUp(page);
    // The page as it was opened under the earlier version, which it carries.
    const version = page.locator('input[name="sign_up[terms_version]"]');
    const current = await version.inputValue();
    await version.evaluate(field => { field.value = 'an-earlier-one'; });
    await fillIn(page, { website: website('late-reader') });
    await goOn(page);

    await onSignUpPage(page, PAGE_SAYS.newTerms);
    await expect(version).toHaveValue(current);
    await expect(tick(page)).not.toBeChecked();
    await expect(websiteField(page)).toHaveValue(website('late-reader'));
    expect(await askedOfGoogle()).toBe(before);
  });
});

// --- An account is made only where Google runs the mailbox ------------------

test.describe('An account is made only where Google runs the mailbox', () => {
  test('A Google account over an address on another mail service', async ({ page }) => {
    const nobody = person('info', 'example.test');
    await signUpWithGoogle(page, nobody.email, { website: website('elsewhere') });
    await onSignUpPage(page, PAGE_SAYS.otherMailbox);

    // The same words when a user has the address.
    const store = await storeOf('elsewhere', person('elsewhere', 'example.test'));
    await signUpWithGoogle(page, store.merchant.email, { website: website('elsewhere') });
    await onSignUpPage(page, PAGE_SAYS.otherMailbox);
    expect((await store.api.accounts()).map(account => account.id)).toEqual([store.accountId]);

    // Nobody had the first one: an invitation asks for the name of a new person.
    expect(await nameProposed(await invite(store, nobody))).toBe(nobody.name);
  });

  test('The store app names that address later', async ({ page }) => {
    const owner = person('owner', 'example.test');
    await signUpWithGoogle(page, owner.email, { website: website('owner'), account: { name: 'A Former Employee' } });
    await onSignUpPage(page, PAGE_SAYS.otherMailbox);

    const store = await storeOf('owner', owner);
    const profile = await store.api.profile();
    expect(profile).toMatchObject({ email: owner.email, name: owner.name });
    expect(roles(profile)).toEqual([[store.accountId, 'administrator']]);

    // Whoever made the attempt tries both ways again.
    await signUpWithGoogle(page, owner.email, { website: website('owner') });
    await onSignUpPage(page, PAGE_SAYS.otherMailbox);
    await comeWithGoogle(page, owner.email, {}, helpdesk);
    await turnedAway(page, LOGIN_SAYS_OTHER_MAILBOX, helpdesk);
    expect(roles(await store.api.profile())).toEqual([[store.accountId, 'administrator']]);
  });

  test('A Workspace address', async ({ page }) => {
    const { email } = person('workspace', 'example.test');

    await signUpWithGoogle(page, email, { website: website('workspace'), account: { hd: 'example.test' } });

    const { accountId, profile } = await arrivedAt(page);
    expect(profile.email).toBe(email);
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });
});

// --- One sign-up makes one account ------------------------------------------

test.describe('One sign-up makes one account', () => {
  test('A new person', async ({ page }) => {
    const { email } = person('oak');
    await google.account(email, { name: 'Olena Oak' });
    // The login page leads there while sign-up is open.
    await page.goto(`${helpdesk}/app/login`);
    await page.getByTestId('inclamo-website-sign-up').click();
    await expect(page).toHaveURL(`${helpdesk}${SIGN_UP_PAGE}`);
    await fillIn(page, { website: `https://${website('oak')}/catalogue?page=2` });
    await goOn(page);
    await choose(page, email);

    const { accountId, profile, api } = await arrivedAt(page);
    expect(profile).toMatchObject({ email, name: 'Olena Oak', confirmed: true });
    expect(profile.accounts).toEqual([
      expect.objectContaining({ id: accountId, name: website('oak'), role: 'administrator', status: 'active', onboarding_step: null }),
    ]);
    expect(await accountOf(api, accountId)).toMatchObject({ name: website('oak'), locale: 'en' });
    const inboxes = (await api.get(`/api/v1/accounts/${accountId}/inboxes`)).body.payload;
    expect(inboxes.map(inbox => [inbox.channel_type, inbox.website_url])).toEqual([['Channel::WebWidget', `https://${website('oak')}`]]);
    // Five users, the person included.
    const add = name => api.within(accountId).post('/agents', { ...person(name, 'example.test'), role: 'agent' });
    for (const name of ['oak-one', 'oak-two', 'oak-three', 'oak-four']) expectAsked(await add(name));
    const fifth = await add('oak-five');
    expect(fifth.status).toBe(402);
    made.oak = { email, accountId, api };
  });

  test('Two tabs at once', async ({ page }) => {
    const { email } = person('twin');
    await google.account(email);
    const tabs = [page, await page.context().newPage()];
    for (const [number, tab] of tabs.entries()) {
      await openSignUp(tab);
      await fillIn(tab, { website: website(`twin-${number}`) });
      await goOn(tab);
      await atGoogle(tab);
    }

    await Promise.all(tabs.map(tab => choose(tab, email)));

    const [first, second] = [await arrivedAt(tabs[0]), await arrivedAt(tabs[1])];
    expect(second.accountId).toBe(first.accountId);
    expect(second.profile.id).toBe(first.profile.id);
    expect(roles(second.profile)).toEqual([[first.accountId, 'administrator']]);
  });
});

// --- A person with an account of their own gets no second one ---------------

test.describe('A person with an account of their own gets no second one', () => {
  test('A merchant from Shopify opens the sign-up page', async ({ page }) => {
    const store = await storeOf('merchant');

    await signUpWithGoogle(page, store.merchant.email, { website: website('merchant'), account: { name: 'Another Name' } });

    const { accountId, profile } = await arrivedAt(page);
    expect(accountId).toBe(store.accountId);
    expect(profile).toMatchObject({ email: store.merchant.email, name: store.merchant.name });
    expect(roles(profile)).toEqual([[store.accountId, 'administrator']]);
    expect((await signInWith(store.merchant.email, password('merchant'))).status).toBe(200);
  });

  test('The same person signs up again', async ({ page }) => {
    await signUpWithGoogle(page, made.oak.email, { website: website('another') });

    const { accountId, profile } = await arrivedAt(page);
    expect(accountId).toBe(made.oak.accountId);
    expect(profile.accounts.map(account => [account.id, account.name])).toEqual([[made.oak.accountId, website('oak')]]);
  });
});

// --- An invitation does not keep anybody from signing up --------------------

test.describe('An invitation does not keep anybody from signing up', () => {
  test('A stranger invited the address', async ({ page }) => {
    const invited = registered('signup');
    const other = await strangersAccount('stranger');
    await invite(other, { email: invited.email });
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(200);

    await signUpWithGoogle(page, invited.email, { website: website('invited') });

    const { accountId, profile, api } = await arrivedAt(page);
    expect(accountId).not.toBe(other.accountId);
    expect((await accountOf(api, accountId)).name).toBe(website('invited'));
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
    expect((await waiting(within(other))).map(({ email }) => email)).toEqual([invited.email]);
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(401);
    expect((await signInWith(invited.email, invited.password)).status).toBe(401);
    made.stranger = other;
  });

  test('An invited colleague who works there', async ({ page, browser }) => {
    const store = await storeOf('colleagues');
    const colleague = person('colleague');
    await joinAccount(within(store), colleague);
    const atWork = await browser.newContext();
    try {
      const desk = await atWork.newPage();
      await visitFrom(desk);
      await comeWithGoogle(desk, colleague.email, {}, helpdesk);
      expect(roles(await signedIn(desk, store.accountId, helpdesk))).toEqual([[store.accountId, 'agent']]);
    } finally {
      await atWork.close();
    }

    await signUpWithGoogle(page, colleague.email, { website: website('colleague') });

    const { accountId, profile, api } = await arrivedAt(page);
    expect(accountId).not.toBe(store.accountId);
    expect(Object.fromEntries(roles(profile))).toEqual({ [store.accountId]: 'agent', [accountId]: 'administrator' });
    expect(await api.opens(store.accountId)).toBe(200);
  });

  test("The stranger's account requires a second factor", async ({ page }) => {
    const other = await strangersAccount('strict');
    const newcomer = person('newcomer');
    await invite(other, newcomer);
    expect((await other.api.patch(`/api/v1/accounts/${other.accountId}`, { enforce_mfa: true })).status).toBe(200);

    await signUpWithGoogle(page, newcomer.email, { website: website('newcomer') });

    const { accountId, profile, api } = await arrivedAt(page);
    expect(accountId).not.toBe(other.accountId);
    expect((await accountOf(api, accountId)).name).toBe(website('newcomer'));
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });
});

// --- Robots and floods are stopped ------------------------------------------

test.describe('Robots and floods are stopped', () => {
  test('The captcha service does not answer', async ({ page }) => {
    const before = await askedOfGoogle();
    await openSignUp(page);
    for (const [plan, outcome] of [['silence', 'silence'], ['refuse', 'invalid-input-response']]) {
      await fillIn(page, { website: website('robot') });
      await captcha.next(plan);
      await goOn(page);

      await onSignUpPage(page, PAGE_SAYS.tryAgain);
      await expect(websiteField(page)).toHaveValue(website('robot'));
      // hCaptcha is not told who the visitor is.
      expect((await captcha.checks()).at(-1)).toEqual({ outcome, visitor: false });
    }
    expect(await askedOfGoogle()).toBe(before);

    // The next attempt goes on.
    await fillIn(page, { website: website('robot') });
    await goOn(page);
    await atGoogle(page);
  });

  test("The captcha's keys are wrong", async ({ page }) => {
    const before = await askedOfGoogle();
    const told = async () => (await operatorsChat()).filter(line => line.includes("hCaptcha does not take the captcha's keys"));
    const refusals = async () => (await signInStatus()).stdout.split('\n').filter(line => line.startsWith('Refused at ') && line.includes('hCaptcha'));
    // Each run of the command starts the helpdesk's code anew.
    test.setTimeout(300_000);
    await openSignUp(page);
    for (const name of ['first-of-two', 'second-of-two']) {
      await fillIn(page, { website: website(name) });
      await captcha.next('wrong-secret');
      await goOn(page);
      await onSignUpPage(page, PAGE_SAYS.tryAgain);
    }
    expect(await askedOfGoogle()).toBe(before);

    const settings = /\(invalid-input-secret\).*INCLAMO_SIGNUP_CAPTCHA_SITE_KEY and INCLAMO_SIGNUP_CAPTCHA_SECRET/;
    expect(await told()).toEqual([expect.stringMatching(settings)]);
    expect(await refusals()).toEqual([expect.stringMatching(settings)]);

    // The next answer is confirmed, and the refusal is over.
    await fillIn(page, { website: website('second-of-two') });
    await goOn(page);
    await atGoogle(page);
    expect(await refusals()).toEqual([]);
  });

  test('The sixth attempt', async ({ page }) => {
    // The attempts are counted by the clock's half hours: all in the same one.
    const left = 1800 - (Math.floor(Date.now() / 1000) % 1800);
    if (left < 60) await seconds(left + 1);
    const before = await askedOfGoogle();
    const address = newAddress();
    for (let attempt = 1; attempt <= 5; attempt += 1) {
      const refused = await statusOf(`${helpdesk}${SIGN_UP_START}`, { method: 'POST', headers: { 'X-Forwarded-For': address } });
      expect(refused, `attempt ${attempt}, whose form is of no page`).toBe(422);
    }

    await visitFrom(page, address);
    await openSignUp(page);
    await fillIn(page, { website: website('sixth') });
    await goOn(page);
    await onSignUpPage(page, /Too many attempts from your network\. Please try again in \d+ minutes?\./);
    await expect(websiteField(page)).toHaveValue(website('sixth'));
    expect(await askedOfGoogle()).toBe(before);

    await visitFrom(page);
    await fillIn(page, { website: website('sixth') });
    await goOn(page);
    await atGoogle(page);
  });

  test("The day's number is reached", async ({ page, browser }) => {
    test.setTimeout(400_000);
    // The accounts are counted by the day in UTC: all in the same one.
    const left = 86_400 - (Math.floor(Date.now() / 1000) % 86_400);
    if (left < 180) await seconds(left + 1);
    let landed = '';
    for (let number = 1; number <= A_DAY && !landed.includes('too-many-today'); number += 1) {
      ({ landed } = await signUpQuickly(person(`day-${number}`).email, website(`day-${number}`)));
    }
    expect(landed).toBe(`${SIGN_UP_PAGE}?lang=en&notice=too-many-today`);

    const late = person('late');
    await signUpWithGoogle(page, late.email, { website: website('late') });
    await onSignUpPage(page, PAGE_SAYS.tooManyToday);

    // Nor does anybody get a letter with a link.
    const writer = person('writer', 'example.test').email;
    await fillIn(page, { website: website('writer'), email: writer });
    await goOnByEmail(page);
    await onSignUpPage(page, PAGE_SAYS.tooManyToday);
    await seconds(5);
    expect(await signUpLetters(writer)).toEqual([]);

    // One line for the operator, and nobody named in it.
    const lines = (await operatorsChat()).filter(line => line.includes('accounts were made today (UTC)'));
    expect(lines).toHaveLength(1);
    expect(lines[0]).toContain(`${A_DAY} accounts`);
    expect(lines[0]).not.toMatch(/@|example/);
    // No user was made: an invitation asks for the name of a new person.
    expect(await nameProposed(await invite(made.stranger, late))).toBe(late.name);

    // People who have an account still come in, by both ways.
    const others = await browser.newContext();
    try {
      const theirs = await others.newPage();
      await visitFrom(theirs);
      await signUpWithGoogle(theirs, made.oak.email, { website: website('oak') });
      expect((await arrivedAt(theirs)).accountId).toBe(made.oak.accountId);
      await forgetSession(theirs);
      await comeWithGoogle(theirs, made.oak.email, {}, helpdesk);
      await signedIn(theirs, made.oak.accountId, helpdesk);
    } finally {
      await others.close();
    }
  });
});
