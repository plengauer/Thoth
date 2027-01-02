# The SDK process, the bridge between shell scripts and the OpenTelemetry Python SDK.
# It reads simple line-based commands from a named pipe (written by the shell API) and executes them against the SDK
# to manage spans, metrics, and logs, and to extract and inject context.
# It also detects the resource (host, cloud, container, CI, ...) and sets up samplers, propagators, and exporters.

import sys
import os
import time
from datetime import datetime, timezone

initialized_traces = False
initialized_metrics = False
initialized_logs = False

def otlp_protocol(signal):
    return os.environ.get('OTEL_EXPORTER_OTLP_' + signal + '_PROTOCOL') or os.environ.get('OTEL_EXPORTER_OTLP_PROTOCOL') or 'http/protobuf'

# imported lazily, so that a protocol is only required to be available when the otlp exporter is actually selected
def otlp_exporter(signal):
    import importlib
    protocol = otlp_protocol(signal)
    package = {'http/json': 'opentelemetry.exporter.otlp.json.http', 'http/protobuf': 'opentelemetry.exporter.otlp.proto.http', 'grpc': 'opentelemetry.exporter.otlp.proto.grpc'}.get(protocol, 'opentelemetry.exporter.otlp.proto.http')
    module, name = {'TRACES': ('trace_exporter', 'OTLPSpanExporter'), 'METRICS': ('metric_exporter', 'OTLPMetricExporter'), 'LOGS': ('_log_exporter', 'OTLPLogExporter')}[signal]
    try:
        return getattr(importlib.import_module(package + '.' + module), name)
    except ImportError as e:
        if protocol == 'grpc':
            raise Exception('The grpc protocol is not available on this platform, use http/protobuf or http/json instead: ' + str(e)) from e
        raise

resource: dict = {}
final_resources = None
detected_resources = None
default_resources = None
spans: dict = {}
next_span_id = 0
events = {}
next_event_id = 0
links = {}
next_link_id = 0
counters = {}
next_counter_id = 0
observations: dict = {}
next_observation_id = 0
delayed_observations = {}

auto_end = False

def main():
    run(sys.argv[1], sys.argv[2], sys.stdin)

def run(scope, version, commands):
    for line in commands:
        line = line.strip()
        if len(line) == 0:
            continue
        tokens = line.split(' ', 1)
        tokens = [token for token in tokens if token]
        try:
            handle(scope, version, tokens[0], tokens[1] if len(tokens) > 1 else None)
        except EOFError:
            sys.exit(0)
        except Exception:
            print('SDK Error: ' + line, file=sys.stderr)
            import traceback
            traceback.print_exc()
    try:
        handle(scope, version, 'SHUTDOWN', None)
    except EOFError:
        sys.exit(0)
    # best effort during shutdown
    except Exception:  # nosec B110
        pass

