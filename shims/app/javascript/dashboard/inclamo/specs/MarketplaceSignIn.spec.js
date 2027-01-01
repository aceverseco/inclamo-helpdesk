// A marketplace with a sign-in of its own on Settings → Marketplaces: what is
// said before the administrator is sent there, and what the page says of the
// way back, in both languages.
import { flushPromises, mount } from '@vue/test-utils';
import { createMemoryHistory, createRouter } from 'vue-router';
import settings from 'dashboard/routes/dashboard/settings/settings.routes';
import { setLanguage } from '../i18n';
import { SettingsHeaderStub } from './helpers';
import { nameOf } from './commentHelpers';
import { dialogStubs, later, refusal, teachDialog } from './publicationHelpers';
import { answer, olx, olxAccount, prom, shop, showPage, startHelpdesk } from './marketplaceHelpers';

const { dispatch } = vi.hoisted(() => ({ dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ dispatch }), useMapGetter: () => ({ value: false }) }));
// As in Chatwoot, the frame holds the page back until the list is there.
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', () => ({
  default: { props: ['isLoading'], template: '<div><slot name="header" /><slot v-if="!isLoading" name="body" /></div>' },
}));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));
vi.mock('dashboard/routes/dashboard/settings/settings.routes.chatwoot', () => ({ default: { routes: [] } }));
vi.mock('../components/OrderRolesPage.vue', () => ({ default: { template: '<p />' } }));

const SIGN_IN_PAGE = 'https://www.olx.example/oauth/authorize/?client_id=1&state=example';
const TWO_COUNTRIES = olx({ countries: [{ code: 'ua', title: 'OLX.ua' }, { code: 'pl', title: 'OLX.pl' }] });
const REFUSED = { status: 'refused', problem: 'key_refused', problem_at: '2026-12-27T10:00:00Z' };
const DISCONNECTED = { status: 'disconnected', disconnected_at: '2026-12-27T10:00:00Z' };

let helpdesk;
let page;
let leave;
// The page over a helpdesk that offers OLX, back from a sign-in when `result` is given.
const open = async (connections = [], { platforms = [olx()], result, ...rest } = {}) => {
  helpdesk.get.mockResolvedValue(answer(connections, { platforms, ...rest }));
  page = await showPage(result ? { result } : {});
};
const text = id => page.find(id).text();
const seen = id => page.find(id).exists();
const focused = () => document.activeElement.dataset.testid?.replace('inclamo-marketplaces-', '');
const signIns = () => helpdesk.writes().map(([, , body]) => body);
const notices = () => ['done', 'undone'].filter(seen);

// Leaves for OLX by the given button; the address OLX is opened at.
const leaveBy = async button => {
  helpdesk.post.mockResolvedValue({ data: { authorize_url: SIGN_IN_PAGE } });
  await page.press(button);
  await page.press('sign-in-go');
  return leave.mock.calls.at(-1);
};
// The tab after OLX: a new document over what the browser kept.
const comeBack = async (result, connections, more) => {
  page.wrapper.unmount();
  await open(connections, { result, ...more });
};

