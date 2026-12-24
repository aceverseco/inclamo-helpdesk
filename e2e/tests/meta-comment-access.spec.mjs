// Scenarios of behavior contract `meta-comment-access`: access to the comments
// of a Facebook Page and of the Instagram account linked to it, and the setup
// that starts them. Each describe is a requirement, each test one of its
// scenarios; scripts/check-e2e-coverage.mjs relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: it says what a Page's token may
// do, takes the Page's subscription, lists the Pages of a login and tells every
// call it received. Facebook's login window is answered in the browser. Every
// test connects Pages of its own in the account "E2E Comments" of e2e/setup.rb
// and removes them afterwards, because a setup ends only with its inbox.
//
// No private message can come in here: Chatwoot asks Meta itself who wrote it.
// That they go on is seen by what they need: the fields the Page sends the app,
// the access the helpdesk holds (the stand-in names the token of each call by a
// digest), the inbox not waiting to be connected again, and its AI agent.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, eventually, users, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { accountNamed, helpdeskUrl, within } from '../lib/website.mjs';
import { unprovisionedUrl } from '../lib/app.mjs';
import { standIn } from '../lib/agent.mjs';
import { meta, facebook, instagram, facebookLogin, digest, ALL_PERMISSIONS, LOGIN_PERMISSIONS, MESSAGING_FIELDS } from '../lib/meta.mjs';

const COMMENTS = '/inclamo/meta/comments';
const DRAFTS = { product_question: 'draft', link_request: 'draft' };
const LINKS_ALONE = { product_question: 'draft', link_request: 'automatic' };
// The kinds of comments nobody chooses for.
const FIXED = { complaint: 'staff', criticism: 'staff', insult: 'staff', spam: 'skip' };

let account;
let everywhere; // the administrator's API with whole addresses
let admin;
let agent;
let outsider; // an agent of the account without an inbox
let elsewhere; // the administrator in the second account
const connected = []; // [api, inbox id] of this test

test.describe.configure({ timeout: 180_000 });

test.beforeAll(async ({ playwright }) => {
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  everywhere = await apiAs(request, users.admin);
  account = await accountNamed(everywhere, 'E2E Comments');
  admin = within(everywhere, account);
  elsewhere = within(everywhere, await accountNamed(everywhere, 'E2E Comments Second'));
  agent = within(await apiAs(request, users.agent), account);
  outsider = within(await apiAs(request, users.secondAdmin), account);
  // What a run that broke off left on a stack that was kept.
  await admin.delete('/inclamo/ai/connection');
  for (const api of [admin, elsewhere]) {
    for (const inbox of (await api.get('/inboxes')).body.payload.filter(one => one.page_id)) await disconnect(api, inbox.id);
  }
});

test.beforeEach(() => meta.forget());

test.afterEach(async () => {
  for (const [api, inbox] of connected.splice(0)) await disconnect(api, inbox);
});

// --- helpers of this file ---------------------------------------------------

// Connects the Page as Chatwoot does once a person has chosen it.
async function register(api, shop, token) {
  const made = await api.post('/callbacks/register_facebook_page', { page_id: shop.page, inbox_name: shop.name, page_access_token: token, user_access_token: token });
  expect(made.status, JSON.stringify(made.body)).toBe(200);
  connected.push([api, made.body.id]);
  return made.body.id;
}

// A Page connected with an Instagram account, whose access holds `scopes`.
// Chatwoot asks for the Instagram account at an address no test reaches, so it
// comes with the login of the comments page.
async function connect(name, scopes = LOGIN_PERMISSIONS) {
  const shop = await meta.page(name);
  shop.inbox = await register(admin, shop, shop.token);
  const login = await meta.login({ on: shop, scopes, token: shop.token });
  const linked = await admin.post(`${COMMENTS}/access`, { source: facebook(shop), user_token: login.user_token });
  expect(linked.status, JSON.stringify(linked.body)).toBe(200);
  expect(linked.body.sources.map(source => source.id)).toEqual([facebook(shop), instagram(shop)]);
  return shop;
}

