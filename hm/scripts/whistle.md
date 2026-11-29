# Whistle dictation

`hm/voxtype.nix` defaults to a local Vulkan Whisper trial. The manual Whistle
backend uses a local OpenAI-compatible adapter on `127.0.0.1:8178`. `hm/whistle-package.nix` pins the Needle 3.1.0 Linux x86-64
library and the 16.9 MB Whistle model by revision and SHA-256. No Python packages
or model downloads are needed at runtime.

Audio stays in memory. The adapter does not save recordings or log transcripts.
Voxtype itself still logs transcripts, as it did before. Needle telemetry is
disabled, and the service denies non-loopback IP traffic through systemd.

## Try it

Use Ctrl+Space to start recording and again to stop. Voxtype pastes with
Shift+Insert into the focused application and reports status through Waybar.
The transcript remains on the clipboard. Clipboard fallback is enabled.

Try a short sentence, technical vocabulary such as NixOS and Hyprland, and a
recording over 30 seconds. The model's accuracy on your microphone has not been
established by the public-sample tests.

Switch the daemon without changing the Nix configuration:

```sh
voxtype-backend whisper
voxtype-backend whistle
```

The helper stores the choice in `${XDG_STATE_HOME:-$HOME/.local/state}/voxtype/backend`
and restarts Voxtype. Do not switch while recording. Whisper uses the pinned
local `large-v3-turbo` q5_0 model on Vulkan. Whistle is a manual alternative,
not an automatic retry after a Vulkan failure. File transcription defaults to
local Whisper independently of the daemon's persisted choice; use
`voxtype --whisper-mode remote transcribe clip.wav` for a Whistle comparison.

During the initial targeted deployment, the helper is available at
`~/.local/bin/voxtype-backend`. A normal Home Manager activation installs it into
the managed package path.

## Long audio

Voxtype retains its 60-second recording limit. The adapter accepts mono 16 kHz
PCM16 WAV, rejects malformed or oversized input, and uses 28-second windows with
a two-second overlap. It merges matching words at the boundary, ignoring case
and punctuation, with a maximum of 12 words. If the words do not match, it keeps
both passages rather than dropping uncertain speech. Long dictation can therefore
contain duplicated boundary words. It does not send more than 28 seconds to one
Whistle call and does not truncate the recording to 30 seconds.

Keyword hints are not enabled in this version. Supported language codes are
`en`, `de`, `fr`, `es`, `it`, `nl`, `pl`, and `auto`. Translation is not supported.

## Check it

```sh
python3 hm/scripts/test-whistle-server.py
systemctl --user status whistle voxtype
curl --fail http://127.0.0.1:8178/health
voxtype transcribe clip.wav
journalctl --user -u whistle -n 20
```

Local smoke tests on the Ryzen 7 9700X:

- Public 11-second JFK clip through Voxtype and HTTP: about 0.45 to 0.48 seconds.
- 60-second clip made from five JFK repetitions with silence: about 2.5 seconds,
  three model calls, all five repetitions retained.
- Silent audio returned empty text; invalid audio returned HTTP 400.
- Both backend-switch commands worked during the initial deployment.
  The later Vulkan trial leaves the daemon on Whisper.

These are functional and timing tests, not an accuracy benchmark on normal dictation.
The microphone-to-focused-application test is left for the user.

## Initial deployment

Only the Voxtype config, its user service, the new Whistle user service, and the
helper were installed. The full NixOS system and unrelated Home Manager settings
were not activated. The generation is retained by a GC root at
`~/.local/state/voxtype/whistle-generation`. Original config and unit symlinks
are kept in `~/.local/state/voxtype/whistle-backup/`.

For a complete rollback before applying this module through Home Manager:

