This CLI runs the [Autobahn Testsuite](https://github.com/crossbario/autobahn-testsuite) against Vapor’s Development WebSocket server.

Start Docker, then run `swift run --package-path websocket-autobahn autobahn` from the Vapor repository root.

- Append `core` (default), `limits`, `compression` or `full` (all three).
- Use `--cases 1.1.1 6.4.1` instead of a profile to run specific cases.
- Add `--skip-build` to reuse the existing Development debug build.
- Use `-h` or `--help` to show usage.
