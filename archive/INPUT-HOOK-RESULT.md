# Input hook: tested isolated result

The patch was applied, compiled, and tested in isolation on 2026-11-13.
**The native ordering regression passes when the hook captures and replays input.**
The installed package is unchanged.

## Before and after

| Native Cocoa responder test | `A → Left → B` in one batch | Result |
| --- | --- | --- |
| Unpatched isolated library | `AB` | Original failure reproduced |
| Patched library, hook disabled | `AB` | Original behavior preserved |
| Patched library, observing without consumption | `AB` | Original behavior preserved |
| Patched library, capture and ordered replay | `BA` | Regression fixed on this path |

All six capture/replay editing cases pass through the Cocoa responder. The same
six cases pass offscreen. Each suite also checks the captured event sequence.
Controls cover the distinct `Left → AB` sequence, split delivery, and `é中🙂`.

Fifteen additional hook-contract checks pass. They cover copied text lifetime,
individual repeats and modifiers, consumption, pointer/scroll/focus events,
false-callback passthrough, 1,024-byte text capture before the legacy buffer
limit, and held-key/button cleanup after replayed focus loss.

This validates the hook **plus application-owned capture/replay**. Installing the
hook without consuming/replaying events does not change existing editor order.
The hook has not been integrated into the interactive Markdown editor.

## Isolation and provenance

Source and binaries are under `builds/input-hook-isolated/`. The original local
CUI 1.3.1 archive was verified against the installed dependency's SHA-256.
Separate pristine and patched source copies were extracted; nothing was downloaded.
The proposed patch applied without changes. Exactly three source files differ:

- `include/cui/cui.h`
- `src/cui_internal.h`
- `src/cui_core.c`

Both libraries were compiled with the installed x2c driver and the package's
Objective-C/ARC, `-D_DARWIN_C_SOURCE`, and `-O2` compilation settings. The native
test executables link their respective isolated `libcui.a`, the installed x2c
runtime, and macOS system frameworks. They do not link the installed CUI archive
or the rejected rich-text extension.

These copies use the pinned upstream base plus the input patch. The installed
package's additional table-row and focusable-canvas patch bodies were not
available in its bundle and were not reconstructed. This is an input-hook test
build, not a rebuilt complete x2cui distribution.

All 33 installed x2cui files were hashed before and after. Paths and hashes match.
`builds/input-hook-isolated/verification.json` records this check, source changes,
patch/archive hashes, binary hashes, and process exit codes.

## Run the compiled tests

From the project root:

```sh
md-edit/builds/input-hook-isolated/patched/regression --native
md-edit/builds/input-hook-isolated/patched/regression
md-edit/builds/input-hook-isolated/patched/regression --contracts
```

All three commands exit 0. Each native editing suite opens and closes hidden
windows. It does not replace or relaunch the MD Edit application.

The baseline and compatibility controls intentionally exit 1 on their ordering
assertion:

```sh
md-edit/builds/input-hook-isolated/baseline/regression --native
md-edit/builds/input-hook-isolated/patched/regression --native --off
md-edit/builds/input-hook-isolated/patched/regression --native --observe
```

Logs are in `builds/input-hook-isolated/`: `patched-native-capture.log`,
`patched-offscreen-capture.log`, `patched-contracts.log`, and the three matching
baseline/control logs. Each build directory retains `build.log` and
`test-build.log`. The test source is `probes/input-hook-check.x`.

## Boundaries of the result

The native test calls Cocoa's public responder methods on a hidden window. It
exercises the installed-style backend path through `keyDown:`, `keyUp:`, and
`insertText:replacementRange:`. It does not test physical keyboard delivery,
OS queue timing, focus acquisition, or IME composition.

The existing legacy text-buffer size limit still applies to replay. The long-text
check verifies capture, not replay of one oversized text event. General focus
ownership, custom styled layout, and a complete WYSIWYG editor remain untested.
Those limits do not change the tested result: the input hook compiles, captures
native responder events in order, and enables correct ordered replay.
