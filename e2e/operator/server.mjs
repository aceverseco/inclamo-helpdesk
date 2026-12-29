// The operator of the test stack at the server's command line: runs the
// commands about website accounts (docs/app-provisioning-setup.md, "An account
// for a website" and "What the store app is told of website accounts") and the
// one about the ways to sign in and to sign up, each as a process of its own in
// the helpdesk's image, with the settings of that helpdesk, and hands a test
// what it printed. It runs these four and nothing else.
//
//   POST /website-account          { email, website, language, name, hosted }
//   POST /website-accounts-status  {}
//   POST /website-account-retry    { account_id }
//   POST /sign-in-status           {}
//     → { status, stdout, stderr }
//
// `hosted: false` runs the first as on an installation whose operator set no
// secret of a store app; without a `name` it is run without one.
//
// It is also the operator's chat: the helpdesk posts its alarms here
// (ALERT_WEBHOOK_URL), and a test reads them.
//
//   POST /chat  { text }: a line for the chat, as a webhook takes it
//   GET  /chat  → { lines }: the lines so far, oldest first
//
// For a test stack only: whoever reaches it can make accounts.
import { createServer } from 'node:http';
import { execFile } from 'node:child_process';

const port = Number(process.env.PORT || 8094);
const HELPDESK = '/app';
const LONGEST = 150_000;
const NO_SECRET = { INCLAMO_APP_PROVISIONING_SECRET: '', INCLAMO_APP_PROVISIONING_SECRET_PREVIOUS: '' };

// Without a shell, so nothing of an argument is read as a command.
const run = (task, env = process.env) =>
  new Promise(resolve => {
    execFile('bundle', ['exec', 'rails', `inclamo:${task}`], { cwd: HELPDESK, env, timeout: LONGEST }, (error, stdout, stderr) =>
      resolve({ status: error ? (Number.isInteger(error.code) ? error.code : null) : 0, stdout, stderr })
    );
  });

const COMMANDS = {
  'POST /website-account': ({ email, website, language, name, hosted = true }) =>
    run(`website_accounts:make[${[email, website, language, ...(name ? [name] : [])].join(',')}]`, hosted ? process.env : { ...process.env, ...NO_SECRET }),
  'POST /website-accounts-status': () => run('website_accounts:status'),
  'POST /website-account-retry': ({ account_id: accountId }) => run(`website_accounts:retry[${accountId}]`),
  'POST /sign-in-status': () => run('sign_in:status'),
};
const chat = [];

async function read(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

async function answer(request) {
  const route = `${request.method} ${request.url}`;
  if (COMMANDS[route]) return [200, await COMMANDS[route](await read(request))];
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
