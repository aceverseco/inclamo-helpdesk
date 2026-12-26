// The helpdesk's side of the tests of comments (capabilities meta-comment-access,
// -intake, -workspace, -actions, -agent, -drafts, -dispatch and -handoff): the account "E2E Comments" of e2e/setup.rb,
// whose members and API `openHelpdesk` in a file's beforeAll finds, and the
// Pages a test connects there. The AI may answer comments in that account; in
// "E2E Comments Second" it may not (e2e/run.sh). Every test connects Pages of its own and
// `disconnectAll` in its afterEach removes them: a setup, and every comment
// taken in with it, ends only with its inbox.
import { expect } from '@playwright/test';
import { signIn, apiAs, eventually, users } from './helpdesk.mjs';
import { accountNamed, helpdeskUrl, within } from './website.mjs';
import { standIn } from './agent.mjs';
import { meta, person, facebook, instagram, facebookPost, ALL_PERMISSIONS, LOGIN_PERMISSIONS } from './meta.mjs';

export const COMMENTS = '/inclamo/meta/comments';
export const THREADS = '/inclamo/meta/comment-threads';
export const ITEMS = '/inclamo/meta/comment-items';
export const DRAFTS = { product_question: 'draft', link_request: 'draft' };
export const AUTOMATIC = { product_question: 'automatic', link_request: 'draft' };

export let account;
export let everywhere; // the administrator's API with whole addresses
export let admin;
export let agent;
export let outsider; // an agent of the account without an inbox
export let elsewhere; // the administrator in the second account, where the AI is off for comments
export let secondAccount;
const connected = []; // [api, inbox id] of this test
const withAgent = []; // the accounts this test connected to the AI agent, by their api

export async function openHelpdesk(playwright) {
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  everywhere = await apiAs(request, users.admin);
  account = await accountNamed(everywhere, 'E2E Comments');
  admin = within(everywhere, account);
  secondAccount = await accountNamed(everywhere, 'E2E Comments Second');
  elsewhere = within(everywhere, secondAccount);
  agent = within(await apiAs(request, users.agent), account);
  outsider = within(await apiAs(request, users.secondAdmin), account);
  // What a run that broke off left on a stack that was kept.
  for (const api of [admin, elsewhere]) {
    await api.delete('/inclamo/ai/connection');
    for (const inbox of (await api.get('/inboxes')).body.payload.filter(one => one.page_id)) await disconnect(api, inbox.id);
  }
}

// Connects the Page as Chatwoot does once a person has chosen it.
export async function register(api, shop, token) {
  const made = await api.post('/callbacks/register_facebook_page', { page_id: shop.page, inbox_name: shop.name, page_access_token: token, user_access_token: token });
  expect(made.status, JSON.stringify(made.body)).toBe(200);
  connected.push([api, made.body.id]);
  return made.body.id;
}

// A Page connected with an Instagram account, whose access holds `scopes`.
// Chatwoot asks for the Instagram account at an address no test reaches, so it
// comes with the login of the comments page.
export async function connect(name, scopes = LOGIN_PERMISSIONS, api = admin) {
  const shop = await meta.page(name);
  shop.inbox = await register(api, shop, shop.token);
  const login = await meta.login({ on: shop, scopes, token: shop.token });
  const linked = await api.post(`${COMMENTS}/access`, { source: facebook(shop), user_token: login.user_token });
  expect(linked.status, JSON.stringify(linked.body)).toBe(200);
  expect(linked.body.sources.map(source => source.id)).toEqual([facebook(shop), instagram(shop)]);
  return shop;
}

export async function disconnect(api, inbox) {
  await api.delete(`/inboxes/${inbox}`);
  // Chatwoot answers 500 for the moment in which it has read an inbox whose
  // channel is being deleted (Inbox#instagram?), so only a list counts.
  await eventually(() => api.get('/inboxes'), ({ status, body }) => status === 200 && !body.payload.some(one => one.id === inbox), { timeout: 60_000 });
}

export async function disconnectAll() {
  for (const api of withAgent.splice(0)) await api.delete('/inclamo/ai/connection');
  for (const [api, inbox] of connected.splice(0)) await disconnect(api, inbox);
}

export async function setUp(id, modes, api = admin) {
  const made = await api.post(COMMENTS, { source: id, modes });
  expect(made.status, JSON.stringify(made.body)).toBe(201);
  expect(made.body.source.setup.subscription).toMatchObject({ status: 'active', problem: null });
  return made.body.source.setup;
}

