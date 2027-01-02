// Marketplaces (docs/marketplaces.md): the account's connected shops, and what
// the page and its dialogs need to know of them. The helpdesk never answers with
// a shop's key or access, so nothing here has one to show.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { has, t } from './i18n';
import { date, dateTime } from './format';

class MarketplacesAPI extends ApiClient {
  constructor() {
    super('inclamo/marketplaces/connections', { accountScoped: true });
  }

  connections() {
    return axios.get(this.url);
  }

  // shop: { platform, name, credentials, credential_expires_on }
  connect(shop) {
    return axios.post(this.url, shop);
  }

  // key: { credentials, credential_expires_on }. Without credentials a
  // connected shop only gets the new date.
  replaceKey(id, key) {
    return axios.put(`${this.url}/${id}/credentials`, key);
  }

  disconnect(id) {
    return axios.delete(`${this.url}/${id}`);
  }

  // Whether the author of a message is one of the shop's own people, on a
  // platform that does not say it.
  markAuthor(id, messageId, shop) {
    return axios.put(`${this.url}/${id}/authors`, { message_id: messageId, shop });
  }

  // For a platform with a sign-in of its own. signIn: { platform, country,
  // connection_id }, the last one to sign in again for a shop of the list.
  // Answers { authorize_url }, the platform's page to sign in at.
  authorize(signIn) {
    return axios.post(`${this.baseUrl()}/inclamo/marketplaces/authorizations`, signIn);
  }
}

export const marketplacesApi = new MarketplacesAPI();

// The end of a key is announced from this many days before it.
export const KEY_NOTICE_DAYS = 14;

// Whole days from today to a day without a time ("2026-12-31"), both as the
// administrator's calendar has them. Below zero: the day has passed.
export const daysUntil = day => {
  const [year, month, dayOfMonth] = day.split('-').map(Number);
  const now = new Date();
  return Math.round((Date.UTC(year, month - 1, dayOfMonth) - Date.UTC(now.getFullYear(), now.getMonth(), now.getDate())) / 86_400_000);
};

// Such a day in words. On its own it would be read as midnight in Greenwich,
// which west of it is still the day before.
export const dayText = day => date(`${day}T00:00`);

// What to say of a key that ends soon or has ended; '' while there is time.
export const endNotice = day => {
  if (!day) return '';
  const days = daysUntil(day);
  if (days > KEY_NOTICE_DAYS) return '';
  if (days < 0) return t('MARKETPLACES.ENDS.PASSED');
  if (days === 0) return t('MARKETPLACES.ENDS.TODAY');
  return days === 1 ? t('MARKETPLACES.ENDS.TOMORROW') : t('MARKETPLACES.ENDS.SOON', { days });
};

// A platform ({ key, title }) as the language of the page writes its name, for
// where it stands alone.
export const platformName = platform => {
  const own = `MARKETPLACES.PLATFORMS.${platform?.key}.NAME`;
  return has(own) ? t(own) : platform?.title;
};
// A text with {platform} in it: that name where the text begins with it. Further
// on the name would need an ending, and stays as the platform writes it.
const say = (key, platform, params = {}) => {
  const first = t(key, { platform: '{platform}' }).startsWith('{platform}');
  return t(key, { ...params, platform: first ? platformName(platform) : platform?.title });
};

// Who writes to the shop there: in words of the platform's own, else by the side.
export const counterpartText = (platform, side) => {
  const own = `MARKETPLACES.PLATFORMS.${platform}.COUNTERPART`;
  return t(has(own) ? own : `MARKETPLACES.COUNTERPART.${side}`);
};

// The fields of a platform's form. The day the key ends is kept apart from the
// key itself, and there is at most one such field.
export const keyFields = platform => (platform?.credential_fields || []).filter(field => field.kind !== 'date');
export const dayField = platform => (platform?.credential_fields || []).find(field => field.kind === 'date');

// What the button that asks for a shop's key, or for a new sign-in, is called.
export const keyAction = (connection, platform) => {
  if (platform?.oauth) return t('MARKETPLACES.SIGN_IN.AGAIN');
  if (connection.status === 'disconnected') return t('MARKETPLACES.CONNECT_AGAIN');
  return t(connection.status === 'connected' && dayField(platform) ? 'MARKETPLACES.NEW_KEY_OR_DATE' : 'MARKETPLACES.NEW_KEY');
};

// What a field is called: the platform's own word for it, else the common one,
// else the name the platform's adapter gave it.
export const fieldLabel = (platform, name) => {
  if (name === dayField(platform)?.name || name === 'credential_expires_on') return t('MARKETPLACES.FIELDS.credential_expires_on');
  return [`MARKETPLACES.PLATFORMS.${platform?.key}.FIELDS.${name}`, `MARKETPLACES.FIELDS.${name}`].filter(has).map(key => t(key))[0] || name;
};

// Why the helpdesk refused, in the language of the page: in the platform's own
// words where it has them, as where a right comes with a role and not alone. A
// refusal the page does not know is told in the helpdesk's own words.
export const explain = (failure, platform) => {
  const { error, message, right, field } = failure.response?.data || {};
  const key = [`MARKETPLACES.PLATFORMS.${platform?.key}.ERRORS.${error}`, `MARKETPLACES.ERRORS.${error}`].find(has);
  if (key) return say(key, platform, { right, field: field && fieldLabel(platform, field) });
  return message || t('MARKETPLACES.FAILED');
};

