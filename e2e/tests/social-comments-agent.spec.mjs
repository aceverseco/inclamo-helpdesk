// Scenarios of behavior contract `social-comments`, page agent.md: the AI agent
// in the store's comments, grouped by requirement. Each test is named after its
// scenario; scripts/check-e2e-coverage.mjs relies on that.
//
// The AI service is the stand-in of e2e/stand-in-agent. It answers a few words
// of a comment by itself (its commentTurn says which); for any other comment
// the test acts in its place, with the connection's own token. The platforms are
// the stand-ins of Meta and TikTok, the store is the one of
// social-comments.spec.mjs. The file connects the agent to that store and takes
// it away again in the end: the files after it have no agent.
//
// The agent may take 100 comments an hour, and this file has about 90 of them.
// Automatic replies are earned with 50 drafts and then hold for the whole
// store, so the tests that need them come last.
import { test, expect } from '@playwright/test';
import { eventually, signIn, users } from '../lib/helpdesk.mjs';
import { againstAiService, standIn, websiteInbox } from '../lib/agent.mjs';
import { meta, person } from '../lib/meta.mjs';
import {
  FACEBOOK, INSTAGRAM, account, accounts, admin, agent, alsoCommented, commented, findStore, messagesOf, openConversation, openSection, published, sleep, withMeta,
  withProduct,
} from '../lib/comments.mjs';
import { commentedOnVideo, connectedTiktok, disconnectTiktok, itemsOf, opened, publishedOnVideo, tiktok } from '../lib/tiktok-comments.mjs';

const AI = '(AI assistant)';
const EARNED = 50;
const EARNING = 'product_question';
// Words the agent has not said before: the same public text is refused for a
// week. Letters only, since a long number in a public text is refused too.
const pick = letters => letters[Math.floor(Math.random() * letters.length)];
const word = () => Array.from({ length: 5 }, () => pick('bdfgklmnprst') + pick('aeiou')).join('');
const sturdy = () => `Yes, it is as sturdy as our ${word()} lamp.`;

let connectionId;
let video;
const skipped = () => againstAiService || !withMeta;

test.describe.configure({ timeout: 180_000 });

// --- helpers of this file ---------------------------------------------------

const settings = async () => (await admin.get('/inclamo/comments/agent')).body;
const turn = enabled => admin.put('/inclamo/comments/agent', { enabled });
const modeOf = async category => (await settings()).modes.find(mode => mode.category === category);
const setMode = async (category, change) => expect((await admin.put(`/inclamo/comments/agent/modes/${category}`, change)).status).toBe(200);
const statusOf = async one => (await admin.get(`/conversations/${one.conversationId}`)).body.status;
const becomes = (one, status) => eventually(() => statusOf(one), now => now === status);
const workOn = async one => (await admin.get(`/inclamo/comments/conversations/${one.conversationId}/agent`)).body;
const proposalsOf = async one => (await workOn(one)).proposals;
const proposalOf = async (one, id) => (await proposalsOf(one)).find(proposal => proposal.id === Number(id));
const decide = (id, how, body = {}, member = admin) => member.post(`/inclamo/comments/drafts/${id}/${how}`, body);

// The agent's calls about a comment that the helpdesk took, as the stand-in logged them.
const callsAbout = async (one, kind) =>
  (await standIn.log()).filter(entry => entry.kind === kind && entry.connection_id === connectionId && String(entry.comment_id) === String(one.itemId) && entry.status === 200);