// A connected Page with every permission, in whose inbox the agent works.
export async function staffed(name) {
  const shop = await connect(name, ALL_PERMISSIONS);
  expect((await admin.post('/inbox_members', { inbox_id: shop.inbox, user_ids: [agent.userId] })).status).toBe(200);
  return shop;
}

// The same with its comments, and those of its Instagram account, set up.
export async function started(name) {
  const shop = await staffed(name);
  for (const id of [facebook(shop), instagram(shop)]) await setUp(id, DRAFTS);
  return shop;
}

// A Page whose comments under Facebook posts are met as `modes` say, with one post on it.
export async function postOf(name, modes = DRAFTS) {
  const shop = await staffed(name);
  await setUp(facebook(shop), modes);
  const post = facebookPost({ on: shop, caption: `A lamp of ${name}` });
  await meta.publish(post);
  return { shop, post };
}

// --- comments in the helpdesk -------------------------------------------------

// The list as the helpdesk gives it: { threads, counts, next, sources }.
export async function listOf(api = agent, query = {}) {
  const { status, body } = await api.get(`${THREADS}?${new URLSearchParams(query)}`);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}

export async function detailOf(thread, api = agent) {
  const { status, body } = await api.get(`${THREADS}/${thread.id}`);
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}

// Every thread of the list with its comments, as the helpdesk has them now.
export const threadsOf = async (api = agent) => Promise.all((await listOf(api)).threads.map(thread => detailOf(thread, api)));

// Asks Meta for new comments, as the button does.
export async function refresh(api = agent) {
  const { status, body } = await api.post(`${THREADS}/refresh`, {});
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
}

// Asks Meta until the threads are as `accept` wants them, and answers these.
// One asking may do nothing: the helpdesk's own, every two minutes, can be at
// the same source just then.
export function takenIn(accept, api = agent) {
  return eventually(async () => {
    await refresh(api);
    return threadsOf(api);
  }, accept, { timeout: 60_000, every: 2_000 });
}

// The comments of all the threads by their text.
export const byText = threads => new Map(threads.flatMap(thread => thread.comments.map(comment => [comment.text, { ...comment, thread }])));

// The comment with this text, once the helpdesk has it.
export const taken = async (text, api = agent) => byText(await takenIn(threads => byText(threads).has(text), api)).get(text);

// Somebody asks this under a publication: the comment as the helpdesk has it,
// with Meta's id of it as `external`.
export async function asks(publication, text, by = person('Anna Example')) {
  const external = await meta.comment(publication, { by, text });
  return { ...(await taken(text)), external };
}

// The thread, once it is as `accept` wants it.
export const threadOnce = (thread, accept, timeout = 90_000) => eventually(() => detailOf(thread), accept, { timeout });

// What the store says under a publication now: [{ under, text }].
export const repliesUnder = async (publication, shop) =>
  (await meta.comments(publication)).filter(comment => comment.by === shop.page || comment.by === shop.instagram).map(({ under, text }) => ({ under, text }));

// What the helpdesk did to comments at Meta since the calls were forgotten: ['POST /<id>/comments'].
export const doneAtMeta = async () =>
  (await meta.requests()).requests.filter(call => call.method !== 'GET' && !call.path.endsWith('/subscribed_apps')).map(call => `${call.method} ${call.path.replace(/^\/v[\d.]+/, '')}`);

// Comments never become conversations: nothing of Chatwoot's own knows of them.
export async function expectNoConversation() {
  expect((await admin.get('/conversations/meta?status=all')).body.meta.all_count, 'no conversation appeared').toBe(0);
  expect((await admin.get('/contacts')).body.meta.count, 'no contact appeared').toBe(0);
}

// --- the AI agent (docs/ai-connector.md §1.7 and §5.6) ----------------------------

// What the helpdesk ends every public reply with that began as the AI's.
export const MARKER = '(AI assistant)';

// Connects the account to the stand-in agent, which answers the private messages
// of the Page and keeps every question about comments until the test decides it.
// `disconnectAll` ends it.
export async function connectAgent({ inbox }, api = admin, id = account) {
  withAgent.push(api);
  await standIn.commentRules(id);
  const made = await api.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [inbox] });
  expect(made.status, JSON.stringify(made.body)).toBe(201);
  return standIn.connection(id);
}

