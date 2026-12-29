// Provides the context propagator shared by all scripts that are preloaded into node.js applications.
// It combines the propagators configured via the standard OpenTelemetry environment variable into a single one.

const opentelemetry_core = require('@opentelemetry/core');
const opentelemetry_propagator_b3 = require('@opentelemetry/propagator-b3');
const propagators = { tracecontext: () => new opentelemetry_core.W3CTraceContextPropagator(), b3: () => new opentelemetry_propagator_b3.B3Propagator(), baggage: () => new opentelemetry_core.W3CBaggagePropagator() };
const names = new Set((process.env.OTEL_PROPAGATORS || 'tracecontext,baggage').split(','));

module.exports = new opentelemetry_core.CompositePropagator({ propagators: [ ...names ].filter(name => name in propagators).map(name => propagators[name]()) });
