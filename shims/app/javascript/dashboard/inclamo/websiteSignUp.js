// The helpdesk's own sign-up page (docs/behavior/website-sign-up), which the
// server draws (Inclamo::WebsiteSignUpController). The login page links to it
// while the operator has it open; otherwise its address does not exist.
import { t } from './i18n';

export const WEBSITE_SIGN_UP_PATH = '/inclamo/sign-up';

export const offersWebsiteSignUp = () => window.globalConfig?.INCLAMO_WEBSITE_SIGN_UP === true;

// What the login page says to a person whom the link of a letter sent there, by
// the `error` in the page's address (Inclamo::WebsiteSignUp::LOGIN_PAGE), which
// is the one word Chatwoot's page takes. Undefined for any other code.
export const websiteSignUpMessage = code => (code === 'account-ready' ? t('WEBSITE_SIGN_UP.ACCOUNT_READY') : undefined);
