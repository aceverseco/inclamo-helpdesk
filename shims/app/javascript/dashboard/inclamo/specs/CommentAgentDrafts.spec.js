import { mount } from '@vue/test-utils';
import CommentSection from '../comments/CommentSection.vue';
import DraftList from '../comments/DraftList.vue';
import PostProduct from '../comments/PostProduct.vue';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { setLanguage } from '../i18n';
import { commentsApi } from '../comments/api';
import { draftsWaiting, loadAgent } from '../comments/agent';
import { DialogStub, flush } from './helpers';
import { agentOverview, bound, card, comment, lamp, post, proposal, refusal } from './commentFixtures';

const conversations = vi.hoisted(() => ({}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ getters: { getConversationById: id => conversations[id] }, subscribeAction: () => () => {} }),
}));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountScopedRoute: (name, params) => ({ name, params }) }) }));

const RouterLink = { props: ['to'], template: '<a :data-route="to.name" :data-params="JSON.stringify(to.params || {})"><slot /></a>' };
const stubs = { RouterLink, Dialog: DialogStub, Spinner: true };
const answers = data => Promise.resolve({ data });
const page = { has_more: false, cursor: null };
const NORA = { id: 1, name: 'Nora Example' };
const decision = { decided_by: NORA, decided_at: '2026-12-20T11:00:00Z' };
const decidedAlready = () => refusal('Somebody has decided about this draft already.', { error: 'draft_decided' }, 409);

let wrapper;
const at = name => wrapper.find(`[data-testid="${name}"]`);
const all = name => wrapper.findAll(`[data-testid="${name}"]`);
const press = async name => {
  await at(name).trigger('click');
  await flush();
};
const text = name => at(name).text();

beforeEach(() => {
  conversations[12] = { id: 12, status: 'open', custom_attributes: { inclamo_channel: 'facebook_comment' }, messages: [] };
});
afterEach(() => {
  wrapper?.unmount();
  vi.restoreAllMocks();
  vi.useRealTimers();
  setLanguage('en');
});

