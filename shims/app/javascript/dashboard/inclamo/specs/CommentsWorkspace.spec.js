import { mount } from '@vue/test-utils';
import { nextTick } from 'vue';
import CommentsWorkspace from '../comments/CommentsWorkspace.vue';
import { commentsApi } from '../comments/api';
import { loadComments } from '../comments/state';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import { DialogStub, flush } from './helpers';
import { conversation, lamp, post, refusal } from './commentFixtures';

const onAction = vi.hoisted(() => ({ current: null }));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({
    subscribeAction: listener => {
      onAction.current = listener;
      return () => {};
    },
  }),
}));
vi.mock('dashboard/composables/useAccount', () => ({ useAccount: () => ({ accountId: { value: 1 }, accountScopedRoute: (name, params) => ({ name, params }) }) }));
vi.mock('dashboard/composables/useAdmin', () => ({ useAdmin: () => ({ isAdmin: { value: false } }) }));
// Chatwoot's sign-in window; its own test is CommentAccounts.spec.js.
vi.mock('../comments/PageSignIn', () => ({ default: { template: '<i />' } }));

const RouterLink = { props: ['to'], template: '<a :data-route="to.name" :data-params="JSON.stringify(to.params || {})"><slot /></a>' };
const stubs = { RouterLink, Dialog: DialogStub, Avatar: true, Spinner: true };
const account = (overrides = {}) => ({ id: 3, platform: 'facebook', name: 'Example Store', inbox_id: 30, enabled: true, receiving: true, unread_since: null, ...overrides });
const page = { has_more: false, cursor: null };
const answers = data => Promise.resolve({ data });