// The comment once the agent read it; it stays the agent's until its turn is finished.
async function begun(one) {
  const item = one.item || (await itemsOf(one.conversationId)).find(entry => entry.external_id === one.commentId);
  const known = { ...one, itemId: item.id };
  await eventually(() => callsAbout(known, 'comment_read'), calls => calls.length > 0);
  return known;
}
// The comment once the stand-in's own turn is over.
async function answered(one) {
  const known = await begun(one);
  await eventually(() => callsAbout(known, 'comment_finish'), calls => calls.length > 0);
  return known;
}
const call = (one, tool, payload) => standIn.commentTool(one.conversationId, tool, payload, account);
const propose = async (one, action, words = {}) => {
  const { status, body } = await call(one, 'act', { comment_id: one.itemId, category: EARNING, language: 'en', action, ...words });
  expect(status, JSON.stringify(body)).toBe(200);
  return body;
};
const finish = async one => (await call(one, 'finish', { comment_id: one.itemId })).body.status;
// A comment with a public draft of the agent under it.
async function drafted(text = sturdy(), more = {}) {
  const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
  const { outcome, id } = await propose(one, 'reply', { text, ...more });
  expect(outcome).toBe('draft');
  expect(await finish(one)).toBe('open');
  return { ...one, text, draftId: Number(id) };
}
const draftOn = (page, one) => page.locator(`[data-testid="inclamo-ai-proposal"][data-proposal-id="${one.draftId}"]`);
const liftStops = async () => {
  for (const stop of (await settings()).stops.filter(entry => entry.liftable)) await admin.post(`/inclamo/comments/agent/stops/${stop.id}/lift`);
};
async function openSettings(page, user) {
  await signIn(page, user);
  await page.goto(`/app/accounts/${account}/comments/agent`);
  const shown = page.getByTestId('inclamo-ai-settings');
  await expect(shown).toHaveAttribute('data-state', 'ready', { timeout: 45_000 });
  return shown;
}

test.beforeAll(async ({ playwright }) => {
  if (againstAiService) return;
  await findStore(playwright);
  if (!withMeta) return;
  await standIn.inboxSwitch(null);
  // A website inbox is the agent's; the Page's inbox of messages is not.
  const website = await websiteInbox(admin);
  await admin.delete('/inclamo/ai/connection');
  const connected = await admin.post('/inclamo/ai/connection', { connection_code: await standIn.pairingCode(), inbox_ids: [website.id] });
  expect(connected.status, JSON.stringify(connected.body)).toBe(201);
  connectionId = (await standIn.connection(account)).id;
  expect((await turn(true)).status).toBe(200);
  await setMode(EARNING, { mode: 'draft', automatic_replies: false });
  // The Page was set up with drafts, which hold for a person who wants to buy too.
  await setMode('wants_to_buy', { mode: 'auto', automatic_replies: false });
  await liftStops();
  if (await tiktok.status().catch(() => null)) video = await connectedTiktok('e2e.agent');
});

test.beforeEach(async () => {
  test.skip(skipped(), 'shows what only the stand-ins of the AI service and of the platforms can show');
  if (!(await settings()).enabled) expect((await turn(true)).status).toBe(200);
});

test.afterAll(async () => {
  if (skipped()) return;
  await standIn.inboxSwitch(null);
  await meta.actions({ refuse: null, silent: 0 });
  await liftStops();
  await setMode(EARNING, { mode: 'draft', automatic_replies: false });
  await turn(false);
  if (video) await disconnectTiktok(video);
  await admin.delete('/inclamo/ai/connection');
});

// --- The switch and the modes -----------------------------------------------

test.describe('The store decides whether the agent answers comments', () => {
  test('The switch is off', async () => {
    expect((await turn(false)).status).toBe(200);
    const one = await commented(FACEBOOK);
    expect(await statusOf(one)).toBe('open');
    await sleep(3_000);
    expect(await workOn(one)).toMatchObject({ turn: null, proposals: [] });
  });

  test('The switch is turned off while comments wait', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    expect(await statusOf(one)).toBe('pending');
    await standIn.inboxSwitch({ mode: 'silent', account_id: account });
    try {
      // The helpdesk gives the AI service ten seconds; the team does not wait for that.
      const answer = turn(false);
      await eventually(() => statusOf(one), status => status === 'open', { timeout: 7_000, every: 300 });
      expect((await answer).status).toBe(200);
      expect((await settings()).enabled).toBe(false);
      expect((await call(one, 'act', { comment_id: one.itemId, category: EARNING, language: 'en', action: 'reply', text: sturdy() })).status).toBe(409);
      expect(await published(one)).toEqual([]);
    } finally {
      await standIn.inboxSwitch(null);
    }
    // Once the AI service answers again, it is told which inboxes are its own.
    expect((await turn(false)).status).toBe(200);
    const told = (await standIn.inboxChanges(account)).at(-1);
    expect(told.inbox_ids).not.toContain((await accounts()).find(entry => entry.platform === FACEBOOK).inbox_id);
  });

  test('The switch is turned on twice', async () => {
    expect((await turn(false)).status).toBe(200);
    await standIn.inboxSwitch({ mode: 'accept', delay_ms: 5_000, account_id: account });
    try {
      const first = turn(true);
      await sleep(1_500);
      const second = await turn(true);
      expect([second.status, second.body.error]).toEqual([409, 'agent_busy']);
      expect(second.body.message).toBeTruthy();
      expect((await first).status).toBe(200);
    } finally {
      await standIn.inboxSwitch(null);
    }
    expect((await settings()).enabled).toBe(true);
    await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
  });
});

