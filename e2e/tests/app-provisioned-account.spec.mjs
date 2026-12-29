// Scenarios of behavior contract `app-provisioned-account`, grouped by
// requirement. Each test is named after its scenario;
// scripts/check-e2e-coverage.mjs relies on that.
//
// The store app is the stand-in of e2e/stand-in-app, which signs the three
// calls of docs/app-provisioning.md with the stack's secret. The stores are
// invented `myshopify.com` domains of this run: nothing here asks Shopify
// anything. The people are created by the calls themselves and get their
// passwords through the links the answers carry, so no user of the other
// files is touched. The emails a stranger registered and never confirmed are
// made by e2e/setup.rb, since the sign-up page is closed here.
//
// Six scenarios are not here, each named with its reason in the checker: the
// link's time passing, the request limits (the stack runs without
// Rack::Attack), a request failing half-way, a stranger's request at the same
// instant, and the two about the record of attempts (no address shows it). The
// stand-in
// hands each answer's provisioning header to the test, so the mark that tells
// this installation's answers from an unknown address is checked here too.
import { test, expect } from '@playwright/test';
import { storeApp, unprovisionedUrl, signInWith, setPassword, personApi, registered, openLetter } from '../lib/app.mjs';
import { addAtOnce, expectAsked, invite as askToJoin, joinAccount, linkIn, sayYes } from '../lib/invitation.mjs';

const run = (process.env.E2E_RUN || 'local').toLowerCase().replace(/[^a-z0-9]/g, '');
const store = name => `e2e-${run}-${name}.myshopify.com`;
const person = name => ({ email: `e2e-${run}-${name}@example.test`, name: `E2E ${name[0].toUpperCase()}${name.slice(1)}` });
const password = name => `Own-${name}-Passw0rd!`;
const helpdesk = (process.env.HELPDESK_URL || 'http://localhost:3000').replace(/\/$/, '');
const UNAUTHORIZED = { error: 'unauthorized' };
const NO_ACCOUNT = { error: 'no_account' };

// What the tests learn on the way and later ones use.
const made = {};

// A new store for a person the installation does not know, who then sets a
// password through the link of the answer.
async function storeWithAdministrator(storeName, personName, shop = {}) {
  const admin = person(personName);
  const answer = await storeApp.provision(store(storeName), { shop: { name: `Store ${storeName} ${run}`, ...shop }, admin });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(personName))).toBe(200);
  return { answer, admin, accountId: answer.body.account_id, api: await personApi(admin.email, password(personName)) };
}

// A request of contract version 2 that states the account's user limit: a
// number, or null for any number of users.
const limitedBody = (domain, admin, userLimit) => ({
  contract: 2,
  shop: { domain, name: `Store ${domain}`, locale: 'en', timezone: 'Etc/UTC' },
  admin: { ...admin, email_verified: true },
  userLimit,
});

// The same request when the app only states the limit and shows the answer to
// nobody: it sets up no password.
const statedBody = (domain, admin, userLimit, password_setup = false) => ({ ...limitedBody(domain, admin, userLimit), password_setup });

// A new store on a plan of `userLimit` users, its administrator signed in.
async function limitedStore(storeName, personName, userLimit) {
  const admin = person(personName);
  const answer = await storeApp.provision(store(storeName), { body: limitedBody(store(storeName), admin, userLimit) });
  expect(answer.status).toBe(201);
  expect(await setPassword(answer.body.password_setup_url, password(personName))).toBe(200);
  return { admin, accountId: answer.body.account_id, api: await personApi(admin.email, password(personName)) };
}

const invite = (shop, name) => shop.api.post(`/api/v1/accounts/${shop.accountId}/agents`, { ...person(name), role: 'agent' });
const within = shop => shop.api.within(shop.accountId);
const PLAN_TEXT = /up to 5 users.*paid plan/;

// A new store whose merchant's email a stranger registered and never
// confirmed: the store's account, and what the stranger has.
async function storeOfRegistered(name) {
  const stranger = registered(name);
  const answer = await storeApp.provision(store(`registered-${name}`), {
    shop: { name: `Registered ${name} ${run}` },
    admin: { email: stranger.email, name: `Merchant ${name}` },
  });
  expect([answer.status, answer.body.outcome, answer.body.admin_is_member]).toEqual([201, 'created', true]);
  return { stranger, domain: store(`registered-${name}`), accountId: answer.body.account_id, link: answer.body.password_setup_url };
}

// The merchant presses "Open" in Shopify and is in the store's account, with
// no question on the way; the profile of the session the browser got.
async function comesFromShopify(page, domain, email, accountId) {
  const answer = await storeApp.entry(domain, { staff: { email } });
  expect(answer.status).toBe(200);
  await page.goto(answer.body.entry_url);
  await expect(page).toHaveURL(new RegExp(`/app/accounts/${accountId}(/|$)`), { timeout: 45_000 });
  const cookie = (await page.context().cookies(helpdesk)).find(entry => entry.name === 'cw_d_session_info');
  const all = JSON.parse(decodeURIComponent(cookie.value));
  const headers = Object.fromEntries(['access-token', 'token-type', 'client', 'expiry', 'uid'].map(header => [header, all[header]]));
  const profile = await fetch(`${helpdesk}/api/v1/profile`, { headers });
  expect(profile.status).toBe(200);
  return profile.json();
}