describe('the page of posts with comments', () => {
  let wrapper;
  const show = async (props = {}) => {
    wrapper = mount(CommentsWorkspace, { props: { accountId: 1, ...props }, global: { stubs } });
    await flush();
    await nextTick();
  };
  const at = name => wrapper.find(`[data-testid="${name}"]`);
  const all = name => wrapper.findAll(`[data-testid="${name}"]`);
  const listed = () => all('inclamo-post').map(row => row.attributes('data-post-id'));

  beforeEach(async () => {
    window.globalConfig = { INCLAMO_COMMENTS: true };
    vi.spyOn(commentsApi, 'accounts').mockImplementation(() => answers({ platforms: ['facebook'], permissions: [], accounts: [account()] }));
    vi.spyOn(commentsApi, 'posts').mockImplementation(() => answers({ posts: [post()], page }));
    vi.spyOn(commentsApi, 'post').mockImplementation(() => answers(post()));
    vi.spyOn(commentsApi, 'conversations').mockImplementation(() => answers({ conversations: [conversation()], page }));
    await loadComments(1);
  });
  afterEach(() => {
    wrapper?.unmount();
    vi.restoreAllMocks();
    vi.useRealTimers();
    delete window.globalConfig;
  });

  it('lists the posts with preview, ad mark and what waits, and opens one', async () => {
    const quiet = post({ id: 6, platform: 'instagram', caption: null, preview_url: null, counts: { waiting: 0, received: 1, hidden: 0, older: 0 } });
    commentsApi.posts.mockImplementation(() => answers({ posts: [post({ ad: true }), quiet], page }));
    await show();

    const [first, second] = all('inclamo-post');
    expect(first.text()).toContain('Three lamps for a long evening');
    expect(first.text()).toContain('Comments: 7');
    expect(first.find('[data-testid="inclamo-post-waiting"]').text()).toBe('2 waiting');
    expect(first.find('[data-testid="inclamo-post-ad"]').text()).toBe('Ad');
    expect(first.find('[data-testid="inclamo-post-picture"]').attributes()).toMatchObject({ src: 'https://cdn.example.com/5.jpg', referrerpolicy: 'no-referrer' });
    expect(first.attributes('data-route')).toBe('inclamo_comments_post');
    expect(first.attributes('data-params')).toBe('{"postId":5}');

    expect(second.text()).toContain('A post without text');
    expect(second.text()).toContain('Instagram');
    expect(second.find('[data-testid="inclamo-post-mark"]').exists()).toBe(true);
    expect(second.find('[data-testid="inclamo-post-waiting"]').exists()).toBe(false);
    expect(second.find('[data-testid="inclamo-post-ad"]').exists()).toBe(false);
    expect(at('inclamo-comments-choose').exists()).toBe(true);
  });

  it("shows the platform's mark when a picture is no longer there", async () => {
    await show();
    await at('inclamo-post-picture').trigger('error');
    expect(at('inclamo-post-picture').exists()).toBe(false);
    expect(at('inclamo-post-mark').exists()).toBe(true);
  });

  it('says since when comments are not read, and why', async () => {
    commentsApi.accounts.mockImplementation(() =>
      answers({
        accounts: [
          account({ unread_since: '2026-12-20T09:30:00Z', receiving: false, stopped_reason: 'page_sign_in' }),
          account({ id: 4, name: 'Example Shop', platform: 'instagram', enabled: false }),
          account({ id: 8, name: 'Working Shop' }),
          account({ id: 9, name: 'Silent Shop', receiving: false, read_error: 'a_code_nobody_knows' }),
        ],
      })
    );
    await show();

    // Those that need attention, above the posts (CommentAccounts).
    const accounts = all('inclamo-comment-account');
    expect(accounts.map(one => one.find('[data-testid="inclamo-comment-account-name"]').text())).toEqual(['Example Store', 'Example Shop', 'Silent Shop']);
    expect(accounts[0].find('[role="alert"]').text()).toMatch(/^Facebook no longer accepts the Page's sign-in\..+Since Dec 20, 2026/);
    expect(accounts[1].text()).toContain('Comments are turned off');
    expect(accounts[2].text()).toContain('Comments are not received');
  });

  it('shows the posts of one Page or account when there are several', async () => {
    await show();
    expect(at('inclamo-comments-account').exists()).toBe(false);
    wrapper.unmount();

    commentsApi.accounts.mockImplementation(() => answers({ accounts: [account(), account({ id: 4, name: 'Example Shop' })] }));
    await show();
    await at('inclamo-comments-account').setValue(4);
    await flush();
    expect(commentsApi.posts).toHaveBeenLastCalledWith({ comment_account_id: 4, after: undefined });
  });

  it('says that there is nothing yet, and lets a failed list be asked again', async () => {
    commentsApi.posts.mockImplementation(() => answers({ posts: [], page }));
    await show();
    expect(at('inclamo-posts-none').text()).toContain('No comments yet.');
    wrapper.unmount();

    commentsApi.posts.mockRejectedValueOnce(new Error('offline'));
    await show();
    expect(at('inclamo-posts-failed').text()).toContain('The comments could not be loaded.');

    commentsApi.posts.mockImplementation(() => answers({ posts: [post()], page }));
    await at('inclamo-posts-retry').trigger('click');
    await flush();
    expect(listed()).toEqual(['5']);
  });

  it('adds the next page below, and keeps it when the first one is read again', async () => {
    vi.useFakeTimers();
    const settle = () => vi.advanceTimersByTimeAsync(1);
    const first = { posts: [post()], page: { has_more: true, cursor: 'next' } };
    const second = { posts: [post(), post({ id: 1, caption: 'An older post' })], page };
    commentsApi.posts.mockImplementation(({ after }) => answers(after ? second : first));
    wrapper = mount(CommentsWorkspace, { props: { accountId: 1 }, global: { stubs } });
    await settle();

    await at('inclamo-posts-more').trigger('click');
    await settle();
    expect(commentsApi.posts).toHaveBeenLastCalledWith({ comment_account_id: undefined, after: 'next' });
    expect(listed()).toEqual(['5', '1']);
    expect(at('inclamo-posts-more').exists()).toBe(false);

    // A message of another inbox changes nothing here; one of comments does, once.
    commentsApi.posts.mockClear();
    commentsApi.posts.mockImplementation(() => answers({ posts: [post({ id: 8, caption: 'A new post' }), post()], page: first.page }));
    onAction.current({ type: 'addMessage', payload: { inbox_id: 99 } });
    await vi.advanceTimersByTimeAsync(3000);
    expect(commentsApi.posts).not.toHaveBeenCalled();
    onAction.current({ type: 'addMessage', payload: { inbox_id: 30 } });
    emitter.emit('fetch_conversation_stats');
    emitter.emit(BUS_EVENTS.WEBSOCKET_RECONNECT);
    await vi.advanceTimersByTimeAsync(3000);
    expect(commentsApi.posts).toHaveBeenCalledTimes(1);
    expect(listed()).toEqual(['8', '5', '1']);
  });

  describe('with a post open', () => {
    it('shows the post, its product and its commenters, each with a way into the conversation', async () => {
      const wordless = { ...conversation().last_comment, text: null, attachment_type: 'photo' };
      commentsApi.post.mockImplementation(() => answers(post({ product: lamp, counts: { waiting: 1, received: 3, hidden: 1, older: 4 } })));
      commentsApi.conversations.mockImplementation(() =>
        answers({
          conversations: [conversation({ comments: 3, hidden: 1, assignee: { id: 1, name: 'Nora Example' } }), conversation({ id: 13, status: 'resolved', last_comment: wordless })],
          page,
        })
      );
      await show({ postId: '5' });

      expect(at('inclamo-post-caption').text()).toBe('Three lamps for a long evening');
      expect(at('inclamo-post-open').attributes()).toMatchObject({ href: 'https://www.facebook.com/example/posts/5', rel: 'noopener noreferrer', target: '_blank' });
      expect(at('inclamo-post-older').text()).toBe('Older comments, only counted: 4');
      expect(at('inclamo-post-product-name').text()).toBe('Desk lamp');

      const [first, second] = all('inclamo-commenter');
      expect(first.attributes('data-route')).toBe('conversation_through_inbox');
      expect(JSON.parse(first.attributes('data-params'))).toEqual({ inbox_id: 30, conversation_id: 12 });
      ['Maya Example', 'How much is the lamp?', 'Comments: 3', 'With Nora Example'].forEach(text => expect(first.text()).toContain(text));
      expect(first.find('[data-testid="inclamo-commenter-status"]').text()).toBe('Waiting');
      expect(first.find('[data-testid="inclamo-commenter-hidden"]').text()).toBe('Hidden: 1');
      expect(second.text()).toContain('A picture or a sticker without text');
      expect(second.find('[data-testid="inclamo-commenter-status"]').text()).toBe('Resolved');
      // The open post is marked in the list.
      expect(at('inclamo-post').attributes('aria-current')).toBe('page');
    });

    it('shows the conversations with a hidden comment alone', async () => {
      await show({ postId: '5' });
      expect(at('inclamo-filter-hidden').text()).toBe('Hidden: 1');
      commentsApi.conversations.mockImplementation(() => answers({ conversations: [], page }));

      await at('inclamo-filter-hidden').trigger('click');
      await flush();

      expect(commentsApi.conversations).toHaveBeenLastCalledWith('5', { filter: 'hidden', after: undefined });
      expect(at('inclamo-filter-hidden').attributes('aria-pressed')).toBe('true');
      expect(at('inclamo-conversations-none').text()).toBe('No comment under this post is hidden.');
    });

    it('says that a post is not there, and lets a failed one be asked again', async () => {
      commentsApi.post.mockRejectedValueOnce(refusal(undefined, {}, 404));
      await show({ postId: '99' });
      expect(at('inclamo-post-gone').exists()).toBe(true);
      wrapper.unmount();

      commentsApi.post.mockRejectedValueOnce(new Error('offline'));
      await show({ postId: '5' });
      await at('inclamo-post-retry').trigger('click');
      await flush();
      expect(all('inclamo-commenter')).toHaveLength(1);
    });

    it('takes the product a person picks in the catalogue, and gives it up again', async () => {
      const variant = { id: 'v1', title: 'White', price: { amount: '49.0', currency: 'USD' }, available_for_sale: false };
      vi.spyOn(commentsApi, 'products').mockImplementation(() =>
        answers({ products: [{ id: lamp.id, title: 'Desk lamp', image_url: null, online_store_url: lamp.url, variants: [variant] }], page })
      );
      vi.spyOn(commentsApi, 'confirmProduct').mockRejectedValueOnce(refusal('The store did not answer. Try again.', {}, 502));
      vi.spyOn(commentsApi, 'removeProduct').mockImplementation(() => answers(post()));
      await show({ postId: '5' });

      await at('inclamo-post-product-choose').trigger('click');
      await at('inclamo-product-query').setValue('lamp');
      await at('inclamo-product-query').trigger('keydown.enter');
      await flush();
      expect(commentsApi.products).toHaveBeenCalledWith({ query: 'lamp', after: undefined });
      // The product as a whole, whichever of its variants is on sale.
      expect(at('inclamo-product-variant').exists()).toBe(false);
      await at('inclamo-product-choice').trigger('click');
      await flush();
      expect(at('inclamo-post-product-problem').text()).toBe('The store did not answer. Try again.');

      commentsApi.confirmProduct.mockImplementation(() => answers(post({ product: lamp })));
      await at('inclamo-product-choice').trigger('click');
      await flush();
      expect(commentsApi.confirmProduct).toHaveBeenLastCalledWith(5, 'gid://shopify/Product/11');
      expect(at('inclamo-post-product').text()).toContain('Confirmed by Nora Example');
      expect(at('inclamo-post-product-name').attributes('href')).toBe('https://example-store.com/products/desk-lamp');
      expect(at('inclamo-post-product-dialog').exists()).toBe(false);

      await at('inclamo-post-product-remove').trigger('click');
      await flush();
      expect(commentsApi.removeProduct).toHaveBeenCalledWith(5);
      expect(at('inclamo-post-product-choose').exists()).toBe(true);
    });
  });
});
