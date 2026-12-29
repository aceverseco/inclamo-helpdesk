// The visitor's side of voice in the website widget: a store page whose widget
// may offer "Talk to us", and the press.
import { toHome, visitor } from './website.mjs';

export const SESSIONS = '/api/v1/widget/inclamo/voice_sessions';
export const UNAVAILABLE = 'Voice is not available now. You can still write to us in the chat.';

// A visitor on the store page, with what the page fetched for voice (the
// voice part and the session) and the addresses of the websockets it opened.
export async function voiceVisitor(browser, target, options = {}) {
  const fetched = [];
  const sockets = [];
  const shopper = await visitor(browser, target, {
    ...options,
    beforeLoad: page => {
      page.on('request', request => {
        const url = request.url();
        if (/VoicePanel|livekit/i.test(url) || new URL(url).pathname === SESSIONS) fetched.push(url);
      });
      page.on('websocket', socket => sockets.push(socket.url()));
    },
  });
  await shopper.launcher.click();
  await toHome(shopper);
  return {
    ...shopper,
    fetched,
    sockets,
    talk: shopper.widget.getByRole('button', { name: 'Talk to us', exact: true }),
    said: shopper.widget.locator('.inclamo-voice-panel').getByRole('alert'),
  };
}

// Presses "Talk to us"; answers the helpdesk's answer to the widget.
export async function press(shopper) {
  const answered = shopper.page.waitForResponse(response => new URL(response.url()).pathname === SESSIONS && response.request().method() === 'POST');
  await shopper.talk.click();
  return answered;
}
