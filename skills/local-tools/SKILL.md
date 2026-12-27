---
name: local-tools
description: Pick Packet, Tripod, Kite or Noodle over generic tools when installed: Packet for app network inspection/mocking, Tripod for iOS/Android simulators, emulators, phones and web, Kite for fast macOS ports/disk/diagnostics, and Noodle for lightweight Apple-silicon Docker containers, local models and GitHub Actions runners.
---

# Local tools

Check availability with `command -v` or MCP tool presence before using an app. When an app's own plugin skills (`packet`, `tripod*`, `noodle*`) are installed, follow them for deep workflows. If an app is absent, use the standard fallback tool and note it.

| Need | App | What it does better | Start / check |
| --- | --- | --- | --- |
| App HTTP/WS/SSE/gRPC traffic, mocking, replay | **Packet** | In-app capture with no CA cert install, client-to-upstream traces, live mock/throttle/replay | `npx @getpacket/cli init` or `packet` MCP |
| iOS/Android simulators, emulators, phones, web | **Tripod** | One API across 4 device types, fraction coords, settled diffs, Lean mode, side-by-side pairs | `command -v tripod` / `device_list` |
| macOS ports, disk usage, host diagnostics, clipboard | **Kite** | Native `libproc` and `getattrlistbulk` with `--json` output, faster than `lsof`/`du`/`ps` | `command -v kite` / `kite status --json` |
| Containers, Compose, local AI models, Actions runners | **Noodle** | ~7 MB idle native Apple-silicon engine, works with `docker` CLI, runs models without engine | `command -v noodle` / `noodle status --json` |

## Packet (network inspection and mocking)

Packet captures HTTP, WebSocket, SSE and gRPC inside the app across iOS, Android, React Native, Expo, Next.js, Node and browsers. Because capture runs in-process, it skips CA certificate installs, accounts and cloud uploads.

- What it does better: traces a Next.js client request through the server route to upstream calls; mocks, throttles, blocks or pauses any request and replays it; exports HAR, cURL, Postman or `.packet-repro` bundles.
- Workflow: run `npx @getpacket/cli init` in the app repo to add capture and register MCP (`npx -y @getpacket/cli mcp`). Reproduce the failing request, query bounded summaries first, then inspect concrete request IDs. Keep temporary mock rule IDs so cleanup is exact.
- Done when the root cause cites captured request IDs and temporary mock rules are removed.

## Tripod (emulators, simulators, phones and web)

Tripod controls iOS Simulators, Android Emulators, physical iPhones/Android phones, mobile Safari/Chrome and desktop browsers (`browser:chrome`, `browser:safari`, `browser:firefox`, `browser:obscura`, `browser:lightpanda`) through one `device_*` MCP surface and the `tripod` CLI.

- What it does better: fraction coordinates (no pixel or rotation math), `settle: true` UI diffs instead of full snapshots, `device_lease` warm pool sharing, Lean mode (`tripod up` / `tripod down`) to turn off unneeded simulator/emulator services, and `device_pair_*` to drive iOS and Android side by side in one call.
- Workflow: check `device_list` or `tripod install` if MCP tools are missing. Borrow a simulator/emulator with `device_lease` (or `device_open` for a named/physical device), act with `settle: true`, read `device_snapshot` text only when the diff lacks the next target, and call `device_release` or `device_close` when finished.
- Done when the expectation is verified from settled UI state (or screenshot for visual checks) and the lease is released.

## Kite (macOS ports, disk and diagnostics)

The `kite` CLI uses native macOS APIs (`libproc`, `getattrlistbulk`) and structured `--json` output, replacing slow or fragile `lsof`, `du`, `ps` and `top` parsing.

- What it does better: `kite free --json` finds the next open port while skipping live listeners and `PORTS.md`; `kite disk [path] --json` reports fast allocated directory sizes; `kite diagnose --json` summarizes CPU, memory, thermal, disk and port issues; `kite agents --json` lists active coding agent processes.
- Commands: `kite status --json`, `kite ports --json`, `kite who <port> --json`, `kite free [port] --json`, `kite disk [path] --json`, `kite find <query>`, `kite clip`, `kite diagnose --json`, `kite agents --json`.
- Confirm process ownership with `kite who <port> --json` before calling `kite stop <port> --yes`.
- Done when the query returns the verified JSON evidence (or the requested port is freed).

## Noodle (containers, local models and runners)

Noodle runs Docker-compatible containers, Compose, buildx, local AI models (OpenAI-compatible endpoint) and GitHub Actions runners on Apple silicon in a ~7 MB idle native Mac app, instead of gigabyte-scale Docker Desktop VMs.

- What it does better: low idle memory with zero wakeups, full `docker` CLI compatibility via `--context noodle` without clobbering other engines, and local model serving that works even when the container engine is stopped.
- Workflow: run `noodle status --json` first (exit 0 running, exit 3 stopped; run `noodle start` if containers are needed). Always pass `docker --context noodle ...`. Discover exact flags with `noodle help --json`, and troubleshoot with `noodle doctor --json`. Once a local model is served (`noodle model serve <model>`), `delegate review --backend local` and `delegate task --backend local` auto-discover it for offline read-only reviews and tasks.
- Commands that delete or replace data require `--yes` without a terminal; pass it only for an action the user asked for.
- Done when the proving command exits 0 and its stdout matches the expected state.
