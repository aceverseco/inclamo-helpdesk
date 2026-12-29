// The dialog that asks for a shop's key, from the page's buttons to the answer
// of the helpdesk.
import { emitter } from 'shared/helpers/mitt';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { setLanguage } from '../i18n';
import { nameOf } from './commentHelpers';
import { allById, later, refusal } from './publicationHelpers';
import { answer, epicentr, KEY, other, prom, shop, showPage, startHelpdesk } from './marketplaceHelpers';

const { dispatch } = vi.hoisted(() => ({ dispatch: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({ useStore: () => ({ dispatch }), useMapGetter: () => ({ value: false }) }));
vi.mock('dashboard/routes/dashboard/settings/SettingsLayout.vue', async () => ({ default: (await import('./helpers')).SettingsLayoutStub }));
vi.mock('dashboard/routes/dashboard/settings/components/BaseSettingsHeader.vue', async () => ({ default: (await import('./helpers')).SettingsHeaderStub }));

let helpdesk;
let page;
let toasts;
const open = async (...given) => {
  helpdesk.get.mockResolvedValue(answer(...given));
  page = await showPage();
};
const text = id => page.find(id).text();
const seen = id => page.find(id).exists();
const field = name => page.find(`field-${name}`);
const label = name => page.wrapper.find(`label[for="${field(name).element.id}"]`).text();
const focused = () => document.activeElement.dataset.testid?.replace('inclamo-marketplaces-', '');
const isOpen = () => seen('dialog');
const refuse = data => refusal(data.error === 'no_answer' ? 502 : 422, { message: 'In the language of the account.', ...data });

// Opens the form for a new shop and fills it in for Prom.
const fillNew = async () => {
  await page.press('connect');
  await page.fill('name', ' Example Lamps ');
  await page.fill('token', ` ${KEY} `);
};

beforeEach(() => {
  dispatch.mockClear();
  helpdesk = startHelpdesk();
  toasts = [];
  emitter.on('newToastMessage', toast => toasts.push(toast.message));
});
afterEach(() => {
  emitter.all.delete('newToastMessage');
  page?.wrapper.unmount();
  page = null;
  setLanguage('en');
  vi.unstubAllGlobals();
});

const WORDS = {
  en: {
    title: 'Connect a shop',
    labels: ['Shop name', 'Key', 'Key is valid until (optional)'],
    place: 'In the Prom cabinet: Settings, API tokens. Open "Chat: read and write".',
    also: 'The same key brings dialogs from Bigl, if the shop sells there.',
    side: 'Buyers write here.',
    submit: 'Connect',
    checking: 'Checking the key…',
    connected: 'Example Lamps is connected.',
    changed: 'The changes to Example Lamps are saved.',
    nothing: 'Enter a new key or a new date.',
    nameNeeded: 'Fill in "Shop name".',
    right: 'Chat: read and write',
    unknown: 'That did not work. Look at the list of shops before you try again.',
    errors: {
      platform_not_offered: 'This marketplace cannot be connected on this helpdesk.',
      key_refused: 'Prom.ua does not accept this key. It is wrong or out of date.',
      right_missing: 'The key works but may not read chats. Open "Chat: read and write" for it in the cabinet.',
      no_answer: 'Prom.ua does not answer. Try again in a few minutes.',
      connected_elsewhere: 'This shop is already connected on this installation.',
      another_shop: 'This key belongs to another shop. The earlier key stays in use. To add that shop, press "Connect a shop".',
      encryption_missing: 'Encryption must be configured on this helpdesk before a shop can be connected. Ask its operator.',
      field_missing: 'Fill in "Key".',
    },
  },
  uk: {
    title: 'Підключити магазин',
    labels: ['Назва магазину', 'Ключ', 'Ключ діє до (необов’язково)'],
    place: 'У кабінеті Prom: Налаштування, Управління API-токенами. Відкрийте «Чат: читання та запис».',
    also: 'Цей самий ключ приносить розмови з Bigl, якщо магазин там продає.',
    side: 'Тут пишуть покупці.',
    submit: 'Підключити',
    checking: 'Перевіряємо ключ…',
    connected: 'Example Lamps підключено.',
    changed: 'Зміни для Example Lamps збережено.',
    nothing: 'Введіть новий ключ або нову дату.',
    nameNeeded: 'Заповніть «Назва магазину».',
    right: 'Чат: читання та запис',
    unknown: 'Не вдалося виконати дію. Перш ніж пробувати ще раз, перегляньте список магазинів.',
    errors: {
      platform_not_offered: 'Цей маркетплейс не можна підключити в цьому хелпдеску.',
      key_refused: 'Prom.ua не приймає цей ключ. Він неправильний або застарів.',
      right_missing: 'Ключ працює, але не має доступу до чатів. Відкрийте йому «Чат: читання та запис» у кабінеті.',
      no_answer: 'Prom.ua не відповідає. Спробуйте за кілька хвилин.',
      connected_elsewhere: 'Цей магазин уже підключено в цій системі.',
      another_shop: 'Цей ключ від іншого магазину. Попередній ключ залишається чинним. Щоб додати той магазин, натисніть «Підключити магазин».',
      encryption_missing: 'Щоб підключити магазин, у цьому хелпдеску має бути налаштоване шифрування. Зверніться до його оператора.',
      field_missing: 'Заповніть «Ключ».',
    },
  },
};

const ON_EPICENTR = {
  en: {
    name: 'Epicentr',
    place: 'In the Epicentr cabinet: Settings, Company settings, API. Switch tokens on in "Additional settings" first. Only the company\'s administrator can make one.',
    side: "An operator of Epicentr's call centre writes here, not the buyer. The buyer does not see your replies: the operator passes on what is needed.",
    refused: 'Epicentr does not accept this key. It is wrong or out of date.',
    right: 'Orders and their comments',
    rightMissing: 'The key works but may not read orders and their comments. Check in the Epicentr cabinet what the company and the key may do.',
  },
  uk: {
    name: 'Епіцентр',
    place: 'У кабінеті Епіцентру: Налаштування, Налаштування компанії, API. Спершу увімкніть токени в «Додаткових налаштуваннях». Створити токен може лише адміністратор компанії.',
    side: 'Тут пише оператор кол-центру Епіцентру, а не покупець. Покупець не бачить ваших відповідей: потрібне йому передає оператор.',
    refused: 'Епіцентр не приймає цей ключ. Він неправильний або застарів.',
    right: 'Замовлення та коментарі до них',
    rightMissing: 'Ключ працює, але не має доступу до замовлень і коментарів до них. Перевірте в кабінеті Епіцентру, що дозволено компанії та ключу.',
  },
};

it.each(Object.entries(ON_EPICENTR))('says before Epicentr is connected, and beside the shop, that its operator writes there (%s)', async (language, words) => {
  setLanguage(language);
  await open([], { platforms: [epicentr(), prom()] });
  await page.press('connect');

  expect(page.find('platform').findAll('option').map(option => option.text())).toEqual([words.name, 'Prom.ua']);
  expect([text('key-place'), text('form-counterpart'), seen('field-credential_expires_on')]).toEqual([words.place, words.side, false]);
  await page.fill('name', 'Example Lamps');
  await page.fill('token', KEY);
  helpdesk.post.mockRejectedValue(refuse({ error: 'key_refused' }));
  await page.press('submit');
  expect(text('error')).toBe(words.refused);

  const connected = shop({ platform: 'epicentr', title: 'Epicentr', counterpart: 'platform_operator' });
  helpdesk.post.mockResolvedValue({ data: connected });
  helpdesk.get.mockResolvedValue(answer([connected], { platforms: [epicentr(), prom()] }));
  await page.press('submit');
  expect([text('platform-title'), text('counterpart')]).toEqual([words.name, words.side]);
});

// It has no chats, and its cabinet no right of a name to look for.
it.each(Object.entries(ON_EPICENTR))('says what a key of Epicentr may not read, and where to look (%s)', async (language, words) => {
  setLanguage(language);
  await open([], { platforms: [epicentr(), prom()] });
  await page.press('connect');
  await page.fill('name', 'Example Lamps');
  await page.fill('token', KEY);
  helpdesk.post.mockRejectedValue(refuse({ error: 'right_missing', right: words.right }));
  await page.press('submit');

  expect(text('error')).toBe(words.rightMissing);
});

// A country is refused only before a sign-in: MarketplaceSignIn.spec.js; a day
// where a key lives so many days at most: Monomarket.spec.js.
it('has a text for every refusal it is tested with, and no other', () => {
  [en, uk].forEach(texts => expect(Object.keys(texts.MARKETPLACES.ERRORS).sort()).toEqual([...Object.keys(WORDS.en.errors), 'country_not_offered', 'day_impossible'].sort()));
});

describe.each(Object.entries(WORDS))('connecting a shop (%s)', (language, words) => {
  beforeEach(async () => {
    setLanguage(language);
    await open([]);
  });

  it('asks for what Prom needs, and says where the key is made, what else it brings and who will write', async () => {
    await page.press('connect');

    expect(nameOf({ attributes: name => page.find('dialog').element.closest('dialog').getAttribute(name) })).toBe(words.title);
    expect(['name', 'token', 'credential_expires_on'].map(label)).toEqual(words.labels);
    expect([text('platform-name'), text('key-place'), text('form-counterpart'), text('submit')]).toEqual(['Prom.ua', words.place, words.side, words.submit]);
    expect(text('key-also')).toBe(words.also);
    // A screen reader says both with the field.
    expect(field('token').attributes('aria-describedby').split(' ')).toEqual(['key-place', 'key-also'].map(id => page.find(id).element.id));
    expect(field('token').attributes()).toMatchObject({ type: 'password', autocomplete: 'off' });
    expect(field('credential_expires_on').attributes('type')).toBe('date');
    expect([seen('platform'), focused()]).toEqual([false, 'field-name']);
  });

  it('shows the connected shop, and lets the sidebar know of its inbox', async () => {
    await fillNew();
    await page.fill('credential_expires_on', '2027-12-01');
    helpdesk.post.mockResolvedValue({ data: shop() });
    helpdesk.get.mockResolvedValue(answer());
    await page.press('submit');

    expect(helpdesk.writes()).toEqual([
      ['post', 'marketplaces/connections', { platform: 'prom', name: 'Example Lamps', credentials: { token: KEY }, credential_expires_on: '2027-12-01' }],
    ]);
    expect([isOpen(), text('done'), text('name'), text('counterpart')]).toEqual([false, words.connected, 'Example Lamps', words.side]);
    expect(dispatch).toHaveBeenCalledWith('inboxes/get');
    expect(focused()).toBe('connect');
  });

  it.each(Object.keys(WORDS.en.errors))('says why it was refused, and keeps what was typed: %s', async error => {
    await fillNew();
    helpdesk.post.mockRejectedValue(refuse({ error, right: words.right, field: 'token' }));
    await page.press('submit');

    expect([page.find('error').attributes('role'), text('error')]).toEqual(['alert', words.errors[error]]);
    expect([page.value('name').trim(), page.value('token').trim()]).toEqual(['Example Lamps', KEY]);
    expect(seen('connection')).toBe(false);
    // Where it can be mended, else where it can be tried again.
    const mended = ['key_refused', 'another_shop', 'field_missing'].includes(error);
    expect(focused()).toBe(mended ? 'field-token' : 'submit');
    expect(field('token').attributes('aria-invalid')).toBe(String(mended));
    if (mended) expect(field('token').attributes('aria-describedby').split(' ')).toContain(page.find('error').element.id);
  });

  it('asks for the name before it sends anything', async () => {
    await page.press('connect');
    await page.fill('name', '   ');
    await page.press('submit');

    expect([text('error'), focused(), helpdesk.writes()]).toEqual([words.nameNeeded, 'field-name', []]);
    await page.fill('name', 'Example Lamps');
    expect(seen('error')).toBe(false);
  });

  it('says so when the helpdesk itself gives no answer, and looks whether the shop is there', async () => {
    await fillNew();
    helpdesk.post.mockRejectedValue(new Error('offline'));
    helpdesk.get.mockResolvedValue(answer());
    await page.press('submit');

    expect([text('error'), seen('connection')]).toEqual([words.unknown, true]);
  });

  it('says that the key is being checked', async () => {
    await fillNew();
    const sent = later();
    helpdesk.post.mockReturnValue(sent.promise);
    await page.press('submit');
    expect([text('submit'), page.find('submit').attributes('aria-disabled'), focused()]).toEqual([words.checking, 'true', 'submit']);
    await page.press('submit');

    expect(helpdesk.writes()).toHaveLength(1);
    sent.resolve({ data: shop() });
  });

  it('tells a key and a date apart when a connected shop changes', async () => {
    await page.show(false);
    helpdesk.get.mockResolvedValue(answer([shop({ credential_expires_on: '2027-01-11' })]));
    await page.show(true);
    helpdesk.put.mockResolvedValue({ data: shop() });
    await page.press('key');
    await page.press('submit');
    expect([text('error'), focused(), helpdesk.writes()]).toEqual([words.nothing, 'field-token', []]);

    await page.fill('credential_expires_on', '2027-12-01');
    await page.press('submit');
    expect(helpdesk.writes()).toEqual([['put', 'marketplaces/connections/5/credentials', { credential_expires_on: '2027-12-01' }]]);
    expect([isOpen(), text('done')]).toEqual([false, words.changed]);
    expect(focused()).toBe('key');
  });
});

describe('what was typed', () => {
  it('is forgotten when the dialog closes', async () => {
    await open([]);
    await fillNew();
    helpdesk.post.mockRejectedValue(refuse({ error: 'key_refused' }));
    await page.press('submit');
    await page.press('cancel');
    await page.press('connect');

    expect([page.value('name'), page.value('token'), page.value('credential_expires_on'), seen('error')]).toEqual(['', '', '', false]);
  });

  it('does not come back after the shop is connected', async () => {
    await open([]);
    await fillNew();
    helpdesk.post.mockResolvedValue({ data: shop() });
    helpdesk.get.mockResolvedValue(answer());
    await page.press('submit');
    await page.press('key');

    expect(page.value('token')).toBe('');
    expect(document.body.innerHTML).not.toContain(KEY);
  });

  it('is not touched by the answer to an earlier opening, which is told apart', async () => {
    await open([]);
    await fillNew();
    const sent = later();
    helpdesk.post.mockReturnValue(sent.promise);
    await page.press('submit');
    await page.press('cancel');
    await page.press('connect');
    await page.fill('name', 'Second Example Shop');
    sent.reject(refuse({ error: 'key_refused' }));
    await page.show(true);

    expect([page.value('name'), seen('error'), text('submit')]).toEqual(['Second Example Shop', false, 'Connect']);
    expect(toasts).toEqual(['Prom.ua does not accept this key. It is wrong or out of date.']);
  });
});

describe("a shop's new key", () => {
  const title = () => page.find('dialog').find('h3').text();

  it("takes the old key's end along unless the administrator set another", async () => {
    await open([shop({ credential_expires_on: '2027-01-11' })]);
    await page.press('key');
    expect([title(), page.value('token'), page.value('credential_expires_on')]).toEqual(['New key or date: Example Lamps', '', '2027-01-11']);
    expect([seen('field-name'), seen('keep-key')]).toEqual([false, true]);

    await page.fill('token', KEY);
    expect(page.value('credential_expires_on')).toBe('');
    await page.fill('token', '');
    expect(page.value('credential_expires_on')).toBe('2027-01-11');

    await page.fill('credential_expires_on', '2027-12-01');
    await page.fill('token', KEY);
    helpdesk.put.mockResolvedValue({ data: shop() });
    await page.press('submit');
    expect(helpdesk.writes()).toEqual([['put', 'marketplaces/connections/5/credentials', { credentials: { token: KEY }, credential_expires_on: '2027-12-01' }]]);
  });

  it('is sent without a date when none is given for it', async () => {
    await open([shop({ credential_expires_on: '2027-01-11' })]);
    await page.press('key');
    await page.fill('token', KEY);
    helpdesk.put.mockResolvedValue({ data: shop() });
    await page.press('submit');

    expect(helpdesk.writes()[0][2]).toEqual({ credentials: { token: KEY }, credential_expires_on: null });
  });

  it('can be left out to clear the date alone', async () => {
    await open([shop({ credential_expires_on: '2027-01-11' })]);
    await page.press('key');
    await page.fill('credential_expires_on', '');
    helpdesk.put.mockResolvedValue({ data: shop() });
    await page.press('submit');

    expect(helpdesk.writes()[0][2]).toEqual({ credential_expires_on: null });
  });

  it.each([
    ['refused', 'New key: Example Lamps'],
    ['disconnected', 'Connect again: Example Lamps'],
  ])('is needed for a shop that is %s', async (status, heading) => {
    await open([shop({ status, problem: 'key_refused' })]);
    await page.press('key');
    expect([title(), focused(), seen('keep-key'), text('submit')]).toEqual([heading, 'field-token', false, 'Connect']);
    await page.press('submit');
    expect([text('error'), helpdesk.writes()]).toEqual(['Fill in "Key".', []]);

    await page.fill('token', KEY);
    helpdesk.put.mockResolvedValue({ data: shop() });
    helpdesk.get.mockResolvedValue(answer());
    await page.press('submit');
    expect([text('status'), text('done'), focused()]).toEqual(['Connected', 'Example Lamps is connected.', 'key']);
  });

  it('is not said to be saved when somebody disconnected the shop meanwhile', async () => {
    await open();
    await page.press('key');
    await page.fill('token', KEY);
    const gone = shop({ status: 'disconnected', disconnected_at: '2026-12-27T10:00:00Z' });
    helpdesk.put.mockResolvedValue({ data: gone });
    helpdesk.get.mockResolvedValue(answer([gone]));
    await page.press('submit');

    expect([isOpen(), text('done'), text('status')]).toEqual([false, 'Example Lamps is disconnected.', 'Disconnected']);
  });

  it('finds the shop gone when its inbox was deleted meanwhile', async () => {
    await open();
    await page.press('key');
    await page.fill('token', KEY);
    helpdesk.put.mockRejectedValue(refusal(404, { error: 'Resource could not be found' }));
    helpdesk.get.mockResolvedValue(answer([]));
    await page.press('submit');

    expect([text('error'), seen('connection')]).toEqual([WORDS.en.unknown, false]);
  });

  it('may belong to another shop: the shop stays as it was', async () => {
    await open();
    await page.press('key');
    await page.fill('token', KEY);
    helpdesk.put.mockRejectedValue(refuse({ error: 'another_shop' }));
    await page.press('submit');

    expect([text('error'), page.value('token'), text('status')]).toEqual([WORDS.en.errors.another_shop, KEY, 'Connected']);
  });
});

describe("another marketplace's form", () => {
  const labels = () => page.find('dialog').findAll('label').map(one => one.text());

  it('is made of its own fields', async () => {
    await open([], { platforms: [other(), prom()] });
    await page.press('connect');

    expect(focused()).toBe('platform');
    expect(allById(page.wrapper, 'inclamo-marketplaces-platform')[0].findAll('option').map(one => one.text())).toEqual(['Example Market', 'Prom.ua']);
    expect(labels()).toEqual(['Marketplace', 'Shop name', 'login', 'Key', 'Key is valid until']);
    expect([field('login').attributes('type'), field('token').attributes('type')]).toEqual(['text', 'password']);
    expect([text('form-counterpart'), seen('key-place'), seen('key-also')]).toEqual(["The marketplace's operator writes here, not the buyer.", false, false]);

    await page.fill('name', 'Example Lamps');
    await page.fill('login', 'example-seller');
    await page.fill('token', KEY);
    await page.press('submit');
    expect([text('error'), focused()]).toEqual(['Fill in "Key is valid until".', 'field-credential_expires_on']);

    await page.fill('credential_expires_on', '2027-12-01');
    helpdesk.post.mockRejectedValue(refuse({ error: 'field_missing', field: 'valid_until' }));
    await page.press('submit');
    expect([text('error'), focused()]).toEqual(['Fill in "Key is valid until".', 'field-credential_expires_on']);
    expect(helpdesk.writes()).toEqual([
      ['post', 'marketplaces/connections', { platform: 'example', name: 'Example Lamps', credentials: { login: 'example-seller', token: KEY }, credential_expires_on: '2027-12-01' }],
    ]);
  });

  it('starts empty when the marketplace is changed, and keeps the name', async () => {
    await open([], { platforms: [other(), prom()] });
    await page.press('connect');
    await page.fill('name', 'Example Lamps');
    await page.fill('token', KEY);
    await page.find('platform').setValue('prom');

    expect(labels()).toEqual(['Marketplace', 'Shop name', 'Key', 'Key is valid until (optional)']);
    expect([page.value('name'), page.value('token')]).toEqual(['Example Lamps', '']);
  });

  it('asks for every part of a new key, and for no date where the marketplace has none', async () => {
    const platform = other({ credential_fields: other().credential_fields.slice(0, 2) });
    await open([shop({ platform: 'example', title: 'Example Market' })], { platforms: [platform] });
    expect(text('key')).toBe('New key');
    await page.press('key');
    expect(labels()).toEqual(['login', 'Key']);
    await page.fill('token', KEY);
    await page.press('submit');
    expect([text('error'), focused()]).toEqual(['Fill in "login".', 'field-login']);

    await page.fill('login', 'example-seller');
    helpdesk.put.mockResolvedValue({ data: shop() });
    await page.press('submit');
    expect(helpdesk.writes()).toEqual([['put', 'marketplaces/connections/5/credentials', { credentials: { login: 'example-seller', token: KEY } }]]);
  });

  it('is not offered for a marketplace that is offered no longer', async () => {
    await open([], { platforms: [other({ offered: false }), prom()] });
    await page.press('connect');

    expect([seen('platform'), text('platform-name')]).toEqual([false, 'Prom.ua']);
  });
});

it('is closed with the page, and forgets the key', async () => {
  await open([]);
  await fillNew();
  const { element } = page.wrapper.find('dialog[open]');
  await page.show(false);
  expect(element.open).toBe(false);
  await page.show(true);
  await page.press('connect');

  expect(page.value('token')).toBe('');
});

// Rozetka has words of its own: its key dies within a day unless it is used, and
// a right comes with the role a key is made for.
const ROZETKA = {
  en: {
    place:
      'In the Rozetka seller cabinet: Settings, API security, Generate API token. Choose a role that answers buyers, for example the one for processing orders. Paste the key the same day: Rozetka switches off a key nobody has used for 24 hours.',
    right: 'Messages with buyers',
    right_missing: 'The key works, but its role may not read messages with buyers. Make a key with another role, for example "Administrator".',
    key_refused: 'Rozetka does not accept this key. It is wrong or out of date.',
  },
  uk: {
    place:
      'У кабінеті продавця Rozetka: «Налаштування», «Безпека API», «Генерувати API-токен». Виберіть роль, яка відповідає покупцям, наприклад «Менеджер з обробки замовлень». Вставте ключ того самого дня: ключ, яким не користувалися 24 години, Rozetka вимикає.',
    right: 'Листування з покупцями',
    right_missing: 'Ключ працює, але його роль не має доступу до листування з покупцями. Створіть ключ з іншою роллю, наприклад «Адміністратор».',
    key_refused: 'Rozetka не приймає цей ключ. Він неправильний або застарів.',
  },
};

describe.each(Object.entries(ROZETKA))('connecting a shop on Rozetka (%s)', (language, words) => {
  const rozetka = prom({ key: 'rozetka', title: 'Rozetka', credential_fields: prom().credential_fields.slice(0, 1) });
  const choose = async key => page.find('platform').setValue(key);

  beforeEach(async () => {
    setLanguage(language);
    helpdesk.get.mockResolvedValue(answer([], { platforms: [prom(), rozetka] }));
    page = await showPage();
    await page.press('connect');
    await choose('rozetka');
  });

  it('says where the key is made and for which role, and asks for no date', () => {
    expect([text('key-place'), text('form-counterpart')]).toEqual([words.place, WORDS[language].side]);
    expect([seen('field-token'), seen('field-credential_expires_on')]).toEqual([true, false]);
  });

  it('sends the key alone', async () => {
    await page.fill('name', 'Example Lamps');
    await page.fill('token', KEY);
    helpdesk.post.mockResolvedValue({ data: shop({ platform: 'rozetka', title: 'Rozetka' }) });
    await page.press('submit');

    expect(helpdesk.writes()).toEqual([['post', 'marketplaces/connections', { platform: 'rozetka', name: 'Example Lamps', credentials: { token: KEY } }]]);
  });

  it.each(['right_missing', 'key_refused'])("says what to do in Rozetka's cabinet: %s", async error => {
    await page.fill('name', 'Example Lamps');
    await page.fill('token', KEY);
    helpdesk.post.mockRejectedValue(refuse({ error, right: words.right }));
    await page.press('submit');

    expect(text('error')).toBe(words[error]);
  });

  it('leaves the words of the other marketplaces as they are', async () => {
    await choose('prom');
    expect(text('key-place')).toBe(WORDS[language].place);
    await page.fill('name', 'Example Lamps');
    await page.fill('token', KEY);
    helpdesk.post.mockRejectedValue(refuse({ error: 'right_missing', right: WORDS[language].right }));
    await page.press('submit');

    expect(text('error')).toBe(WORDS[language].errors.right_missing);
  });
});
