// A java agent that keeps traces of gradle builds together.
// The gradle client hands the actual build over to a daemon, which usually runs already and cannot know the context.
// This agent hooks into the communication of both to create spans and to carry the trace context across.

import net.bytebuddy.agent.builder.AgentBuilder;
import net.bytebuddy.asm.Advice;
import net.bytebuddy.matcher.ElementMatchers;
import net.bytebuddy.description.type.TypeDescription;
import net.bytebuddy.dynamic.DynamicType;
import net.bytebuddy.utility.JavaModule;
import java.io.IOException;
import java.lang.instrument.Instrumentation;
import java.lang.reflect.Method;
import java.security.ProtectionDomain;
import java.util.Collections;
import java.util.Map;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.baggage.propagation.W3CBaggagePropagator;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.GlobalOpenTelemetry;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.Span;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.SpanKind;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.Tracer;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.SpanContext;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.TraceFlags;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.TraceState;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.Context;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.Scope;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.propagation.TextMapGetter;

// The anonymous Transformer must implement a public method
// The agent manifest names this class without a package
// Making every local variable final is noise without a safety benefit
// Byte Buddy and the OpenTelemetry API are fluent builders
// The advice bodies are inlined into the target class
// and cannot call helper methods
// Making every parameter final is noise, and the advice parameters
// are reassigned on purpose
@SuppressWarnings({"PMD.PublicMemberInNonPublicType", "PMD.NoPackage", "PMD.LocalVariableCouldBeFinal", "PMD.LawOfDemeter", "PMD.CognitiveComplexity", "PMD.AvoidDeeplyNestedIfStmts", "PMD.MethodArgumentCouldBeFinal"})
public final class GradleHttpPropagationAgent {
    public static final ThreadLocal<Span> CLIENT_SPAN = new ThreadLocal<>();
    public static final ThreadLocal<Scope> CLIENT_SCOPE = new ThreadLocal<>();
    public static final ThreadLocal<Span> SERVER_SPAN = new ThreadLocal<>();
    public static final ThreadLocal<Scope> SERVER_SCOPE = new ThreadLocal<>();

    private GradleHttpPropagationAgent() {
    }

    public static void premain(String args, Instrumentation instrumentation) throws IOException {
        instrumentation.appendToBootstrapClassLoaderSearch(new java.util.jar.JarFile("/usr/share/opentelemetry_shell/agent.instrumentation.java/gradlehttppropagationagent.jar"));
        new AgentBuilder.Default()
            .with(AgentBuilder.RedefinitionStrategy.RETRANSFORMATION)
            .with(AgentBuilder.InitializationStrategy.NoOp.INSTANCE)
            .with(AgentBuilder.TypeStrategy.Default.REDEFINE)
            .assureReadEdgeFromAndTo(instrumentation, ClientConnectionAdvice.class)
            .assureReadEdgeFromAndTo(instrumentation, DaemonConnectionAdvice.class)
            .ignore(ElementMatchers.nameStartsWith("net.bytebuddy.").or(ElementMatchers.nameStartsWith("java.")).or(ElementMatchers.nameStartsWith("sun.")).or(ElementMatchers.nameStartsWith("com.sun.")).or(ElementMatchers.nameStartsWith("jdk.")))
            .type(ElementMatchers.nameContains("DaemonClientConnection").or(ElementMatchers.nameContains("DaemonClient")).and(ElementMatchers.not(ElementMatchers.isInterface())))
            .transform(new AgentBuilder.Transformer() {
                public DynamicType.Builder<?> transform(DynamicType.Builder<?> builder, TypeDescription typeDescription, ClassLoader classLoader, JavaModule module, ProtectionDomain domain) {
                    return builder.visit(Advice.to(ClientConnectionAdvice.class).on(ElementMatchers.named("execute").or(ElementMatchers.named("dispatch"))));
                }
            })
            .type(ElementMatchers.nameContains("DaemonConnection").or(ElementMatchers.nameContains("DaemonRequestHandler")).and(ElementMatchers.not(ElementMatchers.isInterface())))
            .transform(new AgentBuilder.Transformer() {
                public DynamicType.Builder<?> transform(DynamicType.Builder<?> builder, TypeDescription typeDescription, ClassLoader classLoader, JavaModule module, ProtectionDomain domain) {
                    return builder.visit(Advice.to(DaemonConnectionAdvice.class).on(ElementMatchers.named("receive").or(ElementMatchers.named("handle"))));
                }
            })
            .installOn(instrumentation);
    }

