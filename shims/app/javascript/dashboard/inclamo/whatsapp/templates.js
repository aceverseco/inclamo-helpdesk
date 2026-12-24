// The message templates of the account's WhatsApp numbers, kept by Meta. The
// helpdesk asks Meta while the page waits, so an answer is Meta's own.
/* global axios */
import ApiClient from 'dashboard/api/ApiClient';
import { has, t } from '../i18n';

class WhatsappTemplatesAPI extends ApiClient {
  // create({ inbox_id, name, language, category, body, samples }) is ApiClient's.
  constructor() {
    super('inclamo/whatsapp_templates', { accountScoped: true });
  }

  remove({ inboxId, id, name }) {
    return axios.delete(this.url, { params: { inbox_id: inboxId, id, name } });
  }

  // Reads the number's list at Meta again.
  refresh(inboxId) {
    return axios.post(`${this.url}/refresh`, { inbox_id: inboxId });
  }
}

export const templatesApi = new WhatsappTemplatesAPI();

export const CATEGORIES = ['UTILITY', 'MARKETING'];

// The languages Meta takes a template in, by its own codes.
export const LANGUAGES = [
  'af', 'sq', 'ar', 'az', 'bn', 'bg', 'ca', 'zh_CN', 'zh_HK', 'zh_TW', 'hr', 'cs', 'da', 'nl', 'en', 'en_GB', 'en_US', 'et', 'fil', 'fi', 'fr', 'ka',
  'de', 'el', 'gu', 'ha', 'he', 'hi', 'hu', 'id', 'ga', 'it', 'ja', 'kn', 'kk', 'rw_RW', 'ko', 'ky_KG', 'lo', 'lv', 'lt', 'mk', 'ms', 'ml', 'mr', 'nb',
  'fa', 'pl', 'pt_BR', 'pt_PT', 'pa', 'ro', 'ru', 'sr', 'sk', 'sl', 'es', 'es_AR', 'es_ES', 'es_MX', 'sw', 'sv', 'ta', 'te', 'th', 'tr', 'uk', 'ur', 'uz',
  'vi', 'zu',
];

const VARIABLE = /\{\{(\d+)\}\}/g;
// The numbers of a text's {{1}}, {{2}}, each once, as they first appear.
export const variablesOf = body => [...new Set([...body.matchAll(VARIABLE)].map(match => Number(match[1])))];

// The satisfaction survey of an inbox makes and names its own template.
const isSurveyName = name => name.startsWith('customer_satisfaction_survey');
// Whether one of the inboxes sends its survey with this template now: earlier
// ones may be left at Meta.
export const isSurveyOf = (inboxes, name) => inboxes.some(inbox => inbox.csat_config?.template?.name === name);

// How a variable is written, for the texts that show it.
export const EXAMPLES = { first: '{{1}}', second: '{{2}}' };

// What is wrong with a template before it is sent, by field. Meta refuses the
// same things, but only after a wait and in its own words.
export const problemsOf = ({ name, body, samples }) => {
  const text = body.trim();
  const numbers = variablesOf(text);
  const problems = {};
  if (!/^[a-z0-9_]{1,512}$/.test(name)) problems.name = t('WHATSAPP.TEMPLATES.ERRORS.invalid_name');
  else if (isSurveyName(name)) problems.name = t('WHATSAPP.TEMPLATES.ERRORS.NAME_RESERVED');
  if (!text) problems.body = t('WHATSAPP.TEMPLATES.ERRORS.BODY_EMPTY');
  // Out of order, a gap in the numbers, or braces around something that is not a number.
  else if (numbers.some((number, index) => number !== index + 1) || /\{\{|\}\}/.test(text.replace(VARIABLE, ''))) problems.body = t('WHATSAPP.TEMPLATES.ERRORS.BODY_NUMBERS', EXAMPLES);
  else if (/^\{\{\d+\}\}|\{\{\d+\}\}$/.test(text)) problems.body = t('WHATSAPP.TEMPLATES.ERRORS.BODY_EDGES');
  if (numbers.some((_, index) => !samples[index]?.trim())) problems.samples = t('WHATSAPP.TEMPLATES.ERRORS.invalid_samples');
  return problems;
};

const FIELDS = {
  invalid_name: 'name',
  duplicate_name: 'name',
  invalid_language: 'language',
  invalid_category: 'category',
  invalid_body: 'body',
  invalid_samples: 'samples',
};
export const fieldOf = error => FIELDS[error.response?.data?.error] || 'form';

// Meta's own sentence where Meta refused, ours for everything else.
export const explain = error => {
  if (!error.response) return t('WHATSAPP.ERRORS.no_answer');
  const { error: code, message } = error.response.data || {};
  if (code === 'refused_by_meta' && message) return message;
  return t(has(`WHATSAPP.TEMPLATES.ERRORS.${code}`) ? `WHATSAPP.TEMPLATES.ERRORS.${code}` : 'WHATSAPP.ERRORS.other');
};
// Nothing can have changed when only the list was asked for.
export const explainRefresh = error => (error.response?.data?.error === 'unavailable' ? t('WHATSAPP.TEMPLATES.NOT_REFRESHED') : explain(error));

// Why Meta rejected a template: ours for the codes it documents, else its own word.
export const rejectionOf = ({ status, rejected_reason: reason }) => {
  if (status?.toUpperCase() !== 'REJECTED') return '';
  if (!reason || reason === 'NONE') return t('WHATSAPP.TEMPLATES.REJECTED_PLAIN');
  const words = has(`WHATSAPP.TEMPLATES.REASONS.${reason}`) ? t(`WHATSAPP.TEMPLATES.REASONS.${reason}`) : reason;
  return t('WHATSAPP.TEMPLATES.REJECTED', { reason: words });
};