```sh
voxtype record cancel
systemctl --user stop voxtype whistle
cp -P --remove-destination ~/.local/state/voxtype/whistle-backup/config.toml ~/.config/voxtype/config.toml
cp -P --remove-destination ~/.local/state/voxtype/whistle-backup/voxtype.service ~/.config/systemd/user/voxtype.service
systemctl --user disable whistle
rm ~/.config/systemd/user/whistle.service ~/.local/bin/voxtype-backend
systemctl --user daemon-reload
systemctl --user start voxtype
```

Revert the Whistle module changes as well if the next declarative activation
should continue using only Whisper.

## Vulkan + paste trial (2026-10-08)

`pkgs/voxtype.nix` uses `overrideAttrs` on the pinned Voxtype 1.1.0 package.
It enables `gpu-vulkan`, adds shaderc/glslc and Vulkan headers/loader, and wraps
the runtime loader. `GGML_VK_VISIBLE_DEVICES=0` and `whisper.gpu_device=0` select
the RX 9060 XT. This index was checked with `vulkaninfo --summary`: GPU0 was
`AMD Radeon RX 9060 XT (RADV GFX1200)`, GPU1 was the integrated Radeon, and GPU2
was llvmpipe. Recheck enumeration before using this package on another host.

The large-v3-turbo q5_0 model is pinned to Hugging Face revision
`98aa99a0a9db05ae2342309f5096248665f7cba3` and SHA-256
`394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2`.
The download is 574,041,195 bytes. Configuration keys were checked against the
exact 1.1.0 `WhisperConfig` and `OutputConfig` source. English, eight threads,
resident loading, no GPU isolation, no flash attention, no context-window
optimization, and no eager processing form the baseline. No LLM postprocessing
or source patch is enabled. The recording cap remains 60 seconds.

The service's startup check requires observed Vulkan acceleration and the RX
9060 XT in the current daemon's journal. It fails startup rather than accepting
a CPU-only daemon. Automatic restart is disabled for this trial so failure is
visible. The manual Whistle choice bypasses the Vulkan startup check.

Only the Voxtype config/unit/helper, backend state, and the two Voxtype fields
in the existing Waybar config were installed. No full NixOS switch or Home
Manager activation was run. The Vulkan package was added to the existing user
Nix profile as the `voxtype` element, so a new CLI lookup uses
`~/.nix-profile/bin/voxtype`. The daemon uses the same package by absolute path.
The existing Waybar status process still used the original binary after SIGUSR2;
it only reads compatible status data. Its next normal restart reads the updated
config. Its click command and the Hyprland toggle only send the existing record
protocol. Paste compatibility in actual applications remains a user test.

GC roots and backups:

- `~/.local/state/voxtype/vulkan-generation`: targeted package/config/unit/helper.
- `~/.local/state/voxtype/vulkan-backup`: original config/unit/helper/Waybar and Whistle state.
- `~/.local/state/voxtype/vulkan-live-backup.json`: exact original symlink targets and state.
- `~/.local/state/voxtype/vulkan-waybar`: original bar config with only Voxtype fields changed.
- `~/.local/state/voxtype/vulkan-fixture`: fixed-hash public JFK WAV from whisper.cpp v1.7.6.
- `~/.local/state/voxtype/vulkan-fixture-test.log`: two fixture runs with stdout/stderr and wall time.

Checks performed:

```sh
vulkaninfo --summary
voxtype info accel --json
systemctl --user is-active voxtype whistle
curl --fail http://127.0.0.1:8178/health
voxtype --config ~/.config/voxtype/config.toml transcribe ~/.local/state/voxtype/vulkan-fixture
git diff --check
```

The targeted Nix build passed, including shellcheck for the startup helper.
The live daemon logged `Output mode: Paste`, model preloading, RX 9060 XT,
`Vulkan0 total size = 573.40 MB`, and model load in 0.36 seconds. `info accel`
reported `state=gpu`, `backend=vulkan`. The 11-second JFK fixture returned the
expected sentence, with explicit `using Vulkan0 backend` logs. Initial inference
was 3.16 seconds; repeats were 2.84 and 2.79 seconds, with wall times 3.104 and
3.034 seconds. Each file command creates a separate transcriber; these are
repeat runs, not measurements of the resident daemon's warm latency. No microphone
recording or application paste was performed.

