// Which inboxes are WhatsApp numbers of Meta's Cloud API, which of those were
// connected with the shop's own Meta app, and what they lack to work.
import { INBOX_TYPES } from 'dashboard/helper/inbox';

export const WHATSAPP_MANAGER_URL = 'https://business.facebook.com/wa/manage/home/';

// WhatsApp Manager at the number's own account, where the health names it.
export const managerUrl = health => {
  const { business_portfolio_id: business, business_account_id: account } = health || {};
  if (!business || !account) return WHATSAPP_MANAGER_URL;
  return `https://business.facebook.com/latest/whatsapp_manager/phone_numbers/?${new URLSearchParams({ business_id: business, asset_id: account })}`;
};

export const isCloudNumber = inbox => inbox?.channel_type === INBOX_TYPES.WHATSAPP && inbox.provider === 'whatsapp_cloud';
export const isOwnAppNumber = inbox => isCloudNumber(inbox) && inbox.provider_config?.source !== 'embedded_signup';

// Meta signs with the secret of the app that issued the token. Without it no
// incoming message can be accepted. "Saved" is also said of a number whose app
// is the installation's own.
export const lacksAppSecret = inbox => isOwnAppNumber(inbox) && !inbox.provider_config?.app_secret_saved;

// Embedded Signup, Meta's own window for connecting a number, is offered where
// the dashboard was given the id of the installation's Meta app.
export const offersEmbeddedSignup = () => ![undefined, '', 'none'].includes(window.chatwootConfig?.whatsappAppId);

// A number of Embedded Signup is connected again in that window. Where it is
// not offered, the number can only be given an access of its own.
export const takesOwnAccess = inbox => isOwnAppNumber(inbox) || (isCloudNumber(inbox) && !offersEmbeddedSignup());

// The text to show about a number that does not work until its access is
// entered; empty for every other inbox.
export const missingAccess = inbox => {
  if (lacksAppSecret(inbox)) return 'WHATSAPP.NO_APP_SECRET';
  if (!isOwnAppNumber(inbox) && takesOwnAccess(inbox) && inbox.reauthorization_required) return 'WHATSAPP.ACCESS_LOST';
  return '';
};

// What the page of a number gives to the tabs inside it: a way to have the
// number's health read again.
export const READ_HEALTH = Symbol('read the health of the WhatsApp number');
