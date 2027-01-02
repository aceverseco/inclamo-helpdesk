// Whether the menu has the public questions and reviews of marketplaces, and what
// is asked for it.
import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import accountPages from '../accountPages';
import { setLanguage } from '../i18n';
import { usePublicTextsOffered } from '../publicTexts/usePublicTextsOffered';
import { flush } from './helpers';
import { later } from './publicationHelpers';

const SHOP = { id: 3, channel_type: 'Channel::Api' };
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
      offered = usePublicTextsOffered({ accountId, inboxes });
      return () => null;
    },
  });
  await flush();
};
const line = () => accountPages.find(({ name }) => name === 'inclamo_public_texts');

beforeEach(() => {
  window.globalConfig = { INCLAMO_MARKETPLACE_PUBLIC: true };
  accountId = ref(1);
  inboxes = ref([CHAT, SHOP]);
  get = vi.fn().mockResolvedValue({ data: { marketplace_public_texts: true } });
  vi.stubGlobal('axios', { get });
});
afterEach(() => {
  wrapper?.unmount();
  window.globalConfig = globalConfig;
  vi.unstubAllGlobals();
  setLanguage('en');
});

describe('the line of questions and reviews', () => {
  it('is there for a member of such a shop, in the language of the page', async () => {
    await start();

    expect(get.mock.calls).toEqual([['/api/v1/accounts/1/inclamo/status']]);
    expect(offered.value).toBe(true);
    expect([true, false, undefined].map(publicTexts => line().visible(inboxes.value, { publicTexts }))).toEqual([true, false, false]);
    expect(line().label()).toBe('Questions and reviews');
    setLanguage('uk');
    expect(line().label()).toBe('Питання й відгуки');
  });

  it.each([
    ['the operator has not switched them on', () => { window.globalConfig = { INCLAMO_MARKETPLACE_PUBLIC: false }; }],
    ['the page has no settings of the installation', () => { window.globalConfig = undefined; }],
    ['the member has no inbox a shop could have', () => { inboxes.value = [CHAT]; }],
  ])('is not there, and nothing is asked, when %s', async (_, arrange) => {
    arrange();
    await start();

    expect(get).not.toHaveBeenCalled();
    expect(offered.value).toBe(false);
  });

  it('is asked about again when a shop may have come, and not once it is there', async () => {
    get.mockResolvedValueOnce({ data: { marketplace_public_texts: false } });
    await start();
    expect(offered.value).toBe(false);

    inboxes.value.push({ ...SHOP, id: 5 });
    await flush();
    expect(offered.value).toBe(true);
    inboxes.value.push({ ...SHOP, id: 6 });
    await flush();
    expect(get).toHaveBeenCalledTimes(2);
  });

  it('counts for the account it was asked about, and is asked again after no answer', async () => {
    const first = later();
    get.mockReturnValueOnce(first.promise);
    get.mockRejectedValueOnce(new Error('offline'));
    await start();
    accountId.value = 2;
    await flush();
    first.resolve({ data: { marketplace_public_texts: true } });
    await flush();
    expect(offered.value).toBe(false);

    accountId.value = 1;
    await flush();
    expect(offered.value).toBe(true);
    accountId.value = 2;
    await flush();
    expect(offered.value).toBe(true);
    expect(get).toHaveBeenCalledTimes(3);
  });
});