def guess_cloud_resource_detectors():
    if os.environ.get('GITHUB_ACTIONS', 'false') == 'true' and os.environ.get('RUNNER_ENVIRONMENT', 'unknown') == 'github-hosted':
        from opentelemetry.resource.detector.azure.vm import AzureVMResourceDetector
        return [ AzureVMResourceDetector() ]
    elif file_contains('/sys/devices/virtual/dmi/id/product_uuid', 'ec2') or file_contains('/sys/hypervisor/uuid', 'ec2'):
        from opentelemetry.sdk.extension.aws.resource.ec2 import AwsEc2ResourceDetector
        return [ AwsEc2ResourceDetector() ]
    elif os.path.exists('/var/lib/waagent/'):
        from opentelemetry.resource.detector.azure.vm import AzureVMResourceDetector
        return [ AzureVMResourceDetector() ]
    elif os.path.exists('/etc/google_instance_config.json') or file_contains('/sys/class/dmi/id/product_name', 'Google Compute Engine'):
        from opentelemetry.resourcedetector.gcp_resource_detector import GoogleCloudResourceDetector
        return [ GoogleCloudResourceDetector() ]
    elif file_contains('/sys/class/dmi/id/product_name', 'OracleCloud.com'):
        from opentelemetry.sdk.resources import Resource, ResourceDetector
        class OracleCloudResourceDetector(ResourceDetector):
            def detect(self) -> Resource:
                try:
                    metadata = self.fetch_metadata()
                    resource = Resource.create({
                        "cloud.provider": "oracle",
                        "cloud.region": metadata['region'],
                        "cloud.availability_zone": metadata['availabilityDomain'],
                        "cloud.account.id": metadata['tenantId'],
                        "host.type": metadata['shape'],
                        "host.name": metadata['hostname'],
                        "host.id": metadata['id'],
                        "host.image.id": metadata['image']
                    })
                    return resource
                except Exception:
                    return Resource({})
            def fetch_metadata(self):
                import requests
                response = requests.get('http://169.254.169.254/opc/v1/instance/', headers={'Authorization': 'Bearer Oracle'}, timeout=0.1)
                response.raise_for_status()  # Raise an exception for 4xx or 5xx status codes
                return response.json()
        return [ OracleCloudResourceDetector() ]
    else:
        from opentelemetry.sdk.resources import Resource, ResourceDetector
        from opentelemetry.sdk.extension.aws.resource.ec2 import AwsEc2ResourceDetector
        from opentelemetry.sdk.extension.aws.resource.beanstalk import AwsBeanstalkResourceDetector
        from opentelemetry.sdk.extension.aws.resource.ecs import AwsEcsResourceDetector
        from opentelemetry.sdk.extension.aws.resource.eks import AwsEksResourceDetector
        from opentelemetry.resource.detector.azure.app_service import AzureAppServiceResourceDetector
        from opentelemetry.resource.detector.azure.vm import AzureVMResourceDetector
        from opentelemetry.resourcedetector.gcp_resource_detector import GoogleCloudResourceDetector
        import socket
        class SafeGoogleCloudResourceDetector(GoogleCloudResourceDetector):
          def detect(self) -> Resource:
            try:
              socket.gethostbyname('metadata.google.internal')
              return super().detect()
            except OSError:
              return Resource.create({})
        class OracleResourceDetector(ResourceDetector):
            def detect(self) -> Resource:
                try:
                    metadata = self.fetch_metadata()
                    resource = Resource.create({
                        "cloud.provider": "oracle",
                        "cloud.region": metadata['region'],
                        "cloud.availability_zone": metadata['availabilityDomain'],
                        "cloud.account.id": metadata['tenantId'],
                        "host.type": metadata['shape'],
                        "host.name": metadata['hostname'],
                        "host.id": metadata['id'],
                        "host.image.id": metadata['image']
                    })
                    return resource
                except Exception:
                    return Resource({})
            def fetch_metadata(self):
                import requests
                response = requests.get('http://169.254.169.254/opc/v1/instance/', headers={'Authorization': 'Bearer Oracle'}, timeout=0.1)
                response.raise_for_status()  # Raise an exception for 4xx or 5xx status codes
                return response.json()
        return [
            OracleResourceDetector(),
            # AlibabaResourceDetector(),
            SafeGoogleCloudResourceDetector(),
            AzureAppServiceResourceDetector(),
            AzureVMResourceDetector(),
            AwsBeanstalkResourceDetector(),
            AwsEcsResourceDetector(),
            AwsEksResourceDetector(),
            AwsEc2ResourceDetector(),
        ]

def detect_resources(scope, version):
    from importlib.metadata import entry_points
    from opentelemetry.sdk.resources import Resource, OTELResourceDetector, OsResourceDetector, ResourceDetector, get_aggregated_resources
    from opentelemetry_resourcedetector_docker import DockerResourceDetector
    from opentelemetry_resourcedetector_kubernetes import KubernetesResourceDetector
    class ClaudeCodeResourceDetector(ResourceDetector):
        def detect(self) -> Resource:
            mapping = {
                'CLAUDE_CODE_REMOTE_SESSION_ID': 'session.id',
                'CLAUDE_CODE_ORGANIZATION_UUID': 'organization.id',
                'CLAUDE_CODE_VERSION': 'claude_code.version',
                'CLAUDE_CODE_ENTRYPOINT': 'claude_code.entrypoint',
                'CLAUDE_CODE_REMOTE': 'claude_code.remote',
                'CLAUDE_CODE_SESSION_ATTENDED': 'claude_code.session.attended',
                'CLAUDE_CODE_ENVIRONMENT_RUNNER_VERSION': 'claude_code.runner.version',
            }
            return Resource({attribute: os.environ[name] for name, attribute in mapping.items() if os.environ.get(name)})
    detectors = []
    if os.environ.get('OTEL_DISABLE_RESOURCE_DETECTION', 'FALSE') == 'FALSE':
        detectors = guess_cloud_resource_detectors() + [
            ClaudeCodeResourceDetector(),
            KubernetesResourceDetector(),
            DockerResourceDetector(),
            OsResourceDetector(),
            next(iter(entry_points(group='opentelemetry_resource_detector', name='host'))).load()()
        ]
    detectors.append(OTELResourceDetector())
    return get_aggregated_resources(
        detectors,
        Resource({
            'telemetry.sdk.language': scope,
            'telemetry.sdk.name': 'opentelemetry',
            'telemetry.sdk.version': version,
        }),
    )

