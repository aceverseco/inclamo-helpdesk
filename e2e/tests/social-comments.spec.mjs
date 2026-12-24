// Scenarios of behavior contract `social-comments`, grouped by requirement.
// Each test is named after its scenario; scripts/check-e2e-coverage.mjs relies
// on that.
//
// Meta is the stand-in of e2e/stand-in-meta: it answers the section's calls as
// Meta's reference pages describe them, sends its webhook events signed with
// the stack's app secret, and tells what stands under a post. The store of this
// file and its connected Page are made by e2e/setup.rb, so no account of the
// other files is touched. The products are the development store's.
//
// Each test writes under posts of its own, so each can also run alone. A poll is
// awaited by asking for it: "Check again" reads an account at once.
import { test, expect } from '@playwright/test';
import { eventually, users } from '../lib/helpdesk.mjs';
import { COMMENTED, meta, person } from '../lib/meta.mjs';
import {
  DAY, FACEBOOK, INCOMING, INSTAGRAM, OUTGOING, accountOf, admin, agent, cardOf, commented, confirmProduct, conversationsOf, findStore, listed, messagesOf,
  openConversation, openSection, postRow, published, receiving, recheck, run, sleep, withMeta, withProduct,
} from '../lib/comments.mjs';

const daysAgo = days => new Date(Date.now() - days * DAY).toISOString();

test.describe.configure({ timeout: 180_000 });

test.beforeAll(({ playwright }) => findStore(playwright));

test.beforeEach(async () => {
  test.skip(!withMeta, 'this stack has no stand-in Meta');
});

// --- helpers of this file ---------------------------------------------------

// Reads the account and waits until the post's comments were read.
async function polled(one) {
  const reads = async () => (await meta.requests()).requests.filter(call => call.method === 'GET' && call.path.endsWith(`/${one.postId}/comments`)).length;
  const before = await reads();
  await recheck(one.platform);
  await eventually(reads, count => count > before);
  await sleep(1_500);
}

async function replyWith(page, words) {
  const replyBox = page.locator('.reply-box');
  const editor = replyBox.locator('.ProseMirror').first();
  await expect(editor).toBeEditable();
  await editor.fill(words);
  await replyBox.getByRole('button', { name: /^Send/ }).click();
}
const reply = (id, words) => eventually(() => messagesOf(id), list => list.some(message => message.content === words)).then(list => list.find(message => message.content === words));
const settled = (id, words, status) => eventually(() => reply(id, words), message => message.status === status, { timeout: 60_000 });
const retry = (page, words) => page.locator('[id^="message"]', { hasText: words }).last().locator('button', { has: page.locator('.i-lucide-refresh-ccw') }).click();

async function sendPrivately(card, page) {
  await card.getByTestId('inclamo-comment-private').click();
  const dialog = page.getByRole('dialog').filter({ has: page.getByTestId('inclamo-private-message-dialog') });
  await expect(dialog.getByTestId('inclamo-private-preparing')).toHaveCount(0);
  await expect(dialog.getByTestId('inclamo-private-text')).not.toHaveValue('');
  await dialog.getByRole('button', { name: 'Send privately', exact: true }).click();
  await expect(card.getByTestId('inclamo-private-state')).toHaveAttribute('data-private-state', 'sent', { timeout: 45_000 });
}

const UTM = platform => new RegExp(`[?&]utm_source=${platform}&utm_medium=comment_dm&utm_campaign=inclamo_comments&utm_content=\\d+$`);

// --- The section ------------------------------------------------------------

