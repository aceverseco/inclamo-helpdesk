// Scenarios of behavior contract `meta-comment-access`: access to the comments
// of a Facebook Page and of the Instagram account linked to it, and the setup
// that starts them. Each describe is a requirement, each test one of its
// scenarios; scripts/check-e2e-coverage.mjs relies on the names.
//
// Meta is the stand-in of e2e/stand-in-meta: it says what a Page's token may
// do, takes the Page's subscription, lists the Pages of a login and tells every
// call it received. Facebook's login window is answered in the browser. Every
// test connects Pages of its own in the account "E2E Comments" and removes them
// afterwards (e2e/lib/comments.mjs).
//
// No private message can come in here: Chatwoot asks Meta itself who wrote it.
// That they go on is seen by what they need: the fields the Page sends the app,
// the access the helpdesk holds (the stand-in names the token of each call by a
// digest), the inbox not waiting to be connected again, and its AI agent.
import { test, expect } from '@playwright/test';
import { signIn, eventually, users, withWorkspaceTools } from '../lib/helpdesk.mjs';
import { helpdeskUrl } from '../lib/website.mjs';
import { standIn } from '../lib/agent.mjs';
import { meta, facebook, instagram, facebookLogin, digest, person, facebookPost, ALL_PERMISSIONS, LOGIN_PERMISSIONS, MESSAGING_FIELDS } from '../lib/meta.mjs';
import {
  COMMENTS, DRAFTS, account, admin, agent, outsider, elsewhere,
  openHelpdesk, register, connect, disconnect, disconnectAll, setUp, taken, detailOf, expectNoSidewaysScroll,
} from '../lib/comments.mjs';
import { byTheClock } from '../lib/whatsapp.mjs';

const LINKS_ALONE = { product_question: 'draft', link_request: 'automatic' };
// The kinds of comments nobody chooses for.
const FIXED = { complaint: 'staff', criticism: 'staff', insult: 'staff', team_request: 'staff', spam: 'skip' };

test.describe.configure({ timeout: 180_000 });

test.beforeAll(({ playwright }) => openHelpdesk(playwright));
test.beforeEach(() => meta.forget());
test.afterEach(() => disconnectAll());

// --- helpers of this file ---------------------------------------------------

// The comments page as the helpdesk gives it, with what Meta says now.
async function comments(api = admin) {
  const { status, body } = await api.get(`${COMMENTS}?fresh=1`);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}
const sourceOf = async (id, api = admin) => (await comments(api)).sources.find(source => source.id === id);