def get_resource_attributes(scope, version):
    from opentelemetry.sdk.resources import Resource
    final_resources = detect_resources(scope, version).merge(Resource(resource))
    if not final_resources.attributes.get('service.name'):
        default_service_name = 'unknown_service'
        if sys.executable:
            default_service_name += ':' + os.path.basename(sys.executable)
        final_resources = final_resources.merge(Resource({'service.name': default_service_name}))
    return final_resources

def dump_resource_attributes(path):
    from urllib.parse import quote
    attributes = ','.join(key + '=' + quote(value, safe='') for key, value in final_resources.attributes.items()
                          if isinstance(value, str) and key not in ('telemetry.sdk.name', 'telemetry.sdk.language', 'telemetry.sdk.version', 'service.name', 'service.instance.id'))
    with open(path, 'w') as output:
        output.write(attributes)


def get_propagators():
    names = (os.environ.get('OTEL_PROPAGATORS') or 'tracecontext,baggage').split(',')
    return list({name: None for name in names if name})


def extract_context(traceparent, tracestate, b3):
    from opentelemetry.trace.propagation import tracecontext
    from opentelemetry.propagators.b3 import B3SingleFormat
    context = None
    for propagator in get_propagators():
        if propagator == 'tracecontext':
            carrier = {'traceparent': traceparent, 'tracestate': tracestate}
            propagator = tracecontext.TraceContextTextMapPropagator()
            context = propagator.extract(carrier, context)
        elif propagator == 'b3':
            context = B3SingleFormat().extract({'b3': b3}, context)
    return context


