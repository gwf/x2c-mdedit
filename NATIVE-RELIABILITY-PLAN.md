# Native MDEditor reliability workflow

Status: local collection and the settings repair are implemented. Automatic
agent delivery remains deferred.

## Evidence and immediate repair

The 2026-12-03 10:21:50 macOS report for process 82296 records SIGSEGV at
address zero. The main-thread stack runs through `strncpy`,
`x2cui__TextField_set`, `md_edit__MdEditor_draw`, and `MdApp_draw`.
The local report is `~/Library/Logs/DiagnosticReports/md-editor-2026-12-03-102153.ips`.

The settings Custom action passed an empty String to TextField.set. Both a
reduced program and the actual offscreen Custom menu click reproduced SIGSEGV.
The shared setter now converts the empty String to a C empty string before
strncpy. This clears the field without requiring caller workarounds. The fix
is submitted as x2c PR 769, dependent on the presentation APIs in PR 768.

## Development workflow

1. Build and archive an identifiable native development executable before launch.
   Record UX revision and dirty diff, compiler version, package identities,
   binary UUID, matching debug symbols, and generated C/source mappings.
   Preserve the executable and symbol files until its crash reports expire.
2. Launch through a development supervisor. Record PID, launch time, build
   identity, and bounded stdout/stderr. Normal exit creates no crash incident.
   A supervisor failure must not terminate the editor.
3. Record a small allowlist of semantic actions in a bounded local log: opening
   Settings, changing UI theme, document commands, and style requests.
   Record command names and state flags, not text input, clipboard data,
   filenames, full paths, document contents, or screenshots. Keep the logging
   outside crash signal handlers; an abrupt crash may lose the final event.
4. After abnormal termination, collect the matching macOS .ips by process,
   launch time, and binary identity. The OS may write it later, so use bounded
   retries. If unavailable, produce an explicitly incomplete incident rather
   than guessing. Keep the original report local and normalize identifying
   paths in the agent-facing summary.
5. Write one local incident directory containing a summary, matching crash
   report, build manifest, recent allowed actions, and captured diagnostics.
   Deduplicate by crash incident identifier. Bound retention by age and size;
   identify missing symbols or source artifacts explicitly.
6. Deferred: deliver the incident path to an agent through a separate integration.
   Collection alone does not notify a chat. A live development session can
   consume the supervisor event; unattended triage needs an explicitly
   configured agent runner or notification bridge. Agent analysis does not
   automatically authorize source edits, commits, or external issue publication.
7. Triage against the exact build, reproduce the semantic action, repair the
   owning component or shared package, and add a focused regression. Validate
   both native and browser consumers when the repair changes shared code.
   Record the regression test and fixed revision in the incident.

## Ownership and boundaries

Start with app-owned development tooling and semantic command logging.
Reuse macOS crash reports instead of installing custom signal handlers or
collecting process memory. No CUI window or close API changes are needed.

Put a capability in x2cui only when multiple hosts need the same behavior.
Shared-widget defects belong in x2cui/CUI; MDEditor navigation and settings
reproduction belongs in MDEditor. Crash recovery of unsaved documents is a
separate feature and is not provided by diagnostics.

Raw reports stay on this Mac. The first implementation should not upload
telemetry, create public issues, or start an unattended agent. Automatic agent
intake needs a settled destination and explicit choice about unattended
execution. A local incident collector can be implemented independently.

## Verification and design review

Use a disposable child fixture that crashes without opening user documents.
Verify late report arrival, missing report/symbols, normal exit, duplicate
reports, collector failure, and content exclusion. Inspect the generated
incident and verify that its binary UUID matches the archived symbols.
Do not crash the user's working editor to test the collector.

This separates collection, notification, and repair. It avoids an external
service requirement and keeps crash-time work in macOS rather than unsafe
application handlers. The remaining design choice is the automatic agent
intake mechanism. Diagnostic logs cannot guarantee exact reproduction.

## Implementation and verification - 2026-12-03

`make -C md-editor run` builds with native debug information and launches through
`tools/native-run.py`. A build-time receipt and source/generated-C snapshot
preserve source identity even after another target replaces intermediates.
Matching dSYM files are verified by UUID and archived before launch. Current
package differences are explicitly reported. Shared packages without line
information may still provide only function names in some stack frames.

The collector waits at most 15 seconds after abnormal exit for a matching
macOS report. Its default output is `builds/crashes`. Raw reports and bounded
diagnostics remain local; summary JSON and action logs contain no document
text or launch arguments. Finished collector-owned evidence expires after
30 days or under the 2 GiB storage limit, preserving active runs and the
current incident. Direct execution bypasses collection. Automatic agent
execution, upload, notification, and unsaved-buffer recovery remain absent.

Native component checks passed 85 checks, including Custom, after the
repair. Native and WebAssembly/Node model, component, input and document
checks passed. The shared package suite passed 46 tests and 210 assertions.
Collector checks passed 16 tests covering late/missing reports, identity,
normal and signal exits, deduplication, retention, symbol/source matching,
content exclusion, and collector failures that preserve the child process.

A real disposable Mach-O fixture crashed under the supervisor and produced a
matched incident with the original macOS report. This exposed Apple's spaced
timezone format, which is now covered by a regression. The fixture's mismatched
application receipt was correctly marked incomplete. Evidence is in
`builds/collector-live-final` and `builds/collector-tests.log`. The user's
working editor was not used as a crash fixture.

The semantic action list is intentionally small. Some component-internal
choices, including Custom before the draw returns, are not separately logged;
a crash can omit the final action. This does not affect collection of the
operating-system stack. A broader component diagnostics API is not introduced.

Fresh Chromium also opened Settings Custom successfully, with the style
name field visible and no runtime errors. Capture:
`builds/settings-browser-custom.png`. Matching repaired native and WASM
x2cui packages were installed at home after isolated validation.
