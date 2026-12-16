# WebSocket conformance with Autobahn

Run the core checks from the Vapor repository root.

```sh
swift run --package-path websocket-autobahn autobahn
```

The CLI is a standalone Swift package. It uses Swift Argument Parser for options and Swift Subprocess to build and run Development and control Docker. The [Autobahn Testsuite](https://github.com/crossbario/autobahn-testsuite) runs inside its own image. You need Swift 6.4 and a local Docker daemon. You don't need Python on the host. This branch currently expects the revised `swift-http-server` checkout beside Vapor.

The image is pinned to Autobahn 25.10.1 for Linux amd64. Enable amd64 emulation in Docker Desktop on Apple Silicon. On macOS the client uses `host.docker.internal`. On Linux run the CLI directly on the Docker host so the client can use host networking.

## Choosing cases

| Profile | Cases | Coverage |
| --- | ---: | --- |
| `core` (default) | 247 | Text and binary framing, Ping/Pong, reserved bits, opcodes, fragmentation, UTF-8 and closing handshakes |
| `limits` | 54 | Payloads up to 16 MiB, small writes, fragmented messages and repeated round trips |
| `compression` | 216 | Negotiation and use of the optional permessage-deflate extension |
| `full` | 517 | All three profiles, each with a fresh server, container and report |

Append a profile name to the command, or supply individual case IDs with `--cases`. Use `--skip-build` to reuse an up-to-date Development debug binary.

```sh
swift run --package-path websocket-autobahn autobahn full
swift run --package-path websocket-autobahn autobahn --skip-build --cases 1.1.1 6.4.1 7.1.1
```

The CLI starts Development on a temporary loopback port and checks that `/autobahn/echo` offers a WebSocket upgrade. The route requires the default `WebSockets` trait. It echoes text and binary messages unchanged, including empty messages and the text `close`. Autobahn opens a connection for each case, sends frames including deliberately malformed ones, then checks the replies and closing handshake.

## Reading results

Each run prints a fresh directory under `websocket-autobahn/reports/`. Open `index.html` for wire traces and expected and actual outcomes. The same directory contains `index.json`, the generated `fuzzingclient.json`, `development.log` and `autobahn.log`. The CLI stops the server and removes the container when the run finishes or you press Ctrl-C.

- The CLI checks both `behavior` and `behaviorClose`. A non-strict result is an allowed variation. An informational case records behaviour the protocol leaves open.
- Only `UNIMPLEMENTED` results for the optional compression groups 12 and 13 can count as skipped. Failed close checks always count as failures.
- A complete run with no failures exits with code 0. Failed cases return 1 and incomplete reports return 2. Runner errors also produce a nonzero exit. Review the expected counts in `Suite.swift` when changing the pinned image in `Runner.swift`.

If a report is incomplete, check the end of `autobahn.log` for a connection timeout. On Docker Desktop the client can lose its connection to the host between cases and still exit successfully. The CLI preserves the partial report and fails the run. Rerun the affected profile to get a fresh report.

The CLI's unit tests run without Docker.

```sh
swift test --package-path websocket-autobahn
```

## Local baseline

On an Apple Silicon Mac with Swift 6.4.4 and Docker Desktop, the CLI completed `full` in 42.1 seconds including an incremental Development build. A cold build and the first image download add time.

| Profile | Client runtime | Results |
| --- | ---: | --- |
| Core | 13.8 s | 233 OK, 11 non-strict, 3 informational, 0 failures |
| Limits | 16.5 s | 30 OK, 24 failures with close code 1009 |
| Compression | 2.9 s | 216 skipped |

The echo route keeps Vapor's default 1 MiB incoming message limit. The 24 cases in groups 9.1–9.4 that expect echoes of 4, 8 or 16 MiB fail, usually with close code 1009. Consequently `limits` and `full` exit with code 1. The current server declines compression.

## CI

Use `core` for pull requests that affect the WebSocket or HTTP server code. Upload `websocket-autobahn/reports/` on failure. Keep the Swift HTTP/2 and HTTP/3 Extended CONNECT tests because Autobahn exercises HTTP/1.1 Upgrade here. Run `full` manually or on a schedule to track changes in size limits and compression support.
