# Demo "Deep injection into a Node.js app"
This script uses a node.js app and configures opentelemetry to inject into the app and continue tracing.
## Script
```bash
export OTEL_SHELL_CONFIG_INJECT_DEEP=TRUE
. otel.sh
node index.js
```
## Trace Structure Overview
```bash
bash -e demo.sh
  node index.js
    GET
```
## Full Trace
```json
{
  "trace_id": "398895d7bdaee0a11e267065d19a8dd4",
  "span_id": "e047c253c31bfb80",
  "parent_span_id": "ee6e2e6f0306e2b6",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797191637443000000,
  "time_end": 1797191637485075772,
  "attributes": {
    "http.request.method": "GET",
    "server.address": "example.com",
    "server.port": 80,
    "url.full": "http://example.com/",
    "http.response.status_code": 200,
    "network.peer.address": "104.20.23.154",
    "network.peer.port": 80,
    "network.protocol.version": "1.1"
  },
  "resource_attributes": {
    "process.pid": 7668,
    "process.executable.name": "node",
    "process.executable.path": "/usr/local/bin/node",
    "process.command_args": [
      "/usr/local/bin/node",
      "--require",
      "/usr/share/opentelemetry_shell/agent.instrumentation.node/24/deep.inject.js",
      "--require",
      "/usr/share/opentelemetry_shell/agent.instrumentation.node/24/deep.instrument.js",
      "/home/runner/work/Thoth/Thoth/demos/injection_deep_node/index.js"
    ],
    "process.runtime.version": "24.22.3",
    "process.runtime.name": "nodejs",
    "process.runtime.description": "Node.js",
    "process.command": "/home/runner/work/Thoth/Thoth/demos/injection_deep_node/index.js",
    "process.owner": "runner",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure.vm",
    "cloud.provider": "azure",
    "cloud.region": "centralus",
    "cloud.resource_id": "/subscriptions/554e1dcd-e08a-483e-b6d0-af79b7321f7c/resourceGroups/azure-centralus-general-554e1dcd-e08a-483e-b6d0-af79b7321f7c/providers/Microsoft.Compute/virtualMachines/lYhuRMin6xEjaa",
    "host.id": "94cac5cf-5b1a-498a-b304-f4e9576f9772",
    "host.name": "lYhuRMin6xEjaa",
    "host.type": "Standard_D4ds_v6",
    "os.version": "20261129.15.1",
    "service.name": "unknown_service:node",
    "telemetry.sdk.language": "nodejs",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "3.1.1"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "398895d7bdaee0a11e267065d19a8dd4",
  "span_id": "8171d8f928917310",
  "parent_span_id": null,
  "name": "bash -e demo.sh",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797191636558914304,
  "time_end": 1797191637523596544,
  "attributes": {},
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "centralus",
    "cloud.resource_id": "/subscriptions/554e1dcd-e08a-483e-b6d0-af79b7321f7c/resourceGroups/azure-centralus-general-554e1dcd-e08a-483e-b6d0-af79b7321f7c/providers/Microsoft.Compute/virtualMachines/lYhuRMin6xEjaa",
    "host.id": "94cac5cf-5b1a-498a-b304-f4e9576f9772",
    "host.name": "lYhuRMin6xEjaa",
    "host.type": "Standard_D4ds_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "94cac5cf-5b1a-498a-b304-f4e9576f9772",
    "process.pid": 6832,
    "process.parent_pid": 2570,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "bash -e demo.sh",
    "process.command": "bash",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "ehB",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "398895d7bdaee0a11e267065d19a8dd4",
  "span_id": "ee6e2e6f0306e2b6",
  "parent_span_id": "8171d8f928917310",
  "name": "node index.js",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797191636566010624,
  "time_end": 1797191637523399168,
  "attributes": {
    "shell.command_line": "node index.js",
    "shell.command": "node",
    "shell.command.type": "file",
    "shell.command.name": "node",
    "subprocess.executable.path": "/usr/local/bin/node",
    "subprocess.executable.name": "node",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 3
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "centralus",
    "cloud.resource_id": "/subscriptions/554e1dcd-e08a-483e-b6d0-af79b7321f7c/resourceGroups/azure-centralus-general-554e1dcd-e08a-483e-b6d0-af79b7321f7c/providers/Microsoft.Compute/virtualMachines/lYhuRMin6xEjaa",
    "host.id": "94cac5cf-5b1a-498a-b304-f4e9576f9772",
    "host.name": "lYhuRMin6xEjaa",
    "host.type": "Standard_D4ds_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "94cac5cf-5b1a-498a-b304-f4e9576f9772",
    "process.pid": 6832,
    "process.parent_pid": 2570,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "bash -e demo.sh",
    "process.command": "bash",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "ehB",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
```
