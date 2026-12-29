import { setLanguage } from '../i18n';
import { counterpartText, dayText, editedOn, endNotice, explain, explainProblem, fieldLabel, marketplacesApi, platformName, subjectText, writtenOn } from '../marketplaces';
import en from '../locale/en.json';
import uk from '../locale/uk.json';
import { other, prom, startHelpdesk } from './marketplaceHelpers';

afterEach(() => {
  setLanguage('en');
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('marketplace calls', () => {
  it("reach the account's connections", () => {
    const helpdesk = startHelpdesk();
    const key = { credentials: { token: 'example-key-1' }, credential_expires_on: null };

    marketplacesApi.connections();
    marketplacesApi.connect({ platform: 'prom', name: 'Example Lamps', ...key });
    marketplacesApi.replaceKey(5, key);
    marketplacesApi.markAuthor(5, 71, true);
    marketplacesApi.disconnect(5);
    marketplacesApi.authorize({ platform: 'olx', country: 'ua' });

    expect(helpdesk.get.mock.calls[0][0]).toMatch(/\/inclamo\/marketplaces\/connections$/);
    expect(helpdesk.writes()).toEqual([
      ['post', 'marketplaces/connections', { platform: 'prom', name: 'Example Lamps', ...key }],
      ['post', 'marketplaces/authorizations', { platform: 'olx', country: 'ua' }],
      ['put', 'marketplaces/connections/5/credentials', key],
      ['put', 'marketplaces/connections/5/authors', { message_id: 71, shop: true }],
      ['delete', 'marketplaces/connections/5'],
    ]);
  });
});

describe('the day a key ends', () => {
  // The browser may be in another day than the marketplace.
  it('is as far away as the helpdesk says, whatever day it is here', () => {
    vi.useFakeTimers({ toFake: ['Date'], now: new Date(2026, 11, 28, 23, 59) });

    expect(endNotice({ credential_expires_on: '2027-01-03', key_ends_in_days: 5 })).toBe('The key ends in 5 days. Enter a new key or a new date.');
    expect([{ credential_expires_on: '2026-12-29', key_ends_in_days: null }, { credential_expires_on: '2026-12-29' }].map(endNotice)).toEqual(['', '']);
  });

  it('is written as the same day wherever the administrator is', () => {
    expect(dayText('2026-12-31')).toBe('Dec 31, 2026');
    setLanguage('uk');
    expect(dayText('2026-12-31').replace(/\s/g, ' ')).toBe('31 груд. 2026 р.');
  });

  it('takes the Ukrainian form of its number', () => {
    setLanguage('uk');

    expect([2, 5, 11].map(days => endNotice({ key_ends_in_days: days }).split('.')[0])).toEqual(['Ключ діє ще 2 дні', 'Ключ діє ще 5 днів', 'Ключ діє ще 11 днів']);
  });
});

describe('the name of a field', () => {
  afterEach(() => {
    delete en.MARKETPLACES.PLATFORMS.example;
  });

  it("is the marketplace's own, else the common one, else the adapter's", () => {
    expect(fieldLabel(other(), 'login')).toBe('login');
    en.MARKETPLACES.PLATFORMS.example = { FIELDS: { login: 'Seller number', token: 'Password' } };

    expect(['login', 'token'].map(name => fieldLabel(other(), name))).toEqual(['Seller number', 'Password']);
    expect(fieldLabel(prom(), 'token')).toBe('Key');
    expect(['valid_until', 'credential_expires_on'].map(name => fieldLabel(other(), name))).toEqual(['Key is valid until', 'Key is valid until']);
  });
});

// Epicentr has a name of its own in Ukrainian. Within a sentence it would need an
// ending, so there it stays as the marketplace writes it.
describe('the name of a marketplace', () => {
  const epicentr = { key: 'epicentr', title: 'Epicentr' };
  const refused = { response: { data: { error: 'key_refused' } } };
  const shop = { platform: 'epicentr', title: 'Epicentr', status: 'connected', problem: 'other' };
  const subject = { type: 'order', id: '1047', title: null };

  it('is written as the language of the page has it, alone and at the beginning of a sentence', () => {
    expect([platformName(epicentr), platformName(prom()), platformName(undefined)]).toEqual(['Epicentr', 'Prom.ua', undefined]);
    setLanguage('uk');

    expect([platformName(epicentr), platformName(prom())]).toEqual(['Епіцентр', 'Prom.ua']);
    expect(explain(refused, epicentr)).toBe('Епіцентр не приймає цей ключ. Він неправильний або застарів.');
    expect(explainProblem({ ...shop, status: 'refused', problem: 'key_refused' }, epicentr)).toMatch(/^Епіцентр більше не приймає ключ\./);
    expect(subjectText({ platform: 'epicentr', title: 'Epicentr', subject })).toBe('Епіцентр: замовлення 1047');
    expect(subjectText({ platform: 'epicentr', title: 'Epicentr', subject: null })).toBe('Епіцентр');
    expect(explainProblem(shop, epicentr)).toBe('Деякі повідомлення могли не надійти. Перевірте їх на Epicentr.');
  });

  it("goes with its own words for who writes there, else the common ones", () => {
    expect(counterpartText({ key: 'epicentr', counterpart: 'platform_operator' })).toMatch(/^An operator of Epicentr's call centre writes here, not the buyer\./);
    expect(counterpartText({ platform: 'prom', counterpart: 'buyer' })).toBe('Buyers write here.');
    expect(counterpartText({ platform: 'unknown', counterpart: 'platform_support' })).toBe("The marketplace's support writes here, not the buyer.");
  });
});

describe('a reply written in the cabinet of a marketplace', () => {
  it('says where it was written, in both languages', () => {
    const attributes = { externalEcho: true, inclamoWrittenOn: 'Prom.ua' };

    expect(writtenOn(attributes)).toBe('Written on Prom.ua');
    setLanguage('uk');
    expect(writtenOn(attributes)).toBe('Написано на Prom.ua');
  });

  it('is the only one that does', () => {
    [{ externalEcho: true }, { inclamoWrittenOn: 'Prom.ua' }, {}, null, undefined].forEach(attributes => expect(writtenOn(attributes)).toBe(''));
  });
});

describe('a message that was corrected on a marketplace', () => {
  const at = new Date(2026, 11, 28, 9, 5).toISOString();

  it('says where and when, in both languages', () => {
    const attributes = { inclamoEditedOn: 'Bigl', inclamoEditedAt: at };

    expect(editedOn(attributes).replace(/\s/g, ' ')).toBe('Edited on Bigl, Dec 28, 2026, 09:05 AM');
    setLanguage('uk');
    expect(editedOn(attributes).replace(/\s/g, ' ')).toBe('Змінено на Bigl, 28 груд. 2026 р., 09:05');
  });

  it('is the only one that does', () => {
    [{ inclamoEditedOn: 'Bigl' }, { inclamoEditedAt: at }, {}, null, undefined].forEach(attributes => expect(editedOn(attributes)).toBe(''));
  });
});

// Who answers in an inbox is chosen on another page.
it('says nothing of an AI in either language', () => {
  expect(JSON.stringify(en.MARKETPLACES)).not.toMatch(/\bAI\b|agent/i);
  expect(JSON.stringify(uk.MARKETPLACES)).not.toMatch(/ШІ|[Аа]гент/);
});
