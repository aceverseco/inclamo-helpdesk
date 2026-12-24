// The words for what the helpdesk refused on a WhatsApp screen, when it named
// the reason with a code. Empty when it did not.
import { has, t } from '../i18n';

const codeOf = error => error?.response?.data?.error;

export const isAboutAppSecret = error => ['app_secret_required', 'app_secret_mismatch'].includes(codeOf(error));
export const refusalText = error => (has(`WHATSAPP.ERRORS.${codeOf(error)}`) ? t(`WHATSAPP.ERRORS.${codeOf(error)}`) : '');