    public static final class ClientConnectionAdvice {
        private ClientConnectionAdvice() {
        }

        // Advice bodies are inlined into the target class and cannot call helper methods
        @SuppressWarnings("PMD.NPathComplexity")
        @Advice.OnMethodEnter
        public static void onEnter(@Advice.Origin String method, @Advice.AllArguments Object[] args) {
            try {
                Tracer tracer = GlobalOpenTelemetry.getTracer("opentelemetry-shell");
                Span span = tracer.spanBuilder("gradle daemon request")
                    .setSpanKind(SpanKind.CLIENT)
                    .setAttribute("rpc.system", "gradle")
                    .setAttribute("rpc.service", "daemon")
                    .startSpan();
                CLIENT_SPAN.set(span);
                CLIENT_SCOPE.set(span.makeCurrent());
                String traceparent = String.format("%s-%s-%s-%s",
                    "00",
                    span.getSpanContext().getTraceId(),
                    span.getSpanContext().getSpanId(),
                    span.getSpanContext().getTraceFlags().asHex());
                if (args != null && args.length > 0 && args[0] != null) {
                    try {
                        Class<?> clazz = args[0].getClass();
                        Method addHeader = null;
                        for (Method m : clazz.getMethods()) {
                            if (m.getName().equals("addHeader") || m.getName().equals("setHeader") || m.getName().equals("withHeader")) {
                                addHeader = m;
                                break;
                            }
                        }
                        if (addHeader != null) {
                            String propagators = System.getenv("OTEL_PROPAGATORS");
                            for (String propagator : (propagators == null || propagators.isEmpty() ? "tracecontext,baggage" : propagators).split(",")) {
                                if ("tracecontext".equals(propagator)) {
                                    addHeader.invoke(args[0], "traceparent", traceparent);
                                } else if ("b3".equals(propagator)) {
                                    addHeader.invoke(args[0], "b3", String.format("%s-%s-%s", span.getSpanContext().getTraceId(), span.getSpanContext().getSpanId(), span.getSpanContext().isSampled() ? "1" : "0"));
                                } else if ("baggage".equals(propagator) && System.getenv("BAGGAGE") != null) {
                                    addHeader.invoke(args[0], "baggage", System.getenv("BAGGAGE"));
                                }
                            }
                        }
                    } catch (Exception e) {
                    }
                }
            } catch (Exception e) {
            }
        }

        @Advice.OnMethodExit(onThrowable = Throwable.class)
        public static void onExit(@Advice.Thrown Throwable throwable) {
            try {
                Scope scope = CLIENT_SCOPE.get();
                if (scope != null) {
                    scope.close();
                    CLIENT_SCOPE.remove();
                }
                Span span = CLIENT_SPAN.get();
                if (span != null) {
                    if (throwable != null) {
                        span.recordException(throwable);
                    }
                    span.end();
                    CLIENT_SPAN.remove();
                }
            } catch (Exception e) {
            }
        }
    }

    public static final class HeaderGetter implements TextMapGetter<Map<String, String>> {
        @Override
        public Iterable<String> keys(Map<String, String> headers) {
            return headers.keySet();
        }

        @Override
        public String get(Map<String, String> headers, String key) {
            return headers.get(key);
        }
    }

