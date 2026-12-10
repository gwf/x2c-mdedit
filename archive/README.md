# Markdown editor experiments

The [editor README](../README.md) describes the current component. This directory
holds earlier input experiments and editor benchmarks.

- [Input scheduling](FEASIBILITY.md) and [conditional reconciliation](RECONCILIATION-PROTOTYPE.md) record the workloads, measured costs, and test limits.
- [Input-hook results](INPUT-HOOK-RESULT.md) and the [integration snapshot](PLAN.md) describe the isolated CUI 1.3.1 build. [The input-hook proposal](input-hook.patch) is the byte-identical patch that previously appeared at two paths.
- The [probe sources](probes/) include the original runners. The runners use the installed toolchain and write to `md-edit/builds/`.

The input-boundary probe exercises CUI's legacy input batching. Its one-batch
`A → Left → B` case produces `AB` and exits with status 1. That case is the
control for the ordered-delivery fix.

The [results directory](results/) contains unmodified copies of the available
trial data and paired summaries. The source-offset and block-source-offset
subdirectories preserve both typing workloads. The original prototype checkouts,
scripts, and build outputs remain in the ignored `md-edit/builds/` directories.