async function disconnect(api, inbox) {
  await api.delete(`/inboxes/${inbox}`);
  await eventually(async () => (await api.get('/inboxes')).body.payload, inboxes => !inboxes.some(one => one.id === inbox), { timeout: 60_000 });
}

// The comments page as the helpdesk gives it, with what Meta says now.
async function comments(api = admin) {
  const { status, body } = await api.get(`${COMMENTS}?fresh=1`);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}
const sourceOf = async (id, api = admin) => (await comments(api)).sources.find(source => source.id === id);

async function setUp(id, modes, api = admin) {
  const made = await api.post(COMMENTS, { source: id, modes });
  expect(made.status, JSON.stringify(made.body)).toBe(201);
  expect(made.body.source.setup.subscription).toMatchObject({ status: 'active', problem: null });
  return made.body.source.setup;
}

// Whose access the helpdesk holds now, by the digests of the tokens.
async function held(api = admin) {
  const before = (await meta.requests()).requests.length;
  await comments(api);
  return (await meta.requests()).requests.slice(before).filter(call => call.path.endsWith('/debug_token')).map(call => call.access);
}

// Private messages go on: their fields, the access named by `token`, and an
// inbox that does not wait to be connected again.
async function expectPrivateMessages(shop, token) {
  expect(await meta.fields(shop)).toEqual(expect.arrayContaining(MESSAGING_FIELDS));
  expect(await held()).toContain(digest(token));
  const inbox = (await admin.get('/inboxes')).body.payload.find(one => one.id === shop.inbox);
  expect(inbox.reauthorization_required).toBe(false);
}
const sorted = list => [...list].sort();
// What the helpdesk wrote at Meta: [fields] of every subscription it asked for.
const written = async () => (await meta.requests()).requests.filter(call => call.method !== 'GET').map(call => [call.method, sorted(call.form.subscribed_fields.split(','))]);

const card = (page, id) => page.locator(`[data-testid="comments-source"][data-source="${id}"]`);
const button = (page, id, action) => card(page, id).getByTestId(`comments-${action}`);
const expectState = (page, id, state) => expect(card(page, id)).toHaveAttribute('data-state', state, { timeout: 45_000 });
// What happens to each kind of comment, where `where` lists them.
const kinds = where => where.locator('[data-category]').evaluateAll(all => Object.fromEntries(all.map(one => [one.dataset.category, one.dataset.mode])));

// The page, showing what Meta says now: what it said within the last minute is remembered.
async function openComments(page, base = '') {
  await comments();
  await page.goto(`${base}/app/accounts/${account}/settings/comments`);
  await expect(page.getByTestId('comments-page')).toBeVisible({ timeout: 45_000 });
}

async function press(page, id, action) {
  await expect(button(page, id, action)).not.toHaveAttribute('aria-disabled', 'true');
  await button(page, id, action).click();
}

// Presses the login of a source; Facebook's window gives `token`. Answers what
// the helpdesk said of it.
async function logIn(page, popup, id, token, status = 200) {
  popup.gives(token);
  await page.waitForFunction(() => window.FB?.ready === true);
  const answer = page.waitForResponse(response => new URL(response.url()).pathname.endsWith(`${COMMENTS}/access`));
  await press(page, id, 'login');
  const response = await answer;
  expect(response.status()).toBe(status);
  return response.json();
}

const wizard = page => page.getByTestId('comments-wizard');
async function openWizard(page, id) {
  await press(page, id, 'setup');
  await expect(wizard(page)).toBeVisible();
  await expect(page.getByTestId('comments-mode-draft')).toBeChecked();
  await expect(page.getByTestId('comments-mode-automatic')).not.toBeChecked();
}
async function confirm(page) {
  await expect(page.getByTestId('comments-confirm')).not.toHaveAttribute('aria-disabled', 'true');
  const answer = page.waitForResponse(response => new URL(response.url()).pathname.endsWith(COMMENTS) && response.request().method() === 'POST');
  await page.getByTestId('comments-confirm').click();
  expect((await answer).status()).toBe(201);
  await expect(wizard(page)).toBeHidden();
}