describe("the AI agent's part of the card beside a conversation", () => {
  const show = async () => {
    wrapper = mount(CommentSection, { props: { conversationId: 12 }, global: { stubs } });
    await flush();
  };
  const proposalsAre = (proposals, turn = null) => commentsApi.proposals.mockImplementation(() => answers({ turn, proposals, suggested_product: null }));

  beforeEach(() => {
    vi.spyOn(commentsApi, 'card').mockImplementation(() => answers(card()));
    vi.spyOn(commentsApi, 'proposals');
    proposalsAre([proposal()]);
  });

  it('shows a draft under its comment, what it will do and the words that are added', async () => {
    await show();

    expect(text('inclamo-ai-draft-effect')).toBe('Public reply, everybody sees it');
    expect(text('inclamo-ai-draft-words')).toBe('It is £49 and in stock.');
    expect(text('inclamo-ai-draft-ending')).toBe('Added at the end: (AI assistant)');
    expect(text('inclamo-ai-draft-send')).toBe('Publish');
    expect(all('inclamo-comment-mark').map(mark => mark.text())).toEqual(['AI draft waits']);
  });

  it('publishes the draft as it is, and says that it is on its way', async () => {
    vi.spyOn(commentsApi, 'sendDraft').mockImplementation(() => answers(proposal({ state: 'taken', ...decision })));
    await show();
    proposalsAre([proposal({ state: 'taken', ...decision })]);
    await press('inclamo-ai-draft-send');

    expect(commentsApi.sendDraft).toHaveBeenCalledWith(31, undefined);
    expect(text('inclamo-ai-record-said')).toBe('The reply is being published.');
    expect(text('inclamo-ai-record-words')).toBe('It is £49 and in stock. (AI assistant)');
    expect(text('inclamo-ai-record-when')).toMatch(/^Decision: Nora Example, Dec 20, 2026/);
    expect(at('inclamo-ai-draft-send').exists()).toBe(false);
  });

  it('sends the changed words, and keeps them when the helpdesk refuses', async () => {
    vi.spyOn(commentsApi, 'sendDraft').mockRejectedValue(refusal('An AI reply holds no web address. Take it out, or write a reply of your own.', { error: 'link_in_text' }));
    await show();
    await press('inclamo-ai-draft-edit');
    expect(at('inclamo-ai-draft-text').element.value).toBe('It is £49 and in stock.');
    expect(text('inclamo-ai-draft-ending')).toContain('(AI assistant)');

    await at('inclamo-ai-draft-text').setValue(' ');
    expect(at('inclamo-ai-draft-send').attributes('disabled')).toBeDefined();
    await at('inclamo-ai-draft-text').setValue('See example.com ');
    await press('inclamo-ai-draft-send');

    expect(commentsApi.sendDraft).toHaveBeenCalledWith(31, 'See example.com');
    expect(text('inclamo-ai-draft-problem')).toBe('An AI reply holds no web address. Take it out, or write a reply of your own.');
    expect(at('inclamo-ai-draft-text').element.value).toBe('See example.com ');

    await press('inclamo-ai-draft-back');
    expect(text('inclamo-ai-draft-words')).toBe('It is £49 and in stock.');
    expect(at('inclamo-ai-draft-problem').exists()).toBe(false);
  });

  it('says that another person has just decided, and what', async () => {
    vi.spyOn(commentsApi, 'sendDraft').mockRejectedValue(decidedAlready());
    await show();
    proposalsAre([proposal({ state: 'rejected', ...decision })]);
    await press('inclamo-ai-draft-send');

    expect(text('inclamo-ai-draft-problem')).toContain('has just decided about this one');
    expect(text('inclamo-ai-record-said')).toContain('was rejected');
    expect(text('inclamo-ai-record-when')).toContain('Nora Example');
    expect(at('inclamo-ai-draft-send').exists()).toBe(false);
  });

  it('rejects a draft', async () => {
    vi.spyOn(commentsApi, 'rejectDraft').mockImplementation(() => answers(proposal({ state: 'rejected', ...decision })));
    await show();
    proposalsAre([proposal({ state: 'rejected', ...decision })]);
    await press('inclamo-ai-draft-reject');

    expect(commentsApi.rejectDraft).toHaveBeenCalledWith(31);
    expect(text('inclamo-ai-record-said')).toBe("The AI agent's suggestion was rejected, so nothing was done.");
  });

  it('shows how a private message starts and that its product gets a price and a link', async () => {
    const product = { id: lamp.id, variant_id: null, title: 'Desk lamp' };
    proposalsAre([proposal({ action: 'send_product', marker: null, text: null, introduction: 'I am the AI assistant of Example Store.', product })]);
    vi.spyOn(commentsApi, 'sendDraft').mockImplementation(() => answers(proposal({ state: 'done', action: 'send_product', ...decision })));
    await show();

    expect(text('inclamo-ai-draft-effect')).toBe('Private message with a product, only this person sees it');
    expect(text('inclamo-ai-draft-opening')).toBe('Added at the beginning: I am the AI assistant of Example Store.');
    expect(text('inclamo-ai-draft-product')).toBe('Product: Desk lamp. Its price now and a link are added when it is sent.');
    expect(at('inclamo-ai-draft-ending').exists()).toBe(false);
    await press('inclamo-ai-draft-send');
    expect(commentsApi.sendDraft).toHaveBeenCalledWith(31, undefined);
  });

  it.each([
    ['hide', 'Hide the comment, it can be shown again', 'Hide'],
    ['like', 'Like the comment as the store', 'Like'],
  ])('has no words to change for "%s"', async (action, effect, label) => {
    proposalsAre([proposal({ action, text: null, marker: null })]);
    await show();
    expect(text('inclamo-ai-draft-effect')).toBe(effect);
    expect(text('inclamo-ai-draft-send')).toBe(label);
    expect(at('inclamo-ai-draft-edit').exists()).toBe(false);
  });

  it('says why a draft cannot be sent now, and lets it be rejected', async () => {
    proposalsAre([proposal({ refusal: { code: 'comment_hidden', message: 'A hidden comment takes no public reply. Show it again first.' } })]);
    await show();
    expect(text('inclamo-ai-draft-blocked')).toBe('The comment is hidden, so a reply cannot be published under it. Show the comment again first.');
    expect(at('inclamo-ai-draft-send').attributes('disabled')).toBeDefined();
    expect(at('inclamo-ai-draft-reject').attributes('disabled')).toBeUndefined();
  });

  it('counts what TikTok takes with the words that are added', async () => {
    proposalsAre([proposal({ platform: 'tiktok', text_limit: 1185, text_unit: 'utf16' })]);
    await show();
    await press('inclamo-ai-draft-edit');
    await at('inclamo-ai-draft-text').setValue('a'.repeat(1185));
    expect(text('inclamo-ai-draft-room')).toBe('Room left: 0');
    expect(at('inclamo-ai-draft-send').attributes('disabled')).toBeUndefined();

    await at('inclamo-ai-draft-text').setValue(`${'a'.repeat(1184)}\u{1F600}`);
    expect(text('inclamo-ai-draft-room')).toContain('shorten it by 1.');
    expect(at('inclamo-ai-draft-send').attributes('disabled')).toBeDefined();
  });

  it('counts a private message as its platform does', async () => {
    proposalsAre([proposal({ action: 'private_message', platform: 'instagram', marker: null, text_limit: 100, text_unit: 'bytes' })]);
    await show();
    await press('inclamo-ai-draft-edit');
    await at('inclamo-ai-draft-text').setValue('ї'.repeat(50));
    expect(text('inclamo-ai-draft-room')).toBe('Room left: 0');

    await at('inclamo-ai-draft-text').setValue('ї'.repeat(51));
    expect(text('inclamo-ai-draft-room')).toBe('Too long for Instagram with the words the helpdesk adds: shorten it by 2.');
    expect(at('inclamo-ai-draft-send').attributes('disabled')).toBeDefined();
  });

  it('shows what the last try to send came to', async () => {
    proposalsAre([proposal({ action: 'hide', text: null, marker: null, reason: 'platform_busy' })]);
    await show();
    expect(text('inclamo-ai-draft-last-try')).toBe('The last try did not work. The platform takes no more requests now. Try again later.');
  });

  it.each([
    [{ state: 'done', action: 'hide' }, 'The AI agent hid this comment by itself.'],
    [{ state: 'done', action: 'like' }, 'The AI agent liked this comment by itself.'],
    [{ state: 'done', action: 'send_product' }, 'The AI agent sent the product privately by itself.'],
    [{ state: 'done' }, 'The AI agent replied in public by itself.'],
    [{ state: 'done', ...decision }, "The AI agent's draft was published."],
    [{ state: 'taken' }, "The AI agent's reply is published by itself in a moment. To stop it, answer the comment yourself."],
    [{ state: 'failed', reason: 'platform_refused' }, 'The reply was not published. The platform refused it. You can try again on the message in the conversation.'],
    [{ state: 'unknown', reason: 'outcome_unknown', action: 'hide' }, 'Facebook did not answer, so it is not known whether this was done. Look at the comment there.'],
    [{ state: 'rejected', reason: 'answered', ...decision }, "The AI agent's draft was not needed: the team answered in its own words."],
    [{ state: 'withdrawn', reason: 'comment_edited' }, "The AI agent's suggestion was taken back. The person changed the comment after the reply was written."],
    [{ state: 'refused', reason: 'no_product', text: null }, 'The AI agent left this to the team. It is not known which product the comment is about.'],
    [{ state: 'refused', reason: 'a_code_nobody_knows', text: null }, 'The AI agent left this to the team. It could not be done.'],
  ])('tells what became of %o', async (one, words) => {
    proposalsAre([proposal(one)]);
    await show();
    expect(text('inclamo-ai-record-said')).toContain(words);
    expect(text('inclamo-ai-record-when')).toContain('Dec 20, 2026');
  });

  it('tells of a refusal only when it explains why the team has the comment', async () => {
    const hidden = proposal({ id: 33, state: 'done', action: 'hide' });
    proposalsAre([hidden, proposal({ id: 32, state: 'refused', reason: 'link_in_text' })]);
    await show();
    expect(all('inclamo-ai-record')).toHaveLength(1);
    wrapper.unmount();

    proposalsAre([hidden, proposal({ id: 32, state: 'refused', reason: 'limit' })]);
    await show();
    expect(all('inclamo-ai-record-said').map(one => one.text())[1]).toContain('It has written as much as it may here for now.');
  });

  it('chooses the comment that waits for a decision, and shows each its own', async () => {
    commentsApi.card.mockImplementation(() => answers(card({ comments: [comment(), comment({ id: 8, message_id: 71, text: 'Thank you' })] })));
    await show();
    expect(all('inclamo-comment').map(one => one.attributes('aria-pressed'))).toEqual(['true', 'false']);
    expect(at('inclamo-ai-proposal').exists()).toBe(true);
    await all('inclamo-comment')[1].trigger('click');
    expect(at('inclamo-ai-proposal').exists()).toBe(false);
  });

  it('says that the agent is at work, or why the comment went past it', async () => {
    conversations[12].status = 'pending';
    proposalsAre([], { comment_id: 7, state: 'open', result: null });
    await show();
    expect(text('inclamo-ai-working')).toBe('The AI agent is working on this comment.');
    wrapper.unmount();

    conversations[12].status = 'open';
    proposalsAre([], { comment_id: 7, state: 'passed', result: 'turns_day' });
    await show();
    expect(text('inclamo-ai-passed')).toContain('went straight to the team. The AI agent has taken as many comments as it may in a day.');
    wrapper.unmount();

    proposalsAre([], { comment_id: 7, state: 'passed', result: 'no_text' });
    await show();
    expect(text('inclamo-ai-passed')).toContain('It holds no words, only a picture or a sticker');
  });

  it('says that the agent left the comment to the team without proposing anything, and where the reason is', async () => {
    const left = async (turn, status = 'open') => {
      conversations[12].status = status;
      proposalsAre([], { comment_id: 7, state: 'finished', result: 'open', noted: false, ...turn });
      await show();
      const said = at('inclamo-ai-left').exists() ? text('inclamo-ai-left') : null;
      wrapper.unmount();
      return said;
    };
    expect(await left({ state: 'open', result: null, noted: true })).toBe('The AI agent left this comment to the team. Its note in the conversation says why.');
    expect(await left({})).toBe('The AI agent did nothing with this comment, so the team has it.');
    // A person took it before the agent was done; the agent is at it; it went past the agent.
    expect(await left({ state: 'open', result: null })).toBeNull();
    expect(await left({ state: 'open', result: null, noted: true }, 'pending')).toBeNull();
    expect(await left({ state: 'passed', result: 'no_text' })).toBeNull();
  });

  it('keeps the card when the agent cannot be asked, and asks again', async () => {
    commentsApi.proposals.mockRejectedValue(new Error('offline'));
    await show();
    expect(at('inclamo-comment-hide').exists()).toBe(true);
    expect(text('inclamo-ai-comment-failed')).toContain('could not be loaded');
    proposalsAre([proposal()]);
    await press('inclamo-ai-comment-retry');
    expect(at('inclamo-ai-proposal').exists()).toBe(true);
  });
});

