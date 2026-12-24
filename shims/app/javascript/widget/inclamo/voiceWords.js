// The words of the widget's voice button and panel. Chatwoot's widget
// dictionary has no voice texts and the overlay has no widget locale file, so
// the few words live here, in English and Ukrainian, chosen by the widget's
// language; any other language reads English.
const WORDS = {
  en: {
    TALK: 'Talk to us',
    TALK_HINT: 'Voice call with our AI agent',
    PANEL: 'Voice call',
    CONNECTING: 'Connecting…',
    LISTENING: 'Listening…',
    SPEAKING: 'Speaking…',
    END: 'End call',
    AGAIN: 'Call again',
    TAP_TO_END: 'Tap the orb to end the call.',
    ENDED: 'The call has ended.',
    CLOSE: 'Close',
    MICROPHONE_BLOCKED:
      'The microphone is blocked. Allow it in your browser to talk, or write to us in the chat.',
    UNAVAILABLE:
      'Voice is not available now. You can still write to us in the chat.',
    TOO_MANY: 'Too many calls right now. Try again in {seconds} s.',
  },
  uk: {
    TALK: 'Поговорити голосом',
    TALK_HINT: 'Голосовий дзвінок з AI-агентом',
    PANEL: 'Голосовий дзвінок',
    CONNECTING: 'Підключення…',
    LISTENING: 'Слухає…',
    SPEAKING: 'Говорить…',
    END: 'Завершити дзвінок',
    AGAIN: 'Подзвонити ще раз',
    TAP_TO_END: 'Натисніть на коло, щоб завершити дзвінок.',
    ENDED: 'Дзвінок завершено.',
    CLOSE: 'Закрити',
    MICROPHONE_BLOCKED:
      'Мікрофон заблоковано. Дозвольте його в браузері, щоб поговорити, або напишіть нам у чат.',
    UNAVAILABLE:
      'Голосовий зв’язок зараз недоступний. Ви можете написати нам у чат.',
    TOO_MANY: 'Забагато дзвінків зараз. Спробуйте ще раз через {seconds} с.',
  },
};

export const voiceWords = locale =>
  WORDS[
    String(locale || '')
      .toLowerCase()
      .split(/[-_]/)[0]
  ] || WORDS.en;

export const fill = (text, params = {}) =>
  text.replace(/\{(\w+)\}/g, (_, name) => String(params[name] ?? ''));