test.describe.configure({ mode: 'serial' });

test.describe("The app's request creates an account for a store", () => {
  test('A store without an account', async () => {
    const admin = person('alex');
    const name = `Maple & Oak ${run}`;
    const answer = await storeApp.provision(store('maple'), { shop: { name, locale: 'en', timezone: 'America/New_York' }, admin });

    expect(answer.status).toBe(201);
    expect(answer.body).toMatchObject({ contract: 2, helpdesk_url: helpdesk, state: 'active', outcome: 'created', admin_is_member: true });
    expect(answer.provisioning).toBe('1');
    expect(Number.isInteger(answer.body.account_id)).toBe(true);
    expect(Number.isNaN(Date.parse(answer.body.created_at))).toBe(false);

    // The staff member gets in (with the password of the answer's link) and
    // finds an account named after the store, theirs to administer.
    expect(await setPassword(answer.body.password_setup_url, password('alex'))).toBe(200);
    const alex = await personApi(admin.email, password('alex'));
    expect(await alex.accounts()).toEqual([expect.objectContaining({ id: answer.body.account_id, name, role: 'administrator' })]);
    expect(await alex.opens(answer.body.account_id)).toBe(200);
    made.maple = { accountId: answer.body.account_id, createdAt: answer.body.created_at, name, alex };
  });

  test('The email is not verified', async () => {
    const admin = person('unverified');
    for (const email_verified of [false, null, 'true']) {
      const answer = await storeApp.provision(store('unverified'), { admin: { ...admin, email_verified } });
      expect(answer.status).toBe(422);
      expect(answer.body.error).toBe('admin_email_unverified');
      expect(answer.body.message).toBeTruthy();
      expect(answer.body.account_id).toBeUndefined();
    }
    const status = await storeApp.status(store('unverified'));
    expect([status.status, status.body]).toEqual([404, NO_ACCOUNT]);
    // No confirmed user came of it: a later valid request for that person
    // carries a password link, which one the installation knew would not get.
    const later = await storeApp.provision(store('verified-later'), { admin });
    expect(later.status).toBe(201);
    expect(later.body.password_setup_url).toBeTruthy();
  });

  test("The store's domain is not a Shopify domain", async () => {
    for (const domain of [`e2e-${run}.example.com`, `e2e-${run}.myshopify.com.example.com`]) {
      const answer = await storeApp.provision(domain, { admin: person('elsewhere') });
      expect(answer.status).toBe(422);
      expect(answer.body.error).toBe('shop_domain_invalid');
      expect(answer.body.message).toBeTruthy();
      expect((await storeApp.status(domain)).status).toBe(404);
    }
    // A body that names another store than the address does.
    const mixed = await storeApp.provision(store('address'), { shop: { domain: store('body') }, admin: person('elsewhere') });
    expect([mixed.status, mixed.body.error]).toEqual([422, 'shop_domain_invalid']);
    for (const name of ['address', 'body']) expect((await storeApp.status(store(name))).body).toEqual(NO_ACCOUNT);
    expect((await signInWith(person('elsewhere').email, password('elsewhere'))).status).toBe(401);
  });
});

test.describe('A store has one account', () => {
  test('The request is repeated', async () => {
    const answer = await storeApp.provision(store('maple'), { shop: { name: 'Another name' }, admin: person('alex') });

    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ account_id: made.maple.accountId, outcome: 'existed', state: 'active', created_at: made.maple.createdAt, admin_is_member: true });
    // Alex has signed in, so no new link either.
    expect(answer.body.password_setup_url).toBeUndefined();
    // One account for the store, under the name it had.
    expect(await made.maple.alex.accounts()).toEqual([expect.objectContaining({ id: made.maple.accountId, name: made.maple.name })]);
    // The store is the same store whatever the case of its letters.
    const upper = await storeApp.provision(store('maple').toUpperCase(), { shop: { domain: store('maple').toUpperCase() }, admin: person('alex') });
    expect([upper.status, upper.body.account_id, upper.body.outcome]).toEqual([200, made.maple.accountId, 'existed']);
  });

  test('Two requests at the same moment', async () => {
    const admin = person('twin');
    const answers = await Promise.all([1, 2].map(() => storeApp.provision(store('twins'), { shop: { name: `Twins ${run}` }, admin })));

    expect(answers.map(answer => answer.status).sort()).toEqual([200, 201]);
    expect(answers.map(answer => answer.body.outcome).sort()).toEqual(['created', 'existed']);
    expect(answers[0].body.account_id).toBe(answers[1].body.account_id);
    // The same person, who has not signed in yet: the later answer's link
    // replaced the first one.
    const link = outcome => answers.find(answer => answer.body.outcome === outcome).body.password_setup_url;
    expect(await setPassword(link('created'), password('twin'))).toBe(422);
    expect(await setPassword(link('existed'), password('twin'))).toBe(200);
    const twin = await personApi(admin.email, password('twin'));
    expect((await twin.accounts()).map(account => account.id)).toEqual([answers[0].body.account_id]);
  });

  test('Another person asks for a store that has an account', async () => {
    const answer = await storeApp.provision(store('maple'), { admin: person('sam') });

    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ account_id: made.maple.accountId, outcome: 'existed', admin_is_member: false });
    expect(answer.body.password_setup_url).toBeUndefined();
    expect(await made.maple.alex.members(made.maple.accountId)).toEqual([{ email: person('alex').email, role: 'administrator' }]);
  });
});

