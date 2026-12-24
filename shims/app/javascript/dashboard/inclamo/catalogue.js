// Why the store's catalogue cannot be read, in the same words on every screen
// that picks a product. Takes the helpdesk's refusal as it answered it.
import { t } from './i18n';

export const explainCatalogue = refusal => {
  if (refusal?.error === 'missing_scope') return t('PRODUCTS.MISSING_SCOPE', { scopes: (refusal.missing_scopes || []).join(', ') });
  if (refusal?.error === 'not_connected') return t('PRODUCTS.NOT_CONNECTED');
  if (refusal?.error === 'connection_broken') return t('PRODUCTS.CONNECTION_BROKEN');
  // Not the store's doing: the person has lost the publication's account meanwhile.
  if (refusal?.error === 'source_not_found') return t('PUBLICATIONS.ERRORS.publication_not_found');
  return t('PRODUCTS.UNAVAILABLE');
};