describe('the list of comments that wait for a decision', () => {
  const show = async () => {
    wrapper = mount(DraftList, { props: { accountId: 1 }, global: { stubs } });
    await flush();
  };
  const draftsAre = (drafts, next = page) => commentsApi.drafts.mockImplementation(() => answers({ drafts, page: next }));
  const listed = () => all('inclamo-ai-draft-row').map(row => row.attributes('data-proposal-id'));

  beforeEach(async () => {
    vi.spyOn(commentsApi, 'agent').mockImplementation(() => answers(agentOverview()));
    vi.spyOn(commentsApi, 'drafts');
    vi.spyOn(commentsApi, 'proposals').mockImplementation(() => answers({ turn: null, proposals: [], suggested_product: null }));
    draftsAre([proposal(), proposal({ id: 35, conversation_id: 14, comment: { text: null, attachment_type: 'photo', written_at: null }, post: { id: 6, caption: null } })]);
    await loadAgent(1);
  });

  it('shows the comment, whose it is, the post and the way to the conversation', async () => {
    await show();
    const [first, second] = all('inclamo-ai-draft-row');
    ['Maya Example', 'Facebook', 'How much is the lamp?', 'Under the post: Three lamps for a long evening', 'It is £49 and in stock.', 'Kind of comment: Another question about a product'].forEach(
      words => expect(first.text()).toContain(words)
    );
    expect(first.find('[data-testid="inclamo-ai-draft-open"]').attributes()).toMatchObject({ 'data-route': 'inbox_conversation', 'data-params': '{"conversation_id":12}' });
    expect(second.text()).toContain('A picture or a sticker without text');
    expect(second.text()).toContain('A post without text');
    expect(draftsWaiting.value).toBe('2');
  });

  it('keeps a decided one in its place, with what became of it, and counts anew', async () => {
    vi.spyOn(commentsApi, 'rejectDraft').mockImplementation(() => answers(proposal({ state: 'rejected', ...decision })));
    await show();
    draftsAre([proposal({ id: 35, conversation_id: 14 })]);
    await press('inclamo-ai-draft-reject');

    expect(listed()).toEqual(['31', '35']);
    expect(text('inclamo-ai-record-said')).toContain('was rejected');
    expect(draftsWaiting.value).toBe('1');
  });

  it('does not bring a decided one back from a list that was asked for before', async () => {
    vi.useFakeTimers();
    vi.spyOn(commentsApi, 'rejectDraft').mockImplementation(() => answers(proposal({ state: 'rejected', ...decision })));
    wrapper = mount(DraftList, { props: { accountId: 1 }, global: { stubs } });
    await vi.advanceTimersByTimeAsync(1);

    let answer;
    commentsApi.drafts.mockImplementationOnce(() => new Promise(resolve => { answer = resolve; }));
    window.dispatchEvent(new Event('focus'));
    await vi.advanceTimersByTimeAsync(2000);
    await at('inclamo-ai-draft-reject').trigger('click');
    answer({ data: { drafts: [proposal()], page } });
    await vi.advanceTimersByTimeAsync(1);

    expect(at('inclamo-ai-proposal').attributes('data-state')).toBe('rejected');
  });

  it('shows what another person decided, and keeps the words that were being written elsewhere', async () => {
    vi.spyOn(commentsApi, 'sendDraft').mockRejectedValue(decidedAlready());
    await show();
    await all('inclamo-ai-draft-edit')[1].trigger('click');
    await at('inclamo-ai-draft-text').setValue('Half a sentence');

    draftsAre([proposal({ id: 35, conversation_id: 14 })]);
    commentsApi.proposals.mockImplementation(() => answers({ turn: null, proposals: [proposal({ state: 'done', ...decision })], suggested_product: null }));
    await press('inclamo-ai-draft-send');
    await flush();

    expect(listed()).toEqual(['31', '35']);
    expect(text('inclamo-ai-draft-problem')).toContain('has just decided');
    expect(text('inclamo-ai-record-said')).toBe("The AI agent's draft was published.");
    expect(at('inclamo-ai-draft-text').element.value).toBe('Half a sentence');
  });

  it('adds the next page', async () => {
    commentsApi.drafts.mockImplementation(after => answers(after ? { drafts: [proposal({ id: 40 })], page } : { drafts: [proposal()], page: { has_more: true, cursor: '31' } }));
    await show();
    await press('inclamo-ai-drafts-more');
    expect(commentsApi.drafts).toHaveBeenLastCalledWith('31');
    expect(listed()).toEqual(['31', '40']);
    expect(at('inclamo-ai-drafts-more').exists()).toBe(false);
  });

  it('says that nothing waits, also when the agent is off, and can be asked again', async () => {
    draftsAre([]);
    await show();
    expect(text('inclamo-ai-drafts-none')).toBe('Nothing waits for a decision. A new draft of the AI agent appears here by itself.');
    commentsApi.agent.mockImplementation(() => answers(agentOverview({ enabled: false })));
    await loadAgent(1);
    await flush();
    expect(text('inclamo-ai-drafts-none')).toContain('does not work on comments now');
    wrapper.unmount();

    commentsApi.drafts.mockRejectedValueOnce(new Error('offline'));
    await show();
    expect(text('inclamo-ai-drafts-failed')).toContain('could not be loaded');
    draftsAre([proposal()]);
    await press('inclamo-ai-drafts-retry');
    expect(listed()).toEqual(['31']);
  });

  it('speaks Ukrainian', async () => {
    setLanguage('uk');
    await show();
    expect(text('inclamo-ai-draft-effect')).toBe('Публічна відповідь, її бачать усі');
    expect(text('inclamo-ai-draft-send')).toBe('Опублікувати');
  });
});

