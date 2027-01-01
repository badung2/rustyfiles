# Argus task-manager bundle

Optional Windows x64 installers can include a separately executing build of
[Argus v0.10.1](https://github.com/Ray-lea/Argus/tree/f5dcdf717a2207e322218ed03a403c9b4dbb54e8).
No Argus code is linked into the file manager. The patch keeps the original
Argus license and notices, and applies only to the explicitly launched embedded
UI; normal Argus still works independently. The patch and corresponding Argus
source are **AGPL-3.0-or-later**. The copied staging and verification scripts
are **Apache-2.0**, with the [license](APACHE-2.0.txt) and
[original notice](MTT-NOTICE.txt) retained.

After approval to build, stage the Argus binary and its corresponding source
with `scripts/stage-argus.ps1 -OutputDirectory <bundle>` on Windows x64. Pass
the verified bundle's `binary_sha256` in `BD_EXPLORER_EMBEDDED_ARGUS_SHA256`
when compiling BD Explorer. Then run `scripts/add-argus-to-package.ps1` with
that same environment value, the verified bundle and a clean Windows app
package directory. Its `argus/` output must be included intact in the app's
distribution. Never ship merely the executable: the original license, notices
and exact corresponding modified source travel with it.

The app checks the digest compiled into the binary, not a user path or the
installed manifest. A build without that digest, or without the bundle, shows
an unavailable message instead of launching any external executable. Argus
starts only when the user opens the Task Manager sidebar item. One app-owned
guest is reused across windows and tab activation. Its child panel is parked
while a file tab is active or its host window closes; the guest stops when BD
Explorer actually exits. Embedded native top-level fade is disabled while
standalone Argus retains its own motion. macOS/Linux do not show the option.
