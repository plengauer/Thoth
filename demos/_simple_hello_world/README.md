# Demo "Hello world"
This is a script as easy as it gets, i.e., a simple hello world. It shows some very simple span with the default attributes.
## Script
```bash
. otel.sh
echo hello world
```
## Trace Structure Overview
```bash
bash -e demo.sh
  echo hello world
```
## Full Trace
```json
{
  "trace_id": "cf3262cb21171f1d16a493132fcf98c5",
  "span_id": "56ec7ca2d49a0e4f",
  "parent_span_id": null,
  "name": "bash -e demo.sh",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797191689627831808,
  "time_end": 1797191689648054528,
  "attributes": {},
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "westus2",
    "cloud.resource_id": "/subscriptions/aac8431c-26b6-4605-99c4-fd23a0a9443d/resourceGroups/azure-westus2-general-aac8431c-26b6-4605-99c4-fd23a0a9443d/providers/Microsoft.Compute/virtualMachines/yoHV5WKpAsdxDJ",
    "host.id": "1a935341-24da-4793-bbc1-71cfa771c7da",
    "host.name": "yoHV5WKpAsdxDJ",
    "host.type": "Standard_D4ads_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "1a935341-24da-4793-bbc1-71cfa771c7da",
    "process.pid": 3290,
    "process.parent_pid": 3184,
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
  "trace_id": "cf3262cb21171f1d16a493132fcf98c5",
  "span_id": "4652c624c9a59be0",
  "parent_span_id": "56ec7ca2d49a0e4f",
  "name": "echo hello world",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797191689638389760,
  "time_end": 1797191689647853312,
  "attributes": {
    "shell.command_line": "echo hello world",
    "shell.command": "echo",
    "shell.command.type": "builtin",
    "shell.command.name": "echo",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 2
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "westus2",
    "cloud.resource_id": "/subscriptions/aac8431c-26b6-4605-99c4-fd23a0a9443d/resourceGroups/azure-westus2-general-aac8431c-26b6-4605-99c4-fd23a0a9443d/providers/Microsoft.Compute/virtualMachines/yoHV5WKpAsdxDJ",
    "host.id": "1a935341-24da-4793-bbc1-71cfa771c7da",
    "host.name": "yoHV5WKpAsdxDJ",
    "host.type": "Standard_D4ads_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "1a935341-24da-4793-bbc1-71cfa771c7da",
    "process.pid": 3290,
    "process.parent_pid": 3184,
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
