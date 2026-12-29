// monomarket's own words (docs/behavior/monomarket-support/spec.md): in the form
// for a key, on the page of the shops and beside a conversation, in both
// languages. Not the buyer but monomarket's support writes there, and its key
// ends on a day.
import { mount, enableAutoUnmount } from '@vue/test-utils';
import MarketplaceSection from '../components/MarketplaceSection.vue';
import { setLanguage } from '../i18n';
import { byId, refusal } from './publicationHelpers';
import { answer, KEY, prom, shop, showPage, startHelpdesk } from './marketplaceHelpers';
enableAutoUnmount(afterEach);

vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ dispatch: vi.fn() }), useMapGetter: () => ({ value: false }) }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', async () => ({ default: (await import('./helpers')).SettingsLayoutStub }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));

const platform = prom({
  key: 'monomarket',
  title: 'monomarket',
  counterpart: 'platform_support',
  credential_fields: [
    { name: 'token', kind: 'text', secret: true, required: true },
    { name: 'credential_expires_on', kind: 'date', secret: false, required: true },
  ],
});
const monoShop = overrides => shop({ platform: 'monomarket', title: 'monomarket', counterpart: 'platform_support', ...overrides });

const WORDS = {
  en: {
    name: 'monomarket',
    side: "monomarket's support writes here, not the buyer. The buyer does not see your replies.",
    key: 'This key can also approve returns and cancel orders. Inclamo Helpdesk uses it only for support requests.',
    newKey: 'A new key stops the earlier one after 7 days. If another system uses that key, give it the new one too.',
    day: 'Key ends on (the cabinet shows "Активний до")',
    dayNeeded: 'Fill in "Key ends on".',
    dayImpossible: 'Enter a day after today. A key lives 180 days at most.',
    keyRefused: 'monomarket does not accept this key. It is wrong or out of date.',
    refused: 'monomarket no longer accepts the key. Messages do not come in and replies do not leave until an administrator enters a new one.',
    noRight: 'monomarket does not let this key read support requests. Make a new key in the cabinet and enter it here.',
    ends: {
      14: 'The monomarket key ends in 14 days. An administrator should replace it.',
      5: 'The monomarket key ends in 5 days. An administrator should replace it.',
      1: 'The monomarket key ends tomorrow. An administrator should replace it.',
      0: 'The monomarket key ends today. An administrator should replace it.',
      '-3': 'By the date entered with it, the monomarket key has ended. An administrator should replace it.',
    },
    about: { order: 'monomarket: order 88120045', product: 'monomarket: product 200001', ticket: 'monomarket: request 3415872' },
  },
  uk: {
    name: 'monoмаркет',
    side: 'Тут пише підтримка monoмаркету, а не покупець. Покупець не бачить ваших відповідей.',
    key: 'Цей ключ дає змогу також погоджувати повернення та скасовувати замовлення. Inclamo Helpdesk використовує його лише для звернень підтримки.',
    newKey: 'Новий ключ через 7 днів вимкне попередній. Якщо ним користується інша система, вкажіть новий ключ і там.',
    day: 'Ключ діє до (у кабінеті: «Активний до»)',
    dayNeeded: 'Заповніть «Ключ діє до».',
    dayImpossible: 'Введіть день після сьогоднішнього. Ключ діє щонайбільше 180 днів.',
    keyRefused: 'monoмаркет не приймає цей ключ. Він неправильний або застарів.',
    refused: 'monoмаркет більше не приймає ключ. Повідомлення не надходять і відповіді не надсилаються, доки адміністратор не введе новий.',
    noRight: 'monoмаркет не дозволяє цьому ключу читати звернення підтримки. Створіть у кабінеті новий ключ і введіть його тут.',
    ends: {
      14: 'Ключ monoмаркету закінчується через 14 дн. Адміністратору слід його замінити.',
      5: 'Ключ monoмаркету закінчується через 5 дн. Адміністратору слід його замінити.',
      1: 'Ключ monoмаркету закінчується завтра. Адміністратору слід його замінити.',
      0: 'Ключ monoмаркету закінчується сьогодні. Адміністратору слід його замінити.',
      '-3': 'За вказаною датою ключ monoмаркету вже закінчився. Адміністратору слід його замінити.',
    },
    about: { order: 'monoмаркет: замовлення 88120045', product: 'monoмаркет: товар 200001', ticket: 'monoмаркет: звернення 3415872' },
  },
};

let helpdesk;
let page;
const text = id => page.find(id).text();
const open = async (connections = []) => {
  helpdesk.get.mockResolvedValue(answer(connections, { platforms: [platform] }));
  page = await showPage();
};
const focused = () => document.activeElement.dataset.testid?.replace('inclamo-marketplaces-', '');

