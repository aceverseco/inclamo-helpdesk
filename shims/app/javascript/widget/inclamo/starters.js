// An unsent selection lives only until the native pre-chat form consumes it:
// the message by the form, the persona by the view that submits the form.
let selectedMessage = '';
let selectedPersona = null;
export const selectStarter = (message, persona = null) => {
  selectedMessage = message;
  selectedPersona = persona;
};
export const takeStarter = () => {
  const value = selectedMessage;
  selectedMessage = '';
  return value;
};
export const takeStarterPersona = () => {
  const value = selectedPersona;
  selectedPersona = null;
  return value;
};

// The conversation attribute a starter's persona travels in: the AI service
// opens the conversation in that persona (docs/ai-connector.md §2.3).
export const PERSONA_ATTRIBUTE = 'inclamo_persona';
const SLUG = /^[a-z][a-z0-9_]{0,63}$/;
export const personaOf = entry =>
  typeof entry?.persona === 'string' && SLUG.test(entry.persona)
    ? entry.persona
    : null;
