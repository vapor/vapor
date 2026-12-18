# WebSocket conformance with Autobahn

SwiftPM fetches [Swift HTTP Server’s `websocket-spike` branch](https://github.com/swift-server/swift-http-server/tree/websocket-spike) automatically. You only need the Vapor checkout and Swift 6.4 to try the examples.

## Try the examples

From the Vapor repository root, start Development with the default traits.

```sh
swift run Development --hostname 127.0.0.1 --port 8080
```

Connect with a WebSocket client to `ws://127.0.0.1:8080/ws`. After the greeting, send `hello` to receive `olleh`, then send `close` to end the session. For chat, open two connections to `ws://127.0.0.1:8080/chat`. Once both receive `ready`, send a message from either connection and look for it on both.

## Run Autobahn

With Docker running, run the core checks from the Vapor repository root. The CLI starts its own Development server.

```sh
swift run --package-path websocket-autobahn autobahn
```

The CLI is a standalone Swift package. It uses Swift Argument Parser for options and Swift Subprocess to build and run Development and control Docker. The [Autobahn Testsuite](https://github.com/crossbario/autobahn-testsuite) runs inside its own image. You need Swift 6.4 and a local Docker daemon. You don't need Python on the host.

The image is pinned to Autobahn 25.10.1 for Linux amd64. Enable amd64 emulation in Docker Desktop on Apple Silicon. On macOS the client uses `host.docker.internal`. On Linux run the CLI directly on the Docker host so the client can use host networking.

## Choosing cases

| Profile | Cases | Coverage |
| --- | ---: | --- |
| `core` (default) | 247 | Text and binary framing, Ping/Pong, reserved bits, opcodes, fragmentation, UTF-8 and closing handshakes |
| `limits` | 54 | Payloads up to 16 MiB, small writes, fragmented messages and repeated round trips |
| `compression` | 216 | Negotiation, fragmentation and echo with permessage-deflate |
| `full` | 517 | All three profiles, each with a fresh server, container and report |

Append a profile name to the command, or supply individual case IDs with `--cases`. Use `--skip-build` to reuse an up-to-date Development debug binary.

```sh
swift run --package-path websocket-autobahn autobahn full
swift run --package-path websocket-autobahn autobahn --skip-build --cases 1.1.1 6.4.1 7.1.1
```

The CLI starts Development on a temporary loopback port and checks that `/autobahn/echo` offers a WebSocket upgrade. The route requires the default `WebSockets` trait. It echoes text and binary messages unchanged, including empty messages and the text `close`. Autobahn opens a connection for each case, sends frames including deliberately malformed ones, then checks the replies and closing handshake.

The echo route also enables `perMessageDeflate` when the default `Compression` trait is present. It negotiates independent DEFLATE dictionaries for each message in both directions. Other WebSocket routes must opt in explicitly. HTTP response compression middleware is independent of this setting.

## Reading results

Each run prints a fresh directory under `websocket-autobahn/reports/`. Open `index.html` for wire traces and expected and actual outcomes. The same directory contains `index.json`, the generated `fuzzingclient.json`, `development.log` and `autobahn.log`. The CLI stops the server and removes the container when the run finishes or you press Ctrl-C.

- Both `behavior` and `behaviorClose` must be `OK` or `INFORMATIONAL`. Every other result, including `NON-STRICT` and `UNIMPLEMENTED`, fails the run. The CLI prints the case ID and both results for each failure.
- If the server declines compression, check that both `WebSockets` and `Compression` are enabled.
- A complete run with no failures exits with code 0. Failed cases return 1 and incomplete reports return 2. Runner errors also produce a nonzero exit. Review the expected counts in `Suite.swift` when changing the pinned image in `Runner.swift`.

If a report is incomplete, check the end of `autobahn.log` for a connection timeout. On Docker Desktop the client can lose its connection to the host between cases and still exit successfully. The CLI preserves the partial report and fails the run. Rerun the affected profile to get a fresh report.

The CLI's unit tests run without Docker.

```sh
swift test --package-path websocket-autobahn
```

## Local baseline

The timings below are from an Apple Silicon Mac with Swift 6.4.4 and Docker Desktop. A cold build and the first image download add time. Compression exchanges 216,000 messages and can take several minutes. The CLI allows an hour for a compression run.

| Profile | Client runtime | Results |
| --- | ---: | --- |
| Core | 11.6 s | 244 OK, 0 non-strict, 3 informational |
| Limits | 38.0 s | 54 OK |
| Compression | Several minutes | 216 OK |

The echo route raises both incoming and outgoing message limits to 16 MiB. The incoming limit applies to both compressed and inflated data. The outbound limit counts the original payload. The first frame can go straight to an idle writer, so the route leaves the pending queue at its default of 4 MiB. Other routes default to 1 MiB incoming messages and 4 MiB outgoing messages.

All routes use the same reader. It processes control frames while the route is busy, until the inbox holds eight messages or lacks space for another maximum-size message. The echo route awaits each send before asking for more input. On a peer Close or a protocol error, the reader allows up to 250 ms (capped by `closeTimeout`) for replies to earlier messages.

Autobahn 25.10.1 always labels three cases informational. In Swift HTTP Server, `WebSocketProtocolTests.orderedEcho` checks the corresponding frame order and close codes.

- **7.1.6** sends two text messages, a Close and a Ping. Vapor echoes the 256 KiB message and `Hello World!` in order, then sends Close 1000. The case's expected event list includes only `Hello World!`, so the report says the events differ. The wire log shows both echoes.
- **7.13.1 and 7.13.2** send invalid close codes 5000 and 65535. Vapor replies with Close 1002 (protocol error) in both cases.

## CI

The [Autobahn workflow](../.github/workflows/websocket-autobahn.yml) runs the CLI unit tests and all 517 cases on every non-draft pull request. New commits cancel the previous run for that PR. The log shows the duration of each profile. If the job fails, download the `websocket-autobahn-reports` artifact for the available HTML reports and logs.

Autobahn exercises HTTP/1.1 Upgrade. The Swift integration tests cover HTTP/2 and HTTP/3 Extended CONNECT.
