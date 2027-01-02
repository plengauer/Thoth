// Preloaded into node.js applications to propagate trace context via GitHub.
// Whenever the application writes to the GitHub API, it appends the context as invisible comment to issues, pull
// requests, reviews, comments, and releases, or registers it in the GitHub Actions cache, so that triggered workflows can
// continue the trace. It hooks into the HTTP core of node.js, because actions are bundled and libraries cannot be patched.
// The GitHub CLI instrumentation does the same for shell scripts.

const process = require('process');
const diagnostics_channel = require('diagnostics_channel');
const http = require('http');
const https = require('https');
const fs = require('fs');
const crypto = require('crypto');
const child_process = require('child_process');
const spawn_sync = child_process.spawnSync;

let api_url;
try {
  api_url = new URL(process.env.GITHUB_API_URL || process.env.OTEL_GITHUB_API_URL || 'https://api.github.com');
} catch (err) {
  return;
}
const job_repository = process.env.GITHUB_REPOSITORY || process.env.OTEL_GITHUB_REPOSITORY;
const api_path_prefix = api_url.pathname.replace(/\/+$/, '').replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const body_path_pattern = new RegExp('^' + api_path_prefix + '/repos/[^/]+/[^/]+/(issues|pulls|releases|commits/[^/]+/comments|comments)(/|\\?|$)');

const event_path_pattern = new RegExp('^' + api_path_prefix + '/repos/([^/]+)/([^/]+)/(issues|pulls)/([0-9]+)(?:/(labels|assignees|requested_reviewers|merge)(?:/([^/?]+))?)?(?:\\?.*)?$');

// creating or moving a ref is the actual push for clients that commit via the API (like renovate), the sha in the body is the one that workflows run for
const ref_path_pattern = new RegExp('^' + api_path_prefix + '/repos/([^/]+)/([^/]+)/git/refs(/[^?]+)?(?:\\?.*)?$');

// merging a pull request or a branch is a push to the base branch, but the commit is created by GitHub, so it is only known after the response
const merge_path_pattern = new RegExp('^' + api_path_prefix + '/repos/([^/]+)/([^/]+)/(?:pulls/([0-9]+)/merge|merges)(?:\\?.*)?$');

function is_merge_request(method, host, path) {
  if (host != api_url.host && !(api_url.port == '' && host == api_url.hostname)) return false;
  const match = merge_path_pattern.exec(path || '');
  return !!match && String(method).toUpperCase() == (match[3] ? 'PUT' : 'POST');
}

// statuses and check runs have no place for a context, but their link leads to the run that reported them, and to its context
const link_path_pattern = new RegExp('^' + api_path_prefix + '/repos/([^/]+)/([^/]+)/(statuses/[^/?]+|check-runs)(?:\\?.*)?$');

// some changes of pull requests are only possible via GraphQL
const graphql_path_pattern = /^(\/api)?\/graphql(\?.*)?$/;

function is_ref_request(method, host, path) {
  method = String(method).toUpperCase();
  if (method != 'POST' && method != 'PATCH') return false;
  if (host != api_url.host && !(api_url.port == '' && host == api_url.hostname)) return false;
  const match = ref_path_pattern.exec(path || '');
  return !!match && (method == 'POST') == !match[3];
}

function is_event_request(method, host, path) {
  if (![ 'POST', 'PUT', 'PATCH', 'DELETE' ].includes(String(method).toUpperCase())) return false;
  if (host != api_url.host && !(api_url.port == '' && host == api_url.hostname)) return false;
  if (graphql_path_pattern.test(path || '')) return true;
  return event_path_pattern.test(path || '');
}

function is_body_request(method, host, path) {
  if (![ 'POST', 'PATCH', 'PUT' ].includes(String(method).toUpperCase())) return false;
  if (host != api_url.host && !(api_url.port == '' && host == api_url.hostname)) return false;
  if (String(method).toUpperCase() == 'POST' && (link_path_pattern.test(path || '') || graphql_path_pattern.test(path || ''))) return true;
  return body_path_pattern.test(path || '');
}

function propagator_enabled(name) {
  return (process.env.OTEL_PROPAGATORS || 'tracecontext,baggage').split(',').includes(name);
}