test.describe('The Comments section shows comments by post', () => {
  test('A comment under an ad', async ({ page }) => {
    const one = await commented(FACEBOOK, { ad: true });
    await openSection(page);
    const row = postRow(page, one);
    await expect(row.getByTestId('inclamo-post-ad')).toHaveText('Ad');
    await expect(row.getByTestId('inclamo-post-waiting')).toHaveText('1 waiting');
    await row.click();
    await expect(page.getByTestId('inclamo-commenter')).toHaveCount(1);
    await expect(page.getByTestId('inclamo-commenter')).toContainText(one.from.name);
    await expect(page.getByTestId('inclamo-commenter')).toContainText(one.words);
  });

  test('A team member is about to answer', async ({ page }) => {
    for (const platform of [FACEBOOK, INSTAGRAM]) {
      const one = await commented(platform);
      const card = await openConversation(page, one.conversationId);
      await expect(page.getByTestId('inclamo-public-reply')).toHaveText('Public reply, everybody sees it');
      await expect(page.getByTestId('inclamo-reply-target')).toHaveText(`Answers: ${one.words}`);
      await expect(card.getByTestId('inclamo-post-caption')).toHaveText(one.caption);
      // Instagram's like needs a permission this helpdesk does not ask for.
      const like = platform === FACEBOOK ? ['like'] : [];
      for (const action of ['private', 'hide', 'delete', ...like]) await expect(card.getByTestId(`inclamo-comment-${action}`)).toBeVisible();
      for (const action of ['show', 'unlike', 'reply', ...(like.length ? [] : ['like'])]) await expect(card.getByTestId(`inclamo-comment-${action}`)).toHaveCount(0);

      await card.getByTestId('inclamo-comment-hide').click();
      await expect(card.getByTestId('inclamo-comment-notice')).toHaveText('The comment is hidden. You can show it again at any time.');
      await expect(card.getByTestId('inclamo-comment-show')).toBeVisible();
      expect((await meta.comments(one.postId))[0].hidden).toBe(true);
    }
  });
});

test.describe('A comment is received once', () => {
  test('A webhook and a poll bring the same comment', async () => {
    const one = await commented(INSTAGRAM);
    await meta.redeliver(one.commentId);
    await polled(one);
    expect((await listed(one.caption)).counts.received).toBe(1);
    expect((await conversationsOf(one.post)).length).toBe(1);
    expect((await messagesOf(one.conversationId)).filter(message => message.message_type === INCOMING).map(message => message.content)).toEqual([one.words]);
  });

  test('A boosted post on Instagram', async () => {
    const one = await commented(INSTAGRAM);
    const ad = await meta.redeliver(one.commentId, { id: '120000000000990', media_id: '18000000000000990' });
    expect(ad.status).toBe(200);
    // Events are taken in turn, so the next comment is shown after the ad's.
    await meta.comment(one.postId, one.from, 'In black?');
    await eventually(() => listed(one.caption), post => post.counts.received === 2);
    const posts = (await agent.get('/inclamo/comments/posts')).body.posts;
    expect(posts.filter(post => post.external_id === '18000000000000990')).toEqual([]);
    expect((await messagesOf(one.conversationId)).filter(message => message.message_type === INCOMING).map(message => message.content)).toEqual([one.words, 'In black?']);
  });

  test("The store answers in the platform's own app", async ({ page }) => {
    const one = await commented(INSTAGRAM);
    await meta.comment(one.postId, undefined, 'It is 49, we wrote you', { parent_id: one.commentId });
    const answer = await reply(one.conversationId, 'It is 49, we wrote you');
    expect(answer.message_type).toBe(OUTGOING);
    expect((await conversationsOf(one.post)).length).toBe(1);
    await openConversation(page, one.conversationId);
    await expect(page.getByText('It is 49, we wrote you').first()).toBeVisible();
  });

  test('Reading fails', async ({ page }) => {
    await meta.reading({ code: 10, message: 'This app has no permission for the action' });
    try {
      for (let poll = 0; poll < 2; poll += 1) {
        const failures = async () => (await meta.requests()).requests.filter(call => call.outcome === 'refused' && call.path.endsWith(`/${COMMENTED.page}/published_posts`)).length;
        const before = await failures();
        // Asked while the last reading still goes on, the helpdesk starts no other.
        await eventually(async () => {
          await recheck(FACEBOOK);
          return failures();
        }, count => count > before, { every: 1_000 });
      }
      await eventually(() => accountOf(FACEBOOK), entry => entry.unread_since && entry.read_error);
      await openSection(page, users.admin);
      const row = page.locator(`[data-testid="inclamo-comment-account"][data-account-id="${receiving[FACEBOOK].id}"]`);
      await expect(row.getByTestId('inclamo-comment-account-state')).toHaveText('Comments cannot be read');
      await expect(row.getByTestId('inclamo-comment-account-trouble')).toContainText("The Page's sign-in does not include the permission for comments.");
      await expect(row.getByTestId('inclamo-comment-account-trouble')).toContainText(/Since .+\./);

      await meta.reading(null);
      await row.getByTestId('inclamo-comment-account-check').click();
      await eventually(() => accountOf(FACEBOOK), entry => entry.unread_since === null);
      await page.reload();
      await expect(page.getByTestId('inclamo-posts')).toHaveAttribute('data-state', 'ready', { timeout: 45_000 });
      await expect(row).toHaveCount(0);
    } finally {
      await meta.reading(null);
    }
  });
});

