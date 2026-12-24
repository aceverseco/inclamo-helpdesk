// Whether the menu offers comments, and what is asked for it. Which lines a
// member gets of it: PublicationsNavigation.spec.js.
import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import { useCommentsOffered } from '../comments/useCommentsOffered';
import { flush } from './helpers';
import { later } from './publicationHelpers';

const PAGE = { id: 3, channel_type: 'Channel::FacebookPage' };
const CHAT = { id: 4, channel_type: 'Channel::WebWidget' };
const { globalConfig } = window;

let get;
let wrapper;
let offered;
let accountId;
let inboxes;

const start = async () => {
  wrapper = mount({
    setup() {
      offered = useCommentsOffered({ accountId, inboxes });
      return () => null;
    },
  });
  await flush();
};

beforeEach(() => {
  window.globalConfig = { INCLAMO_META_COMMENTS: true };
  accountId = ref(1);
  inboxes = ref([CHAT, PAGE]);
  get = vi.fn().mockResolvedValue({ data: { meta_comments: true } });
  vi.stubGlobal('axios', { get });
});
afterEach(() => {
  wrapper.unmount();
  window.globalConfig = globalConfig;
  vi.unstubAllGlobals();
});

describe('the lines of the comments', () => {
  it('are there for an account that comments are offered to', async () => {
    await start();

    expect(get.mock.calls).toEqual([['/api/v1/accounts/1/inclamo/status']]);
    expect(offered.value).toBe(true);
  });

  it.each([
    ['of another account', { meta_comments: false }],
    ['of a helpdesk that does not know of comments', { overlay_version: '0.1.0' }],
  ])('are not there after the answer %s', async (_, data) => {
    get.mockResolvedValue({ data });
    await start();

    expect(get).toHaveBeenCalledTimes(1);
    expect(offered.value).toBe(false);
  });

  it.each([
    ['the installation offers comments to nobody', () => { window.globalConfig = {}; }],
    ['the page has no settings of the installation', () => { window.globalConfig = undefined; }],
    ['the account has no Facebook Page', () => { inboxes.value = [CHAT]; }],
  ])('are not there, and nothing is asked, when %s', async (_, arrange) => {
    arrange();
    await start();

    expect(get).not.toHaveBeenCalled();
    expect(offered.value).toBe(false);
  });

  it('are asked about once, whatever happens to the inboxes', async () => {
    inboxes.value = [];
    const answered = later();
    get.mockReturnValue(answered.promise);
    await start();
    expect(get).not.toHaveBeenCalled();
    inboxes.value = [PAGE];
    await flush();
    inboxes.value = [];
    await flush();
    inboxes.value = [PAGE, CHAT];
    await flush();
    answered.resolve({ data: { meta_comments: true } });
    await flush();

    expect(get).toHaveBeenCalledTimes(1);
    expect(offered.value).toBe(true);
    inboxes.value = [CHAT];
    expect(offered.value).toBe(false);
  });

  it('are asked about for each account, and an answer counts for its own', async () => {
    const first = later();
    get.mockReturnValueOnce(first.promise);
    get.mockResolvedValueOnce({ data: { meta_comments: false } });
    await start();
    accountId.value = 2;
    await flush();
    first.resolve({ data: { meta_comments: true } });
    await flush();

    expect(get.mock.calls.map(([url]) => url)).toEqual(['/api/v1/accounts/1/inclamo/status', '/api/v1/accounts/2/inclamo/status']);
    expect(offered.value).toBe(false);
    accountId.value = 1;
    await flush();
    expect(offered.value).toBe(true);
    expect(get).toHaveBeenCalledTimes(2);
  });

  it.each([
    ['a Page is connected', () => inboxes.value.push({ ...PAGE, id: 5 })],
    ['the inboxes are read again', () => { inboxes.value = [CHAT, PAGE]; }],
  ])('are asked about again after no answer, when %s', async (_, change) => {
    get.mockRejectedValueOnce(new Error('offline'));
    await start();
    expect(offered.value).toBe(false);
    change();
    await flush();

    expect(get).toHaveBeenCalledTimes(2);
    expect(offered.value).toBe(true);
  });

  it('are asked about again after no answer, when the account is opened anew', async () => {
    get.mockRejectedValueOnce(new Error('offline'));
    await start();
    expect(offered.value).toBe(false);
    accountId.value = 2;
    await flush();
    accountId.value = 1;
    await flush();

    expect(get).toHaveBeenCalledTimes(3);
    expect(offered.value).toBe(true);
  });
});