Known warnings remain: the unrelated Quickshell OSD cannot find `shell.qml`,
and the configured Silero VAD model is absent, so Voxtype continues without VAD.
Neither was repaired in this trial. RADV reports its existing non-conformance
warning. The successful fixture is not a microphone accuracy benchmark.

### Trial rollback

Wait until `voxtype status` reports `idle`. These commands restore the exact
pre-trial live symlink targets and persisted backend choice. They do not cancel
an active recording or stop the preserved Whistle service.

```sh
test "$(voxtype status)" = idle || exit 1
systemctl --user stop voxtype
python3 - <<'PY'
import json
import os
from pathlib import Path
home = Path.home()
state = home / '.local/state/voxtype'
backup = json.loads((state / 'vulkan-live-backup.json').read_text())
for name, target in backup.items():
    if name == 'backend_state':
        continue
    path = home / name
    temporary = path.with_name(path.name + '.rollback')
    os.symlink(target, temporary)
    os.replace(temporary, path)
(state / 'backend').write_text(backup['backend_state'])
PY
nix profile remove voxtype
systemctl --user daemon-reload
systemctl --user start voxtype
pkill -USR2 -x waybar
```

Keep the GC roots until rollback is complete. The repository changes must also
be reverted selectively before a later declarative activation if the trial is
not wanted. Do not revert unrelated lockfile or user changes.

## Whisper speed iteration (2026-10-08)

This iteration keeps the pinned q5_0 model, English, eight threads, resident
loading, discrete GPU0, no GPU isolation, and no context shrinking. It enables
`flash_attention = true`. `pkgs/voxtype-whisper.patch` adds
`set_no_timestamps(true)` to both normal and exceptional retry parameters. It
also moves the unused preliminary state allocation into the constrained-language
branch. Fixed English now allocates one inference state instead of two. Automatic
language detection and the beam-search retry remain available. The patch does
not change temperature fallback, transcript filters, or retry conditions.

`pre_type_delay_ms = 5` replaces the default 100 ms pre-paste pause. The exact
source (`src/output/paste.rs:852-859`) treats zero as a 100 ms fallback, so zero
would not remove the pause. Clipboard restoration remains disabled; its dormant
200 ms setting adds no wait. Actual clipboard availability and application paste
with the shorter delay still need a consented user test.

### Measurements

All runs use the same public 11-second JFK WAV and the same model on RX 9060 XT
RADV. These are inference measurements, not microphone-to-paste measurements.
The first six flash trials completed, but the script parsed stderr while the
Rust logger wrote stdout. Their raw logs remain. The corrected repeat and final
comparisons below parsed both streams and passed transcript assertions.

| Test | Baseline | Candidate | Result |
| --- | ---: | ---: | --- |
| Stock package, flash off/on, 3 processes per setting | 2.71 s | 1.20 s | 55.7% lower median inference |
| Original package/config vs final package/config, 3 processes each, alternating order | 2.78 s | 1.04 s | 62.6% lower median inference |
| Same final comparison, process wall time | 2.983 s | 1.265 s | 57.6% lower median wall time |
| Warm-context harness, flash off/on, timestamp tokens allowed, 4 calls each | 2.501 s | 1.004 s | 59.9% lower median full-call time |
| Patched production transcriber, one model load and 5 file calls, flash off/on | 2.574 s | 1.000 s | 61.2% lower median inference |

Final baseline inference runs were 2.78, 2.80, 2.76 seconds. Final optimized runs
were 1.04, 1.03, 1.07 seconds. Every run returned the exact expected JFK sentence
and logged `using Vulkan0 backend`. The harness creates fresh inference states
but holds the model/context in one process; it does not use the live daemon,
record the microphone, modify the clipboard, or send paste keys.