test.describe('The first administrator is the person the app names', () => {
  test('A person new to the installation', async () => {
    const admin = person('nina');
    const answer = await storeApp.provision(store('nina'), { shop: { name: `Nina's ${run}` }, admin });
    expect(answer.status).toBe(201);

    // No password signs them in before they set one. (That no letter is sent
    // is shown by the request specs: this stack has no mailbox to look into.)
    for (const guess of ['', 'password', 'Password1!', admin.email, admin.name]) {
      expect((await signInWith(admin.email, guess)).status).toBe(401);
    }
    expect(await setPassword(answer.body.password_setup_url, password('nina'))).toBe(200);
    const nina = await personApi(admin.email, password('nina'));
    expect(await nina.profile()).toMatchObject({ email: admin.email, name: admin.name, confirmed: true });
    expect(await nina.accounts()).toEqual([expect.objectContaining({ id: answer.body.account_id, role: 'administrator' })]);
    made.nina = { accountId: answer.body.account_id, api: nina };
  });

  test('A person the installation already knows', async () => {
    const admin = person('nina');
    const answer = await storeApp.provision(store('nina-second'), { shop: { name: `Nina's second ${run}` }, admin: { ...admin, name: 'Another Name' } });

    expect([answer.status, answer.body.outcome]).toEqual([201, 'created']);
    // The same password as before, the same name, and both accounts.
    const nina = await personApi(admin.email, password('nina'));
    expect((await nina.profile()).name).toBe(admin.name);
    const accounts = await nina.accounts();
    expect(accounts.map(account => [account.id, account.role]).sort()).toEqual(
      [
        [made.nina.accountId, 'administrator'],
        [answer.body.account_id, 'administrator'],
      ].sort()
    );
    expect(await nina.opens(made.nina.accountId)).toBe(200);
    expect(await nina.opens(answer.body.account_id)).toBe(200);
    // The session she had before is still hers, and opens the new account too.
    expect(await made.nina.api.opens(answer.body.account_id)).toBe(200);
  });

  test('The app gives no name', async () => {
    for (const [index, name] of [null, ''].entries()) {
      const admin = { email: person(`nameless-${index}`).email, name };
      const answer = await storeApp.provision(store(`nameless-${index}`), { shop: { name: `Nameless ${index} ${run}` }, admin });
      expect([answer.status, answer.body.outcome]).toEqual([201, 'created']);

      expect(await setPassword(answer.body.password_setup_url, password(`nameless-${index}`))).toBe(200);
      const nameless = await personApi(admin.email, password(`nameless-${index}`));
      expect(await nameless.profile()).toMatchObject({ email: admin.email, name: admin.email.split('@')[0] });
      expect(await nameless.accounts()).toEqual([expect.objectContaining({ id: answer.body.account_id, role: 'administrator' })]);
    }
  });

  test('The email was registered by somebody else', async ({ page }) => {
    const { stranger, domain, accountId } = await storeOfRegistered('home');
    expect((await signInWith(stranger.email, stranger.password)).status).toBe(401);

    const profile = await comesFromShopify(page, domain, stranger.email, accountId);

    expect(profile).toMatchObject({ email: stranger.email, name: 'Merchant home', confirmed: true });
    expect(profile.accounts).toEqual([expect.objectContaining({ id: accountId, role: 'administrator' })]);
    expect((await signInWith(stranger.email, stranger.password)).status).toBe(401);
  });
});

