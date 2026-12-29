// A java agent that connects a java application to the trace of the shell that started it.
// It reads the trace context from the environment and makes it the root context of the application,
// so that spans without any other parent end up in the same trace.

import java.lang.instrument.Instrumentation;
import java.util.Locale;
import java.util.Map;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.baggage.propagation.W3CBaggagePropagator;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.Span;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.SpanContext;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.TraceFlags;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.TraceState;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.Context;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.propagation.TextMapGetter;

// The agent manifest names this class without a package
// Making every local variable final is noise without a safety benefit
@SuppressWarnings({"PMD.NoPackage", "PMD.LocalVariableCouldBeFinal"})
public final class RootContextAgent {
    private RootContextAgent() {
    }

    public static void premain(final String args, final Instrumentation instrumentation) {
        final String propagators = System.getenv("OTEL_PROPAGATORS");
        for (final String propagator : (propagators == null || propagators.isEmpty() ? "tracecontext,baggage" : propagators).split(",")) {
            propagate(propagator);
        }
    }

    private static void propagate(final String propagator) {
        final String traceparent = System.getenv("TRACEPARENT");
        final String singleHeader = System.getenv("B3");
        if ("tracecontext".equals(propagator) && traceparent != null) {
            attachTraceContext(traceparent);
        } else if ("b3".equals(propagator) && singleHeader != null) {
            attachB3(singleHeader);
        } else if ("baggage".equals(propagator)) {
            W3CBaggagePropagator.getInstance().extract(Context.current(), System.getenv(), new EnvironmentGetter()).makeCurrent();
        }
    }

    private static void attachTraceContext(final String traceparent) {
        final String[] parts = traceparent.split("-");
        if (parts.length >= 4) {
            attach(parts[1], parts[2], TraceFlags.fromHex(parts[3], 0));
        }
    }

    private static void attachB3(final String singleHeader) {
        final String[] parts = singleHeader.split("-");
        if (parts.length >= 2) {
            final String traceId = parts[0].length() == 16 ? "0000000000000000" + parts[0] : parts[0];
            final boolean sampled = parts.length < 3 || "1".equals(parts[2]) || "d".equals(parts[2]);
            attach(traceId, parts[1], sampled ? TraceFlags.getSampled() : TraceFlags.getDefault());
        }
    }

    private static void attach(final String traceId, final String spanId, final TraceFlags flags) {
        final SpanContext spanContext = SpanContext.create(traceId, spanId, flags, TraceState.getDefault());
        if (spanContext.isValid()) {
            Context.current().with(Span.wrap(spanContext)).makeCurrent();
        }
    }

    private static final class EnvironmentGetter implements TextMapGetter<Map<String, String>> {
        @Override
        public Iterable<String> keys(final Map<String, String> environment) {
            return environment.keySet();
        }

        @Override
        public String get(final Map<String, String> environment, final String key) {
            return environment.get(key.toUpperCase(Locale.ROOT));
        }
    }
}
