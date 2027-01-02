// What everybody reads of a shop on Rozetka (rozetka.mjs has the rest of it): the
// questions about its products and the reviews of them, and the reviews of the
// shop itself, as the seller API describes them
// (https://api-seller.rozetka.com.ua/apidoc, the sections Item comments and
// Market reviews).
//
// Documented, and answered so:
//   - GET /item-comments/search: page, sort by created, commentId, createdFrom and
//     createdTo (days), type question or comment, and expand for children and
//     attachments. A question and a review of a product are rows of one list, with
//     the author's email, his number and the number of his order beside the text;
//   - POST /item-comments/create-comment, JSON: parent_id, text, item_id, is_reade.
//     The answer is { comment }, its status being `unapproved`;
//   - GET /market-reviews/search: page, pageSize up to 20, sort by created_at, id;
//     no filter by day. A row has the buyer's full name and his order with a phone;
//   - POST /market-review-replies/reply, JSON: market_review_id, order_id, comment.
//     A published review with a text takes one, and no other after it. `status` of
//     an answer is 1 new, 2 in moderation, 3 blocked, 4 published, 5 blocked for
//     bad language;
//   - what buyers see is `active` or `auto_activated`, and `active` for a review of
//     the shop.
//
// Where the pages are silent: twenty a page in both lists; what stands under a
// question comes with the newest first; an answer waits for the check until the
// test decides, and one with an address or a phone is taken and blocked at once;
// an answer under what is not published is refused with 1005.
//
// The control API's own calls (../server.mjs):
//   entries   { shop, kind, author, text, mark, advantages, shortcomings, pictures,
//             votes, item, status, written_at }: `kind` is question, review (of a
//             product) or shop_review. Answers { id, order, email, phone }: the last
//             three are what Rozetka tells of the buyer beside the text
//   comments  { entry, author, name, text, status, written_at }: a text under an
//             entry; `author` is buyer, or shop for one written in the cabinet. A
//             review of the shop takes the shop's alone. Answers { id }
//   verdict   { id, verdict, reason }: what Rozetka's check says of a text or an
//             answer: publishes, blocks, or vanishes, as a blocked one may.
//             Answers { id }
//   entry     { id }: its texts as they stand on Rozetka, in their order:
//             { id, author, text, status }
import { ControlError, allow, oneOf, seconds } from '../common.mjs';

const PAGE = 20;
const TEXT_LIMIT = 4000;
const KINDS = { question: 'question', review: 'comment', shop_review: null };
// By the public rights of a key: reading, and answering.
export const PUBLIC_RIGHTS = { write: ['read', 'answer'], read: ['read'], none: [] };
const SHOWN = ['active', 'auto_activated'];
const COMMENT_STATUSES = [...SHOWN, 'unapproved', 'postponed', 'locked', 'locked_by_word', 'locked_by_complaint', 'locked_by_complaint_auto', 'locked_by_ip'];
const REVIEW_STATUSES = ['active', 'new', 'waits_for_approve', 'locked', 'locked_by_badwords'];
const REPLY = { new: 1, moderation: 2, blocked: 3, published: 4, bad_language: 5 };
const VOTES = ['excellent', 'good', 'middle', 'bad', 'worst'];
const FORBIDDEN = /https?:|www\.|[\w-]+\.(?:com|net|org|ua|shop|store)\b|@[\w-]+\.\w+|(?<!\d)(?:38)?0\d{9}(?!\d)/i;

export const PUBLIC_CALLS = {
  item_comments: ['GET', /^\/item-comments\/search$/],
  create_comment: ['POST', /^\/item-comments\/create-comment$/],
  market_reviews: ['GET', /^\/market-reviews\/search$/],
  reply_review: ['POST', /^\/market-review-replies\/reply$/],
};
export const PUBLIC_PARAMETERS = ['commentId', 'createdFrom', 'createdTo', 'type', 'pageSize'];
export const isPublic = call => Object.hasOwn(PUBLIC_CALLS, call ?? '');

