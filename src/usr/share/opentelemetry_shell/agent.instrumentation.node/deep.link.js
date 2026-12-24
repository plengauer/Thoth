// Preloaded into node.js applications that already bring their own OpenTelemetry SDK.
// It does not add any instrumentation, it only makes the trace context of the calling shell the root context,
// so that the spans of the application end up in the same trace.

const opentelemetry_api = require('@opentelemetry/api');
const context_async_hooks = require("@opentelemetry/context-async-hooks");
const semver = require("semver");

// node.js terminates when event loop is empty and flushing the SDK (below) is unfortunately async.
// creating a simple span processor manually is a pain because all the exporter creation and configuration logic is not publicly accessible.
// so lets give the BatchSpanProcessor an identity crisis and demote him to a SimpleSpanProcessor that will start flushing synchronously on every span getting queued
process.env.OTEL_BSP_MAX_EXPORT_BATCH_SIZE=1

class CustomRootContextManager {
  inner;
  custom_context;

  constructor(inner, custom_context) {
    this.inner = inner;
    this.custom_context = custom_context;
  }

  enable() { this.inner.enable(); return this; }
  disable() { this.inner.disable(); return this; }
  bind(...args) { return this.inner.bind(...args); }
  with(...args) { return this.inner.with(...args); }

  active() {
    let context = this.inner.active();
    if (opentelemetry_api.ROOT_CONTEXT == context || !opentelemetry_api.trace.getSpan(context)) {
      context = this.custom_context;
    }
    return context;
  }
}

function wrapAndSetGlobalContextManager(setGlobalContextManager, context_manager) {
  const MY_ROOT_CONTEXT = require('./deep.propagator.js').extract(opentelemetry_api.ROOT_CONTEXT, { traceparent: process.env.TRACEPARENT, tracestate: process.env.TRACESTATE, b3: process.env.B3, baggage: process.env.BAGGAGE }, opentelemetry_api.defaultTextMapGetter);
  const custom_context_manager = new CustomRootContextManager(context_manager, MY_ROOT_CONTEXT);
  const success = setGlobalContextManager(custom_context_manager);
  if (success) opentelemetry_api.context.active = function() { return custom_context_manager.active(); };
  return success;
}

const _setGlobalContextManager = opentelemetry_api.context.setGlobalContextManager;
opentelemetry_api.context.setGlobalContextManager = function(context_manager) { return wrapAndSetGlobalContextManager(_setGlobalContextManager, context_manager); };

const _module = require('module');
const __load = _module._load;
_module._load = function(request, parent, isMain) {
  const exports = __load.apply(this, arguments);
  if (request === '@opentelemetry/api') {
    const _setGlobalContextManager = exports.context.setGlobalContextManager;
    exports.context.setGlobalContextManager = function(context_manager) { return wrapAndSetGlobalContextManager(_setGlobalContextManager, context_manager); };
  }
  return exports;
};
