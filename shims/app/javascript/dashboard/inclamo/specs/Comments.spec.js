import { mount } from '@vue/test-utils';
import { nextTick } from 'vue';
import { commentsApi } from '../comments/api';
import { commentConversationOf, commentPermissions, commentsOffered, isCommentConversation, loadComments } from '../comments/state';
import sidebarSections from '../sidebarSections';
import Navigation from '../workspace/Navigation.vue';
import conversationRoutes from 'dashboard/routes/dashboard/conversation/conversation.routes';

vi.mock('vue-router', () => ({ useRoute: () => ({ name: 'home', path: '/', params: {}, query: {} }), useRouter: () => ({ push: vi.fn() }) }));
vi.mock('dashboard/routes/dashboard/conversation/conversation.routes.chatwoot', () => ({ default: { routes: [{ name: 'home', path: '/' }] } }));
vi.mock('../workspace/useQueueCounts', async () => {
  const { ref } = await import('vue');
  return { useQueueCounts: () => ref(null) };
});
vi.mock('dashboard/components-next/sidebar/provider', () => ({ useSidebarContext: () => ({ isAllowed: () => true, resolvePath: () => '' }) }));
vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  return { useMapGetter: () => ref({ id: 1, accounts: [{ id: 1, role: 'agent' }] }), useStore: () => ({}) };
});
vi.mock('dashboard/composables/useAccount', async () => {
  const { ref } = await import('vue');
  return { useAccount: () => ({ accountId: ref(1), accountScopedRoute: (name, params) => ({ name, params: { accountId: 1, ...params } }) }) };
});
vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref } = await import('vue');
  return { useUISettings: () => ({ uiSettings: ref({}), updateUISettings: vi.fn() }) };
});

const settle = async () => {
  await new Promise(resolve => {
    setTimeout(resolve, 0);
  });
  await nextTick();
};
const answer = { platforms: ['facebook'], permissions: ['pages_read_user_content'], accounts: [{ id: 3, platform: 'facebook', name: 'Example Store' }] };