// the context of the active span, injected like any other propagation by this agent
function active_carrier() {
  const carrier = {};
  try {
    const opentelemetry_api = require('@opentelemetry/api');
    require('./deep.propagator.js').inject(opentelemetry_api.context.active(), carrier, opentelemetry_api.defaultTextMapSetter);
  } catch (err) {
    if (err.code != 'MODULE_NOT_FOUND') throw err;
  }
  return carrier;
}

// the context that an http instrumentation (like the one for undici) added to the request headers, which is the one of the span of the request itself
function header_carrier(headers) {
  const carrier = {};
  const add = (key, value) => {
    key = String(key).toLowerCase();
    const propagator = { traceparent: 'tracecontext', tracestate: 'tracecontext', b3: 'b3', baggage: 'baggage' }[key];
    if (propagator && propagator_enabled(propagator)) carrier[key] = String(value); // the last one wins, instrumentations append
  };
  if (Array.isArray(headers)) {
    for (let i = 0; i + 1 < headers.length; i += 2) add(headers[i], headers[i + 1]);
  } else if (typeof headers == 'string') {
    for (const line of headers.split('\r\n')) {
      const index = line.indexOf(':');
      if (index > 0) add(line.substring(0, index).trim(), line.substring(index + 1).trim());
    }
  }
  return carrier;
}

function context_values(carrier) {
  if (!carrier || !(carrier.traceparent || carrier.b3)) carrier = active_carrier();
  const traceparent = carrier.traceparent || (propagator_enabled('tracecontext') ? process.env.TRACEPARENT : undefined);
  const tracestate = ((carrier.traceparent ? carrier.tracestate : (propagator_enabled('tracecontext') ? process.env.TRACESTATE : undefined)) || '').replace(/\s/g, '');
  const b3 = carrier.b3 || (propagator_enabled('b3') ? process.env.B3 : undefined);
  const baggage = (carrier.baggage || (propagator_enabled('baggage') ? process.env.BAGGAGE : undefined) || '').replace(/\s/g, '');
  return { traceparent, tracestate, b3, baggage };
}

function context_comment(carrier) {
  const { traceparent, tracestate, b3, baggage } = context_values(carrier);
  const is_safe = value => value && !value.includes('--') && !value.includes('>');
  const fields = [];
  if (is_safe(traceparent)) {
    fields.push('traceparent=' + traceparent);
    if (is_safe(tracestate)) fields.push('tracestate=' + tracestate);
  }
  if (is_safe(b3)) fields.push('b3=' + b3);
  if (is_safe(baggage)) fields.push('baggage=' + baggage);
  return fields.length ? '<!-- ' + fields.join(' ') + ' -->' : null;
}

function context_id(value) {
  return String(value).toLowerCase().replace(/\s+/g, '_').replace(/^@/, '').replace(/\[bot\]$/, '').replace(/^copilot-swe-agent$/, 'copilot');
}

function can_save_context() {
  return (process.env.GITHUB_ACTIONS || process.env.OTEL_GITHUB_ACTIONS) == 'true' && !!process.env.OTEL_GITHUB_ACTIONS_RUNTIME_TOKEN && !!process.env.OTEL_GITHUB_ACTIONS_RESULTS_URL && !!process.env.OTEL_SHELL_GITHUB_FUNCTIONS;
}

function save_context(carrier, thing, action, ...ids) {
  const functions = process.env.OTEL_SHELL_GITHUB_FUNCTIONS;
  if (!can_save_context()) return;
  const { traceparent, tracestate, b3, baggage } = context_values(carrier);
  if (!traceparent && !b3 && !baggage) return;
  const key = [ 'opentelemetry context', thing, action, ...ids.map(context_id) ].join(' ');
  const directory = '/tmp/opentelemetry_shell.github.context/' + crypto.createHash('sha256').update(key).digest('hex');
  try {
    fs.mkdirSync(directory, { recursive: true });
    for (const [ name, value ] of Object.entries({ traceparent, tracestate: traceparent ? tracestate : '', b3, baggage })) {
      if (value) fs.writeFileSync(directory + '/' + name, value.replace(/[\r\n]/g, '') + '\n');
    }
    spawn_sync('bash', [ '-c', '. "$1" && cache_save "$2" "$3"', 'bash', functions, key, directory ], { stdio: 'ignore', timeout: 60000 });
  } catch (err) {
  } finally {
    try { fs.rmSync(directory, { recursive: true, force: true }); } catch (err) { /* nothing to clean up */ }
  }
}