test.describe("The helpdesk enforces the agent's mode in each category", () => {
  test('A person wants to buy', async ({ page }) => {
    test.setTimeout(600_000);
    const first = await answered(await commented(INSTAGRAM, { words: 'I love it' }));
    await withProduct(async product => {
      expect((await agent.put(`/inclamo/comments/posts/${first.post.id}/product`, { product_id: product.id, revision: 0 })).status).toBe(200);
      const one = await answered(await alsoCommented(first, 'I want it!', { from: person(`${word()} Example`) }));
      await becomes(one, 'open');
      const { private_reply: sent } = (await meta.comments(one.postId)).find(comment => comment.id === one.commentId);
      expect(sent.text).toContain(product.title);
      expect(await published(one)).toEqual([]);

      const card = await openConversation(page, one.conversationId);
      const line = card.locator('[data-testid="inclamo-ai-proposal"][data-action="reply"]');
      await expect(line).toHaveAttribute('data-state', 'draft');
      await expect(line.getByTestId('inclamo-ai-draft-words')).toContainText('we have just sent you the details');
      await expect(card.locator('[data-testid="inclamo-ai-proposal"][data-action="send_product"]')).toContainText('The AI agent sent the product privately by itself.');
    });
  });

  test('A draft waits for the team', async ({ page }) => {
    const one = await drafted();
    expect(await published(one)).toEqual([]);
    const card = await openConversation(page, one.conversationId);
    await expect(card.getByTestId('inclamo-comment-mark')).toHaveText('AI draft waits');
    const draft = draftOn(page, one);
    await expect(draft.getByTestId('inclamo-ai-draft-effect')).toHaveText('Public reply, everybody sees it');
    await expect(draft.getByTestId('inclamo-ai-draft-words')).toHaveText(one.text);
    await expect(draft.getByTestId('inclamo-ai-draft-ending')).toHaveText(`Added at the end: ${AI}`);
    for (const action of ['send', 'edit', 'reject']) await expect(draft.getByTestId(`inclamo-ai-draft-${action}`)).toBeEnabled();

    await draft.getByTestId('inclamo-ai-draft-send').click();
    await expect(draft.getByTestId('inclamo-ai-record-said')).toHaveText("The AI agent's draft was published.", { timeout: 45_000 });
    expect(await published(one)).toEqual([`${one.text} ${AI}`]);
    await becomes(one, 'resolved');
  });

  test('No product is known', async () => {
    const one = await answered(await commented(INSTAGRAM, { words: 'How much?' }));
    await becomes(one, 'open');
    const [read] = await callsAbout(one, 'comment_read');
    expect([read.product_id, read.where_to_buy]).toEqual([null, null]);
    expect(await proposalsOf(one)).toEqual([]);
    expect((await meta.comments(one.postId))[0].private_reply).toBeNull();
  });

  test('A refused action under another name', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'The last one broke in a day' }));
    expect(await propose(one, 'hide', { category: 'complaint' })).toEqual({ outcome: 'refused', reason: 'complaint_not_hidden' });
    expect(await propose(one, 'hide', { category: 'abuse' })).toEqual({ outcome: 'refused', reason: 'complaint_not_hidden' });
    expect(await finish(one)).toBe('open');
    expect((await meta.comments(one.postId))[0].hidden).toBe(false);
  });

  test('The same action twice', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Looks great' }));
    const like = () => propose(one, 'like', { category: 'praise' });
    const [first, second] = await Promise.all([like(), like()]);
    const third = await like();
    expect(first.outcome).toBe('done');
    expect([second, third]).toEqual([first, first]);
    expect((await proposalsOf(one)).length).toBe(1);
    expect((await meta.comments(one.postId))[0].liked).toBe(true);
    expect(await finish(one)).toBe('resolved');
  });
});

