// Scenarios of behavior contract `website-sign-up` about signing up by e-mail,
// grouped by requirement; the others are in website-sign-up.spec.mjs. Each test
// is named after its scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// The page is open in one process of the stack, and the worker they all share
// sends the letters to a mail server that keeps them (dev/docker-compose.e2e.yaml,
// e2e/lib/mail.mjs). The websites and the people are invented and of this run;
// the gmail.com addresses can be nobody's: Google gives out none with a hyphen.
// The email of the person a stranger invited is one that e2e/setup.rb
// registered and nobody confirmed, so what the stranger had of it can be tried
// afterwards.
//
// One network address may make five attempts in half an hour, so each test is a
// visitor from an address of its own. The last test asks for all the letters of
// the day that are left.
//
// Five scenarios are not here, each named with its reason in the checker: the
// two about settings that are missing, the link that is too old, the mail server
// that is down, and what the log holds.
import { test, expect } from '@playwright/test';
import { conversationWith } from '../lib/agent.mjs';
import { storeApp, websiteAccounts, setPassword, personApi, signInWith, registered } from '../lib/app.mjs';
import { nextStep, totp } from '../lib/authenticator.mjs';
import { signedIn, turnedAway, roles } from '../lib/google.mjs';
import { lettersTo } from '../lib/mail.mjs';
import { operatorsChat } from '../lib/operator.mjs';
import {
  ACCOUNT_READY, IN_UKRAINIAN, LETTER, LETTERS_A_DAY, PAGE_SAYS, SIGN_UP_LINK, arrivedAt, askForLetter, askForLetterQuickly, captcha, createAccount, fillIn,
  forgetSession, goOnByEmail, linkIn, newAddress, onSignUpPage, openLink, openSignUp, pathIn, sendNameAndPassword, signUpByEmail,
  signUpHelpdeskUrl, signUpLetter, signUpLetters, signUpQuickly, signUpWithGoogle, visitFrom,
} from '../lib/signUp.mjs';
import { storeBrowser, waitForWidget } from '../lib/website.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const person = (name, at = 'example.test') => ({ email: `e2e-${run}-mail-${name}@${at}`, name: `E2E By Mail ${name}` });
const website = name => `e2e-${run}-mail-${name}.example`;
const password = name => `Own-${name}-Passw0rd!`;
const helpdesk = signUpHelpdeskUrl();
const hosted = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');

// Somebody else's website account, made once.
const made = {};

test.describe.configure({ mode: 'serial', timeout: 180_000 });

test.beforeAll(async () => {
  expect((await captcha.status()).configured, 'the stand-in for hCaptcha holds the keys of the stack').toBe(true);
  const { accountId, api, landed } = await signUpQuickly(person('stranger', 'gmail.com').email, website('stranger'));
  expect(accountId, landed).not.toBeNull();
  made.stranger = { accountId, api };
});

test.beforeEach(async ({ page }) => {
  await visitFrom(page);
});

// --- helpers of this file ---------------------------------------------------

const profileStatus = async headers => (await fetch(`${hosted}/api/v1/profile`, { headers })).status;
const seconds = count => new Promise(resolve => { setTimeout(resolve, count * 1000); });
const notice = page => page.locator('#sign-up-notice');

// A store's account made by the store app, and its merchant, new to the
// helpdesk, who set a password.
async function storeOf(name) {
  const merchant = person(name);
  const answer = await storeApp.provision(`e2e-${run}-mail-${name}.myshopify.com`, { shop: { name: `By Mail ${name} ${run}` }, admin: merchant });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(`${name}-store`))).toBe(200);
  return { accountId: answer.body.account_id, merchant, api: await personApi(merchant.email, password(`${name}-store`)) };
}

async function inviteAsStranger({ email, name }) {
  const invited = await made.stranger.api.post(`/api/v1/accounts/${made.stranger.accountId}/agents`, { name, email, role: 'agent' });
  expect(invited.status).toBe(200);
  return invited.body;
}