The harness uses locked whisper-rs 0.16.0 / whisper-rs-sys 0.15.0, whose vendored
whisper.cpp reports 1.8.3. Standalone profiling measured mel conversion at
5.8/7.1 ms and encoding at 2502/948 ms with flash off/on. State allocation was
approximately 14-22 ms without flash and 7-10 ms with flash. This identifies
encoding as the main cost. Standalone encode is diagnostic, not an exact split
of a production full call. Exact production decoder-only timing was not exposed
by the state wrapper. Do not infer a 0.3-second target from another GPU or driver.

Timestamp suppression did not improve the 11-second fixture: paired full-call
medians with flash on were 1.004 s with timestamps and 1.016 s without them.
On a synthetic 33-second fixture (three copies of JFK), medians were 2.044 s
and 2.028 s. All three sentences remained, including valid repeated speech;
only capitalization differed in the last sentence. Keep timestamp suppression
for plain dictation, not as the explanation for the main speed gain.

A short punctuated hotword prompt retained the JFK text, but this is not a
technical vocabulary quality test. Two anomalously fast prompt runs are logged;
no speed claim is based on them. No prompt was deployed without a relevant
technical fixture. A two-second synthetic silence test produced `Thank you.`
with the original package and `you` with the patched package. Both are existing
silence-hallucination failures, not a passed silence test. Missing Silero VAD and
Quickshell QML remain out of scope.

### Host-visible VRAM fix (RX 9060 XT, Mesa 25.3.3)

The remaining ~950 ms encode was not a GPU limit. `GGML_VK_PERF_LOGGER=1`
showed element-wise ops at PCIe-like speed (290 ADDs at ~1.18 ms each, about
20 GB/s), so ggml's host-visible device-local buffers were slow on RADV GFX1200.
`GGML_VK_DISABLE_HOST_VISIBLE_VIDMEM=1` makes ggml use plain device-local VRAM.
`pkgs/voxtype.nix` now sets it in the `voxtype` wrapper.

| Measurement (q5_0 turbo, warm) | Before | After |
|---|---:|---:|
| `whisper-bench` 1.8.2 encode, flash on | 905-919 ms | 178-187 ms |
| `whisper-bench` 1.8.2 encode, flash off | 2.91-3.00 s | 223-236 ms |
| Voxtype production inference, 11 s fixture, flash on | 1.00-1.01 s | 206-222 ms |
| Voxtype production inference, 11 s fixture, flash off | 2.52-2.60 s | 270-289 ms |

All runs returned the exact JFK sentence. Flash attention stays on. Logs are in
`~/.local/state/voxtype/whisper-speed/warm-vidmem*.log` and `upstream/`.

### Paste-path fix: modifier guard device cache

Debug logs showed 0.6-0.8 s between `Transcribed` and `Text pasted`. Voxtype's
`wait_for_modifier_release` guard opened all ~36 `/dev/input/event*` nodes on
every output (10-75 ms each here). `pkgs/voxtype-modifier-guard.patch` caches
the opened keyboards for the daemon's lifetime, rebuilds the cache when the
event-node set changes or a device errors, and prewarms it at recording start.
Measured: `Transcribed` -> `Text pasted` 94 ms (was 700-825 ms); stop -> paste
275 ms for a 1.2 s take.

Bluetooth: with the ATR2100x absent, `default` resolves to the Shokz
`bluez_input` autoswitch source. WirePlumber switches A2DP -> HFP ~0.54 s after
recording starts, so early speech can be clipped, and HFP mSBC is 16 kHz
narrowband. It does not add stop-to-paste latency.