test.describe("The agent acts only by the helpdesk's decision", () => {
  test('The agent uses the ordinary reply call', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    const reply = await standIn.reply(one.conversationId, { content: 'Yes, it is', protected: true, accountId: account });
    expect([reply.status, reply.body.error]).toEqual([409, 'comment_conversation']);
    const orders = await standIn.orderTool(one.conversationId, 'context', undefined, undefined, account);
    expect([orders.status, orders.body.error]).toEqual([409, 'comment_conversation']);
    // Nor through Chatwoot's own call for messages.
    await standIn.reply(one.conversationId, { content: 'Yes, it is', accountId: account });
    await sleep(4_000);
    expect(await published(one)).toEqual([]);
  });
});

// --- Who has the conversation -----------------------------------------------

test.describe('A comment conversation shows who has it', () => {
  test('Spam', async () => {
    const one = await answered(await commented(FACEBOOK, { words: 'Best casino, click my page' }));
    await becomes(one, 'resolved');
    expect((await meta.comments(one.postId)).map(comment => [comment.hidden, comment.own])).toEqual([[true, false]]);
  });

  test('Another comment during the turn', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Looks great' }));
    const next = await alsoCommented(one, 'So nice', { from: one.from });
    expect(next.conversationId).toBe(one.conversationId);
    await propose(one, 'like', { category: 'praise' });
    expect(await finish(one)).toBe('pending');
    expect(await statusOf(one)).toBe('pending');

    const second = await begun(next);
    expect(second.itemId).not.toBe(one.itemId);
    await propose(second, 'like', { category: 'praise' });
    expect(await finish(second)).toBe('resolved');
  });

  test('A comment comes out of order', async () => {
    const earlier = new Date().toISOString();
    await sleep(2_100);
    const newer = await answered(await commented(FACEBOOK, { words: 'I love it' }));
    await becomes(newer, 'resolved');
    const older = await begun(await alsoCommented(newer, 'Is it sturdy?', { from: newer.from, created_at: earlier }));
    expect(older.conversationId).toBe(newer.conversationId);
    const read = await call(older, 'read');
    expect(read.body.comment).toMatchObject({ id: String(older.itemId), text: 'Is it sturdy?' });
    expect(read.body.thread.map(entry => [entry.text, entry.waiting])).toEqual([['Is it sturdy?', true], ['I love it', false]]);
    await finish(older);
  });
});

// --- Drafts -----------------------------------------------------------------

test.describe('A draft is decided once, by a member of the inbox', () => {
  test('Two people send one draft', async () => {
    const one = await drafted();
    const answers = await Promise.all([decide(one.draftId, 'send', {}, admin), decide(one.draftId, 'send', {}, agent)]);
    expect(answers.map(answer => answer.status).sort()).toEqual([200, 409]);
    expect(answers.find(answer => answer.status === 409).body.error).toBe('draft_decided');
    await eventually(() => published(one), texts => texts.length > 0);
    await sleep(2_000);
    expect(await published(one)).toEqual([`${one.text} ${AI}`]);
  });

  test('A private draft is sent into an inbox the agent does not answer in', async () => {
    const one = await answered(await commented(FACEBOOK, { words: 'Where is my order?' }));
    const [draft] = await proposalsOf(one);
    expect([draft.state, draft.action]).toEqual(['draft', 'private_message']);
    expect((await decide(draft.id, 'send')).status).toBe(200);
    expect((await meta.comments(one.postId))[0].private_reply.text).toContain(draft.text);

    const events = async () =>
      (await standIn.raw(one.conversationId)).filter(delivery => delivery.event === 'inclamo_comment_draft_sent' && delivery.body.account.id === account).map(delivery => delivery.body);
    const [told] = await eventually(events, list => list.length > 0);
    expect(told).toMatchObject({ comment_id: String(one.itemId), action: 'private_message', conversation: { id: one.conversationId } });
    expect(JSON.stringify(told)).not.toContain(draft.text);

    const direct = await eventually(async () => (await itemsOf(one.conversationId))[0].private_message.conversation_id, Boolean);
    const { inbox_id: inboxId } = (await admin.get(`/conversations/${direct}`)).body;
    expect((await standIn.inboxChanges(account)).at(-1).inbox_ids).not.toContain(inboxId);
    await sleep(2_000);
    expect((await events()).length).toBe(1);
  });

  test('The comment is deleted while its draft waits', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    const text = sturdy();
    const noted = `They ask whether it is sturdy, ${word()}`;
    expect((await call(one, 'note', { content: noted })).status).toBe(200);
    const { id } = await propose(one, 'reply', { text });
    expect(await finish(one)).toBe('open');

    await meta.remove(one.commentId);
    const gone = await eventually(() => proposalOf(one, id), proposal => proposal.state === 'withdrawn');
    expect([gone.reason, gone.text]).toEqual(['comment_deleted', null]);
    await becomes(one, 'resolved');
    const kept = JSON.stringify([await messagesOf(one.conversationId), await workOn(one)]);
    expect(kept).not.toContain(noted);
    expect(kept).not.toContain(text);
  });
});