test.describe('A new administrator can set a password of their own', () => {
  test('The new administrator sets a password', async ({ page }) => {
    const admin = person('paula');
    const answer = await storeApp.provision(store('paula'), { shop: { name: `Paula's ${run}` }, admin });
    expect(answer.status).toBe(201);
    expect(answer.body.password_setup_url.startsWith(`${helpdesk}/app/auth/password/edit?reset_password_token=`)).toBe(true);

    await page.goto(answer.body.password_setup_url);
    await page.locator('input[name="password"]').fill(password('paula'));
    await page.locator('input[name="confirm_password"]').fill(password('paula'));
    await page.locator('button[type="submit"]').click();
    await page.waitForURL(url => !url.pathname.includes('/auth/password'), { timeout: 45_000 });

    // The login page, as somebody who has only their email and that password.
    await page.context().clearCookies();
    await page.goto('/app/login');
    await page.locator('input[name="email_address"], input[type="email"]').fill(admin.email);
    await page.locator('input[type="password"]').fill(password('paula'));
    await page.locator('button[type="submit"]').click();
    await expect(page).toHaveURL(new RegExp(`/app/accounts/${answer.body.account_id}(/|$)`), { timeout: 45_000 });
    made.paula = { link: answer.body.password_setup_url, accountId: answer.body.account_id };
  });

  test('The link is used twice', async () => {
    const admin = person('paula');
    expect(await setPassword(made.paula.link, password('second'))).toBe(422);

    expect((await signInWith(admin.email, password('second'))).status).toBe(401);
    expect((await signInWith(admin.email, password('paula'))).status).toBe(200);
  });

  test('A person the installation already knew gets no link', async () => {
    const admin = person('paula');
    const answer = await storeApp.provision(store('paula-second'), { shop: { name: `Paula's second ${run}` }, admin });

    expect([answer.status, answer.body.outcome]).toEqual([201, 'created']);
    expect('password_setup_url' in answer.body).toBe(false);
    expect((await signInWith(admin.email, password('paula'))).status).toBe(200);
  });

  test('A person whose email was registered but never confirmed gets a link', async () => {
    const { stranger, accountId, link } = await storeOfRegistered('link');

    expect(await setPassword(link, password('merchant'))).toBe(200);

    const merchant = await personApi(stranger.email, password('merchant'));
    expect(await merchant.opens(accountId)).toBe(200);
    expect((await signInWith(stranger.email, stranger.password)).status).toBe(401);
  });

  test('The first answer was lost', async () => {
    const admin = person('lucas');
    const first = await storeApp.provision(store('lucas'), { shop: { name: `Lucas ${run}` }, admin });
    expect(first.status).toBe(201);

    // The app never saw that answer and asks again under a new request id.
    const again = await storeApp.provision(store('lucas'), { shop: { name: `Lucas ${run}` }, admin });
    expect(again.status).toBe(200);
    expect(again.body).toMatchObject({ account_id: first.body.account_id, outcome: 'existed', admin_is_member: true });
    expect(again.body.password_setup_url).toBeTruthy();
    expect(again.body.password_setup_url).not.toBe(first.body.password_setup_url);

    expect(await setPassword(first.body.password_setup_url, password('lucas'))).toBe(422);
    expect(await setPassword(again.body.password_setup_url, password('lucas'))).toBe(200);
    const lucas = await personApi(admin.email, password('lucas'));
    expect(await lucas.accounts()).toEqual([expect.objectContaining({ id: first.body.account_id, role: 'administrator' })]);

    // Once they have signed in, nobody gets a link for them any more.
    const later = await storeApp.provision(store('lucas'), { admin });
    expect([later.status, later.body.outcome, later.body.admin_is_member]).toEqual([200, 'existed', true]);
    expect(later.body.password_setup_url).toBeUndefined();
  });
});

test.describe('An unconfirmed user is made safe before it is given anything', () => {
  const reads = async (headers, path) => (await fetch(`${helpdesk}${path}`, { headers })).status;

  test('The stranger holds a session and an API key', async () => {
    const held = [registered('keys').session, registered('keys').key];
    for (const headers of held) expect(await reads(headers, '/api/v1/profile')).toBe(200);

    const { accountId } = await storeOfRegistered('keys');

    for (const headers of held) {
      expect(await reads(headers, `/api/v1/accounts/${accountId}/conversations`)).toBe(401);
      expect(await reads(headers, '/api/v1/profile')).toBe(401);
    }
  });

  test('The stranger turned on a second factor', async ({ page }) => {
    const { stranger, domain, accountId } = await storeOfRegistered('factor');

    const profile = await comesFromShopify(page, domain, stranger.email, accountId);

    expect(profile.email).toBe(stranger.email);
  });

  test('The stranger asked to move the user to their own email', async () => {
    const { stranger, accountId, link } = await storeOfRegistered('moved');

    expect(await openLetter(stranger.letter)).toBe(422);

    expect(await setPassword(link, password('merchant'))).toBe(200);
    const merchant = await personApi(stranger.email, password('merchant'));
    expect((await merchant.profile()).email).toBe(stranger.email);
    expect(await merchant.opens(accountId)).toBe(200);
  });

  test('The person is no user of the account there is', async () => {
    const outsider = registered('outsider');

    const answer = await storeApp.provision(store('maple'), { admin: { email: outsider.email, name: 'Outsider' } });

    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ account_id: made.maple.accountId, outcome: 'existed', admin_is_member: false });
    expect(answer.body.password_setup_url).toBeUndefined();
    // Whoever holds the user holds it as before, and it opens nothing of the store.
    for (const headers of [outsider.session, outsider.key]) {
      expect(await reads(headers, '/api/v1/profile')).toBe(200);
      expect(await reads(headers, `/api/v1/accounts/${made.maple.accountId}/conversations`)).toBe(401);
    }
  });

  test('Two requests at the same moment', async () => {
    const admin = { email: registered('twins').email, name: 'Merchant twins' };
    const answers = await Promise.all(['first', 'second'].map(name => storeApp.provision(store(`registered-twins-${name}`), { admin })));

    expect(answers.map(answer => answer.status)).toEqual([201, 201]);
    // Made safe by one of them, whose answer has the link; the other found a
    // confirmed user and left the link as it was.
    const links = answers.map(answer => answer.body.password_setup_url).filter(Boolean);
    expect(links).toHaveLength(1);
    expect(await setPassword(links[0], password('merchant'))).toBe(200);
    const merchant = await personApi(admin.email, password('merchant'));
    expect((await merchant.accounts()).map(account => account.id).sort()).toEqual(answers.map(answer => answer.body.account_id).sort());
  });
});