// Whose access the helpdesk holds now, by the digests of the tokens.
async function held(api = admin) {
  const before = (await meta.requests()).requests.length;
  await comments(api);
  const asked = (await meta.requests()).requests.slice(before).filter(call => call.path.endsWith('/debug_token'));
  // Each once: the helpdesk's own reading of comments, every two minutes, asks for the same.
  return [...new Set(asked.map(call => call.access))];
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
async function openComments(page) {
  await comments();
  await page.goto(`/app/accounts/${account}/settings/comments`);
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
// What happens when the AI has no answer: chosen in the wizard, changed on the card.
const noAnswer = (page, choice) => wizard(page).locator(`input[name="comments-no-answer"][value="${choice}"]`);
const noAnswerOf = (page, id) => card(page, id).getByTestId('comments-no-answer');
async function openWizard(page, id) {
  await press(page, id, 'setup');
  await expect(wizard(page)).toBeVisible();
  await expect(page.getByTestId('comments-mode-draft')).toBeChecked();
  await expect(page.getByTestId('comments-mode-automatic')).not.toBeChecked();
  await expect(noAnswer(page, 'staff')).toBeChecked();
  await expect(noAnswer(page, 'skip')).not.toBeChecked();
}
async function confirm(page) {
  await expect(page.getByTestId('comments-confirm')).not.toHaveAttribute('aria-disabled', 'true');
  const answer = page.waitForResponse(response => new URL(response.url()).pathname.endsWith(COMMENTS) && response.request().method() === 'POST');
  await page.getByTestId('comments-confirm').click();
  expect((await answer).status()).toBe(201);
  await expect(wizard(page)).toBeHidden();
}

// The secret of the Facebook app as the operator of the installation keeps it,
// in Chatwoot's own console.
async function setAppSecret(browser, secret) {
  const context = await browser.newContext({ baseURL: helpdeskUrl(), viewport: { width: 1440, height: 900 } });
  try {
    const office = await context.newPage();
    await office.goto('/super_admin/sign_in');
    await office.locator('input[name="email_address"], input[type="email"]').first().fill(users.superAdmin.email);
    await office.locator('input[type="password"]').first().fill(users.superAdmin.password);
    await office.locator('button[type="submit"]').click();
    await expect(office).toHaveURL(/\/super_admin(?!\/sign_in)/);
    await office.goto('/super_admin/app_config?config=facebook');
    const field = office.locator('#app_config_FB_APP_SECRET');
    await field.fill(secret);
    const saved = office.waitForResponse(response => response.request().method() === 'POST' && new URL(response.url()).pathname === '/super_admin/app_config');
    await office.locator('[data-form-actions] [type="submit"]').click();
    expect((await saved).status()).toBe(302);
    await office.reload();
    await expect(field).toHaveValue(secret);
  } finally {
    await context.close();
  }
}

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
      await noAnswer(page, 'skip').check();
      await page.getByTestId('comments-next').click();
      await expect(page.getByTestId('comments-confirm')).toBeVisible();
      expect(await kinds(wizard(page))).toEqual({ ...LINKS_ALONE, ...FIXED });
      await expect(wizard(page)).toContainText('When the AI has no answer');
      await expect(wizard(page)).toContainText('Leave it without a reply');
      await expect(wizard(page)).toContainText('The settings of private messages stay as they are');
      await page.screenshot({ path: info.outputPath('comments-wizard-check.png') });
      await page.getByTestId('comments-back').click();
      await expect(page.getByTestId('comments-category-link_request')).toBeChecked();
      await expect(noAnswer(page, 'skip')).toBeChecked();
      await page.getByTestId('comments-cancel').click();
      await expect(wizard(page)).toBeHidden();

      // Opened anew, it begins with drafts again; closed at the last step it starts nothing either.
      await openWizard(page, onInstagram);
      await page.getByTestId('comments-next').click();
      await expect(page.getByTestId('comments-confirm')).toBeVisible();
      await expect(wizard(page)).toContainText('Give it to the team');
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
    await noAnswer(page, 'skip').check();
    await page.getByTestId('comments-next').click();
    await confirm(page);
    await expectState(page, onInstagram, 'on');
    await expect(noAnswerOf(page, onFacebook)).toHaveValue('staff');
    await expect(noAnswerOf(page, onInstagram)).toHaveValue('skip');
    await page.screenshot({ path: info.outputPath('comments-on.png') });
    await page.setViewportSize({ width: 390, height: 844 });
    await expectNoSidewaysScroll(page);
    await page.screenshot({ path: info.outputPath('comments-on-phone.png') });
    await page.setViewportSize({ width: 1440, height: 900 });

    const setups = async () => (await comments()).sources.map(({ id, setup: { subscription, ...setup } }) => ({ id, ...setup, status: subscription.status }));
    const before = await setups();
    expect(before).toMatchObject([
      { id: onFacebook, activated_by: { id: admin.userId }, modes: { ...DRAFTS, ...FIXED }, no_answer: 'staff', status: 'active' },
      { id: onInstagram, activated_by: { id: admin.userId }, modes: { ...LINKS_ALONE, ...FIXED }, no_answer: 'skip', status: 'active' },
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
        await member.patch(COMMENTS, { source: onFacebook, no_answer: 'skip' }),
        await member.post(`${COMMENTS}/access`, { source: onFacebook, user_token: login.user_token }),
        await member.post(`${COMMENTS}/subscription`, { source: onFacebook }),
      ];
      expect(answers.map(answer => [answer.status, answer.body.error])).toEqual(answers.map(() => [403, 'forbidden']));
    }
    // What is left is the helpdesk's own reading of the comments set up here.
    const { requests } = await meta.requests();
    expect(requests.filter(call => /oauth|me\/accounts|subscribed_apps/.test(call.path)), 'Meta was asked nothing for them').toEqual([]);
    expect(requests.map(call => call.access)).not.toContain(digest(login.user_token));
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
  test('Helpdesk without the secret of the Facebook app', async ({ page, browser }) => {
    const shop = await connect('Without a secret', ALL_PERMISSIONS);
    const [onFacebook, onInstagram] = [facebook(shop), instagram(shop)];
    await setUp(onFacebook, DRAFTS);
    const post = facebookPost({ caption: 'A lamp nobody can ask about', on: shop });
    await meta.publish(post);
    const words = 'Is the lamp still there?';
    const question = await meta.comment(post, { by: person('Anna Example'), text: words });
    const { thread } = await taken(words, admin);
    const fields = await meta.fields(shop);
    const states = async () => (await detailOf(thread, admin)).comments.map(({ text, state }) => [text, state]);

    await signIn(page, users.admin);
    await setAppSecret(browser, '');
    try {
      await meta.forget();
      await openComments(page);
      await expect(page.getByTestId('comments-note')).toContainText('the app’s secret is missing');
      for (const id of [onFacebook, onInstagram]) {
        await expectState(page, id, 'unread');
        for (const action of ['setup', 'login']) await expect(button(page, id, action)).toHaveCount(0);
      }
      expect((await admin.get(COMMENTS)).body).toMatchObject({ app: false, receiver: false });
      expect(await admin.post(COMMENTS, { source: onInstagram, modes: DRAFTS })).toMatchObject({ status: 422, body: { error: 'receiver_not_ready' } });

      // Nobody can tell now who sends a notice. One signed with an empty secret,
      // as anybody could sign it, takes no comment away and brings none in.
      await meta.notify(question, { verb: 'remove', signed: 'empty' });
      await meta.notify(await meta.comment(post, { by: person('Boris Example'), text: 'And the blue one?' }), { signed: 'empty' });
      await page.waitForTimeout(5_000);
      expect(await states()).toEqual([[words, 'visible']]);
      expect((await meta.requests()).requests.filter(call => !byTheClock(call)), 'Meta was asked nothing').toEqual([]);
    } finally {
      await setAppSecret(browser, process.env.FB_APP_SECRET);
    }

    // With the secret back, everything goes on where it was.
    expect(await states()).toEqual([[words, 'visible']]);
    expect((await comments()).sources.map(source => Boolean(source.setup))).toEqual([true, false]);
    expect(await meta.fields(shop)).toEqual(fields);
    await taken('And the blue one?', admin);
    await expectPrivateMessages(shop, shop.token);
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
