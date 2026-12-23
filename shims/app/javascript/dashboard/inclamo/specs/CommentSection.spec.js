import { mount } from '@vue/test-utils';
import CommentSection from '../comments/CommentSection.vue';
import { commentsApi } from '../comments/api';
import { LocalStorage } from 'shared/helpers/localStorage';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { DialogStub, flush } from './helpers';
import { card, comment, draft, lamp, post, refusal } from './commentFixtures';

const conversations = vi.hoisted(() => ({}));
const onAction = vi.hoisted(() => ({ current: null }));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({
    getters: { getConversationById: id => conversations[id] },
    subscribeAction: listener => {
      onAction.current = listener;
      return () => {};
    },
  }),
}));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountScopedRoute: (name, params) => ({ name, params }) }) }));

const RouterLink = { props: ['to'], template: '<a :data-route="to.name" :data-params="JSON.stringify(to.params || {})"><slot /></a>' };
const stubs = { RouterLink, Dialog: DialogStub, Spinner: true };
const answers = data => Promise.resolve({ data });
const LAMP = 'gid://shopify/Product/11';

describe('the card beside a conversation of comments', () => {
  let wrapper;
  const show = async (conversationId = 12) => {
    wrapper = mount(CommentSection, { props: { conversationId }, global: { stubs } });
    await flush();
  };
  const at = name => wrapper.find(`[data-testid="${name}"]`);
  const all = name => wrapper.findAll(`[data-testid="${name}"]`);
  const press = async name => {
    await at(name).trigger('click');
    await flush();
  };
  const buttons = () => ['private', 'reply', 'hide', 'show', 'like', 'unlike', 'delete'].filter(name => at(`inclamo-comment-${name}`).exists());
  const marks = () => all('inclamo-comment-mark').map(mark => mark.text());
  const pressed = () => all('inclamo-comment').map(row => row.attributes('aria-pressed'));
  const cardIs = answer => commentsApi.card.mockImplementation(() => answers(answer));

  beforeEach(() => {
    Object.keys(conversations).forEach(id => delete conversations[id]);
    conversations[12] = { id: 12, custom_attributes: { inclamo_channel: 'facebook_comment' }, messages: [{ id: 70 }, { id: 71 }] };
    conversations[13] = { id: 13, custom_attributes: { inclamo_channel: 'instagram_comment' }, messages: [] };
    conversations[20] = { id: 20, custom_attributes: {}, additional_attributes: { inclamo_comment_conversation: 12 } };
    vi.spyOn(commentsApi, 'card').mockImplementation(() => answers(card()));
  });
  afterEach(() => {
    wrapper?.unmount();
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it('shows the post and only the actions the comment has', async () => {
    await show();
    expect(at('inclamo-post-caption').text()).toBe('Three lamps for a long evening');
    expect(at('inclamo-comment-post-link').attributes('data-params')).toBe('{"postId":5}');
    expect(at('inclamo-comment').text()).toContain('How much is the lamp?');
    expect(buttons()).toEqual(['private', 'hide', 'like', 'delete']);
    expect(at('inclamo-comment-private').text()).toBe('Write privately');
    wrapper.unmount();

    const hidden = comment({
      state: 'hidden',
      liked: true,
      edited_at: '2026-12-20T11:00:00Z',
      from_ad: true,
      actions: ['private_message', 'show', 'unlike', 'delete'],
      refusals: {
        public_reply: { code: 'comment_hidden', message: 'Instagram takes no reply to a hidden comment. Show it again first.' },
        hide: { code: 'already_hidden', message: 'This comment is hidden already.' },
      },
    });
    cardIs(card({ post: post({ product: lamp }), comments: [hidden] }));
    await show(13);
    expect(buttons()).toEqual(['private', 'show', 'unlike', 'delete']);
    expect(at('inclamo-comment-private').text()).toBe('Send the product privately');
    expect(marks()).toEqual(['Hidden', 'Liked', 'Edited', 'Under an ad']);
    // Why the reply box would be refused is said; what a button already shows is not.
    expect(all('inclamo-comment-reason').map(reason => reason.text())).toEqual(['Instagram takes no reply to a hidden comment. Show it again first.']);
  });

  it('hides the comment and shows it again', async () => {
    const hidden = comment({ state: 'hidden', actions: ['show', 'delete'] });
    vi.spyOn(commentsApi, 'hide').mockImplementation(() => answers({ comment: hidden }));
    vi.spyOn(commentsApi, 'showAgain').mockImplementation(() => answers({ comment: comment() }));
    await show();

    cardIs(card({ comments: [hidden] }));
    await press('inclamo-comment-hide');
    expect(commentsApi.hide).toHaveBeenCalledWith(7);
    expect(at('inclamo-comment-notice').text()).toBe('The comment is hidden. You can show it again at any time.');
    expect(marks()).toEqual(['Hidden']);

    cardIs(card());
    await press('inclamo-comment-show');
    expect(commentsApi.showAgain).toHaveBeenCalledWith(7);
    expect(buttons()).toContain('hide');
  });

  it("shows the platform's refusal, and leaves the comment as the helpdesk has it", async () => {
    vi.spyOn(commentsApi, 'like').mockRejectedValue(refusal('The platform refused this action. Nothing was changed.', { reason: '(#200) Permissions error' }));
    await show();
    await press('inclamo-comment-like');

    expect(at('inclamo-comment-problem').text()).toBe('The platform refused this action. Nothing was changed. Facebook says: (#200) Permissions error');
    expect(at('inclamo-comment-notice').exists()).toBe(false);
    // Read again, for an action whose outcome is unknown.
    expect(commentsApi.card).toHaveBeenCalledTimes(2);
  });

  it('deletes only after the person confirms', async () => {
    const deleted = comment({ text: null, state: 'deleted_by_store', actions: [], refusals: {} });
    vi.spyOn(commentsApi, 'remove').mockImplementation(() => answers({ comment: deleted }));
    await show();

    await press('inclamo-comment-delete');
    expect(commentsApi.remove).not.toHaveBeenCalled();
    expect(at('dialog-title').text()).toBe('Delete this comment on Facebook?');
    expect(at('dialog').text()).toContain('How much is the lamp?');
    expect(at('dialog').text()).toContain('it cannot be brought back');

    cardIs(card({ comments: [deleted] }));
    await press('dialog-confirm');
    expect(commentsApi.remove).toHaveBeenCalledWith(7);
    expect(at('dialog').exists()).toBe(false);
    expect(at('inclamo-comment').text()).toContain('Comment deleted');
    expect(marks()).toEqual(['Deleted by the store']);
    expect(buttons()).toEqual([]);
  });

  it('calls deleted only what was deleted, and says when Instagram may only have stopped showing it', async () => {
    cardIs(card({ comments: [comment({ text: null })] }));
    await show();
    expect(at('inclamo-comment').text()).toContain('No text is kept here. Open the post to see the comment.');
    expect(marks()).toEqual([]);
    wrapper.unmount();

    const gone = comment({ text: null, attachment_type: 'photo', state: 'deleted_by_author', actions: [] });
    cardIs(card({ comments: [gone] }));
    await show();
    expect(at('inclamo-comment').text()).toContain('Comment deleted');
    expect(marks()).toEqual(['Deleted by its author']);
    wrapper.unmount();

    cardIs(card({ post: post({ platform: 'instagram' }), comments: [gone] }));
    await show(13);
    expect(marks()).toEqual(['Deleted by its author, or no longer shown by Instagram']);
  });

  it('acts on the comment that is chosen, and a new one does not take its place', async () => {
    const two = [comment(), comment({ id: 8, message_id: 71, text: 'And in blue?' }), comment({ id: 9, own: true, text: 'Our answer' })];
    cardIs(card({ comments: two }));
    vi.spyOn(commentsApi, 'hide').mockImplementation(() => answers({ comment: comment() }));
    const kept = vi.spyOn(LocalStorage, 'updateJsonStore').mockImplementation(() => {});
    const told = vi.fn();
    emitter.on(BUS_EVENTS.TOGGLE_REPLY_TO_MESSAGE, told);
    vi.useFakeTimers();
    wrapper = mount(CommentSection, { props: { conversationId: 12 }, global: { stubs } });
    await vi.advanceTimersByTimeAsync(1);

    // The newest one first; the store's own comments are not offered.
    expect(pressed()).toEqual(['false', 'true']);

    cardIs(card({ comments: [...two, comment({ id: 10, message_id: 72, text: 'Hello?' })] }));
    onAction.current({ type: 'addMessage', payload: { conversation_id: 13 } });
    await vi.advanceTimersByTimeAsync(3000);
    expect(pressed()).toEqual(['false', 'true']);
    onAction.current({ type: 'addMessage', payload: { conversation_id: 12 } });
    await vi.advanceTimersByTimeAsync(3000);
    expect(pressed()).toEqual(['false', 'true', 'false']);

    // The reply box answers the chosen comment too.
    expect(kept).not.toHaveBeenCalled();
    await all('inclamo-comment')[0].trigger('click');
    expect(kept.mock.calls).toEqual([['messageReplyTo', 12, 70]]);
    expect(told).toHaveBeenCalledTimes(1);
    await at('inclamo-comment-reply').trigger('click');
    expect(kept).toHaveBeenLastCalledWith('messageReplyTo', 12, 70);
    expect(told).toHaveBeenCalledTimes(2);
    emitter.off(BUS_EVENTS.TOGGLE_REPLY_TO_MESSAGE, told);

    await at('inclamo-comment-hide').trigger('click');
    await vi.advanceTimersByTimeAsync(1);
    expect(commentsApi.hide).toHaveBeenCalledWith(7);

    // A comment whose message is not loaded cannot be answered by name.
    await all('inclamo-comment')[2].trigger('click');
    expect(at('inclamo-comment-reply').exists()).toBe(false);
  });

  it.each([
    ['sending', null, 'A private message is on its way.'],
    ['sent', 20, 'A private message was sent.'],
    ['refused', null, 'Facebook refused the private message. You can try again.'],
    ['unknown', null, 'Facebook did not say whether the private message arrived, so it is not sent again. Look for it there.'],
  ])('says what became of the private message: %s', async (state, direct, text) => {
    const answered = comment({
      private_message: { state, at: '2026-12-20T12:00:00Z', conversation_id: direct },
      actions: ['public_reply'],
      refusals: { private_message: { code: 'private_message_sent', message: 'This comment already has its one private message.' } },
    });
    cardIs(card({ comments: [answered] }));
    await show();

    expect(at('inclamo-private-state').text()).toContain(text);
    expect(at('inclamo-comment-reason').exists()).toBe(false);
    expect(at('inclamo-private-open').exists()).toBe(direct !== null);
    if (direct) expect(at('inclamo-private-open').attributes('data-params')).toBe('{"conversation_id":20}');
  });

  it('says why a private message can no longer be written', async () => {
    const late = { code: 'private_message_too_late', message: 'The platform takes a private message only within 7 days after the comment.' };
    cardIs(card({ comments: [comment({ actions: ['public_reply', 'hide'], refusals: { private_message: late } })] }));
    await show();
    expect(at('inclamo-comment-private').exists()).toBe(false);
    expect(at('inclamo-comment-reason').text()).toBe(late.message);
  });

  it('leads from the direct conversation back to the comment, and asks for no card there', async () => {
    await show(20);
    expect(at('inclamo-comment-origin').attributes('data-params')).toBe('{"conversation_id":12}');
    expect(commentsApi.card).not.toHaveBeenCalled();
  });

  it('shows a failed card with a way to try again, and only the card of the conversation on screen', async () => {
    commentsApi.card.mockRejectedValueOnce(new Error('offline'));
    await show();
    expect(at('inclamo-comment-failed').text()).toContain('The post could not be loaded.');
    await press('inclamo-comment-retry');
    expect(at('inclamo-comment').exists()).toBe(true);
    wrapper.unmount();

    let late;
    commentsApi.card.mockReturnValueOnce(
      new Promise(resolve => {
        late = resolve;
      })
    );
    await show();
    cardIs(card({ post: post({ caption: 'The other post' }) }));
    await wrapper.setProps({ conversationId: 13 });
    await flush();
    late({ data: card() });
    await flush();
    expect(at('inclamo-post-caption').text()).toBe('The other post');
  });

  describe('the private message', () => {
    const text = () => at('inclamo-private-text').element.value;
    const blocked = () => at('dialog-confirm').attributes('disabled') !== undefined;

    beforeEach(() => {
      const answered = comment({ private_message: { state: 'sent', at: null, conversation_id: 20 }, actions: ['public_reply'], refusals: {} });
      vi.spyOn(commentsApi, 'sendPrivately').mockImplementation(() => answers({ comment: answered, action: {} }));
      vi.spyOn(commentsApi, 'privateDraft').mockImplementation(() => answers(draft()));
      cardIs(card({ post: post({ product: lamp }) }));
    });

    it("starts from the product's draft, which the person changes before sending", async () => {
      await show();
      await press('inclamo-comment-private');

      expect(at('dialog-title').text()).toBe('Private message to Maya Example');
      expect(commentsApi.privateDraft).toHaveBeenCalledWith(7, LAMP);
      expect(text()).toBe('Hello! Here is the product you asked about: Desk lamp, $49.00.');
      expect(at('inclamo-private-price').text()).toBe('$49.00');
      expect(at('inclamo-private-link').text()).toBe('The helpdesk adds this link at the end: https://example-store.com/products/desk-lamp');
      expect(at('inclamo-private-left').text()).toBe(`Room left: ${1800 - text().length}`);
      expect(commentsApi.sendPrivately).not.toHaveBeenCalled();

      await at('inclamo-private-text').setValue('  Hi Maya, it is $49.00.  ');
      await press('dialog-confirm');
      expect(commentsApi.sendPrivately).toHaveBeenCalledWith(7, { private_text: 'Hi Maya, it is $49.00.', product_id: LAMP });
      expect(at('dialog').exists()).toBe(false);
    });

    it('says when the product is sold out, costs from a price or has no address', async () => {
      const product = { ...draft().product, price: { amount: '49.0', currency: 'USD', from: true }, available_for_sale: false };
      commentsApi.privateDraft.mockImplementation(() => answers(draft({ link: null, product })));
      await show();
      await press('inclamo-comment-private');
      expect(at('inclamo-private-price').text()).toBe('from $49.00');
      expect(at('inclamo-private-sold-out').text()).toBe('Sold out now');
      expect(at('inclamo-private-link').text()).toBe('This product is not in the online store, so the message goes without a link.');
    });

    it('goes without a product too, and takes one later below the words already written', async () => {
      const found = { products: [{ id: LAMP, title: 'Desk lamp', image_url: null, online_store_url: null, variants: [] }], page: { has_more: false, cursor: null } };
      vi.spyOn(commentsApi, 'products').mockImplementation(() => answers(found));
      await show();
      await press('inclamo-comment-private');
      await press('inclamo-private-no-product');
      expect(text()).toBe('');
      expect(at('inclamo-private-link').exists()).toBe(false);
      expect(blocked()).toBe(true);

      await at('inclamo-private-text').setValue('Hi Maya!');
      expect(at('inclamo-private-left').text()).toBe('Room left: 1992');
      await press('inclamo-private-pick');
      expect(blocked()).toBe(true);
      await at('inclamo-product-query').setValue('lamp');
      await at('inclamo-product-query').trigger('keydown.enter');
      await flush();
      await press('inclamo-product-name');
      expect(text()).toBe('Hi Maya!\nHello! Here is the product you asked about: Desk lamp, $49.00.');

      await press('inclamo-private-no-product');
      await at('inclamo-private-text').setValue('Hi Maya!');
      await press('dialog-confirm');
      expect(commentsApi.sendPrivately).toHaveBeenCalledWith(7, { private_text: 'Hi Maya!', product_id: undefined });
    });

    it('counts what the platform counts, and sends nothing that is too long', async () => {
      cardIs(card({ post: post({ platform: 'instagram' }), private_message: { text_limit: 10, text_unit: 'bytes' } }));
      await show(13);
      await press('inclamo-comment-private');
      await at('inclamo-private-text').setValue('ñandúes');
      expect(at('inclamo-private-left').text()).toBe('Room left: 1');
      expect(blocked()).toBe(false);
      await at('inclamo-private-text').setValue('ñandúes sí');
      expect(at('inclamo-private-left').text()).toBe('Too long for Instagram: shorten it by 3.');
      expect(blocked()).toBe(true);
    });

    it('stays open with the refusal, and asks for the state of the comment again', async () => {
      commentsApi.sendPrivately.mockRejectedValue(refusal('The platform refused this action. Nothing was changed.', { reason: 'Outside of the allowed window' }));
      await show();
      await press('inclamo-comment-private');
      commentsApi.card.mockClear();
      await press('dialog-confirm');

      expect(at('inclamo-private-problem').text()).toBe('The platform refused this action. Nothing was changed. Facebook says: Outside of the allowed window');
      expect(text()).toContain('Desk lamp');
      expect(commentsApi.card).toHaveBeenCalledTimes(1);
    });

    it('says when the store does not answer, and asks it again', async () => {
      commentsApi.privateDraft.mockRejectedValueOnce(refusal('The store did not answer. Try again.', {}, 502));
      await show();
      await press('inclamo-comment-private');
      expect(at('inclamo-private-problem').text()).toContain('The store did not answer. Try again.');
      await press('inclamo-private-retry');
      expect(text()).toContain('Desk lamp');
      expect(at('inclamo-private-problem').exists()).toBe(false);
    });
  });
});