test.describe('Accounts an unconfirmed user never said yes to are left', () => {
  // A colleague of the stranger, in the account the registration made.
  const colleague = () => personApi(registered('colleague').email, registered('colleague').password);

  test('The account made at the registration', async () => {
    const other = await colleague();
    const [own] = await other.accounts();
    const { stranger, accountId, link } = await storeOfRegistered('account');

    expect(await setPassword(link, password('merchant'))).toBe(200);
    const merchant = await personApi(stranger.email, password('merchant'));
    expect((await merchant.accounts()).map(account => account.id)).toEqual([accountId]);
    expect(await merchant.opens(own.id)).toBe(401);
    // The account is still there for whoever else is in it.
    expect(await other.opens(own.id)).toBe(200);
    const members = (await other.members(own.id)).map(member => member.email);
    expect(members).toContain(registered('colleague').email);
    expect(members).not.toContain(stranger.email);
  });

  test('An account that added the person', async ({ page }) => {
    // As before people were asked first: a member whom nobody confirmed.
    const other = await storeWithAdministrator('adder', 'adam');
    const admin = person('added');
    const added = await addAtOnce({ email: other.admin.email, password: password('adam') }, other.accountId, admin);
    expect(added.confirmed).toBe(false);
    expect((await other.api.patch(`/api/v1/accounts/${other.accountId}`, { enforce_mfa: true })).status).toBe(200);

    const answer = await storeApp.provision(store('added'), { admin });

    expect(answer.status).toBe(201);
    const { accounts } = await comesFromShopify(page, store('added'), admin.email, answer.body.account_id);
    expect(accounts.map(account => [account.id, account.role])).toEqual([[answer.body.account_id, 'administrator']]);
  });
});

test.describe('Only the app can ask', () => {
  test('A request without a valid signature', async () => {
    const answer = await storeApp.provision(store('forged'), { admin: person('forger'), wrong_signature: true });
    expect([answer.status, answer.body, answer.provisioning]).toEqual([401, UNAUTHORIZED, '1']);

    for (const call of ['status', 'removal']) {
      const refused = await storeApp[call](store('maple'), { wrong_signature: true });
      expect([refused.status, refused.body]).toEqual([401, UNAUTHORIZED]);
    }
    // Requests with no signature at all, as anybody could send them.
    const bare = await fetch(`${helpdesk}/inclamo/provisioning/stores/${store('forged')}`, { method: 'PUT', headers: { 'Content-Type': 'application/json' }, body: '{}' });
    expect([bare.status, bare.headers.get('x-inclamo-provisioning')]).toEqual([401, '1']);

    expect((await storeApp.status(store('forged'))).body).toEqual(NO_ACCOUNT);
    expect((await storeApp.status(store('maple'))).body.state).toBe('active');
  });

  test('A stale request', async () => {
    const answer = await storeApp.provision(store('stale'), { admin: person('late'), stale: true });

    // The same answer as for a wrong signature: nothing says which check failed.
    expect([answer.status, answer.body]).toEqual([401, UNAUTHORIZED]);
    expect((await storeApp.status(store('stale'))).body).toEqual(NO_ACCOUNT);
  });

  test('The same request delivered twice', async () => {
    const request = { shop: { name: `Twice ${run}` }, admin: person('twice') };
    const first = await storeApp.provision(store('twice'), request);
    const second = await storeApp.provision(store('twice'), { ...request, request_id: first.request_id });

    expect(first.status).toBe(201);
    expect([second.status, second.body]).toEqual([first.status, first.body]);
    // Nothing was made a second time: the store has the one account, and a
    // new request finds it.
    const fresh = await storeApp.provision(store('twice'), request);
    expect([fresh.status, fresh.body.outcome, fresh.body.account_id]).toEqual([200, 'existed', first.body.account_id]);
    made.twice = { requestId: first.request_id };
  });

  test('A key reused for another store', async () => {
    const answer = await storeApp.provision(store('reused'), { shop: { name: `Twice ${run}` }, admin: person('twice'), request_id: made.twice.requestId });

    // Refused as a reused key, which the app can tell from a wrong secret.
    expect([answer.status, answer.body, answer.provisioning]).toEqual([409, { error: 'request_id_reused' }, '1']);
    expect((await storeApp.status(store('reused'))).body).toEqual(NO_ACCOUNT);
  });
});