// The question to the agent about the comment with this text that is not
// decided yet, once it has it: the helpdesk asks a moment after the comment.
export async function questionAbout(text) {
  const about = turns => turns.findLast(({ turn, decisions }) => decisions.length === 0 && turn.comments.some(comment => comment.text === text));
  return about(await eventually(() => standIn.commentTurns(account), turns => Boolean(about(turns)), { timeout: 90_000 })).turn;
}

// The agent's decision about it, a reply with this text or what is named of a
// decision. Answers the helpdesk's { status, body }.
export const decide = (turn, decision) => standIn.decide(turn.turn_id, typeof decision === 'string' ? { text: decision } : decision);

// A reply to that comment, as the agent has just prepared it.
export async function prepared(text, reply, state = 'draft') {
  const answer = await decide(await questionAbout(text), reply);
  expect(answer).toMatchObject({ status: 201, body: { state } });
}

// --- the Comments page ----------------------------------------------------------

export const threadsPage = page => page.getByTestId('comment-threads');
export const threadCard = (page, thread) => page.locator(`[data-testid="comment-thread"][data-thread="${thread.id}"]`);
export const item = (page, comment) => page.locator(`[data-testid="comment-item"][data-comment="${comment.id}"]`);
// Its data-target is the comment the reply is for.
export const composer = page => page.getByTestId('comment-composer');
export const words = page => page.getByTestId('comment-text');
// The reply the AI has prepared, and the one line that says who answers.
export const draftCard = page => page.getByTestId('comment-draft');
export const owner = page => page.getByTestId('comment-owner');
export const filterBy = (page, name) => page.getByTestId(`comment-filter-${name}`);

// The page of comments; the agent's unless another user is named.
export async function openThreads(page, user = users.agent, id = account) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${id}/comments`);
  await expect(threadsPage(page)).toBeVisible({ timeout: 45_000 });
}

// Opens what one person wrote under one post.
export async function openThread(page, thread) {
  await threadCard(page, thread).click({ timeout: 45_000 });
  await expect(page.getByTestId('comment-detail')).toHaveAttribute('data-thread', String(thread.id));
  await expect(page.getByTestId('comment-item').first()).toBeVisible();
}

// Both widths: nothing is wider than the window.
export const expectNoSidewaysScroll = async page =>
  expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);

// Sends what stands in the composer and answers what the helpdesk said.
export async function send(page) {
  await expect(page.getByTestId('comment-send')).not.toHaveAttribute('aria-disabled', 'true');
  const answer = page.waitForResponse(response => /\/comment-items\/\d+\/replies$/.test(new URL(response.url()).pathname));
  await page.getByTestId('comment-send').click();
  const response = await answer;
  return { status: response.status(), body: await response.json() };
}

// Publishes the AI's draft as it stands on screen, and answers what the helpdesk said.
export async function publish(page) {
  // Buttons that have just appeared count only once there was time to read them.
  await expect(page.getByTestId('comment-draft-publish')).not.toHaveAttribute('aria-disabled', 'true');
  const answer = page.waitForResponse(response => /\/comment-turns\/\d+\/approve$/.test(new URL(response.url()).pathname));
  await page.getByTestId('comment-draft-publish').click();
  const response = await answer;
  return { status: response.status(), body: await response.json() };
}

// Pictures of the page as it stands, for a person to look at: light and dark,
// and both on a phone, where nothing may be wider than the window.
export async function photograph(page, info, name) {
  const { width, height } = page.viewportSize();
  // Buttons are pale until there was time to read what they are about.
  await page.waitForTimeout(1_000);
  for (const [device, size] of [['', { width, height }], ['-phone', { width: 390, height: 844 }]]) {
    await page.setViewportSize(size);
    for (const theme of ['light', 'dark']) {
      await page.evaluate(dark => {
        document.body.classList.toggle('dark', dark);
        document.documentElement.style.setProperty('color-scheme', dark ? 'dark' : 'light');
      }, theme === 'dark');
      await page.screenshot({ path: info.outputPath(`${name}${device}-${theme}.png`), animations: 'disabled' });
    }
    await expectNoSidewaysScroll(page);
  }
  await page.evaluate(() => {
    document.body.classList.remove('dark');
    document.documentElement.style.setProperty('color-scheme', 'light');
  });
  await page.setViewportSize({ width, height });
}