def handle(scope, version, command, arguments):
    global initialized_traces, initialized_metrics, initialized_logs, final_resources

    if command.startswith("SPAN_") and not initialized_traces:
        from opentelemetry.trace import set_tracer_provider, get_current_span
        from opentelemetry.trace.propagation.tracecontext import TraceContextTextMapPropagator
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.sampling import DEFAULT_ON, DEFAULT_OFF, TraceIdRatioBased, ParentBased
        from opentelemetry.sdk.trace.id_generator import RandomIdGenerator
        from opentelemetry.sdk.trace.export import SimpleSpanProcessor, BatchSpanProcessor, ConsoleSpanExporter
        traces_exporters = os.environ.get('OTEL_TRACES_EXPORTER', 'otlp')
        sampling_strategy = os.environ.get('OTEL_TRACES_SAMPLER', 'parentbased_always_on')
        sampling_strategy_arg = os.environ.get('OTEL_TRACES_SAMPLER_ARG', '1.0')
        # careful: actions/instrument/job/inject_and_init.sh hoists every line starting with an import or from statement to the top level of its SDK factory to pre-warm it, so such lines must be valid on their own and must not fail on any platform
        for propagator in get_propagators():
            if propagator not in ('tracecontext', 'b3', 'baggage', 'none'):
                print('Unsupported propagator, ignoring: ' + propagator, file=sys.stderr)
        if traces_exporters:
            sampler = None
            if sampling_strategy == 'always_on':
                sampler = DEFAULT_ON
            elif sampling_strategy == 'always_off':
                sampler = DEFAULT_OFF
            elif sampling_strategy == 'traceidratio':
                sampler = TraceIdRatioBased(float(sampling_strategy_arg))
            elif sampling_strategy == 'parentbased_always_on':
                sampler = ParentBased(DEFAULT_ON)
            elif sampling_strategy == 'parentbased_always_off':
                sampler = ParentBased(DEFAULT_OFF)
            elif sampling_strategy == 'parentbased_traceidratio':
                sampler = ParentBased(TraceIdRatioBased(float(sampling_strategy_arg)))
            else:
                raise Exception('Unknown sampler: ' + sampling_strategy)
            class MyIdGenerator(RandomIdGenerator):
                trace_id = None
                span_id = None
                def __init__(self):
                    traceparent = os.environ.get('OTEL_ID_GENERATOR_OVERRIDE_TRACEPARENT', None)
                    if traceparent:
                        context = get_current_span(TraceContextTextMapPropagator().extract({'traceparent': traceparent})).get_span_context()
                        self.trace_id = context.trace_id
                        self.span_id = context.span_id
                def generate_trace_id(self):
                    if self.trace_id:
                        trace_id = self.trace_id
                        self.trace_id = None
                        return trace_id
                    else:
                        return super(MyIdGenerator, self).generate_trace_id()
                def generate_span_id(self):
                    if self.span_id:
                        span_id = self.span_id
                        self.span_id = None
                        return span_id
                    else:
                        return super(MyIdGenerator, self).generate_span_id()
            tracer_provider = TracerProvider(sampler=sampler, resource=final_resources, id_generator=MyIdGenerator())
            for traces_exporter in traces_exporters.split(','):
                if traces_exporter == '':
                    pass
                elif traces_exporter == 'none':
                    pass
                elif traces_exporter == 'console':
                    tracer_provider.add_span_processor(SimpleSpanProcessor(ConsoleSpanExporter()))
                elif traces_exporter == 'otlp':
                    tracer_provider.add_span_processor(BatchSpanProcessor(otlp_exporter('TRACES')()))
                else:
                    raise Exception('Unknown exporter: ' + traces_exporter)
            set_tracer_provider(tracer_provider)
        initialized_traces = True
    
    if command.startswith("COUNTER_") and not initialized_metrics:
        from opentelemetry.metrics import set_meter_provider
        from opentelemetry.sdk.metrics import MeterProvider
        from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader, ConsoleMetricExporter
        metrics_exporters = os.environ.get('OTEL_METRICS_EXPORTER', 'otlp')
        if metrics_exporters:
            metric_readers = []
            for metrics_exporter in metrics_exporters.split(','):
                if metrics_exporter == '':
                    pass
                elif metrics_exporter == 'none':
                    pass
                elif metrics_exporter == 'console':
                    metric_readers.append(PeriodicExportingMetricReader(ConsoleMetricExporter()))
                elif metrics_exporter == 'otlp':
                    metric_readers.append(PeriodicExportingMetricReader(otlp_exporter('METRICS')()))
                else:
                    raise Exception('Unknown exporter: ' + metrics_exporter)
            set_meter_provider(MeterProvider(metric_readers = metric_readers, resource=final_resources))
        initialized_metrics = True
    
    if command.startswith("LOG_") and not initialized_logs:
        from opentelemetry._logs import set_logger_provider
        from opentelemetry.sdk._logs import LoggerProvider
        from opentelemetry.sdk._logs.export import BatchLogRecordProcessor, ConsoleLogRecordExporter
        logs_exporters = os.environ.get('OTEL_LOGS_EXPORTER', 'otlp')
        if logs_exporters:
            logger_provider = LoggerProvider(resource=final_resources)
            for logger_exporter in logs_exporters.split(','):
                if logger_exporter == '':
                    pass
                elif logger_exporter == 'none':
                    pass
                elif logger_exporter == 'console':
                    logger_provider.add_log_record_processor(BatchLogRecordProcessor(ConsoleLogRecordExporter()))
                elif logger_exporter == 'otlp':
                    logger_provider.add_log_record_processor(BatchLogRecordProcessor(otlp_exporter('LOGS')()))
                else:
                    raise Exception('Unknown exporter: ' + logger_exporter)
            set_logger_provider(logger_provider)
        initialized_logs = True
    
    global auto_end
    if command == 'RESOURCE_ATTRIBUTE':
        tokens = arguments.split(' ', 1)
        type = tokens[0]
        arguments = tokens[1]
        tokens = arguments.split('=', 1)
        key = tokens[0]
        value = tokens[1]
        resource[key] = convert_type(type, value)
    elif command == 'INIT':
        final_resources = get_resource_attributes(scope, version)
    elif command == 'DUMP_RESOURCE_ATTRIBUTES':
        dump_resource_attributes(arguments)
    elif command == 'SHUTDOWN':
        if not (initialized_traces or initialized_metrics or initialized_logs):
            raise EOFError
        if auto_end:
            for span in spans.values():
                span.end()
        from opentelemetry.trace import get_tracer_provider
        from opentelemetry.metrics import get_meter_provider
        from opentelemetry._logs import get_logger_provider
        get_tracer_provider().shutdown()
        get_meter_provider().shutdown()
        get_logger_provider().shutdown()
        raise EOFError
    elif command == 'SPAN_START':
        from opentelemetry.trace import get_tracer, SpanKind
        global next_span_id
        tokens = arguments.split(' ', 6)
        response_path = tokens[0]
        traceparent = tokens[1]
        tracestate = tokens[2]
        b3 = tokens[3]
        start_time = tokens[4]
        kind = tokens[5]
        name = tokens[6]
        span_id = next_span_id
        next_span_id = next_span_id + 1
        context = extract_context(traceparent, tracestate, b3)
        span = get_tracer(scope, version).start_span(
            name,
            kind=SpanKind[kind.upper()],
            context=context,
            start_time=parse_time(start_time),
        )
        spans[str(span_id)] = span
        with open(response_path, 'w') as response:
            response.write(str(span_id))
        auto_end = False
    elif command == 'SPAN_END':
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 1)
        span_id = tokens[0]
        end_time = tokens[1]
        span : Span = spans[span_id]
        span.end(end_time=parse_time(end_time))
        del spans[span_id]
    elif command == 'SPAN_HANDLE':
        # F811: the import in the initialization block above only runs for the first command of a kind, so this branch has to import the name itself.
        from opentelemetry.trace import get_current_span  # noqa: F811
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 3)
        response_path = tokens[0]
        traceparent = tokens[1]
        b3 = tokens[2]
        # third is dummy to not be stripped away
        context = extract_context(traceparent, '', b3)
        context = get_current_span(context).get_span_context()
        for span_id, span in spans.items():
            if span.get_span_context().span_id == context.span_id:
                with open(response_path, 'w') as response:
                    response.write(str(span_id))
                    return
        with open(response_path, 'w') as response:
            response.write('')
    elif command == 'SPAN_AUTO_END':
        auto_end = True
    elif command == 'SPAN_NAME':
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 1)
        span_id = tokens[0]
        name = tokens[1]
        span : Span = spans[span_id]
        span.update_name(name)
    elif command == 'SPAN_RESTART':
        tokens = arguments.split(' ', 1)
        span_id = tokens[0]
        start_time = tokens[1]
        # No public way to move the start of a running span, and exporters read this field.
        spans[span_id]._start_time = parse_time(start_time)  # pylint: disable=protected-access
    elif command == 'SPAN_CANCEL':
        # A span that is never ended is never exported, so dropping the reference is enough.
        del spans[arguments]
    elif command == 'SPAN_ERROR':
        from opentelemetry.sdk.trace import Span
        from opentelemetry.trace import StatusCode
        span : Span = spans[arguments]
        span.set_status(StatusCode.ERROR)
    elif command == 'SPAN_ATTRIBUTE':
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 2)
        span_id = tokens[0]
        type = tokens[1]
        keyvaluepair = tokens[2]
        tokens = keyvaluepair.split('=', 1)
        key = tokens[0]
        value = tokens[1]
        if value == '':
            return
        span : Span = spans[span_id]
        if span.is_recording():  # spans that are not sampled have no attributes to read
            span.set_attribute(key, convert_type(type, value, span.attributes.get(key)))
    elif command == 'SPAN_TRACEPARENT' or command == 'SPAN_B3':
        from opentelemetry.sdk.trace import Span
        from opentelemetry.trace import set_span_in_context
        # F811: the import in the initialization block above only runs for the first command of a kind, so this branch has to import the name itself.
        from opentelemetry.trace.propagation.tracecontext import TraceContextTextMapPropagator  # noqa: F811
        from opentelemetry.propagators.b3 import B3SingleFormat
        tokens = arguments.split(' ', 1)
        response_path = tokens[0]
        if len(tokens) == 1:
            with open(response_path, 'w') as response:
                response.write('')
                return
        span_id = tokens[1]
        if span_id not in spans:
            with open(response_path, 'w') as response:
                response.write('')
                return
        span : Span = spans[span_id]
        carrier = {}
        if command == 'SPAN_B3':
            propagator, key = B3SingleFormat(), 'b3'
        else:
            propagator, key = TraceContextTextMapPropagator(), 'traceparent'
        propagator.inject(carrier, set_span_in_context(span, None))
        with open(response_path, 'w') as response:
            response.write(carrier.get(key, ''))
    elif command == 'EVENT_CREATE':
        global next_event_id
        tokens = arguments.split(' ', 1)
        response_path = tokens[0]
        event_name = tokens[1]
        event_id = str(next_event_id)
        next_event_id = next_event_id + 1
        events[event_id] = { 'name': event_name, 'attributes': {} }
        with open(response_path, 'w') as response:
            response.write(event_id)
    elif command == 'EVENT_ATTRIBUTE':
        tokens = arguments.split(' ', 2)
        event_id = tokens[0]
        type = tokens[1]
        keyvaluepair = tokens[2]
        tokens = keyvaluepair.split('=', 1)
        key = tokens[0]
        value = tokens[1]
        if value == '':
            return
        events[event_id]['attributes'][key] = convert_type(type, value)
    elif command == 'EVENT_ADD':
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 2)
        event_id = tokens[0]
        span_id = tokens[1]
        event = events[event_id]
        spans[span_id].add_event(event['name'], event['attributes'])
        del events[event_id]
    elif command == 'LINK_CREATE':
        from opentelemetry.sdk.trace import Span
        from opentelemetry.trace import get_current_span
        global next_link_id
        tokens = arguments.split(' ', 4)
        response_path = tokens[0]
        traceparent = tokens[1]
        tracestate = tokens[2]
        b3 = tokens[3]
        # fourth is dummy to not be stripped away
        link_context = extract_context(traceparent, tracestate, b3)
        link_context = get_current_span(link_context).get_span_context()
        link_id = str(next_link_id)
        next_link_id = next_link_id + 1
        links[link_id] = { 'context': link_context, 'attributes': {} }
        with open(response_path, 'w') as response:
            response.write(link_id)
    elif command == 'LINK_ATTRIBUTE':
        tokens = arguments.split(' ', 2)
        link_id = tokens[0]
        type = tokens[1]
        keyvaluepair = tokens[2]
        tokens = keyvaluepair.split('=', 1)
        key = tokens[0]
        value = tokens[1]
        if value == '':
            return
        links[link_id]['attributes'][key] = convert_type(type, value)
    elif command == 'LINK_ADD':
        from opentelemetry.sdk.trace import Span
        tokens = arguments.split(' ', 1)
        link_id = tokens[0]
        span_id = tokens[1]
        link = links[link_id]
        spans[span_id].add_link(link['context'], link['attributes'])
        del links[link_id]
    elif command == 'COUNTER_CREATE':
        from opentelemetry.metrics import get_meter
        from opentelemetry.sdk.metrics import MeterProvider
        global next_counter_id
        tokens = arguments.split(' ', 4)
        response_path = tokens[0]
        type = tokens[1]
        name = tokens[2]
        unit = tokens[3]
        description = tokens[4]
        explicit_bucket_boundaries = None
        if type == 'histogram':
            tokens = description.split(' ', 1)
            explicit_bucket_boundaries = tokens[0]
            description = tokens[1]
        meter = get_meter(scope, version)
        counter_id = str(next_counter_id)
        if type == 'counter':
            counters[counter_id] = meter.create_counter(name, unit=unit, description=description)
        elif type == 'up_down_counter':
            counters[counter_id] = meter.create_up_down_counter(name, unit=unit, description=description)
        elif type == 'gauge':
            counters[counter_id] = meter.create_gauge(name, unit=unit, description=description)
        elif type == 'histogram':
            counters[counter_id] = meter.create_histogram(name, unit=unit, explicit_bucket_boundaries_advisory=[float(b) for b in explicit_bucket_boundaries.split(',') if b] if explicit_bucket_boundaries else None, description=description)
        elif type == 'observable_counter':
            import functools
            delayed_observations[counter_id] = {}
            counters[counter_id] = meter.create_observable_counter(name, [ functools.partial(observable_counter_callback, counter_id) ], unit=unit, description=description)
        elif type == 'observable_up_down_counter':
            import functools
            delayed_observations[counter_id] = {}
            counters[counter_id] = meter.create_observable_up_down_counter(name, [ functools.partial(observable_counter_callback, counter_id) ], unit=unit, description=description)
        elif type == 'observable_gauge':
            import functools
            delayed_observations[counter_id] = {}
            counters[counter_id] = meter.create_observable_gauge(name, [ functools.partial(observable_counter_callback, counter_id) ], unit=unit, description=description)
        else:
            raise Exception('Unknown counter type: ' + type)
        next_counter_id = next_counter_id + 1
        with open(response_path, 'w') as response:
            response.write(counter_id)
    elif command == 'COUNTER_OBSERVE':
        tokens = arguments.split(' ', 1)
        counter_id = tokens[0]
        observation_id = tokens[1]
        observation = observations[observation_id]
        counter = counters[counter_id]
        if hasattr(counter, 'record'):
            counter.record(observation['amount'], observation['attributes'])
        elif hasattr(counter, 'add'):
            counter.add(observation['amount'], observation['attributes'])
        elif hasattr(counter, 'set'):
            counter.set(observation['amount'], observation['attributes'])
        else:
            import hashlib
            import json
            delayed_observations[counter_id][hashlib.sha256(json.dumps(observation['attributes'], sort_keys=True).encode('utf-8')).hexdigest()] = observation
        del observations[str(observation_id)]
    elif command == 'OBSERVATION_CREATE':
        global next_observation_id
        tokens = arguments.split(' ', 1)
        response_path = tokens[0]
        amount = tokens[1]
        observation_id = str(next_observation_id)
        next_observation_id = next_observation_id + 1
        observations[observation_id] = { 'amount': convert_type('auto', amount), 'attributes': {} }
        with open(response_path, 'w') as response:
            response.write(observation_id)
    elif command == 'OBSERVATION_ATTRIBUTE':
        tokens = arguments.split(' ', 2)
        observation_id = tokens[0]
        type = tokens[1]
        keyvaluepair = tokens[2]
        tokens = keyvaluepair.split('=', 1)
        key = tokens[0]
        value = tokens[1]
        if value == '':
            return
        observations[str(observation_id)]['attributes'][key] = convert_type(type, value)
    elif command == 'LOG_RECORD':
        from opentelemetry._logs import get_logger
        from opentelemetry._logs import SeverityNumber
        tokens = arguments.split(' ', 4)
        traceparent = tokens[0]
        b3 = tokens[1]
        log_time = tokens[2]
        log_severity = tokens[3]
        line = tokens[4] if len(tokens) > 4 else ""
        if len(line) == 0:
            return
        context = extract_context(traceparent, '', b3)
        logger = get_logger(scope, version)
        logger.emit(
            timestamp=parse_time(log_time),
            context=context,
            severity_text='unspecified',
            severity_number=SeverityNumber(int(log_severity)),
            body=line,
        )
    else:
        return