// Nothing is wider than the window.
const expectNoSidewaysScroll = async page =>
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);

// --- Comment permissions are independent ------------------------------------

test.describe('Comment permissions are independent', () => {
  test('Declined extension', async ({ page }, info) => {
    const shop = await connect('Declined');
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    const popup = await facebookLogin(page);

    // The administrator comes to it from the menu.
    await signIn(page, users.admin);
    await page.goto(`/app/accounts/${account}/settings/canned-response/list`);
    await withWorkspaceTools(page, menu => menu.locator('a[href$="/settings/comments"]').click({ timeout: 45_000 }));
    await expect(page.getByTestId('comments-page')).toBeVisible({ timeout: 45_000 });
    for (const id of [onFacebook, onInstagram]) {
      await expectState(page, id, 'permission');
      await expect(button(page, id, 'setup')).toHaveCount(0);
    }
    await page.screenshot({ path: info.outputPath('comments-no-access.png') });

    // The person logs in and declines what is new: the login gives what the Page had.
    const declined = await meta.login({ on: shop, scopes: LOGIN_PERMISSIONS });
    await logIn(page, popup, onFacebook, declined.user_token);
    expect(popup.asked.map(({ scope, auth_type }) => [sorted(scope), auth_type])).toEqual([[sorted(ALL_PERMISSIONS), 'rerequest']]);
    await expect(card(page, onFacebook)).toContainText('Facebook did not allow everything');
    for (const id of [onFacebook, onInstagram]) {
      await expectState(page, id, 'permission');
      await expect(button(page, id, 'setup')).toHaveCount(0);
      expect(await admin.post(COMMENTS, { source: id, modes: DRAFTS })).toMatchObject({ status: 422, body: { error: 'permission_missing', source: { id, setup: null } } });
    }
    await expectPrivateMessages(shop, declined.tokens[0]);

    // The next time they allow Facebook's comments and decline Instagram's.
    const partly = await meta.login({ on: shop, scopes: ALL_PERMISSIONS.filter(name => name !== 'instagram_manage_comments') });
    await logIn(page, popup, onFacebook, partly.user_token);
    await expectState(page, onFacebook, 'off');
    await expect(button(page, onFacebook, 'setup')).toBeVisible();
    await expectState(page, onInstagram, 'permission');
    await expect(button(page, onInstagram, 'setup')).toHaveCount(0);
    await expectPrivateMessages(shop, partly.tokens[0]);

    // A login that would take Direct away is not taken, nor one without the
    // Page, nor one Meta does not know: the access the helpdesk holds stays.
    const fewer = await meta.login({ on: shop, scopes: ALL_PERMISSIONS.filter(name => name !== 'instagram_manage_messages') });
    expect(await logIn(page, popup, onInstagram, fewer.user_token, 422)).toMatchObject({ error: 'fewer_permissions', lost: ['instagram_manage_messages'] });
    await expect(card(page, onInstagram)).toContainText('The earlier access was kept');
    await expect(card(page, onInstagram)).toContainText('write in Instagram Direct');
    const without = await meta.login({ on: await meta.page('Someone else'), scopes: ALL_PERMISSIONS });
    expect(await logIn(page, popup, onInstagram, without.user_token, 422)).toMatchObject({ error: 'page_not_offered' });
    expect(await logIn(page, popup, onInstagram, 'e2e-person-token-unknown', 422)).toMatchObject({ error: 'login_refused' });
    await expectState(page, onFacebook, 'off');
    await expectState(page, onInstagram, 'permission');
    expect(await held()).toEqual([digest(partly.tokens[0])]);
    await expectPrivateMessages(shop, partly.tokens[0]);

    // The window was closed: nothing is asked of the helpdesk.
    const asked = [];
    page.on('request', request => request.url().includes(`${COMMENTS}/access`) && asked.push(request.url()));
    popup.gives(null);
    await press(page, onInstagram, 'login');
    await expect.poll(() => popup.asked.length).toBe(6);
    await expect(button(page, onInstagram, 'login')).not.toHaveAttribute('aria-disabled', 'true');
    expect(asked).toEqual([]);

    // Nothing was set up, and nothing was written at Meta.
    expect((await comments()).sources.map(source => source.setup)).toEqual([null, null]);
    expect(await written()).toEqual([]);
  });

  test('Independent sources', async ({ page }) => {
    const shop = await connect('Independent', ALL_PERMISSIONS);
    const other = await connect('Unanswered');
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    await setUp(onFacebook, DRAFTS);
    await setUp(onInstagram, LINKS_ALONE);

    // The permission still stands in the token's list, but for another
    // Instagram account. About the other Page Meta refuses the question, with
    // the code a dead token has too.
    await meta.grant(shop.token, { scopes: ALL_PERMISSIONS, targets: { instagram_manage_comments: ['17841400000000999'] } });
    await meta.answers(other.page, 'debug_token', 'token');

    const answers = [];
    page.on('response', response => response.url().includes('/inclamo/meta/') && answers.push(response.text().catch(() => '')));
    await facebookLogin(page);
    await signIn(page, users.admin);
    await openComments(page);

    await expectState(page, onFacebook, 'on');
    await expect(button(page, onFacebook, 'login')).toHaveCount(0);
    expect(await kinds(card(page, onFacebook))).toEqual(DRAFTS);
    await expectState(page, onInstagram, 'permission');
    await expect(button(page, onInstagram, 'login')).toBeVisible();
    await expect(card(page, onInstagram)).toContainText('Private messages are not affected');
    // The choice waits for the access to come back.
    expect(await kinds(card(page, onInstagram))).toEqual(LINKS_ALONE);
    await expectPrivateMessages(shop, shop.token);

    // What Meta does not say is said as that, not as access that was lost.
    for (const id of [facebook(other), instagram(other)]) {
      await expectState(page, id, 'unread');
      await expect(button(page, id, 'login')).toHaveCount(0);
      await expect(button(page, id, 'setup')).toHaveCount(0);
    }
    await meta.answers(other.page, 'debug_token', null);
    await press(page, facebook(other), 'check');
    await expectState(page, facebook(other), 'permission');
    await expectState(page, onFacebook, 'on');

    // Meta's access to Instagram's data ends on a day of its own, while the token lives on.
    await meta.grant(shop.token, { scopes: ALL_PERMISSIONS, data_access_expires_at: 1 });
    await openComments(page);
    await expectState(page, onInstagram, 'reconnect');
    await expect(button(page, onInstagram, 'login')).toBeVisible();
    expect(await kinds(card(page, onInstagram))).toEqual(LINKS_ALONE);
    await expectState(page, onFacebook, 'on');
    await expect(button(page, onFacebook, 'login')).toHaveCount(0);
    await expectPrivateMessages(shop, shop.token);

    // The page names abilities, never Meta's permissions; no answer holds a token.
    expect(await page.getByTestId('comments-page').innerText()).not.toMatch(/pages_|instagram_|business_management/);
    const all = (await Promise.all(answers)).join('\n');
    expect(all).toContain(onInstagram);
    expect(all).not.toMatch(/-token-|lasting-/);
  });
});

