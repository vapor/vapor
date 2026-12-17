# WebSocket conformance with Autobahn

Run the core checks from the Vapor repository root.

```sh
swift run --package-path websocket-autobahn autobahn
```

The CLI is a standalone Swift package. It uses Swift Argument Parser for options and Swift Subprocess to build and run Development and control Docker. The [Autobahn Testsuite](https://github.com/crossbario/autobahn-testsuite) runs inside its own image. You need Swift 6.4 and a local Docker daemon. You don't need Python on the host. This spike uses a local `swift-http-server` checkout on `websocket-spike`. Adjust the path in Vapor's `Package.swift` if your checkout lives elsewhere.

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

- The CLI checks both `behavior` and `behaviorClose`. A non-strict result is an allowed variation. An informational case records behaviour the protocol leaves open.
- Failed close checks and `UNIMPLEMENTED` results count as failures. Check that both `WebSockets` and `Compression` are enabled if the server declines compression.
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

Only `/autobahn/echo` opts into 16 MiB incoming messages and a 16 MiB outbound buffer plus 10 bytes for the largest frame header. The incoming limit applies to both compressed and inflated data. Other routes keep the defaults of 1 MiB inbound and 4 MiB queued outbound.

The echo route uses the default sequential reads. It awaits each send before requesting the next message, so a later Close or malformed frame cannot interrupt an earlier reply. Keep iterating after each reply to process control frames.

For a send-only route, or to handle Ping and Close while the route is busy, set `configuration.readAhead = true` before passing the configuration to `app.webSocket`. The reader pauses when its eight-message queue fills. With read-ahead enabled, a peer Close or protocol error can prevent a reply to an earlier message.

Autobahn 25.10.1 always labels three cases informational. The Swift test `WebSocketTests.orderedEcho` checks the corresponding frame order and close codes.

- **7.1.6** sends two text messages, a Close and a Ping. Vapor echoes the 256 KiB message and `Hello World!` in order, then sends Close 1000. The case's expected event list includes only `Hello World!`, so the report says the events differ. The wire log shows both echoes.
- **7.13.1 and 7.13.2** send invalid close codes 5000 and 65535. Vapor replies with Close 1002 (protocol error) in both cases.

## CI

Use `core` for pull requests that affect the WebSocket or HTTP server code. Upload `websocket-autobahn/reports/` on failure. Keep the Swift HTTP/2 and HTTP/3 Extended CONNECT tests because Autobahn exercises HTTP/1.1 Upgrade here. Run `full` manually or on a schedule to check large messages and compression support.