// Why a shop stopped, or what is wrong with one whose reading goes on. The
// reason is a code of the helpdesk's, as a refusal is, told in the platform's
// own words where it has them; the same code can ask for something else of the
// administrator while the shop is connected. An account that signed in stops for
// one reason: its access has ended; and it has no key whose rights could be opened.
// A trouble of one site of the marketplace is told by the site's name.
export const explainProblem = (connection, platform) => {
  if (platform?.oauth && connection.status === 'refused') return t('MARKETPLACES.SIGN_IN.ENDED', { platform: platform.title });
  if (platform?.oauth && connection.problem === 'right_missing') return t('MARKETPLACES.SIGN_IN.NOT_ALLOWED', { platform: platform.title });
  const group = connection.status === 'connected' ? 'TROUBLE' : 'PROBLEMS';
  const { problem, problem_right: right } = connection;
  const common = [right && `${problem}_named`, problem, 'other'].filter(Boolean).map(name => `MARKETPLACES.${group}.${name}`);
  const key = [`MARKETPLACES.PLATFORMS.${connection.platform}.${group}.${problem}`, ...common].find(has);
  const sites = connection.sites || [];
  const site = sites.find(one => one.key === connection.problem_site);
  // Where all sites have the trouble, it is the shop's since the last one got it.
  const since = sites.filter(one => one.since && one.state === problem).map(one => one.since);
  const time = connection.problem_until || site?.since || since.sort().pop() || connection.problem_at;
  // A site has its own name, and not that of the marketplace it belongs to.
  const named = site ? { title: site.title } : { key: connection.platform, title: connection.title };
  return say(key, named, { right, time: dateTime(time) });
};

// What to say of a site the marketplace has never given anything of; '' where
// there is none.
export const notGiven = connection => {
  const key = `MARKETPLACES.PLATFORMS.${connection.platform}.NOT_GIVEN`;
  return connection.sites?.some(({ state }) => state === 'not_given') && has(key) ? t(key) : '';
};

// How one site is read, in a word. A state this version does not know is some
// trouble, as an unknown problem is.
export const siteState = ({ state }) => {
  const key = `MARKETPLACES.SITE_STATES.${state}`;
  return t(has(key) ? key : 'MARKETPLACES.SITE_STATES.other');
};

// The address a sign-in comes back to holds its result and nothing else. What
// the words about it need besides stays in this tab: the platform's name, and
// for which shop of the list it was, by its number.
const SIGN_IN_KEY = 'inclamo.marketplaces.sign_in';
export const rememberSignIn = signIn => {
  try {
    sessionStorage.setItem(SIGN_IN_KEY, JSON.stringify(signIn));
  } catch (error) {
    // A browser that stores nothing: the result is then told without the shop's name.
  }
};
export const takeSignIn = () => {
  try {
    const signIn = JSON.parse(sessionStorage.getItem(SIGN_IN_KEY));
    sessionStorage.removeItem(SIGN_IN_KEY);
    return signIn || {};
  } catch (error) {
    return {};
  }
};

// What a sign-in came to: { ok, text }; null for a word the helpdesk does not
// send. `shop` is the name of the one that was to be signed in again.
export const signInResult = (code, { platform, shop }) => {
  const key = `MARKETPLACES.SIGN_IN.RESULTS.${code}`;
  if (!has(key)) return null;
  const unnamed = code === 'another_account' && !shop;
  return {
    ok: ['connected', 'reconnected'].includes(code),
    text: t(unnamed ? 'MARKETPLACES.SIGN_IN.ANOTHER_ACCOUNT' : key, { platform: platform || t('MARKETPLACES.FIELDS.platform'), name: shop }),
  };
};

// What a dialog on a marketplace is about, in one line. Something this version
// has no word for is called what the platform calls it.
export const subjectText = ({ subject, ...marketplace }) => {
  const platform = { key: marketplace.platform, title: marketplace.title };
  const { type, id, title } = subject || {};
  if (!title && !id) return platformName(platform);
  const key = [title && 'TITLE', id && 'ID'].filter(Boolean).map(part => `MARKETPLACES.SUBJECT.${type}.${part}`).find(has);
  return key ? say(key, platform, { id, title }) : say('MARKETPLACES.SUBJECT.other', platform, { name: title || id });
};

// Where the platform shows it, or null. The address came from outside, so only
// an https one is followed; and one without a name would say nothing of where
// it leads.
export const subjectLink = subject => {
  if (!subject?.title && !subject?.id) return null;
  try {
    const { protocol, href } = new URL(subject.url);
    return protocol === 'https:' ? href : null;
  } catch {
    return null;
  }
};

// Whoever answered in the platform's own cabinet has no name in the helpdesk:
// such a message says where it was written instead. `attributes` are the
// message's content attributes as Chatwoot's bubble has them.
export const writtenOn = attributes =>
  attributes?.externalEcho && attributes.inclamoWrittenOn ? t('MARKETPLACES.WRITTEN_ON', { platform: attributes.inclamoWrittenOn }) : '';

// Many people of a marketplace's staff write to a shop as one contact, and a
// colleague answers there under a name of his own: each message has the name the
// marketplace gave it.
export const authorOf = attributes => attributes?.inclamoAuthor?.name || '';

// A message that was corrected on the marketplace after it came in says so, for
// an answer given before may not fit it any more.
export const editedOn = attributes =>
  attributes?.inclamoEditedOn && attributes.inclamoEditedAt
    ? t('MARKETPLACES.EDITED_ON', { platform: attributes.inclamoEditedOn, time: dateTime(attributes.inclamoEditedAt) })
    : '';