// --- A source starts with explicit setup ------------------------------------

test.describe('A source starts with explicit setup', () => {
  test('Direct already automatic', async ({ page }, info) => {
    const shop = await connect('Direct', ALL_PERMISSIONS);
    const onInstagram = instagram(shop);
    // The AI agent answers the private messages of the Page and its Instagram account.
    const live = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [shop.inbox] });
    expect(live.status, JSON.stringify(live.body)).toBe(201);
    const direct = async () => ({ bot: (await admin.get(`/inboxes/${shop.inbox}/agent_bot`)).body.agent_bot.id, connection: (await admin.get('/inclamo/ai/connection')).body.connection });
    try {
      const before = await direct();
      expect(before.connection).toMatchObject({ state: 'connected', inbox_ids: [shop.inbox] });
      await meta.forget();
      const sent = [];
      page.on('request', request => request.method() !== 'GET' && request.url().includes('/inclamo/meta/') && sent.push(request.url()));

      await signIn(page, users.admin);
      await openComments(page);
      await expectState(page, onInstagram, 'off');

      // Drafts are chosen, though Direct is automatic. Automatic sending needs a
      // choice of its own, and a second one of what it is for.
      await openWizard(page, onInstagram);
      await expect(wizard(page)).toContainText('Instagram');
      await page.screenshot({ path: info.outputPath('comments-wizard-who.png') });
      await page.getByTestId('comments-mode-automatic').check();
      for (const category of Object.keys(DRAFTS)) await expect(page.getByTestId(`comments-category-${category}`)).not.toBeChecked();
      await page.getByTestId('comments-next').click();
      await expect(wizard(page).getByRole('alert')).toBeVisible();
      await expect(page.getByTestId('comments-confirm')).toHaveCount(0);

      await page.getByTestId('comments-category-link_request').check();
      await page.getByTestId('comments-next').click();
      await expect(page.getByTestId('comments-confirm')).toBeVisible();
      expect(await kinds(wizard(page))).toEqual({ ...LINKS_ALONE, ...FIXED });
      await expect(wizard(page)).toContainText('The settings of private messages stay as they are');
      await page.screenshot({ path: info.outputPath('comments-wizard-check.png') });
      await page.getByTestId('comments-back').click();
      await expect(page.getByTestId('comments-category-link_request')).toBeChecked();
      await page.getByTestId('comments-cancel').click();
      await expect(wizard(page)).toBeHidden();

      // Opened anew, it begins with drafts again; closed at the last step it starts nothing either.
      await openWizard(page, onInstagram);
      await page.getByTestId('comments-next').click();
      await expect(page.getByTestId('comments-confirm')).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(wizard(page)).toBeHidden();
      await expectState(page, onInstagram, 'off');

      expect(sent).toEqual([]);
      expect((await comments()).sources.map(source => source.setup)).toEqual([null, null]);
      expect(await written()).toEqual([]);
      expect(sorted(await meta.fields(shop))).toEqual(sorted(MESSAGING_FIELDS));
      await expectPrivateMessages(shop, shop.token);
      expect(await direct()).toEqual(before);

      // Nor does a setup that is finished touch Direct.
      await setUp(onInstagram, DRAFTS);
      expect(await direct()).toEqual(before);
      expect((await sourceOf(facebook(shop))).setup).toBeNull();
    } finally {
      await admin.delete('/inclamo/ai/connection');
    }
  });

  test('Grant renewed', async ({ page }, info) => {
    const shop = await connect('Renewed', ALL_PERMISSIONS);
    const other = await meta.page('In the same login');
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    // The Page sends the app a field the helpdesk does not know: it is not its to take away.
    const fields = [...MESSAGING_FIELDS, 'message_reactions'];
    await meta.subscribe(shop, fields);
    await meta.forget();

    const popup = await facebookLogin(page);
    await signIn(page, users.admin);
    await openComments(page);
    await openWizard(page, onFacebook);
    await page.getByTestId('comments-next').click();
    await confirm(page);
    await expectState(page, onFacebook, 'on');
    await expect(card(page, onFacebook)).toBeFocused();
    await openWizard(page, onInstagram);
    await page.getByTestId('comments-mode-automatic').check();
    await page.getByTestId('comments-category-link_request').check();
    await page.getByTestId('comments-next').click();
    await confirm(page);
    await expectState(page, onInstagram, 'on');
    await page.screenshot({ path: info.outputPath('comments-on.png') });
    await page.setViewportSize({ width: 390, height: 844 });
    await expectNoSidewaysScroll(page);
    await page.screenshot({ path: info.outputPath('comments-on-phone.png') });
    await page.setViewportSize({ width: 1440, height: 900 });

    const setups = async () => (await comments()).sources.map(({ id, setup: { activated_at, activated_by, modes, subscription } }) => ({ id, activated_at, activated_by, modes, status: subscription.status }));
    const before = await setups();
    expect(before).toMatchObject([
      { id: onFacebook, activated_by: { id: admin.userId }, modes: { ...DRAFTS, ...FIXED }, status: 'active' },
      { id: onInstagram, activated_by: { id: admin.userId }, modes: { ...LINKS_ALONE, ...FIXED }, status: 'active' },
    ]);
    // Facebook's comments are a field of the Page beside all that was there; Instagram's need none.
    expect(sorted(await meta.fields(shop))).toEqual(sorted([...fields, 'feed']));
    expect(await written()).toEqual([['POST', sorted([...fields, 'feed'])]]);

    // Confirming twice is once; another choice for a source that has started is not taken.
    expect(await admin.post(COMMENTS, { source: onFacebook, modes: DRAFTS })).toMatchObject({ status: 200, body: { source: { setup: { activated_at: before[0].activated_at } } } });
    expect(await admin.post(COMMENTS, { source: onFacebook, modes: LINKS_ALONE })).toMatchObject({ status: 409, body: { error: 'already_set_up', source: { setup: { modes: DRAFTS } } } });

    // Facebook ends the access. Meanwhile the Page was subscribed anew to private messages alone.
    await meta.grant(shop.token, { is_valid: false });
    await meta.subscribe(shop, fields);
    await meta.forget();
    await openComments(page);
    for (const id of [onFacebook, onInstagram]) await expectState(page, id, 'reconnect');

    // The login has another Page first in its list, one Page in an answer.
    const renewed = await meta.login({ on: other, scopes: ALL_PERMISSIONS }, { on: shop, scopes: ALL_PERMISSIONS });
    await logIn(page, popup, onInstagram, renewed.user_token);
    expect(popup.asked.map(({ scope, auth_type }) => [sorted(scope), auth_type])).toEqual([[sorted(ALL_PERMISSIONS), 'reauthorize']]);
    for (const id of [onFacebook, onInstagram]) {
      await expectState(page, id, 'on');
      await expect(button(page, id, 'login')).toHaveCount(0);
    }
    await eventually(setups, now => now.every(source => source.status === 'active'), { timeout: 60_000 });
    expect(await setups()).toEqual(before);
    expect(sorted(await meta.fields(shop))).toEqual(sorted([...fields, 'feed']));
    expect(await written()).toEqual([['POST', sorted([...fields, 'feed'])]]);
    expect(await held()).toEqual([digest(renewed.tokens[1])]);
    await expectPrivateMessages(shop, renewed.tokens[1]);
  });

  test('Non-admin request', async ({ page }) => {
    const shop = await connect('Members', ALL_PERMISSIONS);
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    expect((await admin.post('/inbox_members', { inbox_id: shop.inbox, user_ids: [agent.userId] })).status).toBe(200);
    await setUp(onFacebook, DRAFTS);
    const before = (await comments()).sources;
    const fields = await meta.fields(shop);
    const login = await meta.login({ on: shop, scopes: ALL_PERMISSIONS });
    await meta.forget();

    // Neither the agent of the inbox nor one without it, whatever they send.
    for (const member of [agent, outsider]) {
      const answers = [
        await member.get(COMMENTS),
        await member.post(COMMENTS, { source: onInstagram, modes: DRAFTS }),
        await member.post(COMMENTS, { source: onFacebook, modes: LINKS_ALONE }),
        await member.post(`${COMMENTS}/access`, { source: onFacebook, user_token: login.user_token }),
        await member.post(`${COMMENTS}/subscription`, { source: onFacebook }),
      ];
      expect(answers.map(answer => [answer.status, answer.body.error])).toEqual(answers.map(() => [403, 'forbidden']));
    }
    // Meanwhile the comments of the Page are read; nothing else was asked for them.
    const asked = (await meta.requests()).requests.filter(call => /\/(debug_token|access_token|accounts|subscribed_apps)$/.test(call.path));
    expect(asked, 'Meta was asked nothing').toEqual([]);
    expect((await comments()).sources).toEqual(before);
    expect(await meta.fields(shop)).toEqual(fields);
    expect(await held()).toEqual([digest(shop.token)]);

    // The menu has no line for them, and the address leads elsewhere.
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${account}/settings/canned-response/list`);
    await withWorkspaceTools(page, async menu => {
      await expect(menu.locator('a[href$="/settings/canned-response/list"]')).toBeVisible({ timeout: 45_000 });
      await expect(menu.locator('a[href$="/settings/comments"]')).toHaveCount(0);
    });
    await page.goto(`/app/accounts/${account}/settings/comments`);
    await expect(page).not.toHaveURL(/\/settings\/comments/, { timeout: 30_000 });
    await expect(page.getByTestId('comments-page')).toHaveCount(0);
  });

  test('Page connected anew', async ({ page }) => {
    const shop = await connect('Anew', ALL_PERMISSIONS);
    const onFacebook = facebook(shop);
    const first = await setUp(onFacebook, { product_question: 'automatic', link_request: 'automatic' });
    await disconnect(admin, shop.inbox);
    // With its last inbox Chatwoot takes the app off the Page, at an address no test reaches.
    await meta.subscribe(shop, MESSAGING_FIELDS);

    await register(admin, shop, shop.token);
    await signIn(page, users.admin);
    await openComments(page);
    await expectState(page, onFacebook, 'off');
    expect((await sourceOf(onFacebook)).setup).toBeNull();
    expect(sorted(await meta.fields(shop))).toEqual(sorted(MESSAGING_FIELDS));

    await openWizard(page, onFacebook);
    await page.getByTestId('comments-next').click();
    await confirm(page);
    await expectState(page, onFacebook, 'on');
    const second = (await sourceOf(onFacebook)).setup;
    expect(second.modes).toEqual({ ...DRAFTS, ...FIXED });
    expect(Date.parse(second.activated_at)).toBeGreaterThan(Date.parse(first.activated_at));
  });
});

// --- Facebook is asked for comments only when they are wanted -----------------

test.describe('Facebook is asked for comments only when they are wanted', () => {
  test('Helpdesk that does not take comments in yet', async ({ page }) => {
    const shop = await connect('Waiting');
    const onFacebook = facebook(shop);
    // The second helpdesk process of the stack is told that it has no such part.
    const there = path => `${unprovisionedUrl()}/api/v1/accounts/${account}${path}`;
    const popup = await facebookLogin(page);
    await signIn(page, users.admin);
    const [session] = await page.context().cookies();
    await page.context().addCookies([{ name: session.name, value: session.value, url: unprovisionedUrl() }]);
    await openComments(page, unprovisionedUrl());

    // The access can be given already; nothing can be started with it.
    await expect(page.getByTestId('comments-page')).toContainText('This helpdesk does not take comments in yet');
    await expectState(page, onFacebook, 'permission');
    const login = await meta.login({ on: shop, scopes: ALL_PERMISSIONS });
    await logIn(page, popup, onFacebook, login.user_token);
    for (const id of [onFacebook, instagram(shop)]) {
      await expectState(page, id, 'off');
      await expect(button(page, id, 'setup')).toHaveCount(0);
    }
    expect((await everywhere.get(there(COMMENTS))).body).toMatchObject({ app: true, receiver: false });
    expect(await everywhere.post(there(COMMENTS), { source: onFacebook, modes: DRAFTS })).toMatchObject({ status: 422, body: { error: 'receiver_not_ready' } });

    expect((await comments()).sources.map(source => source.setup)).toEqual([null, null]);
    expect(sorted(await meta.fields(shop))).toEqual(sorted(MESSAGING_FIELDS));
    expect(await written()).toEqual([]);
    await expectPrivateMessages(shop, login.tokens[0]);
  });

  test('Facebook does not start sending comments', async ({ page }) => {
    const shop = await connect('Refused', ALL_PERMISSIONS);
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    await setUp(onInstagram, DRAFTS);
    await meta.answers(shop.page, 'subscribe', 'permission');

    await signIn(page, users.admin);
    await openComments(page);
    await openWizard(page, onFacebook);
    await page.getByTestId('comments-next').click();
    await confirm(page);
    await expectState(page, onFacebook, 'failed');
    const { setup } = await sourceOf(onFacebook);
    expect(setup).toMatchObject({ modes: DRAFTS, subscription: { status: 'failed', problem: 'permission' } });
    // The Page sends what it sent before, and Instagram's comments do not depend on it.
    expect(sorted(await meta.fields(shop))).toEqual(sorted(MESSAGING_FIELDS));
    await expectState(page, onInstagram, 'on');
    await expectPrivateMessages(shop, shop.token);

    await press(page, onFacebook, 'retry');
    await expect(card(page, onFacebook).getByRole('alert')).toBeVisible();
    await expectState(page, onFacebook, 'failed');
    await meta.answers(shop.page, 'subscribe', null);
    await press(page, onFacebook, 'retry');
    await expectState(page, onFacebook, 'on');
    expect((await sourceOf(onFacebook)).setup).toMatchObject({ activated_at: setup.activated_at, subscription: { status: 'active', problem: null } });
    expect(sorted(await meta.fields(shop))).toEqual(sorted([...MESSAGING_FIELDS, 'feed']));
  });

  test('One Page in two workspaces', async () => {
    const shop = await connect('Shared', ALL_PERMISSIONS);
    const onFacebook = facebook(shop);
    const connectElsewhere = async () => {
      const { tokens: [token] } = await meta.login({ on: shop, scopes: ALL_PERMISSIONS });
      return register(elsewhere, shop, token);
    };

    // Comments started in one workspace are not started in the other.
    let there = await connectElsewhere();
    await setUp(onFacebook, DRAFTS, elsewhere);
    expect(await meta.fields(shop)).toContain('feed');
    expect((await sourceOf(onFacebook)).setup).toBeNull();

    // The workspace that wanted them removes the Page: they end, and the private
    // messages of the other go on, with the access the other holds.
    await meta.forget();
    await disconnect(elsewhere, there);
    await eventually(() => meta.fields(shop), fields => !fields.includes('feed'), { timeout: 60_000 });
    expect(sorted(await meta.fields(shop))).toEqual(sorted(MESSAGING_FIELDS));
    expect((await meta.requests()).requests.filter(call => call.method !== 'GET').map(call => call.method)).toEqual(['POST']);
    await expectPrivateMessages(shop, shop.token);

    // The other way round: what is wanted here goes on when the Page is connected
    // to, and removed from, the other workspace.
    const setup = await setUp(onFacebook, LINKS_ALONE);
    const looks = async () => (await meta.requests()).requests.filter(call => call.path.endsWith('/subscribed_apps')).length;
    // Chatwoot subscribes a Page it connects to private messages alone, at an
    // address no test reaches: the list is left here as it leaves it at Facebook.
    let before = await looks();
    await meta.subscribe(shop, MESSAGING_FIELDS);
    there = await connectElsewhere();
    await eventually(looks, now => now >= before + 3, { timeout: 60_000 }); // Read, written, read again.
    expect(sorted(await meta.fields(shop))).toEqual(sorted([...MESSAGING_FIELDS, 'feed']));

    // Chatwoot would take the app off the Page here, at that address too:
    // custom/spec/lib/inclamo/meta/connected_page_spec.rb has that it does not.
    before = await looks();
    await disconnect(elsewhere, there);
    // Whose the Page is; its list, at once and when the inbox is gone.
    await eventually(looks, now => now >= before + 3, { timeout: 60_000 });
    expect(sorted(await meta.fields(shop))).toEqual(sorted([...MESSAGING_FIELDS, 'feed']));
    expect((await sourceOf(onFacebook)).setup).toMatchObject({ activated_at: setup.activated_at, modes: LINKS_ALONE, subscription: { status: 'active' } });
    await expectPrivateMessages(shop, shop.token);
  });
});
