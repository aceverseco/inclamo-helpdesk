// What the stand-in and its platforms share (server.mjs).
import { createHash } from 'node:crypto';

// A control call that asks for something that cannot be: said to the test.
export class ControlError extends Error {}

export function parse(text) {
  try {
    return JSON.parse(text);
  } catch (error) {
    return null;
  }
}

// A misspelt field of a control call would quietly test something else.
export function allow(data, fields) {
  const unknown = Object.keys(data).find(name => !fields.includes(name));
  if (unknown) throw new ControlError(`no such field: ${unknown}; there are ${fields.join(', ')}`);
}

export function oneOf(value, values, name) {
  if (!values.includes(value)) throw new ControlError(`${name} is one of ${values.join(', ')}`);
  return value;
}

// A time a test gives, in seconds: ISO 8601, UTC where it names no zone.
export function seconds(value, name) {
  const zoned = /(?:Z|[+-]\d\d:?\d\d)$/.test(String(value));
  const at = Date.parse(zoned ? value : `${value}Z`);
  if (Number.isNaN(at)) throw new ControlError(`${name} is a time such as 2026-12-28T09:30:00Z`);
  return Math.floor(at / 1000);
}

// A file as the lists and the dialogs tell of it: by its digest a test sees
// that it is the file it sent, to the last byte.
export const inShort = ({ name, content_type, bytes }) => ({ name, content_type, size: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex') });

// A file a test puts in a dialog: { name, content_type, text | base64 | size,
// said_size, takes_ms, missing, address }. Without a content it is a small real
// one of its type.
//   size       so many bytes, for a file larger than the helpdesk takes;
//   said_size  the size the platform names, where it is not the true one;
//   takes_ms   how long its bytes take to come, a few at a time;
//   missing    its address has no file behind it;
//   address    false: the platform names the file and no address of it.
const SAMPLES = {
  'image/png': Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64'),
  'application/pdf': Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n'),
};
const SIZE_LIMIT = 200 * 1024 * 1024;
const wholeUpTo = (value, max, name) => {
  if (!Number.isInteger(value) || value < 0 || value > max) throw new ControlError(`${name} is a whole number of at most ${max}`);
  return value;
};
export function fileOf(data) {
  allow(data, ['name', 'content_type', 'text', 'base64', 'size', 'said_size', 'takes_ms', 'missing', 'address']);
  const { name, content_type: contentType = 'image/png', text, base64, size, said_size: saidSize, takes_ms: takesMs = 0, missing = false, address = true } = data;
  if (!name) throw new ControlError('a file needs a name');
  if ([text, base64, size].filter(value => value !== undefined).length > 1) throw new ControlError('a file has a text, a base64 or a size, one of them');
  let bytes = base64 !== undefined ? Buffer.from(base64, 'base64') : Buffer.from(text ?? SAMPLES[contentType] ?? 'a file of the tests');
  if (size !== undefined) {
    // It begins as a file of its type does, and nothing follows.
    const whole = Buffer.alloc(wholeUpTo(size, SIZE_LIMIT, 'size'));
    bytes.copy(whole);
    bytes = whole;
  }
  return {
    name,
    content_type: contentType,
    bytes,
    said_size: saidSize === undefined ? bytes.length : wholeUpTo(saidSize, Number.MAX_SAFE_INTEGER, 'said_size'),
    takes_ms: wholeUpTo(takesMs, 600_000, 'takes_ms'),
    missing,
    address,
  };
}