test.describe("The Comments section shows the agent's work", () => {
  test('A colleague was first', async ({ page }) => {
    const one = await drafted();
    await signIn(page, users.agent);
    await page.goto(`/app/accounts/${account}/comments/drafts`);
    const draft = draftOn(page, one);
    await draft.getByTestId('inclamo-ai-draft-edit').click({ timeout: 45_000 });
    await draft.getByTestId('inclamo-ai-draft-text').fill('It is very sturdy indeed.');
    // The list learns of a colleague's decision by itself; this member is faster than that.
    let release;
    const pressed = new Promise(resolve => {
      release = resolve;
    });
    await page.route(/\/inclamo\/comments\/drafts(\?|$)/, async route => {
      await pressed;
      await route.continue();
    });
    const rejected = await decide(one.draftId, 'reject');
    expect(rejected.status).toBe(200);
    await draft.getByTestId('inclamo-ai-draft-send').click();
    await expect(draft.getByTestId('inclamo-ai-draft-problem')).toHaveText('Somebody on the team has just decided about this one, so yours was not needed.');
    release();
    await expect(draft.getByTestId('inclamo-ai-record-said')).toHaveText("The AI agent's suggestion was rejected, so nothing was done.");
    await expect(draft.getByTestId('inclamo-ai-record-when')).toContainText(`Decision: ${rejected.body.decided_by.name}`);
    expect(await published(one)).toEqual([]);
  });

  test('A member opens the settings', async ({ page }) => {
    await openSection(page, users.agent);
    await page.getByTestId('inclamo-ai-settings-link').click();
    const shown = page.getByTestId('inclamo-ai-settings');
    await expect(shown).toHaveAttribute('data-state', 'ready');
    await expect(shown.getByTestId('inclamo-ai-read-only')).toHaveText('Only an administrator can change this page.');
    await expect(shown.getByTestId('inclamo-ai-switch-state')).toHaveText('On');
    await expect(shown.getByTestId('inclamo-ai-turn')).toHaveCount(2);
    await expect(shown.getByTestId('inclamo-ai-stops')).toBeVisible();
    await expect(shown.getByTestId('inclamo-ai-mode')).toHaveCount(13);
    await expect(shown.locator('[data-category="complaint"]').getByTestId('inclamo-ai-mode-name')).toHaveText('Leaves it to the team');
    await expect(shown.locator('button, select, input, [role="switch"]')).toHaveCount(0);
    expect((await agent.put('/inclamo/comments/agent', { enabled: false })).status).toBe(403);
  });
});

// --- What stays with the team, and what is public ---------------------------

test.describe('Complaints and threats go to the team', () => {
  test('An angry customer', async () => {
    const one = await answered(await commented(FACEBOOK, { words: 'It never came, you are a disgrace' }));
    await becomes(one, 'open');
    expect((await proposalsOf(one)).map(proposal => [proposal.state, proposal.reason])).toEqual([['refused', 'team_only']]);
    expect((await meta.comments(one.postId)).map(comment => [comment.hidden, comment.own])).toEqual([[false, false]]);
  });
});

test.describe('Personal data and orders stay out of public comments', () => {
  test('A phone number in a comment', async () => {
    const one = await answered(await commented(INSTAGRAM, { words: 'Call me on 202 555 0147' }));
    const [comment] = await meta.comments(one.postId);
    expect(comment.private_reply.text).toContain('Thank you, we have your number.');
    expect(comment.hidden).toBe(true);
    expect((await callsAbout(one, 'comment_act')).map(entry => [entry.action, entry.outcome])).toEqual([['private_message', 'done'], ['hide', 'done']]);
    await becomes(one, 'resolved');
  });

  test('Where is my order', async () => {
    const one = await answered(await commented(FACEBOOK, { words: 'Where is my order?' }));
    await becomes(one, 'open');
    const [draft, ...others] = await proposalsOf(one);
    expect(others).toEqual([]);
    expect([draft.state, draft.action]).toEqual(['draft', 'private_message']);
    expect(draft.text).toContain('write to us here about your order');
    expect((await meta.comments(one.postId)).map(comment => [comment.own, comment.private_reply])).toEqual([[false, null]]);
  });
});

