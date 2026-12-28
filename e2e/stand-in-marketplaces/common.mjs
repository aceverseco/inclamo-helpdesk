// What the stand-in and its platforms share (server.mjs).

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

// A file a test puts in a dialog: { name, content_type, text | base64, missing }.
// Without a content it is a small real one of its type; `missing` leaves its
// address without a file behind it.
const SAMPLES = {
  'image/png': Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64'),
  'application/pdf': Buffer.from('%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n'),
};
export function fileOf(data) {
  allow(data, ['name', 'content_type', 'text', 'base64', 'missing']);
  const { name, content_type: contentType = 'image/png', text, base64, missing = false } = data;
  if (!name) throw new ControlError('a file needs a name');
  const bytes = base64 !== undefined ? Buffer.from(base64, 'base64') : Buffer.from(text ?? SAMPLES[contentType] ?? 'a file of the tests');
  return { name, content_type: contentType, bytes, missing };
}