describe('the product the AI agent suggests for a post', () => {
  const suggested = { id: lamp.id, variant_id: null, title: 'Desk lamp', suggested_at: '2026-12-20T10:00:00Z' };

  it('is confirmed by a person, or another one is chosen', async () => {
    vi.spyOn(commentsApi, 'confirmProduct').mockImplementation(() => answers(post({ binding: bound() })));
    wrapper = mount(PostProduct, { props: { post: post({ suggested_product: suggested }) }, global: { stubs: { ...stubs, ProductSearch: true } } });
    expect(text('inclamo-post-product-suggested-name')).toBe('Desk lamp');
    expect(text('inclamo-post-product-suggested')).toContain('Nobody is offered it until you confirm.');

    await press('inclamo-post-product-other');
    expect(at('inclamo-post-product-dialog').exists()).toBe(true);
    await press('inclamo-post-product-confirm');
    expect(commentsApi.confirmProduct).toHaveBeenCalledWith(5, lamp.id, 0);
    expect(wrapper.emitted('changed')[0][0].binding.product).toEqual(lamp);
  });

  it('gives way to the confirmed one', () => {
    wrapper = mount(PostProduct, { props: { post: post({ binding: bound(), suggested_product: suggested }) }, global: { stubs } });
    expect(at('inclamo-post-product-suggested').exists()).toBe(false);
  });

  it('gives way to a choice someone else made meanwhile, which is shown and not written over', async () => {
    const theirs = bound({ url: 'https://example.com/spring%20sale' });
    vi.spyOn(commentsApi, 'confirmProduct').mockRejectedValue(refusal('Someone else changed it.', { error: 'binding_conflict', binding: theirs }, 409));
    wrapper = mount(PostProduct, { props: { post: post({ suggested_product: suggested }) }, global: { stubs } });

    await press('inclamo-post-product-confirm');
    expect(text('inclamo-post-product-problem')).toBe('Someone else changed it.');
    const [[changed]] = wrapper.emitted('changed');
    expect(changed.binding).toEqual(theirs);

    await wrapper.setProps({ post: changed });
    expect(at('inclamo-post-product-suggested').exists()).toBe(false);
    expect(text('inclamo-post-product-name')).toBe('example.com/spring sale');
    expect(at('inclamo-post-product-name').attributes('href')).toBe('https://example.com/spring%20sale');
    expect(text('inclamo-post-product-note')).toContain('A link instead of a product.');
  });

  it.each([
    [{ state: 'inactive' }, 'Not on sale in the store'],
    [{ state: 'missing', title: null, online_store_url: null }, 'Not found in the connected store'],
    [{ online_store_url: null }, 'It is not in the online store, so a message has no link to it.'],
  ])('says what the store tells of the confirmed one: %o', (facts, words) => {
    wrapper = mount(PostProduct, { props: { post: post({ binding: bound({ product: { ...lamp, ...facts } }) }) }, global: { stubs } });
    expect(text('inclamo-post-product-note')).toBe(words);
  });

  it('says in the words of the catalogue why the store cannot be asked', async () => {
    vi.spyOn(commentsApi, 'confirmProduct').mockRejectedValue({ response: { status: 404, data: { error: 'not_connected' } } });
    wrapper = mount(PostProduct, { props: { post: post({ suggested_product: suggested }) }, global: { stubs } });
    await press('inclamo-post-product-confirm');
    expect(text('inclamo-post-product-problem')).toBe(en.PRODUCTS.NOT_CONNECTED);
  });
});

it('has every text of the agent in both languages', () => {
  const keys = node => (typeof node === 'string' ? [''] : Object.entries(node).flatMap(([key, value]) => keys(value).map(rest => `${key}.${rest}`)));
  expect(keys(uk.SOCIAL_COMMENTS.AI)).toEqual(keys(en.SOCIAL_COMMENTS.AI));
});
