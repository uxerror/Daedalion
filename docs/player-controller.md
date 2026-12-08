Based on the Cogito wiki page Player Controller (https://codeberg.org/Phazorknight/Cogito/wiki/Player-Controller) by Philip Drobar and contributors, MIT.

# Player controller

Instance [cogito_player_advanced.tscn](../addons/cogito/PackedScenes/cogito_player_advanced.tscn) for the first-person player. `CogitoPlayerAdvanced` is the only controller shipped in 1.4. Run your level over a collidable floor and tune movement in the Inspector. Mouse sensitivity and inversion also depend on the player's saved options.

## Movement and scene layout

Godot State Charts runs three parallel branches in the packed scene. Moving handles locomotion, BodyPosture handles standing and crouching, and PushingObjects handles pushing. The controller can sprint, slide, climb stairs and ladders, sit, swim and pull itself onto a ledge. A shape cast checks clearance above and ahead before a ledge climb. The player can crouch partway up to enter a low opening. For a swimmable volume, use [water_area.gd](../addons/cogito/Scripts/water_area.gd) on an area with a collision shape and the Water physics layer. Use jump to rise and crouch to dive.

Use `no_pause_menu_states` to restrict the pause menu in specific states. Entering a state in `no_interaction_states` (Rolling and FreeFall by default) clears `is_in_interaction_state`, and the interaction component rejects input interactions and direct actions while it is false. A custom controller can expose the same `is_in_interaction_state` property to get this behaviour. The simulation eye's InteractionRaycast sets the player's reach. Carry and wieldable placement are assigned on the player interaction component. See [Interactions](interactions.md) for the child nodes and public API.

## Movement step

The demo lends its CharacterBody3D and authored standing hull to one `CharacterMotor`.
Each physics sample calls `motor.tick(command, delta)`. The motor shares the ground and air
velocity calculation, gravity and platform takeoff rules with the server and owner.
Its simulation eye is an animated marker with a separate child camera. Headless actors retain
the marker and their gameplay queries.

`LegacyMotorRig` adapts the authored chart to the ground rules. The authority and owner
run those rules through `LegacyMotorStep` with their respective contact observations.
Both solvers use `StairSweepProbe` for the stair sweep. A successful climb can damp
momentum for the next tick. `LegacyLocomotion` handles water, ladders, ledges and
their support handoffs. The motor commits the resulting pose once. The existing chart
still publishes posture changes, sounds and animation at the original points in the tick.

For a simulation starting at a physics boundary, call `capture_movement_state()` and
`capture_movement_profile()` on the configured actor. Both return independent values. Slide, jump and
stamina timer remainders are in seconds. The ladder cooldown is an integer tick count. Pass the sampled command values and fixed delta to the phases, and supply
fresh contact observations at each solve. The live actor reuses its scratch records and reads tuning
when each rule runs. The golden runner exercises checkpoint restoration during a jump and a slide.

Games overriding Advanced can keep their existing callbacks, exports and stair queries. A callback
that calls `super` runs the shared rules there. A custom movement mode can supply its own profile,
contact observations and mode memory. The fixed step supports `LADDER_CLIMBING` and
`SWIMMING`. Ladder entry remembers the shape and starts the floor-detach cooldown in
whole ticks. Looking down reverses the climb axis. Jump with outward horizontal input
applies the authored ladder jump scale. Swim stores the submerged flag and pre-swim
posture. The main velocity carries rise, dive and idle sink momentum between ticks.
Each solve receives fresh room-local volume observations. A held jump toward a static ledge can enter
`LEDGE_CLIMBING` from a jump or swim. Rise, middle and final advance by hull height,
with one crouch request between rise and final. Jump release cancels rise. The last
solve checks distance to the top, then applies auto_stand_after_climb and clearance.
With `LandingSettings.roll_enabled`, a hard landing enters `ROLLING`. The online
profile supplies `roll_duration_ticks` (60 in the demo), including on headless servers.
In solo the chart exits on `animation_finished`. With the shipped clip and
60 Hz physics, the golden roll spends 61 ticks in Rolling. In solo the AnimationPlayer
advances on idle frames, so a lower render rate can delay that exit. Online the owner seeks
the first-person clip from the remaining simulation ticks. The observer samples its mannequin
clip at the roll phase interpolated on the displayed snapshot timeline. A correction can seek
backward and a mode exit releases the clip. [NS9 controller checks](testing.md#release-measurement).

For the shipped Advanced prefab the dedicated or listen server runs the fixed step by
default. A remote owner predicts eligible ticks as soon as it has a server checkpoint.
Set `COGITO_AUTHORITY_MOVEMENT=0` on the host or `COGITO_OWNER_PREDICTION=0` on the
client for server-pose movement. A server without the kernel advertises that at spawn.

The custom controller opt-in hook is `authority_movement_profile()`. Advanced matches its shipped
scene and script. A different prefab or controller uses its own chart by default. A game
using the same on-foot rules, chart events and standing/crouching shapes can opt in from
its Advanced subclass by returning `capture_movement_profile()` from this hook. Return
`null` for custom movement that the shared step does not implement. Set your movement
exports before spawn. On-foot integrators can use `movement_grounded()` and
`movement_floor_normal()` for the committed contacts. The environment switch and
authority lifecycle are described in [Networking](networking.md#fixed-tick-authority-movement-pr1b).

On a predicting network owner, `get_aim_transform()` returns the simulation head's
world transform with current body, neck and head look. After a restore, the interaction
ray, carry marker and drop cast already follow the corrected eye when the next command
is sampled and its edges dispatched. The actor receives its final pose after the live
movement step. Movement checks the checkpoint's active hull and
clearance in the bound physics space. `movement_grounded()` and `movement_floor_normal()`
expose the predicted contacts. The camera and its viewmodel receive a decaying position
offset after reconciliation. Mouse motion received between samples keeps its current
orientation. On suspension the authored camera paths and server-pose presentation resume.
Offline aim continues to use the animated eye.

On static stairs and slides, replay restores the enabled hull, head offset, slide direction,
slide and jump timer phase, and jump history from the owner checkpoint. The online owner's
ledge query uses a separate disabled ShapeCast at the simulated pose. The shared probe uses the prefab's original cast and clearance distances.
Both peers retain the room-local target, climb stage and collider key. A segment-driven
support adds its room identity, a local anchor and point velocity to the checkpoint.
For a floor the anchor is the rider origin. For a climb it is the target on the lip.
At each tick the solver takes the difference between the two evaluated anchor positions,
sweeps carried displacement against obstructions, and solves the actor's requested motion.
Step-off clears the anchor. A supported jump takes vertical momentum from the platform at
the existing takeoff phase. Unsupported moving ledges and dynamic footing use Advanced.
The offline controller continues to take platform velocity from CharacterBody3D.

## Per-actor input and presentation

Advanced samples one `ActorCommandSource` at the start of each physics tick, before its child
state chart runs. The default local source reads the Input Map through the player's existing
`InputRouter` callback. Mouse look updates on the routed motion event. The stick uses the configured
deadzone, sensitivity and per-physics-tick rotation. Each actor owns its own source and frame.

Set `is_local_presentation` and, optionally, `input_source` **before adding the instance to the tree**.
The demo uses the default local role. Only that role registers with the scene manager, captures the
mouse and creates an active first-person view and HUD. The current camera supplies the viewport's
default audio listener. A non-local instance retains the animated eye transform, casts, spatial audio
and chart. Its default source emits stationary commands. An injected source can drive it headless.
Use `get_aim_transform()` to aim from the acting player. Use `CogitoSceneManager.get_player()` to find
the local presentation owner.

`ActorCommand` contains a sequence, movement inside the unit disc, body yaw, head pitch and
neck yaw in radians. These absolute local angles allow a later receiver to recover aim from a single
frame after a lost update. Neck yaw preserves the difference between looking and walking during
free look. The held mask supplies continuous actions such as jump, sprint and swim descent.
Ordered byte edges retain every press and release, including a complete tap between ticks.
`last_consumed_sequence` advances when the controller accepts a newer command. Repeated sequences
cannot replay an edge.

`encode()` and `decode()` use a 28-byte header plus one byte per edge. The header contains a uint32
sequence, five float32 values and a uint32 button word. Bits 30 and 31 encode the actor’s crouch
preference and suppressed input respectively.
Edge IDs come from `ResolvedProfile.action_wires`. Bit 7 marks release. Protocol 31 retains the
shipped 25 IDs in the input manifest. Remapping a control leaves these bytes unchanged.

A scripted source can use the same controller as the demo. For example, this source walks forward
along the actor's current facing.

```gdscript
extends ActorCommandSource


func sample(actor: Node, sequence: int) -> ActorCommand:
	var command := super.sample(actor, sequence)
	command.move = Vector2.UP
	return command
```

Custom offline controllers may keep their existing input handling. To adopt this contract, keep a
source per instance, sample it before movement, apply the frame's aim and held state, then dispatch
its edges once per accepted sequence. Override `neutral_command()` for rig-specific look axes and
`get_aim_transform()` for the actor's eye origin. The shared `ActorCommandSampler` collects routed events, samples the selected profile and
emits mouse motion immediately. `LegacyActorControls` applies look to the demo rig and forwards
local view events to its HUD.

The demo owner restores a protocol-31 `OwnerCheckpointSnapshot`. `MotorReplayStep` runs the motor phases against historical query geometry and private state. Replayed ticks share the authority locomotion rules and publish one value-state commit each. The new static actor follows committed ground/air transitions in its composed chart. See the [module contracts](modules.md).

The posture, sprint, stamina, bunny-hop, slide, stair and landing modules use the motor schedule. The authority publishes the clearance from its committed solve. Owner replay restores those latches, the stamina budget, fractional timers and takeoff speeds before evaluating pending commands. The demo keeps the authored chart, eye and footstep presentation.

Jumping with no stamina meter is permitted. Sprint normally requires an available meter. Profiles that enable sprint without stamina set `SprintSettings.admit_without_spend` explicitly. Crouching from a sprint enters sneaking when slide is disabled.

## What other scripts can rely on

`CogitoPlayer` is the abstract base. An area that receives a body can test `body is CogitoPlayer`. For code outside the scene, `CogitoSceneManager.get_player()` returns the registered player or null. Advanced registers the local presentation owner when it becomes ready.

- Set `player_interaction_component_path`, `body_path` and `head_path` relative to the player root. Keep the interaction component a direct child. The head anchors objects such as the lockpick minigame. The body supplies orientation for saves and scene connectors.
- Assign `player_hud` to a `CogitoHud` implementation. The supplied `CogitoPlayerHudManager` handles hold progress and inventory visibility. Interfaces restore the player's `gameplay_mouse_mode` on close.
- To drop inventory into the level, call `drop_item(slot_data)` with an `InventorySlotPD`. It checks clearance with `item_drop_shapecast` and returns whether placement succeeded. A custom controller can override it.
- A custom controller implements `create_new_state()` and returns a `CogitoPlayerState` subclass. The supplied state is `CogitoPlayerAdvancedState`. Its population methods save and restore controller-specific movement as well as shared player data. Call `setup_attributes_and_currencies()` during setup and `setup_elements()` for elemental effects.
- `pause()`, `resume()` and `override_gravity()` have empty base implementations. Override them to suspend movement during loading or death and to respond to gravity zones.

The included scene has health, stamina, oxygen, sanity, visibility and strength. See [Attributes](attribute-system.md), [Elements](elements.md) and [Saving the player](saves.md).