Eager processing stays off, and the recording cap stays 60 seconds. This bounded
iteration achieved a per-window gain without risking loss of speech at chunk
seams. Pause-aware chunking, serialized eager jobs, conservative seam tests,
long-take tail timing, q8 comparison, and a wider microphone accuracy corpus
remain separate work. The Whistle service and its 65-second adapter constraint
are unchanged. No LLM, live partial typing, or prior-transcript prompt was added.

### Artifacts and deployment

Artifacts are under `~/.local/state/voxtype/whisper-speed/`:

- `benchmark.py`, `flash-comparison.json`, `0-flash-off.log` through `5-flash-on.log`.
- `benchmark.nix`, `bench-package`, `warm.py`, `warm-summary.json`, `warm-*-*.log`.
- `quality.py`, `quality-long.log`, `quality-prompt.log`, `quality-silence.log`.
- `final-comparison.py`, `final-comparison.json`, `final-*-*.log`, `silence-old.log`, `silence-new.log`.
- `generation.nix`, `generation`, `build-test.log`, `effective-config.log`, `live-status.log`.
- `live-backup.json`, `backup`, `waybar-final`, and deployment scripts.

The generation and benchmark package have Nix out-link GC roots. `backup` roots
the previous package; the untouched original `vulkan-generation`,
`vulkan-backup`, and `vulkan-live-backup.json` preserve the earlier rollback chain.
`waybar-final` is also rooted. No original rollback record was overwritten.

Reproduce the file-only checks with:

```sh
state="$HOME/.local/state/voxtype/whisper-speed"
nix build --impure --file "$state/benchmark.nix" --out-link "$state/bench-package" -L
python3 "$state/benchmark.py"
python3 "$state/warm.py"
python3 "$state/quality.py"
python3 "$state/final-comparison.py"
```

The targeted generation build passed, including all six Whisper unit tests and
shellcheck on the service helpers. `git diff --check` passed. No full system or
Home Manager activation, microphone capture, app paste, or commit was performed.
The daemon was idle before it was stopped. Only config/unit/backend helper,
Voxtype's profile package, and existing Waybar Voxtype command fields changed.
No backend choice or Whistle service was changed.

The live package is
`/nix/store/kaabi5z082ydw7285liq9hdyv7qhq3sh-voxtype-1.1.0`.
CLI, daemon, declarative Waybar settings, and installed Waybar config refer to
that package. Existing Waybar status processes can remain on the earlier
compatible binary until the next normal session/bar restart; the bar was not
restarted. At verification, Voxtype and Whistle were active, Voxtype was idle,
and `info accel --json` reported GPU/Vulkan. The current daemon logged RX 9060 XT,
flash attention enabled, resident preload in 0.16 seconds, and `Output mode: Paste`.
The effective CLI config reported `pre_type_delay_ms = 5`. This verifies settings
and startup, not actual app paste reliability or daemon stop-to-paste timing.

### Roll back only this speed iteration

This restores the previous Vulkan trial, not the original Whistle deployment.
Wait for idle first. The older rollback section above remains available after
this rollback.

```sh
test "$(voxtype status)" = idle || exit 1
systemctl --user stop voxtype
python3 - <<'PY'
import json
import os
from pathlib import Path
home = Path.home()
state = home / '.local/state/voxtype'
backup = json.loads((state / 'whisper-speed/live-backup.json').read_text())
for name, target in backup.items():
    if name in ('backend_state', 'profile_package'):
        continue
    path = home / name
    temporary = path.with_name(path.name + '.speed-rollback')
    os.symlink(target, temporary)
    os.replace(temporary, path)
(state / 'backend').write_text(backup['backend_state'])
PY
nix profile remove voxtype
nix profile add /nix/store/p3b9y50573kx6yrrlglgnbh59dkkcvqy-voxtype-1.1.0
systemctl --user daemon-reload
systemctl --user start voxtype
```

Selectively remove this iteration's flash setting/source patch from the repository
before a later declarative activation if unwanted. Preserve unrelated edits,
including the independently modified `flake.lock`. Keep roots until rollback
and verification finish.