beforeEach(() => {
  sessionStorage.clear();
  helpdesk = startHelpdesk();
  leave = vi.spyOn(window, 'open').mockImplementation(() => null);
});
afterEach(() => {
  page?.wrapper.unmount();
  page = null;
  setLanguage('en');
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const WORDS = {
  en: {
    connect: 'Connect an OLX account',
    connectShop: 'Connect a shop',
    before:
      "You will sign in at OLX. Use the account that posts your adverts. OLX has no permission for chats alone and asks for access to the whole account. We use only the chats, the buyers' names and the titles of your adverts. We never see your password.",
    country: 'Country',
    go: 'Go to OLX',
    going: 'Opening OLX…',
    again: 'Sign in again',
    ended: 'OLX no longer lets us in: the access ran out or was taken back. New messages do not come in.',
    troubles: {
      address_blocked:
        'OLX takes no requests from this server until Dec 28, 2026, 09:05 AM. The accounts stay connected, and the messages will come in afterwards.',
      application_refused:
        'OLX does not accept the application of this installation. Its operator has to check it. You do not need to sign in again.',
      right_missing:
        'OLX does not let us read the chats of this account, so messages do not come in. We keep trying. If it does not pass, sign in again.',
      no_answer: 'OLX has not answered since Dec 28, 2026, 08:05 AM. We keep trying.',
    },
    stopped: 'Messages do not come in. Sign in again, and they come to the same inbox.',
    left: 'Messages do not come in. The conversations stay in the inbox.',
    platformSide: 'To end the access on the OLX side too, remove this application in the settings of your OLX account.',
    results: {
      connected: 'The OLX account is connected.',
      reconnected: 'The OLX account is connected again, with its earlier inbox.',
      declined: 'OLX gave no access. Nothing was connected.',
      state_invalid: 'The sign-in took too long or was opened in another browser. Start again.',
      code_refused: 'OLX did not confirm the sign-in. Start again.',
      application_refused: 'OLX does not let this helpdesk read chats. The operator of this installation has to settle it with OLX.',
      connected_elsewhere: 'This OLX account is already connected elsewhere on this installation.',
      another_account: 'You signed in to another OLX account. This connection belongs to Example Workshop. Nothing was changed. Sign out at OLX and try again.',
      no_answer: 'OLX does not answer. Try again in a few minutes.',
    },
    unnamed: 'You signed in to another OLX account, not to the one of this connection. Nothing was changed. Sign out at OLX and try again.',
    refusals: {
      platform_not_offered: 'This marketplace cannot be connected on this helpdesk.',
      country_not_offered: 'OLX of this country is not offered here.',
      encryption_missing: 'Encryption must be configured on this helpdesk before a shop can be connected. Ask its operator.',
    },
    unknown: 'That did not work. Look at the list of shops before you try again.',
  },
  uk: {
    connect: 'Підключити акаунт OLX',
    connectShop: 'Підключити магазин',
    before:
      'Ви увійдете на OLX. Увійдіть в акаунт, з якого розміщено ваші оголошення. Окремого дозволу лише на чати в OLX немає, тому він попросить доступ до всього акаунта. Ми використовуємо тільки чати, імена покупців і назви ваших оголошень. Вашого пароля ми не бачимо.',
    country: 'Країна',
    go: 'Перейти на OLX',
    going: 'Відкриваємо OLX…',
    again: 'Увійти ще раз',
    ended: 'OLX більше не дає нам доступу: він закінчився або його скасували. Нові повідомлення не надходять.',
    troubles: {
      address_blocked: 'До 28 груд. 2026 р., 09:05 OLX не приймає запити з цього сервера. Акаунти залишаються підключеними, повідомлення надійдуть пізніше.',
      application_refused: 'OLX не приймає застосунок цієї системи. Його має перевірити той, хто її обслуговує. Входити на OLX ще раз не потрібно.',
      right_missing:
        'OLX не дозволяє нам читати чати цього акаунта, тому повідомлення не надходять. Пробуємо далі. Якщо це не мине, увійдіть ще раз.',
      no_answer: 'OLX не відповідає з 28 груд. 2026 р., 08:05. Пробуємо далі.',
    },
    stopped: 'Повідомлення не надходять. Увійдіть ще раз, і вони приходитимуть у ту саму вхідну скриньку.',
    left: 'Повідомлення не надходять. Розмови залишаються у вхідних.',
    platformSide: 'Щоб скасувати доступ і на боці OLX, видаліть цей застосунок у налаштуваннях акаунта OLX.',
    results: {
      connected: 'Акаунт OLX підключено.',
      reconnected: 'Акаунт OLX знову підключено, з тією самою вхідною скринькою.',
      declined: 'OLX не надав доступу. Нічого не підключено.',
      state_invalid: 'Вхід тривав надто довго або його відкрили в іншому браузері. Почніть спочатку.',
      code_refused: 'OLX не підтвердив вхід. Почніть спочатку.',
      application_refused: 'OLX не дозволяє цьому хелпдеску читати чати. Це має вирішити з OLX той, хто обслуговує систему.',
      connected_elsewhere: 'Цей акаунт OLX уже підключено деінде в цій системі.',
      another_account: 'Ви увійшли в інший акаунт OLX. Це підключення належить Example Workshop. Нічого не змінено. Вийдіть з акаунта на OLX і спробуйте ще раз.',
      no_answer: 'OLX не відповідає. Спробуйте за кілька хвилин.',
    },
    unnamed: 'Ви увійшли в інший акаунт OLX, а не в той, якому належить це підключення. Нічого не змінено. Вийдіть з акаунта на OLX і спробуйте ще раз.',
    refusals: {
      platform_not_offered: 'Цей маркетплейс не можна підключити в цьому хелпдеску.',
      country_not_offered: 'OLX цієї країни тут недоступний.',
      encryption_missing: 'Щоб підключити магазин, у цьому хелпдеску має бути налаштоване шифрування. Зверніться до його оператора.',
    },
    unknown: 'Не вдалося виконати дію. Перш ніж пробувати ще раз, перегляньте список магазинів.',
  },
};
const CAME_OF_IT = ['connected', 'reconnected'];

describe.each(Object.entries(WORDS))('signing in at a marketplace (%s)', (language, words) => {
  beforeEach(() => setLanguage(language));

  it('says what OLX will ask for and what is used of it before it sends anybody there', async () => {
    await open();
    expect([text('connect-olx'), seen('connect')]).toEqual([words.connect, false]);
    await page.press('connect-olx');

    const dialog = page.find('sign-in').element.closest('dialog');
    expect(nameOf({ attributes: name => dialog.getAttribute(name) })).toBe(words.connect);
    expect(document.getElementById(dialog.getAttribute('aria-describedby')).textContent).toBe(words.before);
    expect([text('sign-in-before'), text('sign-in-go'), focused()]).toEqual([words.before, words.go, 'sign-in-go']);
    // The password is typed at OLX and nowhere else.
    expect(page.find('sign-in').findAll('input')).toEqual([]);
    expect([helpdesk.writes(), leave.mock.calls]).toEqual([[], []]);
  });

  it('does not ask for the country where there is one', async () => {
    await open();
    const opened = await leaveBy('connect-olx');

    expect(seen('country')).toBe(false);
    expect(helpdesk.writes()).toEqual([['post', 'marketplaces/authorizations', { platform: 'olx', country: 'ua' }]]);
    // In this tab: the way back is open only to the browser that left.
    expect(opened).toEqual([SIGN_IN_PAGE, '_self']);
    expect([text('sign-in-go'), page.find('sign-in-go').attributes('aria-disabled')]).toEqual([words.going, 'true']);
  });

  it('asks for the country where there are two', async () => {
    await open([], { platforms: [TWO_COUNTRIES] });
    await page.press('connect-olx');

    const country = page.find('country');
    expect(page.wrapper.find(`label[for="${country.element.id}"]`).text()).toBe(words.country);
    expect([country.findAll('option').map(one => one.text()), country.element.value, focused()]).toEqual([['OLX.ua', 'OLX.pl'], 'ua', 'country']);
    await country.setValue('pl');
    helpdesk.post.mockResolvedValue({ data: { authorize_url: SIGN_IN_PAGE } });
    await page.press('sign-in-go');

    expect(signIns()).toEqual([{ platform: 'olx', country: 'pl' }]);
  });

  it('still asks for a key where a marketplace has one', async () => {
    await open([shop()], { platforms: [olx(), prom()] });
    expect([text('connect'), text('connect-olx')]).toEqual([words.connectShop, words.connect]);
    await page.press('connect');

    expect([text('platform-name'), seen('platform'), seen('field-token'), seen('sign-in')]).toEqual(['Prom.ua', false, true, false]);
    await page.press('cancel');
    await page.press('key');
    expect([seen('field-token'), seen('sign-in')]).toEqual([true, false]);
  });

  it.each(Object.keys(WORDS.en.refusals))('says why nobody is sent to OLX: %s', async error => {
    await open();
    helpdesk.post.mockRejectedValue(refusal(422, { error, message: 'In the language of the account.' }));
    await page.press('connect-olx');
    await page.press('sign-in-go');

    expect([page.find('sign-in-error').attributes('role'), text('sign-in-error')]).toEqual(['alert', words.refusals[error]]);
    expect([text('sign-in-go'), focused(), leave.mock.calls]).toEqual([words.go, 'sign-in-go', []]);
    // What the page offers was out of date, or the refusal would not have come.
    expect(helpdesk.get).toHaveBeenCalledTimes(2);
  });

  it('says so when the helpdesk itself gives no answer', async () => {
    await open([olxAccount()]);
    helpdesk.post.mockRejectedValue(new Error('offline'));
    await page.press('sign-in-again');
    await page.press('sign-in-go');

    expect(text('sign-in-error')).toBe(words.unknown);
  });

  it('offers a refused account to sign in again, and says for which it is', async () => {
    await open([olxAccount(REFUSED)], { platforms: [TWO_COUNTRIES] });
    expect([text('problem'), text('sign-in-again'), seen('key')]).toEqual([words.ended, words.again, false]);
    expect(nameOf(page.find('sign-in-again'))).toBe(`${words.again} Example Workshop`);
    await leaveBy('sign-in-again');

    expect([page.find('sign-in').find('h3').text(), text('sign-in-before')]).toEqual([`${words.again}: Example Workshop`, words.before]);
    // The account stays on the site of its country.
    expect([seen('country'), signIns()]).toEqual([false, [{ platform: 'olx', country: 'ua', connection_id: 7 }]]);
  });

  // By the administrator's clock, which is where the tests run.
  it.each(Object.keys(WORDS.en.troubles))('says what is wrong with an account that stays connected, and speaks of no key: %s', async problem => {
    const blocked = problem === 'address_blocked';
    const times = { problem_at: blocked ? null : new Date(2026, 11, 28, 8, 5).toISOString(), problem_until: blocked ? new Date(2026, 11, 28, 9, 5).toISOString() : null };
    await open([olxAccount({ problem, ...times })]);

    expect([text('problem').replace(/\s/g, ' '), text('sign-in-again'), seen('key')]).toEqual([words.troubles[problem], words.again, false]);
  });

  it('offers the same to an account that is connected or was disconnected', async () => {
    await open([olxAccount(), olxAccount({ id: 8, ...DISCONNECTED })]);

    expect(page.wrapper.findAll('[data-testid="inclamo-marketplaces-sign-in-again"]').map(button => button.text())).toEqual([words.again, words.again]);
    expect(text('stopped')).toBe(words.stopped);
  });

  it('offers no sign-in on a site the operator has no application for', async () => {
    await open([olxAccount(DISCONNECTED)], { platforms: [olx({ offered: false, countries: [] })] });

    expect([seen('sign-in-again'), seen('connect-olx'), text('stopped')]).toEqual([false, false, words.left]);
  });

  it('says how to end the access on the side of OLX, and says it of no other marketplace', async () => {
    await open([olxAccount()]);
    await page.press('disconnect');
    expect(text('confirm-platform')).toBe(words.platformSide);

    page.wrapper.unmount();
    await open([shop()], { platforms: [prom()] });
    await page.press('disconnect');
    expect(seen('confirm-platform')).toBe(false);
  });

  it.each(Object.keys(WORDS.en.results))('says once what came of the sign-in: %s', async result => {
    await open([olxAccount(REFUSED)]);
    await leaveBy('sign-in-again');
    await comeBack(result, [olxAccount(REFUSED)]);

    const notice = CAME_OF_IT.includes(result) ? 'done' : 'undone';
    expect([notices(), text(notice), focused()]).toEqual([[notice], words.results[result], notice]);
    expect(page.find(notice).element.closest('[role]').getAttribute('role')).toBe(CAME_OF_IT.includes(result) ? 'status' : 'alert');
    expect(page.route.query).toEqual({});
    // To start again: for this account, and for another one.
    expect([text('sign-in-again'), text('connect-olx')]).toEqual([words.again, words.connect]);

    await page.press('connect-olx');
    expect(notices()).toEqual([]);
  });

  it('does without the name of an account it does not know', async () => {
    await open([], { result: 'another_account' });
    expect(text('undone')).toBe(words.unnamed);
  });
});

describe('the way back from the marketplace', () => {
  // A screen reader announces what appears in a place it knows already.
  it('is told in a place that was there before its words', async () => {
    const heard = [];
    const watch = new MutationObserver(records =>
      records.forEach(({ target, addedNodes }) => heard.push(...[...addedNodes].filter(node => node.textContent).map(node => [target.getAttribute('role'), node.textContent])))
    );
    watch.observe(document.body, { childList: true, subtree: true });
    await open([], { result: 'declined' });
    watch.disconnect();

    expect(heard).toContainEqual(['alert', WORDS.en.results.declined]);
  });

  it('is told when the list could not be loaded, too', async () => {
    helpdesk.get.mockRejectedValue(new Error('offline'));
    page = await showPage({ result: 'state_invalid' });

    expect([seen('failed'), text('undone'), page.route.query]).toEqual([true, WORDS.en.results.state_invalid, {}]);
  });

  it.each(['made_up', '<b>made up</b>', 'constructor'])('says nothing of a word the helpdesk does not send, and drops it: %s', async result => {
    await open([], { result });

    expect([notices(), page.route.query]).toEqual([[], {}]);
  });

  it('keeps the name of the account out of the address and of what the browser stores', async () => {
    await open([olxAccount(REFUSED)]);
    const [address] = await leaveBy('sign-in-again');

    expect([address, JSON.stringify(signIns()), JSON.stringify({ ...sessionStorage })].filter(kept => kept.includes('Example Workshop'))).toEqual([]);
    expect(sessionStorage).toHaveLength(1);
    await comeBack('another_account', [olxAccount(REFUSED)]);
    expect(sessionStorage).toHaveLength(0);
  });

  it('is told of a new account without the name of an earlier try', async () => {
    await open([olxAccount(REFUSED)]);
    await leaveBy('sign-in-again');
    await page.press('sign-in-cancel');
    await leaveBy('connect-olx');
    await comeBack('another_account', [olxAccount(REFUSED)]);

    expect(text('undone')).toBe(WORDS.en.unnamed);
  });

  it('is open in a browser that stores nothing', async () => {
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('denied');
    });
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new Error('denied');
    });
    await open([olxAccount(REFUSED)]);
    expect(await leaveBy('sign-in-again')).toEqual([SIGN_IN_PAGE, '_self']);
    await comeBack('another_account', [olxAccount(REFUSED)]);

    expect(text('undone')).toBe(WORDS.en.unnamed);
  });
});

