# Daedalion 1.4.0

This release adds multiplayer to the Advanced demo and keeps independent travel between levels.

## Breaking changes

- Multiplayer peers must match protocol 28 and the server’s content version. Eligible owners receive a 612-byte avatar-only v6 movement checkpoint plus records for active capabilities. See [Networking](networking.md#owner-checkpoint-v6-protocol-22).
- Multiplayer worlds use layout 1 with separate world, level and player records in the v2 JSON envelope. Solo slots keep their 1.3.1 format. Import a solo slot into a new world to designate its owner. See [Saves](saves.md#multiplayer-saves) and [world generations](save-format.md#multiplayer-world-generations).

## Added

- Other players' mannequins hold their equipped weapon or tool in the right hand. Rifle and pistol flashes appear at the visible muzzle. [Multiplayer wieldables](networking.md#wieldables).

- Server-side lag compensation for player rifle fire and melee uses up to 200 ms of room history, including moving doors, carried cover and seated opponents. The server can opt out with `--lag-compensation false`. [Historical hit registration](networking.md#historical-hit-registration-ns8-protocol-28). The cap is the server setting `max_rewind_ms` (`--max-rewind-ms`, default 200).

- Host a listen session or join by address from the Multiplayer menu. Players can travel independently between Lobby and Laboratory. The Linux dedicated server includes a config, operator commands and a systemd unit. See [Networking](networking.md) and [Dedicated server](dedicated-server.md).
- The server owns interactions, inventories, equipment, damage, respawns, NPC perception and combat. Players can carry rigid objects and drag replicated corpses by a grip. World checkpoints retain level state and personal progression across restarts. See [Networking](networking.md).
- Owners predict on-foot motion, including stairs, slides, ladders, swimming, ledge climbs, landing rolls and door-driven moving supports. Corrections replay pending commands. See [Player controller](player-controller.md#movement-step).

## Changed

- Eligible fire and reload give immediate owner feedback. The ammo wheel can exchange a full magazine in a full bag when the incoming reserve frees enough space. A fired dart keeps its mesh through server confirmation and observers see one impact. [Wield input and world commits](networking.md#wield-input-and-world-commits-ns6-protocol-27).

- Held objects follow the local hand with the offline spring response. Players can rotate, throw and drag a corpse by the hips or neck while the server validates the grant. [Carry and release](networking.md#carry-release-and-grip-transfer-ns5-protocol-26).

- Dedicated and listen servers run fixed-tick movement for the shipped Advanced prefab by default. Clients can opt out independently. See [owner prediction](networking.md#owner-prediction-and-replay-pr3pr8).
- The resumable release gate measures both demo rooms, contact, carry, contested props, corpse motion, driving and fire. It publishes per-cell CPU and bandwidth margins and a reconnect/travel soak. [Qualification commands and sandbox results](testing.md#release-measurement).
- Reconnecting players no longer leave profiles for freed automatic pickup areas on observing clients.
- Owner and observer roll animations now follow the simulated roll phase through corrections. The offline clip uses its existing finish callback.

## Fixed

- Spatial interaction prompts follow moving objects on every rendered frame instead of every physics tick, including replicated bodies, moving platforms and sliding doors on joined clients.
- A joined player's throw keeps its speed as it approaches a surface and follows the impact through to rest.
- Interacting with a box that requires more strength shows its pickup hint and leaves the box in place.

- A player joining a reopened server world can pick up and move an object that was carried before the save.

- A joined player's sideways barrel now lifts off a floor and wall together during pickup. A sharp turn releases it on the same physics command as solo play, including the final spring velocity.

- A joined player's released rigid body continues on the owner's presentation clock through the end of predicted flight. This removes the backwards jump into older body samples after a throw or moving drop.

- A connected player can flick the camera while carrying a barrel. The barrel follows the physical spring and keeps its grip through turns that succeed in solo play.

- The multiplayer carry check now verifies that the server applies the same command sequence as the offline reference. A stalled test process could previously add or skip a movement step and produce a persistent grip error in the comparison. [Carry regression](testing.md#ns5-carry-release-and-handover).

- Standing up from a seat checks space for the full standing player in solo and multiplayer. A blocked exit now keeps the player seated and displays `Exit blocked`. The seat's leave placement is still tried first; `AUTO` uses a fixed ring of nearby points instead of a random navmesh search.

- Replacing the flashlight battery now plays its latch sound.
- The `Explosion_01` prefab now hits players, NPCs and interactables. Its collision mask only covered the environment layer before, so its player damage and push never ran. Each body is affected once per explosion, and rigid bodies get a central impulse. Every instance has its own growing collision shape. Before, all instances shared one shape resource.
- Sliding platforms carry the single-player camera smoothly at different frame rates, including when the Lobby lift starts and stops.
- A prediction-enabled client follows server poses when the host disables the movement kernel. Reconnects and forced pose changes clear stale movement history. See [Networking](networking.md#owner-checkpoint-v6-protocol-22).

# Daedalion 1.3.1

Bug fixes for NPC combat. No breaking changes; the save format is unchanged.

## Fixed

- A joined player's throw keeps its speed as it approaches a surface and follows the impact through to rest.
- Interacting with a box that requires more strength shows its pickup hint and leaves the box in place.

- An NPC hit by a projectile was sent towards the level origin: projectiles fired by the pistol, the NPC blaster and throwables had no origin. Projectiles and thrown objects now record where they came from and who fired them (`CogitoObject.shooter`).
- Hits were ignored while an NPC was Alerted, Investigating or Searching. A hostile NPC shot by the player now chases that player from any calm state (including Idle); other hits alert it again towards the attacker. Use `CogitoNPC.attacker_of()` to find who caused a hit.
- An NPC that started a chase without investigating first fired from its holstered weapon, so shots came out of its body. A chase now draws the weapon, and an attack never fires a holstered weapon.

# Daedalion 1.3.0

Changes are relative to Cogito 1.2.0. Projects moving to this release should follow the [migration guide](migration-1.2-to-1.3.md).

## Breaking changes

- Godot 4.7.2 is the target. The project resources and import settings use the 4.7 format.
- `CogitoPlayerAdvanced` is the only bundled controller. Saves made with `CogitoPlayerSimple` appear as broken slots and cannot be converted.
- The Advanced save-state class was renamed from `CogitPlayerAdvancedState` to `CogitoPlayerAdvancedState`.
- Player detection uses `is CogitoPlayer`. Custom controllers must register with the scene manager and supply a `CogitoHud` implementation for `player_hud`.
- Replace the QuickAudio dependency with the `CogitoAudio` autoload. Update custom damage handlers to accept amount, source, hit direction and hit position.
- New saves use v2 JSON. The project name gives Daedalion its own user data directory. Existing Cogito profiles need an explicit transfer.

## Added

- [Interaction actions](interactions.md) let controllers query a component's choices and run one directly. HUDs and interactables can use the public player and interaction contracts.
- [Quickslot sets](quickslots.md) support arbitrary entry counts, data-driven actions, custom views and a radial wheel with submenus, including ammo choices.
- [Element states](elements.md) model buildup, resistance, heat, fuel, wetness, cold, shock and poison. Actors can slow, freeze, struggle or panic. The HUD shows their states. Four Laboratory stands demonstrate the reactions.
- [Save slots](saves.md) publish transactionally and identify objects by persistent ID. New snapshots distinguish a removed pickup from an object added in a level edit. New Game resets the playthrough and death reloads the newest valid save.
- [gdUnit4 suites and CI](testing.md) cover gameplay and persistence. Local checks include lint, engine warnings and three demo smoke scenes.

## Changed

- `PlayerInteractionComponent` delegates to targeting, carrying and wieldable child nodes. The player exposes node paths, item dropping, mouse mode, pause, resume and gravity hooks.
- Spinners follow angular motion from the mouse or stick and show the current input direction. The demo selects its own settings through `cogito/settings/settings_file`. Projects can use the addon without DemoScenes.
- The scene manager delegates slot storage, indexing, player and scene persistence, and transitions to helpers. Its public autoload API stays available.
- **Included from Cogito after 1.2.0.** `CogitoAudio` plays one-shot sounds and chooses layered `CogitoMusicState` resources by priority. SFX and Music feed Master. Saved bus volumes apply on load, and NPCs can request combat music.
- **Included from Cogito after 1.2.0.** Quests use `CogitoQuestObjective` resources with reveal, completion and failure conditions. Flag groups, the flag Inspector and objective localization support more complex quest progress.

## Fixed

- A joined player's throw keeps its speed as it approaches a surface and follows the impact through to rest.
- Interacting with a box that requires more strength shows its pickup hint and leaves the box in place.

- Overlapping saves and scene changes are guarded. A failed load leaves the current game available. Invalid slot names cannot corrupt history. Compatible legacy binary states convert during a successful save.
- Restoring health updates displays without triggering damage, loot or death again. Equipped ammo, magazine charge, empty inventory positions and quest progress restore with their saved owners.
- Burn damage passes the full `damage_received` arguments. Buttons and switches accept shorter and longer damage calls. NPCs handle unfamiliar attackers and ignore their own burn damage as an alert source.
- The player's `no_interaction_states` (rolling, free fall) now block interactions; the check was always false before.
- Carrying blocks unrelated direct actions. Listing pickup actions has no gameplay side effects. Other fixes cover elemental transitions, NPC chase range, search markers, loot rows and gamepad scrolling.
- Included from Cogito after 1.2.0 are fixes to quick load after transitions, the options menu, ledge climbing with hold-to-crouch and closing a door locked while open.

## Removed

- The Simple player scene, controller and state script were removed.
- The former sound plugin was removed from the dependency list. Cogito credited [QuickAudio by Bryce Dixon](https://github.com/BtheDestroyer/Godot_QuickAudio).
