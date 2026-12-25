// Requests to act on an order whose answer has not come. Each may have reached
// the store, so the same money or goods asked for again go under the same id,
// and the helpdesk gives them once; another amount or other items are new.
//
// Once no answer is to come, a request counts for what the panel showed by then
// (the order, the customer, the discount presets). A panel read again brings
// other objects and shows what became of it: what is asked after that is new.
import { toRaw } from 'vue';

// What each action gives. Who is told of it, what goes back in stock and the
// total the agent saw do not make it another one. A cancellation is not here,
// the store cancels an order once; nor is an address, which gives nothing.
const GIVES = {
  refund: ['mode', 'amount', 'items', 'shipping'],
  replacement: ['items'],
  new_order: ['lines', 'discount', 'shipping'],
  edit_items: ['lines', 'additions'],
  discount: ['preset_id'],
};

const requests = new Map(); // action id -> { given, shown, onItsWay }

const inOrder = (one, other) => (JSON.stringify(one) < JSON.stringify(other) ? -1 : 1);
// Items are the same in any order, and "20" is the amount "20.00" is.
const alike = (key, value) => {
  if (Array.isArray(value)) return [...value].sort(inOrder);
  return typeof value === 'string' && value.trim() && !Number.isNaN(Number(value)) ? Number(value) : value;
};
const givenBy = (conversationId, { action_name: action, order_id: orderId, params }) => {
  const parts = Object.fromEntries(GIVES[action].map(name => [name, params[name]]));
  return JSON.stringify({ conversationId, action, orderId, ...parts }, alike);
};

export const sending = (conversationId, request, shown) => {
  if (!GIVES[request.action_name]) return;
  requests.set(request.action_id, { given: givenBy(conversationId, request), shown: new Set([toRaw(shown)]), onItsWay: true });
};
export const leftUnanswered = (actionId, shown) => {
  const request = requests.get(actionId);
  if (!request) return;
  request.onItsWay = false;
  request.shown.add(toRaw(shown));
};
export const answered = actionId => requests.delete(actionId);

// The id under which the same was sent already, when its answer has not come.
export const sameUnanswered = (conversationId, request, shown) => {
  if (!GIVES[request.action_name]) return undefined;
  const given = givenBy(conversationId, request);
  const found = [...requests].find(([, one]) => one.given === given && (one.onItsWay || one.shown.has(toRaw(shown))));
  return found?.[0];
};
