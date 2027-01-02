// Settings → Marketplaces: what each shop of the list says and offers, in both
// languages. Connecting and changing a key: MarketplaceConnectDialog.spec.js; a
// marketplace with a sign-in of its own: MarketplaceSignIn.spec.js.
import { emitter } from 'shared/helpers/mitt';
import settingsPages from '../settingsPages';
import { setLanguage } from '../i18n';
import { RouterLinkStub } from './helpers';
import { nameOf } from './commentHelpers';
import { later, refusal } from './publicationHelpers';
import { answer, other, prom, shop, showPage, sites, startHelpdesk } from './marketplaceHelpers';

const { dispatch } = vi.hoisted(() => ({ dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ dispatch }), useMapGetter: () => ({ value: false }) }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', async () => ({ default: (await import('./helpers')).SettingsLayoutStub }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));

const TODAY = new Date(2026, 11, 28, 12);
const REFUSED = { status: 'refused', problem: 'key_refused', problem_at: '2026-12-27T10:00:00Z' };
// Five past nine in the morning by the administrator's clock.
const TROUBLE_AT = new Date(2026, 11, 28, 9, 5).toISOString();
const DISCONNECTED = { status: 'disconnected', disconnected_at: '2026-12-27T10:00:00Z' };

let helpdesk;
let page;
const open = async (...given) => {
  helpdesk.get.mockResolvedValue(answer(...given));
  page = await showPage();
};
const text = id => page.find(id).text();
const seen = id => page.find(id).exists();

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'], now: TODAY });
  dispatch.mockClear();
  helpdesk = startHelpdesk();
});
afterEach(() => {
  page?.wrapper.unmount();
  page = null;
  setLanguage('en');
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it('is a settings page for administrators only, offered where the installation has marketplaces', async () => {
  const entry = settingsPages.find(({ path }) => path === 'marketplaces');
  const globalConfig = window.globalConfig;

  expect([entry.name, entry.permissions, entry.label()]).toEqual(['inclamo_marketplaces', ['administrator'], 'Marketplaces']);
  setLanguage('uk');
  expect(entry.label()).toBe('Маркетплейси');
  expect((await entry.component()).default.__name).toBe('MarketplacesPage');
  expect(
    [{ INCLAMO_MARKETPLACES: true }, { INCLAMO_MARKETPLACES: false }, {}, undefined].map(config => {
      window.globalConfig = config;
      return entry.visible();
    })
  ).toEqual([true, false, false, false]);
  window.globalConfig = globalConfig;
});

const WORDS = {
  en: {
    title: 'Marketplaces',
    connect: 'Connect a shop',
    status: { connected: 'Connected', refused: 'Stopped', disconnected: 'Disconnected' },
    key: { connected: 'New key or date', refused: 'New key', disconnected: 'Connect again' },
    disconnect: 'Disconnect',
    inbox: 'Inbox: Prom.ua · Example Lamps',
    counterpart: {
      buyer: 'Buyers write here.',
      platform_operator: "The marketplace's operator writes here, not the buyer.",
      platform_support: "The marketplace's support writes here, not the buyer.",
    },
    problems: {
      key_refused: 'Prom.ua no longer accepts the key. New messages do not come in. Enter a new key.',
      right_missing: "The key may no longer read chats, so messages do not come in. Open that right for it in the marketplace's cabinet and enter the key again.",
      connected_elsewhere: 'This shop is already connected on this installation, so messages do not come in here.',
      something_new: 'Messages do not come in. Enter a new key.',
    },
    trouble: {
      no_answer: 'Prom.ua has not answered since Dec 28, 2026, 09:05 AM. We keep trying.',
      right_missing: 'The key may no longer read chats. Open "Чат: читання та запис" for it in the Prom cabinet. A new key is not needed.',
      dialog_unreadable: 'Since Dec 28, 2026, 09:05 AM one conversation on Prom.ua cannot be read. We keep trying. The other conversations are not affected.',
      message_passed_over: 'One message could not be read, so it was left out (Dec 28, 2026, 09:05 AM). See it on Prom.ua.',
      something_new: 'Some messages may not have come in. Look for them on Prom.ua.',
    },
    right: {
      null: "The key lacks a right on Example Market, so the messages that need it do not come in. Open that right in the marketplace's cabinet. You do not need a new key.",
      'Chat: read and write': 'The key lacks the right "Chat: read and write" on Example Market, so the messages that need it do not come in. Open that right in the marketplace\'s cabinet. You do not need a new key.',
    },
    sites: {
      working: 'Messages come in',
      not_read: 'Not read yet',
      not_given: 'No dialogs',
      no_answer: 'Does not answer',
      right_missing: 'The key may not read chats',
      other: 'Messages may be missing',
      something_new: 'Messages may be missing',
    },
    notGiven: 'Prom gives no Bigl dialogs for this shop. If it does not sell on Bigl, nothing needs to be done.',
    bigl: 'Bigl has not answered since Dec 28, 2026, 09:05 AM. We keep trying.',
    conversation: 'Open conversation #42',
    stopped: 'Messages do not come in. Connect the shop again, and they come to the same inbox.',
    left: 'Messages do not come in. The conversations stay in the inbox.',
    until: 'The key is valid until Jan 11, 2027',
    ends: {
      '2027-01-11': 'The key ends in 14 days. Enter a new key or a new date.',
      '2026-12-29': 'The key ends tomorrow. Enter a new key or a new date.',
      '2026-12-28': 'The key ends today. Enter a new key or a new date.',
      '2026-12-27': 'By the date you entered, the key has ended. Enter a new key or a new date.',
    },
    confirm: 'Messages will stop coming. The conversations stay.',
    disconnected: 'Example Lamps is disconnected.',
    noAnswer: 'Prom.ua does not answer. Try again in a few minutes.',
    encryption: 'Encryption must be configured on this helpdesk before a shop can be connected. Ask its operator.',
    notOffered: 'No new shop can be connected: this helpdesk offers no marketplace. Its operator can add one.',
    none: 'No shop is connected yet.',
  },
  uk: {
    title: 'Маркетплейси',
    connect: 'Підключити магазин',
    status: { connected: 'Підключено', refused: 'Зупинено', disconnected: 'Відключено' },
    key: { connected: 'Новий ключ або дата', refused: 'Новий ключ', disconnected: 'Підключити знову' },
    disconnect: 'Відключити',
    inbox: 'Вхідні: Prom.ua · Example Lamps',
    counterpart: {
      buyer: 'Тут пишуть покупці.',
      platform_operator: 'Тут пише оператор маркетплейсу, а не покупець.',
      platform_support: 'Тут пише підтримка маркетплейсу, а не покупець.',
    },
    problems: {
      key_refused: 'Prom.ua більше не приймає ключ. Нові повідомлення не надходять. Введіть новий ключ.',
      right_missing: 'Ключ більше не має доступу до чатів, тому повідомлення не надходять. Відкрийте йому цей доступ у кабінеті маркетплейсу й введіть ключ ще раз.',
      connected_elsewhere: 'Цей магазин уже підключено в цій системі, тому повідомлення сюди не надходять.',
      something_new: 'Повідомлення не надходять. Введіть новий ключ.',
    },
    trouble: {
      no_answer: 'Prom.ua не відповідає з 28 груд. 2026 р., 09:05. Пробуємо далі.',
      right_missing: 'Ключ більше не має доступу до чатів. Відкрийте йому «Чат: читання та запис» у кабінеті Prom. Новий ключ не потрібен.',
      dialog_unreadable: 'З 28 груд. 2026 р., 09:05 не вдається прочитати одну розмову на Prom.ua. Пробуємо далі. Інших розмов це не стосується.',
      message_passed_over: 'Одне повідомлення не вдалося прочитати, тому його пропущено (28 груд. 2026 р., 09:05). Його видно на Prom.ua.',
      something_new: 'Деякі повідомлення могли не надійти. Перевірте їх на Prom.ua.',
    },
    right: {
      null: 'Ключу бракує одного з доступів на Example Market, тому повідомлення, для яких він потрібен, не надходять. Відкрийте цей доступ у кабінеті маркетплейсу. Новий ключ не потрібен.',
      'Чат: читання та запис': 'Ключу на Example Market бракує доступу «Чат: читання та запис», тому повідомлення, для яких він потрібен, не надходять. Відкрийте цей доступ у кабінеті маркетплейсу. Новий ключ не потрібен.',
    },
    sites: {
      working: 'Повідомлення надходять',
      not_read: 'Ще не прочитано',
      not_given: 'Розмов немає',
      no_answer: 'Не відповідає',
      right_missing: 'Ключ не має доступу до чатів',
      other: 'Повідомлення могли не надійти',
      something_new: 'Повідомлення могли не надійти',
    },
    notGiven: 'Prom не віддає розмов Bigl для цього магазину. Якщо він не продає на Bigl, нічого робити не треба.',
    bigl: 'Bigl не відповідає з 28 груд. 2026 р., 09:05. Пробуємо далі.',
    conversation: 'Відкрити розмову #42',
    stopped: 'Повідомлення не надходять. Підключіть магазин знову, і вони приходитимуть у ту саму вхідну скриньку.',
    left: 'Повідомлення не надходять. Розмови залишаються у вхідних.',
    until: 'Ключ діє до 11 січ. 2027 р.',
    ends: {
      '2027-01-11': 'Ключ діє ще 14 днів. Введіть новий ключ або нову дату.',
      '2026-12-29': 'Термін дії ключа закінчується завтра. Введіть новий ключ або нову дату.',
      '2026-12-28': 'Термін дії ключа закінчується сьогодні. Введіть новий ключ або нову дату.',
      '2026-12-27': 'За вказаною датою термін дії ключа минув. Введіть новий ключ або нову дату.',
    },
    confirm: 'Повідомлення більше не надходитимуть. Розмови залишаться.',
    disconnected: 'Example Lamps відключено.',
    noAnswer: 'Prom.ua не відповідає. Спробуйте за кілька хвилин.',
    encryption: 'Щоб підключити магазин, у цьому хелпдеску має бути налаштоване шифрування. Зверніться до його оператора.',
    notOffered: 'Підключити новий магазин не можна: у цьому хелпдеску немає доступних маркетплейсів. Додати їх може його оператор.',
    none: 'Жоден магазин ще не підключено.',
  },
};

describe.each(Object.entries(WORDS))('the marketplaces page (%s)', (language, words) => {
  beforeEach(() => setLanguage(language));

  it('shows a connected shop with its inbox, and offers a new key or date and to disconnect', async () => {
    await open([shop({ credential_expires_on: '2027-01-12' })]);

    expect(page.wrapper.find('[data-testid="settings-title"]').text()).toBe(words.title);
    expect([text('name'), text('platform-title'), text('status'), text('counterpart')]).toEqual(['Example Lamps', 'Prom.ua', words.status.connected, words.counterpart.buyer]);
    expect(text('inbox')).toBe(words.inbox);
    expect(page.wrapper.findComponent(RouterLinkStub).props('to')).toEqual({ name: 'inbox_dashboard', params: { inbox_id: 9 } });
    expect([text('connect'), text('key'), text('disconnect')]).toEqual([words.connect, words.key.connected, words.disconnect]);
    // The same words stand beside every shop: a screen reader adds which one it is.
    expect([nameOf(page.find('key')), nameOf(page.find('disconnect'))]).toEqual([`${words.key.connected} Example Lamps`, `${words.disconnect} Example Lamps`]);
    expect([seen('ends'), seen('problem'), seen('stopped'), seen('none')]).toEqual([false, false, false, false]);
  });

  it.each(Object.keys(WORDS.en.problems))('says why a refused shop stopped, and offers a new key: %s', async problem => {
    await open([shop({ ...REFUSED, problem, credential_expires_on: '2026-12-27' })]);

    expect([text('status'), text('problem'), text('key'), text('disconnect')]).toEqual([words.status.refused, words.problems[problem], words.key.refused, words.disconnect]);
    expect(seen('ends')).toBe(false);
  });

  it.each(Object.keys(WORDS.en.trouble))('says what is wrong with a shop that goes on, and asks for no key: %s', async problem => {
    await open([shop({ problem, problem_at: TROUBLE_AT })]);

    expect([text('status'), text('problem').replace(/\s/g, ' '), text('key'), text('disconnect')]).toEqual([words.status.connected, words.trouble[problem], words.key.connected, words.disconnect]);
    expect(seen('problem-conversation')).toBe(false);
  });

  it('names the right a key lacks where the helpdesk knows it', async () => {
    const lacking = Object.keys(words.right).map((right, id) =>
      shop({ id, platform: 'example', title: 'Example Market', problem: 'right_missing', problem_at: TROUBLE_AT, problem_right: right === 'null' ? null : right })
    );
    await open(lacking, { platforms: [prom(), other()] });

    expect(page.wrapper.findAll('[data-testid="inclamo-marketplaces-problem"]').map(one => one.text())).toEqual(Object.values(words.right));
    expect(text('key')).toBe(words.key.connected);
  });

  it.each(Object.keys(WORDS.en.sites))('says how each site is read that the key of a shop opens: %s', async state => {
    await open([shop({ sites: sites('working', state) })]);

    const shown = page.wrapper.findAll('[data-testid="inclamo-marketplaces-site"]');
    expect(shown.map(site => site.text())).toEqual([`Prom.ua: ${words.sites.working}`, `Bigl: ${words.sites[state]}`]);
    expect(shown.map(site => [site.attributes('data-site'), site.attributes('data-state')])).toEqual([['prom', 'working'], ['bigl', state]]);
    expect([text('status'), seen('problem')]).toEqual([words.status.connected, false]);
    expect(seen('not-given') && text('not-given')).toBe(state === 'not_given' && words.notGiven);
  });

  it('names the site a trouble is on, and since when that one is in trouble', async () => {
    const since = new Date(2026, 11, 28, 9, 5).toISOString();
    await open([shop({ problem: 'no_answer', problem_at: '2026-12-27T10:00:00Z', problem_site: 'bigl', sites: sites('working', 'no_answer', since) })]);

    expect(text('problem').replace(/\s/g, ' ')).toBe(words.bigl);
  });

  it('says of a trouble all sites have since when none is left without it', async () => {
    const since = new Date(2026, 11, 28, 9, 5).toISOString();
    const both = sites('no_answer', 'no_answer', '2026-12-26T10:00:00Z').map(site => ({ ...site, since: site.since || since }));
    await open([shop({ problem: 'no_answer', problem_at: '2026-12-26T10:00:00Z', sites: both })]);

    expect(text('problem').replace(/\s/g, ' ')).toBe(words.trouble.no_answer);
  });

  it('leads to the conversation a trouble is about', async () => {
    await open([shop({ problem: 'message_passed_over', problem_at: TROUBLE_AT, problem_dialog: 42 })]);

    expect(text('problem-conversation')).toBe(words.conversation);
    const [conversation] = page.wrapper.findAllComponents(RouterLinkStub).filter(link => link.attributes('data-testid') === 'inclamo-marketplaces-problem-conversation');
    expect(conversation.props('to')).toEqual({ name: 'inbox_conversation', params: { conversation_id: 42 } });
  });

  it('offers to connect a disconnected shop again, and keeps the way to its conversations', async () => {
    await open([shop(DISCONNECTED)]);

    expect([text('status'), text('stopped'), text('key'), text('inbox')]).toEqual([words.status.disconnected, words.stopped, words.key.disconnected, words.inbox]);
    expect(seen('disconnect')).toBe(false);
  });

  it.each(Object.keys(WORDS.en.counterpart))('says who is on the other side: %s', async counterpart => {
    await open([shop({ counterpart })]);

    expect(text('counterpart')).toBe(words.counterpart[counterpart]);
  });

  it('warns of the end of a key as soon as the helpdesk counts the days', async () => {
    const days = { '2027-01-12': null, '2027-01-11': 14, '2026-12-29': 1, '2026-12-28': 0, '2026-12-27': -1 };
    await open(Object.entries(days).map(([day, left], id) => shop({ id, credential_expires_on: day, key_ends_in_days: left })));

    const rows = page.wrapper.findAll('[data-testid="inclamo-marketplaces-connection"]');
    const part = (row, id) => row.find(`[data-testid="inclamo-marketplaces-${id}"]`);
    expect(part(rows[0], 'ends').exists()).toBe(false);
    expect(rows.slice(1).map(row => part(row, 'ends').text())).toEqual(Object.values(words.ends));
    expect(part(rows[1], 'valid-until').text().replace(/\s/g, ' ')).toBe(words.until);
  });

  it('disconnects a shop only after a yes', async () => {
    await open();
    await page.press('disconnect');
    expect(text('confirm')).toContain(words.confirm);
    await page.press('confirm-no');
    expect(helpdesk.writes()).toEqual([]);

    await page.press('disconnect');
    helpdesk.delete.mockResolvedValue({});
    helpdesk.get.mockResolvedValue(answer([shop(DISCONNECTED)]));
    await page.press('confirm-yes');

    expect(helpdesk.writes()).toEqual([['delete', 'marketplaces/connections/5']]);
    expect([text('done'), text('status')]).toEqual([words.disconnected, words.status.disconnected]);
    expect(page.find('done').element.closest('[role="status"]')).not.toBeNull();
    // The button that was pressed is gone; the shop's other one is where it was.
    expect(document.activeElement).toBe(page.find('key').element);
  });

  it('says in the confirmation why a shop was not disconnected', async () => {
    await open();
    await page.press('disconnect');
    helpdesk.delete.mockRejectedValue(refusal(502, { error: 'no_answer', message: 'In the language of the account.' }));
    await page.press('confirm-yes');

    expect([page.find('confirm-error').attributes('role'), text('confirm-error')]).toEqual(['alert', words.noAnswer]);
    expect(document.activeElement).toBe(page.find('confirm-yes').element);
    expect(text('status')).toBe(words.status.connected);
  });

  it('manages the shops of a marketplace that is offered no longer, and connects no new one', async () => {
    await open([shop(), shop({ id: 6, ...DISCONNECTED })], { platforms: [prom({ offered: false })] });

    expect([text('not-offered'), seen('connect')]).toEqual([words.notOffered, false]);
    const [working, left] = page.wrapper.findAll('[data-testid="inclamo-marketplaces-connection"]');
    expect(working.findAll('button').map(button => button.text())).toEqual([words.key.connected, words.disconnect]);
    expect(left.findAll('button').map(button => button.text())).toEqual([words.key.disconnected]);
  });

  // As after a return to an earlier version of the helpdesk.
  it('asks for no key of a marketplace it does not know', async () => {
    await open([shop({ ...DISCONNECTED, platform: 'unknown', title: 'unknown', counterpart: null })]);

    expect([seen('key'), text('stopped'), seen('counterpart')]).toEqual([false, words.left, false]);
  });

  it('asks for no key without encryption, and still disconnects', async () => {
    await open([shop()], { encryption_configured: false });

    expect([text('no-encryption'), seen('connect'), seen('key'), seen('disconnect')]).toEqual([words.encryption, false, false, true]);
  });

  it('says when no shop is connected', async () => {
    await open([], { platforms: [prom(), other()] });

    expect([text('none'), text('connect')]).toEqual([words.none, words.connect]);
  });

  it('has no word about an AI', async () => {
    await open([shop({ credential_expires_on: '2026-12-29', key_ends_in_days: 1 }), shop({ id: 6, ...REFUSED }), shop({ id: 7, ...DISCONNECTED })]);

    expect(page.wrapper.text()).not.toMatch(/\bAI\b|ШІ/);
  });
});

// Rozetka has words of its own: its key dies within a day unless it is used, and
// a right comes with the role a key is made for.
const ROZETKA = {
  en: {
    key_refused:
      'Rozetka no longer accepts the key. It switches off a key nobody has used for 24 hours; a key can also be deleted in the cabinet. New messages do not come in. Enter a new key.',
    connected_elsewhere: 'This shop is already connected on this installation, so messages do not come in here.',
    right: ['Messages with buyers', 'The key works, but its role may not read messages with buyers. Make a key with another role, for example "Administrator".'],
    newKey: 'New key',
  },
  uk: {
    key_refused:
      'Rozetka більше не приймає ключ. Вона вимикає ключ, яким не користувалися 24 години; ключ також могли видалити в кабінеті. Нові повідомлення не надходять. Введіть новий ключ.',
    connected_elsewhere: 'Цей магазин уже підключено в цій системі, тому повідомлення сюди не надходять.',
    right: ['Листування з покупцями', 'Ключ працює, але його роль не має доступу до листування з покупцями. Створіть ключ з іншою роллю, наприклад «Адміністратор».'],
    newKey: 'Новий ключ',
  },
};

describe.each(Object.entries(ROZETKA))('a shop on Rozetka (%s)', (language, words) => {
  const rozetka = prom({ key: 'rozetka', title: 'Rozetka', credential_fields: prom().credential_fields.slice(0, 1) });
  const show = overrides => open([shop({ platform: 'rozetka', title: 'Rozetka', ...overrides })], { platforms: [prom(), rozetka] });

  beforeEach(() => setLanguage(language));

  it.each(['key_refused', 'connected_elsewhere'])('says why it stopped: %s', async problem => {
    await show({ ...REFUSED, problem });

    expect(text('problem')).toBe(words[problem]);
  });

  it('asks for a key of another role where the role is not enough, and offers to enter it', async () => {
    const [right, explanation] = words.right;
    await show({ problem: 'right_missing', problem_at: TROUBLE_AT, problem_right: right });

    expect([text('problem'), text('key')]).toEqual([explanation, words.newKey]);
  });

  it('says the rest in the common words', async () => {
    await show({ problem: 'no_answer', problem_at: TROUBLE_AT });

    expect(text('problem')).toBe(WORDS[language].trouble.no_answer.replace('Prom.ua', 'Rozetka'));
  });
});

it('says nothing of sites where a marketplace has one, or the shop is not read', async () => {
  await open([shop({ platform: 'example', title: 'Example Market' }), shop({ id: 6, ...REFUSED }), shop({ id: 7, ...DISCONNECTED })], { platforms: [prom(), other()] });

  expect([seen('sites'), seen('not-given')]).toEqual([false, false]);
});

// Between two versions of the helpdesk the page may be older than its answers, or newer.
it('needs no word of sites from the helpdesk', async () => {
  await open([shop({ sites: undefined, problem_site: undefined, problem: 'no_answer', problem_at: TROUBLE_AT })]);

  expect([seen('sites'), text('problem')]).toEqual([false, expect.stringMatching(/^Prom\.ua has not answered since/)]);
});

it('names a trouble beside the end of the key, and stops when the shop is read again', async () => {
  await open([shop({ problem: 'no_answer', problem_at: TROUBLE_AT, credential_expires_on: '2026-12-29', key_ends_in_days: 1 })]);
  expect([seen('problem'), seen('ends')]).toEqual([true, true]);

  helpdesk.get.mockResolvedValue(answer([shop({ credential_expires_on: '2026-12-29', key_ends_in_days: 1 })]));
  await page.show(false);
  await page.show(true);
  expect([seen('problem'), seen('ends')]).toEqual([false, true]);
});

describe('the list', () => {
  it('says when it could not be loaded, and tries again', async () => {
    helpdesk.get.mockRejectedValue(new Error('offline'));
    page = await showPage();
    expect([page.find('failed').attributes('role'), seen('page')]).toEqual(['alert', false]);

    helpdesk.get.mockResolvedValue(answer());
    await page.press('reload');
    expect([seen('failed'), text('name')]).toEqual([false, 'Example Lamps']);
  });

  it('is read anew when the administrator comes back: an inbox deleted meanwhile took its shop along', async () => {
    await open();
    await page.show(false);
    helpdesk.get.mockResolvedValue(answer([]));
    await page.show(true);

    expect([seen('connection'), seen('none')]).toEqual([false, true]);
  });

  it('keeps the later of two readings', async () => {
    await open();
    const [first, second] = [later(), later()];
    helpdesk.get.mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise);
    await page.show(false);
    await page.show(true);
    await page.show(false);
    await page.show(true);

    second.resolve(answer([shop({ name: 'Later' })]));
    first.resolve(answer([shop({ name: 'Earlier' })]));
    await page.show(true);

    expect(text('name')).toBe('Later');
  });
});

describe('the confirmation', () => {
  it('has a name, takes the focus to the safe answer, and gives it back', async () => {
    await open();
    await page.press('disconnect');

    expect(nameOf({ attributes: name => page.find('confirm').element.closest('dialog').getAttribute(name) })).toBe('Disconnect Example Lamps?');
    expect(document.activeElement).toBe(page.find('confirm-no').element);
    await page.press('confirm-no');
    expect(document.activeElement).toBe(page.find('disconnect').element);
  });

  it('sends one request however often it is pressed', async () => {
    await open();
    await page.press('disconnect');
    const sent = later();
    helpdesk.delete.mockReturnValue(sent.promise);
    await page.press('confirm-yes');
    expect([text('confirm-yes'), page.find('confirm-yes').attributes('aria-disabled')]).toEqual(['Disconnecting…', 'true']);
    await page.press('confirm-yes');

    expect(helpdesk.writes()).toHaveLength(1);
    sent.resolve({});
  });

  it('tells whoever has closed it that the shop was not disconnected', async () => {
    const toasts = [];
    emitter.on('newToastMessage', toast => toasts.push(toast.message));
    await open();
    await page.press('disconnect');
    const sent = later();
    helpdesk.delete.mockReturnValue(sent.promise);
    await page.press('confirm-yes');
    await page.press('confirm-no');
    sent.reject(new Error('offline'));
    await page.show(true);
    emitter.all.delete('newToastMessage');

    expect(toasts).toEqual(['That did not work. Look at the list of shops before you try again.']);
  });

  it('leaves alone what was opened after it, once the shop is disconnected', async () => {
    await open([shop(), shop({ id: 6, name: 'Second Example Shop' })]);
    await page.press('disconnect');
    const sent = later();
    helpdesk.delete.mockReturnValue(sent.promise);
    await page.press('confirm-yes');
    await page.press('confirm-no');
    const second = page.wrapper.findAll('[data-testid="inclamo-marketplaces-disconnect"]')[1].element;
    second.focus();
    second.click();
    await page.show(true);
    sent.resolve({});
    await page.show(true);

    expect(page.find('confirm').find('h3').text()).toBe('Disconnect Second Example Shop?');
    expect(document.activeElement).toBe(page.find('confirm-no').element);
    expect(text('done')).toBe('Example Lamps is disconnected.');
  });

  it('is closed with the page', async () => {
    await open();
    await page.press('disconnect');
    const { element } = page.wrapper.find('dialog[open]');
    await page.show(false);

    expect(element.open).toBe(false);
  });
});