// Whom the stranger invited came in over the letter of the invitation, with a
// password of their own.
async function colleagueOfStranger(name) {
  const colleague = { ...person(name), password: password(name) };
  await inviteAsStranger(colleague);
  let invitation;
  await expect.poll(async () => {
    invitation = (await lettersTo(colleague.email)).map(({ text }) => text.match(/https?:\/\/[^\s)\]>"]*reset_password_token=[\w-]+/)?.[0]).find(Boolean);
    return Boolean(invitation);
  }, { timeout: 60_000 }).toBe(true);
  expect(await setPassword(invitation, colleague.password)).toBe(200);
  expect(await accountsOf(colleague.email, colleague.password)).toEqual([[made.stranger.accountId, 'agent']]);
  return colleague;
}

// The login page as it opens the account made just now once the person is
// signed in: the number of that account.
async function ledToTheirSetup(page, language, words) {
  await turnedAway(page, words, helpdesk, { locale: language, redirect_url: 'settings/setup', sso_account_id: expect.stringMatching(/^\d+$/) });
  return Number(new URL(page.url()).searchParams.get('sso_account_id'));
}

// On the login page of the helpdesk that has sign-up open.
async function signInOnThePage(page, email, secret) {
  await page.locator('input[name="email_address"]').fill(email);
  await page.locator('input[name="password"]').fill(secret);
  await page.getByTestId('submit_button').click();
}

const nameOf = async (api, accountId) => (await api.get(`/api/v1/accounts/${accountId}`)).body.name;

// The accounts of whoever signs in with this e-mail and password.
const accountsOf = async (email, secret) => roles(await (await personApi(email, secret)).profile());

// --- The sign-up page is ours -----------------------------------------------

test.describe('The sign-up page is ours', () => {
  test('A website in another alphabet', async ({ page }) => {
    const { email } = person('alphabet');
    const host = `магазин-${run}.example`;
    await askForLetter(page, email, `${host}/каталог`);
    await openLink(page, linkIn(await signUpLetter(email)), email);
    await expect(page.locator('input[name="sign_up[website]"]')).toHaveValue(`https://${host}`);
    await sendNameAndPassword(page, password('alphabet'));

    const { accountId, profile, api } = await arrivedAt(page);
    expect(profile.accounts).toEqual([expect.objectContaining({ id: accountId, name: host, role: 'administrator' })]);
    const inboxes = (await api.get(`/api/v1/accounts/${accountId}/inboxes`)).body.payload;
    // The address the network knows, as a browser makes it.
    expect(inboxes.map(inbox => inbox.website_url)).toEqual([new URL(`https://${host}`).origin]);
    await expect(page.getByTestId('setup-website-code')).toContainText(`https://${host}`, { timeout: 45_000 });
  });
});

// --- Nothing exists before the e-mail is proved -----------------------------

test.describe('Nothing exists before the e-mail is proved', () => {
  test("A stranger enters somebody else's e-mail", async ({ page }) => {
    const { email } = person('merchant');
    await askForLetter(page, email, website('merchant'));
    linkIn(await signUpLetter(email));

    // Nobody opens it. The store app then names the merchant: a new person, who
    // is called as it says, sets a password and has the store's account alone.
    const store = await storeOf('merchant');
    const profile = await store.api.profile();
    expect(profile).toMatchObject({ email, name: store.merchant.name });
    expect(roles(profile)).toEqual([[store.accountId, 'administrator']]);
  });
});

// --- The link makes the account once a name and a password are set -----------

test.describe('The link makes the account once a name and a password are set', () => {
  test('A new person', async ({ page, browser }) => {
    const { email, name } = person('new');
    await askForLetter(page, email, `https://${website('new')}/catalogue?page=2`);
    const letter = await signUpLetter(email);
    expect(letter.from).toEqual({ Name: 'E2E Helpdesk', Address: 'helpdesk@example.test' });

    // The link opens in any browser, not only in the one that asked for it.
    const own = await browser.newContext();
    try {
      const reader = await own.newPage();
      await visitFrom(reader);
      await openLink(reader, linkIn(letter), email);
      await expect(reader.getByText('Visitors see it in the chat on your website.')).toBeVisible();
      await sendNameAndPassword(reader, password('new'), name);

      const { accountId, profile, api } = await arrivedAt(reader);
      expect(profile).toMatchObject({ email, name, confirmed: true });
      expect(profile.accounts).toEqual([
        expect.objectContaining({ id: accountId, name: website('new'), role: 'administrator', status: 'active', onboarding_step: null }),
      ]);
      const inboxes = (await api.get(`/api/v1/accounts/${accountId}/inboxes`)).body.payload;
      expect(inboxes.map(inbox => [inbox.channel_type, inbox.website_url])).toEqual([['Channel::WebWidget', `https://${website('new')}`]]);

      // Later they come back over the login page.
      await forgetSession(reader);
      await reader.goto(`${helpdesk}/app/login`);
      await signInOnThePage(reader, email, password('new'));
      expect(roles(await signedIn(reader, accountId, helpdesk))).toEqual([[accountId, 'administrator']]);
    } finally {
      await own.close();
    }
  });

  test('The owner of the mailbox reads what they accept', async ({ page }) => {
    const { email } = person('reader');
    await askForLetterQuickly(email, `https://${website('reader')}/about`);
    await openLink(page, linkIn(await signUpLetter(email)), email);

    await expect(page.locator('input[name="sign_up[website]"]')).toHaveValue(`https://${website('reader')}`);
    await expect(page.locator('input[name="sign_up[website]"]')).not.toBeEditable();
    await expect(page.locator('#sign-up-terms')).toHaveText('By pressing “Create account” you accept the terms and the privacy policy.');
    await expect(page.getByRole('link', { name: 'the terms' })).toHaveAttribute('href', 'https://terms.example.test/website');
    await expect(page.getByRole('link', { name: 'the privacy policy' })).toHaveAttribute('href', 'https://terms.example.test/privacy');
    await expect(page.getByRole('button', { name: 'Create account' })).toBeVisible();
  });

  test('The terms changed after the page was opened', async ({ page }) => {
    const { email } = person('late-reader');
    await askForLetterQuickly(email, website('late-reader'));
    await openLink(page, linkIn(await signUpLetter(email)), email);
    // The page as it was opened under the earlier version, which it carries.
    const version = page.locator('input[name="sign_up[terms_version]"]');
    const current = await version.inputValue();
    await version.evaluate(field => { field.value = 'an-earlier-one'; });
    await sendNameAndPassword(page, password('late-reader'));

    await expect(notice(page)).toHaveText(PAGE_SAYS.newTerms);
    await expect(version).toHaveValue(current);
    expect((await signInWith(email, password('late-reader'))).status).toBe(401);

    await sendNameAndPassword(page, password('late-reader'));
    const { accountId, profile } = await arrivedAt(page);
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });

  test('A mail scanner opens the link first', async ({ page, browser }) => {
    const { email } = person('scanned');
    await askForLetter(page, email, website('scanned'));
    const link = linkIn(await signUpLetter(email));

    // One that asks whether the link is there, one that reads it, and one that
    // opens it as a browser does.
    expect((await fetch(link, { method: 'HEAD' })).status).toBe(204);
    expect((await fetch(link)).status).toBe(200);
    const scanner = await browser.newContext();
    try {
      await openLink(await scanner.newPage(), link, email);
    } finally {
      await scanner.close();
    }
    expect((await signInWith(email, password('scanned'))).status).toBe(401);

    await openLink(page, link, email);
    await sendNameAndPassword(page, password('scanned'));
    const { accountId, profile, api } = await arrivedAt(page);
    expect(await nameOf(api, accountId)).toBe(website('scanned'));
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });

  test('The password is too simple', async ({ page }) => {
    const { email } = person('simple');
    await askForLetter(page, email, website('simple'));
    await openLink(page, linkIn(await signUpLetter(email)), email);

    await sendNameAndPassword(page, 'simple');
    await expect(notice(page)).toHaveText(
      'This password cannot be used. It has to have: a capital letter (A-Z), a digit, a sign such as ! or -.'
    );
    expect((await signInWith(email, 'simple')).status).toBe(401);

    await sendNameAndPassword(page, password('simple'));
    const { accountId, profile } = await arrivedAt(page);
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });

  test('The name is missing', async ({ page }) => {
    const { email } = person('nameless');
    await askForLetterQuickly(email, website('nameless'));
    await openLink(page, linkIn(await signUpLetter(email)), email);

    await sendNameAndPassword(page, password('nameless'), ' ');
    await expect(notice(page)).toHaveText(PAGE_SAYS.name);
    expect((await signInWith(email, password('nameless'))).status).toBe(401);

    // An e-mail given for a name is not shown to visitors either.
    await sendNameAndPassword(page, password('nameless'), email);
    const { profile } = await arrivedAt(page);
    expect(profile).toMatchObject({ email, name: email.split('@')[0] });
  });

  test('Sent twice', async ({ page }) => {
    const { email } = person('twice');
    await askForLetter(page, email, website('twice'));
    const link = linkIn(await signUpLetter(email));
    const tabs = [page, await page.context().newPage()];
    for (const tab of tabs) await openLink(tab, link, email);

    await Promise.all(tabs.map(tab => sendNameAndPassword(tab, password('twice'))));

    // Each is in the account or on the login page.
    for (const tab of tabs) await expect(tab).toHaveURL(/\/app\/(accounts\/\d+|login)(\/|\?|$)/, { timeout: 45_000 });
    const accounts = await accountsOf(email, password('twice'));
    expect(accounts).toEqual([[expect.any(Number), 'administrator']]);

    // The link is used up: once more it leads to sign in.
    await forgetSession(page);
    await page.goto(link);
    await turnedAway(page, ACCOUNT_READY, helpdesk, { locale: 'en' });
    expect(await accountsOf(email, password('twice'))).toEqual(accounts);
  });

  test('The store app was quicker', async ({ page }) => {
    const { email } = person('quick');
    await askForLetter(page, email, website('quick'));
    // The page is open when the store app names the same person.
    await openLink(page, linkIn(await signUpLetter(email)), email);
    const store = await storeOf('quick');
    await sendNameAndPassword(page, password('quick-website'));

    await turnedAway(page, ACCOUNT_READY, helpdesk, { locale: 'en' });
    expect((await signInWith(email, password('quick-website'))).status).toBe(401);
    expect((await store.api.profile()).name).toBe(store.merchant.name);
    expect(await accountsOf(email, password('quick-store'))).toEqual([[store.accountId, 'administrator']]);
  });
});

// --- Robots and floods are stopped ------------------------------------------

test.describe('Robots and floods are stopped', () => {
  test('Too many passwords', async ({ page }) => {
    const { email } = person('guesser');
    await askForLetterQuickly(email, website('guesser'));
    const link = linkIn(await signUpLetter(email));
    // The passwords are counted by the clock's five minutes: all in the same ones.
    const left = 300 - (Math.floor(Date.now() / 1000) % 300);
    if (left < 90) await seconds(left + 1);
    const address = newAddress();
    for (let attempt = 1; attempt <= 20; attempt += 1) {
      const refused = await fetch(`${helpdesk}${SIGN_UP_LINK}`, { method: 'POST', headers: { 'X-Forwarded-For': address }, redirect: 'manual' });
      expect(refused.status, `attempt ${attempt}, whose form is of no page`).toBe(302);
    }

    await visitFrom(page, address);
    await openLink(page, link, email);
    await sendNameAndPassword(page, password('guesser'));
    await expect(notice(page)).toHaveText(/^\s*Too many attempts from your network\. Please try again in \d minutes?\.\s*$/);
    expect((await signInWith(email, password('guesser'))).status).toBe(401);

    await visitFrom(page);
    await sendNameAndPassword(page, password('guesser'));
    const { accountId, profile } = await arrivedAt(page);
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
  });
});

// --- An invitation that was never opened does not stand in the way ----------

test.describe('An invitation that was never opened does not stand in the way', () => {
  test('A stranger invited the address', async ({ page }) => {
    const invited = registered('mail');
    const other = made.stranger.accountId;
    expect((await inviteAsStranger({ email: invited.email, name: 'E2E Invited' })).confirmed).toBe(false);
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(200);

    const { accountId, profile, api } = await signUpByEmail(page, invited.email, { website: website('invited'), password: password('invited') });

    expect(accountId).not.toBe(other);
    expect(await nameOf(api, accountId)).toBe(website('invited'));
    expect(Object.fromEntries(roles(profile))).toEqual({ [other]: 'agent', [accountId]: 'administrator' });
    // Nothing the stranger had works, and the password the person set does.
    for (const held of [invited.session, invited.key]) expect(await profileStatus(held)).toBe(401);
    expect((await signInWith(invited.email, invited.password)).status).toBe(401);
    expect((await signInWith(invited.email, password('invited'))).status).toBe(200);
  });
});

// --- A user without an account of their own needs the button only ------------

test.describe('A user without an account of their own needs the button only', () => {
  test('An invited colleague asks for an account of their own', async ({ page }) => {
    const colleague = await colleagueOfStranger('colleague');

    await askForLetter(page, colleague.email, website('colleague'));
    const letter = await signUpLetter(colleague.email);
    expect(letter.text).toContain('You will sign in with the password you have.');
    await openLink(page, linkIn(letter), colleague.email, { user: true });
    await expect(page.locator('input[name="sign_up[website]"]')).toHaveValue(`https://${website('colleague')}`);
    await expect(page.locator('#sign-up-terms')).toHaveText('By pressing “Create account” you accept the terms and the privacy policy.');
    await createAccount(page);

    const own = await ledToTheirSetup(page, 'en', ACCOUNT_READY);
    await signInOnThePage(page, colleague.email, colleague.password);
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${own}/settings/setup$`), { timeout: 45_000 });
    const { accountId, profile, api } = await arrivedAt(page);
    expect(accountId).not.toBe(made.stranger.accountId);
    expect(profile).toMatchObject({ email: colleague.email, name: colleague.name });
    expect(await nameOf(api, accountId)).toBe(website('colleague'));
    expect(Object.fromEntries(roles(profile))).toEqual({ [made.stranger.accountId]: 'agent', [accountId]: 'administrator' });
  });

  test('In Ukrainian, with a second factor', async ({ browser }) => {
    const careful = await colleagueOfStranger('careful');
    const api = await personApi(careful.email, careful.password);
    const { secret } = (await api.post('/api/v1/profile/mfa')).body;
    expect((await api.post('/api/v1/profile/mfa/verify', { otp_code: totp(secret) })).status).toBe(200);

    const context = await browser.newContext({ locale: 'uk-UA' });
    try {
      const page = await context.newPage();
      await visitFrom(page);
      await askForLetter(page, careful.email, website('careful'), IN_UKRAINIAN.checkMail);
      const link = linkIn(await signUpLetter(careful.email));
      await openLink(page, link, careful.email, { user: true });
      await createAccount(page);
      const own = await ledToTheirSetup(page, 'uk', IN_UKRAINIAN.accountReady);

      // The link once more, in another tab.
      const again = await context.newPage();
      await again.goto(link);
      await turnedAway(again, IN_UKRAINIAN.accountReady, helpdesk, { locale: 'uk' });
      await again.close();

      await signInOnThePage(page, careful.email, careful.password);
      const digits = page.locator('input[inputmode="numeric"]');
      await expect(digits).toHaveCount(6, { timeout: 45_000 });
      // A code is used once, so the next one is waited for.
      await nextStep();
      for (const [place, digit] of [...totp(secret)].entries()) await digits.nth(place).fill(digit);

      await expect(page).toHaveURL(new RegExp(`/app/accounts/${own}/settings/setup$`), { timeout: 45_000 });
      expect(Object.fromEntries(roles(await signedIn(page, own, helpdesk)))).toEqual({ [made.stranger.accountId]: 'agent', [own]: 'administrator' });
    } finally {
      await context.close();
    }
  });
});

// --- The answer does not tell who is known ----------------------------------

test.describe('The answer does not tell who is known', () => {
  test('A known e-mail', async ({ page }) => {
    const store = await storeOf('known');
    const { email } = store.merchant;
    const nobody = person('unknown').email;

    await askForLetter(page, nobody, website('known'));
    const said = await page.locator('body').innerText();
    await askForLetter(page, email, website('known'));
    expect(await page.locator('body').innerText()).toBe(said);

    linkIn(await signUpLetter(nobody));
    const letter = await signUpLetter(email);
    expect(letter.subject).toBe(LETTER.known);
    expect(letter.text).toContain('You already have one: sign in here.');
    expect(pathIn(letter)).toBe('/app/login?locale=en');
    expect(await accountsOf(email, password('known-store'))).toEqual([[store.accountId, 'administrator']]);
  });
});

// --- One mailbox has one website account ------------------------------------

test.describe('One mailbox has one website account', () => {
  test('The same mailbox under another spelling', async ({ page }) => {
    const { email } = person('box', 'gmail.com');
    const { accountId } = await signUpByEmail(page, email, { website: website('box'), password: password('box') });

    await forgetSession(page);
    const other = person('b.ox+shop', 'gmail.com').email;
    await askForLetter(page, other, website('second-box'));

    const letter = await signUpLetter(other);
    expect(letter.subject).toBe(LETTER.known);
    expect(pathIn(letter)).toBe('/app/login?locale=en');
    expect(await accountsOf(email, password('box'))).toEqual([[accountId, 'administrator']]);
  });

  test('First by e-mail, then by Google', async ({ page }) => {
    const { email } = person('fi.rst', 'gmail.com');
    const first = await signUpByEmail(page, email, { website: website('first'), password: password('first') });

    await forgetSession(page);
    const googles = person('first', 'gmail.com');
    await signUpWithGoogle(page, googles.email, { website: website('second'), account: { name: googles.name } });

    const { accountId, profile } = await arrivedAt(page);
    expect(accountId).toBe(first.accountId);
    expect(profile).toMatchObject({ id: first.profile.id, email });
    expect(roles(profile)).toEqual([[accountId, 'administrator']]);
    expect((await signInWith(email, password('first'))).status).toBe(200);
    // No user has the other spelling: an invitation makes them, with the name it gives.
    expect(await inviteAsStranger(googles)).toMatchObject({ confirmed: false, name: googles.name });
  });
});

// --- A new account is ready for its first conversation ----------------------

test.describe('A new account is ready for its first conversation', () => {
  test('From the sign-up to the first answer', async ({ page, playwright }) => {
    const { email, name } = person('first-chat');
    const site = website('first-chat');
    const { accountId, api } = await signUpByEmail(page, email, { website: site, password: password('first-chat'), name });

    // Their first page is the setup, with the code of the chat for their website.
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${accountId}/settings/setup$`));
    await expect(page.getByTestId('setup-website-code')).toContainText(`https://${site}`, { timeout: 45_000 });
    await expect(page.getByTestId('setup-connect')).toHaveCount(0);
    const code = await page.getByTestId('chat-code').textContent();

    // The store app is told of the account meanwhile: once, its website and
    // nothing of the person.
    await expect.poll(async () => (await websiteAccounts.told(accountId)).map(({ status, outcome }) => [status, outcome]), { timeout: 60_000 })
      .toEqual([[201, 'created']]);
    const [told] = await websiteAccounts.told(accountId);
    expect(told).toMatchObject({ signed: true, state: 'active', site_url: `https://${site}` });
    expect(told.fields).toEqual(['contract', 'created_at', 'helpdesk_url', 'site_url', 'state']);

    // They paste the code into a page of their website, and somebody writes there.
    const [question, answer] = [`Do you ship to Lviv? ${run}`, `Yes, every day. ${run}`];
    // The visitor has a browser of their own. With "test.use" this whole file would run
    // after website-sign-up.spec.mjs, which leaves nothing of the day's accounts.
    const visitors = await playwright.chromium.launch(storeBrowser.launchOptions);
    try {
      const shop = await visitors.newPage({ viewport: { width: 1280, height: 900 } });
      await shop.route(`${helpdesk}/e2e-own-site`, route =>
        route.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="en"><head><title>Own site</title></head><body><h1>Own site</h1>${code}</body></html>` })
      );
      await shop.goto(`${helpdesk}/e2e-own-site`);
      await waitForWidget(shop);
      await shop.evaluate(() => window.$chatwoot.toggle('open'));
      const chat = shop.frameLocator('#chatwoot_live_chat_widget');
      await chat.getByRole('button', { name: /^Start Conversation/i }).click();
      await chat.locator('#chat-input').fill(question);
      await chat.locator('#chat-input').press('Enter');

      // The person reads it in the dashboard and answers.
      const { id } = await conversationWith(api.within(accountId), question);
      await page.goto(`${helpdesk}/app/accounts/${accountId}/conversations/${id}`);
      await expect(page.locator('.conversation-panel').getByText(question)).toBeVisible({ timeout: 45_000 });
      const reply = page.locator('.reply-box');
      await reply.locator('.ProseMirror').first().fill(answer);
      await expect(reply.locator('.ProseMirror').first()).toContainText(answer);
      await reply.getByRole('button', { name: /^Send/ }).click();

      await expect(chat.locator('.agent-message-wrap .chat-bubble.agent').filter({ hasText: answer })).toBeVisible({ timeout: 45_000 });
      // The visitor reads who answered by the name they gave, and their e-mail nowhere.
      await expect(chat.locator('.agent-name').filter({ hasText: name })).toBeVisible();
      expect(await chat.locator('body').innerText()).not.toContain(email);
      const token = code.match(/websiteToken:"([^"]+)"/)[1];
      const team = await fetch(`${helpdesk}/api/v1/widget/inbox_members?website_token=${token}`);
      expect((await team.json()).payload.map(member => member.name)).toEqual([name]);
    } finally {
      await visitors.close();
    }
    expect(await websiteAccounts.told(accountId)).toHaveLength(1);
  });
});

// --- Letters are limited and their failure is seen --------------------------

test.describe('Letters are limited and their failure is seen', () => {
  test('Somebody floods a mailbox', async () => {
    const { email } = person('flooded');
    for (let attempt = 1; attempt <= 10; attempt += 1) {
      expect(await askForLetterQuickly(email, website('flooded')), `attempt ${attempt}`).toEqual({ status: 200, said: PAGE_SAYS.checkMail });
    }

    // Once the letter of a later attempt is there, the earlier ones had their turn.
    const { email: later } = person('after-the-flood');
    await askForLetterQuickly(later, website('flooded'));
    await signUpLetter(later);
    await seconds(5);
    expect((await signUpLetters(email)).map(({ subject }) => subject)).toEqual(Array(3).fill(LETTER.withLink));
  });

  test("The day's letters are asked for", async ({ page }) => {
    // The letters are counted by the day in UTC: all in the same one.
    const left = 86_400 - (Math.floor(Date.now() / 1000) % 86_400);
    if (left < 120) await seconds(left + 1);
    let answer;
    for (let number = 1; number <= LETTERS_A_DAY && answer?.status !== 422; number += 1) {
      answer = await askForLetterQuickly(person(`day-${number}`).email, website('day'));
    }
    expect(answer).toEqual({ status: 422, said: PAGE_SAYS.tooManyLetters });

    // The same for somebody nobody knows and for one with an account.
    const [nobody, known] = [person('late').email, person('new').email];
    const before = await signUpLetters(known);
    for (const email of [nobody, known]) {
      await openSignUp(page);
      await fillIn(page, { website: website('late'), email });
      await goOnByEmail(page);
      await onSignUpPage(page, PAGE_SAYS.tooManyLetters);
      await expect(page.locator('input[name="sign_up[email]"]')).toHaveValue(email);
    }
    await seconds(5);
    expect(await signUpLetters(nobody)).toEqual([]);
    expect(await signUpLetters(known)).toEqual(before);

    // One line for the operator, and nobody named in it.
    const lines = (await operatorsChat()).filter(line => line.includes('letters were asked for today (UTC)'));
    expect(lines).toHaveLength(1);
    expect(lines[0]).toContain(`${LETTERS_A_DAY} letters`);
    expect(lines[0]).not.toMatch(/@|example/);
  });
});