function names(value) {
  return (Array.isArray(value) ? value : value == null ? [] : [ value ]).map(entry => typeof entry == 'string' ? entry : entry && (entry.name || entry.login)).filter(entry => typeof entry == 'string' && entry && !entry.includes('/') && entry != '@me');
}

// the mutations of the given fields with their input, which is either a variable or an object without nested ones
function graphql_mutations(query, fields) {
  return Array.from(query.matchAll(new RegExp('\\b(' + fields + ')\\s*\\(\\s*input\\s*:\\s*(?:\\$(\\w+)|\\{([^{}]*)\\})', 'g')));
}

// GraphQL identifies pull requests by an id that is not their number
function register_graphql_event(text, carrier) {
  const json = JSON.parse(text);
  if (!json || typeof json.query != 'string') return;
  const variables = json.variables || {};
  for (const [ , field, variable, object ] of graphql_mutations(json.query, 'enablePullRequestAutoMerge|markPullRequestReadyForReview')) {
    const match = /\bpullRequestId\s*:\s*(?:\$(\w+)|"([^"]+)")/.exec(object || '');
    const id = variable ? (variables[variable] || {}).pullRequestId : match && (match[2] || variables[match[1]]);
    if (typeof id == 'string' && /^[\w=-]+$/.test(id)) save_context(carrier, 'pr', field == 'enablePullRequestAutoMerge' ? 'auto_merge_enabled' : 'ready_for_review', id);
  }
}

function register_event(method, path, text, carrier) {
  try {
    if (graphql_path_pattern.test(path || '')) return register_graphql_event(text, carrier);
    const match = event_path_pattern.exec(path || '');
    if (!match || !job_repository || (match[1] + '/' + match[2]).toLowerCase() != job_repository.toLowerCase()) return;
    let json = {};
    try { json = JSON.parse(text) || {}; } catch (err) { /* DELETE requests have no body */ }
    const [ , , , kind, number, subject, name ] = match;
    const things = kind == 'pulls' ? [ 'pr' ] : [ 'issue', 'pr' ];
    const save = (action, ids, only) => {
      for (const thing of things) {
        if (only && only != thing) continue;
        for (const id of ids === null ? [ null ] : ids) save_context(carrier, thing, action, number, ...(id === null ? [] : [ id ]));
      }
    };
    method = String(method).toUpperCase();
    if (method == 'DELETE') {
      if (subject == 'labels' && name) save('unlabeled', [ decodeURIComponent(name) ]);
      else if (subject == 'assignees') save('unassigned', names(json.assignees));
      else if (subject == 'requested_reviewers') save('review_request_removed', names(json.reviewers), 'pr');
    } else if (subject == 'labels') {
      save('labeled', names(Array.isArray(json) ? json : json.labels));
    } else if (subject == 'assignees') {
      save('assigned', names(json.assignees));
    } else if (subject == 'requested_reviewers') {
      save('review_requested', names(json.reviewers), 'pr');
    } else if (subject == 'merge') {
      if (method == 'PUT') save('closed', null, 'pr');
    } else if (method == 'PATCH' && !subject) {
      if (json.state == 'closed') save('closed', null);
      if (json.state == 'open') save('reopened', null);
      save('assigned', names(json.assignees));
      save('labeled', names(json.labels));
    }
  } catch (err) {
  }
}

// registers the context of the request that moves a ref to a commit like the shell instrumentation does for git push, before the request is sent,
// so it is available when the push workflows start; repositories other than the one of the job are skipped if the job is known
function register_ref(path, text, carrier) {
  try {
    const match = ref_path_pattern.exec(path || '');
    if (!match) return;
    if (job_repository && (match[1] + '/' + match[2]).toLowerCase() != job_repository.toLowerCase()) return;
    const json = JSON.parse(text) || {};
    if (typeof json.sha != 'string' || !/^[0-9a-f]{40}([0-9a-f]{24})?$/i.test(json.sha)) return;
    // the context is registered for the ref and the commit, like the shell instrumentation does it for git push
    const ref = match[3] ? 'refs' + decodeURIComponent(match[3]) : json.ref;
    if (typeof ref != 'string' || !ref.startsWith('refs/')) return;
    save_context(carrier, 'content', 'push', ref, json.sha);
  } catch (err) {
  }
}