test.describe('Removing the app suspends the account', () => {
  test('The app is removed', async () => {
    // Rita administers two stores; the first one has twelve conversations.
    const river = await storeWithAdministrator('river', 'rita');
    const second = await storeApp.provision(store('rita-second'), { shop: { name: `Rita's second ${run}` }, admin: river.admin });
    expect(second.status).toBe(201);
    await river.api.fill(river.accountId, 12, `${run}-river`);
    expect(await river.api.conversationCount(river.accountId)).toBe(12);
    made.river = { accountId: river.accountId, otherAccountId: second.body.account_id, rita: river.api };

    const answer = await storeApp.removal(store('river'));

    expect([answer.status, answer.body]).toEqual([200, { contract: 2, state: 'suspended' }]);
    expect((await storeApp.status(store('river'))).body).toMatchObject({ account_id: river.accountId, state: 'suspended' });
    expect(await river.api.opens(river.accountId)).toBe(401);
    // That its conversations, contacts and settings are still stored is what
    // "The store installs the app again" finds when the account is back.
  });

  test('The notice is repeated', async () => {
    const answer = await storeApp.removal(store('river'));

    expect([answer.status, answer.body]).toEqual([200, { contract: 2, state: 'suspended' }]);
    expect((await storeApp.status(store('river'))).body).toMatchObject({ account_id: made.river.accountId, state: 'suspended' });
    expect(await made.river.rita.opens(made.river.accountId)).toBe(401);
    // A notice for a store that never had an account is answered as done too.
    const unknown = await storeApp.removal(store('never'));
    expect([unknown.status, unknown.body]).toEqual([200, { contract: 2, state: 'none' }]);
  });

  test('A user of two accounts', async () => {
    const { rita, accountId, otherAccountId } = made.river;

    expect(await rita.opens(accountId)).toBe(401);
    expect(await rita.opens(otherAccountId)).toBe(200);
    // Signing in again works too, and shows the other account as theirs.
    const again = await personApi(person('rita').email, password('rita'));
    expect(await again.opens(otherAccountId)).toBe(200);
  });
});

test.describe('Installing again restores the same account', () => {
  test('The store installs the app again', async () => {
    const answer = await storeApp.provision(store('river'), { shop: { name: 'A name the store has now' }, admin: person('rita') });

    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ account_id: made.river.accountId, outcome: 'restored', state: 'active' });
    expect(answer.body.password_setup_url).toBeUndefined();
    expect((await storeApp.status(store('river'))).body.state).toBe('active');
    const { rita, accountId } = made.river;
    expect(await rita.opens(accountId)).toBe(200);
    expect(await rita.conversationCount(accountId)).toBe(12);
    // The inbox the conversations came through is there as it was.
    expect(((await rita.get(`/api/v1/accounts/${accountId}/inboxes`)).body.payload || []).map(inbox => inbox.name)).toContain('Store chat');
  });

  test('Another person installs again', async () => {
    const { rita, accountId } = made.river;
    expect((await storeApp.removal(store('river'))).body.state).toBe('suspended');
    const admin = person('nora');

    const answer = await storeApp.provision(store('river'), { admin });

    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ account_id: accountId, outcome: 'restored', state: 'active' });
    // Nora is new to the installation, so she gets the link, and gets in.
    expect(await setPassword(answer.body.password_setup_url, password('nora'))).toBe(200);
    const nora = await personApi(admin.email, password('nora'));
    expect(await nora.opens(accountId)).toBe(200);
    expect(await nora.conversationCount(accountId)).toBe(12);
    const byEmail = (a, b) => a.email.localeCompare(b.email);
    expect((await rita.members(accountId)).sort(byEmail)).toEqual(
      [
        { email: admin.email, role: 'administrator' },
        { email: person('rita').email, role: 'administrator' },
      ].sort(byEmail)
    );
  });

  test('A new person installs again into a full account', async () => {
    // A plan of two users, both taken.
    const elm = await limitedStore('elm', 'emma', 2);
    await joinAccount(within(elm), person('eli'));
    expect((await storeApp.removal(store('elm'))).body.state).toBe('suspended');

    const refused = await storeApp.provision(store('elm'), { body: limitedBody(store('elm'), person('ezra'), 2) });

    expect([refused.status, refused.body.error]).toEqual([422, 'user_limit_reached']);
    expect((await storeApp.status(store('elm'))).body.state).toBe('suspended');
    expect(await signInWith(person('ezra').email, password('ezra'))).toMatchObject({ status: 401 });

    const restored = await storeApp.provision(store('elm'), { body: limitedBody(store('elm'), elm.admin, 2) });
    expect(restored.body).toMatchObject({ account_id: elm.accountId, outcome: 'restored', state: 'active' });
    expect((await elm.api.members(elm.accountId)).map(member => member.email).sort()).toEqual([person('eli').email, elm.admin.email].sort());
  });
});

