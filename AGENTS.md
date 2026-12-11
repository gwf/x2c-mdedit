# Building and shipping MDEdit

Use `app-release.json` for the application identity, version, and download names.
Build the toolchain with `tools/build-toolchain` and set `X2C_HOME` to its install directory.
The Makefile uses that toolchain's `x2c-app-package` for native bundles, Debian packages, and web archives.
Use its `stage` command to prepare a tagged release for GitHub Pages.
The native updater reads the staged release record and verifies the download hash before installation.
Keep the `export-subst` attribute for `app-release.json` so tagged archives identify their Git commit.

When integrating an older branch, retain these Makefile targets and the manifest.
Make changes to shared packaging behavior in x2c. Keep app-specific build inputs here.
See [the release instructions](README.md#publish-the-hosted-editor) for the platform commands and staging procedure.