describe('leaving for the marketplace', () => {
  it('sends one request however often it is pressed', async () => {
    await open();
    helpdesk.post.mockReturnValue(later().promise);
    await page.press('connect-olx');
    await page.press('sign-in-go');
    await page.press('sign-in-go');

    expect([signIns().length, focused()]).toEqual([1, 'sign-in-go']);
  });

  it('does not send away whoever has closed the dialog', async () => {
    await open();
    const sent = later();
    helpdesk.post.mockReturnValue(sent.promise);
    await page.press('connect-olx');
    await page.press('sign-in-go');
    await page.press('sign-in-cancel');
    sent.resolve({ data: { authorize_url: SIGN_IN_PAGE } });
    await page.show(true);

    expect([leave.mock.calls, sessionStorage.length, focused()]).toEqual([[], 0, 'connect-olx']);
  });

  it('can be started again after the Back of the browser', async () => {
    await open();
    await leaveBy('connect-olx');
    window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }));
    await page.show(true);

    expect(seen('sign-in')).toBe(false);
    await page.press('connect-olx');
    expect([text('sign-in-go'), page.find('sign-in-go').attributes('aria-disabled')]).toEqual([WORDS.en.go, 'false']);
  });

  it('is closed with the page', async () => {
    await open();
    await page.press('connect-olx');
    const { element } = page.wrapper.find('dialog[open]');
    await page.show(false);

    expect(element.open).toBe(false);
  });
});

