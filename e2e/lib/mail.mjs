// The mail server of the test stack (dev/docker-compose.e2e.yaml), which keeps
// every letter the helpdesk sends and hands none on: Mailpit, read by its own
// API.
const mailUrl = () => process.env.E2E_MAIL_URL || 'http://mail:8025';

async function ask(path) {
  const response = await fetch(`${mailUrl()}/api/v1/${path}`);
  if (!response.ok) throw new Error(`the mail server of the stack answered ${response.status} to ${path}`);
  return response.json();
}

// The letters that reached the address, spelled just so, oldest first:
// [{ from, replyTo, subject, text }], `replyTo` being the addresses an answer
// goes to.
export async function lettersTo(email) {
  const { messages } = await ask(`search?limit=200&query=${encodeURIComponent(`to:${email}`)}`);
  const theirs = messages.filter(({ To }) => To.some(({ Address }) => Address === email)).reverse();
  const letters = await Promise.all(theirs.map(({ ID }) => ask(`message/${ID}`)));
  return letters.map(({ From, ReplyTo, Subject, Text }) => ({ from: From, replyTo: (ReplyTo || []).map(({ Address }) => Address), subject: Subject, text: Text }));
}
