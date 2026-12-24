// Scenarios of behavior contract `meta-human-agent`: answering a customer of
// Messenger after the ordinary 24 hours. Each describe is a requirement, each
// test one of its scenarios; scripts/check-e2e-coverage.mjs relies on the names.
//
// The customers of the account "E2E Late Replies" wrote days ago
// (e2e/setup.rb). The helpdesk under test allows late replies; the second
// helpdesk process of the stack, on the same database, does not: it is the
// installation without the approval. Chatwoot sends to Meta at a fixed address
// that ends inside the stack, so what is sent, and with which tag, is seen by
// the backend specs; here a reply is followed until the helpdesk accepts or
// refuses it.
import { test, expect } from '@playwright/test';
import { signIn, apiAs, eventually, users } from '../lib/helpdesk.mjs';
import { accountNamed, helpdeskUrl, within, messagesOf } from '../lib/website.mjs';
import { unprovisionedUrl } from '../lib/app.mjs';

const LATE = /^Only a person's own reply about this request is allowed, until .+\. Automatic messages are not sent\.$/;
const NOT_APPROVED = 'The 24-hour window is closed. Wait for a new message from the customer.';
const TOO_LATE = 'More than 7 days have passed. Wait for a new message from the customer.';
const TYPED_ONLY = 'The 24-hour window is closed. Only a reply a person types in the helpdesk can be sent now, not an automatic message.';

let account;
let everywhere; // the agent's API with whole addresses
let agent;
let conversations; // customer's name => conversation

test.describe.configure({ timeout: 120_000 });

test.beforeAll(async ({ playwright }) => {
  const request = await playwright.request.newContext({ baseURL: helpdeskUrl() });
  everywhere = await apiAs(request, users.agent);
  account = await accountNamed(everywhere, 'E2E Late Replies');
  agent = within(everywhere, account);
  const { body } = await agent.get('/conversations?status=all&assignee_type=all');
  conversations = Object.fromEntries(body.data.payload.map(one => [one.meta.sender.name, one.id]));
});

// --- helpers of this file ---------------------------------------------------

const unapproved = path => `${unprovisionedUrl()}/api/v1/accounts/${account}${path}`;
const windowPath = id => `/inclamo/conversations/${id}/reply_window`;
const messagesPath = id => `/conversations/${id}/messages`;
const contents = async id => (await messagesOf(agent, id)).map(message => message.content);
const text = what => `${what} ${process.env.E2E_RUN || Date.now()}`;

const composer = page => page.locator('.reply-box');
const editor = page => composer(page).locator('.ProseMirror').first();
const notice = page => page.getByTestId('inclamo-reply-window');
const replyTab = page => composer(page).getByRole('tab', { name: 'Reply', exact: true });

async function open(page, id, base = helpdeskUrl()) {
  await page.goto(`${base}/app/accounts/${account}/conversations/${id}`);
  await editor(page).waitFor({ timeout: 45_000 });
}

async function type(page, words) {
  await editor(page).click();
  await page.keyboard.type(words, { delay: 20 });
  await expect(editor(page)).toContainText(words);
}

// Presses Send and returns the helpdesk's answer to it.
async function send(page, id) {
  const answered = page.waitForResponse(response => response.request().method() === 'POST' && response.url().endsWith(messagesPath(id)));
  await composer(page).getByRole('button', { name: /^Send/ }).click();
  return answered;
}

// --- requirements -----------------------------------------------------------

