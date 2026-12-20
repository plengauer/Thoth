// Renovate compares the body of a pull request it generates with the one stored on GitHub, and updates the pull request if they differ.
// The context comment that deep.github.js appends to bodies written via the GitHub API (see there) is part of the stored one,
// so Renovate would rewrite every pull request it created on every run (which appends a new comment again).
// So for Renovate, the context comment is hidden again when pull requests are read: Renovate sees the body as it wrote it,
// while the pull request on GitHub (and therefore the event payload that starts workflows) keeps the comment.
// The seam is HttpBase.requestJsonUnsafe of renovate, every JSON request goes through it (GithubHttp calls it via super),
// and it returns the already parsed body. Renovate is ESM and its exports cannot be replaced, but methods of a class can.
// Anything unexpected makes this do nothing, which only brings back the extra updates, but never breaks Renovate.
const path = require('path');
const fs = require('fs');
const url = require('url');

const context_comment_pattern = /(?:\r?\n){2}<!-- (?:traceparent|tracestate|b3|baggage)=[^>]* -->\s*$/;
const standalone_context_comment_pattern = /^<!-- (?:traceparent|tracestate|b3|baggage)=[^>]* -->$/;
const pull_path_pattern = /(?:^|\/)repos\/[^/?]+\/[^/?]+\/pulls(?:\/|\?|$)/;

function strip(body) {
  if (typeof body != 'string') return body;
  let previous;
  do {
    previous = body;
    body = body.replace(context_comment_pattern, '');
  } while (body != previous);
  return standalone_context_comment_pattern.test(body) ? '' : body;
}

function strip_pull(pull) {
  if (pull && typeof pull == 'object' && typeof pull.body == 'string') pull.body = strip(pull.body);
}

function entry_point() {
  const entry = process.argv[1];
  if (!entry || path.basename(entry) != 'renovate.js') return null;
  const http = path.join(path.dirname(entry), 'util', 'http', 'http.js');
  return fs.existsSync(http) ? http : null;
}

let warned = false;
// reported once per run through the logger of renovate, so it shows up where operators look (and falls back to stderr if even that cannot be loaded)
function warn(entry, reason) {
  if (warned) return;
  warned = true;
  const message = 'OpenTelemetry context hiding for pull request bodies is not active (' + reason + '), so Renovate may update its pull requests on every run';
  import(url.pathToFileURL(path.join(path.dirname(entry), 'logger', 'index.js')).href)
    .then(module => module.logger.once.warn(message))
    .catch(() => process.stderr.write('WARN: ' + message + '\n'));
}

function patch(HttpBase) {
  const prototype = HttpBase && HttpBase.prototype;
  if (!prototype || typeof prototype.requestJsonUnsafe != 'function') return false;
  if (prototype.requestJsonUnsafe.otel_patched) return true;
  const original = prototype.requestJsonUnsafe;
  prototype.requestJsonUnsafe = async function (method, options) {
    const result = await original.apply(this, arguments);
    try {
      if (result && pull_path_pattern.test(String(options && options.url))) {
        if (Array.isArray(result.body)) result.body.forEach(strip_pull);
        else strip_pull(result.body);
      }
    } catch (err) {
      // never break renovate because of propagation
    }
    return result;
  };
  prototype.requestJsonUnsafe.otel_patched = true;
  return true;
}

module.exports = { strip, patch, warn };

const entry = process.argv[1];
const http = entry_point();
if (http) {
  import(url.pathToFileURL(http).href)
    .then(module => { if (!patch(module.HttpBase)) warn(entry, 'HttpBase.requestJsonUnsafe not found'); })
    .catch(err => warn(entry, 'cannot load util/http/http.js: ' + (err && err.message)));
}