function header_value(headers, name) {
  if (Array.isArray(headers)) {
    for (let i = 0; i + 1 < headers.length; i += 2) if (String(headers[i]).toLowerCase() == name) return String(headers[i + 1]);
  } else if (typeof headers == 'string') {
    for (const line of headers.split('\r\n')) if (line.toLowerCase().startsWith(name + ':')) return line.substring(name.length + 1).trim();
  }
  return undefined;
}

// reads from the API with the credentials of the application, which are passed via stdin so that they are not visible in the process list
function api_get(path, authorization) {
  const result = spawn_sync('curl', [ '-sfL', '--max-time', '10', '-H', '@-', api_url.origin + api_url.pathname.replace(/\/+$/, '') + path ], { input: authorization ? 'authorization: ' + authorization + '\n' : '', encoding: 'utf8', stdio: [ 'pipe', 'pipe', 'ignore' ], timeout: 15000, maxBuffer: 64 * 1024 * 1024 });
  return result.status === 0 ? JSON.parse(result.stdout) : null;
}

// Registers the context of a successful merge for the commit it pushed to the base branch. The body of the response belongs to the application, so the commit is looked up.
// This is synchronous like all the other registrations, so it is done even if the application exits right after the merge.
function register_merge(path, text, carrier, authorization, status) {
  try {
    if (!can_save_context()) return;
    const match = merge_path_pattern.exec(path || '');
    if (!match || status != (match[3] ? 200 : 201)) return;
    if (job_repository && (match[1] + '/' + match[2]).toLowerCase() != job_repository.toLowerCase()) return;
    const repository_path = '/repos/' + match[1] + '/' + match[2];
    const find = () => {
      if (match[3]) {
        const pull = api_get(repository_path + '/pulls/' + match[3], authorization);
        return pull && pull.merged ? { base: pull.base.ref, sha: pull.merge_commit_sha } : null;
      }
      // the merge commit is the one on the base branch that has the merged commit as second parent
      const json = JSON.parse(text);
      const base = json.base.replace(/^refs\/heads\//, '');
      const head = api_get(repository_path + '/commits/' + encodeURIComponent(json.head), authorization);
      const commits = head && api_get(repository_path + '/commits?per_page=100&sha=' + encodeURIComponent(base), authorization);
      const commit = commits && commits.find(commit => commit.parents.length == 2 && commit.parents[1].sha == head.sha);
      return commit ? { base, sha: commit.sha } : null;
    };
    for (let attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) spawn_sync('sleep', [ '1' ]);
      const merge = find();
      if (!merge) continue;
      save_context(carrier, 'content', 'push', 'refs/heads/' + merge.base, merge.sha);
      return;
    }
  } catch (err) {
  }
}

function run_url(owner, repository) {
  const variable = name => process.env[name] || process.env['OTEL_' + name];
  if (variable('GITHUB_ACTIONS') != 'true' || !variable('GITHUB_RUN_ID') || !job_repository || (owner + '/' + repository).toLowerCase() != job_repository.toLowerCase()) return null;
  return (variable('GITHUB_SERVER_URL') || 'https://github.com') + '/' + job_repository + '/actions/runs/' + variable('GITHUB_RUN_ID') + '/attempts/' + (variable('GITHUB_RUN_ATTEMPT') || 1);
}

function append_comment(body, comment) {
  return body ? body + '\n\n' + comment : comment;
}