test.describe('Only new comments open conversations', () => {
  test('A store with old comments connects', async ({ page }) => {
    const caption = `An older post ${run}`;
    const postId = await meta.post(FACEBOOK, caption);
    const old = 120;
    for (let number = 0; number < old; number += 1) {
      await meta.comment(postId, person(`Reader ${number}`), `Nice ${number}`, { created_at: daysAgo(1 + (number % 28)), deliver: false });
    }
    await polled({ platform: FACEBOOK, postId });
    const post = await eventually(() => listed(caption), found => found?.counts.older === old, { timeout: 60_000 });
    expect(await conversationsOf(post)).toEqual([]);

    await meta.comment(postId, person('Robin Example'), 'Do you ship to Norway?');
    const [conversation] = await eventually(() => conversationsOf(post), list => list.length > 0);
    expect(conversation.commenter.name).toBe('Robin Example');
    await openSection(page);
    await postRow(page, { caption }).click();
    await expect(page.getByTestId('inclamo-commenter')).toHaveCount(1);
    await expect(page.getByTestId('inclamo-post-older')).toHaveText(`Older comments, only counted: ${old}`);
  });
});

test.describe('Edits and deletions are followed', () => {
  test('The author deletes the comment', async ({ page }) => {
    const words = `Call me at the shop ${run}`;
    const one = await commented(FACEBOOK, { words });
    const card = await openConversation(page, one.conversationId);
    await expect(card.getByTestId('inclamo-comment')).toContainText(words);

    await meta.remove(one.commentId);
    await expect(card.getByTestId('inclamo-comment')).toContainText('Comment deleted');
    await expect(card.getByTestId('inclamo-comment-mark')).toHaveText('Deleted by its author');
    await expect(page.getByText(words)).toHaveCount(0);
    expect(JSON.stringify([await messagesOf(one.conversationId), await cardOf(one.conversationId), await conversationsOf(one.post)])).not.toContain(words);
  });
});

test.describe('The team acts only in the ways the platform has', () => {
  test.afterEach(() => meta.actions({ refuse: null, silent: 0 }));

  test('A refused reply', async ({ page }) => {
    const one = await commented(FACEBOOK);
    await openConversation(page, one.conversationId);
    await meta.actions({ refuse: { code: 368, message: 'The action was found to be abusive', count: 1 } });
    const words = `It is 49 ${run}`;
    await replyWith(page, words);
    const refused = await settled(one.conversationId, words, 'failed');
    expect(refused.content_attributes.external_error).toContain('The action was found to be abusive');
    expect(await published(one)).toEqual([]);

    await retry(page, words);
    await eventually(() => published(one), texts => texts.length > 0);
    await settled(one.conversationId, words, 'sent');
    expect(await published(one)).toEqual([words]);
  });

  test('The answer to a sent reply is lost', async ({ page }) => {
    const one = await commented(INSTAGRAM);
    await openConversation(page, one.conversationId);
    await meta.actions({ silent: 1 });
    const words = `It is 49 ${run}`;
    await replyWith(page, words);
    await settled(one.conversationId, words, 'failed');
    expect(await published(one)).toEqual([words]);

    await retry(page, words);
    await settled(one.conversationId, words, 'sent');
    expect(await published(one)).toEqual([words]);
  });
});

