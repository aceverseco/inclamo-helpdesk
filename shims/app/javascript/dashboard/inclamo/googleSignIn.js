// Signing in with Google on the login page (docs/behavior/google-sign-in). The
// page only links to the helpdesk's own address, which goes on to Google
// (Inclamo::GoogleSignInController): it loads nothing from Google itself.
import { t } from './i18n';

export const GOOGLE_SIGN_IN_PATH = '/inclamo/sign-in/google';

// Whether this installation offers it: the page of an installation whose
// operator did not set it up is as it was.
export const offersGoogleSignIn = () => window.globalConfig?.INCLAMO_GOOGLE_SIGN_IN === true;

// What the page says to a person the helpdesk sent back to it, by the `error`
// in the page's address (Inclamo::GoogleSignIn::LOGIN_ERRORS). Undefined for a
// code that is not one of these.
const messages = new Map([
  ['google-no-account', () => t('GOOGLE_SIGN_IN.NO_ACCOUNT')],
  ['google-other-mailbox', () => t('GOOGLE_SIGN_IN.OTHER_MAILBOX')],
  ['google-failed', () => t('GOOGLE_SIGN_IN.TRY_AGAIN')],
]);
export const googleSignInMessage = code => messages.get(code)?.();

// Chatwoot's token for a second factor that is still asked for, from the part
// of the address behind the `#`, which no server is sent.
export const secondFactorToken = hash => new URLSearchParams((hash || '').replace(/^#/, '')).get('mfa_token');