    public static final class DaemonConnectionAdvice {
        private DaemonConnectionAdvice() {
        }

        // Advice bodies are inlined into the target class and cannot call helper methods
        @SuppressWarnings("PMD.NPathComplexity")
        @Advice.OnMethodEnter
        public static void onEnter(@Advice.Origin String method, @Advice.AllArguments Object[] args) {
            try {
                String traceparent = System.getProperty("otel.gradle.client.traceparent");
                Map<String, String> baggage = Collections.emptyMap();
                if (traceparent == null && args != null && args.length > 0 && args[0] != null) {
                    try {
                        Class<?> clazz = args[0].getClass();
                        Method getHeader = null;
                        for (Method m : clazz.getMethods()) {
                            if (m.getName().equals("getHeader") || m.getName().equals("header")) {
                                getHeader = m;
                                break;
                            }
                        }
                        if (getHeader != null) {
                            String propagators = System.getenv("OTEL_PROPAGATORS");
                            for (String propagator : (propagators == null || propagators.isEmpty() ? "tracecontext,baggage" : propagators).split(",")) {
                                if ("tracecontext".equals(propagator)) {
                                    Object headerValue = getHeader.invoke(args[0], "traceparent");
                                    if (headerValue != null) {
                                        traceparent = headerValue.toString();
                                    }
                                } else if ("b3".equals(propagator)) {
                                    Object headerValue = getHeader.invoke(args[0], "b3");
                                    String[] b3Parts = headerValue == null ? new String[0] : headerValue.toString().split("-");
                                    if (b3Parts.length >= 2) {
                                        String traceId = b3Parts[0].length() == 16 ? "0000000000000000" + b3Parts[0] : b3Parts[0];
                                        boolean sampled = b3Parts.length < 3 || "1".equals(b3Parts[2]) || "d".equals(b3Parts[2]);
                                        traceparent = String.format("00-%s-%s-%s", traceId, b3Parts[1], sampled ? "01" : "00");
                                    }
                                } else if ("baggage".equals(propagator)) {
                                    Object headerValue = getHeader.invoke(args[0], "baggage");
                                    if (headerValue != null) {
                                        baggage = Collections.singletonMap("baggage", headerValue.toString());
                                    }
                                }
                            }
                        }
                    } catch (Exception e) {
                    }
                }
                if (traceparent != null && !traceparent.isEmpty()) {
                    String[] parts = traceparent.split("-");
                    if (parts.length >= 4) {
                        SpanContext parentContext = SpanContext.create(
                            parts[1],
                            parts[2],
                            TraceFlags.fromHex(parts[3], 0),
                            TraceState.getDefault()
                        );
                        Tracer tracer = GlobalOpenTelemetry.getTracer("opentelemetry-shell");
                        Span span = tracer.spanBuilder("gradle daemon execute")
                            .setSpanKind(SpanKind.SERVER)
                            .setParent(Context.current().with(Span.wrap(parentContext)))
                            .setAttribute("rpc.system", "gradle")
                            .setAttribute("rpc.service", "daemon")
                            .startSpan();
                        Scope scope = W3CBaggagePropagator.getInstance().extract(Context.current(), baggage, new HeaderGetter()).with(span).makeCurrent();
                        SERVER_SPAN.set(span);
                        SERVER_SCOPE.set(scope);
                    }
                }
            } catch (Exception e) {
            }
        }

        @Advice.OnMethodExit(onThrowable = Throwable.class)
        public static void onExit(@Advice.Thrown Throwable throwable) {
            try {
                Scope scope = SERVER_SCOPE.get();
                if (scope != null) {
                    scope.close();
                    SERVER_SCOPE.remove();
                }
                Span span = SERVER_SPAN.get();
                if (span != null) {
                    if (throwable != null) {
                        span.recordException(throwable);
                    }
                    span.end();
                    SERVER_SPAN.remove();
                }
            } catch (Exception e) {
            }
        }
    }
}