test.describe('A limited support extension requires approval and a human', () => {
  test('Same issue on day two', async ({ page }) => {
    const id = conversations['Two Days Ago'];
    const reply = text('Your parcel is at the post office');
    await signIn(page, users.agent);

    await open(page, id);
    await expect(notice(page)).toHaveText(LATE);
    await expect(replyTab(page)).toHaveAttribute('aria-selected', 'true');
    await type(page, reply);
    const accepted = await send(page, id);
    expect(accepted.status()).toBe(200);
    expect(await accepted.json()).toMatchObject({ content: reply, private: false, sender: { id: agent.userId } });
    await expect(notice(page)).toHaveText(LATE);

    // The same conversation in the installation without the approval.
    const [session] = await page.context().cookies();
    await page.context().addCookies([{ name: session.name, value: session.value, url: unprovisionedUrl() }]);
    await open(page, id, unprovisionedUrl());
    await expect(notice(page)).toHaveText(NOT_APPROVED);
    await expect(replyTab(page)).toBeDisabled();
    const before = await contents(id);
    expect(await everywhere.post(unapproved(messagesPath(id)), { content: reply })).toEqual({ status: 422, body: { error: NOT_APPROVED } });
    expect(await contents(id)).toEqual(before);
  });

  test('Permission changes before submission', async ({ page }) => {
    await signIn(page, users.agent);

    // The approval goes while the reply is being written: from then on the
    // page is answered by the installation without it.
    const lost = conversations['Approval Lost'];
    await open(page, lost);
    await expect(notice(page)).toHaveText(LATE);
    await type(page, text('We found it'));
    for (const path of [messagesPath(lost), windowPath(lost)]) {
      await page.route(
        url => url.pathname.endsWith(path),
        async route => route.fulfill({ response: await route.fetch({ url: route.request().url().replace(helpdeskUrl(), unprovisionedUrl()) }) })
      );
    }
    const before = await contents(lost);
    const refused = await send(page, lost);
    expect(refused.status()).toBe(422);
    expect(await refused.json()).toEqual({ error: NOT_APPROVED });
    await expect(notice(page)).toHaveText(NOT_APPROVED);
    await expect(replyTab(page)).toBeDisabled();
    expect(await contents(lost)).toEqual(before);

    // Seven days pass while the composer is open: until the reply is typed, the
    // page is told what it would have been told earlier; then the helpdesk answers.
    const old = conversations['Eight Days Ago'];
    let earlier = null;
    await page.route(url => url.pathname.endsWith(windowPath(old)), route => (earlier ? route.fulfill({ json: earlier }) : route.fallback()));
    const typeEarlier = async (seconds, words) => {
      earlier = { state: 'late', reason: null, until: new Date(Date.now() + seconds * 1000).toISOString(), seconds_left: seconds };
      await open(page, old);
      await expect(notice(page)).toHaveText(LATE);
      await replyTab(page).click();
      await expect(replyTab(page)).toHaveAttribute('aria-selected', 'true');
      await type(page, words);
      earlier = null;
    };
    await typeEarlier(3600, text('It is on its way'));
    const history = await contents(old);
    const late = await send(page, old);
    expect(late.status()).toBe(422);
    expect(await late.json()).toEqual({ error: TOO_LATE });
    await expect(notice(page)).toHaveText(TOO_LATE);

    // Without a send the composer closes by itself, and what was typed for the
    // customer does not become a note.
    const unsent = text('Not sent in time');
    await typeEarlier(15, unsent);
    await expect(notice(page)).toHaveText(TOO_LATE, { timeout: 30_000 });
    await expect(replyTab(page)).toBeDisabled();
    await expect(editor(page)).not.toContainText(unsent);
    expect(await contents(old)).toEqual(history);
  });
});

test.describe('Automation cannot use the exception', () => {
  test('Automated retry on day two', async ({ page }) => {
    const id = conversations['Answered By A Bot'];
    const automatic = (await messagesOf(agent, id)).find(message => message.content === 'An automatic answer');
    expect(automatic).toMatchObject({ status: 'failed', content_attributes: { external_error: 'Facebook did not answer' } });

    // A person could answer here now.
    expect((await agent.get(windowPath(id))).body.state).toBe('late');

    const marks = { inclamo_typed_in_dashboard: true, tag: 'HUMAN_AGENT', messaging_type: 'MESSAGE_TAG' };
    const forged = { ...marks, additional_attributes: marks, content_attributes: marks };
    expect((await agent.post(`${messagesPath(id)}/${automatic.id}/retry`, forged)).status).toBe(200);
    const retried = await eventually(
      async () => (await messagesOf(agent, id)).find(message => message.id === automatic.id),
      message => message.status === 'failed' && message.content_attributes.external_error !== 'Facebook did not answer'
    );
    expect(retried).toMatchObject({ source_id: null, content_attributes: { external_error: TYPED_ONLY } });

    // The same as a new message: from a program with the agent's own token,
    // and from the agent's session in the name of the bot.
    const before = await contents(id);
    const { access_token: token } = (await everywhere.get(`${helpdeskUrl()}/api/v1/profile`)).body;
    const program = await fetch(`${helpdeskUrl()}/api/v1/accounts/${account}${messagesPath(id)}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', api_access_token: token },
      body: JSON.stringify({ content: 'An automatic answer', ...forged }),
    });
    expect([program.status, await program.json()]).toEqual([422, { error: TYPED_ONLY }]);
    const asBot = { content: 'An automatic answer', sender_type: 'AgentBot', sender_id: automatic.sender.id, ...forged };
    expect(await agent.post(messagesPath(id), asBot)).toEqual({ status: 422, body: { error: TYPED_ONLY } });
    expect(await contents(id)).toEqual(before);

    await signIn(page, users.agent);
    await open(page, id);
    await expect(notice(page)).toHaveText(LATE);
  });
});
