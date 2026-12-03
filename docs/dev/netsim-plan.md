
# Daedalion 1.4 multiplayer simulation and reconciliation

**Status — NS0–NS9 tooling implemented, host qualification pending, 2026-12-01. The 1.4 tag is postponed.**
The server decides every gameplay outcome, including movement, object motion, hits, inventory and grants.
A client can simulate the consequences of its input immediately. The server confirms or corrects that simulation.
A carry or driver grant permits an action. Physics and network authority stay with the server throughout.

**Recommendation.** Keep the PR9 movement kernel. Extend its checkpoint and replay loop to the small set of
entities that the owner directly controls or touches. Use swept, value-state physics for local prop prediction.
Keep Jolt as the authority for free bodies, stacks and joints. Evaluate scripted colliders at a specified room tick.
Use one confirmation mechanism for tentative feedback and one historical collision query for PvP.

The installed Godot 4.7.2 build can run many collision sweeps in one physics callback. Its GDScript API cannot
advance an isolated Jolt space by one tick on demand. In a headless test a restored free-falling box reproduced
20/20 ticks exactly. Two boxes in contact each reproduced 0/20 exactly. Section 3 gives the setup, errors and costs.

Paths beginning with `Networking/`, `CogitoObjects/`, `Components/`, `CogitoNPC/`, `DemoScenes/`, `Assets/`
or `PackedScenes/` are relative to `addons/cogito/`. Other evidence paths are relative to the repository root.
Numbers labelled **measured here**, **archived** and **target** have different meanings throughout this plan.

## 0. Decisions and scope

