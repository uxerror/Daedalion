# Testing

Use Godot 4.7.2, Python 3 and gdtoolkit 4.5.0. If gdlint is on PATH, the check script runs the installed Python tools. Otherwise it uses uvx with gdtoolkit pinned to 4.5.0. For offline use, have the tools installed or cached before starting.

On Linux with a read-only home, set `XDG_CACHE_HOME` and `XDG_DATA_HOME` to writable directories.

Run from the repository root. The first command runs every step. The second selects two steps.

```sh
GODOT_BIN=/usr/bin/godot tools/check.sh
GODOT_BIN=/usr/bin/godot tools/check.sh tests smoke
```

[tools/check.sh](../tools/check.sh) imports the project if the import cache is missing and runs Godot at lower CPU priority by default.

`--jobs N` (or `JOBS=N`) parallelises the slow steps. gdUnit suites are balanced by case count over N shards, and each shard has its own user data and report directory. The smoke scenes run together. Multiplayer scenarios run N at a time, starting with the longest estimates. Each launches its own Godot processes and prints its log on completion.

```sh
GODOT_BIN=/usr/bin/godot tools/check.sh --jobs 6 tests smoke
JOBS=3 python3 tools/check_multiplayer.py --file-transport
```

| Step | What it checks |
| --- | --- |
| lint | [lint.py](../tools/lint.py) checks gdlint, gdformat, 2.0 names, the naming map and the test inventory. Each finding fails the check. |
| profiles | Compiles every GameProfile using Godot, including text and binary resources. Negative fixtures must produce their exact expected error codes. The tests step runs this check once before sharding, using the existing CI Godot import. |
| warnings | [gd_warnings.py](../tools/gd_warnings.py) collects the Godot language server's diagnostics. Any warning or error fails the check. |
| tests | The bundled gdUnit4 runner discovers suites in [tests](../tests). They cover elements, saves, NPCs, items, quests, UI and objects. The wrapper creates a temporary user data directory and deletes it afterwards. |
| goldens | Both movement runners compare fixed-60-FPS traces against the checked-in references. |
| census | Optional composition reports for the demo scenes, player fixtures and a one-client dedicated Laboratory. |
| smoke | The main menu, Lobby and Laboratory run headless for 400 frames each. The wrapper checks their output for script, parse and engine errors, with exceptions for known shutdown leak messages. |
| multiplayer | Dedicated and listen scenarios use default prediction. File-transport gates also exercise both opt-outs, a prediction client against an opted-out server, impairment and a one-owner measurement. |
| multiplayer-quick (mpq) | A fixed ENet subset for iteration on network behaviour. |

## Stage verification

At each implementation checkpoint, run the affected jail checks. At the end of the batch, run the complete local suites, goldens, smoke scenes and Python harness once, then attach the census diff. CI runs all normal shards, loopback ENet and LSP on the exact SHA accepted for merge. The host pass covers the stage's manual route and one to three affected NS9 cells, serially on idle hardware.

```sh
tools/check.sh --jobs 4 affected origin/main...HEAD --run
tools/check.sh affected --files-from changed.txt
tools/check.sh affected --files addons/daedalion/modules/movement/motor/character_motor.gd --jobs 4 --run
tools/check.sh --jobs 4 lint tests goldens smoke
python3 -m unittest discover -s tests/net -p 'test_*.py'
tools/check.sh census
```

With no range, `affected` inspects tracked changes against HEAD and untracked files. A manifest accepts one repository-relative path per line or tab-separated git name-status records. Include deleted paths and both names of a rename. The printed rule IDs explain the targets under `jail`, `ENet CI` and `host hardware`. A docs-only change runs lint, which checks the test map. A runtime change adds boot/admission, command/codec, prediction, short movement and both goldens. Motor, input, checkpoint, carry, authored Laboratory and recorded GUI input have explicit edges. Unknown paths and changes to autoloads, protocol, import settings or shared harnesses widen the selection. The selector uses the checked-in rules without transitive expansion through global class names. Selected gdUnit suites must match their expected manifest in XML. A socket-free run records the throttle case as skipped. CI sets `GAME_REQUIRE_ENET=1` and requires connected measurements. [Affected rules](../tools/affected_rules.py)

### Laboratory carry regression

```sh
python3 tools/check_multiplayer.py --file-transport --scenario flick_lab
python3 tools/check_multiplayer.py --scenario flick_lab
```

The seven-second route uses Laboratory barrel2, one remote owner, listen-client and 150 ms RTT. The first command works in the jail. The second runs over ENet and is included in the default CI shards. Compare the authority and displayed attachment to the independent solo process at matching commands in each held phase. The p95 and maximum limits are 2 and 5 cm. Failures print the first command beyond the violated tolerance and the worst command with both positions. The barrel step has its own 25 cm bound. The geometry and timing results are printed independently and retained in the measurement JSON.

### Golden diagnostics and known failures

Run `tools/check.sh goldens` to see the first differing route, tick, CSV column, reference, observation and signed delta. Position, velocity and stamina columns also print the delta in source units. Precision-only failures name the route and motion or save SHA. Ladder and swim each have a single reference digest covering rows plus the raw-motion and save fingerprints.

