// The overlay's own words in the website widget: the voice button and panel.
// Chatwoot's widget dictionary has none of them and its index is a fixed list
// of files, so ours (locale/, in English and Ukrainian) are added to the
// widget's vue-i18n messages on first use and read with its `t`. A widget in
// another language shows them in English, the widget's fallback, as it does
// for any text its language lacks.
import { useI18n } from 'vue-i18n';
import en from './locale/en.json';
import uk from './locale/uk.json';

const dictionaries = { en, uk };
const added = new WeakSet();

// Who answers the visitor is an AI agent for a store, and an automated assistant
// for an account without one, as its replies are signed.
export const answeredByAssistant = () =>
  window.chatwootWebChannel?.withoutStore === true;

export function useWidgetWords() {
  const i18n = useI18n();
  if (!added.has(i18n)) {
    Object.entries(dictionaries).forEach(([code, words]) =>
      i18n.mergeLocaleMessage(code, words)
    );
    added.add(i18n);
  }
  return i18n;
}