// adds the context to the body of an approval, returns whether that was possible
function rewrite_graphql(json, comment) {
  const [ mutation ] = graphql_mutations(json.query, 'addPullRequestReview|submitPullRequestReview');
  if (!mutation) return false;
  const variables = json.variables || {};
  const is_body = value => value == null || typeof value == 'string';
  const [ text, , variable, object ] = mutation;
  if (variable) {
    const input = variables[variable];
    if (!input || input.event != 'APPROVE' || !is_body(input.body)) return false;
    input.body = append_comment(input.body, comment);
    return true;
  }
  const event = /\bevent\s*:\s*(?:(APPROVE)\b|\$(\w+))/.exec(object);
  if (!event || (event[1] || variables[event[2]]) != 'APPROVE') return false;
  const body = /\bbody\s*:\s*\$(\w+)/.exec(object);
  if (body) {
    const has_default = new RegExp('\\$' + body[1] + '\\s*:\\s*String\\s*=').test(json.query);
    if (!is_body(variables[body[1]]) || (variables[body[1]] == null && has_default)) return false;
    json.variables = { ...variables, [body[1]]: append_comment(variables[body[1]], comment) };
    return true;
  }
  const escaped = JSON.stringify(comment).slice(1, -1);
  let rewritten = ' body: "' + escaped + '",' + object;
  if (/\bbody\b/.test(object)) {
    const literal = /\bbody\s*:\s*"(?:[^"\\]|\\.)*(?="(?!"))/.exec(object);
    if (!literal) return false;
    const end = literal.index + literal[0].length;
    rewritten = object.slice(0, end) + '\\n\\n' + escaped + object.slice(end);
  }
  const start = mutation.index + text.length - 1 - object.length;
  json.query = json.query.slice(0, start) + rewritten + json.query.slice(start + object.length);
  return true;
}

// returns the rewritten payload, or null if there is no body to extend (approvals and releases with generated notes get one if they have none)
function rewrite(path, text, comment) {
  let json;
  try {
    json = JSON.parse(text);
  } catch (err) {
    return null;
  }
  if (!json || typeof json != 'object' || Array.isArray(json)) return null;
  const link = link_path_pattern.exec(path || '');
  if (link) {
    const field = link[3] == 'check-runs' ? 'details_url' : 'target_url';
    const url = run_url(link[1], link[2]);
    if (json[field] || !url) return null;
    json[field] = url;
  } else if (graphql_path_pattern.test(path || '')) {
    if (typeof json.query != 'string' || !rewrite_graphql(json, comment)) return null;
  } else if (typeof json.body == 'string') {
    json.body = append_comment(json.body, comment);
  } else if ((json.generate_release_notes === true || json.event === 'APPROVE') && json.body == null) {
    // the API puts a given body in front of the generated notes, so the context comment ends up first rather than last in that case
    json.body = comment;
  } else {
    return null;
  }
  return JSON.stringify(json);
}

function to_buffer(chunk, encoding) {
  return Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, typeof encoding == 'string' ? encoding : undefined);
}

const undici_merges = new WeakMap();

function on_request_headers({ request, response }) {
  const merge = undici_merges.get(request);
  if (!merge) return;
  undici_merges.delete(request);
  register_merge(request.path, merge.text, merge.carrier, merge.authorization, response.statusCode);
}

// The context must be the one of the request, which an undici instrumentation adds to the request headers when it creates the span of the request,
// in its own subscriber to the same channel. Subscribers are called in order, so this one is subscribed again once the instrumentations are enabled (see resubscribe).
// For bodies that undici reads only once it sends the request (like the ones of fetch), the context is taken from the headers only then, so the order does not matter there.
function on_request_create({ request }) {
  try {
    const host = new URL(request.origin).host;
    const is_event = is_event_request(request.method, host, request.path);
    const is_ref = is_ref_request(request.method, host, request.path);
    const is_merge = is_merge_request(request.method, host, request.path);
    if (!is_body_request(request.method, host, request.path) && !is_event && !is_ref && !is_merge) return;
    const body = request.body;
    const track_merge = (text, carrier) => undici_merges.set(request, { text, carrier, authorization: header_value(request.headers, 'authorization') });
    if (is_merge) track_merge(typeof body == 'string' || body instanceof Uint8Array ? Buffer.from(body).toString() : '', header_carrier(request.headers));
    if (is_ref && (typeof body == 'string' || body instanceof Uint8Array)) register_ref(request.path, Buffer.from(body).toString(), header_carrier(request.headers));
    if (is_event && (typeof body == 'string' || body instanceof Uint8Array)) register_event(request.method, request.path, Buffer.from(body).toString(), header_carrier(request.headers));
    else if (is_event && !body) register_event(request.method, request.path, '', header_carrier(request.headers));
    if (typeof body == 'string' || body instanceof Uint8Array) {
      const comment = context_comment(header_carrier(request.headers));
      if (!comment) return;
      const rewritten = rewrite(request.path, Buffer.from(body).toString(), comment);
      if (rewritten == null) return;
      request.body = Buffer.from(rewritten);
      if (request.contentLength != null) request.contentLength = request.body.length;
    } else if (body && typeof body[Symbol.asyncIterator] == 'function') {
      // fetch hands over an async iterable with a fixed length, so it is read lazily, rewritten, and sent chunked instead
      const active = active_carrier(); // the context is only active right now, but the headers are complete only once the body is read
      request.body = (async function* () {
        const chunks = [];
        for await (const chunk of body) chunks.push(Buffer.from(chunk));
        const original = Buffer.concat(chunks);
        const headers = header_carrier(request.headers);
        if (is_event) register_event(request.method, request.path, original.toString(), headers.traceparent || headers.b3 ? headers : active);
        if (is_ref) register_ref(request.path, original.toString(), headers.traceparent || headers.b3 ? headers : active);
        if (is_merge) track_merge(original.toString(), headers.traceparent || headers.b3 ? headers : active);
        const comment = context_comment(headers.traceparent || headers.b3 ? headers : active);
        const rewritten = comment == null ? null : rewrite(request.path, original.toString(), comment);
        yield rewritten == null ? original : Buffer.from(rewritten);
      })();
      request.contentLength = null;
    }
  } catch (err) {
    // never break a request because of propagation
  }
}