The flaky registry specifies the exact subroute, topology, RTT, assertion, ack and half-open metric range in centimetres. A matching GUI flick failure gets one diagnostic rerun of that subroute with the same role offset. If the rerun passes, the scenario passes; if it fails, the scenario fails. Both outcomes appear in `FLAKY-RERUN` lines and in the paired `.rerun.json` journal beside the measurement reports. A new signature requires its own investigation. `flick_lab` gates geometry only: its CPU timing is printed but not gated, because shared CI runners have no stable CPU budget; timing belongs to the host NS9 cell. [Registry](../tools/flaky.json) · [Open presentation defect](dev/modularity-plan.md#flick-gui-ack-103)

### Selected host cells

```sh
nice -n 19 python3 tools/release_gate.py --jobs 1 \
  --cell behavior/flick/COGITO_4_Laboratory/1/150/listen-client/False \
  --report reports/ns9-stage-lab.json
nice -n 19 python3 tools/release_gate.py --jobs 1 --cells-from cells.txt \
  --report reports/ns9-stage-selected.json
```

Copy exact keys from the affected plan or an NS9 report. Repeat `--cell` or list one key per line, including empty scene segments in functional keys. The filter applies to every part, including behavior. A partial selection always leaves `full_enet_matrix_passed` false. Resume uses the same report, selection, jobs, affinity, transport, engine build and working-source fingerprint. The digest covers project settings, runtime assets in both addons, UIDs, imports, binary resources, JSON captures, tools, server and tests. A changed input requires a new report. Full host NS9 remains scheduled after M5 and before M17, and when checkpoint size/rate, interest, physics settings, scene loading, teardown or transport changes. [Stage decisions](dev/modularity-plan.md)

## Static-world boot and admission

Run these commands from the project root. `static_profile.tres` selects the two placements in the hall. The local view should show the teal marker. Resize the window and check that the world continues to fill it.

```sh
profile=res://tests/world/fixtures/static_profile.tres
godot --path . -- --game-profile "$profile" --world-definition hall --entry west
godot --path . -- --game-host --game-bind 127.0.0.1 --game-port 7777 --game-profile "$profile" --world-definition hall --entry east
godot --headless --path . --script res://addons/daedalion/core/boot/dedicated_server_boot.gd -- --game-server --game-bind 127.0.0.1 --game-port 7777 --game-profile "$profile" --world-definition hall --entry west
```

The dedicated script selects the framework before Godot instantiates project autoloads. Run the two online commands separately when using the same port. To exercise CLI failure without a socket, use `--entry missing` with the solo command. Expect exit code 1 and a `[framework] boot_failed` line naming the entry.

These headless suites use in-process peers for boot and admission. Use a throwaway user data directory as in the direct gdUnit instructions below.

```sh
GODOT_BIN=/usr/bin/godot bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode \
  -a res://tests/world -a res://tests/profile -a res://tests/net/profile_admission_test.gd \
  -a res://tests/net/net_session_test.gd -a res://tests/net/net_owner_session_test.gd -a res://tests/net/net_core_test.gd
tools/check.sh --jobs 4 tests smoke goldens
tools/check.sh census profiles
```

## Multiplayer runs

Use the quick run while iterating. It exercises dedicated and listen admission and movement, a dedicated prediction route at 16 ms RTT, a dedicated barrel throw at 16 ms, dedicated persistence, listen travel and listen NPC replication. Each case uses the full run's assertions and duration.

```sh
tools/check.sh --jobs 4 multiplayer-quick
python3 tools/check_multiplayer.py --file-transport --quick --jobs 4
```

Use the full `tools/check.sh --jobs 4 multiplayer` before merging network changes. It adds the other routes, RTTs and topologies, plus the file-transport switch and measurement gates. The Python runner on its own runs the full default matrix on one transport. Add `--file-transport` when loopback UDP is unavailable.

Use `--scenario ns0` to run a group or `--scenario ns0.16_carry` for one part. The runner schedules each part independently. Test-map entries apply to the entire group.

```sh
python3 tools/check_multiplayer.py --check-shards 3
python3 tools/check_multiplayer.py --shard 1/3 --jobs 2
```

Shard indices start at 1. Run each index with the same scenario selection and shard count to cover the selected matrix exactly once. `--check-shards` prints the assignment and total estimated seconds per shard without launching Godot.

## Composition census

Run `tools/check.sh census` to write six measurements, `structure.json` and `structural-diff.json` to `reports/census/`. This step is opt-in. The dedicated Laboratory uses the process fixture and file transport with one admitted client, so it also runs without sockets.

Use `python3 tools/census.py res://path/to/scene.tscn --frames 120 --output-dir reports/census` to measure a single offline scene. The default sampling point is 120 physics frames. The wrapper supplies temporary user data, and the scene-save capture stays in memory. Reports contain composition counters, with physics measured from scene-tree nodes. The full census compares scene and subtree node counts, callback counts, connections, groups, physics, timers, persistence, save records and the dedicated network inventory against the stored M3 baseline. Each change includes a path and both values. A changed structure, different build or different sampling window exits nonzero. Record an explanation and review the new structure before updating the reference. On a different build, compare against a reviewed same-build snapshot with `python3 tools/census.py --baseline path/to/structure.json`. Single-scene captures remain available separately. The sampling rules, baseline tables and player removal findings are in [baseline-1.4.md](dev/baseline-1.4.md).

When a measured subtree contains a 2.0 session, its report also includes a `sessions` array with the role, profile ID and context census. The world tests measure the enabled presentation fixture and its disabled counterpart by module ID.

## Naming checks

Regenerate the naming inventory after editing section 2 of `docs/dev/naming.md` with `python3 tools/generate_names_map.py`. Regenerate the native class list with Godot 4.7.2 using `godot --headless --path . --script tools/dump_godot_classes.gd`. Run `python3 tools/names.py` to check the new addon, global name collisions and inventory drift.

## Test map

The [2.0a test map](dev/test-map.md) lists gdUnit suites, process scenarios and both golden runners with their migration stage and invariant. Run `python3 tools/test_map.py` after adding, moving or removing a suite, then fill in the stage and invariant for any new row. The lint gate, including CI's direct `tools/lint.py` invocation, runs `python3 tools/test_map.py --check` as part of the check.

## Run gdUnit4 directly

The editor's gdUnit4 panel can run a suite or individual test. For a headless run, set a throwaway `XDG_DATA_HOME` on Linux. This keeps test saves separate from your playthrough. Run the following in one shell.

```sh
export GODOT_BIN=/usr/bin/godot
export XDG_DATA_HOME="$(mktemp -d)"
nice -n 19 "$GODOT_BIN" --headless --path . --import
nice -n 19 timeout 1500 bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode -a res://tests
```

Check the overall summary and the runner's exit code. The HTML reports go under `reports/`. After the run, the temporary data directory can be removed.

For M2 batch A, use the same headless environment and run the profile and world suites together.

```sh
bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode -a res://tests/world -a res://tests/profile
```

The teardown case queries a live physics body, stops the session and queries the retained space again. It checks the orphan-node monitor and weak references to the local shape and world. The suite also checks the fixed-rate physics callback and explicit clock steps.

## Network ragdolls

`net_npc_corpse_test.gd` checks the authored solver, the 16-byte bone codec, presented
skeleton joints, the kinematic grip ray, interpolation, interest baselines and silence
after rest. `net_npc_test.gd` kills the arena guard and checks its pose on the original
clients and a late joiner. It exercises exclusive grabs on both grips. The restart suite
checks every bone after a save in motion and loads old prone-box records with and without
a scene path. The travel suite compares the sleeping pose after room re-entry and reconnect.

Run the separate-process checks from the project root after importing the project.

```sh
python3 tools/check_multiplayer.py --file-transport --scenario npc_dedicated
python3 tools/check_multiplayer.py --file-transport --scenario npc_listen
```

Each scenario compares all 40 positions and rotations at rest against the authority
(2 cm / 3°), counts received corpse-row bytes through the fall and checks another second
of silence. The drag must move the body on an observer. The dedicated scenario adds a
late joiner. Run the harness without the scenario selector for the full matrix and repeat
with `COGITO_AUTHORITY_MOVEMENT=0 COGITO_OWNER_PREDICTION=0` and then only
`COGITO_OWNER_PREDICTION=0`. Omit `--file-transport`
on a machine with loopback UDP to exercise ENet.

## CI

Format an individual script with `python3 tools/lint.py --format path/to/script.gd`.

The [Checks workflow](../.github/workflows/checks.yml) runs on pushes, pull requests and manual dispatch. The `lint` job uses the pinned lint tools. The `godot` job imports the project, checks warnings and runs tests, goldens and smoke with `JOBS=3`. Three `multiplayer` jobs each import the project and run one ENet shard with two workers. They also share the file-transport gates from the full local check. Each Godot job uploads its own reports when available.

## Prediction PR0

Run the same sample-to-render measurement in memory, across the socket-free file bus,
or across real ENet on a host with UDP loopback. The process scenario runs all twelve
action/profile combinations in a single session. The multiplayer step includes ENet
and the file latency scenario.

```sh
export GODOT_BIN=/usr/bin/godot XDG_DATA_HOME="$(mktemp -d)"
nice -n 19 bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode -a res://tests/net/net_latency_test.gd
python3 tools/check_multiplayer.py --file-transport --scenario latency
python3 tools/check_multiplayer.py --scenario latency
```

### Test transport settings

The memory and file peers both expose `configure(source, channel, options)` on the
**receiving** peer. To delay commands from peer 2, configure source 2, channel 1 on
the server. To delay the poses back, configure source 1, channel 1 on that client.
An empty configuration delivers packets immediately by default. File process launches
also accept these environment defaults for all inbound streams.

| Options key | File environment variable | Units and default |
|---|---|---|
| `delay_ms` | `COGITO_FILE_DELAY_MS` | One-way base delay, 0 ms |
| `jitter_ms` | `COGITO_FILE_JITTER_MS` | Uniform offset from −jitter to +jitter, 0 ms. The resulting delay has a floor of zero. |
| `loss` | `COGITO_FILE_LOSS` | Probability from 0 to 1 of dropping an unreliable packet, 0 |
| `dup` | `COGITO_FILE_DUP` | Probability from 0 to 1 of adding one copy of a surviving unreliable packet, 0 |
| `seed` | `COGITO_FILE_SEED` | Per-stream RNG seed input, 1. The latency profiles use 140. |

Reliable streams deliver every packet once in send order. Unreliable ordered streams
discard superseded packets and duplicates on delivery. Unordered duplicates have
independent deadlines. Each direction, channel and transfer mode has its own random
stream. Memory uses the engine physics frame counter, which stays constant through
the session fixture's twelve polls. File uses the receiver's monotonic microsecond clock.
The latency scenarios select one-way delays of 0, 8, 50 and 75 ms and add ±10 ms jitter
to the latter two. For ENet a test-only UDP relay applies the profile to loopback datagrams.

### Reading the phase stamps

The memory and process runs print one JSON row per trial. Use `seq` to match the first
command to the authority's `consume_tick`. On the same server clock, `effect_tick` is
the first changed transform and `capture_tick` is the first publication with that effect.
The owner records the actual accepted `pose_tick` and its `arrival_us` inside timeline
insertion. After normal `present()`, it records the first `render_frame` and `render_us`
with forward motion, upward motion or a lower head, respectively (threshold 0.1 mm).
`render_delta` records the movement during that render pass.
`screen_ms` compares `render_us` with `sample_us` on the owner. The client's `sample_tick`
and the server tick numbers use independent origins. `up_ms` and `down_ms` are mean
delivered scheduling delays, including poll quantization. The recorded results are in
[the prediction plan](dev/prediction-plan.md#measured-pr0).

The same-tick gate delays both directions by 250 ms and samples a settled owner. With
prediction off it requires zero movement. With both movement switches enabled it requires
forward movement over 1 mm, upward travel on jump, a descending crouch eye and reduced
speed on stop. Each observation precedes authority receipt and any new pose.
A predicted `render_us` can precede `arrival_us`. The probe waits for both events
before emitting the row and records the initial visible displacement in `render_delta` on
this path.

### Offline movement goldens

The runner puts a local Advanced actor in a fresh current scene for each route. Use
`--fixed-fps 60` to advance physics, idle callbacks, timers, animation and tweens with
the same delta. The input source supplies tick-indexed axes, holds and edges. The
runner fixes head bob, crouch mode, seat exit and the RNG seed after actor setup.

```sh
nice -n 19 bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode -a res://tests/modules/movement/golden_movement_test.gd
nice -n 19 godot --headless --path . --fixed-fps 60 res://tests/player/golden_runner.tscn
nice -n 19 godot --headless --path . --fixed-fps 60 res://tests/player/golden_runner.tscn -- --regenerate
```

The last command rewrites the reference CSVs after two byte-identical laps. The gdUnit
test launches two fresh engine processes. Each compares two laps and the committed
references and reports a digest of all routes. A mismatch prints the first differing row.
The eighteen routes cover walk/sprint/stop and jump/landing, crouch hold/release under a roof
and toggle in the open, stair ascent/descent, slide-jump, ladder ascent/descent/jump-off,
surfacing/diving and climbing onto the pool bank, a dry ledge climb, hard landing through
roll completion, a moving platform ride and seat entry/exit through the chart delay.
They also exercise exhaustion, a drop, air steering, contact with a wall during sprint,
jump from crouch and the timing of slide expiry and takeoff.

Rows are sampled after physics, at the next `process_frame` signal, before the idle
callbacks for that frame. Each row stores position, velocity, main velocity, local head and eye positions
and stamina as integers scaled by 100,000. Comparison is exact after rounding to
0.00001. Moving and posture enums, active-state bitset (paths in the file header),
enabled shapes (standing bit 0, crouching bit 1), contact/stage flags and cumulative
effect counts compare exactly. The footstep detector counts footstep and landing
playback calls, the audio autoload supplies jump one-shot starts, and the slide counter
records the loop starting. All eighteen routes use the same comparison, including roll and
seat tweens. [Reference traces](../tests/player/golden/)


## Prediction PR1b authority gates

Run `net_authority_trace_test.gd` and `net_authority_movement_test.gd` under gdUnit.
The trace test runs the actual listen authority in two fresh, fixed-60-Hz processes.
SHA-256 digests pin all 1,442 legacy rows, including mode, shape, eye height, speed
and stamina. Each row counts real Advanced moves and kernel commits. A second test
compares 90 consecutive displacements on dedicated and listen authorities with a
1 mm maximum difference and checks the replicated stamina HUD. Handoff tests count
commits across ladder, water, seat, respawn, impulse, platform, ledge and roll boundaries.

The first forward sample moves 13.89 mm on the test floor. Jump displacement and
crouch eye motion also start on the sample tick. The table gives maximum allowed
3D position differences in metres. The second bound compares each sample to the
three legacy samples centred on that tick. This accounts for a tread or landing
crossed one tick earlier. The toggle-roof trace ends while walking, which limits
the reference window at its endpoint.

| Route | Same tick | Within one tick |
|---|---:|---:|
| Walk, sprint, stop, jump and land | .090 | .055 |
| Hold crouch and roof | .090 | .020 |
| Toggle crouch and roof | .090 | .085 |
| Stairs up and down | .240 | .015 |
| Slide and slide-jump | .160 | .035 |
| Exhaustion and regeneration | .120 | .001 |
| Slope | .070 | .003 |
| Diagonal wall slide | .070 | .003 |

The stair bound includes the 20 cm difference between adjacent treads. Mode,
posture, active hull and slide-jump latch must occur within two ticks of the
reference. In that window speed must agree within 0.14 m/s and head height within
5 mm. Slide-jump has bounds of 0.5 m/s and 0.12 m during takeoff and standing up.
Stamina must agree within 0.14 units on every sample. The runner also
checks actual playback and authoritative NPC noise counts per route. The offline
golden runner retains its exact CSV, motion and save-byte checks.

For process coverage run `python3 tools/check_multiplayer.py --file-transport`
with `COGITO_AUTHORITY_MOVEMENT=0` and again with `COGITO_AUTHORITY_MOVEMENT=1`.
The child processes inherit the switch. Compare the `PR0 file` rows using
`consume_tick`, `effect_tick` and `screen_ms`.


## Prediction PR2 owner checkpoint

Run the net gdUnit suites with the authority switch off and on. The codec tests enumerate
the stored movement fields independently of the wire schema. The authority trace runner
prints `PR2 TRACE` for seven checkpoints, each followed by 60 commands on a fresh collision
adapter and fixed-tick stepper. It compares contacts, timers, permissions, posture, hull,
stamina, position, velocity and simulation head height on every tick.

`net_owner_session_test.gd` checks dedicated and listen owner privacy on serialized RPCs,
reliable life renewal, takeover, explicit pose acceptance and rejection of a protocol 25 peer by a protocol 26 host.
The movement source test covers repeated, skipped, expired and wrapped sequences. The
authority and travel suites check mode generations across handoffs and room bindings.

The dedicated process scenario samples the same avatar's delivered Variant pose row
payload on its owner and observer for at least one second each. The two `PR2` lines
report bytes per simulated second, excluding the enclosing batch, RPC and transport
headers. Each process also records its local decoded mode in `NET POS`. Run
`nice -n 19 python3 tools/check_multiplayer.py --file-transport` for the socket-free
suite and repeat with `COGITO_AUTHORITY_MOVEMENT=0`.


## Prediction PR3

Run the full gdUnit and file-transport suites with both switches off, authority only,
and with both variables unset (the enabled defaults). The dedicated
prediction fixture opts into both switches locally for its lifecycle and correction
tests. The latency and normal session fixtures inherit the process settings.

`net_prediction_test.gd` prints the ack, replayed sequences and independent shadow
errors for a 0.30 m server push and a rejected jump. The fixture tracks weapon fire,
movement audio, live input samples and packets. An Area monitors the trigger layer in
the owner's room. Further cases exercise a lost tap, held and expired input, a sequence
gap, wrap, exhausted history, duplicate packets, clock limits, camera clearance and the
simulation ray. `PR3 LANE` reports p50, p95 and maximum matched-ack position error in
metres, maximum replay depth, suspended ticks and backwards camera steps after warm-up.

`python3 tools/check_multiplayer.py --file-transport --scenario prediction` drives a
dedicated server with two clients and a listen host with one client. The encoder drops
the datagram containing a jump tap. `PR3 PROCESS` reports the sample-to-send displacement
and whether the received pose tick stayed fixed. The crouch row includes the route's
correction statistics when prediction is active. Run the same command without
`--file-transport` for ENet. The `latency` scenario runs all four RTT profiles and prints
one `PR0` row per walk, jump and crouch trial. These timings end at headless presentation.

## Prediction PR4 boundaries

`tests/modules/movement/ground_prediction_test.gd` and `tests/net/net_prediction_boundaries_test.gd` compare every replayed post to an independently
advanced reference in a memory session. It exercises static stairs in both directions, a slide
jump and slide expiry, a lost fallback pose, local dynamic support and ledge detection, stamina
exhaustion, an external spend, freeze/thaw and node reuse after death. The authority suite
prints `PR4 CROSS` displacements. Travel tests cover failed preparation, a source checkpoint
at the destination and a vehicle without a matching destination seat. The physics action
suite checks a single throw with duplicated inputs and two owners exchanging the driver grant.
The owner-session suite feeds accepted poses through the observer endpoint and checks its
100 ms presentation clock and 50 ms extrapolation limit across movement and seat changes.

Run the complete gdUnit and file-transport suites with both switches off, authority only and
both on. Give each run a fresh XDG_DATA_HOME. The focused process run is
`python3 tools/check_multiplayer.py --file-transport --scenario prediction_boundaries`.
Omit `--file-transport` for ENet. In each topology Ada drives the real input sampler over a
static test staircase in Lobby, slides, jumps, sits, stands and travels to Laboratory.
`PR4 PROCESS` reports the climb, the observed mode changes, suspension counts at the seat and
destination, and whether prediction resumed. The dedicated fixture includes a second client.
The listen host runs its authority controller.

For a GUI impairment check, start a server on port 7777 and run this in a separate terminal
at the repository root. Join the printed loopback port with the owning client. The relay
accepts one owner. Connect the observer directly to port 7777. Use `r.profile(100)` or
`r.profile(150)` at the prompt to switch RTT, and `r.close()` to finish.

```sh
python3 -i -c 'import sys; sys.path.insert(0,"tools"); from check_multiplayer import DelayRelay; r=DelayRelay(7777); r.profile(150); print(r.port)'
```


## Prediction PR6 ladders and swimming

The original ladder and swim routes contribute to the eighteen-route PR1a digest.
Run the additional offline routes separately with
`nice -n 19 godot --headless --path . --fixed-fps 60 res://tests/player/volume_golden_runner.tscn`.
The two digests include pitch-dependent ladder reversal, jump-off, dive, rise and exit.
The gdUnit volume fixture also runs both routes.

The legacy-chart comparison checks position and mode on all 80 ladder ticks up to
jump-off and the first 153 swim-route ticks before the PR7 capture boundary. At jump-off the fixed
step applies the PR3 jump on the input tick.

The authority suite checks 60 successive ticks from a decoded mid-climb or mid-dive checkpoint.
It counts solves and prints displacements around ladder ends, seat entry
and release, swim ledge capture, clearance under a low bank and falling from water into
a roll. The prediction boundary suite measures climb and dive on the input tick and
compares pending commands after a 0.30 m authority push with an independent restore
from the decoded checkpoint. It also records audio and private attributes across replay.
The eight `PR6 LANE` rows report matched-ack p50, p95 and maximum error in metres,
maximum replay depth, inactive ticks and cumulative suspension reasons. Each lane checks
the change in suspension counts after warm-up. The profiles are 0, 16, 100 and 150 ms
RTT with every tenth command datagram dropped.

The `prediction_boundaries` process scenario continues in Laboratory after travel.
The ladder is at `NavigationRegion3D/MOVEMENT/Ladder`. The pool and a second ladder
are at `SwimmingTest/WaterPool` and `SwimmingTest/Ladder2`. Ada climbs, dives and
rises on live input. `PR6 PROCESS` prints displacement in metres for the authority,
owner and dedicated observer (authority and owner on listen). Use the relay procedure
above to repeat the route interactively at 100 and 150 ms, including a jump-off, a
walking exit and a ledge capture while another player observes.

## Prediction PR7 ledges and rolls

The original offline digest includes a dry ledge, a swim exit and a hard landing. The
authority fixture restores a decoded owner checkpoint on each of the three climb stages.
It tests AUTO_STAND on and off and builds a low ceiling for crouched exits. Stopping the
first-person animation on roll entry exercises the independent 60-tick clock. A mid-roll
restore compares all 30 remaining ticks through the standing or crouching exit. The offline
player test measures the physics AnimationPlayer and repeats the drop with the roll disabled.

Run `tests/net/net_prediction_ledge_roll_test.gd` for matched-ack traces,
jump-release abort and a 0.30 m authority push. The eight PR7 LANE rows report metres
(p50, p95, maximum), maximum replay depth, inactive ticks and suspension counters.
The owner and the independent replay run in their respective room physics spaces.
The dynamic-bank case verifies a continuous climb with a moving target.

The prediction_boundaries process route drops Ada above the test floor in Lobby.
After travelling to Laboratory, Ada climbs the two stacked boxes at ClimbingTest3.
Both topologies require the authority, owner and observer to report each mode. The
process scenario runs over file transport or ENet with the same commands as PR4.

## Prediction PR8 moving supports

Run `net_prediction_support_test.gd` for the translating lift, horizontal platform,
door push, rotating sweep, moving ledge and late-join trajectories. It instantiates
the support bodies in the test room. The PR8 LANE lines give median, p95 and maximum
matched-ack position error in metres, maximum replay depth, hard resets after
warm-up and the suspension counters. Four memory RTT profiles drop every tenth command.
The checkpoint fixture restores the owner after a 0.30 m displacement and checks
replayed position, velocity, eye, stamina and effects. The offline platform golden
remains in the original 18-lane runner. The player movement suite also launches
sliding_support_probe.tscn at fixed 60 FPS. It compares both original sync modes against
the segment at the physical RID for the entire Lobby-length stroke. The rotating tests
sample both the original free-axis and forced-axis callbacks.

Run `python3 tools/check_multiplayer.py --file-transport --scenario prediction_boundaries`
in all three switch configurations. The dedicated owner and listen client operate the
Lobby lift's child switch, ride and jump off. The process harness checks the rider's
height against the platform and requires the observer to see the jump. For UDP loopback
run the same scenario without `--file-transport`.

## Release measurement

Run the NS9 gate on an idle Linux release machine from the imported checkout. The maintainer's
reference CPU is Ryzen 7 5800X3D class. The full command includes the 20-minute soak.

```sh
export GODOT_BIN=/usr/bin/godot NICE='nice -n 19'
unset COGITO_AUTHORITY_MOVEMENT COGITO_OWNER_PREDICTION COGITO_LAG_COMPENSATION
nice -n 19 "$GODOT_BIN" --headless --path . --import
python3 tools/release_gate.py --jobs 2 --cpu-cap 12 --report reports/ns9-enet.json
```

Append `--resume` to the same command after interruption. The journal checks source digest, engine,
host, affinity and run options. It retries failed acquisition and keeps completed over-budget cells.
Use a fresh filename to repeat an experiment. To repeat only the soak, run
`python3 tools/release_gate.py --parts soak --soak-minutes 20 --jobs 1 --cpu-cap 12 --report reports/ns9-enet-soak.json`.
Allow about 1¼–1¾ hours for the full run at two jobs, including admission, regressions and soak.
Each demo cell costs one authority plus 1/2/4/8 Godot processes. Behavior probes cost 2–4.
The persistent soak has one authority and at most two clients. UDP relays are harness threads.
The scheduler limits concurrent Godot roles and sets inherited CPU affinity. On a 16-thread machine
it defaults to 12 process slots and two jobs. Run other benchmarks separately.

```sh
python3 tools/release_gate.py --file-transport --players 1 2 4 --seconds 10 --soak-minutes 3 --jobs 3 --cpu-cap 12 --report reports/ns9-final.json
python3 tools/release_gate.py --evaluate reports/ns9-final.json
bash tools/check.sh --jobs 4 goldens smoke
```

Every completed cell updates the Markdown and JSON in `reports/`. A negative margin, missing cell,
failed assertion or incomplete evidence returns exit 1. `pass` applies to the selected experiment.
`full_enet_matrix_passed` additionally requires real ENet, both rooms, all four player counts, three RTTs,
60-second windows, the 20-minute soak and all gate groups. The MP11 table records each role's
distributions. Consult JSON `cells` for entry and measured payload bytes, ENet fragment commands, retransmitted reliable payload and datagram bytes,
engine build, CPU, proxy age by entity, memory, shot ages (≤50/100/150/200 ms) and clamp reasons.
File transport counts serialized messages and has null ENet fragment/datagram fields.
Each memory triple is allocator bytes at window start, end and process peak. The full correction budget
uses `nonempty_correction_us` and `forced_us`, including receive/decode and checkpoint installation.
`replay_per_command_us` times individual replay steps. `replay_per_tick_us` includes the zero ticks.
`contact_set` retains overflow, missing seeds, history loss and maximum proxy age.

| 1.4 gate | Measurement and threshold |
|---|---|
| Replay at 150 ms | Nearest-rank p95 for each nonempty organic and forced population. ≤8,000 µs on steady/fire/drive (provisional 1.4; NS10 target 3,000 µs) and ≤10,000 µs on contact. The active-corpse observer uses the steady owner budget. The forced run takes at least 200 real restores per workload class. |
| Server and traffic | At eight players server p95 ≤15,000 µs (provisional 1.4; NS10 target 12,000 µs) and p99 ≤16,670 µs. Per client upstream ≤12 KiB/s. Downstream ≤64 KiB/s through four players, ≤128 KiB/s at eight. |
| Prediction | Zero suspension entries in measured windows, except `replay_budget` at eight players or in dense contact. Empty organic populations have null percentiles. Per-tick cost includes idle zeros. |
| Carry and brush | Compare displayed attachment to independent fixed-fps solo trace per phase at 16/150 ms, p95 ≤2 cm and max ≤5 cm. Next-frame response during withheld body updates, ≤5 mm wall penetration, displaced/frozen controls. Plate travel ≥1.6 m, barrel graze ≥2 m, rise ≤2 cm, zero throws and positive sustained push. |
| Agreement, correction and PvP | Two-pose rest ≤2 cm / 2° / 0.10 m/s. Rider support p95 ≤2 cm. Thrown box ≤3.5 cm, 40 bones ≤2 cm / 3°. Independent replay, aim and once-only effects, handoff and teleport assertions. A 0.25 m offset decays below 1 cm in 250 ms. Historical shots must match the scripted blocker and outcome in both RTT profiles. |
| Churn | Each visit exercises admission, seat use, travel, firing, a carry grant and fresh reconnect. After departure compare server and resident-client counts with the first lap. Rest disagreement ≤2 cm. Unexpected suspensions fail. Report post-warmup allocator growth on each side. The harness tolerance defaults to 8 MiB and is recorded as `soak_growth_mib`. |
| Offline and coverage | Two fixed-fps laps plus ladder/swim digests, solo New Game after disconnect and complete gdUnit XML, including named contact, combat, replay, loss and scope suites. |

A separate Laboratory fire cell requires 32 accepted shots against the same room binding. It records the last accepted count, blocker and any premature server exit. This exercises repeated use of the historical geometry in the shipped level.

The dedicated matrix measures the shipped rooms. Additional fixtures isolate a four-member contact set,
an active 40-bone corpse, sustained grip, two competing owners, rifle fire/reload and occupied-chair
drive. Three additional workloads keep pushing the authored Laboratory barrel, stand on the Lobby sofa or ride its moving platform. The forced mode requests the usual restore for an eligible ack with outstanding input. It keeps
the same checkpoint, solver and private replay. In grip, dense and drive cells the request also requires
an active grant, four members or the seated record respectively. Barrel samples require that barrel in the private contact set. Sofa and platform samples require the authored support key. Each timed route runs for the requested window. Short smoke runs allow at least 18 seconds for a forced population and seven seconds for a scripted carry or shield route. Behavior scripts exercise
both sides of a listen session and dedicated contention at 16 and 150 ms.

To check the failure path, use a fresh filename for a short live soak with an injected
one-metre observer offset. At least three full cycles run even for a shorter timer. Each cycle includes a three-second turn under an active carry grant. On interruption the report retains completed cycles, elapsed time and the process failure.
The offline Python tests also check fractional over-budget bandwidth and fragment retransmission.

```sh
python3 tools/release_gate.py --file-transport --parts soak --soak-minutes 0.1 --inject-desync --report reports/ns9-desync-verified.json
python3 tools/release_gate.py --evaluate reports/ns9-over-budget.json
python3 -m unittest tests/net/test_prediction_boundaries.py tests/net/test_release_gate.py
```

For four and eight clients the fixture stages each arrival on a separate patch of clear
floor near the authored player marker. The default `steady` drive alternates targets
1.8 m either side of the starting point each second, with sprint, jump, walk, crouch and
turns. The Lobby rider uses two targets on the landing by the lift. For the original
PR9 quarter-turn drive through rigid props, add `--measure-route contacts`. This
reproduces contact handoffs independently of the steady-route sample. One Lobby owner first operates the lift and stays attached for
90 input ticks. The gate requires measured rider travel. ENet uses one delayed UDP
relay per client. The file bus applies the existing
seeded receiver schedule to the movement channel. Both use half the requested RTT each way,
with up to 10 ms jitter at 150 ms.

- Entity count includes registered level objects and spawned player avatars at window end.
- Server tick time covers SceneTree physics-frame dispatch through the last physics callback.
  The report also includes Godot’s peak physics-process monitor reading and the longest
  wall-clock interval between physics frames. Times are in microseconds.
- Owner replay time covers restoring the checkpoint and advancing outstanding commands.
  Elapsed main-thread microseconds measure replay cost. The per-command distribution times
  individual replayed steps. The per-tick distribution includes zero-cost ticks. The
  per-correction distribution includes only restore attempts. Depth is measured in commands
  and acknowledged position error in centimetres. JSON includes each sample count.
  An empty distribution has null percentiles. Percentiles use nearest rank.
- `restore_causes` counts the first mismatching key of each restore attempt, including
  seeds, changed segments and server alignment events. Continuous keys include error
  magnitudes in the units of the matching rule. A zero-depth restore still costs CPU.
  `replays_per_min` uses owner wall time. `replay_pct` divides attempts by active
  predicted physics ticks. `horizontal_m` is the distance travelled during the window.
- `correction_cm` retains the PR9 per-attempt population, including zero for a seed
  with no comparable post. `matched_ack_cm` measures position error on **every**
  eligible, comparable ack, including matches. For a repeated ack whose ring entry has
  retired, the comparison uses the previous authoritative post at that sequence. Compare both populations and their
  sample counts when changing the number of replays.
- `hard_resets` counts visual snaps beyond 1 m and explicit unsmoothed scope resets
  of a running or suspended owner (such as travel or life changes). `suspensions`
  counts transitions from active prediction to authority following, by entry reason.
  `resumes` counts successful returns after a suspension. Initial installation is a seed.
  Changes of reason while already suspended appear as `wait` in the event log.
- In the detailed `check_multiplayer.py --scenario measure` output, per-client `events` carries the authority tick, command sequence, route phase,
  owner position, reason and collider path/class/layer when available. Authority
  contact intervals are matched by server tick for fallback blocks. A blank collider
  means the event has no observed contact at that tick (e.g. an ack wait).
- File rates count serialized multiplayer payload bytes. ENet counts data segments at
  each relay, including retransmitted payload and excluding transport headers and ACKs.
  The server column sums transmitted payload for all clients. Owner checkpoint sizes
  are reported separately in bytes.
- The allocation suite measures transient Godot object construction around live prediction,
  a forced 12-command replay and a committed authority solve. It uses ObjectID generation
  counters on the pinned engine. Native heap calls during physics queries are separate.

### NS9 host qualification

**real ENet, release hardware**

AMD Ryzen 7 5800X3D 8-Core Processor, 8 physical cores, affinity 0–11, 4.7.2.stable.arch_linux.ed1daf0bf.
Full run: both rooms, 1/2/4/8 players, 0/16/150 ms RTT, 60-second steady windows, all gate groups and the
20-minute soak (1202.9 s). 97/97 cells recorded, 1339/1339 gates pass, `full_enet_matrix_passed` is true.
The measured run failed 26 gate rows against the original budgets: non-contact owner replay at 150 ms
(worst 7.057 ms, Lobby one player) and Laboratory eight-player server p95 (14.053–14.197 ms). The maintainer
set the provisional 1.4 budgets to 8 ms and 15 ms and the verdict was recomputed from the same report.
All server p99 values passed. Soak post-warmup growth: server 241,300 B, owner 234,764 B.
Columns as in the sandbox table below. Reports: `reports/ns9-enet.{md,json}` on the host.

| Room | Players / entities | RTT ms | Server tick p50/p95/p99/max | Egress | Owner up/down | Organic n / p95 |
|---|---:|---:|---:|---:|---:|---:|
| Lobby | 1 / 137 | 0 | 3442/4051/4411/7784 | 26225 | 8902/26225 | 1 / 1000 |
| Lobby | 1 / 137 | 16 | 3954/4888/5575/25126 | 26228 | 8909/26228 | 2 / 2615 |
| Lobby | 1 / 137 | 150 | 3878/4914/5517/10832 | 26240 | 8899/26240 | 4 / 7057 |
| Lobby | 2 / 138 | 0 | 4380/5493/6108/14589 | 70049 | 8899/35031 | 7 / 6766 |
| Lobby | 2 / 138 | 16 | 4510/5541/6258/11139 | 70047 | 8902/35029 | 2 / 3371 |
| Lobby | 2 / 138 | 150 | 4040/4860/5331/8085 | 70067 | 8902/35041 | 2 / 5400 |
| Lobby | 4 / 140 | 0 | 4995/5968/6648/11545 | 210417 | 8902/52619 | 4 / 1958 |
| Lobby | 4 / 140 | 16 | 4931/5992/6469/10057 | 210462 | 8902/52629 | 4 / 2229 |
| Lobby | 4 / 140 | 150 | 4609/5396/5825/9789 | 210470 | 8902/52640 | 5 / 5884 |
| Lobby | 8 / 144 | 0 | 6358/7770/8675/13480 | 702347 | 8899/87806 | 10 / 1609 |
| Lobby | 8 / 144 | 16 | 6234/7682/8294/9788 | 702328 | 8902/87809 | 8 / 2733 |
| Lobby | 8 / 144 | 150 | 6293/7917/8641/10494 | 702475 | 8899/87837 | 10 / 5842 |
| Laboratory | 1 / 122 | 0 | 7519/8827/9902/15233 | 31597 | 8890/31597 | 0 / — |
| Laboratory | 1 / 122 | 16 | 7327/8782/9759/14035 | 31604 | 8888/31604 | 0 / — |
| Laboratory | 1 / 122 | 150 | 7087/8237/9024/13132 | 31619 | 8886/31619 | 0 / — |
| Laboratory | 2 / 123 | 0 | 7597/8806/9805/14782 | 80923 | 8888/40461 | 0 / — |
| Laboratory | 2 / 123 | 16 | 7495/8901/10255/14158 | 80964 | 8888/40512 | 0 / — |
| Laboratory | 2 / 123 | 150 | 7477/8881/9988/13983 | 81135 | 8888/40568 | 0 / — |
| Laboratory | 4 / 125 | 0 | 9403/11354/12499/16131 | 232874 | 8888/58276 | 1 / 854 |
| Laboratory | 4 / 125 | 16 | 9190/11187/12334/17421 | 232619 | 8888/58156 | 3 / 2393 |
| Laboratory | 4 / 125 | 150 | 8632/10139/10937/16588 | 232522 | 8888/58152 | 0 / — |
| Laboratory | 8 / 129 | 0 | 11487/14053/15423/23260 | 750581 | 8890/93839 | 2 / 1150 |
| Laboratory | 8 / 129 | 16 | 11703/14107/15039/20669 | 750373 | 8888/93870 | 2 / 2111 |
| Laboratory | 8 / 129 | 150 | 11877/14197/15311/23826 | 751032 | 8888/93914 | 16 / 5676 |

### NS9 sandbox proof

**file transport, sandbox — not release hardware**

AMD Ryzen 7 5800X3D 8-Core Processor, 8 physical cores, affinity 0–11, 4.7.2.stable.arch_linux.ed1daf0bf.
Ten-second steady windows. Owner columns show the largest per-client rate, total organic nonempty
population and largest nonempty owner p95. Server egress and owner rates are B/s. Times are µs.
[Per-gate margins and workloads](../reports/ns9-final.md) · [Per-role measurements](../reports/ns9-final.json).

| Room | Players / entities | RTT ms | Server tick p50/p95/p99/max | Egress | Owner up/down | Organic n / p95 |
|---|---:|---:|---:|---:|---:|---:|
| Lobby | 1 / 137 | 0 | 4968/6692/7782/11902 | 26292 | 8955/26282 | 1 / 2306 |
| Lobby | 1 / 137 | 16 | 4103/5962/6831/7618 | 26361 | 8957/26249 | 2 / 2460 |
| Lobby | 1 / 137 | 150 | 3840/4928/5415/5736 | 26300 | 8956/26277 | 1 / 5411 |
| Lobby | 2 / 138 | 0 | 4137/5130/5755/6048 | 70337 | 8956/35114 | 2 / 2595 |
| Lobby | 2 / 138 | 16 | 3937/4741/5444/5975 | 70291 | 8956/35167 | 2 / 2653 |
| Lobby | 2 / 138 | 150 | 4140/5206/5868/6567 | 70329 | 8956/35076 | 2 / 5292 |
| Lobby | 4 / 140 | 0 | 4458/5566/6197/9700 | 210171 | 8956/52809 | 4 / 3728 |
| Lobby | 4 / 140 | 16 | 4813/5983/6870/8402 | 210530 | 8956/52616 | 5 / 2973 |
| Lobby | 4 / 140 | 150 | 4708/6224/7121/8240 | 210998 | 8957/52848 | 4 / 6215 |
| Lobby | 8 / 144 | 0 | 5863/7394/8033/9402 | 702430 | 8941/87913 | 8 / 2272 |
| Lobby | 8 / 144 | 16 | 6013/7558/8065/10450 | 701099 | 8956/88057 | 9 / 2609 |
| Lobby | 8 / 144 | 150 | 5916/7355/7846/8931 | 702540 | 8956/88030 | 9 / 7509 |
| Laboratory | 1 / 122 | 0 | 8382/10270/11539/13509 | 31463 | 8873/31512 | 0 / — |
| Laboratory | 1 / 122 | 16 | 8676/10214/11460/15781 | 31505 | 8888/31460 | 0 / — |
| Laboratory | 1 / 122 | 150 | 8584/10114/11155/15677 | 31434 | 8888/31441 | 0 / — |
| Laboratory | 2 / 123 | 0 | 9659/11597/13701/18439 | 79876 | 8889/39809 | 0 / — |
| Laboratory | 2 / 123 | 16 | 9363/11727/13371/15282 | 79838 | 8888/39925 | 0 / — |
| Laboratory | 2 / 123 | 150 | 9788/11824/13284/16570 | 79739 | 8888/39933 | 1 / 3578 |
| Laboratory | 4 / 125 | 0 | 11103/13659/14754/15728 | 228708 | 8888/57124 | 0 / — |
| Laboratory | 4 / 125 | 16 | 11176/13748/15571/22028 | 228479 | 8888/57223 | 0 / — |
| Laboratory | 4 / 125 | 150 | 9008/10981/11967/13334 | 229073 | 8888/57489 | 2 / 4635 |
| Laboratory | 8 / 129 | 0 | 10213/12638/13436/14191 | 741469 | 8888/92884 | 0 / — |
| Laboratory | 8 / 129 | 16 | 10159/12203/12944/14178 | 741277 | 8888/92898 | 0 / — |
| Laboratory | 8 / 129 | 150 | 9912/12185/13075/15679 | 740237 | 8889/92559 | 3 / 4469 |

The main proof recorded 91 cells and 13 failed gate rows. The Laboratory server accepted 20 of 32 repeated shots (0-Server exited (-6)). The same sequence accepted 32/32 with lag compensation disabled. The integrated soak recorded 19 complete visits over 186.4 s.
The six eight-player windows used a separate serial run with the same build and CPU cap. Laboratory exceeded the 12 ms server p95 at all three RTTs (worst 12.638 ms). All six server p99 values passed. Ten nonempty organic owner populations exceeded 3 ms at 150 ms RTT (worst 7.509 ms). [Eight-player gate values and margins](../reports/ns9-eight.md).

### NS0 regression routes

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns0` for the dedicated
16 and 150 ms matrix. The full multiplayer check also runs it. To repeat one cell, use
one of the commands below. Each starts fresh peers and a fresh world. The carry route uses seeded ±10 ms jitter at both RTTs. At 150 ms the other
routes also add uniform ±10 ms jitter to each one-way delay. Carry and shield
delay channels 0, 1 and 2 after admission, including grant, release and wield events.
Each grip cell first runs the same holder commands offline at 60 fixed frames/s in
`grip_room`, with the player prefab, crate and CarryHandler. To inspect a solo trace,
run `nice -n 19 godot --headless --path . --fixed-fps 60 res://tests/player/offline_grip_runner.tscn -- carry`
(use `shield` for the other holder route).

```sh
python3 tools/check_multiplayer.py --file-transport --scenario measure --measure-route carry --rtt 16 --seconds 7
python3 tools/check_multiplayer.py --file-transport --scenario measure --measure-route shield --players 2 --rtt 150 --seconds 7
python3 tools/check_multiplayer.py --file-transport --scenario measure --measure-route sofa --rtt 150 --seconds 3
```

| Route | RC fixture and owning stage |
|---|---|
| `carry` | One owner grabs the authored crate on the test floor, walks through 90° turns, crouches, stops, carries it against a wall and throws once. The NS5 fixture compares each displayed attachment point to the independent offline trace for that command. It also verifies visible travel, wall contact, withheld packets and the server's throw signal. |
| `shield` | P1 raises the crate between two players. P2 fires the equipped rifle along recorded sightlines. The four RC outcomes are holder, miss on the moving holder, crate and holder. In the last shot P2 still sees the shield as P1 lowers it. The test pairs accepted command sequences with the shooter's avatar and box view ticks. With rewind enabled the trigger samples its sightline and the harness compares every result with an independent ray through the authority hulls at the accepted tick. The subsequent two reload presses produce one confirmed start and one rejection while busy. NS6 adds tentative owner feedback to this baseline. |
| `sofa` | A walk and two jumps cross the Lobby's actual `ENTRANCE_AREA/loungeDesignSofa2`. The server records footing on the sofa. The owner must have zero suspensions and p95 correction at most 2 cm. The route also brushes the loose plant beyond the sofa. |
| `plate_walk`, `plate_jump`, `barrel_graze` | The Laboratory routes reuse `prop_route.gd`. The owner stands on the loaded plate and walks at least 1.6 m. The jump touches the plate assembly and rises at least 0.5 m. The graze pushes `barrel2` and travels at least 2 m. NS3 owns the plate implementation and NS4 the barrel. These travel floors continue to apply. |

The JSON reports retain the following samples and counts for later comparisons.

- `offline_grip.frames`, `server_grip.frames` and `grip_frames` each store
  `[seconds, phase, attachment_xyz_m, destination_xyz_m, route_command_index, distance_cm]`.
  Offline time starts at route command zero. Online time starts at the first measured server tick.
  The solo and server attachment is the crate body origin driven by CarryableComponent. Each
  role obtains its own fresh world-space destination from CarryHandler, including the crate's
  distance offset, size and the role's obstruction query. The client samples the body frame
  reconstructed from the mesh transform submitted to RenderingServer after presentation.
  Its carry marker follows the simulation eye when owner prediction is active.
- Each solo rendered frame, authority physics tick and owner rendered frame contributes once.
  The server uses the consumed command sequence to look up the owner's route phase.
  `phases_cm` (client: `grip_phases_cm`) gives nearest-rank distances by phase. The initial
  pickup window ends before command 48. In open space a crouch takes priority over a turn,
  then walking, then rest. Rest starts on the first stationary input and includes deceleration.
  Carry commands 180–299 cover the wall approach and hold. Command 300 requests the throw.
  A still-confirmed grip during the release round trip is labelled `release`. The open
  `grip_cm` and `wall_grip_cm` summaries omit this phase.
- `excluded.no_local_grant` counts frames/ticks without a local hold or grant. On the client,
  `grip_excluded.outside_server_grant` also counts frames outside the measured authority
  window or with a token different from the latest completed server tick. The distance in
  `server_anchor_cm` now uses the server body and destination from the same tick.
- At 16 ms, carry turn p95 was 103.2 cm solo, 104.5 cm on the server and 241.3 cm on display.
  At 150 ms it was 103.2, 104.5 and 308.1 cm. At settled rest (shield commands 380–409)
  p95 was 1.64 cm solo and on the server and below 1 cm on display at both RTTs. The
  metric self-test submits the crate at the independently placed hand target and then
  1 m away, with a displaced collider and offset mesh. It requires 0±0.5 and 100±0.5 cm.
  NS5 applies p95 ≤2 cm and max ≤5 cm per phase to the distance between the displayed
  attachment point and its offline trace. See the
  [phase distributions](dev/netsim-plan.md#ns0-baseline-numbers).
- `membership` lists inclusive server-tick intervals with identical sets, including empty
  sets. `contact_ticks` counts ticks per body path. Touch uses a 5 mm hull margin plus slide
  and support contacts. Footing uses a 12 mm downward sweep and the actor's walkable slope.
  `push_targets` identifies bodies selected by the committed kernel or chart slide path.
  `pushed` counts those with an observed positive velocity change along the push normal in
  the callback. This measures net motion when several forces act in one tick. Listen
  runs include the local host's membership and counts in `host_contacts`.
- `observed_ticks` rows contain the concurrent server room tick, server tick in the entity's
  stream, displayed fractional tick and latest delivered tick. Avatar and rigid streams have
  separate RC clocks. Playback clamps at the retained history and extrapolation limit. Each
  resting pose contributes its first sampled frame. `observed_age_ticks` summarizes stream tick
  minus displayed tick per entity. `link_ms` gives measured mean movement-channel delays
  upstream and downstream on the file bus.
- `nonempty_correction_us` times corrections with at least one replayed command. It adds
  elapsed main-thread time for receipt and decode of that checkpoint to preparation,
  comparison, installation, replay and the final visual handoff (including failed replay).
  The existing replay columns keep their original timing boundaries. An empty organic
  sample has count zero and null percentiles. Reload counts use fresh consumed edges
  and actual server timer starts. The RC plays accepted reload feedback on confirmation.

The gdUnit suite `res://tests/net/jolt_space_test.gd` repeats the private-space, immediate
query, contact cache and public-restore probes. Its cost test warms 32 batches, then times
240 batches of 12 ticks for K = 1, 5 and 20. Each batch checks the downward hits and final
poses. The coarse p95 guard is 100 ms per batch. The protocol and owner-codec suites pin
protocol 22 and the 96/612 B blocks. NS0 used 68/568 B. The fixed-fps golden suite checks the RC digest after replaying
the offline routes. See the sandbox measurements in the [simulation plan](dev/netsim-plan.md).


## NS1 declarations and room observation

Regenerate the blocking-shape table with the following command from the project root.

```sh
nice -n 19 godot --headless --path . res://tests/net/run_sim_audit.tscn
```

The audit loads all 269 shipped Cogito scenes plus the arena, grip and two travel
fixtures. It walks expanded prefab instances off-tree and includes inactive posture
shapes, CSG collision, runtime pickup prefabs, actors and ragdoll bones. Counts are
per scene instance and shape, so the same prefab can appear both alone and inside a level.
Commit actions own no blocking shapes. The reviewed 2,340 rows comprise 26 Input,
190 Contact, 2,072 Scripted and 52 Observed shapes. The test regenerates the table in
memory and checks its digest. [Full declaration table](../tests/net/ns1-shapes.tsv)

`net_simulation_test.gd` checks the custom component hook, unique claims, legacy
fallback, lifecycle cleanup, a recovered projectile and its separate flight rule.
`net_owner_session_test.gd` delivers remote avatar steps 0, 12, 8 and held-body steps
0, 9, 5, then renders one frame. It compares the submitted mesh and child grip against
the avatar's actual carry marker. On NS0 the original assertion measured **0.300354 m**
against a **0.002 m** limit. The shared room clock passes the same comparison. A delayed
batch from a previous subscription cannot change the new timeline.

Run the independent travel scenario with the following command.

```sh
nice -n 19 python3 tools/check_multiplayer.py --file-transport --scenario ns1
```

Ada boards the Lobby lift. A late observer watches the ascent, travels to Laboratory,
returns to the resident Lobby and watches the descent. Each leg samples the rider,
platform mesh and switch marker in motion. The p95 rider-height error ceiling is 2 cm
and the maximum marker error is 2 mm in all three movement configurations.
The shield measurement also pairs actual body and avatar samples by render-frame time.
It requires at least 100 frames bracketed by both histories and at most 0.001 ticks
of skew. Rest baselines and exhausted history still contribute to the NS0 observed-age
diagnostic, with each settled body baseline recorded once.

In a paired NS0/NS1 run of the seven-second fixtures, the NS0 observed-age metric
gave the following p50/p95 in physics ticks. P1 carried the box. P2 observed P1
and the box. The 150 ms route includes the NS0 ±10 ms one-way jitter.

| RTT, ms | Carry P1 crate NS0 → NS1 | Shield P2 holder NS0 → NS1 | Shield P2 crate NS0 → NS1 | Shield P2 bracketed frames / max skew, NS1 |
|---:|---|---|---|---|
| 16 | 6.999/7.039 → 6.999/7.008 | 6.989/7.037 → 6.994/7.039 | 6.999/7.042 → 6.995/7.034 | 391 / 0 ticks |
| 150 | 11.999/12.984 → 10.999/11.025 | 10.993/11.972 → 10.998/11.993 | 10.999/11.050 → 10.998/11.993 | 383 / 0 ticks |

Resting geometry keeps its last submitted transform through silence. Its source stamp
can therefore be older than the sampling tick. The first 150 ms shield shot in both
versions saw an approximately 80-tick-old rest pose. On the fourth shot the box and
holder stamps differed by 0.998 ticks on NS0 and by 0 on NS1. All three shots
after wake had identical avatar and box sample stamps on NS1.

The offline reference frames for carry and shield matched NS0 exactly at both RTTs.
Server carry grip p50/p95/max stayed at 50.196/98.688/104.744 cm, with one throw at
each RTT. At 16 ms the held wall interval stayed at 85 ticks. At 150 ms the grant
lasted one additional tick (276 → 277) and included one additional wall tick (85 → 86).
Both shield runs retained the four server outcomes holder, miss, crate, holder and
one confirmed and one rejected reload. Server shield p95 stayed at 94.440 cm. At 16 ms the shield grant arrived one
command earlier. The maximum box-position difference at a matching command during
pickup was 13.52 cm. All common authority carry commands at both RTTs and shield
commands at 150 ms had identical box and destination coordinates.

The displayed owner's open-space carry error p50/p95/max in cm changed from
130.9/239.3/244.1 to 131.2/238.9/244.9 at 16 ms and from 187.3/308.1/313.1 to
181.4/306.8/312.3 at 150 ms. Shield changed from 45.3/217.9/239.6 to
49.2/227.4/250.5 and from 74.1/274.4/321.2 to 71.2/277.5/316.2 respectively.
These display measurements include the predicted local hand, the new observation
clock and the actual file-transport delivery times. The spring and throw still run
on the authority.

## NS2 owner checkpoints and action results

The v6 codec fixtures check 96-byte fallback and 612-byte movement checkpoints,
including all v5 movement fields. The mixed-set tests attach a value record,
restore it with the avatar and independently advance the command suffix. The
memory-session tests cover observer privacy, reconnect, revision replacement,
repeated movement acknowledgements and protocol 21 rejection before spawn.
The result tests deliver partial batches out of order, delay the reliable result
while dropping poses, and keep an inventory request pending across opening the UI.

Run the complete gdUnit suite with fresh data directories for defaults,
both opt-outs and prediction-only opt-out. Run `python3 tools/check_multiplayer.py
--file-transport` in each configuration. In `prediction_boundaries`, the client
submits an inventory operation and opens the UI in Lobby. The fixture holds result
delivery while a real travel request runs. It requires the pending operation's
travel cancellation before checking the restored Laboratory owner. Run
`python3 -m unittest tests/net/test_prediction_boundaries.py` for the harness
ordering regression. Measurements report the actual received checkpoint length.

The idle-input fixture sends a weapon claim ahead of the first movement datagram.
It also drops all four redundant copies of the next edge. The first result names
the command the server consumed. The second is superseded after 24 ticks.
The same-XDG run exercises owner sessions, the mixed codec, scoped replay,
feedback, inventory, vendor, seats and wield twice.

Seven-second dedicated carry and shield runs at 16 and 150 ms nominal RTT
reproduced all four NS0 offline traces. The physical crate origin and anchor
matched NS0 for each shared server command. Carry had 85 wall ticks and one
throw at both RTTs. Shield hit the holder, missed, hit the crate and hit the holder
again. Each shield run had one confirmed reload and one rejection.

| Route | RTT ms | Turn error p95 on server, NS0 / NS2 cm | Turn error p95 on display, NS0 / NS2 cm |
|---|---:|---:|---:|
| Carry | 16 | 104.487 / 104.487 | 241.333 / 241.983 |
| Carry | 150 | 104.487 / 104.487 | 308.052 / 306.643 |
| Shield | 16 | 97.228 / 97.228 | 238.933 / 238.469 |
| Shield | 150 | 97.228 / 97.228 | 312.918 / 310.391 |

## NS3 collider qualification

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns3` for the
dedicated two-client lane. The driver first walks into a closed panel, crosses while
its clip opens, steps onto and off an occupied plate, then rides a reversing lift with
a late joiner. The harness compares T−1/T/T+1 on both peers at the server's reversal.
The four memory tests in `net_scripted_tracks_test.gd` cover the animated panel and
shape, save/restore, authored fridge grants, crate and two-player occupancy, and
walking through the opening. The support suite also tests parent composition at a
late subscription. The switch handoff regression exercises an eased authoritative
revision while the owner keeps walking. Use `--scenario ns0` for paired 16/150 ms
sofa, plate, barrel, carry and shield measurements.

The NS1 audit contains 2,072 Scripted shape rows across packaged scenes and prefabs.
Counted by local rule, 1,966 are constant (1,887 static geometry, 23 button, 32
switch, 3 wheel, 3 static interactable, 15 furniture and 3 plate base). There are
29 sliding-door/lift shapes, 30 angular door shapes, 3 plate treads and 10 baked
fridge leaves. The remaining 34 are projectile templates. Live network projectiles
are swept value records with a separate launch/impact lifecycle. Shapes mounted
on a moving parent compose that parent's motion in addition to their local rule.

On file transport the default sofa brush covered 4.602 m at both 16 and 150 ms RTT.
NS2 recorded two and one unsupported-contact suspensions, respectively. NS3 recorded
zero at each RTT. Conditional correction p95 was 1.561 and 1.243 cm over seven
corrections per run. Plate walk travelled 2.553 m and rose 0.195 m with the moving
tread. Plate jump travelled 1.938 m and rose 0.850 m. Both pressed the plate.
All three movement configurations passed 594 gdUnit cases and 18 process scenarios.

For GUI review, put two players on Lobby Platform and reverse it during travel.
From each window compare feet, mesh and switch marker. Open and close a fridge
while the other player brushes its leaves. In the Laboratory walk and jump onto
the plate, leave a crate, step off, and remove the crate. Compare the tread and
cap through release. Repeat at 16 and 150 ms and join a third window mid-motion.

### NS4a Contact replay fixtures

`tests/net/net_contact_test.gd` checks room retirement, offline allocation, historical queries,
wall/floor sweeps, angular clearance, initial overlap, tangential contact and opposing requests.
`tests/net/contact_lane.tscn` supplies a single free crate, a two-crate stack on a Scripted
lift and a bridge on six small props. The memory transport rider suite compares acknowledged
support points at 16 and 150 ms, checks the second rest checkpoint, forces a 0.30 m correction
during a push and compares an independently replayed suffix. Two joined players also sample
opposite inputs on the same authority tick. With both players pushing, the crate stays
still. Releasing one input moves it. The stack fixture checks horizontal travel from the
lower crate's impulse as well as vertical travel from the lift. The suite times 200 four-body,
12-command corrections after four warmups. The `NS4 CPU` line gives microseconds per correction.

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns4a` for the dedicated
server and separate owner process. The server stages the rider and moves the real support.
The owner reports membership and overflow. For NS0, `--scenario ns0` also runs head-on
and sprint approaches at 16 and 150 ms. Per-client JSON includes overflow, missing seeds,
maximum proxy age, unavailable history and Contact replay ticks alongside the nonempty
correction CPU distribution. Compare the same routes and RTT before and after a change.

## NS4b movement eligibility and external contacts

Run `tests/net/net_external_contacts_test.gd` in gdUnit for both sides of the lethal
threshold, sideways gravity, moving lips on a door and an externally pushed crate, a
real explosion, and a moving NPC. A second NPC test disables a stationary hull and compares a ray across the previous and new observation ticks. The explosion checks one health debit, one private
record for each of the player and crate, a presentation-only client area and matched-ack
position error. A third peer spawns its own visual blast. The remote player and crate stay in place until the server triggers the real blast, after which the observed crate reaches the server pose. The scripted displacement test withholds snapshots across a future
impulse. Loss windows of 20 and 140 ticks cover recovery of a 4 mm impulse after the journal expires, including command-ring exhaustion. The two-player tests check pass-through, the solid profile and independent
hit shapes. `tests/player/player_command_test.gd` runs the offline threshold cases.

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns4b` for separate
authority and owner processes. The fixture opens the occupied bank, walks into a moving
guard, fires an explosion above a crate, crosses a second player's path and drops the
owner from lethal height. Nominal RTTs are 16 and 150 ms. A second player tests the
default at 16 ms and the solid profile at 150 ms. Each route reports active suspensions,
matched-ack position errors, replay depths and CPU per nonempty correction. Run
`--scenario ns0` for the eight existing routes under the same two RTTs.

For a visual check, watch from both owner and observer windows. Hold jump through the
moving lip, brush the guard, cross the other player, then trigger an explosion against
a crate supporting the owner. Verify the single health update, the independently moving
crate and the absence of an extra visual kick. Repeat a fall on each side of the
authored lethal threshold and repeat player crossing with `--solid-players true`.

## NS5 carry, release and handover

Run `python3 tools/check_multiplayer.py --file-transport --scenario fast_throw` for the
barrel and battery release checks on dedicated and listen servers at 16 and 150 ms RTT.
The fixture sets the same throw power per unit mass in solo, on the server and on the
joined client to exercise a 13 m/s launch. The `ns5` scenario also measures the crate
release against the wall. The `flick` scenario adds a release after the signed turns.

Each rendered frame records the submitted mesh origin, camera look and grant. The gate
projects consecutive backwards steps onto the camera look for 600 ms after the release
command and its acknowledgement. The limit is 1 cm. It compares forward lead with the
server at the same consumed command in the 600 ms handover window (5 cm), and frame distance
with the maximum for the same solo throw plus 2 cm. For bodies that sleep during the
recording, the mesh must return to the ordinary timeline within 60 ticks. The memory
test also checks a broken grant while the owner is walking and compares a third peer's
mesh with a plain room-clock sample.

The throw routes run at one rendered frame per 60 Hz command. Starting with the first
step after the authority releases the body, the gate sums path length over every six
consecutive frames, including impacts, until the first server step below 2 m/s.
The displayed path must cover at least 85% of the server path at the matching commands.
The solo control compares the rendered mesh with its own physical body over the same
kind of windows. This allows different physical bounces from slightly different launches.

Run `python3 tools/check_multiplayer.py --file-transport --scenario heavy_pickup` for the
joined client's strength check. Three refused pickups must leave the mesh within 1 mm of
its rest pose and return the authored hint. After a strength potion, the same crate must
accept the preview and the server grant.

Run `python3 tools/check_multiplayer.py --file-transport --scenario pickup` for floor pickups.
The fixture instances the Laboratory water stand and its rod, plus the metal bar on the floor.
The two inputs replay the recorded mouse looks with a scripted backward walk. The route
compares 180 rendered increments during the first second after preview against solo at
60 physics ticks/s. It checks the largest backward step along the initial look (solo + 2 cm),
the grip pose against solo (p95 2 cm, maximum 5 cm), the private body post before correction
against the server at the same command (maximum 1 cm), and the commands on which the item
drops. Both topologies run at 16 and 150 ms RTT. For one cell, use `--scenario measure`
with `--measure-route pickup_rod` or `--measure-route pickup_bar`, the topology, RTT
and `--seconds 6`. The held-body post error is independent of the actor's correction error.

Run `python3 tools/check_multiplayer.py --file-transport --scenario flick` for the
connected barrel carrier on a listen host and a dedicated server at 16 and 150 ms RTT.
The signed-turn fixture uses the Laboratory barrel prefab and a level floor. With owner
prediction enabled, the scenario also runs the recorded Laboratory flick below. All four
Laboratory instances use the same physics. Lobby contains no carryable barrel.

To replay the joined client's recorded Laboratory flick, run
`python3 tools/check_multiplayer.py --file-transport --scenario measure --measure-route flick_gui --topology listen-client --rtt 150 --seconds 6`.
The fixture places barrel2 on its side against the floor and window. Its roll and the
backward movement are reconstructed from the capture. The fixture samples the recorded
yaw and pitch in degrees through the mouse input source. At 180 render frames per second
and 60 physics ticks per second it repeats the last look when a tick has only two samples.
Solo, authority and owner must break the grip on the same command. From pickup through
acknowledgement, the owner's largest rendered step may exceed solo by at most 2 cm,
and cumulative backwards travel relative to solo is limited to 2 cm. The per-phase
grip limits also apply.

To exercise an authored placement, run `python3 tools/check_multiplayer.py
--file-transport --scenario measure --measure-route flick --barrel barrel2 --rtt 150
--topology listen-client --seconds 7`. The available names are `barrel2` through
`barrel5`. This uses the actual Laboratory geometry for solo and both network peers.
At the first placement the walking turn puts the cylinder against a wall before the
carrier touches it. Solo releases at command 172. The comparison checks the same
release on authority, receipt by the owner, and all common held commands. The other
three placements exercise the complete turn sequence. The release gate includes the
four free-floor cells and the Laboratory wall placement at 150 ms on a listen host.

The seven-second route sends mouse motion between physics steps, including a walking
turn, level turns near the break distance, and rapid ±90°, ±180° and ±360° turns at
an upward pitch. In solo the shorter horizontal radius at that pitch keeps the barrel
in hand throughout the full revolutions. The gate checks signed angular travel, grip
continuity, and the authority and owner positions against solo at each command.
Per-phase limits are 2 cm p95 and 5 cm maximum. At 60 Hz the maximum solo step is
24.63 cm. The gate allows up to 25 cm between successive presentations, including
pickup. The separate gdUnit case checks two render passes within one physics tick.
The JSON traces contain command index, grant token, body position and quaternion,
grip target and command yaw/pitch. Owner samples also record replay depth, cost in
microseconds and whether the restore was forced. A missing grant has a null target.
Organic corrections and forced restores during the turns have separate p95 timings
and a 10 ms budget at 150 ms.

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns0`. For the
seven-second carry fixture alone, use `--scenario measure --measure-route carry
--seconds 7 --rtt 16` and repeat with `--rtt 150`. Both links include ±10 ms
jitter on this route. Each run starts a separate 60 Hz offline grip runner for the
same input sequence. The owner records the submitted mesh attachment every rendered
frame from grant through local release. The report pairs these frames by command
with the offline attachment and checks p95 ≤2 cm and max ≤5 cm for pickup, walk,
turn, crouch, stop and wall. It also prints absolute hand error as a diagnostic.
An intentionally frozen mesh and a self-distance function must each fail.
During the turn the file bus withholds motion and the ENet relay pauses downstream delivery. The fixture checks the last
body tick and the direction of the first displayed response. Wall penetration
is limited to 5 mm.

For the carry comparison the harness advances both processes one physics tick per
round at 60 Hz. After a second of warm-up, the owner presents its frame before the
authority takes its next step. The file bus and ENet delay relay use this clock for
packet deadlines. Each role still samples its own inputs and receives the ordinary
delayed packets. The harness verifies that the authority applied commands 0 through
the throw at 300 exactly once. A repeated movement command can change the player's
world position for the rest of the route, even after the owner has reconciled exactly
to the authority. The offline runner advances once per command.

To inject a 91 ms frame stall on the first turn, set
`COGITO_TEST_CARRY_STALL_MS=91` on the single-route command above. It stalls the
authority by default. Add `COGITO_TEST_CARRY_STALL_OWNER=1` to stall the owner.
`net_prediction_test` suppresses upstream commands to exercise real HELD acknowledgements,
neutral expiry and reconciliation.

`--scenario ns5` starts a dedicated authority and two clients. Both request the
hip of the same resting corpse. The winner lifts it, drops it and the second holder
takes the neck after rest. Both clients check all 40 bones at rest within 2 cm and
3°. The observer reads public motion. The dedicated and listen physics scenarios
also check final thrown-crate agreement within 3.5 cm.

The memory suites cover a rotating four-metre box and a one-centimetre door
(`net_contact_test`), a race in reverse peer order, stale releases and duplicate
throws (`net_physics_actions_test`), and both bone addresses (`net_npc_test`).
`net_grip_replay_test` displaces the authority by 0.30 m while a carrier turns,
integrates the actor and free crate independently from the checkpoint and checks aim,
effects, packets, stamina and live-body velocity. A second case equips a rifle,
throws and holds primary through grant loss and re-equipment.

## NS6 wield and world commits

`net_wield_phase_test.gd` runs one owner, an authority and a second observer on the
memory transport. The 16 and 150 ms round trips use ±10 ms jitter. The test records both
the input sample and first effect on the physics clock, checks the next acknowledgement,
then follows a recoverable dart to one impact and pickup. Flight error compares the
displayed owner position with an independent server sample at the same launch age or
bound room tick. Pushing the observer display clock 100 ticks ahead tests the clear horizon.
The suite also checks four fire-rejection causes, three reload interruptions, a full-bag
ammo exchange, a held world-ammo pickup, a rejected dart and a trigger with no fire intent.

`net_prediction_test.gd` corrects a 0.30 m push while the owner turns and fires. It
checks aim, live effects, outbound packets and authority state across replay.
`net_vendor_delivery_test.gd` and `net_inventory_test.gd` contest a dispenser, the last
vendor item and the same pickup from independent clients. The damage, elemental, death,
quest and world restart suites exercise the ordinary receivers and saved NPC flights.

Run `python3 tools/check_multiplayer.py --file-transport --scenario ns6` for the
fire/reload route, dart recovery, a two-client last-item purchase and fire replay
measurements at both RTTs. For an isolated CPU sample use `--scenario measure
--measure-route fire --seconds 5 --rtt 150`. The route injects a 0.30 m error once
per second while the owner turns, fires and reloads. The measurement inherits the movement switches. With owner prediction off the fire
route still checks the authority outcomes and reports an empty replay population.

For a visual pass, open two players in Laboratory and apply 150 ms RTT. Move and turn
with the rifle, hold sights, fire one shot and start a reload. Watch the owner FOV,
magazine, single muzzle flash, beam and reload sound. Switch weapon or take a carry
grant halfway through reloading. Hold primary through release of the grant and press
it again. With the pistol holstered and the inventory full, choose an alternate ammo
type whose reserve stack will be consumed. Fire the final recoverable dart across a
target visible in both windows. Collect its one shared pickup. Have both players buy
the last vendor item and compare their balances and the item on the dispensing pad.

### Remote equipment on the mannequin

`net_wield_test.gd` checks the visible geometry under the right-hand bone, the head
light, the remote fire position and the owner's camera-only model. Its memory sessions
cover switching, holstering, drop and pickup, driving, roll, death, respawn and joining
a room with an equipped driver. `net_travel_test.gd` follows a listen host into a room
already occupied by an equipped client. The process scenarios inspect visible meshes
in each observer's scene tree. Run them separately with the default movement settings.

```bash
python3 tools/check_multiplayer.py --file-transport --scenario dedicated
python3 tools/check_multiplayer.py --file-transport --scenario listen
```

Check the grip and effects in a rendered Laboratory session.

1. As a client, watch another player cycle through rifle, pistol, pickaxe, dart, potion
   and flashlight while walking and crouching. Check the right-hand grip from the front
   and side. Fire the rifle and pistol and toggle the flashlight while looking up and down.
2. Roll, sit in a vehicle, stand, drop and retrieve the item, then die and respawn.
   Check when the other player's hand empties and when the retained item reappears.
3. Join after the other player equips, then follow them across a room transition.
   Repeat with a listen host and swap who equips. Check for one first-person model on
   the owner and one hand model on each observer.

## NS7 seats and driving

`tests/net/offline_vehicle_test.gd` compares 120 fixed drive ticks with the original
offline recurrence. Both the offline suite and `net_seats_test.gd` exercise a clear
exit marker, a marker inside a wall, a clear ring candidate and an enclosed seat.
The precision golden uses a markerless seat for its original return path. Its committed
CSV and SHA-256 still describe the same trajectory.

The memory suite contests the ordinary passenger chair and driver seat at 16 and 150 ms
RTT. It checks both arrival orders, tentative cancellation, the first driver command,
matched-ack errors, nonempty replay cost and passenger error relative to the rendered
vehicle. The fixture lives in `tests/net/two_seat_vehicle.tscn`. Run the process scenario
with `python3 tools/check_multiplayer.py --file-transport --scenario ns7`; remove
`--file-transport` for ENet on a host with socket access. `net_external_contacts_test.gd`
runs player contention on open ground and through a doorway with both movement masks.

### GUI recheck

1. Open a dedicated server and two clients. Approach the Lobby office chair from opposite
   sides and interact together. Verify one seated mannequin and one rejection. Repeat
   with one client delayed and try switching to an occupied seat.
2. For manual driver and passenger controls, save a disposable copy of the Lobby under
   `tests/` and replace its office chair with an instance of `tests/net/two_seat_vehicle.tscn`.
   Give both clients this map and start a fresh server world with `--level res://tests/<map>.tscn`.
   Take both seats. Hold forward and steer immediately after the driver grant. On both screens check the passenger
   against the marker throughout the turn. Turn the camera to both authored look limits.
3. Attempt to stand with a clear marker, then block the marker, then enclose the ring.
   Check the final pose and prompt in solo and on the client. Disconnect the driver
   while turning and check that the vehicle stops with the passenger still attached.
4. Walk two players head-on across open floor and through a doorway, then walk into an
   NPC. Repeat with `--solid-players true`. Repeat the drive and contention at 16 and 150 ms.


## NS8 historical hit registration

Run `net_hit_history_test.gd` for timestamp validation and the configuration switch.
`net_historical_combat_test.gd` uses the memory transport at 16/150 ms RTT with
±10 ms jitter. It records controlled target, stance, door, shield and moving seat
poses, then compares the first intersection with the analytic box face at the
accepted fractional tick. The fixture prints position error in metres. Additional
cases cover initial overlap, the wider melee sweep, retirement, room and life
changes, duplicate damage, friendly fire and the live transforms after repeated
queries. The memory delta is the engine allocator's change while constructing and
filling a second 32-frame arena history synchronously.

`python3 tools/check_multiplayer.py --file-transport --scenario ns8` exercises both
firing directions on dedicated and listen servers with strafing players, a box and a
closing door. For shot ages and CPU, run `--scenario measure --measure-route shield
--players 2 --seconds 7 --rtt 150` and repeat with 16. The JSON report pairs outcomes
and accepted view ticks with independently recorded shield and target intersections.
`COGITO_LAG_COMPENSATION=0` exercises the server-time control. Use ENet for release
qualification.

1. Open a dedicated server and two clients. Equip both players with rifles and strafe
   across a doorway. Fire left-to-right, then swap shooters. Repeat on a listen host.
2. Run the same route at 16 and 150 ms RTT with WAN jitter. Watch the reticle, impact,
   victim health and ammunition in both windows. Fire at standing and crouched head height.
3. Have the other player raise a carried box into the sightline and lower it while the
   shooter taps fire. Repeat with the muzzle against the box and against a solid wall.
4. Close and reopen a door while firing across it. Check the first blocker, accepted
   age and one health change per permitted hit. Repeat with friendly fire disabled.
   Compare a final pass with `--lag-compensation false`.
