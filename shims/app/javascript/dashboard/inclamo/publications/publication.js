// What the gallery and the editor say of a publication and of its choice.
import { t } from '../i18n';

export const publicationKey = ({ source, id }) => `${source}/${id}`;

// A choice is one product or one link, or nothing yet.
export const choiceOf = binding => {
  if (binding.product) return 'product';
  return binding.url ? 'link' : 'unbound';
};

const NAME_LENGTH = 80;
// The beginning of a text, in one line; '' when there is none.
export const beginningOf = text => {
  const letters = [...(text || '').replace(/\s+/g, ' ').trim()];
  return letters.length > NAME_LENGTH ? `${letters.slice(0, NAME_LENGTH).join('').trimEnd()}…` : letters.join('');
};
// A publication has no title: it is called by the beginning of its caption.
export const nameOf = ({ caption }) => beginningOf(caption) || t('PUBLICATIONS.NO_CAPTION');

// The store's title may be unknown: the store did not answer, or no longer has the product.
export const productName = product => product.title || t('PUBLICATIONS.PRODUCT.UNNAMED');

// A link as a person reads it: no scheme, letters instead of percent codes.
export const readableLink = url => {
  const address = url.replace(/^https?:\/\//i, '').replace(/\/$/, '');
  try {
    return decodeURI(address);
  } catch (error) {
    return address;
  }
};

const parsed = text => {
  try {
    return new URL(text);
  } catch (error) {
    return null;
  }
};

const MAX_LINK_LENGTH = 2048;
// Why a link cannot be saved (a key of PUBLICATIONS.ERRORS), or ''. The
// helpdesk judges it again; this only spares the person a round trip.
export const linkProblem = text => {
  const link = /^https?:\/\/[^\s/]\S*$/i.test(text) && parsed(text);
  if (!link) return 'invalid_url';
  if (link.username || link.password) return 'link_with_password';
  return link.href.length > MAX_LINK_LENGTH ? 'link_too_long' : '';
};
