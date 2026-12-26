---
name: ui-qa
description: Drive and verify real app UI on macOS, iOS Simulator, iPhone, Android and web, using Tripod for iOS, Android and web, and desktop drivers for Mac windows. Use for UI QA, "run the app and check it", tapping, typing, screenshots, accessibility reads.
---

# UI QA

One loop everywhere: resolve the exact target, read narrowly, act by element, verify the outcome. Honor a requested tool or interaction method. Shell is for builds, fixtures and logs only.

## Route first

| Target | Primary | Also | Reference |
| --- | --- | --- | --- |
| macOS app window | Cua Driver | agent-desktop (scoped AX), Peekaboo (annotated/cropped captures) | below, [peekaboo](references/macos-peekaboo.md) |
| iOS Simulator / iPhone | Tripod | agent-device, sim-use, AXe | [mobile](references/mobile.md) |
| Android emulator / device | Tripod | agent-device, sim-use | [mobile](references/mobile.md) |
| Web page | Tripod (`browser:chrome`, `browser:safari`, `browser:firefox`, `browser:obscura`, `browser:lightpanda`, or a phone's browser) | agent-browser, Playwright specs for repeatable E2E, chrome-devtools for traces | [web](references/web.md) |
| App network traffic | Packet (`@getpacket/cli` / Packet Studio MCP) | chrome-devtools (web-only) | [local-tools](../local-tools/SKILL.md) |
| Xcode build, run, test, debug | `xcodebuild` / `xcrun simctl` | `mobilebuildmcp` CLI if installed | project docs |

Check the chosen CLI with `command -v` on first use. macOS setup and permissions: [first-run setup](references/macos-setup.md).

## macOS: execute and prove

Define the visible outcome, then resolve the exact executable, PID, and window.

- With **Cua Driver**, keep one named `session` across CLI calls. Read narrowly with `query` and `include_screenshot:false`. Batch known actions using `run_steps` with readiness checks, result assertions, and one scoped `observe`. Reuse its evidence. For decisions between actions, use `run_script` with explicit time and call limits.
- With **agent-desktop**, use a compact window snapshot or scoped role/name `find`, `get`/`is` for targeted state checks, and `set-value` for fast text entry. For large trees, use `--skeleton --compact` then `--root`. Add `-i` when only interactive controls matter. Keep full qualified refs. Run `agent-desktop skills get desktop` for the version-matched guide.
- For later Cua reads, use `since:"latest"` with the same scope and fresh tokens. Narrow or expand an incomplete tree before using absence as evidence.

For UI acceptance, exercise the intended control and verify the result in app state or rendered output. Capture the target app's own window, never the full screen, so unrelated windows and chats stay out of screenshots. Inspect captured screenshots yourself before claiming visual acceptance (check alignment too: sibling buttons share top edge and height, no clipped text, error lines outside button rows), and show key screenshots to the user before committing visual updates, tagging, or releasing. For visual comparisons, match capture tool, window size, appearance, scale, and data. Skip AX for pixel-only checks and load only relevant evidence.

Keep one controller per desktop, run screenshot/QA passes in the foreground rather than hidden background loops, and default to background event delivery for Cua so windows do not steal focus. On a shared machine, isolate web runs with `agent-browser --session <name>` and wrap simulator/emulator boots or full E2E runs in `build-queue --solo` (use plain `build-queue` for builds and routine checks) when installed. Refresh stale handles in the same session. On a tool switch, resolve the target again. Ground coordinates in the acting tool's fresh capture. Inspect partial or uncertain effects before another input, and honor permissions and focus limits.

Read [hybrid flows](references/macos-hybrid.md) only for Cua batches, scripts, recovery, or measurement. For per-tool screenshot commands, read [capture recipes](references/macos-evidence.md#capture-recipes). Check unfamiliar options against the installed tool's help or schema.
