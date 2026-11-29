# Web Play Synth

A browser-based modular virtual-analog synthesizer. The first instrument is a dual-oscillator subtractive voice with a mixer, resonant low-pass filter, dedicated filter and amplifier ADSR envelopes, and a patchable signal-flow view.

## Native Windows VST3 plugin

The native JUCE project builds a Windows x86-64 VST3 plugin and Standalone application from the same source code. Versioned GitHub Releases publish a ZIP containing both.

**[Download the latest Windows VST3 + Standalone package](https://github.com/mintymelinda/web-play-synth/releases/latest/download/web-play-synth-windows-x86_64.zip)**

The link always points directly to the latest published Windows package. The same direct download is available from the **DOWNLOAD WINDOWS VST3** link in the browser synth's header.

To publish a versioned release, merge the changes to `main` and push a version tag:

```sh
git tag v0.1.0
git push origin v0.1.0
```

The tag workflow builds the Windows x86-64 VST3 and Standalone application, runs native audio/MIDI/state tests, verifies the package architecture, validates the VST3 with [Tracktion pluginval](https://github.com/Tracktion/pluginval) at strictness level 5, and attaches the ZIP to a GitHub Release.

Install the `.vst3` bundle using your DAW's plugin installation instructions. The Standalone application is included in the same archive.

## Deploy with Docker (blue-green)

The NAS deployment uses two application slots behind a persistent Nginx reverse proxy:

- `synth-blue` and `synth-green` run the same built application image.
- `synth-proxy` owns the public host port (`SYNTH_PORT`, default `4173`) and routes requests to the active slot.
- `deploy/active-upstream.conf` records the active slot.
- `scripts/deploy.sh` builds the image, starts the inactive slot, waits for its health check, then atomically changes the upstream and reloads Nginx.
- The previous slot remains running after cutover. `scripts/rollback.sh` switches traffic back to it after checking that it is healthy.

The proxy resolves the selected container through Docker's embedded DNS at request time, so a container IP change does not require a proxy rebuild. The resolver is deliberately configured inside the request location.

On the NAS, update the checkout and deploy:

```sh
git pull --ff-only origin main
bash scripts/deploy.sh
```

To return traffic to the previous slot:

```sh
bash scripts/rollback.sh
```

Docker Compose v2 and Synology's standalone `docker-compose` v1 command are supported. Set `SYNTH_PORT` in the Compose `.env` file if the NAS reverse proxy should reach the service on a port other than `4173`.

The first deployment replaces the previous single-container service on that host port with the proxy. Subsequent deployments switch between slots without stopping the currently serving application. The application is stateless, so no persistent application data volume is needed.

## Local development

Requires Node.js 22 or newer.

```sh
npm install
npm run dev
```

To build the native plugin locally, install CMake, a C++17 compiler, and the platform's JUCE build dependencies, then run:

```sh
cmake -S plugin -B build/plugin -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build build/plugin --config Release --parallel
ctest --test-dir build/plugin -C Release --output-on-failure
```

The CI package verifier can also be run locally against the generated artefacts:

```sh
python scripts/verify_native_package.py --platform linux-x86_64 --root build/plugin/WebPlaySynth_artefacts/Release
```

Use `windows-x86_64` or `macos-universal` for the corresponding platform build.

## First instrument

- Two independently tunable VCOs with sine, triangle, sawtooth, and square waveforms.
- Per-oscillator mixer levels and octave / semitone tuning.
- 24 dB-style resonant low-pass filter controls (cutoff and resonance).
- Dedicated filter and VCA ADSR envelopes.
- Filter contour amount controls how far the filter envelope sweeps the cutoff.
- Interactive keyboard and pointer-playable on-screen keys.
- Modular routing panel showing audio and modulation connections.

The main browser app runs the shared JUCE-independent C++ engine compiled to WebAssembly in an AudioWorklet. The original Web Audio synth remains fully available at `/legacy/`. Browsers require a user gesture before audio can start.

## DAW compatibility

Every Windows native release build runs the VST3 through [Tracktion pluginval](https://github.com/Tracktion/pluginval) at strictness level 5 after the processor MIDI/audio/state smoke tests. This is a compatibility gate, not a substitute for opening the plugin in commercial DAWs. Before declaring a DAW supported, perform and record the manual host matrix in `plugin/README.md`.

## Shared browser engine and legacy synth

The root page uses the same portable C++ voice engine as the native plugin. Its WebAssembly module is loaded by an AudioWorklet; the worklet reuses preallocated linear-memory buffers while processing audio blocks. The full original browser synth (including its original Web Audio engine, UI, keyboard, MIDI CC mapping, and microphone pitch workflow) remains available at:

- `/legacy/`

The deployment Dockerfile builds both pages and the WebAssembly module. The browser build requires Emscripten 3.1.74; CI and the deployment image provide it.
