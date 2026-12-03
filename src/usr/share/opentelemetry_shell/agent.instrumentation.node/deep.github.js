// Appends the active trace context as an invisible HTML comment to the body of issues, pull requests, reviews, comments, and releases
// that are written via the GitHub REST API, so that workflows triggered by them can continue the trace (see the job-level instrumentation).
// The same is done for the gh CLI by the shell instrumentation, this covers everything that talks to the API from node.js directly,
// like actions/github-script or any action using octokit. Actions are bundled, so their http clients cannot be patched via require.
// Instead, this hooks into node.js core: the diagnostics channel that every copy of undici (including the one behind the global fetch) publishes to,
// and the http/https modules for all clients built on them.
const process = require('process');
const diagnostics_channel = require('diagnostics_channel');
const http = require('http');
const https = require('https');

let api_url;
try {
  api_url = new URL(process.env.GITHUB_API_URL || 'https://api.github.com');
} catch (err) {
  return;
}
const api_path_prefix = api_url.pathname.replace(/\/+$/, '').replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const body_path_pattern = new RegExp('^' + api_path_prefix + '/repos/[^/]+/[^/]+/(issues|pulls|releases|commits/[^/]+/comments|comments)(/|\\?|$)');

function is_body_request(method, host, path) {
  if (![ 'POST', 'PATCH', 'PUT' ].includes(String(method).toUpperCase())) return false;
  if (host != api_url.host && !(api_url.port == '' && host == api_url.hostname)) return false;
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

function context_comment(carrier) {
  if (!carrier || !(carrier.traceparent || carrier.b3)) carrier = active_carrier();
  const traceparent = carrier.traceparent || (propagator_enabled('tracecontext') ? process.env.TRACEPARENT : undefined);
  const tracestate = ((carrier.traceparent ? carrier.tracestate : (propagator_enabled('tracecontext') ? process.env.TRACESTATE : undefined)) || '').replace(/\s/g, '');
  const b3 = carrier.b3 || (propagator_enabled('b3') ? process.env.B3 : undefined);
  const baggage = (carrier.baggage || (propagator_enabled('baggage') ? process.env.BAGGAGE : undefined) || '').replace(/\s/g, '');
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

// returns the rewritten payload, or null if it has neither a string body field nor generated release notes without a body
function rewrite(text, comment) {
  let json;
  try {
    json = JSON.parse(text);
  } catch (err) {
    return null;
  }
  if (!json || typeof json != 'object' || Array.isArray(json)) return null;
  if (typeof json.body == 'string') {
    json.body = json.body ? json.body + '\n\n' + comment : comment;
  } else if (json.generate_release_notes === true && json.body == null) {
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

// The context must be the one of the request, which an undici instrumentation adds to the request headers when it creates the span of the request,
// in its own subscriber to the same channel. Subscribers are called in order, so this one is subscribed again once the instrumentations are enabled (see resubscribe).
// For bodies that undici reads only once it sends the request (like the ones of fetch), the context is taken from the headers only then, so the order does not matter there.
function on_request_create({ request }) {
  try {
    if (!is_body_request(request.method, new URL(request.origin).host, request.path)) return;
    const body = request.body;
    if (typeof body == 'string' || body instanceof Uint8Array) {
      const comment = context_comment(header_carrier(request.headers));
      if (!comment) return;
      const rewritten = rewrite(Buffer.from(body).toString(), comment);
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
        const comment = context_comment(headers.traceparent || headers.b3 ? headers : active);
        const rewritten = comment == null ? null : rewrite(original.toString(), comment);
        yield rewritten == null ? original : Buffer.from(rewritten);
      })();
      request.contentLength = null;
    }
  } catch (err) {
    // never break a request because of propagation
  }
}

diagnostics_channel.subscribe('undici:request:create', on_request_create);

module.exports.resubscribe = function () {
  diagnostics_channel.unsubscribe('undici:request:create', on_request_create);
  diagnostics_channel.subscribe('undici:request:create', on_request_create);
};

for (const http_module of [ http, https ]) {
  const _request = http_module.request;
  http_module.request = function (...args) {
    const request = _request.apply(this, args);
    let comment;
    try {
      if (!is_body_request(request.method, request.getHeader('host') || request.host, request.path)) return request;
      comment = context_comment(active_carrier());
    } catch (err) {
      return request;
    }
    if (!comment) return request;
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
        const rewritten = request.headersSent ? null : rewrite(body.toString(), comment);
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