const isDay = value => /^\d{4}-\d\d-\d\d$/.test(value) && !Number.isNaN(Date.parse(`${value}T00:00Z`));
const isNumber = value => /^[1-9]\d{0,14}$/.test(value);
const isWhole = value => Number.isSafeInteger(value) && value > 0;

// The parts of Rozetka this shares with the chats: { shops, nextNumber, at, written, refused, taken }.
export function createPublic({ shops, nextNumber, at, written, refused, taken }) {
  const entries = []; // { id, shop, kind, author, texts, item, order, ... }: texts begin with the entry's own
  const known = id => {
    const entry = entries.find(one => String(one.id) === String(id));
    if (!entry) throw new ControlError('no such entry');
    return entry;
  };
  const inOrder = texts => [...texts].sort((a, b) => a.at - b.at || a.id - b.id);
  const isShown = ({ texts: [root] }) => SHOWN.includes(root.status);

  // --- Rozetka's own form ------------------------------------------------------

  const childAnswer = (entry, one) => ({
    name: one.author === 'shop' ? `Shop ${entry.shop}` : one.name,
    id: one.id,
    text: one.text,
    status: one.status,
    created: written(one.at),
    is_market: Number(one.author === 'shop'),
    seller_id: one.author === 'shop' ? 39 : null,
    parent_id: entry.id,
  });

  function commentAnswer(entry, expand) {
    const { item, texts: [root, ...children] } = entry;
    return {
      id: entry.id,
      record_id: item.id,
      name: root.name,
      email: entry.email,
      parent_comment_id: '0',
      user_id: entry.buyer,
      text: root.text,
      status: root.status,
      created: written(root.at),
      changed: written(root.at),
      mark: entry.mark,
      dignity: entry.advantages,
      shortcomings: entry.shortcomings,
      record: { id: item.id, title: item.name },
      parent_id: 0,
      item: { ...item, name_ua: item.name, price: '100.00' },
      type: KINDS[entry.kind],
      orders_id: entry.order,
      allow_html: 0,
      ...(expand.includes('children') && { children: inOrder(children).reverse().map(one => childAnswer(entry, one)) }),
      ...(expand.includes('attachments') && { attachments: Array.from({ length: entry.pictures }, (_, n) => ({ id: entry.id + n, href: `https://img.example.test/${entry.id}/${n}.jpg`, type: 'images' })) }),
    };
  }

  const replyAnswer = (entry, one) => ({
    id: one.id,
    order_id: entry.order,
    market_review_id: entry.id,
    type: 1,
    comment: one.text,
    reason: one.reason ?? null,
    status: one.status,
    created_at: written(one.at),
    user_type: 1,
  });

  function reviewAnswer(entry) {
    const [root, reply] = entry.texts;
    return {
      id: entry.id,
      order_id: entry.order,
      user: root.name,
      comment: root.text,
      created_at: written(root.at),
      ...Object.fromEntries(['convenience', 'manager', 'delivery', 'payment'].map(what => [`vote_${what}`, entry.votes[what] ?? null])),
      ...Object.fromEntries(['convenience', 'manager', 'delivery'].map(what => [`review_${what}`, null])),
      vote: entry.votes.opinion ?? null,
      status: root.status,
      reply: reply ? replyAnswer(entry, reply) : null,
      order: { id: entry.order, user_phone: entry.phone, ttn: '', delivery: { city: 'Example City', recipient: root.name } },
    };
  }

  // --- the calls ---------------------------------------------------------------

  function pageOf(name, found, query, size, answer) {
    const pageCount = Math.ceil(found.length / size);
    const currentPage = isNumber(query.get('page') ?? '') ? Number(query.get('page')) : 1;
    const shown = found.slice((currentPage - 1) * size, currentPage * size);
    return { ...taken({ [name]: shown.map(answer), _meta: { totalCount: found.length, pageCount, currentPage, perPage: size } }), more: currentPage < pageCount };
  }

  const sorted = (found, way) => [...found].sort((a, b) => (a.texts[0].at - b.texts[0].at || a.id - b.id) * (way.startsWith('-') ? -1 : 1));

  function comments(shop, query) {
    const day = entry => written(entry.texts[0].at).slice(0, 10);
    const [from, to] = ['createdFrom', 'createdTo'].map(name => query.get(name));
    const found = entries.filter(
      entry =>
        entry.shop === shop &&
        KINDS[entry.kind] &&
        (!query.has('commentId') || String(entry.id) === query.get('commentId')) &&
        (!query.has('type') || KINDS[entry.kind] === query.get('type')) &&
        (!isDay(from ?? '') || day(entry) >= from) &&
        (!isDay(to ?? '') || day(entry) <= to)
    );
    const expand = (query.get('expand') ?? '').split(',');
    return pageOf('itemComments', sorted(found, query.get('sort') ?? '-created'), query, PAGE, entry => commentAnswer(entry, expand));
  }

  function reviews(shop, query) {
    const size = Number(query.get('pageSize') ?? PAGE);
    if (!(isWhole(size) && size <= PAGE)) return refused('check_correctness_of_data');
    const found = entries.filter(entry => entry.shop === shop && entry.kind === 'shop_review' && (!query.has('id') || String(entry.id) === query.get('id')));
    return pageOf('marketReviews', sorted(found, query.get('sort') ?? '-created_at'), query, size, reviewAnswer);
  }

  const isText = value => typeof value === 'string' && value.trim() && [...value].length <= TEXT_LIMIT;
  const add = (entry, fields) => {
    const text = { id: nextNumber(), at: at(), ...fields };
    entry.texts.push(text);
    return text;
  };

  function createComment(shop, body) {
    const complete = body && isText(body.text) && isWhole(body.parent_id) && (body.item_id === null || isWhole(body.item_id));
    if (!complete) return refused('check_correctness_of_data');
    const entry = entries.find(one => one.shop === shop && KINDS[one.kind] && one.id === body.parent_id);
    if (!entry) return refused('entity_not_found');
    if (!isShown(entry)) return refused('check_correctness_of_data');
    const text = add(entry, { author: 'shop', text: body.text, status: FORBIDDEN.test(body.text) ? 'locked_by_word' : 'unapproved' });
    return { ...taken({ comment: { ...childAnswer(entry, text), status: 'unapproved', created: null } }), message_id: text.id };
  }

  function replyReview(shop, body) {
    if (!body || !isText(body.comment) || !isWhole(body.market_review_id) || !isWhole(body.order_id)) return refused('check_correctness_of_data');
    const entry = entries.find(one => one.shop === shop && one.kind === 'shop_review' && one.id === body.market_review_id);
    if (!entry) return refused('entity_not_found');
    if (!isShown(entry) || !entry.texts[0].text || entry.texts.length > 1 || entry.order !== body.order_id) return refused('check_correctness_of_data');
    const text = add(entry, { author: 'shop', text: body.comment, status: REPLY.new });
    const answer = taken(replyAnswer(entry, text));
    text.status = FORBIDDEN.test(body.comment) ? REPLY.blocked : REPLY.moderation;
    return { ...answer, message_id: text.id };
  }

  // What of a request of these is for the log and the rules of a test: the entry it
  // names, and an answer that is given.
  function named(call, query, body) {
    if (call === 'item_comments') return { thread: query.commentId };
    if (call === 'market_reviews') return { thread: query.id };
    const id = body?.parent_id ?? body?.market_review_id;
    return { body, thread: id === undefined ? undefined : String(id), sending: { text: body?.text ?? body?.comment ?? null, files: [] } };
  }

  function perform({ query }, { call, access, body }) {
    const needed = call.startsWith('item') || call.startsWith('market') ? 'read' : 'answer';
    if (!PUBLIC_RIGHTS[access.public_rights].includes(needed)) return refused('access_denied');
    return { item_comments: () => comments(access.shop, query), market_reviews: () => reviews(access.shop, query), create_comment: () => createComment(access.shop, body), reply_review: () => replyReview(access.shop, body) }[call]();
  }

  // --- the control API ---------------------------------------------------------

  const timeOf = data => (data.written_at === undefined ? at() : seconds(data.written_at, 'written_at'));
  const statusesOf = kind => (kind === 'shop_review' ? REVIEW_STATUSES : COMMENT_STATUSES);

  const own = {
    entries(data) {
      allow(data, ['shop', 'kind', 'author', 'text', 'mark', 'advantages', 'shortcomings', 'pictures', 'votes', 'item', 'status', 'written_at']);
      if (!shops.has(String(data.shop))) throw new ControlError('no such shop');
      const kind = oneOf(data.kind ?? 'question', Object.keys(KINDS), 'kind');
      const votes = data.votes ?? {};
      allow(votes, ['opinion', 'convenience', 'manager', 'delivery', 'payment']);
      Object.entries(votes).forEach(([what, vote]) => oneOf(vote, what === 'opinion' ? ['like', 'middle', 'dislike'] : VOTES, what));
      allow(data.item ?? {}, ['id', 'name']);
      const id = nextNumber();
      const itemId = data.item?.id ?? nextNumber();
      const entry = {
        id,
        shop: String(data.shop),
        kind,
        buyer: nextNumber(),
        order: nextNumber(),
        email: `buyer-${id}@example.test`,
        phone: `+1500555${String(id % 10_000).padStart(4, '0')}`,
        mark: data.mark ?? 0,
        advantages: data.advantages ?? '',
        shortcomings: data.shortcomings ?? '',
        pictures: data.pictures ?? 0,
        votes,
        item: { id: itemId, name: data.item?.name ?? `Product ${itemId}`, url: `https://rozetka.com.ua/ua/${itemId}/p${itemId}/` },
        texts: [{ id, author: 'buyer', name: data.author ?? `Buyer ${id}`, text: data.text ?? '', status: oneOf(data.status ?? 'active', statusesOf(kind), 'status'), at: timeOf(data) }],
      };
      entries.push(entry);
      return { id, order: entry.order, email: entry.email, phone: entry.phone };
    },

    comments(data) {
      allow(data, ['entry', 'author', 'name', 'text', 'status', 'written_at']);
      const entry = known(data.entry);
      const author = oneOf(data.author ?? 'buyer', ['buyer', 'shop'], 'author');
      if (!data.text) throw new ControlError('a comment needs a text');
      if (entry.kind !== 'shop_review') {
        const status = oneOf(data.status ?? 'active', COMMENT_STATUSES, 'status');
        return { id: add(entry, { author, name: data.name ?? entry.texts[0].name, text: data.text, status, at: timeOf(data) }).id };
      }
      if (author !== 'shop' || entry.texts.length > 1) throw new ControlError('a review of the shop takes one answer of the shop');
      return { id: add(entry, { author, text: data.text, status: REPLY[oneOf(data.status ?? 'published', Object.keys(REPLY), 'status')], at: timeOf(data) }).id };
    },

    verdict(data) {
      allow(data, ['id', 'verdict', 'reason']);
      const verdict = oneOf(data.verdict, ['publishes', 'blocks', 'vanishes'], 'verdict');
      const entry = entries.find(one => one.texts.some(text => text.id === data.id));
      if (!entry) throw new ControlError('no such text');
      const text = entry.texts.find(one => one.id === data.id);
      const isReply = entry.kind === 'shop_review' && text !== entry.texts[0];
      if (verdict !== 'vanishes') Object.assign(text, { status: { publishes: isReply ? REPLY.published : 'active', blocks: isReply ? REPLY.blocked : 'locked' }[verdict], reason: data.reason });
      else if (text === entry.texts[0]) entries.splice(entries.indexOf(entry), 1);
      else entry.texts.splice(entry.texts.indexOf(text), 1);
      return { id: text.id };
    },

    entry(data) {
      allow(data, ['id']);
      return { texts: inOrder(known(data.id).texts).map(({ id, author, text, status }) => ({ id, author, text, status })) };
    },
  };

  return { named, perform, own };
}