// The settings frame builds a page anew when its address changes, and this one
// changes its own.
describe("the result in Chatwoot's settings frame", () => {
  const PAGE = '/app/accounts/1/settings/marketplaces';
  let wrapper;
  const openAt = async address => {
    teachDialog();
    helpdesk.get.mockResolvedValue(answer([], { platforms: [olx()] }));
    const router = createRouter({ history: createMemoryHistory(), routes: settings.routes });
    router.push(address);
    await router.isReady();
    wrapper = mount({ template: '<router-view />' }, { attachTo: document.body, global: { plugins: [router], stubs: { ...dialogStubs, BaseSettingsHeader: SettingsHeaderStub } } });
    await flushPromises();
    return router;
  };
  const undone = () => wrapper.find('[data-testid="inclamo-marketplaces-undone"]');
  afterEach(() => wrapper.unmount());

  it('stays, with the focus, once the address is cleared', async () => {
    const router = await openAt(`${PAGE}?result=declined`);

    expect(router.currentRoute.value.fullPath).toBe(PAGE);
    expect(undone().text()).toBe(WORDS.en.results.declined);
    expect(document.activeElement).toBe(undone().element);
    expect(helpdesk.get).toHaveBeenCalledTimes(1);
  });

  it('is gone when the administrator comes back from another settings page', async () => {
    const router = await openAt(`${PAGE}?result=declined`);
    await router.push('/app/accounts/1/settings/order-actions');
    await flushPromises();
    await router.push(PAGE);
    await flushPromises();

    expect(wrapper.find('[data-testid="inclamo-marketplaces-page"]').exists()).toBe(true);
    expect(undone().exists()).toBe(false);
  });
});
