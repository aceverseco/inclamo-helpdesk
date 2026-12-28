// Marketplaces (docs/marketplaces.md): the account's connected shops, and what
// the page and its dialog both need to know of them. The helpdesk never answers
// with a shop's key, so nothing here has one to show.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { has, t } from './i18n';
import { date } from './format';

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

// The fields of a platform's form. The day the key ends is kept apart from the
// key itself, and there is at most one such field.
export const keyFields = platform => (platform?.credential_fields || []).filter(field => field.kind !== 'date');
export const dayField = platform => (platform?.credential_fields || []).find(field => field.kind === 'date');

// What the button that asks for a shop's key is called.
export const keyAction = (connection, platform) => {
  if (connection.status === 'disconnected') return t('MARKETPLACES.CONNECT_AGAIN');
  return t(connection.status === 'connected' && dayField(platform) ? 'MARKETPLACES.NEW_KEY_OR_DATE' : 'MARKETPLACES.NEW_KEY');
};

// What a field is called: the platform's own word for it, else the common one,
// else the name the platform's adapter gave it.
export const fieldLabel = (platform, name) => {
  if (name === dayField(platform)?.name || name === 'credential_expires_on') return t('MARKETPLACES.FIELDS.credential_expires_on');
  return [`MARKETPLACES.PLATFORMS.${platform?.key}.FIELDS.${name}`, `MARKETPLACES.FIELDS.${name}`].filter(has).map(key => t(key))[0] || name;
};

// Why the helpdesk refused, in the language of the page. A refusal the page
// does not know is told in the helpdesk's own words.
export const explain = (failure, platform) => {
  const { error, message, right, field } = failure.response?.data || {};
  const key = `MARKETPLACES.ERRORS.${error}`;
  if (has(key)) return t(key, { platform: platform?.title, right, field: field && fieldLabel(platform, field) });
  return message || t('MARKETPLACES.FAILED');
};

// Why a shop stopped. The reason is a code of the helpdesk's, as a refusal is.
export const explainProblem = connection => {
  const key = `MARKETPLACES.PROBLEMS.${connection.problem}`;
  return t(has(key) ? key : 'MARKETPLACES.PROBLEMS.other', { platform: connection.title });
};