test.describe('The app sets how many users an account may have', () => {
  test('A store on a plan of five users', async () => {
    const linden = await limitedStore('linden', 'lena', 5);
    made.linden = linden;

    const letters = [];
    for (const name of ['lin1', 'lin2', 'lin3', 'lin4']) letters.push(await askToJoin(within(linden), person(name)));
    const refused = await invite(linden, 'lin5');

    expect(refused.status).toBe(402);
    expect(refused.body.error).toMatch(PLAN_TEXT);
    expect(await linden.api.members(linden.accountId)).toHaveLength(1);
    for (const letter of letters) expect((await sayYes(linkIn(letter))).status).toBe(302);
    expect(await linden.api.members(linden.accountId)).toHaveLength(5);
  });

  test('The store moves to a plan without a limit', async () => {
    const { linden } = made;
    const answer = await storeApp.provision(store('linden'), { body: limitedBody(store('linden'), linden.admin, null) });
    expect([answer.status, answer.body.outcome]).toEqual([200, 'existed']);

    await joinAccount(within(linden), person('lin5'));
    expect(await linden.api.members(linden.accountId)).toHaveLength(6);
  });

  test('An account has more users than its new limit', async () => {
    const { linden } = made;
    await joinAccount(within(linden), person('lin6'));

    const answer = await storeApp.provision(store('linden'), { body: limitedBody(store('linden'), linden.admin, 5) });

    expect([answer.status, answer.body.outcome]).toEqual([200, 'existed']);
    expect(await linden.api.members(linden.accountId)).toHaveLength(7);
    const refused = await invite(linden, 'lin7');
    expect(refused.status).toBe(402);
    expect(refused.body.error).toMatch(PLAN_TEXT);
    expect(await linden.api.members(linden.accountId)).toHaveLength(7);
  });

  test('A limit that does not read', async () => {
    const { linden } = made;
    const answer = await storeApp.provision(store('linden'), { body: limitedBody(store('linden'), linden.admin, 0) });

    expect([answer.status, answer.body.error]).toEqual([422, 'user_limit_invalid']);
    // Still five: the seventh user's place is not there, and the eighth is refused.
    const refused = await invite(linden, 'lin7');
    expect([refused.status, refused.body.error]).toEqual([402, expect.stringMatching(PLAN_TEXT)]);
  });
});