test.describe('One private message per comment, continued in the direct conversation', () => {
  test('A product sent privately', async ({ page }) => {
    test.setTimeout(600_000);
    const one = await commented(INSTAGRAM);
    await withProduct(async product => {
      const card = await openConversation(page, one.conversationId);
      await confirmProduct(card, page, product);
      await sendPrivately(card, page);
      const [{ private_reply: sent }] = await meta.comments(one.postId);
      expect(sent.text).toContain(product.title);
      expect(sent.text).toMatch(UTM(INSTAGRAM));

      await meta.writesBack(one.commentId, 'I take it');
      const direct = (await cardOf(one.conversationId)).comments[0].private_message.conversation_id;
      const both = await eventually(() => messagesOf(direct), list => list.some(message => message.content === 'I take it'));
      expect(both.filter(message => [INCOMING, OUTGOING].includes(message.message_type)).map(message => [message.message_type, message.content])).toEqual([
        [OUTGOING, sent.text],
        [INCOMING, 'I take it'],
      ]);

      // Each of the two conversations opens the other.
      await card.getByTestId('inclamo-private-open').click();
      await expect(page).toHaveURL(new RegExp(`/conversations/${direct}(\\D|$)`));
      await expect(page.getByText('I take it').first()).toBeVisible();
      await page.getByTestId('inclamo-comment-origin').click();
      await expect(page).toHaveURL(new RegExp(`/conversations/${one.conversationId}(\\D|$)`));
    });
  });

  test('A second private message', async ({ page }) => {
    const one = await commented(FACEBOOK);
    const [comment] = (await cardOf(one.conversationId)).comments;
    const send = () => agent.post(`/inclamo/comments/items/${comment.id}/private_message`, { private_text: 'We wrote you the price' });
    expect((await send()).status).toBe(201);
    const second = await send();
    expect([second.status, second.body.error]).toEqual([422, 'private_message_sent']);
    expect((await meta.requests()).requests.filter(call => call.path.endsWith('/messages') && call.code)).toEqual([]);

    const card = await openConversation(page, one.conversationId);
    await expect(card.getByTestId('inclamo-private-state')).toContainText('A private message was sent.');
    await expect(card.getByTestId('inclamo-comment-private')).toHaveCount(0);
  });
});

test.describe('The product of a post is confirmed by a person', () => {
  test('A team member confirms a product', async ({ page }) => {
    test.setTimeout(600_000);
    const one = await commented(FACEBOOK);
    await withProduct(async product => {
      const card = await openConversation(page, one.conversationId);
      await expect(card.getByTestId('inclamo-comment-private')).toHaveText('Write privately');
      await confirmProduct(card, page, product);
      await expect(card.getByTestId('inclamo-post-product')).toContainText('Confirmed by');
      await expect(card.getByTestId('inclamo-comment-private')).toHaveText('Send the product privately');
      await card.getByTestId('inclamo-comment-private').click();
      await expect(page.getByTestId('inclamo-private-product')).toContainText(product.title);
      await expect(page.getByTestId('inclamo-private-price')).toContainText(String(product.price));
    });
  });
});

test.describe('A product link is built by code and counted', () => {
  test('A buyer under a Facebook post', async ({ page }) => {
    test.setTimeout(600_000);
    const one = await commented(FACEBOOK);
    await withProduct(async product => {
      const card = await openConversation(page, one.conversationId);
      await confirmProduct(card, page, product);
      await sendPrivately(card, page);
      const [{ private_reply: sent }] = await meta.comments(one.postId);
      expect(sent.text).toContain(product.title);
      expect(sent.text).toContain(String(product.price));
      const link = sent.text.split('\n').at(-1);
      expect(link.startsWith(product.url)).toBe(true);
      expect(link).toMatch(UTM(FACEBOOK));
    });
  });
});