beforeEach(() => {
  helpdesk = startHelpdesk();
});
afterEach(() => {
  page?.wrapper.unmount();
  page = null;
  setLanguage('en');
  vi.unstubAllGlobals();
});

describe.each(Object.entries(WORDS))('monomarket (%s)', (language, words) => {
  beforeEach(() => setLanguage(language));

  describe('the form', () => {
    const label = name => page.wrapper.find(`label[for="${page.find(`field-${name}`).element.id}"]`).text();
    const fill = async day => {
      await page.press('connect');
      await page.fill('name', 'Example Lamps');
      await page.fill('token', KEY);
      if (day) await page.fill('credential_expires_on', day);
    };

    it('says who writes, what the key can do and what a new one stops, and names the day as the cabinet does', async () => {
      await open();
      await page.press('connect');

      expect([text('platform-name'), text('form-counterpart')]).toEqual([words.name, words.side]);
      expect(text('key-place')).toBe(`${words.key} ${words.newKey}`);
      expect(label('credential_expires_on').replace(/\s+/g, ' ')).toBe(words.day);
    });

    it('says the same where a connected shop gets a new key', async () => {
      await open([monoShop()]);
      await page.press('key');

      expect(text('key-place')).toBe(`${words.key} ${words.newKey}`);
    });

    it('does not leave without the day', async () => {
      await open();
      await fill();
      await page.press('submit');

      expect([text('error'), focused(), helpdesk.writes()]).toEqual([words.dayNeeded, 'field-credential_expires_on', []]);
    });

    it('says how long a key lives where it cannot end on that day, and does not take it for an unknown answer', async () => {
      await open();
      await fill('2027-07-16');
      const refused = { error: 'day_impossible', field: 'credential_expires_on', days: 180, message: 'In the language of the account.' };
      helpdesk.post.mockRejectedValue(refusal(422, refused));
      const asked = helpdesk.get.mock.calls.length;
      await page.press('submit');

      expect([text('error'), focused()]).toEqual([words.dayImpossible, 'field-credential_expires_on']);
      expect(page.find('field-credential_expires_on').attributes('aria-invalid')).toBe('true');
      expect(helpdesk.get).toHaveBeenCalledTimes(asked);
    });

    it.each([
      ['key_refused', 'keyRefused'],
      ['right_missing', 'noRight'],
    ])('says why the key was not taken: %s', async (error, said) => {
      await open();
      await fill('2027-01-16');
      helpdesk.post.mockRejectedValue(refusal(422, { error, right: 'Read chats', message: 'In the language of the account.' }));
      await page.press('submit');

      expect(text('error')).toBe(words[said]);
    });
  });

  describe('the page', () => {
    it('names the shop by monomarket and says who writes there', async () => {
      await open([monoShop()]);

      expect([text('platform-title'), text('counterpart')]).toEqual([words.name, words.side]);
    });

    it('says of a refused key that nothing comes and nothing leaves', async () => {
      await open([monoShop({ status: 'refused', problem: 'key_refused', problem_at: '2026-12-27T10:00:00Z' })]);

      expect(text('problem')).toBe(words.refused);
    });
  });

  describe('beside a conversation', () => {
    const show = marketplace =>
      mount(MarketplaceSection, {
        props: { conversationId: 12, marketplace: { platform: 'monomarket', title: 'monomarket', counterpart: 'platform_support', subject: null, ...marketplace } },
      });
    const shown = (wrapper, id) => byId(wrapper, `inclamo-marketplace-${id}`);

    it.each([
      ['order', '88120045'],
      ['product', '200001'],
      ['ticket', '3415872'],
    ])("has the request's own title and what it is about: %s", (type, id) => {
      const section = show({ subject: { type, id, title: 'Не надійшло замовлення', url: null } });

      expect([shown(section, 'subject').text(), shown(section, 'request').text()]).toEqual([words.about[type], 'Не надійшло замовлення']);
      expect(shown(section, 'counterpart').text()).toBe(words.side);
      expect(shown(section, 'key').exists()).toBe(false);
    });

    it('has no line for a title where there is none', () => {
      const section = show({ subject: { type: 'ticket', id: '3415872', title: null, url: null } });

      expect([shown(section, 'subject').text(), shown(section, 'request').exists()]).toEqual([words.about.ticket, false]);
    });

    it.each(Object.keys(WORDS.en.ends))('says when the key ends: %s', days => {
      expect(shown(show({ key_ends_in_days: Number(days) }), 'key').text()).toBe(words.ends[days]);
    });

    it('says that the key is refused', () => {
      expect(shown(show({ key_refused: true }), 'key').text()).toBe(words.refused);
    });
  });
});