test.describe("A request can leave the person's way in alone", () => {
  test('The person has a link they have not opened', async () => {
    const admin = person('wanda');
    const first = await storeApp.provision(store('hazel'), { body: limitedBody(store('hazel'), admin, 5) });
    expect(first.status).toBe(201);

    const stated = await storeApp.provision(store('hazel'), { body: statedBody(store('hazel'), admin, 2) });

    expect(stated.status).toBe(200);
    expect(stated.body).toMatchObject({ account_id: first.body.account_id, outcome: 'existed', state: 'active', admin_is_member: true });
    expect('password_setup_url' in stated.body).toBe(false);
    expect(await setPassword(first.body.password_setup_url, password('wanda'))).toBe(200);
    const hazel = { admin, accountId: first.body.account_id, api: await personApi(admin.email, password('wanda')) };
    // Two users now, not five. The second is a member whom nobody confirmed, as
    // before people were asked first.
    await addAtOnce({ email: admin.email, password: password('wanda') }, hazel.accountId, person('wes'));
    expect((await invite(hazel, 'wilma')).status).toBe(402);
    made.hazel = hazel;
  });

  test('The person has not confirmed the email', async () => {
    const { hazel } = made;
    const wes = async () => (await hazel.api.get(`/api/v1/accounts/${hazel.accountId}/agents`)).body.find(member => member.email === person('wes').email);
    expect((await wes()).confirmed).toBe(false);

    const stated = await storeApp.provision(store('hazel'), { body: statedBody(store('hazel'), person('wes'), 2) });

    expect([stated.status, stated.body.outcome, stated.body.admin_is_member]).toEqual([200, 'existed', true]);
    expect('password_setup_url' in stated.body).toBe(false);
    // Neither made safe nor confirmed; that their letter still opens is shown by
    // the request specs.
    expect((await wes()).confirmed).toBe(false);
  });

  test('The person is no user of the account', async () => {
    const { hazel } = made;
    const stated = await storeApp.provision(store('hazel'), { body: statedBody(store('hazel'), person('winnie'), 3) });

    expect([stated.status, stated.body.outcome, stated.body.admin_is_member]).toEqual([200, 'existed', false]);
    expect('password_setup_url' in stated.body).toBe(false);
    expect((await hazel.api.members(hazel.accountId)).map(member => member.email).sort()).toEqual([person('wes').email, hazel.admin.email].sort());
    // The limit is three now, so there is a place for one more.
    expectAsked(await invite(hazel, 'wilma'));
    expect((await invite(hazel, 'walter')).status).toBe(402);
  });

  test('The store has no account', async () => {
    const admin = person('willa');
    const refused = await storeApp.provision(store('no-account'), { body: statedBody(store('no-account'), admin, 5) });

    expect([refused.status, refused.body.error]).toEqual([422, 'no_account']);
    expect(refused.body.message).toBeTruthy();
    expect((await storeApp.status(store('no-account'))).body).toEqual(NO_ACCOUNT);
    // No user came of it either: the request that makes the account creates
    // the person, who gets a link.
    const later = await storeApp.provision(store('no-account'), { body: limitedBody(store('no-account'), admin, 5) });
    expect([later.status, later.body.outcome]).toEqual([201, 'created']);
    expect(later.body.password_setup_url).toBeTruthy();
  });

  test('The app was removed from the store', async () => {
    const { hazel } = made;
    expect((await storeApp.removal(store('hazel'))).body.state).toBe('suspended');

    const refused = await storeApp.provision(store('hazel'), { body: statedBody(store('hazel'), hazel.admin, 5) });

    expect([refused.status, refused.body.error]).toEqual([422, 'account_suspended']);
    expect(refused.body.message).toBeTruthy();
    expect((await storeApp.status(store('hazel'))).body).toMatchObject({ account_id: hazel.accountId, state: 'suspended' });
    expect(await hazel.api.opens(hazel.accountId)).toBe(401);
    const restored = await storeApp.provision(store('hazel'), { body: limitedBody(store('hazel'), hazel.admin, 3) });
    expect(restored.body).toMatchObject({ account_id: hazel.accountId, outcome: 'restored', state: 'active' });
    expect(await hazel.api.opens(hazel.accountId)).toBe(200);
  });

  test('A statement that does not read', async () => {
    const admin = person('wade');
    const first = await storeApp.provision(store('wisteria'), { body: limitedBody(store('wisteria'), admin, 1) });
    expect(first.status).toBe(201);

    for (const value of [null, 'false', 0]) {
      const refused = await storeApp.provision(store('wisteria'), { body: statedBody(store('wisteria'), admin, 5, value) });
      expect([refused.status, refused.body.error]).toEqual([422, 'password_setup_invalid']);
      expect(refused.body.message).toBeTruthy();
    }

    expect(await setPassword(first.body.password_setup_url, password('wade'))).toBe(200);
    const wisteria = { accountId: first.body.account_id, api: await personApi(admin.email, password('wade')) };
    expect((await invite(wisteria, 'walter')).status).toBe(402);
  });
});

test.describe('The app can ask what a store has', () => {
  test('A store with an active account', async () => {
    const answer = await storeApp.status(store('maple'));

    expect(answer.status).toBe(200);
    // These fields and no other: nothing about users or conversations.
    expect(answer.body).toEqual({ contract: 2, account_id: made.maple.accountId, helpdesk_url: helpdesk, state: 'active', created_at: made.maple.createdAt });
  });

  test('A store without an account', async () => {
    const answer = await storeApp.status(store('never'));

    // Marked as this installation's answer, so it is not "no provisioning here".
    expect([answer.status, answer.body, answer.provisioning]).toEqual([404, NO_ACCOUNT, '1']);
  });
});

test.describe('Provisioning exists only where the operator enabled it', () => {
  test('A self-hosted installation', async () => {
    const elsewhere = { helpdesk_url: unprovisionedUrl() };
    // The other helpdesk is up and is this installation without the secret.
    expect((await fetch(`${unprovisionedUrl()}/api`)).status).toBe(200);

    // Correctly signed with the secret the first helpdesk accepts, and not.
    for (const switches of [elsewhere, { ...elsewhere, wrong_signature: true }]) {
      const answers = [
        await storeApp.provision(store('self-hosted'), { admin: person('owner'), ...switches }),
        await storeApp.status(store('maple'), switches),
        await storeApp.removal(store('maple'), switches),
      ];
      expect(answers.map(answer => answer.status)).toEqual([404, 404, 404]);
      for (const answer of answers) {
        expect(answer.body?.error).not.toBe('no_account');
        // No provisioning mark: a 404 without it means "no provisioning here".
        expect(answer.provisioning).toBeNull();
      }
    }

    // Nothing was created or changed: both helpdesks share one database.
    expect((await storeApp.status(store('self-hosted'))).body).toEqual(NO_ACCOUNT);
    expect((await storeApp.status(store('maple'))).body.state).toBe('active');
    // And signing up stays closed there, as the installation set it.
    const signup = await fetch(`${unprovisionedUrl()}/api/v1/accounts`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ account_name: 'Walk-in', user_full_name: 'Walk In', email: person('walk-in').email, password: password('walk-in') }),
    });
    expect(signup.status).toBe(404);
  });
});