| Topic | Decision |
|---|---|
| Release | The uniform model and PvP gates below are required before tagging 1.4. A smoother held mesh by itself would leave the collision, contention and hit-registration problems open. |
| Trust | Clients submit input and action requests. The server resolves the sender, accepted command, grant, aim origin, eligible target and result. This applies to the listen host through the same gameplay entry points. |
| Existing baseline | Protocol 20, owner block v5, 60 Hz physics/input, 25 Hz avatar publication, 128-command history, 24-command replay limit. The two movement switches default on. `Networking/net_config.gd:5–7,32–36`, `Networking/net_owner_state.gd:5–12`, `Networking/net_prediction.gd:9–13`, `docs/networking.md:451–461,546–556`. |
| PR7–PR9 | Retain the approved locomotion, ledge, roll, stair, ladder, water and support behavior. This plan supersedes the deferred carry display and the decisions to hand ordinary contacts and driving back to server-pose movement. `docs/dev/prediction-plan.md:27–37,523–529`. |
| World | Keep independently occupied rooms, room epochs, empty-room freeze and transactional travel in 1.4. A room owns its clock, history and query geometry. A 2.0 sector can implement the same binding. `docs/dev/multiplayer-plan.md:21,28–37`, `docs/networking.md:350–356,378–391`. |
| Extensibility | A capability declares its simulation class, state and collision participation. A game profile selects capabilities. Preserve the custom controller, interaction and scene-manager APIs. `docs/dev/multiplayer-plan.md:178–192`, `docs/player-controller.md:45–56`. |
| Sign-off | NS0–NS9 are required. NS10 is a 2.0 option. Thresholds, set sizes and fairness windows below are recommended engineering defaults for review. |
| Maintainer answers (2026-11-29) | All of NS0–NS9 before the 1.4 tag. Players stay pass-through to each other in locomotion with independent hittable shapes. PvP lag compensation rewinds up to 200 ms (shooter hits what he saw; a target can occasionally be hit just after reaching cover). Other section 8 defaults accepted as recommended. |
| Carry feel (2026-11-29, maintainer) | Online carry = the offline spring without network delay; NS5 acceptance compares with the offline trace, not with the hand target. Offline carry tuning unchanged. |
| NS4 split (2026-11-30) | NS4 ships in two parts on one chain. NS4a: private query space, swept Contact predictor, contact set, push/brush law, footing and stacks, correction cleanup (ledger 06–09). NS4b: moving ledge, free-fall eligibility, external impulses and actor/NPC hulls (ledger 01, 03, 16, 18). The NS3 plate cap now stands at its authored unpressed height online (route rise 0.195 m vs offline 0.184 m), which replaces the frozen depressed tread (0.095 m). |
| NS7 seats (2026-11-30, not asked) | Seat claims (chair, vehicle, swap) resolve like the NS5 grab race: the server orders eligible requests by consumed command and grants exactly one; the loser gets a clean `In use` rejection and its tentative sit feedback is cancelled. The driver's owner predicts the vehicle pose with the same drive kernel the server runs (one shared function for the offline `handle_input`/`apply_momentum` and online `_drive_command` maths, offline results unchanged) and reconciles against the published vehicle pose; observers see the vehicle as Observed motion on the room clock. A passenger is any seat whose marker moves with a vehicle; it is presented seat-local relative to the same vehicle pose, covered by a test-only two-seat fixture (no demo scene edits). Exit: the seat's authored `placement_on_leave` pose first (ORIGINAL, TRANSFORM/AUTO marker, DISPLACEMENT; AUTO's random navmesh search is replaced by the ring), then the marker, displacement and original poses, then a ring of candidates around the seat; each candidate is hull-tested and the first free one wins; if none is free the exit is rejected with `Exit blocked` and the actor stays seated. The same validated exit applies offline (offline used to place the player inside a wall; changelog Fixed). Driver disconnect/travel/death releases the seat through `net_players._remove`; the vehicle stops where it is (momentum zeroed), passengers stay seated. Actor hulls: default pass-through between players, NPCs block; `solid_players` tested on both sides (head-on and doorway). |
| NS8 rewind (2026-11-30, not asked) | Rewind applies to player hitscan and bounded melee against every Observed hittable: remote players, NPCs (the shooter sees them on the same delayed clock), seated actors and vehicles, doors/plates, carried boxes as cover. NPC decisions and attacks stay at server time; projectiles, explosions and thrown bodies never get a historical hit (section 5). History is a server-only per-room ring (32 ticks, 200 ms cap) keyed by room binding and actor life generation; queries run in a separate read-only space (own PhysicsDirectSpaceState or analytic shapes), never by moving live nodes. `command.fire_view_tick` is validated against the server's estimate (full RTT: downstream before display plus upstream before consumption, + queue age + interpolation delay; corrected after measurement, RTT/2 rejected every real hint, tolerance 1.5 ticks plus jitter estimate); an implausible or future hint falls back to the server-derived tick, then clamps to the window; clamp reason is recorded. A new config/CLI switch `lag_compensation` (default on) disables rewind for A/B and opt-out runs (server-time hits, the NS6 behaviour); the opt-out matrix runs with it off. Measurement publishes an accepted shot-age histogram and the clamp-reason counts. Fairness numbers (100 ms interpolation, 200 ms cap) stay as section 8 defaults. |
| NS9 budgets (2026-12-01, maintainer) | Release 1.4 uses provisional GDScript budgets; the section 6 targets stay the goal for the native work in NS10. Owner replay CPU p95 per nonempty correction at 150 ms on this machine (Ryzen 7 5800X3D class): **non-contact routes** (steady movement, fire/reload, seats/drive) **≤8.0 ms** (raised from 3.0 ms after the host ENet run measured 4-7.1 ms at 150 ms RTT; 3.0 ms stays the NS10 target); **contact routes** (carry, push/brush, sofa/platform, barrel, dense contacts) **≤10 ms**. Server tick p95 **≤15 ms** (raised from 12 ms after the host ENet run measured 14.1-14.2 ms at eight players in Laboratory; 12 ms stays the NS10 target) and p99 ≤16.67 ms at eight players. Downstream per client: **≤64 KiB/s up to four players, ≤128 KiB/s at eight** (provisional); upstream ≤12 KiB/s. `replay_budget` suspensions are allowed only in the 8-player and dense-contact cells and must be published per cell. Every budget is reported with the measured value and margin; a cell over its provisional budget fails the release gate. The host runs the real-ENet matrix and soak; the batch builds the tooling, gates and report and proves them on the file transport. |

## 1. RC inventory and migration ledger

**RC inventory: 19 distinct special treatments. NS3 absorbed 04, 05 and 10. NS4a absorbed 06–09. NS4b absorbed 01, 03, 16 and 18. NS5 absorbed 11, 12 and 17. NS6 absorbed 13, 14 and 19. NS7 absorbed 15 and completed the actor-mask checks for 18. NS9 retired 02 by deriving both roll clips from the movement tick.** A numbered row is a network-specific clock, prediction branch,
surrogate, handoff or presentation path that the implementation must replace or absorb.
Count a shared mechanism once across all prefabs. A three-crate stack does not add three cases.
Ordinary server transactions, authoritative AI and the PvP rewind implemented in NS8 are listed separately.
This is an inventory of behaviors, not a count of `if` statements.

### Owner movement already working

| Owner state or action | Current treatment and migration |
|---|---|
| Idle, walk, stop, sprint, sneak, standing and hold/toggle crouch | Owner-predicted. Keep direction and acceleration history, active hull, head height, clearance and crouch latch in the Input class. |
| Static stairs, step down, slide, slide expiry and slide-jump | Owner-predicted. Keep sweep order, step offset, slide direction, timer phase and jump history. Replay consumes historical collision observations. |
| Jump, airborne steering, ordinary landing | Owner-predicted in `JUMPING`, `AIR_CONTROL` and `FREE_FALL`. The server commits landing damage. |
| Ladder entry, climb, descent and jump-off | Owner-predicted. Retain the room-local ladder key, facing, cooldown and jump-off scale. |
| Swim, surface, dive, rise, sink and exit posture | Owner-predicted. Retain head submersion and posture history. Oxygen and suffocation use the authority attribute path. |
| Ledge rise, middle, crouching finish and release | Owner-predicted on eligible geometry. Retain target, attachment and stage. The captured point follows its declared collider frame. |
| Hard-landing roll | Owner-predicted on eligible landings. The simulation duration and animation completion currently use different clocks, case 02. |
| Riding or jumping from a platform | Owner replay retains the local support point, displacement and leave velocity on Scripted geometry. Case 08 covers dynamic rigid footing. |
| Look, free look and presentation | Mouse look is immediate. Aim, targeting and drop queries use the simulation eye. Camera and viewmodel may carry a reconciliation offset. Preserve this distinction for all attachments. |

The shared solver supports twelve on-foot leaf modes including free fall. The enum also
contains the chart parents, undefined state and sitting. Both adapters use the same
supported list in `Networking/net_prediction_step.gd`.

### NS9 retirements

All numbered RC entries have a recorded replacement. Earlier retirements are listed below.
These locations refer to the NS9 input at `5b039f9f`.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 02, owner roll clip | `Networking/net_movement_audio.gd:67` started a free-running online first-person roll. | Advanced seeks the authored animation from remaining authority or owner ticks. |
| 02, observed roll clip | `Networking/net_avatar.gd:359–375` started the mannequin at one snapshot phase and advanced its own clock. | Snapshot sampling interpolates the existing roll phase. Each displayed pose seeks the clip. |
| 02, chart fallback | `CogitoObjects/cogito_player_advanced.gd:2014–2017` maintained its own online decrement alongside `CogitoObjects/cogito_movement_tick.gd:387`. | Both use the shared roll countdown. The offline chart still consumes the animation callback. |
| NS1 declaration lifetime, authority-only pickup | `Networking/net_avatar.gd:143–144,158` registered the client pickup area and immediately freed it before tree entry, bypassing registry removal. | Clients strip the area ahead of registration. The authority still binds and owns pickup. Repeated visits retain the same number of live profiles. |

### NS3 retirements

Line numbers in this table refer to the stage input, 5ae5748f.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 04, door and lift | Door-only support lookup at `CogitoObjects/cogito_movement_collision.gd:161`, the online stationary-parent gate at `Networking/net_world_state.gd:180`, sliding-only display at `Networking/net_support_motion.gd:207` and the two sliding-rider branches at `Networking/net_prediction.gd:495,690`. | Room-bound providers compose local tracks and point velocities. The solo lift still uses its original segment. |
| 05, unsegmented animatables | Switch metadata at `Networking/net_world_state.gd:175–179`, special contact condition and fixed-switch velocity/bind-pose test at `CogitoObjects/cogito_movement_collision.gd:401,424–442`, expected switch suspension at `tests/net/net_prediction_handoff_test.gd:82–94`. | The registry supplies a constant provider or an authoritative revision. Unknown geometry retains the documented handoff. |
| 10, pressure plate | Cap offsets and loaded-height override at `CogitoObjects/cogito_pressure_plate.gd:125–133,226–228,240–244`. The plate-only stair helper at line 54 and its callers at `CogitoObjects/cogito_movement_collision.gd:374` and `CogitoObjects/cogito_player_advanced.gd:835,863` now use declared walkable box-top geometry. | Authority occupancy starts an interruptible Scripted stroke. Tread, cap and point velocity follow that stroke. |

### NS4a retirements

Input line numbers refer to the NS3 working copy at 06a96c9a plus the stage split.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 06, rigid observation | The latest-packet collider at `Networking/net_bodies.gd:255` supplied owner collision. The observed mesh still uses authoritative entries and rest snaps. Historical movement also drove live providers at `CogitoObjects/cogito_movement_collision.gd:167`. | Contact uses private proxy RIDs and tick-indexed samples. Observed retains first/rest snaps and mesh interpolation. |
| 07, push and brush | `CogitoObjects/cogito_player_advanced.gd:2586`, `Networking/net_authority_movement.gd:354`, and the 1 mm contact threshold at `Networking/net_prediction.gd:366`. | The room collects per-pair horizontal intents and flushes one net impulse per body. Private replay changes value state. The chart still discards stale slide contacts after a kernel commit. |
| 08, footing | Moving-rigid classification at `CogitoObjects/cogito_movement_collision.gd:396`, speed gates at lines 411–417, the stair gate at line 379 and the Scripted-only displacement at line 455. | Load-bearing support and one hop of neighbours participate in the bounded set. NS4a retained the unresolved-geometry fallback. NS4b subsequently absorbed moving ledges. |
| 09, correction and handoff | Rigid bit at `CogitoObjects/cogito_movement_collision.gd:64,597` and accessor at `Networking/net_prediction_step.gd:102`. Handoff flag and history at `Networking/net_prediction.gd:85,121,159,243,259,601`, replay flags at lines 453, 465, 480 and 503, extra ack horizon at line 469, visual branches at lines 533, 549 and 572 and `Networking/net_avatar.gd:253`. | Visual error magnitude governs continuity and decay. An eligible checkpoint can retry a failed resume. The handoff tests cover both rules. |

### NS4b retirements

Line numbers refer to the NS4a input at fb0f8387, before these edits.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 01, falling and eligibility | Air/free-fall crossing at `CogitoObjects/cogito_movement_tick.gd:406–428`, the online path into Advanced's fall callbacks at `CogitoObjects/cogito_player_advanced.gd:2190–2208`, the mode list at `Networking/net_prediction_step.gd:9–21` and gravity/tween exclusions at `Networking/net_authority_movement.gd:188–220`. | Input integrates gravity through free fall. Commit applies lethal damage on authoritative landing. Scripted publishes a tick interval and local attachment for an authored displacement. Solo retains the original chart callbacks. |
| 03, moving lip | Moving test at `CogitoObjects/cogito_movement_step.gd:100`, moving flag and filter at `CogitoObjects/cogito_movement_collision.gd:46,256,309–337,452`, takeoff gate at `CogitoObjects/cogito_movement_tick.gd:78`, owner handoff at `Networking/net_prediction_step.gd:83–95`, chart import and crossing at `Networking/net_authority_movement.gd:50,125,147–154,280–289,329–351`. | Input retains the contact-local lip point. Scripted, Contact or Observed supplies its tick transform, with release on removal. |
| 16, external impulse | Unscoped overlaps at `Assets/VFX/Explosion_01/explosion.gd:35–52,68–89`, pending force and gravity queue at `CogitoObjects/cogito_player_advanced.gd:998–1017`, extra move at `Networking/net_authority_movement.gd:268–275`, pending fields at `Networking/net_owner_state.gd:113–114,224,244,370,393,402` and owner permission check at `Networking/net_prediction.gd:39,294`. | Commit records effective tick, source and vector. Input and Contact consume the private record during ordinary stepping. An explosion damages each target once on authority. |
| 18, actor masks | Blanket avatar mask at `Networking/net_avatar.gd:113–138` and NPC mask at `Networking/net_npc_state.gd:37–55` previously supplied the owner's collision policy. | The registry describes movement and hit geometry. The owner's query space samples a read-only hull at each command's observed tick. NPCs block, and players pass through by default. The solid-player option enables blocking on both sides. |

### NS5 retirements

Line numbers refer to the NS4b input at 1804f61f.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 11, held body | Eligible online carriers previously ran the component-only spring at `Components/Interactions/CarryableComponent.gd:80–90` and the eye-ray clamp at `Components/PlayerInteraction/CarryHandler.gd:25–48`, `Networking/net_carry.gd:208–214`. The holder took delayed rigid presentation at `Networking/net_bodies.gd:333–342`. | Shared Contact spring memory, hull sweep and presented-hand transform. Solo and the explicit server movement opt-out retain the component path. |
| 12, release and rotation | Rotation flush and separate trigger filtering at `Networking/net_players.gd:752–755`, throw hook at `CogitoObjects/cogito_player_advanced.gd:1088–1091`, drop callback at `Components/PlayerInteractionComponent.gd:161`, immediate input and reliable motion RPC at `Networking/net_carry.gd:134–145,162–175`, unchecked angular movement at line 198. Immediate interaction commit at `Networking/net_interactions.gd:236–250` also admitted the first arrival in a race. | Command sampling consumes primary through release. Contact sweeps rotation and predicts short flight. Commit orders eligible grabs and debits a valid release once. |
| 17, bone grip | Whole-stream placement for the holder at `Networking/net_bodies.gd:333–342`, `Networking/net_body_timeline.gd:36–62` and `Networking/net_npc_corpse.gd:124–146` required a joint update before the local skin could follow the hand. | A single private grant selects a grip hull. The owner composes observed joint offsets around that grip. The authority still simulates the entire ragdoll. |

### NS6 retirements

Line numbers in the middle column refer to the NS5 input at `1d9be052`.
The old guide at `docs/networking.md:1099–1105` described immediate reload earlier
than the code supported it. The stage uses the shipped presenter and tests as its baseline.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 13, fire and sights | Separate preview delay and sampled sequence at `Networking/net_wield.gd:28–29,375–421`; automatic firing from a repeated held frame at `Networking/net_wield.gd:188–229`. NS2 had already replaced the RC acceptance watermark with per-action outcomes. | Input record (1, 3) seals magazine and cadence. A fresh command carries one eligible shot. Commit uses its consumed sequence and the ledger resolves the owner effect. ADS follows the live sample. |
| 14, reload and ammo | Confirmed reload guard at `Networking/net_wield.gd:375–392`, confirmed start at `Networking/net_combat_events.gd:40–65`, unload before reload at `Networking/net_wield.gd:317–373`. | Input predicts the clip, timer, selected ammo and counters. Commit performs the reserve exchange at completion. Keyed confirmations cover the weapon, quickslot and world-ammo entry points. |
| 19, ballistic flight | Per-arrival displacement on replicas at `Networking/net_projectiles.gd:209–229` and incremental authority integration at `Networking/net_projectiles.gd:231–269`. | Scripted evaluates the published flight on the room clock. The owner's mesh adopts the flight ID. Observers stop at the server's cleared horizon. Commit ends the flight and applies its hit or recovery. |

### NS7 retirements

Line numbers refer to the NS7 input at `4351ebfa`.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| 15, claim and exit | Arrival-order seat interaction at `Networking/net_interactions.gd:236–250`, unchecked placement in `Networking/net_seats.gd:79–103` and `CogitoObjects/cogito_player_advanced.gd:1961–2062`. A second despawn cleanup lived at `Networking/net_avatar.gd:382–387`. | Commit orders eligible seat and grip requests by consumed command. Occupancy changes once. Online and solo exit use the standing hull on the authored marker, displacement and ring. |
| 15, drive and riders | Seated actors lost checkpoint eligibility through `Networking/net_authority_movement.gd:182` and `Networking/net_players.gd:508–552`. The chair integrated local and remote input separately at `CogitoObjects/cogito_vehicle.gd:23–83`. | The on-foot solver yields to the seat Input record. Authority and owner step the shipped drive kernel and bounded look. Observed body playback supplies passenger marker poses. |
| 18, seated actor hull | The public snapshot explicitly cleared every seated player's blocking shapes at `Networking/net_snapshot.gd:65–71`. | The registry selects the movement shapes. Observed samples retain their seated transform and point velocity. A command reads the hull at its observation tick. |

### NS8 retirements

Line numbers refer to the branch input at `bc148797`. Historical hit registration
closes the separate PvP gap. NS9 subsequently closes numbered RC entry 02.

| RC entry | Removed or replaced | Current owner |
|---|---|---|
| PvP gap, rifle and pickaxe | The shared live-space trace at `Networking/net_wield.gd:288` and `Networking/net_combat_events.gd:15–22` selected the present collider. | The room seals declared geometry alongside the owner checkpoint. The player weapon resolves its accepted ray or bounded sweep in the room history. Commit retains the existing receiver and attribution. |
| PvP gap, automatic trigger | `Networking/net_wield.gd:243–244` accepted an automatic occurrence without a separate view-time decision. The shield check at `tools/check_multiplayer.py:252–263` required the RC server-time outcomes. | Each accepted automatic occurrence derives its own view time. The shield fixture intersects the recorded hulls independently at the accepted tick. The opt-out retains the RC baseline. |

### Already-authoritative gameplay

| Entity or capability | Current wire treatment | Destination |
|---|---|---|
| Static shell, stairs, water and ladder volumes | Locally authored geometry and room queries. The owner tests its active hull and head against the same content. `CogitoObjects/cogito_movement_collision.gd:87–125,219–236`, `docs/networking.md:700–716`. | Constant query geometry. Changes to a blocking shape must declare an effective tick. |
| Buttons, switches, levers, locks, keypads and linked doors | Server validates action, reach, LOS, posture and revision. Replicas install durable state and play a live presentation event. A lever authored as a switch uses the switch adapter. `Networking/net_interactions.gd:210–280,327–392`, `CogitoObjects/cogito_button.gd:215–230`, `CogitoObjects/cogito_switch.gd:265–291`, `docs/networking.md:832–856,908–929`. | Commit for use, keys, lock and linkage. Scripted for any moving collider. |
| Spinners, turnwheels, lockpicks, readables and cutscenes | Exclusive device or viewer, server-observed hold, bounded steps or tension. Wheel/spinner visuals interpolate confirmed progress. Baselines install silently. `Networking/net_devices.gd:34–92,143–195`, `CogitoObjects/cogito_turnwheel.gd:98–129`, `docs/networking.md:862–905`. | Commit for the grant, test and result. Scripted for geometry. Tentative presentation for buttons, hold progress and reversible cues. |
| Pickups, drops, dispenser, vendor, loot, containers and snap slots | Server validates collection, spends stock, creates or removes one runtime object. Vendor produces a shared pickup at its spawn point after `spawn_delay`. Runtime bodies subsequently use MP4. Snap slots grant and freeze on authority. `Networking/net_spawner.gd:51–101,127–157,353–370,514–573`, `Networking/net_vendor.gd:9–44`, `CogitoObjects/cogito_vendor.gd:94–107`, `docs/networking.md:1179–1189`. | Commit owns identity, placement, transfer and occupancy. A created body declares Contact capability. A preview has no collectible ID. |
| Inventory, wallet, quickslots, light and consumables | Private revisioned model, authorized container views, immediate drag preview. Charges, equip generation, drain and consumption are authoritative. `docs/networking.md:946–981,1045–1071`, `Networking/net_wield.gd:161–180,234–248`. | Commit owns all balances. Input may project the wielder's next phase from confirmed private values. |
| Damage, health, hazards, stamina, death and respawn | Authority ticks meters, zones and damage policy. Owner receives exact private attributes, observers receive health fraction/dead. Movement already mirrors private stamina for eligibility. `docs/networking.md:1203–1217`, `Networking/net_authority_movement.gd:235–255`, `Networking/net_prediction_step.gd:96–111`. | Commit owns all writes. Input restores stamina and confirmed movement modifiers. New life invalidates previous speculation. |
| Fire, fuel, freeze, wetness, conduction, poison, fluid and buoyancy | Authority runs reactions and damage. Flag changes wake replication. Quantized continuous element state samples at 10 Hz in interest. Client installs effects silently on entry. Buoyant props follow the body stream. `Networking/net_elements.gd:75–109,123–141`, `docs/networking.md:1315–1349`, `tests/net/net_bodies_test.gd:43–61`. | Commit for reactions, locks, attribution and destruction. Contact can use the declared gravity/fluid field for a local approximation. |
| Living NPC motion, perception, attacks and loot | Server chart, navigation, LOS, hearing, panic, targeting and attacks. Motion interpolates via MP4. Reliable state drives animation and per-listener indicators. Death publishes once before spawning remains. `Networking/net_bodies.gd:141–146`, `Networking/net_perception.gd:20–42`, `Networking/net_npc_listeners.gd:74–104`, `Networking/net_npc_state.gd:37–74,113–170`, `docs/networking.md:1237–1264`. | Observed motion and read-only contact hull. Commit owns decisions, damage and loot. |
| Remote players and riders | Same-room avatar pose batches at 25 Hz. Position, velocity, angles and compatible support-local points interpolate. Remote extrapolation caps at 50 ms. `Networking/net_players.gd:739–773`, `Networking/net_snapshot.gd:103–142`. | Observed on the room clock, with a separately declared hit shape. |
| Quest flags, shared and personal objectives, save, travel and room residency | Authority owns ledgers, rewards, spawn identities, room transfer and persistence. Late join restores durable state without playing the original event. `docs/networking.md:194–212,247–263,350–356,1366–1377,1433–1448`. | Commit. Presentation consumes confirmed changes. Predictors cannot write a save, complete a quest or wake a room. |

**PvP registration.** NS8 uses room-bound historical target and cover shapes for player
hitscan and bounded melee. The accepted shooter, aim, damage, life and friendly-fire
policy remain authoritative. See [the rewind contract](../networking.md#historical-hit-registration-ns8-protocol-28).

## 2. Simulation contract

Declare a class **per capability**. One entity may have a transform, a use action and a health component.
Each field has one writer per role and tick. For example, a crate declares Contact for motion and Commit
for its pickup transaction. A door declares Scripted for its collider and Commit for its lock.

| Class | One rule | Shipped examples |
|---|---|---|
| **Input** | Advance explicit state from fixed-tick commands on the server and the controlling client's private copy. Restore and replay outstanding commands after a correction. | Advanced movement, wield phase, driven chair. |
| **Contact** | The server advances the physical object. A client in direct interaction advances a bounded, swept approximation from an authoritative seed inside its own replay set. Other clients observe it. | Carried or pushed crate, footing, released box, corpse grip. |
| **Scripted** | Given the authoritative parameters, binding and tick, return the pose and point velocity without callbacks. | Constant sofa, lift, rotating door, plate, animated collider, free-flight projectile geometry. |
| **Commit** | Validate and apply the state change once on the server. A client may preview an input through a keyed tentative effect and resolve it from the result. | Grants, fire acceptance, damage, AI, stock, spawns, linked switches, rewards. |
| **Observed** | Sample timestamped authoritative state on the room's common observation clock. Publish movement-query and hit geometry according to the declared masks. | Remote players, NPCs, uninvolved props, ragdoll bones, passengers. |

Observed is also the default viewing mode of another player's Input or Contact entity.
Lag compensation is a **server query service** over these classes, not a sixth owner or simulation loop.

A proposed `SimProfile` maps capability IDs to schema version, shape descriptor, movement/hit masks,
state codec, step or pose evaluator, attachment points and presentation binding.
A registry adapts the existing Advanced profile and shipped Cogito components at room bind.
Author registration runs for runtime archetypes as well as authored scene nodes.
Use compact server-issued handles scoped to room, generation and lifetime. Resolve a persistent ID once.
The current door registry explicitly handles collisions in `id.hash()`. A hash alone is insufficient identity.
`Networking/net_world_state.gd:41–59`, `docs/networking.md:817–825,919–929`.

Every movable gameplay collider in the shipped rooms must resolve to one descriptor at bind.
A static pose is a valid descriptor. A game-supplied procedural mover can explicitly declare Observed.
Fail content validation for a shipped animated collider without a provider, naming its scene and node path.
Custom offline controllers acquire no new abstract method. A custom online profile may select authoritative
observation for an unsupported controller. The demo release gates exercise the fully predicted profile.

### Prior art and the choice for this engine

- Valve's Source SDK keeps player history, accounts for view interpolation and network latency, bounds the
  rewind and rejects discontinuous history. Adopt the bounded historical query and extend its occluders to
  the physical cover Daedalion lets players move. [Valve's lag-compensation implementation](https://github.com/ValveSoftware/source-sdk-2013/blob/master/src/game/server/player_lagcompensation.cpp)
- Psyonix describes fixed ticks and input buffering for Rocket League. Blizzard describes deterministic
  gameplay systems and composition in Overwatch. The transferable part is keeping input-driven rules,
  timing and state explicit. Neither establishes determinism for Daedalion's Jolt scene.
  [Psyonix's physics presentation](https://media.gdcvault.com/gdc2018/presentations/Cone_Jared_It_Is_Rocket.pdf) · [Blizzard's gameplay architecture talk](https://gdcvault.com/play/1024001/-Overwatch-Gameplay-Architecture-and)
- Photon Fusion's physics add-on distinguishes forward simulation from resimulation and can invoke the
  engine's physics simulator during replay. Unity Netcode for Entities supports per-client prediction
  switching and documents inconsistent interactions when only part of a set rolls back. Send a coherent
  seed for our small interacting set. [Fusion physics add-on](https://doc.photonengine.com/fusion/v2/addons/physics-addon-2.0) · [Unity prediction switching](https://docs.unity.cn/Packages/com.unity.netcode%401.4/manual/prediction.html) · [Unity partial-snapshot cases](https://docs.unity.cn/Packages/com.unity.netcode%401.3/manual/prediction-details.html)
- netfox separates rollback ticks and event presentation. Its physics guide also makes manual engine
  stepping an explicit dependency. Adopt the separation and verify the backend locally.
  [netfox physics guide](https://github.com/foxssake/netfox/blob/main/docs/netfox.extras/guides/physics.md) · [netfox rewindable actions](https://foxssake.github.io/netfox/latest/netfox/nodes/rewindable-action/)

## 3. Godot 4.7.2 / Jolt feasibility

### What the installed binary actually did

**Measured here.** `/usr/bin/godot`, `4.7.2.stable.arch_linux.ed1daf0bf`, headless, 60 Hz,
Ryzen 7 5800X3D as reported by the binary. Probes used a minimal GDScript project in a memory-backed
PCK with the same Jolt setting as `project.godot:286–288`. No project or scratch file was written.
These were engine tests. They did not run the complete Daedalion scenes.

1. Created two `World3D` instances. Both returned valid, distinct space RIDs.
   Reflected `PhysicsServer3D`, `PhysicsServer3DManager`, `World3D` and the extension interface.
   The actual singleton returned `false` for `has_method("space_step")`, `"step"` and `"_step"`.
   `PhysicsServer3DExtension._step` is a backend implementation callback.
   `space_create`, `space_set_active`, direct queries, `body_test_motion`, `body_get_state` and
   `body_set_state` are available to GDScript.
2. In physics frame 5, toggled a falling body's space inactive/active 24 times.
   Y stayed **11.9728240967 m** through all toggles. At the next engine physics frame it was
   **11.9592580795 m**. Space activation controls participation in scheduled physics.
   The project already uses that property to freeze empty rooms. `docs/networking.md:378–387`.
3. `Engine.physics_ticks_per_second` returned 60. `physics/common/physics_interpolation` was false
   in the probe. Tick rate controls engine scheduling. Physics interpolation supplies rendered poses
   between scheduled ticks. Neither supplies a private 3D step or solver-state restore.
   [Godot physics interpolation](https://docs.godotengine.org/en/stable/tutorials/physics/interpolation/physics_interpolation_introduction.html)
4. In one physics callback, moved a query box by 1 m three times and ray-tested the old and new
   positions immediately. A `BODY_MODE_STATIC` RID missed at the old position and hit at the new
   one on **3/3** moves. A `BODY_MODE_KINEMATIC` RID given three successive targets still read
   its initial X = 5 m throughout the callback. Use instantly positioned static RIDs in the private
   query space. PR8 already distinguishes an immediate pose from Jolt's next kinematic target.
   `Networking/net_support_motion.gd:170–199`.
5. The existing PR1 probe advanced a character sweep three times in one engine frame and observed a
   stale floor flag after teleporting. Advance value-state contacts explicitly on every replay solve.
   `docs/dev/prediction-plan.md:219–233`, `CogitoObjects/cogito_movement_collision.gd:111–145`.

### Repeatability after a public-state restore

Created a static floor, a free rigid box at Y = 12 m, and two touching 1 m boxes near X = 4 m.
The upper stack box started 0.12 m off-center with angular velocity `(0.05, 0.2, 0.1)` rad/s.
At frame 5 saved transform, linear velocity, angular velocity and sleeping for all three bodies.
Recorded the next 20 ordinary engine ticks. Restored those four fields on the same RIDs at frame 25
and compared the next 20 engine ticks at equal offsets using serialized state and position error.

| Body | Bit-exact state ticks | Maximum position error | Position error after 20 ticks |
|---|---:|---:|---:|
| Free box | 20/20 | 0 m | 0 m |
| Lower stack box | 0/20 | 0.130 mm | 0.121 mm |
| Upper stack box | 0/20 | 0.287 mm | 0.231 mm |

Three fresh processes produced the same original 20-tick trace hash,
`58078733f5f532d1829943da14ae6a828b952b7616f8e5322d2054ddcd3a3759`, and the same restore results.
The stack stayed within 0.3 mm in this fixture. Even immediate readback of the entire restored tuple
differed at byte precision. The probe did not isolate rotation normalization, persistent contacts,
constraint state or solver caches as the cause. It establishes repeatability for this scene on this
machine and a concrete limit on restoring through the public body fields.
The room save code restores the same kinds of public values. `Networking/net_bodies.gd:20–37,42–61`.

### Replay cost

**Native Jolt replay cost for 1, 5 and 20 bodies: unavailable for all three.**
There is no public operation to time for N private native steps in a frame.
Waiting N engine frames would also advance the rest of the simulation.

**Measured fallback.** Timed 12 application-level ticks in a single engine physics callback.
Each tick swept each box 3 cm downward onto a floor and 3 cm horizontally, accepted the travel,
and published its transform to a static query RID. Boxes were spaced 1.5 m apart.
Reused a motion-parameters object and result. For each K, reset the poses, warmed 32 batches,
then timed 240 batches. Repeated in a fresh process. Timing excludes initial reset and scene creation.

| Boxes K | 12 ticks p50, two runs | 12 ticks p95, two runs | Amortized µs per tick, p50 / p95 range |
|---:|---:|---:|---:|
| 1 | 100 / 99 µs | 108 / 103 µs | 8.25–8.33 / 8.58–9.00 |
| 5 | 515 / 517 µs | 560 / 566 µs | 42.92–43.08 / 46.67–47.17 |
| 20 | 2,129 / 2,126 µs | 2,192 / 2,470 µs | 177.17–177.42 / 182.67–205.83 |

Each of the 272 repeats per size reproduced its final poses byte-for-byte within each run.
Every downward sweep hit. The final engine physics-frame number was still 1.
The last column divides batch percentiles by 12. It is not a distribution of individually timed ticks.
This fixture excludes the avatar kernel, mutual box contacts, angular sweeps, checkpoint decode,
history copies, animated geometry, rendering and the server. Twenty boxes alone exceeded the
whole-owner 2 ms correction budget at p95. Five boxes fitting this fixture does not certify five in Lobby.

### Implementation consequence

Use an isolated **query** space with shared immutable shape resources and private RIDs.
Mirror room collision geometry and volume descriptors at bind. Update moving proxies to tick T
before querying T. Keep a map from proxy shape to stable entity, material, collision masks and attachment.
A replay must never move a live door, notify an Area, wake a real body, advance an AnimationPlayer or
change a ray used by another player. Dispose of RIDs and history on room retirement.

For free Contact bodies, integrate gravity, bounded angular motion, damping and local contact intent at fixed dt.
Sweep convex gameplay hulls, remove inward normal velocity, slide the remainder and cap iterations.
Handle initial overlap and angular clearance explicitly. A translational sweep alone misses a rotating corner.
Use conservative angular substeps or a swept enclosing hull followed by an overlap test.
Retain the last unpenetrating pose when a sweep exhausts its budget.

Server Jolt still integrates free bodies, restitution, buoyancy and coupled constraints once per authority tick.
Use the same authored parameters and bounded player-contact law on both peers.
Frictional stacks, impacts from unseen bodies, spinning concave objects and bone chains will diverge.
Correct from the server's actual result. Predict the interaction point and support displacement that matter
to the player. The accuracy and cost gates apply to those quantities as well as the object center.

A living NPC or remote player supplies a time-indexed hull and point velocity. Advance it between samples
for a bounded horizon and solve the owner against it one-way. Local contact cannot steer remote input,
run AI or simulate its next attack. Player/player blocking remains a profile choice.

## 4. Tick, interaction and reconciliation rules

### Tick order and checkpoint

1. The room assigns one **simulation tick T**. Advance scripted colliders, consume at most one fresh input
   per actor, resolve attachments and contact intentions in stable order, and complete authority physics.
   Seal poses, hit history and owner checkpoints at the same documented boundary.
   Godot's physics callbacks and Jolt integration have distinct phases. If the completed dynamic-body state
   is readable at the next synchronization boundary, publish the sealed previous tick with that tick's ack.
   Test a falling crate and a moving avatar together to detect a one-tick skew.
2. Preserve the current repeated-command and sequence contract. Held input advances time, a gap discards
   obsolete commands, and neutral expiry releases controls. Edges execute once. A later tick can carry the
   same ack and a different world. Retain `last_fresh_tick`, disposition, discontinuities and uint32 unwrap.
   `Networking/net_input_source.gd:5–17,36–64,75–88`, `docs/dev/prediction-plan.md:297–331`.
3. Freeze one canonical command before simulation, including aim, ordered edges, equip generation,
   bounded grip rotation, action context and sampled observation tick. Give a discrete request its
   originating sequence and ordinal. If it arrives on channel 2 before channel 1, queue it to the
   corresponding accepted command within the receive window. Expire or reject an unrecovered dependency.
   Keep server-timed minimum holds and revalidate reach, eligibility and revision at commit.
4. Owner block **v6** carries binding, room epoch, actor life, pose revision, rate, tick, ack, last fresh tick,
   disposition, discontinuities, profile/schema revision, set generation and authoritative event watermark.
   Retain v5 movement fields at sufficient precision, including active shape, posture, support-local point,
   velocity, mode timers, stamina and modifier generation. `Networking/net_owner_state.gd:5–84,136–197`.
5. Include a sorted, bounded **set of records at T**. Each carries handle, lifetime, capability ID/version,
   authoritative state and dependencies. A Contact record includes pose, linear/angular velocity, sleep/freeze,
   current grip/ground parent, local attachment, last contact normal and any integrator memory needed by the next tick.
   Include mass/hull/material profile revision, spring state where applicable and authoritative external impulses.
6. Input records add private wield generation, cooldown, reload start/end, ammo type, projected magazine seed
   and last resolved actions. Seated records carry seat/driver generation, local basis, velocity and turn momentum.
   Scripted dependencies name segment or clip revision and effective tick. Explicitly encode removal, replacement,
   attachment break and an empty set. Never encode RIDs, scene paths from a client, mutable inventories or a live chart.
7. Reliable spawn/resync installs the handle dictionary and module manifest. Each ordinary private checkpoint
   is independently decodable against that acknowledged manifest. Send the records that must roll back together
   atomically. Split public pose traffic separately. If transport fragmentation is unavoidable, assemble by
   tick/set generation and accept only complete checkpoints. Request a bounded resync for missing dependencies.
8. At the next owner tick compare the acknowledged predicted post with the sealed post, including membership
   and attachment. Restore the entire set on mismatch. Replay contiguous pending commands and intervening
   confirmed inputs/events in effective-tick order. Only then sample/advance the next live command.
   Retain 128 input/post slots and the 24-command cap. A room, incarnation or forced-pose change starts a new scope.
   `Networking/net_prediction.gd:285–307,397–469,572–587`, `Networking/net_players.gd:758–773,796–811`.

Compare discrete fields exactly. Start at 2 cm origin, 0.10 m/s velocity, 1 cm local grip/support point,
and 1° body orientation, retaining PR9's tighter aim, stamina and timer comparisons.
Also compare the displacement of the actual support/grip point under rotation and the side of a blocking plane.
A contact, attachment or eligibility change corrects even below a distance tolerance.
Compare every eligible ack and retain accumulated error across matches. `docs/networking.md:558–582`.

### Selecting and transferring the contact set

- Build a candidate set from a confirmed or pending grip, a support point, direct hull sweeps and touching
  neighbors. Rank grip and load-bearing support first, then direct contacts, then one hop of stack neighbors.
  Break ties by stable entity handle. Start with **four additional bodies per owner**, plus the Input actor.
  The server derives its set from its own observations. A client's suggested handle can request a seed only
  inside validated room interest and reach.
- Enter from the newest valid **authoritative** sample at or before the replay tick. Walk the saved observations
  forward to the predicted tick. A newly touched entity can enter locally before the server has observed contact.
  Mark it provisional, retain its seed and membership changes in history, and reconcile the next confirmed set.
  With no usable seed, collide against the observed conservative hull and request the dependency.
- Retain contact for six clear ticks after separation. On a throw, keep the released body for up to 12 ticks,
  ending earlier on a confirmed impact, loss of interest or higher-priority support. Continue collecting public
  samples while predicting. Exit to the buffered observation trajectory using the normal visual correction.
  A stale public row cannot overwrite an active predicted pose.
- Overflow bodies are read-only moving obstacles. Keep the actor and its direct grip/support live.
  Report overflow, missing seeds, proxy age, history loss and replays separately.
  A settling stack may exceed the cap. Qualification fixtures for a held box, two-box stack, sofa, lift
  and one blocking actor must meet the gates without overflow or an authority-following interval.
- Two players may predict the same crate privately. For an exclusive grab, the server orders valid requests
  by eligibility tick and deterministic tie-break within that tick, commits one holder and increments the grant
  generation. The loser cancels the grip and replays from the common result. A late release from an earlier
  generation has no effect. Recheck death, disconnect, travel, pickup, break distance and snap-slot release.
- Pushing is nonexclusive. Collect both actors' horizontal contributions from the same pre-contact body state.
  Sum in stable order, cap the net impulse, and apply once to Jolt. Opposing equal pushes cancel.
  Tangential contact has zero normal contribution. A local copy knows its own push and the last confirmed
  external motion. A second player's unseen input can cause a correction. It cannot cause two authoritative impulses.

### Carry, footing, motion and seats

Compute eye-to-marker distance, size offset and grip orientation from the simulated actor on both peers.
For the online grip, carry the previous feasible target by the change in anchor pose, then sweep the object
to the new target. Apply a bounded, damped correction to residual displacement. This feed-forward term
lets an unobstructed held box follow a turn immediately without requiring an arbitrarily stiff spring.
The collision query covers the object's hull and rotation. Keep the authored break distance, throw limits,
self-exclusion and stamina policy. A wall can stop the box before the raw hand target.

For display, compose the grip relative to the owner's presented hand, including unsampled local look where
clearance permits. Use a conservative clearance bound from the latest solve between physics ticks.
Collision, shield position, targeting and throw origin use the simulation pose.
A dragging grip drives a reduced local hull and its attachment point. The observer and server retain the full skeleton.

For a floor or ledge, store a local attachment and sweep the difference of its world positions at T−1 and T.
Apply the existing jump/step-off point-velocity policy. A stack may move or turn under the player without
changing the player's simulation class. A conflicting authoritative contact corrects both bodies together.
`CogitoObjects/cogito_movement_collision.gd:472–501,616–631`, `docs/player-controller.md:70–80`.

Scripted providers support constant pose, linear/eased segments, the existing sampled angular recurrence,
and a baked transform/shape track. Store parent handle, clip/profile hash, start tick, phase, direction, speed,
duration and revision. Compose ancestors at the same tick. An interruption samples the preceding curve at
the boundary and starts a new segment there. Retain the full replay and hit-history interval on revisions.
Bake only collision-relevant value tracks. Gameplay method tracks, sounds, links and arbitrary script code run
through Commit. A procedural mover can publish authoritative samples with the Observed collision policy.
Preserve the Lobby lift's authored delay, 2.614 m travel and three-second timing. `docs/networking.md:644–669`.

Plate occupancy still counts eligible players and weights on the authority. A down/up transition starts a
short collider track. Sweep rising motion against occupants and pause or limit it when blocked.
Publish any changed phase. Test a foot on the rim, a weight remaining after a player leaves, an NPC passing,
and an ascending jump. A silent baseline installs both tread and durable switch state.

Seat assignment, swap and exit are validated transactions. An accepted seat binds the actor to its marker.
Predict bounded seated look locally. The driver's Input module uses the existing axis, damping and momentum
rules. Passengers render relative to the same vehicle pose. A physical vehicle supplied by a game uses a
declared Contact adapter or Observed motion. The shipped movable chair must pass the predicted-driver gate.

### Presentation and discrete events

Use one monotonic room-clock estimate per connection. Fit offset and drift to server timestamps and
round-trip samples. The default observation tick is estimated server time minus 100 ms, with at most
50 ms extrapolation before holding. All observed avatars, bodies, bones, riders and effects sample this
clock. The owner's predicted tick and the server's commit tick remain explicit. Current body and avatar
timelines each derive playback from their own arrival time. `Networking/net_body_timeline.gd:24–45`,
`Networking/net_snapshot.gd:102–112`, `Networking/net_world_state.gd:70–105`.

For **every continuous correction or role change**, capture the last displayed transform, install the new
simulation target immediately and express the remaining visual displacement in the attachment frame.
Multiply translation by `2^(-render_dt / 0.050)` and slerp the residual rotation toward identity by the
same half-life. Rebase a child once if its parent changes. Compose parent smoothing once for hand/box,
platform/rider and vehicle/passenger. Live aim receives no rotational correction from this filter.

Keep the previous display continuous where clearance allows. Limit an ordinary offset to 0.25 m by
sweeping the displayed shape toward its safe target. For a larger continuous handoff, preserve the first
frame and rate-limit the excess toward the 0.25 m envelope before normal decay. Apply this rule by error
magnitude to all entities. Use a declared discontinuity or a genuine pre-replay root error over 1 m for
a snap. Scope change, unsafe penetration and despawn clear the offset. Record the cause.
The RC camera clearance sweep and 50 ms decay provide regression fixtures. `Networking/net_prediction.gd:521–553,633–657`.

One tentative-effect ledger keys feedback by `(binding, actor life, command/request, capability, ordinal)`.
Automatic fire also carries a cadence occurrence so two shots cannot alias a held sequence.
It supports `start`, `confirm(authoritative_id, tick)` and `cancel(reason)`. A late confirm can bind a
temporary visual to the official spawn. A rejected action stops its loop, removes its ghost and restores
its displayed value. Audible sound already heard cannot be undone. Use short reversible cues or defer
irreversible feedback such as a kill marker. Retries reuse the same key. Baseline installs are silent.

Replay computes desired effect IDs without playing them. Diff once after the final live result.
Confirmed IDs survive subsequent movement rollback until their scope expires. A movement ack alone is
insufficient evidence that a reliable transaction failed. Use explicit results or a complete resolved-action
watermark with outcomes. Preserve existing private recipient and revision checks.
`Networking/net_interactions.gd:227–268,475–530`, `Networking/net_combat_events.gd:42–85`.

## 5. PvP hit registration and cover

Store a per-room ring of completed authority collision frames at 60 Hz.
Start with **32 ticks of storage** and a **200 ms maximum rewind**. Retain extra frames to bracket interpolation
and to diagnose clamped requests. Store living player/NPC hit shapes, stance, shape enable bits, parent/seat,
solid moving props, held shields, door/plate revisions and blocker creation/removal.
Share immutable shape definitions. Maintain lifetime intervals for objects removed during the history window.

For each sampled fire command record the fractional **observation tick actually displayed**.
The server derives the actor, legal aim and muzzle/eye from its accepted shooter command.
Validate the reported observation tick against the connection's clock estimate, measured latency,
accepted command age, configured interpolation delay and plausible snapshots sent to that peer.
Use server-derived timing for an implausible hint. Clamp to the permitted history interval.
For the new server-now clock, the expected age at consumption is approximately upstream transit
plus server queue age plus negotiated observation delay. Do not subtract interpolation a second time
from a tick that already denotes the rendered view.

Evaluate the shot from the authoritative shooter's command pose against historical target and cover
geometry in a read-only query space. Interpolate between valid neighboring records.
Choose the first eligible solid intersection along the ray or bounded melee sweep.
Check a muzzle embedded in cover. Apply current life, damage and friendly-fire policy before committing once.
The target's own predicted pose is private to its client and has no standing in the hit decision.
An automatic shot generated on held input gets its own server-derived event time.

A carried box shields its holder if its **historical authoritative hull** intercepted that shot.
Rewind box, holder and moving cover together. An actual wall stays solid.
The shooter's unconfirmed grab, a victim's cosmetic hand offset and a present-day door pose cannot change that result.
Keep the shipped carry restriction on wield use. `Networking/net_wield.gd:135–145`.
For a missing blocker record, require a conservative current obstruction check or reject the historical query.
Never interpolate across teleport, travel, respawn, shape replacement or a new lifetime.
Record accepted view age, clamp reason, first blocker and outcome for test comparison.

Apply rewind to player hitscan and bounded melee in 1.4. NPC decisions and attacks run at server time.
Ballistic rounds launch from an accepted command and sweep forward through the authority world each tick.
Use tentative owner muzzle/flight feedback. Never award a second historical hit for a projectile impact,
an explosion overlap or a thrown rigid body's later collision. Preserve server attribution and the configurable
element-contact policy. `Networking/net_projectiles.gd:220–269`, `docs/networking.md:1213–1217,1345–1352`.

## 6. Baselines, budgets and offline compatibility

**Archived measurements.** MP11's release-hardware sign-off table still says pending.
The checkout contains earlier ENet and file-bus reports. These are real measurements of the listed
fixtures, not acceptance of this design. The headless probes in section 3 are the only new engine timings here.
`docs/dev/multiplayer-plan.md:280–291`, `docs/testing.md:347–387,404–414`.

| Archived fixture, Ryzen 7 5800X3D | Laboratory | Lobby |
|---|---:|---:|
| ENet, 1 player, 16 ms, steady. Server tick p95 / total egress | 1.225 ms / 30,640 B/s | 0.811 ms / 25,317 B/s |
| Same run. Owner checkpoint / p95 per correction | 568 B / no correction sample | 568 B / 0.692 ms |
| ENet, 1 player, 150 ms, contacts. Replay p95 per correction / active suspensions | 1.603 ms / 1 | **5.977 ms / 6** |
| ENet, 8 players, 150 ms, steady. Server tick p95 / total egress | 4.979 ms / 743,382 B/s | 3.845 ms / 695,316 B/s |
| Same eight-player run. P1 downstream | 92,860 B/s | 86,928 B/s |
| File bus, 1 player, 16 ms, later steady run. Server p95 / P1 downstream | 1.262 ms / 30,878 B/s | 0.846 ms / 26,094 B/s |

Sources: `reports/measure-20261129T022243Z-g01x06aa.md:1–16`,
`reports/measure-20261129T025049Z-a273uhoq.md:1–16`,
`reports/measure-20261129T024833Z-b8ef9s45.md:1–25`,
`reports/measure-20261129T084044Z-hszhbwd3.md:1–16`.
The contact report predates the last RC contact changes. Its suspension counts establish a workload to repeat.
A 68-byte fallback block alone is evidence of a fallback run. It cannot demonstrate a cheap predicted solve.

The NS9 row in section 0 sets the binding 1.4 GDScript budgets. The following CPU and bandwidth targets guide NS10.

**CPU targets.** On the agreed minimum client at 150 ms, require p95 **≤2.0 ms per nonempty owner
correction**, including decode/install, reconstruction of query proxies, actor, wield and all Contact bodies.
Also publish p50/p95/p99/max per correction, per replayed step and per physics tick, including zeros
in the last population. Use at least 200 forced, representative corrections per workload and separately
report the organic rate. On release hardware target server p95 ≤12 ms and p99 ≤16.67 ms at the tested
eight-player load. Record worst callback interval, engine peak, memory and live-step cost separately.

**Bandwidth targets.** Start with the MP plan's **64 KiB/s per-client steady downstream** target, demo
matrix through eight visible players, and **≤12 KiB/s upstream**. Meter entry bursts, corpse motion and
retransmission separately. Historical eight-player steady traffic already exceeds the downstream target.
Budget and pack remote avatars as well as new private records. Do not finance the added block by silently
lowering observation quality for an opponent or shield. `docs/dev/multiplayer-plan.md:168–174`.

**Estimate.** Four 64-byte packed Contact records at 25 Hz add 6,400 B/s to one owner before envelope,
wield and transport overhead. V5 alone costs 14,200 B/s at 568 × 25. An awake mannequin can already add
15,680 B/s of serialized row payload to an observer. Keep bone arrays out of the owner checkpoint.
Target ≤1,100 B for a common private application packet. Measure actual datagrams and fragmentation
under the selected ENet MTU. Use separate bounded public batches and acknowledged immutable descriptors.
`docs/networking.md:553–556,1282–1295`, `docs/testing.md:408–414`.

**Offline gate.** Hashing the 18 checked-in traces plus the precision manifest in runner order reproduced
`a0f2bf7a14e28601964cf21e41c199ec2345268b6cb399920cb4a7f0f0e9dc86` **here**.
This was a file digest, not a fresh gameplay run. CI must execute both fixed-fps laps and compare the full
motion/save fingerprints, plus the ladder and swim digests. Do not regenerate the fixtures to pass a stage.
`tests/player/golden_input.gd:5–24`, `tests/player/golden_runner.gd:25–60,164–172`,
`tests/player/golden/precision.csv:1–19`, `tests/player/volume_golden_runner.gd:4–7,37–45`.

NS7 changes offline exit placement as specified in section 0. Install the registry, histories, proxies and effect ledger only
for an online role. Preserve offline `player_push_force`, `move_and_slide`, carry, plate slider/load, door
timing, animation-finished roll, saves and mod callbacks. Keep existing shared math in its original order.
The deliberate nonidentities are **online**: a swept grip, bounded shove, driven plate, tick-clock reload/roll,
approximate contact physics and a historical PvP hit can differ from a solo Jolt/chart run.
A wire-format change does not require a solo save migration. Read existing multiplayer body, segment,
vendor and corpse saves into fresh runtime baselines. Never serialize pending effects or rewind history.
`docs/player-controller.md:13–26,35–43,73–80`, `Networking/net_bodies.gd:20–61`,
`docs/networking.md:247–254,654–662,1307–1310`.

## 7. Stages and release gates

Sizes include tests. Dependency order runs from top to bottom. **Each merge** runs `tools/check.sh`
for lint, warnings, gdUnit, offline demo smoke and multiplayer, plus the affected real ENet dedicated and
listen scenarios. Keep memory/file impairment coverage. A file-transport pass cannot substitute for ENet.
Stage new adapters alongside the existing path, compare through normal entry points, switch the shipped
profile and delete the old online path in the stage that proves its replacement.
`docs/dev/prediction-plan.md:511–519`, `tools/check.sh:14–16,62–87`.

| Stage and release | Size | Principal files and work | Automated acceptance | Manual GUI test |
|---|---|---|---|---|
| **NS0 — baseline and fixtures · 1.4 · implemented** | M | `tests/net/{process_measure,memory_peer}.gd`, `tests/player/prop_route.gd`, `tools/check_multiplayer.py`. Add grip error, contact membership, observed tick, per-correction CPU and outcome counts. Preserve original routes. | Reproduce v20, distinguish 68/568 B, repeat section 3 probes, capture offline digest, capture 16/150 ms carry and shield baselines. New regression fixtures record known RC outcomes until their owning stage switches them. | Film owner and observer turning with the box, crossing the sofa, plate and barrel, and firing at moving cover. |
| **NS1 — declarations and room time · 1.4 · implemented** | L | New simulation profile/registry and room clock. Adapt `Networking/{net_entities,net_players,net_snapshot,net_bodies,net_body_timeline,net_world_state}.gd`. Audit shipped scenes and runtime archetypes. | Every shipped blocking shape resolves once. Body/avatar/attachment at the same observation tick agree under reorder. Sleep, freeze/wake, interest, late join and independent travel pass. Offline allocates zero simulation services. | Ride the Lobby lift with another player, switch rooms, return and compare rider, mesh and markers. |
| **NS2 — coherent checkpoint and feedback · 1.4 · implemented** | L | `Networking/{net_config,net_session,net_owner_state,net_command_channel,net_players,net_prediction,net_interactions}.gd`. Introduce v6 framing, action results, scoped history and generic tentative effects. | Round-trip a mixed set and independently advance the next commands. Drop/reorder whole and partial batches, repeat an ack, wrap sequences, replace a lifetime. No private records to observer, no duplicate effect. Old protocol rejected before spawn. | Reconnect with held input, open a UI during a prediction, travel while an action is pending. |
| **NS3 — tick-addressable colliders · 1.4 · implemented** | L | Generalize `Networking/{net_support_motion,net_support_rotation,net_door_motion,net_world_state}.gd`, `CogitoObjects/{cogito_door,cogito_pressure_plate,cogito_movement_collision}.gd`. Add constant, segment and baked-track adapters. | Sofa brush gives zero suspension. Compare door/lift/track poses at T−1/T/T+1, including reversal, parent motion and late join. Plate walk, jump and multiple occupancy pass, cap and tread agree. Remove the frozen tread and fixed-switch test. | Reverse a lift under two riders, squeeze past an animated door, step onto/off the plate with a crate left on it. |
| **NS4a — contact replay core · 1.4 · implemented** | Part of XL | Private room query RIDs, swept value-state Contact, coherent bounded set, push and footing. Retires 06–09. | Box, moving stack, overflow, at-rest and forced-correction fixtures. Report the 200-correction cost separately from organic routes. | Ride and push a crate, cross the sofa and plate, graze and sprint past the Laboratory barrel at 16/150 ms. |
| **NS4b — movement eligibility and external contacts · 1.4 · implemented** | Remainder of XL | Moving ledges (03), free fall (01), effective-tick external impulses (16), one-way NPC and remote actor hulls (18). | Moving lip, lethal threshold, explosion replay and blocking-mask tests. | Cross a moving ledge, land, take an explosion and brush a moving NPC. |
| **NS5 — grips, throws and handover · 1.4 · implemented** | L | `Networking/{net_carry,net_bodies,net_npc_corpse,net_prediction}.gd`, `Components/{Interactions/CarryableComponent,PlayerInteraction/CarryHandler}.gd`. Use shared grip/throw state and attachment presentation. | Meet grip-distance, wall, race, observer and rest gates below. Competing grabs yield one grant. Duplicate release spends once. Losing a grant while pressing primary never fires the weapon. Hip/neck remain addressable. | Flick, crouch, rotate, carry through a doorway, throw, grab from the other side and drag both corpse grips. |
| **NS6 — wield and world commits · 1.4 · implemented** | L | `Networking/{net_wield,net_wield_profile,net_wield_view,net_combat_events,net_projectiles,net_spawner,net_vendor,net_elements}.gd`. Migrate fire/reload, ammo wheel, launch binding and remaining transaction presentations. | Same-tick eligible fire/reload feedback with network delivery held. Reject or interrupt without permanent ammo, ghost, beam or duplicate sound. Race pickup, dispenser and vendor stock. One impact, one recovered pickup. Verify damage, elements, death and quests through ordinary receivers. | Reload while moving, switch ammo with a full inventory, buy the last item from two windows and fire a recoverable dart. |
| **NS7 — seats, drivers and actor contacts · 1.4 · implemented** | L | `Networking/{net_seats,net_avatar,net_players,net_npc_state}.gd`, `CogitoObjects/cogito_vehicle.gd`. Move seat-relative motion, drive and passenger presentation to declared adapters. | Driver responds in the sampled tick after grant. Contested swap has one occupant. Blocked exit resolves safely. Driver disconnect, passenger motion, remote-player masks and solid-profile NPC/player hull tests pass. | Two players contest the office chair, drive/turn with a passenger, exit by a wall and cross paths on foot. |
| **NS8 — historical PvP queries · 1.4 · implemented** | XL | The room seals registered shapes in `Networking/{net_hit_history,net_hit_shape}.gd`. Player rifle and melee use `net_hit_query.gd` through `net_combat_events.gd` and `net_wield.gd`. Projectile and thrown-body impacts use the live authority world. | Analytic moving-target, crouch, door and carried-shield fixtures agree with recorded historical geometry. Bound old/future stamps. No cross-life hit, missing-cover passthrough, double damage or live-world transform change. Friendly fire on/off and listen/dedicated agree. | Strafe and shoot both ways at LAN and WAN RTT, raise/lower a box as cover and close a door across the shot. |
| **NS9 — release qualification · 1.4 · host ENet matrix passed, pending maintainer sign-off** | M | `tools/{release_gate,release_soak}.py`, per-cell Markdown/JSON and resumable ENet matrix, offline digests and RC 02 retirement. [MP11 host measurements](../testing.md#ns9-host-qualification), [sandbox](../testing.md#ns9-sandbox-proof). | Full gates, soak, hardware matrix and offline digest pass. Publish CPU, bytes, correction populations, overflow and scene counts. Ship defaults on. No tag with a failed functional, PvP or budget gate. | Maintainer signs both topologies at 16 and 150 ms, compares captures with NS0 and checks solo/new game after disconnect. |
| **NS10 — optional native backend and sectors · 2.0** | XL | A profile-selected native physics predictor if justified, plus sector-backed registry bindings under the world-streaming plan. | Prove private stepping, full state restoration, cross-build correction bounds, export support and end-to-end cost before selecting native physics for a profile. Rerun the same 1.4 contracts and restore the section 6 targets relaxed in NS9: non-contact owner replay p95 ≤3.0 ms and eight-player server tick p95 ≤12 ms. | Repeat stack, vehicle, shield and grip tests across a streamed sector boundary. |

**NS9 sustained-fire abort (resolved).** The Laboratory authority used to exit with SIGABRT after
20 accepted rifle hits against Wall89 in one binding: per-query Jolt bodies in the rewind space. The
rewind space now keeps persistent parked proxies. On the host ENet run the separate Laboratory fire cell
accepted 32/32 historical shots against Wall89 with no server exit. The gate keeps this case independent
of churn and the smaller fire fixture. Protocol 28 and the shipped defaults remain in effect.

**Protocol.** NS1 bumped `NetConfig.PROTOCOL_VERSION` **20 → 21**. Body batches carry the receiver's room subscription and the same authority tick as avatars and support segments. The v5 owner
checkpoint remains 68 B (core) or 568 B (full). See the [NS1 audit and measurements](../testing.md#ns1-declarations-and-room-observation).
NS2 advances protocol 21 → 22. Admission checks a schema digest. The v6 private header is 96 B and the avatar-only checkpoint is 612 B. Additional records share the same tick, ack and replay suffix. See [owner checkpoints](../networking.md#owner-checkpoint-v6-protocol-22).
NS3 advances protocol 22 → 23 for Scripted rows and retained baselines. NS4a advances protocol 23 → 24 for Contact records. NS4b advances protocol 24 → 25 for timed impulses, actor displacement and observed hulls. NS5 advances protocol 25 → 26 for command-bound release and rotation and the private spring record. NS6 advances 26 → 27 for command-scoped fire, the private wield phase and room-tick ballistic flights. Keep content version and save layout
independent. Continue testing explicit server/client prediction opt-outs and a listen host with no prediction ring.
`Networking/net_config.gd:5–7,39–52`, `Networking/net_session.gd:100–107`,
`tests/net/net_owner_codec_test.gd:21–114`, `tools/check_multiplayer.py:1267–1308`.

### NS4a qualification

A successful interaction that changes the owner's pose revision becomes visible to result
listeners after the owner installs that revision (or a newer one). The reliable result
and the 25 Hz pose stream can arrive in either order. This uses the existing protocol 24 fields.

On the headless working-copy machine the moving stack rider reached 1.63 cm p95 at 16 and
150 ms. The single crate under sustained bounded pressure reached 0.82 cm p95 at both RTTs.
The second delivered rest pose agreed in position, rotation and velocity. The 200-correction
four-body fixture exceeded 2 ms p95. Profiling and minimum-client qualification remain open
before release. NS4b covers the external-impulse path.

### NS4b qualification

At 16 and 150 ms RTT the memory fixture climbed the moving door with zero matched-ack
p95 error. On the pushed crate, climb error was 0.72 and 0.36 cm respectively. The
1.4 N·s blast on a crate supporting the player produced 2.06 cm p95 at both RTTs,
against the NS4a diagnostic of 3.84 cm at 16 ms. The authority debited health once.
The loss fixture recovered a 4 mm impact from a post-impact checkpoint after withholding
snapshots for 20 and 140 ticks. Falling through the threshold, changing gravity, and
following a declared displacement used the shared movement solve. The ordinary
offline fall chart remains covered by the original golden digest and two threshold cases.

Organic replay CPU at 150 ms remains a qualification item. In the full defaults run the
p95 was 7.799 ms on sofa (+21.9% against the NS4a reference of 6.4 ms) and 7.867 ms
on barrel_push (+2.2% against 7.7 ms). Two isolated NS4b repeats gave 6.084/6.869 ms
on sofa and 8.231/8.581 ms on barrel_push. The higher barrel run exceeded its reference
by 11.4%. The four-body, 12-command fixture measured 2.883 ms p95 for 200 corrections.

### NS0 baseline numbers

**Sandbox, file transport, 2026-11-29.** Godot 4.7.2/Jolt on a Ryzen 7 5800X3D,
dedicated server, movement defaults on. P1 carried the crate. Shield added P2 as the
shooter. Carry and shield measured seven seconds each, the Lobby and Laboratory prop
routes three. Carry achieved mean upstream/downstream delays of 16.8/16.7 ms at nominal
16 ms RTT and 83.3/83.5 ms at 150 ms RTT (±10 ms one-way jitter on the latter).

Each cell below gives **p50/p95/max in cm**. Offline measures the physical spring on the
same scripted route. Server measures its own body and carry destination at each tick.
Display measures the submitted crate pose against the owner's predicted hand each frame.
All three use the body origin, which is the attachment driven by CarryableComponent.

| Route | Held phase | Offline | Server 16 | Display 16 | Server 150 | Display 150 |
|---|---|---:|---:|---:|---:|---:|
| carry | pickup | 13.6/81.5/81.6 | 9.6/68.0/81.5 | 48.8/81.4/81.4 | 9.6/68.0/81.5 | 56.9/81.4/81.4 |
| carry | walk | 34.9/45.2/45.5 | 36.7/45.5/45.8 | 65.4/109.6/111.7 | 36.7/45.5/45.8 | 67.2/136.5/141.0 |
| carry | turn | 92.8/103.2/103.5 | 94.3/104.5/104.7 | 197.4/241.3/244.1 | 94.3/104.5/104.7 | 210.4/308.1/313.1 |
| carry | crouch | 69.2/96.0/98.6 | 69.4/101.2/103.6 | 167.7/239.3/241.8 | 69.4/101.2/103.6 | 234.0/310.8/311.6 |
| carry | rest | 27.9/91.0/91.0 | 25.7/90.8/90.8 | 130.9/236.7/236.7 | 25.7/90.8/90.8 | 240.5/310.1/310.1 |
| carry | wall | 72.6/72.8/85.1 | 50.2/50.2/85.5 | 50.2/165.0/231.6 | 50.2/50.2/85.5 | 50.2/266.6/306.8 |
| carry | release | — | — | 50.2/50.2/50.2 | — | 50.2/50.2/50.2 |
| shield | pickup | 13.6/81.5/81.6 | 9.6/68.0/81.5 | 45.0/81.4/81.4 | 9.6/68.0/81.5 | 56.7/81.4/81.4 |
| shield | walk | 45.1/46.8/46.8 | 45.3/46.8/46.8 | 109.7/120.1/120.2 | 45.3/46.8/46.8 | 142.5/173.2/173.5 |
| shield | turn | 91.1/97.2/97.4 | 91.1/97.2/97.3 | 183.5/238.9/239.6 | 91.1/97.2/97.3 | 185.6/312.9/321.2 |
| shield | rest | 1.7/45.7/83.5 | 1.7/43.6/83.5 | 1.5/165.0/227.9 | 1.7/43.6/83.5 | 4.8/261.6/309.0 |

The previous `server_anchor_cm` paired the client's delayed display with a cached server
destination. Measuring both endpoints on the server gives carry p50/p95/max of
50.2/98.7/104.7 cm across all held ticks at either RTT. Open-space display error remains
130.9/239.3/244.1 cm at 16 ms and 187.3/308.1/313.1 cm at 150 ms. A 90° turn in 24 ticks
moves the target along a 2.3 m radius (1.8 m marker plus half the crate width). The spring
drives velocity at 10 times the positional error. With movement, the offline turn alone
reaches 103.5 cm. Online, command delivery and 100 ms of rigid-body playback delay add
visible lag. Median observed crate age was 7 and 12 physics ticks, respectively.

The carry stop lasts 19 commands. At its last command the errors were 8.6 cm solo, 7.8 cm
on the server and 39.4/119.2 cm on display. For a settled comparison, the 30 shield frames
at commands 380–409 had p95 of 1.64 cm solo and on the server, and 0.97/0.98 cm on display.
Across the full shield route, display p50/p95/max was 45.3/217.9/239.6 cm at 16 ms
and 74.1/274.4/321.2 cm at 150 ms. Server p95 was 94.4 cm at each RTT.

The wall row includes approach and contact. In the held position the crate centre stopped
at z = −6.425 m. The online ray clamped the hand to the wall face at −6.925 m. The shorter
offline interaction ray left the hand at −7.152 m. These are distances to the current
CarryHandler target. NS5 specifies a separate feasible target for its wall test.

| Route | RTT ms | Held solo frames / server ticks / display frames | Excluded without local hold or grant, same order | Additional display frames outside server grant |
|---|---:|---:|---:|---:|
| carry | 16 | 275 / 275 / 274 | 145 / 146 / 146 | 1 |
| carry | 150 | 275 / 276 / 270 | 145 / 145 / 145 | 6 |
| shield | 16 | 395 / 393 / 391 | 25 / 28 / 30 | 0 |
| shield | 150 | 395 / 390 / 382 | 25 / 30 / 38 | 0 |

Carry had 85 held wall-contact ticks and one confirmed throw per run. The release row
covers 3/6 client frames after the throw command while the server still held the grant.

| P1 route | RTT ms | Active suspensions | Resets/resumes | Correction µs p95 (n) |
|---|---:|---|---:|---:|
| `carry` | 16 | 0 | 0/0 | 886 (1) |
| `carry` | 150 | 0 | 0/0 | 1824 (1) |
| `shield` | 16 | 0 | 0/0 | — (0) |
| `shield` | 150 | 0 | 0/0 | — (0) |
| `sofa` | 16 | unsupported_contact ×2 | 0/2 | 1432 (10) |
| `sofa` | 150 | unsupported_contact ×1 | 0/1 | 2924 (10) |
| `plate_walk` | 16 | 0 | 0/0 | — (0) |
| `plate_walk` | 150 | 0 | 0/0 | 2496 (2) |
| `plate_jump` | 16 | 0 | 0/0 | — (0) |
| `plate_jump` | 150 | 0 | 0/0 | — (0) |
| `barrel_graze` | 16 | 0 | 0/0 | — (0) |
| `barrel_graze` | 150 | 0 | 0/0 | 1165 (1) |

The shooter's four viewed blockers were holder, holder, crate, crate. The accepted RC
results were holder, miss, crate, holder. Both reload sequences yielded one confirmed
start and one rejection. The sofa route crossed 4.60 m and also brushed the planter
beyond the sofa. Plate walk travelled 2.55 m, plate jump rose 0.85 m and barrel graze
travelled 2.79 m. Empty correction populations have no percentile. See the
[fixture definitions and reproduction commands](../testing.md#ns0-regression-routes).

### Quantitative acceptance

- **Carry (maintainer, 2026-11-29).** Online keeps the offline carry feel: the same spring
  (`CarryableComponent`), without the network delay. At 60 physics Hz, test 16 and 150 ms RTT with
  ±10 ms WAN jitter, 90° turns, walking, crouch and stop. Each rendered frame after grant, compare the
  owner's displayed attachment point with the OFFLINE reference trace of the same command sequence
  (`tests/player/offline_grip_runner`): **p95 ≤2 cm, max ≤5 cm** at both RTTs, per phase. The absolute
  distance to the hand target is reported as a diagnostic only (offline itself reaches ~1 m on a
  90°/0.4 s turn). First turn response by the next rendered frame, including while new body packets are
  withheld. In the wall fixture compare to the offline wall trace, with ≤5 mm penetration. Test both a
  thin door and a rotating long box. A frozen box and a metric comparing the mesh to itself must fail.
- **Push/brush.** Preserve `plate_walk` travel ≥1.6 m and `barrel_graze` travel ≥2 m. On a level
  floor with no other forces, a grazing/sprinting brush gives no upward shove, ≤2 cm unintended rise
  and no throw event. The incremental horizontal push obeys the authored bounded normal law.
  Sustained head-on input must displace the barrel. Test two opposing inputs and a weight on the plate.
  `tests/player/prop_route.gd:5–29`, `tools/check_multiplayer.py:1299–1307`.
- **Agreement.** Compare at the same server tick or displayed observation tick. At rest within two delivered
  poses, target ≤2 cm and ≤2° for rigid transforms and ≤0.10 m/s velocity. Keep the existing end-to-end
  thrown-box 3.5 cm ceiling and 40-bone corpse checks at 2 cm/3°. While riding, target p95 ≤2 cm error
  at the support point and zero contact-triggered avatar suspensions. `docs/networking.md:1522–1528`.
- **Correction.** Force 0.30 m error while turning, carrying and firing. Require the independently
  replayed final state, preserved aim, one live effect and zero replay RPCs, damage, debits or impulses.
  A 0.25 m ordinary visual offset decays below 1 cm in 250 ms. Verify first-frame continuity on a
  larger valid handoff, wall clearance and an immediate hard reset on teleport.
  `tests/net/net_prediction_test.gd:20–92,275–331`, `tests/net/net_prediction_handoff_test.gd:44–97`.
- **PvP.** Use a recorded server trajectory with deliberately different present-time and view-time results.
  Require the expected hit/miss and first blocker on every scripted shot, including a shield that has already
  moved when the shot arrives. Exercise left/right peek, muzzle against a wall, stance change, target death,
  respawn, capped timestamps and repeated fire commands. A successful current-time-only implementation
  must fail at least one fixture.
- **Measurement.** Run both rooms, 1/2/4/8 players, 0/16/150 ms nominal RTT, at least 60 s per cell,
  through real ENet with defaults on. Add dense contact, active corpse, grip and contested-body workloads.
  Use dedicated + two clients and listen host/client for behavior, with late join and fresh reconnect.
  Extend the current targeted-route topology restrictions for multiplayer contention. Record achieved delays,
  CPU/affinity, engine build, samples, bytes per direction, fragments, p99/max, proxy ages and budgets.
  `tests/net/process_measure.gd:215–224,264–319,360`, `tests/net/memory_peer.gd:38–77`,
  `tools/check_multiplayer.py:1464–1519,1525–1563,1731–1756`.
- **Coverage.** Keep allocation, repeated-ack, wrap, loss-of-all-four-copies, platform reversal, life and
  scope tests. Replace assertions that mandate an obsolete handoff or confirmed-only cosmetic reload
  with assertions on the new behavior. Retain rejection, once-only spend, silent baseline and privacy checks.
  `tests/net/net_prediction_alloc_test.gd:11–52`, `tests/net/net_prediction_test.gd:92–118,171–250`,
  `tests/net/net_prediction_support_test.gd:137–190,247–277`, `tests/net/net_physics_actions_test.gd:62–118,254–276`.

## 8. Open decisions and recommended defaults

| Risk or open decision | Recommended default |
|---|---|
| Full rigid rollback versus approximate prediction | Ship stock Godot with the swept predictor. Keep the server's full physical result. Reconsider a native backend only with restoration, export and budget evidence. |
| Long chains or poor minimum-client performance | Start K = 4, one neighbor hop, 24 replay ticks. Profile the avatar first as the archived contacts run already crosses 2 ms. Reduce repeated queries and pack state before raising caps. Make any overload visible in reports. |
| Collider fidelity for unusual content | Exact static/track geometry for the shipped rooms, convex hulls for movable props, bounded angular checks and a reduced corpse grip. A game's explicitly Observed procedural object supplies a conservative collision proxy. |
| Fairness behind cover | Start with 100 ms interpolation, 200 ms hard rewind and historical moving cover. Publish a histogram of allowed shot ages. Evaluate a shorter cap in blind PvP tests before changing it. |
| Avatar body blocking | Preserve shipped pass-through for player locomotion and independent hittable player shapes. Opt-in solid profiles must pass head-on and doorway contention tests. |
| Eight-player traffic and hardware | The 1.4 provisional ceiling at eight is 128 KiB/s downstream per owner. The 64 KiB/s native target requires work. The archive exceeds it. Publish measured supported load and any proposed budget change for explicit sign-off before tagging. |
| Content and version upgrades | Preserve old solo and multiplayer saves. Resolve saved stable IDs and rebase motion on load. Require matching live schemas. Retire all prediction, effects and hit history at binding/lifetime changes. |
| Scope of 2.0 | Defer native arbitrary-joint prediction, sector streaming and tooling for additional game profiles. The declaration contract, carry, contacts, moving supports, driving, unified feedback and PvP rewind ship in 1.4. |