describe('the Comments section', () => {
  const calls = { get: vi.fn(), post: vi.fn(), put: vi.fn(), patch: vi.fn(), delete: vi.fn() };

  beforeEach(async () => {
    window.globalConfig = { INCLAMO_COMMENTS: true };
    vi.stubGlobal('axios', calls);
    Object.values(calls).forEach(call => call.mockReset().mockResolvedValue({ data: {} }));
    // Another account than any example's, so that each starts from nothing.
    await loadComments(999);
    calls.get.mockClear();
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    delete window.globalConfig;
  });

  it('calls the addresses of the account', () => {
    commentsApi.accounts();
    commentsApi.switchAccount(3, false);
    commentsApi.recheckAccount(3);
    commentsApi.posts({ after: '10' });
    commentsApi.post(5);
    commentsApi.conversations(5, { filter: 'hidden' });
    commentsApi.waiting();
    commentsApi.card(12);
    commentsApi.products('lamp');
    commentsApi.confirmProduct(5, 'gid://shopify/Product/1');
    commentsApi.removeProduct(5);
    commentsApi.hide(7);
    commentsApi.showAgain(7);
    commentsApi.like(7);
    commentsApi.unlike(7);
    commentsApi.remove(7);
    commentsApi.privateDraft(7, 'gid://shopify/Product/1');
    commentsApi.sendPrivately(7, { private_text: 'Here it is', product_id: 'gid://shopify/Product/1' });

    const made = Object.entries(calls).flatMap(([verb, call]) =>
      call.mock.calls.map(([url, ...rest]) => [verb, url.replace(/^.*\/inclamo\/comments\//, ''), ...rest])
    );
    expect(made).toEqual([
      ['get', 'accounts'],
      ['get', 'posts', { params: { after: '10' } }],
      ['get', 'posts/5'],
      ['get', 'posts/5/conversations', { params: { filter: 'hidden' } }],
      ['get', 'waiting'],
      ['get', 'conversations/12/card'],
      ['get', 'products', { params: { query: 'lamp', after: undefined } }],
      ['get', 'items/7/private_message/draft', { params: { product_id: 'gid://shopify/Product/1' } }],
      ['post', 'accounts/3/recheck'],
      ['post', 'items/7/hide'],
      ['post', 'items/7/like'],
      ['post', 'items/7/private_message', { private_text: 'Here it is', product_id: 'gid://shopify/Product/1' }],
      ['put', 'posts/5/product', { product_id: 'gid://shopify/Product/1' }],
      ['patch', 'accounts/3', { enabled: false }],
      ['delete', 'posts/5/product'],
      ['delete', 'items/7/hide'],
      ['delete', 'items/7/like'],
      ['delete', 'items/7'],
    ]);
  });

  it('asks nothing and stays hidden on an installation without comments', async () => {
    window.globalConfig = {};

    await loadComments(1);

    expect(calls.get).not.toHaveBeenCalled();
    expect(commentsOffered.value).toBe(false);
    expect(commentPermissions()).toEqual([]);
  });

  it('is offered to an account that has something to read, and only to that one', async () => {
    calls.get.mockResolvedValue({ data: answer });
    await loadComments(1);
    expect(commentsOffered.value).toBe(true);
    expect(commentPermissions()).toEqual(['pages_read_user_content']);

    calls.get.mockRejectedValue(new Error('404'));
    await loadComments(2);
    expect(commentsOffered.value).toBe(false);
  });

  it('drops the answer for an account the member has left', async () => {
    let late;
    calls.get.mockReturnValueOnce(
      new Promise(resolve => {
        late = resolve;
      })
    );
    const first = loadComments(1);
    await loadComments(2);
    late({ data: answer });
    await first;

    expect(commentsOffered.value).toBe(false);
  });

  it('has an entry in the navigation only then', async () => {
    const show = () => mount(Navigation, { props: { items: [] }, global: { stubs: { RouterLink: { props: ['to'], template: '<a :data-route="to.name"><slot /></a>' } } } });
    const entry = wrapper => wrapper.find('[data-testid="inclamo-comments-entry"]');

    let wrapper = show();
    await settle();
    expect(entry(wrapper).exists()).toBe(false);

    calls.get.mockResolvedValue({ data: answer });
    wrapper = show();
    await settle();
    expect(entry(wrapper).attributes('data-route')).toBe('inclamo_comments');
    expect(entry(wrapper).text()).toBe('Comments');
  });

  it('says in the navigation how many conversations wait, once that is known', async () => {
    calls.get.mockImplementation(url => (url.endsWith('/waiting') ? Promise.resolve({ data: { waiting: 4 } }) : Promise.resolve({ data: answer })));
    const wrapper = mount(Navigation, { props: { items: [] }, global: { stubs: { RouterLink: { template: '<a><slot /></a>' } } } });
    await settle();
    expect(wrapper.find('[data-testid="inclamo-comments-waiting"]').text()).toBe('4');

    // A failed question keeps the last number, and an account without comments has none.
    calls.get.mockRejectedValue(new Error('offline'));
    vi.useFakeTimers();
    window.dispatchEvent(new Event('focus'));
    await vi.advanceTimersByTimeAsync(3000);
    vi.useRealTimers();
    expect(wrapper.find('[data-testid="inclamo-comments-waiting"]').text()).toBe('4');
    await loadComments(2);
    await settle();
    expect(wrapper.find('[data-testid="inclamo-comments-waiting"]').exists()).toBe(false);
    wrapper.unmount();
  });

  it('has its four pages beside the conversations and the posts', () => {
    expect(conversationRoutes.routes.map(page => [page.name, page.path])).toEqual([
      ['home', '/'],
      ['inclamo_publications', '/app/accounts/:accountId/posts'],
      ['inclamo_comments', '/app/accounts/:accountId/comments'],
      ['inclamo_comments_post', '/app/accounts/:accountId/comments/posts/:postId'],
      ['inclamo_comments_drafts', '/app/accounts/:accountId/comments/drafts'],
      ['inclamo_comments_agent', '/app/accounts/:accountId/comments/agent'],
    ]);
  });

  it('knows a conversation of comments and a direct one that continues it', () => {
    expect(isCommentConversation({ custom_attributes: { inclamo_channel: 'facebook_comment' } })).toBe(true);
    expect(isCommentConversation({ custom_attributes: { inclamo_channel: 'instagram_comment' } })).toBe(true);
    expect(isCommentConversation({ custom_attributes: { inclamo_channel: 'tiktok_shop' } })).toBe(false);
    expect(isCommentConversation(undefined)).toBe(false);
    expect(commentConversationOf({ additional_attributes: { inclamo_comment_conversation: 12 } })).toBe(12);
    expect(commentConversationOf({ additional_attributes: {} })).toBe(null);
  });

  it('is in the sidebar of those conversations only', () => {
    const section = sidebarSections.find(one => one.name === 'inclamo_comments');
    const conversations = {
      1: { custom_attributes: { inclamo_channel: 'facebook_comment' } },
      2: { additional_attributes: { inclamo_comment_conversation: 1 } },
      3: { custom_attributes: {} },
    };
    const Probe = { template: '<i>{{ [1, 2, 3, 4].map(shown).join() }}</i>', methods: { shown: id => section.visible(id) } };
    const seen = () => mount(Probe, { global: { mocks: { $store: { getters: { getConversationById: id => conversations[id] } } } } }).text();

    expect(section.title()).toBe('Comments');
    expect(seen()).toBe('true,true,false,false');
    window.globalConfig = {};
    expect(seen()).toBe('false,false,false,false');
  });
});
