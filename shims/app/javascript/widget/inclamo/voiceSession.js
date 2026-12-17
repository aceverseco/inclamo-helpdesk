// The widget's request for a voice session to its own helpdesk
// (POST /api/v1/widget/inclamo/voice_sessions, with the website token in the
// address and the visitor's token in the header, as every widget call).
// Part of the voice chunk: loaded only after the visitor presses the button.
import { API } from 'widget/helpers/axios';

// The page the widget is framed in, as the browser reports it: Chromium and
// Safari list the frame's ancestors; Firefox gives the page as the referrer.
export function pageOrigin(win = window, doc = document) {
  const ancestor = win.location?.ancestorOrigins?.[0];
  if (ancestor) return ancestor;
  try {
    return doc.referrer ? new URL(doc.referrer).origin : '';
  } catch {
    return '';
  }
}

export function timeZone() {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || null;
  } catch {
    return null;
  }
}

// { session: { server_url, participant_token, room } }, or
// { refusal: 'too_many', retryAfter } for a cap, or { refusal: 'unavailable' }.
export async function requestSession() {
  try {
    const { data } = await API.post(
      `/api/v1/widget/inclamo/voice_sessions${window.location.search}`,
      { page_origin: pageOrigin(), time_zone: timeZone() }
    );
    if (data?.server_url && data?.participant_token) return { session: data };
    return { refusal: 'unavailable' };
  } catch (error) {
    const { status, data } = error?.response || {};
    if (status === 429) {
      const seconds = Math.ceil(Number(data?.retry_after));
      return {
        refusal: 'too_many',
        retryAfter: seconds > 0 ? seconds : 60,
      };
    }
    return { refusal: 'unavailable' };
  }
}
