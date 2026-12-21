# Demo "Context Propagation with curl"
This script shows context propagation via HTTP from a client (curl) to a server (ncat).
## Script
```bash
otel4netcat_http ncat -l -c 'printf "HTTP/1.1 418 I'\''m a teapot\r\n\r\n"' 12345 & # fake http server
sleep 5
. otel.sh
curl http://127.0.0.1:12345
```
## Trace Structure Overview
```bash
send/receive
bash -e demo.sh
  curl http://127.0.0.1:12345
    GET
      GET
        printf HTTP/1.1 418 I'm a teapot
```
## Full Trace
```json
{
  "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
  "span_id": "aac561186a3452e7",
  "parent_span_id": "eebd525e046ae99c",
  "name": "GET",
  "kind": "CLIENT",
  "status": "ERROR",
  "time_start": 1797189293011221760,
  "time_end": 1797189293972926720,
  "attributes": {
    "network.transport": "tcp",
    "network.protocol.name": "http",
    "network.protocol.version": "1.1",
    "network.peer.address": "127.0.0.1",
    "network.peer.port": 12345,
    "server.address": "127.0.0.1",
    "server.port": 12345,
    "url.full": "http://127.0.0.1:12345/",
    "url.path": "/",
    "url.scheme": "http",
    "http.request.method": "GET",
    "http.request.header.host": [
      "127.0.0.1:12345"
    ],
    "user_agent.original": "curl/8.18.0",
    "http.request.header.user-agent": [
      "curl/8.18.0"
    ],
    "http.request.header.accept": [
      "*/*"
    ],
    "http.request.header.traceparent": [
      "00-47704dcf8cfd47b3248dce8e6d3d7cd2-eebd525e046ae99c-03"
    ],
    "http.response.status_code": 418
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
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 2853,
    "process.parent_pid": 2524,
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
  "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
  "span_id": "3691de24ca66ab48",
  "parent_span_id": "aac561186a3452e7",
  "name": "GET",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797189293724417280,
  "time_end": 1797189293911572992,
  "attributes": {
    "network.transport": "TCP",
    "network.peer.address": "127.0.0.1",
    "network.peer.port": 39540,
    "server.address": "127.0.0.1",
    "server.port": 12345,
    "client.address": "127.0.0.1",
    "client.port": 39540,
    "network.protocol.name": "http",
    "network.protocol.version": "1.1",
    "url.full": "http://:12345/",
    "url.path": "/",
    "url.scheme": "http",
    "http.request.method": "GET",
    "http.request.body.size": 0,
    "http.response.status_code": 418,
    "http.response.body.size": 0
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
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 3870,
    "process.parent_pid": 3869,
    "process.executable.name": "dash",
    "process.executable.path": "/usr/bin/dash",
    "process.command_line": "/bin/sh -e /usr/bin/otel4netcat_handler printf HTTP/1.1 418 I'm a teapot",
    "process.command": "/bin/sh",
    "process.owner": "runner",
    "process.runtime.name": "dash",
    "process.runtime.description": "Debian Almquist Shell",
    "process.runtime.version": "0.5.12-12ubuntu3",
    "process.runtime.options": "e",
    "service.name": "unknown_service"
  },
  "links": [
    {
      "trace_id": "7bff0d506048df444a6a7d13e71b51f1",
      "span_id": "7cd393bcb5db4da8",
      "attributes": {}
    }
  ],
  "events": []
}
{
  "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
  "span_id": "d934dff74586d964",
  "parent_span_id": null,
  "name": "bash -e demo.sh",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797189292957593088,
  "time_end": 1797189294014172160,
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
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 2853,
    "process.parent_pid": 2524,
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
  "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
  "span_id": "eebd525e046ae99c",
  "parent_span_id": "d934dff74586d964",
  "name": "curl http://127.0.0.1:12345",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189292967488256,
  "time_end": 1797189294013935360,
  "attributes": {
    "shell.command_line": "curl http://127.0.0.1:12345",
    "shell.command": "curl",
    "shell.command.type": "file",
    "shell.command.name": "curl",
    "subprocess.executable.path": "/usr/bin/curl",
    "subprocess.executable.name": "curl",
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
    "cloud.region": "centralus",
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 2853,
    "process.parent_pid": 2524,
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
  "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
  "span_id": "2a1a146497eb478f",
  "parent_span_id": "3691de24ca66ab48",
  "name": "printf HTTP/1.1 418 I'm a teapot",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189293738770688,
  "time_end": 1797189293751751424,
  "attributes": {
    "shell.command_line": "printf HTTP/1.1 418 I'm a teapot",
    "shell.command": "printf",
    "shell.command.type": "builtin",
    "shell.command.name": "printf",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel4netcat_handler"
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
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 3870,
    "process.parent_pid": 3869,
    "process.executable.name": "dash",
    "process.executable.path": "/usr/bin/dash",
    "process.command_line": "/bin/sh -e /usr/bin/otel4netcat_handler printf HTTP/1.1 418 I'm a teapot",
    "process.command": "/bin/sh",
    "process.owner": "runner",
    "process.runtime.name": "dash",
    "process.runtime.description": "Debian Almquist Shell",
    "process.runtime.version": "0.5.12-12ubuntu3",
    "process.runtime.options": "e",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "7bff0d506048df444a6a7d13e71b51f1",
  "span_id": "7cd393bcb5db4da8",
  "parent_span_id": null,
  "name": "send/receive",
  "kind": "CONSUMER",
  "status": "UNSET",
  "time_start": 1797189293563961344,
  "time_end": 1797189293915821568,
  "attributes": {
    "network.transport": "TCP",
    "network.peer.address": "127.0.0.1",
    "network.peer.port": 39540,
    "server.address": "127.0.0.1",
    "server.port": 12345,
    "client.address": "127.0.0.1",
    "client.port": 39540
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
    "cloud.resource_id": "/subscriptions/5dff88e7-dac6-4912-a8e0-10e9a1231362/resourceGroups/azure-centralus-general-5dff88e7-dac6-4912-a8e0-10e9a1231362/providers/Microsoft.Compute/virtualMachines/vX1HRj2FLVuZYH",
    "host.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "host.name": "vX1HRj2FLVuZYH",
    "host.type": "Standard_D4ads_v6",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "0a725c2b-4654-4d3c-b9da-4a732fd4234f",
    "process.pid": 3870,
    "process.parent_pid": 3869,
    "process.executable.name": "dash",
    "process.executable.path": "/usr/bin/dash",
    "process.command_line": "/bin/sh -e /usr/bin/otel4netcat_handler printf HTTP/1.1 418 I'm a teapot",
    "process.command": "/bin/sh",
    "process.owner": "runner",
    "process.runtime.name": "dash",
    "process.runtime.description": "Debian Almquist Shell",
    "process.runtime.version": "0.5.12-12ubuntu3",
    "process.runtime.options": "e",
    "service.name": "unknown_service"
  },
  "links": [
    {
      "trace_id": "47704dcf8cfd47b3248dce8e6d3d7cd2",
      "span_id": "3691de24ca66ab48",
      "attributes": {}
    }
  ],
  "events": []
}
```