test.describe('Every public reply of the AI says so', () => {
  test('An edited draft', async ({ page }) => {
    const one = await drafted(`Ja, sie ist so stabil wie unsere ${word()}.`, { language: 'de' });
    await openConversation(page, one.conversationId);
    const draft = draftOn(page, one);
    await draft.getByTestId('inclamo-ai-draft-edit').click();
    const words = `Ja, sie ist sehr stabil, ${word()}.`;
    await draft.getByTestId('inclamo-ai-draft-text').fill(words);
    await draft.getByTestId('inclamo-ai-draft-send').click();
    await expect(draft.getByTestId('inclamo-ai-record-when')).toContainText('The text was changed.', { timeout: 45_000 });
    await eventually(() => published(one), texts => texts.length > 0);
    expect(await published(one)).toEqual([`${words} (KI-Assistent)`]);
  });

  test('The model wrote a link', async () => {
    const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    expect(await propose(one, 'reply', { text: 'Yes, see https://shop.example.test/lamp' })).toEqual({ outcome: 'refused', reason: 'link_in_text' });
    expect(await finish(one)).toBe('open');
    expect(await published(one)).toEqual([]);
  });

  test('Markdown in the text', async () => {
    const text = sturdy();
    const one = await begun(await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    expect(await propose(one, 'reply', { text: 'Your order **12**345 is on its way.' })).toEqual({ outcome: 'refused', reason: 'order_number_in_text' });
    const { outcome, id } = await propose(one, 'reply', { text: `${text}\n\`\`\`` });
    expect(outcome).toBe('draft');
    await finish(one);
    expect((await decide(id, 'send')).status).toBe(200);
    await eventually(() => published(one), texts => texts.length > 0);
    expect(await published(one)).toEqual([`${text} ${AI}`]);
  });
});

test.describe('The agent does on TikTok only what TikTok has', () => {
  test.beforeEach(() => test.skip(!video, 'this stack has no stand-in TikTok for comments'));

  test('A person wants to buy under a TikTok video', async ({ page }) => {
    await openSection(page, users.admin);
    const toggle = page.getByTestId('inclamo-comment-accounts-toggle');
    if ((await toggle.getAttribute('aria-expanded')) === 'false') await toggle.click();
    await page.locator(`[data-testid="inclamo-comment-account"][data-account-id="${video.id}"]`).getByTestId('inclamo-where-to-buy').selectOption('basket');
    await eventually(accounts, list => list.find(entry => entry.id === video.id).where_to_buy === 'basket');

    const one = await answered(await opened(await commentedOnVideo(video, 'I want it!')));
    const [read] = await callsAbout(one, 'comment_read');
    expect(read).toMatchObject({ platform: 'tiktok', where_to_buy: 'basket', allowed: { private_message: false, send_product: false } });
    const [draft, ...others] = await proposalsOf(one);
    expect(others).toEqual([]);
    expect([draft.state, draft.action]).toEqual(['draft', 'reply']);
    expect(draft.text).toContain('the basket on this video');
    expect(await publishedOnVideo(one)).toEqual([]);
    await becomes(one, 'open');
  });

  test('The marker makes the text too long', async () => {
    const one = await begun(await opened(await commentedOnVideo(video, 'What is it made of?')));
    const long = `Solid ${word()} wood, ${'very '.repeat(233)}sturdy.`;
    expect(long.length).toBeLessThanOrEqual(1_200);
    expect(`${long} ${AI}`.length).toBeGreaterThan(1_200);
    expect(await propose(one, 'reply', { text: long })).toEqual({ outcome: 'refused', reason: 'text_too_long' });
    const { id } = await propose(one, 'reply', { text: sturdy() });
    await finish(one);
    const sent = await decide(id, 'send', { text: long });
    expect([sent.status, sent.body.error]).toEqual([422, 'text_too_long']);
    expect((await proposalOf(one, id)).state).toBe('draft');
    expect(await publishedOnVideo(one)).toEqual([]);
  });

  test('An order question under a TikTok video', async () => {
    const one = await answered(await opened(await commentedOnVideo(video, 'Where is my order?')));
    await becomes(one, 'open');
    const [read] = await callsAbout(one, 'comment_read');
    expect(read.allowed.private_message).toBe(false);
    expect(await proposalsOf(one)).toEqual([]);
    expect(await publishedOnVideo(one)).toEqual([]);
  });
});

// --- Automatic public replies, their pace and their pauses ------------------

const LONG = 900_000;
// The post under which the category earned its automatic replies.
let busy;

// Decides about the drafts that are missing, all under one post: the first is
// rejected, the second is edited, the other 48 are sent as they are.
async function earned() {
  const already = (await modeOf(EARNING)).drafts.decided;
  for (let number = already; number < EARNED; number += 1) {
    const one = await begun(busy ? await alsoCommented(busy, 'Is it sturdy?') : await commented(FACEBOOK, { words: 'Is it sturdy?' }));
    busy ||= one;
    const { id } = await propose(one, 'reply', { text: sturdy() });
    await finish(one);
    const answer = number === 0 ? await decide(id, 'reject') : await decide(id, 'send', number === 1 ? { text: sturdy() } : {});
    expect(answer.status, JSON.stringify(answer.body)).toBe(200);
  }
}

const automatic = async () => {
  await earned();
  if (!(await modeOf(EARNING)).automatic_replies) await setMode(EARNING, { mode: 'auto', automatic_replies: true });
};
// Two comments under an Instagram post, and two replies the helpdesk took to
// publish by itself: the second one waits until 20 seconds after the first.
async function twoReplies() {
  await automatic();
  const first = await begun(await commented(INSTAGRAM, { words: 'Is it sturdy?' }));
  const second = await begun(await alsoCommented(first, 'Is it sturdy too?'));
  const texts = [sturdy(), sturdy()];
  const answers = await Promise.all([propose(first, 'reply', { text: texts[0] }), propose(second, 'reply', { text: texts[1] })]);
  expect(answers.map(answer => answer.outcome)).toEqual(['done', 'done']);
  const replies = [first, second].map((one, index) => ({ ...one, text: texts[index], id: Number(answers[index].id) }));
  for (const one of replies) await finish(one);
  return replies;
}
// The one of the two that has not left yet, right after the other one did.
async function waitingOf(replies) {
  const texts = await eventually(() => published(replies[0]), list => list.length === 1, { timeout: 60_000, every: 500 });
  return replies.find(one => texts[0] !== `${one.text} ${AI}`);
}
const withdrawn = one => eventually(() => proposalOf(one, one.id), proposal => proposal.state === 'withdrawn', { timeout: 60_000 });

test.describe('Automatic public replies are earned and turned on by an administrator', () => {
  test('The category earned automatic replies', async ({ page }) => {
    test.setTimeout(LONG);
    await earned();
    expect(await modeOf(EARNING)).toMatchObject({ mode: 'draft', automatic_replies: false, automatic_replies_offered: true, drafts: { decided: 50, unedited: 48 } });
    const shown = await openSettings(page, users.admin);
    const row = shown.locator(`[data-testid="inclamo-ai-mode"][data-category="${EARNING}"]`);
    await expect(row.getByTestId('inclamo-ai-mode-offer')).toContainText('Published without a change: 48 of the last 50 drafts.');
    await expect(row).toHaveAttribute('data-automatic', 'false');
    await row.getByTestId('inclamo-ai-mode-accept').click();
    await expect(row).toHaveAttribute('data-automatic', 'true');
    await expect(row.getByTestId('inclamo-ai-mode-automatic')).toContainText('It publishes these replies by itself, without asking.');
    await expect(row.getByTestId('inclamo-ai-mode-changed')).toContainText('Last change:');
  });
});

test.describe('The agent keeps a pace', () => {
  test('A viral post', async ({ page }) => {
    test.setTimeout(LONG);
    await automatic();
    test.skip(!busy, 'the 50 drafts were decided before this process began');
    const one = await begun(await alsoCommented(busy, 'Is it sturdy?'));
    const before = (await published(one)).length;
    expect(before).toBeGreaterThanOrEqual(20);
    expect(await propose(one, 'reply', { text: sturdy() })).toEqual({ outcome: 'refused', reason: 'limit' });
    expect(await finish(one)).toBe('open');
    await sleep(3_000);
    expect((await published(one)).length).toBe(before);
    const shown = await openSettings(page, users.agent);
    await expect(shown.locator('[data-testid="inclamo-ai-stop"][data-kind="replies_post"]').first()).toContainText('The next comments there wait for the team.');
  });

  test('Two comments at once', async () => {
    test.setTimeout(LONG);
    const replies = await twoReplies();
    const texts = await eventually(() => published(replies[0]), list => list.length === 2, { timeout: 90_000 });
    expect(texts.sort()).toEqual(replies.map(one => `${one.text} ${AI}`).sort());
    const at = [];
    for (const one of replies) at.push((await messagesOf(one.conversationId)).find(message => message.content === `${one.text} ${AI}`).created_at);
    // Whole seconds, each cut off.
    expect(Math.abs(at[0] - at[1])).toBeGreaterThanOrEqual(19);
  });
});

test.describe('A comment conversation shows who has it', () => {
  test('A person takes the conversation while a reply waits', async () => {
    test.setTimeout(LONG);
    const waiting = await waitingOf(await twoReplies());
    expect((await agent.post(`/conversations/${waiting.conversationId}/toggle_status`, { status: 'open' })).status).toBe(200);
    expect((await withdrawn(waiting)).reason).toBe('taken_over');
    expect((await published(waiting)).length).toBe(1);
  });
});

test.describe("The helpdesk enforces the agent's mode in each category", () => {
  test('The mode changes while a reply waits', async () => {
    test.setTimeout(LONG);
    const waiting = await waitingOf(await twoReplies());
    await setMode(EARNING, { automatic_replies: false });
    expect((await withdrawn(waiting)).reason).toBe('mode_changed');
    await becomes(waiting, 'open');
    expect((await published(waiting)).length).toBe(1);
  });
});

test.describe('A draft is decided once, by a member of the inbox', () => {
  test('The conversation is deleted while a reply waits', async () => {
    test.setTimeout(LONG);
    const waiting = await waitingOf(await twoReplies());
    const there = await published(waiting);
    expect((await admin.delete(`/conversations/${waiting.conversationId}`)).status).toBe(200);
    await eventually(async () => (await admin.get(`/conversations/${waiting.conversationId}`)).status, status => status === 404);
    const next = await begun(await alsoCommented(waiting, 'And in black?', { from: waiting.from }));
    expect(next.conversationId).not.toBe(waiting.conversationId);
    expect((await proposalsOf(next)).map(proposal => [proposal.state, proposal.text])).toEqual([['withdrawn', null]]);
    // Past the moment at which the reply would have left.
    await sleep(25_000);
    expect(await published(next)).toEqual(there);
    await finish(next);
  });
});

test.describe('Public AI replies pause when a platform objects', () => {
  test('The platform calls a reply spam', async ({ page }) => {
    test.setTimeout(LONG);
    await meta.actions({ refuse: { code: 368, message: 'The action was found to be abusive', count: 1 } });
    try {
      const replies = await twoReplies();
      const stop = await eventually(async () => (await settings()).stops.find(entry => entry.kind === 'platform_blocked'), Boolean, { timeout: 60_000 });
      expect(Math.round((new Date(stop.ends_at) - new Date(stop.started_at)) / 3_600_000)).toBe(24);
      const kept = async () => Promise.all(replies.map(one => proposalOf(one, one.id)));
      const states = await eventually(kept, list => list.some(proposal => proposal.state === 'withdrawn'), { timeout: 60_000 });
      expect(states.find(proposal => proposal.state === 'withdrawn').reason).toBe('paused');
      expect(await published(replies[0])).toEqual([]);

      const shown = (await openSettings(page, users.admin)).locator(`[data-testid="inclamo-ai-stop"][data-stop-id="${stop.id}"]`);
      await expect(shown.getByTestId('inclamo-ai-stop-reason')).toContainText('Instagram took something published here for spam.');
      await shown.getByTestId('inclamo-ai-stop-lift').click();
      await expect(shown).toHaveCount(0);
    } finally {
      await meta.actions({ refuse: null, silent: 0 });
    }
  });
});
