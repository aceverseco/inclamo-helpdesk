// The operator of the test stack. At the server's command line they run the
// command that makes a website account (docs/app-provisioning-setup.md, "An
// account for a website"), as a process of its own in the helpdesk's image with
// the settings of that helpdesk, and hand a test what it printed; that one
// command and nothing else. And they have the chat the helpdesk posts its alarms
// to (ALERT_WEBHOOK_URL).
//
//   POST /website-account  { email, website, language, hosted }
//     → { status, stdout, stderr }
//   POST /chat             { text }: a line for the chat, as a webhook takes it
//   GET  /chat             → { lines }: the lines so far, oldest first
//
// `hosted: false` runs it as on an installation whose operator set no secret of
// a store app. For a test stack only: whoever reaches it can make accounts.
import { createServer } from 'node:http';
import { execFile } from 'node:child_process';

const port = Number(process.env.PORT || 8094);
const HELPDESK = '/app';
const LONGEST = 150_000;
const NO_SECRET = { INCLAMO_APP_PROVISIONING_SECRET: '', INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS: '' };

// Without a shell, so nothing of an argument is read as a command.
const make = ({ email, website, language, hosted = true }) =>
  new Promise(resolve => {
    const task = `inclamo:website_accounts:make[${[email, website, language].join(',')}]`;
    const env = hosted ? process.env : { ...process.env, ...NO_SECRET };
    execFile('bundle', ['exec', 'rails', task], { cwd: HELPDESK, env, timeout: LONGEST }, (error, stdout, stderr) =>
      resolve({ status: error ? (Number.isInteger(error.code) ? error.code : null) : 0, stdout, stderr })
    );
  });

const chat = [];

async function read(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

async function answer(request) {
  const route = `${request.method} ${request.url}`;
  if (route === 'POST /website-account') return [200, await make(await read(request))];
  if (route === 'GET /chat') return [200, { lines: chat }];
  if (route !== 'POST /chat') return [404, { error: 'not_found' }];

  chat.push((await read(request)).text);
  return [200, {}];
}

createServer(async (request, response) => {
  const [status, body] = await answer(request).catch(error => [500, { error: error.message }]);
  response.writeHead(status, { 'Content-Type': 'application/json' });
  response.end(JSON.stringify(body));
}).listen(port, () => console.log(`operator: listening on ${port}`));
