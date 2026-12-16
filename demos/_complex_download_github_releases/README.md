# Demo "Download GitHub releases"
This script takes a github repository (hard-coded for demo purposes), and downloads the last 3 GitHub releases of version 1.x. It showcases context propgation (via netcat, curl, and wget) and auto-injection into inner commands (via xargs and parallel). Netcat is used for an initial head request to configure pagination, curl to make the inidivdual API requests, and wget for the actual downloads.
## Script
```bash
. otel.sh
repository=plengauer/Thoth
per_page=100
host=api.github.com
path="/repos/$repository/releases?per_page=$per_page"
url=https://"$host""$path"
# shellcheck disable=SC2059 # the format string is intentionally composed from variables
printf "HEAD $path HTTP/1.1\r\nConnection: close\r\nUser-Agent: ncat\r\nHost: $host\r\n\r\n" | ncat --ssl -i 3 --no-shutdown "$host" 443 | tr '[:upper:]' '[:lower:]' |
  grep '^link: ' | cut -d ' ' -f 2- | tr -d ' <>' | tr ',' '\n' |
  grep 'rel="last"' | cut -d ';' -f1 | cut -d '?' -f 2- | tr '&' '\n' |
  grep '^page=' | cut -d = -f 2 |
  xargs seq 1 | xargs -I '{}' curl --no-progress-meter --fail --retry 16 --retry-all-errors "$url"\&page={} |
  jq '.[].assets[].browser_download_url' -r | grep '.deb$' | grep '_1.' | head --lines=3 |
  xargs wget
```
## Trace Structure Overview
```bash
bash -e demo.sh
  printf HEAD /repos/plengauer/Thoth/releases?per_page=100 HTTP/1.1\r\nConnection: close\r\nUser-Agent: ncat\r\nHost: api.github.com\r\n\r\n
  ncat --ssl -i 3 --no-shutdown api.github.com 443
    send/receive
      HEAD
  tr [:upper:] [:lower:]
  grep ^link:
  cut -d   -f 2-
  tr -d  <>
  tr , \n
  grep rel="last"
  cut -d ; -f1
  cut -d ? -f 2-
  tr & \n
  grep ^page=
  cut -d = -f 2
  xargs seq 1
    seq 1 4
  head --lines=3
  xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}
    curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=1
      GET
    curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=2
      GET
    curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=3
      GET
    curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=4
      GET
  jq .[].assets[].browser_download_url -r
  grep .deb$
  grep _1.
  xargs wget
    wget https://github.com/plengauer/Thoth/releases/download/v1.13.7/opentelemetry-shell_1.13.7.deb https://github.com/plengauer/Thoth/releases/download/v1.13.6/opentelemetry-shell_1.13.6.deb https://github.com/plengauer/Thoth/releases/download/v1.13.5/opentelemetry-shell_1.13.5.deb
      GET
      GET
      GET
      GET
      GET
      GET
```
## Full Trace
```json
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "ae8b0c4c9458d2dc",
  "parent_span_id": "1579f10124673251",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189417934367488,
  "time_end": 1797189418967276288,
  "attributes": {
    "network.transport": "tcp",
    "network.protocol.name": "http",
    "network.protocol.version": "2",
    "network.peer.address": "140.82.114.6",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443,
    "url.full": "https://api.github.com:443/repos/plengauer/Thoth/releases?per_page=100&page=1",
    "url.path": "/repos/plengauer/Thoth/releases",
    "url.query": "per_page=100&page=1",
    "url.scheme": "https",
    "http.request.method": "GET",
    "http.request.header.host": [
      "api.github.com"
    ],
    "user_agent.original": "curl/8.18.0",
    "http.request.header.user-agent": [
      "curl/8.18.0"
    ],
    "http.request.header.accept": [
      "*/*"
    ],
    "http.request.header.traceparent": [
      "00-9827ac7b663bf4e02261fb22111aaebc-1579f10124673251-03"
    ],
    "http.response.status_code": 200,
    "http.response.header.date": [
      "Sun, 13 Dec 2026 19:16:58 GMT"
    ],
    "http.response.header.content-type": [
      "application/json; charset=utf-8"
    ],
    "http.response.header.cache-control": [
      "public, max-age=60, s-maxage=60"
    ],
    "http.response.header.vary": [
      "Accept,Accept-Encoding, Accept, X-Requested-With"
    ],
    "http.response.header.etag": [
      "W/\"c9089cc0fea889e5c29e696b3936619574f0d0bb1f7057ab03820c252332af6c\""
    ],
    "http.response.header.x-github-media-type": [
      "github.v3; format=json"
    ],
    "http.response.header.link": [
      "<https://api.github.com/repositories/692042935/releases?per_page=100&page=2>; rel=\"next\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=4>; rel=\"last\""
    ],
    "http.response.header.x-github-api-version-selected": [
      "2022-11-28"
    ],
    "http.response.header.access-control-expose-headers": [
      "ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset, Warning"
    ],
    "http.response.header.access-control-allow-origin": [
      "*"
    ],
    "http.response.header.strict-transport-security": [
      "max-age=31536000; includeSubdomains; preload"
    ],
    "http.response.header.x-frame-options": [
      "deny"
    ],
    "http.response.header.x-content-type-options": [
      "nosniff"
    ],
    "http.response.header.x-xss-protection": [
      "0"
    ],
    "http.response.header.referrer-policy": [
      "origin-when-cross-origin, strict-origin-when-cross-origin"
    ],
    "http.response.header.content-security-policy": [
      "default-src 'none'"
    ],
    "http.response.header.server": [
      "github.com"
    ],
    "http.response.header.accept-ranges": [
      "bytes"
    ],
    "http.response.header.x-ratelimit-limit": [
      "60"
    ],
    "http.response.header.x-ratelimit-remaining": [
      "55"
    ],
    "http.response.header.x-ratelimit-used": [
      "5"
    ],
    "http.response.header.x-ratelimit-resource": [
      "core"
    ],
    "http.response.header.x-ratelimit-reset": [
      "1797190952"
    ],
    "http.response.header.x-github-request-id": [
      "0C11:36A5D8:63B7E1:11828C8:6B1EEF29"
    ],
    "http.response.header.x-github-edge-region": [
      "iad"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 5788,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "771e3f809203f2da",
  "parent_span_id": "1a09ee4cf665bce9",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189419393396224,
  "time_end": 1797189420353533952,
  "attributes": {
    "network.transport": "tcp",
    "network.protocol.name": "http",
    "network.protocol.version": "2",
    "network.peer.address": "140.82.114.6",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443,
    "url.full": "https://api.github.com:443/repos/plengauer/Thoth/releases?per_page=100&page=2",
    "url.path": "/repos/plengauer/Thoth/releases",
    "url.query": "per_page=100&page=2",
    "url.scheme": "https",
    "http.request.method": "GET",
    "http.request.header.host": [
      "api.github.com"
    ],
    "user_agent.original": "curl/8.18.0",
    "http.request.header.user-agent": [
      "curl/8.18.0"
    ],
    "http.request.header.accept": [
      "*/*"
    ],
    "http.request.header.traceparent": [
      "00-9827ac7b663bf4e02261fb22111aaebc-1a09ee4cf665bce9-03"
    ],
    "http.response.status_code": 200,
    "http.response.header.date": [
      "Sun, 13 Dec 2026 19:16:59 GMT"
    ],
    "http.response.header.content-type": [
      "application/json; charset=utf-8"
    ],
    "http.response.header.cache-control": [
      "public, max-age=60, s-maxage=60"
    ],
    "http.response.header.vary": [
      "Accept,Accept-Encoding, Accept, X-Requested-With"
    ],
    "http.response.header.etag": [
      "W/\"86e7c588b53aacc239ad8b35006b5745a2bf717bbc436e14d45ef8b83d233c31\""
    ],
    "http.response.header.x-github-media-type": [
      "github.v3; format=json"
    ],
    "http.response.header.link": [
      "<https://api.github.com/repositories/692042935/releases?per_page=100&page=1>; rel=\"prev\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=3>; rel=\"next\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=4>; rel=\"last\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=1>; rel=\"first\""
    ],
    "http.response.header.x-github-api-version-selected": [
      "2022-11-28"
    ],
    "http.response.header.access-control-expose-headers": [
      "ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset, Warning"
    ],
    "http.response.header.access-control-allow-origin": [
      "*"
    ],
    "http.response.header.strict-transport-security": [
      "max-age=31536000; includeSubdomains; preload"
    ],
    "http.response.header.x-frame-options": [
      "deny"
    ],
    "http.response.header.x-content-type-options": [
      "nosniff"
    ],
    "http.response.header.x-xss-protection": [
      "0"
    ],
    "http.response.header.referrer-policy": [
      "origin-when-cross-origin, strict-origin-when-cross-origin"
    ],
    "http.response.header.content-security-policy": [
      "default-src 'none'"
    ],
    "http.response.header.server": [
      "github.com"
    ],
    "http.response.header.accept-ranges": [
      "bytes"
    ],
    "http.response.header.x-ratelimit-limit": [
      "60"
    ],
    "http.response.header.x-ratelimit-remaining": [
      "54"
    ],
    "http.response.header.x-ratelimit-used": [
      "6"
    ],
    "http.response.header.x-ratelimit-resource": [
      "core"
    ],
    "http.response.header.x-ratelimit-reset": [
      "1797190952"
    ],
    "http.response.header.x-github-request-id": [
      "0C12:3D8AF:2B745F5:7BF1A17:6B1EEF2B"
    ],
    "http.response.header.x-github-edge-region": [
      "iad"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 7437,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "7fab0afbd0acc3ce",
  "parent_span_id": "5ecbb050be910b04",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189420791984896,
  "time_end": 1797189421753344768,
  "attributes": {
    "network.transport": "tcp",
    "network.protocol.name": "http",
    "network.protocol.version": "2",
    "network.peer.address": "140.82.114.6",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443,
    "url.full": "https://api.github.com:443/repos/plengauer/Thoth/releases?per_page=100&page=3",
    "url.path": "/repos/plengauer/Thoth/releases",
    "url.query": "per_page=100&page=3",
    "url.scheme": "https",
    "http.request.method": "GET",
    "http.request.header.host": [
      "api.github.com"
    ],
    "user_agent.original": "curl/8.18.0",
    "http.request.header.user-agent": [
      "curl/8.18.0"
    ],
    "http.request.header.accept": [
      "*/*"
    ],
    "http.request.header.traceparent": [
      "00-9827ac7b663bf4e02261fb22111aaebc-5ecbb050be910b04-03"
    ],
    "http.response.status_code": 200,
    "http.response.header.date": [
      "Sun, 13 Dec 2026 19:17:01 GMT"
    ],
    "http.response.header.content-type": [
      "application/json; charset=utf-8"
    ],
    "http.response.header.cache-control": [
      "public, max-age=60, s-maxage=60"
    ],
    "http.response.header.vary": [
      "Accept,Accept-Encoding, Accept, X-Requested-With"
    ],
    "http.response.header.etag": [
      "W/\"a8e3390949d082fe851cfc7b09a04e0a09eb1b29c8c67dc28f2d0e931ff7d62b\""
    ],
    "http.response.header.x-github-media-type": [
      "github.v3; format=json"
    ],
    "http.response.header.link": [
      "<https://api.github.com/repositories/692042935/releases?per_page=100&page=2>; rel=\"prev\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=4>; rel=\"next\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=4>; rel=\"last\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=1>; rel=\"first\""
    ],
    "http.response.header.x-github-api-version-selected": [
      "2022-11-28"
    ],
    "http.response.header.access-control-expose-headers": [
      "ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset, Warning"
    ],
    "http.response.header.access-control-allow-origin": [
      "*"
    ],
    "http.response.header.strict-transport-security": [
      "max-age=31536000; includeSubdomains; preload"
    ],
    "http.response.header.x-frame-options": [
      "deny"
    ],
    "http.response.header.x-content-type-options": [
      "nosniff"
    ],
    "http.response.header.x-xss-protection": [
      "0"
    ],
    "http.response.header.referrer-policy": [
      "origin-when-cross-origin, strict-origin-when-cross-origin"
    ],
    "http.response.header.content-security-policy": [
      "default-src 'none'"
    ],
    "http.response.header.server": [
      "github.com"
    ],
    "http.response.header.accept-ranges": [
      "bytes"
    ],
    "http.response.header.x-ratelimit-limit": [
      "60"
    ],
    "http.response.header.x-ratelimit-remaining": [
      "53"
    ],
    "http.response.header.x-ratelimit-used": [
      "7"
    ],
    "http.response.header.x-ratelimit-resource": [
      "core"
    ],
    "http.response.header.x-ratelimit-reset": [
      "1797190952"
    ],
    "http.response.header.x-github-request-id": [
      "0C13:23BA23:25A78BD:6B26956:6B1EEF2C"
    ],
    "http.response.header.x-github-edge-region": [
      "iad"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 8427,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "3aebc2ba267e2afd",
  "parent_span_id": "f42e7b68d2183550",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189422169200128,
  "time_end": 1797189423132497152,
  "attributes": {
    "network.transport": "tcp",
    "network.protocol.name": "http",
    "network.protocol.version": "2",
    "network.peer.address": "140.82.114.6",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443,
    "url.full": "https://api.github.com:443/repos/plengauer/Thoth/releases?per_page=100&page=4",
    "url.path": "/repos/plengauer/Thoth/releases",
    "url.query": "per_page=100&page=4",
    "url.scheme": "https",
    "http.request.method": "GET",
    "http.request.header.host": [
      "api.github.com"
    ],
    "user_agent.original": "curl/8.18.0",
    "http.request.header.user-agent": [
      "curl/8.18.0"
    ],
    "http.request.header.accept": [
      "*/*"
    ],
    "http.request.header.traceparent": [
      "00-9827ac7b663bf4e02261fb22111aaebc-f42e7b68d2183550-03"
    ],
    "http.response.status_code": 200,
    "http.response.header.date": [
      "Sun, 13 Dec 2026 19:17:02 GMT"
    ],
    "http.response.header.content-type": [
      "application/json; charset=utf-8"
    ],
    "http.response.header.cache-control": [
      "public, max-age=60, s-maxage=60"
    ],
    "http.response.header.vary": [
      "Accept,Accept-Encoding, Accept, X-Requested-With"
    ],
    "http.response.header.etag": [
      "W/\"4394d39b2d4367c2eb1e0ca26f419eca1880c4ad065f1e722dee3991c4d81090\""
    ],
    "http.response.header.x-github-media-type": [
      "github.v3; format=json"
    ],
    "http.response.header.link": [
      "<https://api.github.com/repositories/692042935/releases?per_page=100&page=3>; rel=\"prev\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=1>; rel=\"first\""
    ],
    "http.response.header.x-github-api-version-selected": [
      "2022-11-28"
    ],
    "http.response.header.access-control-expose-headers": [
      "ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset, Warning"
    ],
    "http.response.header.access-control-allow-origin": [
      "*"
    ],
    "http.response.header.strict-transport-security": [
      "max-age=31536000; includeSubdomains; preload"
    ],
    "http.response.header.x-frame-options": [
      "deny"
    ],
    "http.response.header.x-content-type-options": [
      "nosniff"
    ],
    "http.response.header.x-xss-protection": [
      "0"
    ],
    "http.response.header.referrer-policy": [
      "origin-when-cross-origin, strict-origin-when-cross-origin"
    ],
    "http.response.header.content-security-policy": [
      "default-src 'none'"
    ],
    "http.response.header.server": [
      "github.com"
    ],
    "http.response.header.accept-ranges": [
      "bytes"
    ],
    "http.response.header.x-ratelimit-limit": [
      "60"
    ],
    "http.response.header.x-ratelimit-remaining": [
      "52"
    ],
    "http.response.header.x-ratelimit-used": [
      "8"
    ],
    "http.response.header.x-ratelimit-resource": [
      "core"
    ],
    "http.response.header.x-ratelimit-reset": [
      "1797190952"
    ],
    "http.response.header.x-github-request-id": [
      "0C14:2DA5E2:612638:1123A5F:6B1EEF2E"
    ],
    "http.response.header.x-github-edge-region": [
      "iad"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9421,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "c15fa61aca0131b9",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189423657775360,
  "time_end": 1797189424690262272,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "140.82.114.3",
    "network.peer.port": 443,
    "server.address": "github.com",
    "server.port": 443,
    "url.full": "https://github.com/plengauer/Thoth/releases/download/v1.13.7/opentelemetry-shell_1.13.7.deb",
    "url.path": "/plengauer/Thoth/releases/download/v1.13.7/opentelemetry-shell_1.13.7.deb",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 302
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "45a2cd5488bb70f2",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189423837324544,
  "time_end": 1797189424813889024,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "185.199.109.133",
    "network.peer.port": 443,
    "server.address": "release-assets.githubusercontent.com",
    "server.port": 443,
    "url.full": "https://release-assets.githubusercontent.com/github-production-release-asset/692042935/5544a935-3cf9-4f9b-b6ed-d668fd012e99?sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A57%3A49Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.7.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A57%3A41Z&ske=2026-12-13T19%3A57%3A49Z&sks=b&skv=2018-11-09&sig=y59dWlUf1ivOoNyaxOmklDH2jEZS8N0UYMvDNWGv8sk%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyMywibmJmIjoxNzk3MTg5NDIzLCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.bS-9LdJvukIdnjj5Ryb0bZLWtxjkU0nrcegoTm17xC0&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.7.deb&response-content-type=application%2Foctet-stream",
    "url.path": "/github-production-release-asset/692042935/5544a935-3cf9-4f9b-b6ed-d668fd012e99",
    "url.query": "sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A57%3A49Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.7.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A57%3A41Z&ske=2026-12-13T19%3A57%3A49Z&sks=b&skv=2018-11-09&sig=y59dWlUf1ivOoNyaxOmklDH2jEZS8N0UYMvDNWGv8sk%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyMywibmJmIjoxNzk3MTg5NDIzLCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.bS-9LdJvukIdnjj5Ryb0bZLWtxjkU0nrcegoTm17xC0&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.7.deb&response-content-type=application%2Foctet-stream",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 200,
    "http.response.header.content-type": [
      "application/octet-stream"
    ],
    "http.response.body.size": 7202,
    "http.response.header.content-length": [
      "7202"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "7faee3f777ad25e3",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189424799785472,
  "time_end": 1797189425026039040,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "140.82.114.3",
    "network.peer.port": 443,
    "server.address": "github.com",
    "server.port": 443,
    "url.full": "https://github.com/plengauer/Thoth/releases/download/v1.13.6/opentelemetry-shell_1.13.6.deb",
    "url.path": "/plengauer/Thoth/releases/download/v1.13.6/opentelemetry-shell_1.13.6.deb",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 302
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "291166e5b36b37ef",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189424970481920,
  "time_end": 1797189425214670592,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "185.199.109.133",
    "network.peer.port": 443,
    "server.address": "release-assets.githubusercontent.com",
    "server.port": 443,
    "url.full": "https://release-assets.githubusercontent.com/github-production-release-asset/692042935/e8091cbc-915a-4ba7-bca7-308817fe26c4?sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A51%3A25Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.6.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A51%3A18Z&ske=2026-12-13T19%3A51%3A25Z&sks=b&skv=2018-11-09&sig=PJ1lLzEAXjaQtk4vSAgDMnVFhM4Jf29XBnxdOWC%2BZtU%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyNCwibmJmIjoxNzk3MTg5NDI0LCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.-DpZLJ-GThpppXMccguK_WZ9rUkLJ5qJNwRmRJWJyrg&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.6.deb&response-content-type=application%2Foctet-stream",
    "url.path": "/github-production-release-asset/692042935/e8091cbc-915a-4ba7-bca7-308817fe26c4",
    "url.query": "sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A51%3A25Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.6.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A51%3A18Z&ske=2026-12-13T19%3A51%3A25Z&sks=b&skv=2018-11-09&sig=PJ1lLzEAXjaQtk4vSAgDMnVFhM4Jf29XBnxdOWC%2BZtU%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyNCwibmJmIjoxNzk3MTg5NDI0LCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.-DpZLJ-GThpppXMccguK_WZ9rUkLJ5qJNwRmRJWJyrg&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.6.deb&response-content-type=application%2Foctet-stream",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 200,
    "http.response.header.content-type": [
      "application/octet-stream"
    ],
    "http.response.body.size": 7184,
    "http.response.header.content-length": [
      "7184"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "8689d311f426cac7",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189425244138240,
  "time_end": 1797189426321768704,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "140.82.114.3",
    "network.peer.port": 443,
    "server.address": "github.com",
    "server.port": 443,
    "url.full": "https://github.com/plengauer/Thoth/releases/download/v1.13.5/opentelemetry-shell_1.13.5.deb",
    "url.path": "/plengauer/Thoth/releases/download/v1.13.5/opentelemetry-shell_1.13.5.deb",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 302
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "3cac7916d3c483a2",
  "parent_span_id": "04438d9f44991821",
  "name": "GET",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189425424033024,
  "time_end": 1797189426368111104,
  "attributes": {
    "network.protocol.name": "http",
    "network.transport": "tcp",
    "network.peer.address": "185.199.109.133",
    "network.peer.port": 443,
    "server.address": "release-assets.githubusercontent.com",
    "server.port": 443,
    "url.full": "https://release-assets.githubusercontent.com/github-production-release-asset/692042935/25d95ab9-56aa-4a77-8e84-d4947ecef0fc?sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A52%3A09Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.5.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A51%3A35Z&ske=2026-12-13T19%3A52%3A09Z&sks=b&skv=2018-11-09&sig=UjQzc8qNqUkSP12gxtJ9CNmmkDYcis43wxA21%2FQlXv4%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyNSwibmJmIjoxNzk3MTg5NDI1LCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.U7fSS7Fwoin7XL655pRAjKfu3UFgsUslM28f6LHXmZY&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.5.deb&response-content-type=application%2Foctet-stream",
    "url.path": "/github-production-release-asset/692042935/25d95ab9-56aa-4a77-8e84-d4947ecef0fc",
    "url.query": "sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-12-13T19%3A52%3A09Z&rscd=attachment%3B+filename%3Dopentelemetry-shell_1.13.5.deb&rsct=application%2Foctet-stream&skoid=96c2d410-5711-43a1-aedd-ab1947aa7ab0&sktid=398a6654-997b-47e9-b12b-9515b896b4de&skt=2026-12-13T18%3A51%3A35Z&ske=2026-12-13T19%3A52%3A09Z&sks=b&skv=2018-11-09&sig=UjQzc8qNqUkSP12gxtJ9CNmmkDYcis43wxA21%2FQlXv4%3D&jwt=eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJnaXRodWIuY29tIiwiYXVkIjoicmVsZWFzZS1hc3NldHMuZ2l0aHVidXNlcmNvbnRlbnQuY29tIiwia2V5Ijoia2V5MSIsImV4cCI6MTc5NzE4OTcyNSwibmJmIjoxNzk3MTg5NDI1LCJwYXRoIjoicmVsZWFzZWFzc2V0cHJvZHVjdGlvbi5ibG9iLmNvcmUud2luZG93cy5uZXQifQ.U7fSS7Fwoin7XL655pRAjKfu3UFgsUslM28f6LHXmZY&response-content-disposition=attachment%3B%20filename%3Dopentelemetry-shell_1.13.5.deb&response-content-type=application%2Foctet-stream",
    "url.scheme": "https",
    "user_agent.original": "wget",
    "http.request.method": "GET",
    "http.response.status_code": 200,
    "http.response.header.content-type": [
      "application/octet-stream"
    ],
    "http.response.body.size": 7176,
    "http.response.header.content-length": [
      "7176"
    ]
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "7f2f1aeda78a1883",
  "parent_span_id": "f9f4d5bb611765cb",
  "name": "HEAD",
  "kind": "CLIENT",
  "status": "UNSET",
  "time_start": 1797189415230028032,
  "time_end": 1797189416306187008,
  "attributes": {
    "network.transport": "tcp",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443,
    "network.protocol.name": "http",
    "network.protocol.version": "1.1",
    "url.full": "http://api.github.com:443/repos/plengauer/Thoth/releases?per_page=100",
    "url.path": "/repos/plengauer/Thoth/releases",
    "url.query": "per_page=100",
    "url.scheme": "http",
    "http.request.method": "HEAD",
    "http.request.body.size": 0,
    "user_agent.original": "netcat",
    "http.request.header.connection": [
      "close"
    ],
    "http.request.header.user-agent": [
      "ncat"
    ],
    "http.request.header.host": [
      "api.github.com"
    ],
    "http.response.status_code": 200,
    "http.response.header.date": [
      "Sun, 13 Dec 2026 19:16:55 GMT"
    ],
    "http.response.header.content-type": [
      "application/json; charset=utf-8"
    ],
    "http.response.header.cache-control": [
      "public, max-age=60, s-maxage=60"
    ],
    "http.response.header.vary": [
      "Accept,Accept-Encoding, Accept, X-Requested-With"
    ],
    "http.response.header.etag": [
      "W/\"ea152bcd5e97f2eff9740c266d8ba6634d107035b6803bdeb01ecfe3f554e276\""
    ],
    "http.response.header.x-github-media-type": [
      "github.v3; format=json"
    ],
    "http.response.header.link": [
      "<https://api.github.com/repositories/692042935/releases?per_page=100&page=2>; rel=\"next\", <https://api.github.com/repositories/692042935/releases?per_page=100&page=4>; rel=\"last\""
    ],
    "http.response.header.x-github-api-version-selected": [
      "2022-11-28"
    ],
    "http.response.header.access-control-expose-headers": [
      "ETag, Link, Location, Retry-After, X-GitHub-OTP, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Used, X-RateLimit-Resource, X-RateLimit-Reset, X-OAuth-Scopes, X-Accepted-OAuth-Scopes, X-Poll-Interval, X-GitHub-Media-Type, X-GitHub-SSO, X-GitHub-Request-Id, Deprecation, Sunset, Warning"
    ],
    "http.response.header.access-control-allow-origin": [
      "*"
    ],
    "http.response.header.strict-transport-security": [
      "max-age=31536000; includeSubdomains; preload"
    ],
    "http.response.header.x-frame-options": [
      "deny"
    ],
    "http.response.header.x-content-type-options": [
      "nosniff"
    ],
    "http.response.header.x-xss-protection": [
      "0"
    ],
    "http.response.header.referrer-policy": [
      "origin-when-cross-origin, strict-origin-when-cross-origin"
    ],
    "http.response.header.content-security-policy": [
      "default-src 'none'"
    ],
    "http.response.header.server": [
      "github.com"
    ],
    "http.response.header.accept-ranges": [
      "bytes"
    ],
    "http.response.header.x-ratelimit-limit": [
      "60"
    ],
    "http.response.header.x-ratelimit-remaining": [
      "56"
    ],
    "http.response.header.x-ratelimit-used": [
      "4"
    ],
    "http.response.header.x-ratelimit-resource": [
      "core"
    ],
    "http.response.header.x-ratelimit-reset": [
      "1797190952"
    ],
    "http.response.header.x-github-request-id": [
      "0C10:23A685:2AB2545:79B30D1:6B1EEF27"
    ],
    "http.response.header.x-github-edge-region": [
      "iad"
    ],
    "http.response.header.connection": [
      "close"
    ],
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
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "70889f5fcda3d813",
  "parent_span_id": null,
  "name": "bash -e demo.sh",
  "kind": "SERVER",
  "status": "UNSET",
  "time_start": 1797189414697885696,
  "time_end": 1797189426372791552,
  "attributes": {},
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "1579f10124673251",
  "parent_span_id": "e9db55ae2bbcc4d4",
  "name": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=1",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189417827573248,
  "time_end": 1797189419013450496,
  "attributes": {
    "shell.command_line": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=1",
    "shell.command": "curl",
    "shell.command.type": "file",
    "shell.command.name": "curl",
    "subprocess.executable.path": "/usr/bin/curl",
    "subprocess.executable.name": "curl",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 5788,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "1a09ee4cf665bce9",
  "parent_span_id": "e9db55ae2bbcc4d4",
  "name": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=2",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189419271587328,
  "time_end": 1797189420399920896,
  "attributes": {
    "shell.command_line": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=2",
    "shell.command": "curl",
    "shell.command.type": "file",
    "shell.command.name": "curl",
    "subprocess.executable.path": "/usr/bin/curl",
    "subprocess.executable.name": "curl",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 7437,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "5ecbb050be910b04",
  "parent_span_id": "e9db55ae2bbcc4d4",
  "name": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=3",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189420651247616,
  "time_end": 1797189421799247104,
  "attributes": {
    "shell.command_line": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=3",
    "shell.command": "curl",
    "shell.command.type": "file",
    "shell.command.name": "curl",
    "subprocess.executable.path": "/usr/bin/curl",
    "subprocess.executable.name": "curl",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 8427,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "f42e7b68d2183550",
  "parent_span_id": "e9db55ae2bbcc4d4",
  "name": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=4",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189422047965952,
  "time_end": 1797189423188288256,
  "attributes": {
    "shell.command_line": "curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page=4",
    "shell.command": "curl",
    "shell.command.type": "file",
    "shell.command.name": "curl",
    "subprocess.executable.path": "/usr/bin/curl",
    "subprocess.executable.name": "curl",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9421,
    "process.parent_pid": 4213,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "22ad794dbeb22bd6",
  "parent_span_id": "70889f5fcda3d813",
  "name": "cut -d   -f 2-",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414729697280,
  "time_end": 1797189416314156800,
  "attributes": {
    "shell.command_line": "cut -d   -f 2-",
    "shell.command": "cut",
    "shell.command.type": "file",
    "shell.command.name": "cut",
    "subprocess.executable.path": "/usr/bin/cut",
    "subprocess.executable.name": "cut",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 9
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "0f08a8444bf95e5a",
  "parent_span_id": "70889f5fcda3d813",
  "name": "cut -d ; -f1",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414740268800,
  "time_end": 1797189416319603456,
  "attributes": {
    "shell.command_line": "cut -d ; -f1",
    "shell.command": "cut",
    "shell.command.type": "file",
    "shell.command.name": "cut",
    "subprocess.executable.path": "/usr/bin/cut",
    "subprocess.executable.name": "cut",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 10
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "0bd7b7c6a06a2728",
  "parent_span_id": "70889f5fcda3d813",
  "name": "cut -d = -f 2",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414729884672,
  "time_end": 1797189416324705536,
  "attributes": {
    "shell.command_line": "cut -d = -f 2",
    "shell.command": "cut",
    "shell.command.type": "file",
    "shell.command.name": "cut",
    "subprocess.executable.path": "/usr/bin/cut",
    "subprocess.executable.name": "cut",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 11
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "ad1d04307311e5c8",
  "parent_span_id": "70889f5fcda3d813",
  "name": "cut -d ? -f 2-",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414739918336,
  "time_end": 1797189416320910848,
  "attributes": {
    "shell.command_line": "cut -d ? -f 2-",
    "shell.command": "cut",
    "shell.command.type": "file",
    "shell.command.name": "cut",
    "subprocess.executable.path": "/usr/bin/cut",
    "subprocess.executable.name": "cut",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 10
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "9686a965ffd8d826",
  "parent_span_id": "70889f5fcda3d813",
  "name": "grep .deb$",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414760875776,
  "time_end": 1797189423193597696,
  "attributes": {
    "shell.command_line": "grep .deb$",
    "shell.command": "grep",
    "shell.command.type": "file",
    "shell.command.name": "grep",
    "subprocess.executable.path": "/usr/bin/grep",
    "subprocess.executable.name": "grep",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 13
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "9c4fa4f417538e76",
  "parent_span_id": "70889f5fcda3d813",
  "name": "grep ^link:",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414726464000,
  "time_end": 1797189416312696320,
  "attributes": {
    "shell.command_line": "grep ^link:",
    "shell.command": "grep",
    "shell.command.type": "file",
    "shell.command.name": "grep",
    "subprocess.executable.path": "/usr/bin/grep",
    "subprocess.executable.name": "grep",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 9
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "63f2e9d7e761b2d5",
  "parent_span_id": "70889f5fcda3d813",
  "name": "grep ^page=",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414740040960,
  "time_end": 1797189416323336960,
  "attributes": {
    "shell.command_line": "grep ^page=",
    "shell.command": "grep",
    "shell.command.type": "file",
    "shell.command.name": "grep",
    "subprocess.executable.path": "/usr/bin/grep",
    "subprocess.executable.name": "grep",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 11
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "e126e9742b461f98",
  "parent_span_id": "70889f5fcda3d813",
  "name": "grep _1.",
  "kind": "INTERNAL",
  "status": "ERROR",
  "time_start": 1797189414744597760,
  "time_end": 1797189423196058624,
  "attributes": {
    "shell.command_line": "grep _1.",
    "shell.command": "grep",
    "shell.command.type": "file",
    "shell.command.name": "grep",
    "subprocess.executable.path": "/usr/bin/grep",
    "subprocess.executable.name": "grep",
    "shell.command.exit_code": 2,
    "code.filepath": "demo.sh",
    "code.lineno": 13
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "d523f77e0a4c6170",
  "parent_span_id": "70889f5fcda3d813",
  "name": "grep rel=\"last\"",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414731857920,
  "time_end": 1797189416318134528,
  "attributes": {
    "shell.command_line": "grep rel=\"last\"",
    "shell.command": "grep",
    "shell.command.type": "file",
    "shell.command.name": "grep",
    "subprocess.executable.path": "/usr/bin/grep",
    "subprocess.executable.name": "grep",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 10
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "f00f92d58dca721e",
  "parent_span_id": "70889f5fcda3d813",
  "name": "head --lines=3",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414760606720,
  "time_end": 1797189422678630656,
  "attributes": {
    "shell.command_line": "head --lines=3",
    "shell.command": "head",
    "shell.command.type": "file",
    "shell.command.name": "head",
    "subprocess.executable.path": "/usr/bin/head",
    "subprocess.executable.name": "head",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 13
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "1f2aba292e75a3b7",
  "parent_span_id": "70889f5fcda3d813",
  "name": "jq .[].assets[].browser_download_url -r",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414740493824,
  "time_end": 1797189423192475136,
  "attributes": {
    "shell.command_line": "jq .[].assets[].browser_download_url -r",
    "shell.command": "jq",
    "shell.command.type": "file",
    "shell.command.name": "jq",
    "subprocess.executable.path": "/usr/bin/jq",
    "subprocess.executable.name": "jq",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 13
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "d348960568b529ea",
  "parent_span_id": "70889f5fcda3d813",
  "name": "ncat --ssl -i 3 --no-shutdown api.github.com 443",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414726140928,
  "time_end": 1797189416310234368,
  "attributes": {
    "shell.command_line": "ncat --ssl -i 3 --no-shutdown api.github.com 443",
    "shell.command": "ncat",
    "shell.command.type": "file",
    "shell.command.name": "ncat",
    "subprocess.executable.path": "/usr/bin/ncat",
    "subprocess.executable.name": "ncat",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 8
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "f7766c4af4fefe0b",
  "parent_span_id": "70889f5fcda3d813",
  "name": "printf HEAD /repos/plengauer/Thoth/releases?per_page=100 HTTP/1.1\\r\\nConnection: close\\r\\nUser-Agent: ncat\\r\\nHost: api.github.com\\r\\n\\r\\n",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414726609408,
  "time_end": 1797189414786805760,
  "attributes": {
    "shell.command_line": "printf HEAD /repos/plengauer/Thoth/releases?per_page=100 HTTP/1.1\\r\\nConnection: close\\r\\nUser-Agent: ncat\\r\\nHost: api.github.com\\r\\n\\r\\n",
    "shell.command": "printf",
    "shell.command.type": "builtin",
    "shell.command.name": "printf",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 8
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "f9f4d5bb611765cb",
  "parent_span_id": "d348960568b529ea",
  "name": "send/receive",
  "kind": "PRODUCER",
  "status": "UNSET",
  "time_start": 1797189414830053632,
  "time_end": 1797189416306745600,
  "attributes": {
    "network.transport": "tcp",
    "network.peer.port": 443,
    "server.address": "api.github.com",
    "server.port": 443
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "eda93796382b18c6",
  "parent_span_id": "cc248768163ea351",
  "name": "seq 1 4",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189417062225664,
  "time_end": 1797189417076557312,
  "attributes": {
    "shell.command_line": "seq 1 4",
    "shell.command": "seq",
    "shell.command.type": "file",
    "shell.command.name": "seq",
    "subprocess.executable.path": "/usr/bin/seq",
    "subprocess.executable.name": "seq",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 5071,
    "process.parent_pid": 4195,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs seq 1",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "11d6197e4d0a4f35",
  "parent_span_id": "70889f5fcda3d813",
  "name": "tr & \\n",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414732591360,
  "time_end": 1797189416322233088,
  "attributes": {
    "shell.command_line": "tr & \\n",
    "shell.command": "tr",
    "shell.command.type": "file",
    "shell.command.name": "tr",
    "subprocess.executable.path": "/usr/bin/tr",
    "subprocess.executable.name": "tr",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 10
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "5a46830d97372689",
  "parent_span_id": "70889f5fcda3d813",
  "name": "tr , \\n",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414740369664,
  "time_end": 1797189416316914432,
  "attributes": {
    "shell.command_line": "tr , \\n",
    "shell.command": "tr",
    "shell.command.type": "file",
    "shell.command.name": "tr",
    "subprocess.executable.path": "/usr/bin/tr",
    "subprocess.executable.name": "tr",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 9
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "2a8ce21cd0857f61",
  "parent_span_id": "70889f5fcda3d813",
  "name": "tr -d  <>",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414740168704,
  "time_end": 1797189416315626240,
  "attributes": {
    "shell.command_line": "tr -d  <>",
    "shell.command": "tr",
    "shell.command.type": "file",
    "shell.command.name": "tr",
    "subprocess.executable.path": "/usr/bin/tr",
    "subprocess.executable.name": "tr",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 9
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "61047ad1ab863ee3",
  "parent_span_id": "70889f5fcda3d813",
  "name": "tr [:upper:] [:lower:]",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414730010624,
  "time_end": 1797189416311522304,
  "attributes": {
    "shell.command_line": "tr [:upper:] [:lower:]",
    "shell.command": "tr",
    "shell.command.type": "file",
    "shell.command.name": "tr",
    "subprocess.executable.path": "/usr/bin/tr",
    "subprocess.executable.name": "tr",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 8
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "04438d9f44991821",
  "parent_span_id": "19ef33728e44ca4b",
  "name": "wget https://github.com/plengauer/Thoth/releases/download/v1.13.7/opentelemetry-shell_1.13.7.deb https://github.com/plengauer/Thoth/releases/download/v1.13.6/opentelemetry-shell_1.13.6.deb https://github.com/plengauer/Thoth/releases/download/v1.13.5/opentelemetry-shell_1.13.5.deb",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189423492858112,
  "time_end": 1797189426369569280,
  "attributes": {
    "shell.command_line": "wget https://github.com/plengauer/Thoth/releases/download/v1.13.7/opentelemetry-shell_1.13.7.deb https://github.com/plengauer/Thoth/releases/download/v1.13.6/opentelemetry-shell_1.13.6.deb https://github.com/plengauer/Thoth/releases/download/v1.13.5/opentelemetry-shell_1.13.5.deb",
    "shell.command": "wget",
    "shell.command.type": "file",
    "shell.command.name": "wget",
    "subprocess.executable.path": "/usr/bin/wget",
    "subprocess.executable.name": "wget",
    "shell.command.exit_code": 0,
    "code.filepath": "/usr/bin/otel.sh",
    "code.lineno": 533,
    "code.function": "_otel_inject"
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 9969,
    "process.parent_pid": 4214,
    "process.executable.name": "bash",
    "process.executable.path": "/usr/bin/bash",
    "process.command_line": "xargs wget",
    "process.command": "xargs",
    "process.owner": "runner",
    "process.runtime.name": "bash",
    "process.runtime.description": "Bourne Again Shell",
    "process.runtime.version": "5.3-2ubuntu1",
    "process.runtime.options": "hBc",
    "service.name": "unknown_service"
  },
  "links": [],
  "events": []
}
{
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "e9db55ae2bbcc4d4",
  "parent_span_id": "70889f5fcda3d813",
  "name": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414739666432,
  "time_end": 1797189423190701824,
  "attributes": {
    "shell.command_line": "xargs -I {} curl --no-progress-meter --fail --retry 16 --retry-all-errors https://api.github.com/repos/plengauer/Thoth/releases?per_page=100&page={}",
    "shell.command": "xargs",
    "shell.command.type": "file",
    "shell.command.name": "xargs",
    "subprocess.executable.path": "/usr/bin/xargs",
    "subprocess.executable.name": "xargs",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 12
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "cc248768163ea351",
  "parent_span_id": "70889f5fcda3d813",
  "name": "xargs seq 1",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414741865984,
  "time_end": 1797189417078525696,
  "attributes": {
    "shell.command_line": "xargs seq 1",
    "shell.command": "xargs",
    "shell.command.type": "file",
    "shell.command.name": "xargs",
    "subprocess.executable.path": "/usr/bin/xargs",
    "subprocess.executable.name": "xargs",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 12
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
  "trace_id": "9827ac7b663bf4e02261fb22111aaebc",
  "span_id": "19ef33728e44ca4b",
  "parent_span_id": "70889f5fcda3d813",
  "name": "xargs wget",
  "kind": "INTERNAL",
  "status": "UNSET",
  "time_start": 1797189414761014272,
  "time_end": 1797189426371580160,
  "attributes": {
    "shell.command_line": "xargs wget",
    "shell.command": "xargs",
    "shell.command.type": "file",
    "shell.command.name": "xargs",
    "subprocess.executable.path": "/usr/bin/xargs",
    "subprocess.executable.name": "xargs",
    "shell.command.exit_code": 0,
    "code.filepath": "demo.sh",
    "code.lineno": 14
  },
  "resource_attributes": {
    "telemetry.sdk.language": "shell",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.version": "5.69.0",
    "azure.vm.scaleset.name": "",
    "azure.vm.sku": "",
    "cloud.platform": "azure_vm",
    "cloud.provider": "azure",
    "cloud.region": "southcentralus",
    "cloud.resource_id": "/subscriptions/14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/resourceGroups/azure-southcentralus-general-14fc494c-aa3d-4a84-8a02-5f2bf41fbb3f/providers/Microsoft.Compute/virtualMachines/FqWVxJzyE7mRQi",
    "host.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "host.name": "FqWVxJzyE7mRQi",
    "host.type": "Standard_D4ds_v5",
    "os.type": "linux",
    "os.version": "7.0.0-1020-azure",
    "service.instance.id": "45d4485f-bea3-4cce-9e7b-92b1c3bfabfa",
    "process.pid": 2940,
    "process.parent_pid": 2739,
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
