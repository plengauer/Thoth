import net.bytebuddy.agent.builder.AgentBuilder;
import net.bytebuddy.asm.Advice;
import net.bytebuddy.matcher.ElementMatchers;
import java.io.IOException;
import java.lang.instrument.Instrumentation;
import java.util.Map;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.baggage.propagation.W3CBaggagePropagator;
import java.lang.reflect.Method;
import java.lang.reflect.InvocationTargetException;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.Span;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.propagation.W3CTraceContextPropagator;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.api.trace.SpanContext;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.Context;
import io.opentelemetry.javaagent.shaded.io.opentelemetry.context.propagation.TextMapSetter;

// The agent manifest names this class without a package
// Making every local variable final is noise without a safety benefit
// Byte Buddy and the OpenTelemetry API are fluent builders
// The advice bodies are inlined into the target class
// and cannot call helper methods
// Making every parameter final is noise, and the advice parameters
// are reassigned on purpose
@SuppressWarnings({"PMD.NoPackage", "PMD.LocalVariableCouldBeFinal", "PMD.LawOfDemeter", "PMD.CognitiveComplexity", "PMD.MethodArgumentCouldBeFinal"})
public final class SubprocessInjectionAgent {
    private SubprocessInjectionAgent() {
    }

    public static void premain(String args, Instrumentation instrumentation) throws IOException {
        instrumentation.appendToBootstrapClassLoaderSearch(new java.util.jar.JarFile("/usr/share/opentelemetry_shell/agent.instrumentation.java/subprocessinjectionagent.jar"));
        new AgentBuilder.Default()
            .with(AgentBuilder.RedefinitionStrategy.RETRANSFORMATION)
            .with(AgentBuilder.InitializationStrategy.NoOp.INSTANCE)
            .with(AgentBuilder.TypeStrategy.Default.REDEFINE)
            .assureReadEdgeFromAndTo(instrumentation, InjectCommandAdvice.class)
            .ignore(ElementMatchers.none())
            .type(ElementMatchers.named("java.lang.ProcessImpl"))
            .transform((builder, typeDescription, classLoader, module, protectionDomain) -> builder.visit(Advice.to(InjectCommandAdvice.class).on(ElementMatchers.named("start"))))
            .installOn(instrumentation);
    }

    // Maps propagation header names (traceparent, tracestate, baggage) to environment variables
    public static final class EnvironmentSetter implements TextMapSetter<Map<String, String>> {
        @Override
        public void set(Map<String, String> environment, String key, String value) {
            environment.put(key.toUpperCase(java.util.Locale.ROOT), value);
        }
    }

    public static final class InjectCommandAdvice {
        private InjectCommandAdvice() {
        }

        // Advice bodies are inlined into the target class and cannot call helper methods
        @SuppressWarnings("PMD.NPathComplexity")
        @Advice.OnMethodEnter
        public static void onEnter(@Advice.Argument(value = 0, readOnly = false) String[] cmdarray, @Advice.Argument(value = 1, readOnly = false) Map<String, String> environment) {
            if (environment == null) {
                try {
                    Map<String, String> rootenvironment = System.getenv();
                    Method method = Class.forName("java.lang.ProcessEnvironment").getDeclaredMethod("emptyEnvironment", Integer.TYPE);
                    method.setAccessible(true);
                    environment = (Map<String, String>) method.invoke(null, rootenvironment.size() + 2);
                    for (String key : rootenvironment.keySet()) {
                        if (!key.startsWith("OTEL_SHELL_COMMANDLINE_OVERRIDE") && !key.equals("OTEL_SHELL_AUTO_INJECTED")) {
                            environment.put(key, rootenvironment.get(key));
                        }
                    }
                } catch (ClassNotFoundException | NoSuchMethodException
                    | IllegalAccessException | InvocationTargetException e) {
                    // here be dragons
                }
            }
            if (environment != null) {
                for (Map.Entry<String, String> entry : System.getenv().entrySet()) {
                    if (entry.getKey().startsWith("OTEL_") && !entry.getKey().startsWith("OTEL_SHELL_COMMANDLINE_OVERRIDE") && !entry.getKey().equals("OTEL_SHELL_AUTO_INJECTED")) {
                        environment.put(entry.getKey(), entry.getValue());
                    }
                }
                SpanContext spanContext = Span.current().getSpanContext();
                String propagators = System.getenv("OTEL_PROPAGATORS");
                for (String propagator : (propagators == null || propagators.isEmpty() ? "tracecontext,baggage" : propagators).split(",")) {
                    // an invalid span context (no active span) must not be injected, it would overwrite an inherited valid one
                    if ("tracecontext".equals(propagator)) {
                        // injects TRACEPARENT and TRACESTATE, and skips invalid span contexts
                        W3CTraceContextPropagator.getInstance().inject(Context.current(), environment, new EnvironmentSetter());
                    } else if ("b3".equals(propagator) && spanContext.isValid()) {
                        environment.put("B3", String.format("%s-%s-%s", spanContext.getTraceId(), spanContext.getSpanId(), spanContext.isSampled() ? "1" : "0"));
                    } else if ("baggage".equals(propagator)) {
                        W3CBaggagePropagator.getInstance().inject(Context.current(), environment, new EnvironmentSetter());
                    }
                }
                environment.put("OTEL_SHELL_AUTO_INSTRUMENTATION_HINT", cmdarray[0]);
                environment.put("OTEL_SHELL_AUTO_INJECTED", "TRUE");
                environment.put("OTEL_SHELL_COMMANDLINE_OVERRIDE", String.join(" ", cmdarray));
                environment.put("OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE", "0");
            }
            String[] oldcmdarray = cmdarray;
            cmdarray = new String[3 + oldcmdarray.length];
            cmdarray[0] = "/bin/sh";
            cmdarray[1] = "-c";
            cmdarray[2] = ". otel.sh\n_otel_inject \"" + oldcmdarray[0] + "\" \"$@\"";
            System.arraycopy(oldcmdarray, 0, cmdarray, 3, oldcmdarray.length);
        }
    }
}