def observable_counter_callback(counter_id, _):
    from opentelemetry.metrics import Observation
    for observation in delayed_observations[counter_id].values():
        yield Observation(observation['amount'], observation['attributes'])

def parse_time(time_string):
    if time_string == 'auto':
        return int(time.time() * 1e9)
    elif '-' in time_string and ':' in time_string and 'T' in time_string:
        time_string = time_string.rstrip('Z')
        try:
            time_part, fractional_seconds_part = time_string.split('.')
        except ValueError:
            time_part = time_string
            fractional_seconds_part = '0'
        return int(datetime.strptime(time_part, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp() * int(1e9)) + int(fractional_seconds_part.ljust(9, '0')[:9])
    elif '.' in time_string:
        seconds_part, fractional_seconds_part = time_string.split('.')
        return int(seconds_part) * int(1e9) + int(fractional_seconds_part.ljust(9, '0')[:9])
    else:
        return int(time_string)

def convert_type(type, value, base=None):
    if type == 'string':
        return value
    elif type == 'int':
        return int(value)
    elif type == '+int':
        if base:
            return base + convert_type('int', value)
        else:
            return convert_type('int', value)
    elif type == 'float':
        return float(value)
    elif type == '+float':
        if base:
            return base + convert_type('float', value)
        else:
            return convert_type('float', value)
    elif type == 'string[1]':
        return [ value ]
    elif type == '+string[1]':
        if base:
            return list(base) + convert_type('string[1]', value)
        else:
            return convert_type('string[1]', value)
    elif type == 'auto':
        try:
            return int(value)
        # not an int, try the next type
        except Exception:  # nosec B110
            pass
        try:
            return float(value)
        # not a float, fall back to string
        except Exception:  # nosec B110
            pass
        return value
    else:
        raise Exception('Unknown type: ' + type)

def file_contains(haystack, needle):
    try:
        with open(haystack, 'r') as file:
            if needle in file.read():
                return True
    # an unreadable file counts as not containing the text
    except Exception:  # nosec B110
        pass
    return False

if __name__ == "__main__":
    main()