diagnostics_channel.subscribe('undici:request:create', on_request_create);
diagnostics_channel.subscribe('undici:request:headers', on_request_headers);

module.exports.resubscribe = function () {
  diagnostics_channel.unsubscribe('undici:request:create', on_request_create);
  diagnostics_channel.subscribe('undici:request:create', on_request_create);
};

for (const http_module of [ http, https ]) {
  const _request = http_module.request;
  http_module.request = function (...args) {
    const request = _request.apply(this, args);
    let comment;
    let carrier;
    let is_event = false;
    let is_ref = false;
    let is_merge = false;
    try {
      const host = request.getHeader('host') || request.host;
      is_event = is_event_request(request.method, host, request.path);
      is_ref = is_ref_request(request.method, host, request.path);
      is_merge = is_merge_request(request.method, host, request.path);
      if (!is_body_request(request.method, host, request.path) && !is_event && !is_ref && !is_merge) return request;
      carrier = active_carrier();
      comment = context_comment(carrier);
    } catch (err) {
      return request;
    }
    if (!comment && !is_event && !is_ref && !is_merge) return request;
    // buffer the body until the request ends, then rewrite it and fix the content length before the headers are sent
    const chunks = [];
    const _write = request.write;
    const _end = request.end;
    request.write = function (chunk, encoding, callback) {
      if (typeof encoding == 'function') {
        callback = encoding;
        encoding = undefined;
      }
      if (chunk != null) chunks.push(to_buffer(chunk, encoding));
      if (callback) process.nextTick(callback);
      return true;
    };
    request.end = function (chunk, encoding, callback) {
      if (typeof chunk == 'function') {
        callback = chunk;
        chunk = undefined;
      } else if (typeof encoding == 'function') {
        callback = encoding;
        encoding = undefined;
      }
      if (chunk != null) chunks.push(to_buffer(chunk, encoding));
      let body = Buffer.concat(chunks);
      try {
        if (is_event) register_event(request.method, request.path, body.toString(), carrier);
        if (is_ref) register_ref(request.path, body.toString(), carrier);
        if (is_merge) {
          // an additional listener would keep the response from being discarded if the application does not listen, so the event is intercepted instead
          const text = body.toString();
          const _emit = request.emit;
          request.emit = function (event, response, ...rest) {
            if (event == 'response') register_merge(request.path, text, carrier, request.getHeader('authorization'), response.statusCode);
            return _emit.call(this, event, response, ...rest);
          };
        }
        const rewritten = request.headersSent || !comment ? null : rewrite(request.path, body.toString(), comment);
        if (rewritten != null) {
          body = Buffer.from(rewritten);
          if (request.getHeader('content-length') != null) request.setHeader('content-length', body.length);
        }
      } catch (err) {
        // never break a request because of propagation
      }
      if (body.length) _write.call(request, body);
      return _end.call(request, callback);
    };
    return request;
  };
}
