# Demo "Deep injection into a Java app"
This script uses a java app and configures opentelemetry to inject into the app and continue tracing.
## Script
```bash
export OTEL_SHELL_CONFIG_INJECT_DEEP=TRUE
. otel.sh
javac Main.java
java Main
rm Main.class
```
## Trace Structure Overview
```bash
bash -e demo.sh
  javac Main.java
  java Main
    GET
  rm Main.class
```
## Full Trace
```json
{
  "trace_id": "d0ddd470bcf6284aec1dde505fc3979d",
  "span_id": "2ce01ea0d787c110",
  "parent_span_id": "50b4411a506ac314",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797191677379128122,
  "time_end": 1797191677472580793,
  "attributes": {
    "url.full": "http://example.com",
    "http.request.method": "GET",
    "server.address": "example.com",
    "server.port": 80,
    "thread.id": 3,
    "thread.name": "main",
    "http.response.status_code": 200,
    "network.protocol.version": "1.1"
  },
  "resource_attributes": {
    "host.arch": "amd64",
    "host.name": "runnervm5g69j",
    "os.description": "Linux 7.0.0-1020-azure",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "process.command_args": [
      "/usr/lib/jvm/temurin-25-jdk-amd64/bin/java",
      "-javaagent:/usr/share/opentelemetry_shell/agent.instrumentation.java/opentelemetry-javaagent.jar",
      "-javaagent:/usr/share/opentelemetry_shell/agent.instrumentation.java/rootcontextagent.jar",
      "-javaagent:/usr/share/opentelemetry_shell/agent.instrumentation.java/subprocessinjectionagent.jar",
      "-javaagent:/usr/share/opentelemetry_shell/agent.instrumentation.java/gradlehttppropagationagent.jar",
      "Main"
    ],
    "process.executable.path": "/usr/lib/jvm/temurin-25-jdk-amd64/bin/java",
    "process.pid": 4244,
    "process.runtime.description": "Eclipse Adoptium OpenJDK 64-Bit Server VM 25.0.5.1+2-LTS",
    "process.runtime.name": "OpenJDK Runtime Environment",
    "process.runtime.version": "25.0.5.1+2-LTS",
    "service.instance.id": "e749a809-6bf9-4da4-a60b-260693bf4ed7",
    "service.name": "unknown_service:java",
    "telemetry.distro.name": "opentelemetry-java-instrumentation",
    "telemetry.distro.version": "2.34.0",
    "telemetry.sdk.language": "java",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "1.68.0"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "d0ddd470bcf6284aec1dde505fc3979d",
  "span_id": "4799d42484b2c33d",
  "parent_span_id": null,
  "name": "bash -e demo.sh",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797191671097268480,
  "time_end": 1797191677688587264,
  "attributes": {},
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "eastus2",
    "cloud.resource_id": "/subscriptions/22f55df5-7e3f-45f3-86af-4a611813fc64/resourceGroups/azure-eastus2-general-22f55df5-7e3f-45f3-86af-4a611813fc64/providers/Microsoft.Compute/virtualMachines/dEqjEuGdSwsGrK",
    "host.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "host.name": "dEqjEuGdSwsGrK",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "process.pid": 3380,
    "process.parent_pid": 2531,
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
  "trace_id": "d0ddd470bcf6284aec1dde505fc3979d",
  "span_id": "50b4411a506ac314",
  "parent_span_id": "4799d42484b2c33d",
  "name": "java Main",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797191672430347264,
  "time_end": 1797191677674713856,
  "attributes": {
    "shell.command_line": "java Main",
    "shell.command": "java",
    "shell.command.type": "file",
    "shell.command.name": "java",
    "subprocess.executable.path": "/usr/bin/java",
    "subprocess.executable.name": "java",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 4
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "eastus2",
    "cloud.resource_id": "/subscriptions/22f55df5-7e3f-45f3-86af-4a611813fc64/resourceGroups/azure-eastus2-general-22f55df5-7e3f-45f3-86af-4a611813fc64/providers/Microsoft.Compute/virtualMachines/dEqjEuGdSwsGrK",
    "host.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "host.name": "dEqjEuGdSwsGrK",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "process.pid": 3380,
    "process.parent_pid": 2531,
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
  "trace_id": "d0ddd470bcf6284aec1dde505fc3979d",
  "span_id": "96e4e081a5f343bb",
  "parent_span_id": "4799d42484b2c33d",
  "name": "javac Main.java",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797191671106780416,
  "time_end": 1797191672425420032,
  "attributes": {
    "shell.command_line": "javac Main.java",
    "shell.command": "javac",
    "shell.command.type": "file",
    "shell.command.name": "javac",
    "subprocess.executable.path": "/usr/bin/javac",
    "subprocess.executable.name": "javac",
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
    "cloud.region": "eastus2",
    "cloud.resource_id": "/subscriptions/22f55df5-7e3f-45f3-86af-4a611813fc64/resourceGroups/azure-eastus2-general-22f55df5-7e3f-45f3-86af-4a611813fc64/providers/Microsoft.Compute/virtualMachines/dEqjEuGdSwsGrK",
    "host.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "host.name": "dEqjEuGdSwsGrK",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "process.pid": 3380,
    "process.parent_pid": 2531,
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
  "trace_id": "d0ddd470bcf6284aec1dde505fc3979d",
  "span_id": "5ef06be81e955122",
  "parent_span_id": "4799d42484b2c33d",
  "name": "rm Main.class",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797191677680040704,
  "time_end": 1797191677688418560,
  "attributes": {
    "shell.command_line": "rm Main.class",
    "shell.command": "rm",
    "shell.command.type": "builtin",
    "shell.command.name": "rm",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 5
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "eastus2",
    "cloud.resource_id": "/subscriptions/22f55df5-7e3f-45f3-86af-4a611813fc64/resourceGroups/azure-eastus2-general-22f55df5-7e3f-45f3-86af-4a611813fc64/providers/Microsoft.Compute/virtualMachines/dEqjEuGdSwsGrK",
    "host.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "host.name": "dEqjEuGdSwsGrK",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "80543fb1-a085-4690-92f7-0b64b1a1195a",
    "process.pid": 3380,
    "process.parent_pid": 2531,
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
