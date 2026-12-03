# Multiplayer sessions

Daedalion 1.4 gives each admitted identity a server-owned Advanced player and private inventory. The server simulates world interactions, pickups, shared containers, vendor transactions and equipped items. It also simulates rigid bodies, grants exclusive carry and seat ownership and drives vehicles from their occupant’s movement commands. Hitscan, melee and ballistic impacts resolve in the shooter’s server world. The server owns survival meters, damage, death and individual respawns. It also owns NPC perception, combat, loot and draggable corpses. Offline death uses the existing save-slot reload screen.

## Release qualification in 1.4

Protocol 29 uses authority movement, owner prediction and historical hit registration by default.
Operators can select server-pose movement with `COGITO_AUTHORITY_MOVEMENT=0`, disable local prediction
with `COGITO_OWNER_PREDICTION=0`, or set `lag_compensation=false`. NS9 measures the defaults.
At 150 ms the GDScript owner budget is 3 ms p95 per nonempty non-contact correction and
10 ms for contact. At eight players the server budget is 12 ms p95 and 16.67 ms p99. Each owner
has 12 KiB/s upstream and 64 KiB/s downstream through four players, rising to 128 KiB/s downstream
at eight. A published cell includes its correction population, replay depth, suspension reasons,
payload counters and margin. A full qualification requires the real-ENet matrix and soak on release
hardware. See [running the gate and reading its report](testing.md#release-measurement).


Listen hosts and dedicated servers publish transactional world saves on request, on a dirty autosave interval, after departures and at orderly shutdown. Reopening a named world restores its last complete generation and each returning identity's private profile.

## Multiplayer menus

Open **Multiplayer** from the demo main menu. On **Host**, select a saved world to
continue or enter a new world name. The list shows last save time (UTC), generation
and the number of saved player profiles. Set the UDP port, capacity and friendly
fire. To import, select a solo slot, enter a new world name and choose **Import solo
save into new world**. The authenticated host receives the copied solo profile.
The source slot stays available for offline Continue.

On **Join**, enter your player name, host address and port. The menu remembers the
name and the ten most recently attempted endpoints in `user://net/recent_servers.cfg`.
Select a row to fill the form. Activate it to join, or remove it from history.
Client keys remain in `user://net/identity.cfg`. Cancel works through connection,
authentication and initial loading. A lost server or host kick returns you to the
main menu, where you can immediately start solo, host, or join again.

Online pause shows names, level titles and round-trip time in milliseconds.
The listen player has zero RTT and transports without RTT report a dash.
**Kick** on a listen host asks for confirmation. Dedicated operators can publish
`kick.request` with an ID or exact display name. Use the ID for ambiguous names.
Each open roster subscribes to a reliable server snapshot up to once per second.
With every panel closed the server sends no roster snapshots. At most one list of
public records is sent per watching client per second, independent of physics rate.
[Dedicated operator guide](dedicated-server.md)

### Replace the menus

The stock EasyMenus scene is an adapter to `CogitoNet.menu`. Games can replace it
and observe `status_changed(message)` before calling any startup method.

| API | Contract |
| --- | --- |
| `CogitoNet.menu.join(address, port, label)` | Validates and remembers the endpoint and label, calls `CogitoNet.join`, tracks admission, loading and local avatar readiness. |
| `CogitoNet.menu.host(config, intent)` | Calls `CogitoNet.host` then starts travel in the committed or configured room. Pass `"new"` or `"continue"` to check the selected action under the writer lock. |
| `menu.worlds()`, `menu.solo_slots()` | Read-only lists for the host screen. Set `menu.save_dir` to choose the listen directory. Each world row contains name, saved (Unix seconds), generation and players. |
| `menu.host({"world": name, "import_slot": slot}, "new")` | Runs the MP9 solo import before level binding. The lower-level API is `CogitoNet.import_solo(slot, player_id)`. |
| `menu.player_name()`, `menu.recent_servers()`, `menu.forget_server(address, port)` | Access preferences independently of identity credentials. |
| `menu.cancel()`, `CogitoNet.cancel()`, `menu.leave()` | Cancel a pending menu join or flush and leave an established game. The latter loads the game's configured main menu. |
| `CogitoNet.roster.updated(rows)`, `roster.watch(open)` | Subscribe while showing a roster and unsubscribe on close. Rows contain player_id, peer_id, display_name, level and ping. |
| `roster.kick(player_id)` | Local authority operation. Confirm with the operator before calling. Unavailable on clients. |

The menu API retires the launching scene when its local avatar is ready. The custom
menu can display `menu.return_message` once on return and clear it. Games managing
their own scene lifecycle can use the lower-level facade directly.

## Try the Laboratory

Run from the project root. On the host machine, open a listen session with a playable first-person view.

```sh
nice -n 19 godot --path . -- --host --port 7777
```

On another machine, join using the host's LAN IP. On the same machine, substitute `127.0.0.1` and give each process its own `XDG_DATA_HOME` to keep identities and saves independent. Walk, turn, jump and crouch. The other window shows the moving mannequin.

```sh
nice -n 19 godot --path . -- --join 192.168.1.10 --port 7777
```

For a dedicated session, start the simulation first and use the same join command from each client.

```sh
nice -n 19 godot --headless --path . -- --server --bind 0.0.0.0 --port 7777
```

For a two-machine test, pass an SSH destination and optional UDP port to the helper. It copies the project with rsync to `~/daedalion`, imports it with the remote `godot`, and runs the dedicated server in the foreground. Use a LAN hostname or IPv4 address your client can resolve. The script prints the local join command. Use the world's `stop.request` for an orderly shutdown before closing the SSH session. Both machines need compatible Godot builds and the host needs the selected UDP port open.

```sh
tools/run_lan_test.sh maintainer@192.168.1.10 7777
```

## Open a session

Connect to `CogitoNet.session_ready` and `CogitoNet.session_failed` **before** opening a session. A listen host or dedicated server can become ready during the opening call. A client becomes ready after the server admits it, its local identity is saved and its initial roster is available.

```gdscript
# Listen host on a LAN interface. Use the host machine's actual address.
var err := CogitoNet.host({
	"bind": "192.168.1.10",
	"port": 7777,
	"max_players": 4,
	"display_name": "Sam",
})
```

```gdscript
# On a different instance of the game
var err := CogitoNet.join("192.168.1.10", 7777, {"display_name": "Alex"})
```

Both calls return an immediate Godot `Error`. A client receiving `OK` can still fail asynchronously during connection or admission. Call `disconnect_session()` to leave or shut down. A lost server or rejected handshake also returns the client to offline mode.

| `mode()` | Authority | Local identity |
| --- | --- | --- |
| `Mode.OFFLINE` | Local | Empty. The singleton uses the engine's offline peer and adds no children, timers or frame callbacks. |
| `Mode.LISTEN_HOST` | Server | One admitted player on peer 1 |
| `Mode.CLIENT` | Remote server | Assigned on admission |
| `Mode.DEDICATED` | Server | Empty, including when clients are present |

Use `is_server()`, `is_online()` and `is_dedicated()` to query these roles. `is_online()` includes a client waiting for admission. `is_server()` is true in offline mode.

`players()` returns copies of admitted records with `player_id: String`, `peer_id: int` and `display_name: String`. `player_for_peer(peer_id)` and `player_for_id(player_id)` return a record or an empty dictionary. `local_player_id()` returns the local ID or an empty string. `local_player()` returns the local network avatar once spawned. Offline, during admission, and on dedicated it returns null. Subscribe to `local_player_changed(actor)` to bind a local view or clear it on removal. A roster entry can exist before its scene has loaded. `CogitoSceneManager.get_player()` continues to resolve the local presentation owner. Use `player_joined(player_id)` and `player_left(player_id)` for roster changes. `peer_rejected(peer_id, reason)` runs on the server and `session_failed(reason)` reports a refusal to the client. Treat display names as labels. Connection IDs can change on every join.

## Dedicated server

From the project root, start a loopback server with a private world directory.

```sh
nice -n 19 godot --headless --path . -- --server --bind 127.0.0.1 --port 7777 --max-players 8 --save-dir user://net/server
```

The dedicated CLI loads the Laboratory by default. Supply `--level res://path/to/level.tscn` to select another local scene. A successful boot writes `NET READY port=7777` to stdout. Invalid configuration or a bind failure exits with a nonzero status. A normal build recognizes `--server` after `--`. An export with the `dedicated_server` feature selects the same role automatically. You can also select the scene explicitly.

```sh
nice -n 19 godot --headless --path . res://addons/cogito/Networking/dedicated_server.tscn -- --server --config server.cfg
```

Use a Godot ConfigFile with a `[server]` section. CLI options override file settings in any order. Programmatic hosts and `start_server(config)` take the same keys in a dictionary.

```ini
[server]
bind="127.0.0.1"
port=7777
max_players=8
save_dir="user://net/server"
content_version="my-game-1.0"
friendly_fire=true
respawn_delay=10.0
```

| Key | Default and meaning | CLI override |
| --- | --- | --- |
| `bind` | `127.0.0.1`. Supply a local interface IP for LAN access, or `*` for all interfaces. | `--bind` |
| `port` | UDP 7777, valid range 1–65535. | `--port` |
| `max_players` | ENet supports up to 4095 remote connections. Omitting the limit requests that ceiling. A listen host counts its local player, allowing up to 4096 total. | `--max-players` |
| `save_dir` | `user://net/server`. Give each server its own writable directory. | `--save-dir` |
| `world` | `default`. One directory name below `<save_dir>/worlds`. | `--world` |
| `autosave_seconds` | Dirty autosave interval on both authorities, in seconds. Default 60. Zero disables periodic saves. | `--autosave-seconds` |
| `profile_command` | Empty. Dedicated one-shot administration before transport startup. | `--profile-command 'list'` or `--profile-command 'rebind OLD NEW [force]'` |
| `import_slot` | Empty. A named solo slot to copy into a new world before binding its first level. | `--import-slot` |
| `import_player` | Empty. Dedicated import requires an explicit recipient player ID. | `--import-player` |
| `content_version` | The `version` string from `addons/cogito/plugin.cfg`, compiled in as `NetConfig.CONTENT_VERSION` so exports need not include the plugin config. A game can supply its own release or content hash instead. Set the same value in client join credentials. | Config file |
| `level` | First scene for a new world. The server sends each client its own level path. | `--level` |
| `level_residency` | `stream` (default), `keep_visited` or `preload_all`. Applies to both server roles. | `--level-residency` |
| `preload_levels` | Array of scene paths or UIDs, default `[]`. In `preload_all`, add `"auto"` to follow transition zones transitively. | `--preload-levels` (comma-separated, e.g. `auto` or `res://a.tscn,res://b.tscn`) |
| `level_grace_seconds` | Keep an empty level live for this many seconds, default 60. Zero processes an empty room on the next authority tick. | `--level-grace-seconds` |
| `travel_timeout_seconds` | Maximum time for preparation/checkpoint and for client readiness, default 30 seconds per phase. | `--travel-timeout-seconds` |
| `friendly_fire` | Boolean, default `true`. Allow one player to damage another. | `--friendly-fire false` or `--friendly-fire true` |
| `respawn_delay` | Finite, nonnegative seconds, default `10.0`. Zero enables immediate requests. | `--respawn-delay 1.5` |
| `display_name` | `Host` for the listen player. Clients supply their own name in join credentials, default `Player`. | Config file |

The protocol version is 29, including sessions with the authority movement switch off. Direct internet connections require the selected UDP port to reach the server. ENet support in MP0 covers native direct-address connections and LAN.

The dedicated level starts empty and simulates admitted remote avatars. Their first-person cameras, HUDs and light-meter cameras are omitted. The default demo boot prevents the menu subtree from entering the tree. Dedicated startup skips solo save recovery and cleanup, the fade panel, game options, graphics and input-map setup by Cogito's menu autoload. The engine still loads project resources, Cogito settings and the existing autoload nodes, including InputHelper, DebugLine, InputRouter, audio and quest services. The dedicated export configures a simulation main scene and strips authored presentation when packing. Room physics uses a non-rendering SubViewport. The operator guide describes the pack and service installation.

## Profile admission

Both server implementations check `network.session.hello(protocol, content, claim, digest)` on reliable channel zero. Protocol and content checks precede the digest check. Protocol 28 receives `Protocol version mismatch`. In the original demo, the digest is SHA-256 of the UTF-8 compact JSON array `[simulation_digest, NetOwnerState.VERSION, Profile.SCHEMA, Profile.WIRE_IDS]`. The first element comes from the resolved default game profile, currently `demo_full`. Static-world sessions use their own resolved simulation digest and content revision. A compatible legacy client continues to the existing identity challenge. A compatible static-world peer receives `network.session.admitted` on its session branch.

The existing server-to-client `network.session.admission_denied` RPC (`_denied`) carries the reason. A simulation mismatch adds one dictionary argument, for example `{"rows": ["movement.motor@1.0.0 <sha256>"], "complete": true}`. Each row contains the module ID, its version and SHA-256 of the canonical JSON of that module's simulation settings. The server sends a prefix in ascending ID order, limited to 256 rows and 48 KiB of UTF-8 row data including one separator per row. Godot adds RPC and Variant framing. When either limit is reached, `complete` is false. The client prints up to eight missing, extra, version or settings differences, plus a truncation notice when applicable. It compares extra modules only within the known prefix. A schema, world or clock change can produce a refusal with identical module rows. Successful connections exchange only the digest for this check.

## Save and reopen a world

Use the same `save_dir` and world name on every launch. A new world starts in
`--level` (the Laboratory by default). An existing world selects its committed active scene.
Clients use `--join ADDRESS`. Each authenticated player opens the level in their saved profile.
A new identity enters the starting level. A custom authority bootstrap calls
`CogitoNet.player_world.travel.start(CogitoNet.starting_level(fallback))` after session readiness.
With `preload_all` the opening call has already bound the starting room.

```sh
nice -n 19 godot --path . -- --host --world expedition
nice -n 19 godot --headless --path . -- --server --world expedition --save-dir /srv/daedalion
```

Use **Save** in the listen host's pause menu. The button shows progress, then the result.
On either authority a local operator can create `<world>/save.request`. Requests are polled
about once per second. The result appears on stdout, for example `NET SAVE OK generation=2`.
A successful manual save resets the autosave deadline. Clients have no save or load control.

Both authorities check for dirty state at `autosave_seconds` (60 by default). Zero turns off
this timer. The first visit, admissions, departures, entity publication, NPC health/death,
element flag changes, inventory/wallet and container revisions, and quest ledger commits
mark the world dirty. At the deadline the server also compares each connected player's pose
(displacement of at least 0.25 level units), crouch, death and meters (one unit or a changed
maximum) with its committed record. Ambient NPC wander, rotating views and free body motion
are captured alongside the next change. An empty, settled world can stay at the same generation
indefinitely. Games changing private systems or custom shared data call
`CogitoNet.player_world.mark_world_dirty()` at their own mutation boundary.

A previously carried object can have an empty shared-state row. Restoring this row keeps
its interaction revision in the baseline for each new subscriber, including when the body sleeps.

A departing player's complete profile is captured before releasing their actor. The first
departure starts a 250 ms checkpoint deadline. Further departures share it, so a busy lobby
cannot postpone the first player's checkpoint. Reconnect and takeover use the latest in-memory
row, including its pose and equipment. A level unload freezes the outgoing level while its
nodes are valid. One coordinator captures the live levels, shared state and private profiles
on one server tick and owns publication. The worker writes and verifies an isolated snapshot.
Incoming gameplay can continue. The authority acknowledges only the exact departed and
unloaded rows included in a successful generation. A newer capture of the same ID stays queued.

For game code, `CogitoNet.player_world.persistence.request_save()` coalesces requests and
`save_finished(result, generation)` reports completion. The synchronous `CogitoNet.save_world()`
API still returns its immediate publication result when idle. If a worker is publishing,
the API returns `ERR_BUSY` and queues one fresh capture. A recursive call from the capture
hook returns `ERR_BUSY` without recursively scheduling that hook. Solo import is exclusive
and runs before level binding.

A write error retains the last complete generation and the pending changes. Errors appear in
the host HUD and pause menu and as `NET SAVE` lines on stderr. Retry starts after 1 second,
doubles to a 60-second cap, and captures fresh state. A successful retry resets backoff.
The operator can also request an immediate manual attempt. Games may configure
`checkpoint_msec`, `retry_initial_msec`, `retry_cap_msec`, `movement_threshold`,
`attribute_threshold` and `shutdown_wait_msec` on the authority's persistence coordinator.

### Stop a persistent world

For dedicated Linux Godot 4.7.2, run the following in another terminal and wait for
`NET STOP OK` and process exit before restarting or taking a backup.

```sh
touch /srv/daedalion/worlds/expedition/stop.request
```

The tested headless binary terminated on both SIGINT and SIGTERM without a close notification
or tree-exit callback. Configure service supervisors to create the file and wait for exit.
Window close, **Quit**, **Back to main menu**, and `CogitoNet.disconnect_session()` on a
listen host flush the current tick before teardown. The final flush bypasses retry backoff.
It allows three seconds in total to drain an existing worker and publish the final snapshot.
A failed final attempt reports the error. Dedicated exits with code 1. A timed-out worker
retains the directory claim until it finishes or the process dies. After a crash or SIGKILL,
restart selects the last complete generation. Changes after its capture can be lost. A disk
fault can extend that window beyond the configured interval.

One local process holds a writer claim from startup through session close. Another
process opening that directory receives `ERR_BUSY`. Startup removes claims of dead PIDs.
An ambiguous claim or a reused live PID blocks the writer. Inspect it with the server
stopped before removing it manually. Run worlds on a local filesystem in one PID namespace.
Keep the separate server verifier registry and client credential store when moving a world.
A lost client secret starts a new profile. The original player record stays in the world.

The writer captures live rooms, dirty frozen rooms and connected actors on one server physics
tick. A player who left contributes their last private state. The transaction copies
unloaded visited levels and previously committed offline profiles into the next
generation. A level host retains its latest snapshot when it unloads an instance
before publication. The manifest verifies each member before publication. See the
[world layout and recovery rules](save-format.md#multiplayer-world-generations).

On startup the authority verifies the generation, installs the shared and per-identity
quest ledgers and private holdings, then binds the level. It rebuilds authored parents
and runtime objects, applies removals, restores devices, physics, containers, NPCs and
their corpses, then installs scene attributes and element properties before actor statuses.
Linked displays and observer baselines use silent state application. A live client's
inventory, quickslot references, equipped stack and magazine, currencies, attributes,
actor statuses and personal progress are installed when its authenticated identity joins.
Seat claims and carry grants expire. Snapped objects rebind to surviving bodies. NPC projectiles resume at their saved position and velocity. A player projectile expires with its shooter's disconnected life, following the live simulation rule. Recovered projectiles persist as pickups.

A living returnee in the saved level uses its saved pose when its collision shape fits.
Otherwise the existing respawn policy selects a marker or join transform. A dead returnee
starts alive at respawn with fresh actor status and the holdings left by the original death
policy. New identities receive the usual starters. Override
`CogitoReconnectPolicy.select(actor, record, players)` via `CogitoNet.reconnect_policy`
before opening the session. Set `CogitoNet.capture_shared_state` (returns a codec-compatible
dictionary) and `CogitoNet.apply_shared_state` (accepts that dictionary) for game-owned
shared data. Apply restores values directly and should avoid rewards and presentation events.

### List and rebind profiles

With the server stopped, the dedicated entry point takes the normal world writer claim,
recovers the world, runs one command and exits. A list prints one `NET PROFILE` JSON row
per ID and an ending count. Fields include display name, last level, UTC Unix last-seen
seconds, death flag and total inventory quantity. A successful rebind publishes one
generation and removes the old private file. Use a new ID issued through enrollment.

```sh
nice -n 19 godot --headless --path . -- --server --save-dir /srv/daedalion --world expedition --profile-command list
nice -n 19 godot --headless --path . -- --server --save-dir /srv/daedalion --world expedition --profile-command 'rebind OLD_ID NEW_ID'
```

With a running authority, create requests in its world directory. Publish the text file by
rename so the server sees a complete command. Submit one request per filename at a time.

```sh
cd /srv/daedalion/worlds/expedition
touch list.request
printf '%s %s\n' OLD_ID NEW_ID > rebind.tmp
mv rebind.tmp rebind.request
```

List includes live and recently departed players. Both IDs must be disconnected for a move,
including a forced move. `NET REBIND Already in use` reports a connected party,
`Already exists` a protected target, and `Does not exist` a missing source. An absent target
is allowed. A captured, unchanged new life with empty inventory, zero currency and no private
progress is also eligible. A changed life, any holdings, quests, death, or an older profile
whose initial state is unknown requires the literal third word `force`. For example, write
`OLD_ID NEW_ID force` to the running request or pass `'rebind OLD_ID NEW_ID force'` to the
one-shot command. This replaces the target's entire private record. The old credentials
subsequently enter as a fresh character. The owner identity registry stays separate.
Games can set `CogitoNet.profile_has_progress = callable` before startup. It receives the
target profile and returns true when the operator must explicitly force replacement.

### Import a solo slot

```sh
nice -n 19 godot --path . -- --host --world imported-lab --import-slot 11
nice -n 19 godot --headless --path . -- --server --world imported-lab --import-slot 11 --import-player ISSUED_PLAYER_ID
```

The source is `user://saves/<slot>` in that process's data directory. Both v2 and
supported Advanced legacy `.res` slots can be copied. The importer reads the original
members, including visited scenes, and commits to an empty target. A malformed v2 file
or a retired Simple-controller record fails the import. Remove the import flags on
subsequent launches. The listen host receives the imported inventory and pose.
On dedicated, use the server-issued ID of the intended owner. Choosing the recipient
in advance prevents an unrelated first arrival from claiming the profile.
Older legacy scenes omit stable object IDs. The importer matches an authored instance by
parent and prefab, using the nearest original local position when several candidates fit.
Games with their own old identifiers can set `CogitoNet.match_legacy_object(row, candidates)`
before opening the server. Return the matching node, or null for a runtime spawn. Imported
pickups, bags and ragdolls use the same network spawner as live ones.

Solo quests, objective states and world properties seed shared progression. The API
`CogitoNet.import_solo(slot, player_id) -> Error` is available on an open authority
before the first level binds.

## Identity and recovery

Each normalized address and port has its own profile in `user://net/identity.cfg`. The ConfigFile section name is the SHA-256 hex digest of the lowercase, trimmed address followed by a slash and the decimal port, for example `127.0.0.1/7777`. The listen host uses a separate profile keyed by its server save directory. Using a different hostname or port creates a different profile. All processes running a game should have exclusive use of their client data directory.

On first admission the client generates a random 96-byte secret. The server sends a fresh 32-byte nonce. The client returns an HMAC-SHA256 proof and, for enrollment only, a SHA-256 verifier. HMAC normalizes a key this long to its SHA-256 digest, allowing the server to check the proof with the stored verifier. The server issues a random 128-bit ID and persists the verifier in `<save_dir>/identities.cfg`. On reconnect the client presents its ID and answers a new challenge using only the proof. A second connection that proves the same ID replaces the live one: the older peer receives "Signed in from another session" and is dropped, so a client that crashed can rejoin before the transport times out. The listen host's own identity cannot be taken over. An unknown ID starts a new enrollment with a fresh secret.

Keep the verifier registry private. A verifier is sufficient to produce proofs, and native ENet sends registration traffic without encryption. The default provider is intended for trusted networks. Back up both stores to retain identities. With the game stopped, removing the client profile (or the entire client file) starts a new identity on the next join. Removing the server registry resets every binding in that server directory. With a lost key the default provider enrolls a new identity. Recover progress through an operator rebind or a game account provider.

A game can assign a subclass of `addons/cogito/Networking/net_identity.gd` to `CogitoNet.identity_provider` before opening a session. Override `open_server`, `load_client`, `is_known`, `respond`, `authenticate` and `save_client` to implement enrollment, proof and persistence. Join credentials are available to `load_client`. Only the claimed ID, versions, response and display name travel over the control endpoint. A custom provider should put only wire-safe values in its response. The server always applies the capacity and single-login checks.

For example, a game provider can return its account's durable character ID after validating
a fresh challenge with its account service. Here `accounts` is the game's trusted server-side
service and `ticket` is its proof bound to this server and nonce. Pair this with a client
`respond` implementation that obtains such a ticket, and the provider's store methods.

```gdscript
# In a net_identity.gd subclass installed before opening the session.
func authenticate(_claim: String, nonce: PackedByteArray, reply: Dictionary) -> String:
	var account_id: String = accounts.verify_ticket(reply.get("ticket"), nonce)
	if account_id.is_empty():
		return ""
	return accounts.character_id_for(account_id)
```

For a transport extension, assign a zero-argument `Callable` to `CogitoNet.transport_factory`. It returns an `enet_transport.gd` subclass implementing `open_server(config, listen)` and `open_client(address, port)` and exposing its resulting `MultiplayerPeer` through `peer`. The built-in adapter uses ENet. Session RPCs use reliable channel 0 at `/root/CogitoNet/Session`.

## Independent level travel

Walk into a `SceneTransitionZone` on the server. The zone supplies its destination scene and connector. The authority checks the actual overlap, the living actor and its level membership, and runs `CogitoNet.travel_policy`. The default moves the triggering player. Other players keep their controllers, physics worlds and level epochs.

The authority loads the target resource in the background, binds its world, applies the last saved level state once and verifies the connector. It captures the outgoing profile and world together through the MP9 writer. A publication error or invalid destination leaves the source actor live and clears the transfer. Once the checkpoint succeeds, only the travelling connection receives a loading panel and the target path, level epoch and transfer token. The client replaces its own level and acknowledges its binding. The server checks the connector against the standing shape and current occupants, tries two rings of offsets and then the level's respawn marker. The authority sends that peer fresh baselines and gives the avatar a new incarnation. A player who appears inside a reverse zone must exit before it can trigger another transfer. A completely obstructed destination returns the player to the source.

**Reconnect rule.** Until the authority accepts readiness and commits placement, the source is the player's recoverable level. This gives a slow or disconnected traveller a valid checkpoint with their complete inventory. A timed-out client goes through normal reconnect. After commitment a disconnect captures the destination. The arrival checkpoint uses the same writer as manual saves, autosaves and departures. As with other MP9 mutations, a process crash recovers the last published generation.

**What runs where.** The server simulates every occupied level. After the last occupant leaves, a grace timer starts. Re-entry reuses the live scene, including its epoch. In the default `stream` mode the writer captures the empty level at expiry. The server unloads it after successful publication and retains it for retry on failure. A listen host presents only its local player's viewport. Other viewports have rendering and audio listeners disabled. Non-spatial AudioStreamPlayers in a hidden room use a muted bus and regain their authored bus on presentation. A client holds the resource for its incoming scene during loading and subscribes to a single active room. Death and respawn use the victim's own room. World objects, bodies, NPCs, devices, projectiles, avatars and their effects have room-local observers. Inventories and personal quest journals follow the identity. Shared quest progress and its live hints reach the party across rooms.

### Server level residency

| Mode | Opening the session | After the last player leaves and grace expires |
| --- | --- | --- |
| `stream` | Load the starting room through the usual bootstrap. | Checkpoint and unload. A return outside grace pays for instantiation and restore. |
| `keep_visited` | Load rooms on their first visit. | Freeze and retain every visited instance until shutdown. |
| `preload_all` | Load and restore the start and configured destinations before opening remote admission or reporting ready. | Freeze and retain each room, including rooms discovered later through gameplay. |

For a small connected world where players frequently revisit rooms, use `preload_all`. For a branching campaign where only a few destinations are likely on each run, `keep_visited` pays the first crossing cost and retains those rooms. Use `stream` for a large map on a memory-limited server. A custom policy can keep a busy hub warm in that mode.

```ini
[server]
level_residency="preload_all"
level="res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
preload_levels=["auto"]
level_grace_seconds=60
```

An explicit list can include rooms reachable only by script. With `"auto"`, the server follows `SceneTransitionZone.target_scene_path` from the start and from explicit seeds. UID and path references to the same scene and cycles share one mounted instance. An empty list preloads just the start. A missing scene or failed restore aborts startup with the destination in the error and preserves the last committed generation. Each client still loads only its current room behind its own loading screen.

**Room time.** Occupants and pending transfers protect a live room from grace expiry. A waiting traveller reserves an already frozen room. The authority wakes it at commitment, before checking placement, using the same root, physics bodies, registrations and epoch. The room's own World3D physics space and navigation map are inactive while frozen. The server disables the root and descendants with explicit processing overrides, and suspends the room's external projectile and device endpoints. Bodies keep their contacts, velocities and sleep state in Jolt. In a 30-tick probe a falling `RigidBody3D` with `DISABLE_MODE_KEEP_ACTIVE` moved from Y = −0.122 to −2.079 with the root disabled. Deactivating its space held Y = −2.079 for the next 30 ticks.

| Clock | Behaviour in an empty retained room |
| --- | --- |
| Element reaction and burn timers, duration, fuel and damage ticks | Timer nodes and delta accumulators keep their remainder. |
| NPC search, reacquisition, attack, animation and perception | Charts, timers and movement resume at their previous phase. Frozen frames are excluded from the reported swing age. |
| Chest respawn and bag despawn | Child timers retain their remaining seconds. The resident-room save includes that remainder for restart. |
| Projectiles, devices and linked actions | Ballistic position, velocity and lifetime stop advancing. Node-bound tweens and delayed links resume once. For an authored delay use `await CogitoLevel.delay(self, seconds)`. |
| Player respawn | A dead connected player still occupies the room. Its private deadline runs normally. Departure captures the profile and clears the connection's deadline under the existing reconnect rule. |
| Grace, travel readiness, autosave, departure checkpoint, writer retry | Session deadlines continue while any or all rooms sleep, including the starting room. |

Freezing marks the final simulated interval dirty, including ambient motion and timers during grace. The writer captures that state on its next save. Later generations copy the committed file until a mutation or another live interval. Failed publication leaves the row eligible for retry. For a game-owned change in a frozen room call that room endpoint's `mark_world_dirty()`. Use `mark_world_dirty(true)` for shared-only data. On restart MP9 rebuilds each configured room once before its first baseline.

To pin the start hub in `stream`, install a `CogitoTravelPolicy` on `CogitoNet.travel_policy` before opening the authority. The hook receives the durable room key at grace expiry.

```gdscript
extends CogitoTravelPolicy

func should_unload(key: String) -> bool:
	return key != "res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn"
```

**Physical attachments.** A carried crate or corpse remains in the source and loses its carry grant. A weapon holstered to carry it stays holstered. The Advanced controller preserves seated posture and resolves the saved seat ID in the destination. A matching, available seat gets a new local claim. With the fixed-tick authority enabled, an absent or occupied destination seat leaves the actor standing at the validated spawn. The legacy authority retains the saved seated posture until released. The original vehicle stays in its source. Games that want travel to dismount everybody can return an empty attachment dictionary.

Install a `CogitoTravelPolicy` resource on the authority before opening the session. Override `participants(actor, zone)` to veto a transfer or select several living players from the source. Each participant has independent readiness, placement and recovery. Override `attachments` to record additional state, `departing` to release or consume source attachments after all validation, `arrived` to apply destination state, and `placement` to choose a level-local transform (or return null). For example, a game can require host approval and all local party members at the door:

```gdscript
extends CogitoTravelPolicy

var host_approved := false

func participants(actor: CogitoPlayerAdvanced, zone: Area3D) -> Array[CogitoPlayerAdvanced]:
	var party: Array[CogitoPlayerAdvanced] = []
	if host_approved:
		for member in CogitoLevel.nodes_in_group(actor, &"Player"):
			if member is CogitoPlayerAdvanced and not member.is_dead:
				if not zone.overlaps_body(member):
					return []
				party.append(member)
	return party
```

A game that grants approval while its leader is still inside the zone can call the authority's `player_world.travel.enter(zone, leader)` to revalidate that overlap.

**HUD.** A successful transfer sends a single departure or arrival hint to the other ready players in each affected room. The peer translates the message and the other scene's `level_display_name`. An empty display name uses the scene filename without its extension. Connect to `CogitoNet.travel_notification(event)` and edit `event.text`, or set it to an empty string to suppress the hint. `event.level` is the other level's title and `event.arrived` is the direction. Admission, reconnect, rollback and restored baselines do not generate travel messages. Subscribe to `CogitoNet.travel_failed(player_id, reason)` for current transfer errors.

## Simulation declarations and room time

Each network room binds a simulation registry at `world.entities.simulation`. A rule
describes one capability. A door has a collider rule and a separate rule for using its lock.
A chair can carry a drive rule, a seat transaction and a carry interaction. The following
classes describe which system owns each rule.

| Class | Contract | Examples |
|---|---|---|
| Input | Advance command-driven state on the authority. An eligible owner can predict it. | Player movement, wield phase, chair drive |
| Contact | The authority owns physical motion. The declaration identifies bodies eligible for interaction prediction in later stages. | Carriables, free props, a recovered pickup, a corpse grip |
| Scripted | Pose has a constant, segment, clip or trajectory rule. | Static shell, Lobby sofa, lifts, plate tread, ballistic flight |
| Commit | The server validates and applies the transaction or gameplay change. | Pickup and drop, seat grant, health, use, projectile impact |
| Observed | Present authoritative samples on the room observation clock. | NPC hull and head, corpse bones |

Remote peers observe other actors' Input and Contact motion. The sofa collider has a constant Scripted provider. Its seat has a separate Commit action.
Player locomotion keeps the authored layer 16 and mask 33. The standing and crouching
shapes are independently available to hit queries.

### Declaring a custom prefab

A node can implement `net_simulation_profiles() -> Array`. A direct child capability
can implement `net_collider_profiles(body) -> Array` to supply the collider rule on its
parent. The registry resolves these at authored room bind, runtime spawn or avatar creation,
before replica avatar masks change. Each profile supplies a capability ID, simulation class,
rule owner and optional local state capture callable. Its shape lists and query masks describe
participation in movement and hits. The support flag identifies candidate support geometry.
The NS1 profile has no private checkpoint payload.

```gdscript
extends Node

const Profile := preload("res://addons/cogito/Networking/net_sim_profile.gd")


func net_collider_profiles(body: PhysicsBody3D) -> Array:
	var rule := Profile.new(&"conveyor", Profile.Simulation.SCRIPTED, "Conveyor", body.get_transform)
	rule.blocking.append(body.get_node("BeltShape"))
	rule.hittable.assign(rule.blocking)
	rule.hit_layer = body.collision_layer
	rule.query_layer = body.collision_layer
	rule.query_mask = body.collision_mask
	rule.support_eligible = true
	return [rule]
```

Use `simulation.capabilities(node)` to read the bound rules and `simulation.for_shape(shape)`
to find the blocking rule. The component hook replaces built-in blocking declarations and
retains transaction declarations. Authored rules must claim each blocking shape exactly once.
On a missing or ambiguous claim, lookup returns null, reports the content path once per
binding and leaves live physics in charge. A flight binds its value record by room-local ID
even on a dedicated server. Recovery binds the resulting physical pickup to its own rule.

### Observing a remote attachment

The server stamps body batches and avatar frames at the same room physics tick. Previously
the body's counter could fall behind the room while an empty room continued moving a support.
Protocol 21 also scopes each body batch to the receiving subscription. A return to the same
resident room gets a new subscription even when the server epoch survives. The two integer
fields for scope and tick occupy the same space as in protocol 20. Protocol 22 introduced the private v6 checkpoint below. Protocol 23 added Scripted revisions and retained baseline history. Protocol 24 added the private Contact motion record. Protocol 25 adds timed impulses, scripted actor displacement and observed actor hull state. Protocol 26 added command-bound grip controls and the private spring record. Protocol 27 added command-frame fire intent. Protocol 28 adds the private seat and driver record.

A client anchors its clock to the newest accepted room stamp and its local receipt time.
On each render pass it samples the configured physics rate with 100 ms of delay. The tick
advances monotonically and can run at most 50 ms beyond the newest stamp. Body histories,
corpse joints, remote avatars and support segments all receive that fractional tick.
A history starts at its first valid sample. A reliable rest pose holds until wake. A new
interest entry clears history, including when a motion row arrives before its reliable
baseline. Rebinding creates a fresh clock. A locally predicted rider retains its existing
support presentation correction, which also places remote riders on the submitted mesh.

A remote hand marker follows the displayed avatar. For a marker on a held rigid body,
`bodies.displayed_rigid_pose(id, marker)` returns its displayed world transform.
`bodies.observed_grip(id, marker)` expresses that point in the remote holder's displayed
hand-marker coordinates. The authority's spring displacement is part of the observed pose.
For a segment child use `net_support.displayed_attachment(marker)`. With the authority
movement switch off, the original door tween still drives its collider. Eligible doors
publish their physical transforms through the body stream for mesh and marker presentation.
At rest these rows follow the same baseline and silence rules as other bodies.

## Player lifecycle and movement

A `CogitoScene` opened online takes the transform of its authored `Player` before its children enter the tree. A running level can also open a session. A custom scene can call `CogitoNet.player_world.bind_level(root, start, key)` with its local root, a level-local start transform and a matching string key on every peer. Each live server root has its own spawn endpoint. The client binds the root selected for its identity. The default advances along the start's X axis in 1.5 m steps until it clears existing players. Games can choose another transform with `CogitoNet.spawn_policy`.

```gdscript
func choose_spawn(level: Node3D, player_id: String, start: Transform3D) -> Transform3D:
	var marker := level.get_node_or_null("Starts/" + player_id) as Node3D
	if marker:
		return level.global_transform.affine_inverse() * marker.global_transform
	return start

func open_session() -> Error:
	CogitoNet.spawn_policy = choose_spawn
	return CogitoNet.host({"port": 7777})
```

Reliable spawn RPCs use `Session/Players` for the initial room and deterministic per-room endpoints for additional rooms. A client announces its level key after both admission and level setup. The server sends a new observer the **current** poses of existing players. This handshake lets slow loaders receive the same baseline as other observers. Spawn names derive from the durable identity. Commands and poses carry a server-issued incarnation number, so late packets from a departed avatar cannot affect its replacement. Roster removal releases held actions, carry and seat ownership and removes the avatar. Reconnect restores the departing profile into a new incarnation using the reconnect placement policy. A dead returnee respawns alive with retained holdings.

| Role | Movement and view |
| --- | --- |
| Listen host's own avatar | Local input drives the authoritative actor once per physics tick. Its camera and HUD belong to the host. |
| Client's own avatar | Local input drives immediate mouse/stick look and sends one command packet each physics tick. Translation follows authoritative positions with exponential smoothing. |
| Another player on a client | Snapshot playback updates the mannequin, including body yaw, head pitch and crouch height. The locomotion chart and device sampling are inactive. |
| Client-owned avatar on either server | A per-avatar network source supplies commands to the same Advanced physics controller used offline. |

The project uses 60 physics ticks per second by default. Commands use unreliable ordered channel 1. A packet contains the last four MP1a frames with byte lengths. Protocol 6 includes movement, primary, secondary, reload and change-ammo actions. Each frame ends with the owner’s last observed equip generation (uint32). The receiver checks lengths, action IDs and finite values, normalizes the move vector, wraps yaw and clamps pitch for movement. A combat frame with yaw or neck yaw outside ±π, or pitch outside ±π/2, invalidates the packet. It resolves the avatar from the RPC sender. Each controller consumes at most one new sequence per physics tick. The receive queue holds up to 24 frames, starts with a two-tick jitter window, skips unrecovered gaps, and expires to neutral after 12 ticks without a fresh frame. The packet budget is four per avatar per server tick. Wire sequences are uint32 and extend to the nearest sequence around the next expected tick using signed modular distance. This assumes consecutive accepted sequences differ by less than half the number space. ENet's adaptive packet throttle is disabled on every connection (`throttle_configure(5000, PACKET_THROTTLE_SCALE, 0)`): under RTT jitter it silently discards runs of unreliable sends on the sender side, longer than the four-frame redundancy can recover. Both transport hosts also announce unlimited bandwidth explicitly (`host.bandwidth_limit(0, 0)` right after creation); without it Godot 4.7's ENet can cut a peer's throttle limit to 1/32 for whole one-second bandwidth intervals with the same effect (`tests/net/enet_transport_test.gd`).

`CogitoNet.snapshot_hz` defaults to 25. After physics the server sends one batch on unreliable channel 1 per ready peer per snapshot tick. The batch contains the poses of every avatar sharing that observer’s `CogitoLevel` root. Each pose includes server tick, input acknowledgement, position, velocity, yaw, neck yaw, pitch, head height and posture/moving/seat state. The owner keeps local aim during ordinary updates. Remote playback uses a 100 ms buffer and extrapolates velocity for at most 50 ms. A position discontinuity over 4 m clears the history. After forcing a server teleport or look, call `CogitoNet.player_world.travel.endpoint_for(player_id).mark_teleport(player_id)`. The next pose revision resets local look and invalidates buffered input from before the change. A new incarnation starts with empty history.

Use `CogitoNet.player_world.travel.endpoint_for(player_id)` to find the room hosting a live identity, then call its `avatar_for(player_id)`. Its `actor` is the Advanced node. On a replica, `timeline.latest()` exposes the last received pose including `tick` and `ack`. On the server, `actor.last_consumed_sequence` records the last applied command.

### Owner checkpoint (v6, protocol 22)

The reliable channel 0 spawn and in-place respawn include a packed `owner_state` field
in the owner's pose dictionary. At 25 Hz the authority sends each ready client a single
unreliable channel 1 batch. For the recipient's own row it copies the public frame and
adds the same field. The row is `[player_id, life, private_frame]`.
Every other row is `[player_id, life, public_frame]`. The listen host simulates its own
actor directly. A dedicated server has no local presenter.

Advanced samples the receive window and completes its solve, chart handoff and movement
effects. NetPlayers at physics priority 100 records ownership on every authority tick,
including ticks between publications. The public frame and the private post-state describe
the same room simulation tick T. A full checkpoint requires a committed kernel solve
on T and a supported mode at capture. With the switch off, before the first solve, after a
forced reset, and in legacy modes, the same wire header identifies a fallback checkpoint.
A session-wide serial supplies a new generation on crossing, rebind, forced revision and
new life. This also identifies transitions that occurred between two delivered poses.

Ack is the extended last fresh command consumed in this life. The first application of 40
is FRESH. Reusing 40 on a later tick is HELD and can move the actor again. Consuming 42
after skipping 41 is GAP, with ack 42 and the new last-fresh tick. A null sample is NEUTRAL
and retains both ack and last-fresh tick. Each forward skip and each entry into HELD or
NEUTRAL increments the discontinuity count.

**Block layout v6.** A checkpoint is a complete set sealed at room tick T. The
little-endian header takes **96 B**. With the avatar movement record it takes
**612 B**, compared with **68 B / 568 B** in v5. A fallback has no avatar movement
record. Each additional member costs 16 B plus its payload. Result repair rows in
the private frame and RPC/transport framing are outside these counts.

| Offset | Field, in wire order | Type | Bytes | Precision |
|---:|---|---|---:|---|
| 0 | Layout version | u8 | 1 | Exact, 6 |
| 1 | Disposition bits 0–1 (fresh 0, held 1, neutral 2, gap 3), dynamic footing fallback bit 2, eligible bit 7 | u8 | 1 | Exact |
| 2 | Authority physics rate | u16 | 2 | Integer Hz |
| 4 | Client room binding, avatar life, pose revision, movement generation | 4 × i64 | 32 | Exact serials |
| 36 | T, ack, last-fresh T, discontinuity count | 4 × i64 | 32 | Exact, −1 denotes no fresh command in this life |
| 68 | Authority room epoch, predicted-set generation, last issued action-result serial | 3 × i64 | 24 | Exact |
| 92 | Manifest revision, number of records | 2 × u16 | 4 | Schema 2, 0–16 records |

Each record header contains an entity handle (u32), entity lifetime (i64), capability
index (u8), codec version (u8) and payload length (u16). Handles are positive signed
31-bit values. Handle 1 identifies this recipient's avatar within the binding. The
schema maps indices 1–8 to `motion`, `grip`, `wield`, `seat`, `contact`, `impulse`,
`displacement` and `carry_spring`. Handle 1 / motion uses the movement codec below. Other entities can use
motion for a contact body. Records are sorted by handle then capability. Omission
removes a previous member. A new lifetime replaces its history. The reader rejects
duplicates, unknown schemas, truncated or trailing bytes, and payloads above 4096 B.
Admission checks protocol, content and the profile-based digest before authenticating or spawning an avatar.

**Avatar movement payload.** Offsets below are relative to the payload, starting
at byte 112 of an avatar-only checkpoint.

| Payload offset | Field | Type | Bytes | Precision |
|---:|---|---|---:|---|
| 0 | Moving mode, posture | 2 × u8 | 2 | State enum values |
| 2 | State flags, low bit first in the order below | u32 | 4 | Exact booleans |
| 6 | Last observed ladder shape key, ladder cooldown remaining | 2 × u32 | 8 | Room-relative path hash (zero for no contact), whole physics ticks |
| 14 | Remaining roll duration | u32 | 4 | Whole physics ticks |
| 18 | Ledge stage | u8 | 1 | Rise 0, middle 1, final 2 |
| 19 | Captured ledge collider key | u32 | 4 | Room-relative path hash, zero for CSG |
| 23 | Captured ledge target | vec3f | 12 | Room-local coordinates |
| 35 | Support key | u32 | 4 | Hash of the registered room entity ID, zero when detached |
| 39 | Reserved zero, teleported, stamina locked, slope exhaustion enabled, authority input blocked | u8 | 1 | Bits 0–4 |
| 40 | Level-local origin, transform basis columns, body basis columns | 7 × vec3f | 84 | Engine vector precision |
| 124 | Support-local rider origin or ledge target, world-space support velocity at that point | 2 × vec3f | 24 | Binary32 per component |
| 148 | Requested, resolved, main and last velocity, direction, gravity direction and accumulator, floor and wall normals, step head offset, head and eye positions | 12 × vec3f | 144 | Binary32 per component |
| 292 | Input direction, slide vector | 2 × vec2f | 16 | Binary32 per component |
| 308 | Body yaw, neck yaw, head pitch, speed, lerp speed, gravity, jump target speed, bunny-hop speed, speed multiplier, stamina, previous world Y | 11 × f64 | 88 | Native scalar precision |
| 396 | Remaining slide, jump cooldown and regen delay | 3 × f64 | 24 | Physics ticks, including fractional phase |
| 420 | Reserved | 3 × u32 | 12 | Zero |
| 432 | Movement modifier generation | u32 | 4 | Exact |
| 436 | Stamina max, regen rate, run/uphill/downhill exhaustion rates, step slope multiplier, regen delay duration in seconds, kernel jump cost | 8 × f64 | 64 | Native scalar precision |

The 32 state bits in order are floor, wall, ceiling, air steps, standing shape, crouching
shape, cast enabled, cast blocked, crouch latch, jump started, in air, was in air, was
jumping, was sprinting, sprinting in air, was standing, was sliding, jumped from slide,
jumped from crouch, slide stopped, jump stopped, sitting, on ladder, has control, jump
allowed, posture locked, has stamina, regen active, regen stopped, submerged, was swimming and crouched before swim.

The position uses the same binary32 components as the shipped Godot Vector3 build.
At a level-local coordinate of 100 km the spacing is 7.8125 mm. Encoding introduces
no further rounding of that coordinate. Both bases preserve their three columns.
Fixed-clock timers carry fractional ticks to preserve the phase of a live Timer on a
handoff. The reader divides by the transmitted rate. The sweep already folded the stair
result into momentum and head offset. Floor/wall normals, ceiling and committed
clearance describe its contacts. Eligible surfaces include segment-driven doors and platforms. Geometry, masks and other
constant tuning come from the matched prefab.

`avatar.latest_owner_baseline()` returns the latest accepted NetOwnerState or null.
Its `state` is a decoded CogitoMovementState on eligible ticks and null on fallback.
Consumers treat it as read-only. Reception checks binding, life, revision, generation,
envelope tick/ack and a strictly newer timeline tick before reconciliation.
A new life seeds a fresh timeline. Despawn, disconnect and room retirement release the
holder. A newer forced revision replaces the old checkpoint and starts a new command history.

Room modules register additional members with
`avatar.bind_checkpoint_record(Vector2i(handle, capability), lifetime, capture)`.
The capture callback receives T and returns sealed payload bytes. Call
`remove_checkpoint_record(key)` when the entity leaves the set. The owner registers
a value-only `prediction.record_history.steps[capability]` callback taking payload,
frozen command and room tick and returning the next payload. The owner compares the
whole membership, lifetimes and per-record posts at the acknowledged sequence. On a
mismatch it restores the entire set, then advances it over the same command suffix.
A missing step suspends prediction. The avatar keeps its movement tolerances and its
128-command ring. Each additional member retains up to 128 posts. The replay limit is 24.

In the PR4 dedicated two-client file-transport check, Ada's delivered pose rows measured
11,542 B/s at the owner and 8,580 B/s at the observer with the switch off. With a kernel
checkpoint they measured 22,680 and 8,910 B/s respectively. The fixture sizes the received
Variant row over a window of at least one simulated second. Publication phase accounts for
variation in the number of rows sampled. Batch, RPC and ENet overhead are outside this
measurement. With PR6 checkpoint v3, both the authority-only and owner-prediction
runs measured 22,984 B/s at the owner and 8,910 B/s at the observer. Eligible checkpoints
occupy 511 B in v2, 519 B in v3 and 540 B in v4. The fallback header takes 68 B.
With PR7 and both switches enabled, the same fixture measured 23,490 B/s at the owner
and 8,910 B/s at the observer.

### Owner prediction and replay (PR3–PR8)

The shipped Advanced controller uses fixed-tick authority movement on dedicated and listen
servers and owner prediction on remote clients by default. Set `COGITO_AUTHORITY_MOVEMENT=0`
on the server to use the chart-driven authority, or `COGITO_OWNER_PREDICTION=0` on a client
to follow server poses. An explicit `1` enables either setting. The reliable owner spawn
advertises whether this incarnation has a movement kernel. A client creates its predictor
only when the server advertises it and the local prefab supplies a matching profile.
An opted-out server continues sending authoritative poses and 96-byte fallback checkpoints.
Physics defaults to 60 Hz, pose publication to 25 Hz and remote interpolation to 100 ms. A listen host runs its own authority movement once.

The latest accepted private checkpoint replaces the queued one. At the beginning of the
next owner physics tick the client compares its stored post-state at the acknowledged
sequence. Compare the full error against that post on every ack. A match retires history
without moving the live simulation toward the server. Consequently three successive
6 mm errors in the same direction fit the position budget, and the fourth restores at
24 mm. A newer server tick can repeat an ack. Held, neutral or skipped input, a changed
generation, a discontinuity or a new support segment requires reconciliation.

| Checkpoint fields | Matching rule |
|---|---|
| Transform origin | Euclidean distance ≤ 0.02 m. |
| Velocity, requested, main, last and support velocity, `gravity_vec`, current, jump-target and bunny-hop speeds | ≤ 0.10 m/s. The gravity accumulator is already multiplied by the fixed step. |
| Head position and offset, local support point, ledge target, previous Y | ≤ 0.01 m. The simulation head is compared in every mode. |
| Eye position | Compare Y within 0.01 m in ladder, swim, ledge and roll. These modes consume the vertical eye offset. Ground head bob and lateral camera animation are presentation. |
| Root and body basis, direction, gravity axis, floor and wall normals | ≤ 0.001 vector distance, using the largest column distance for bases. For unit axes this is about 0.057°, or 1 mm lateral error per metre. Column distance also detects changes in scale. |
| Body and neck yaw, head pitch | Shortest angular distance ≤ 0.001 rad, including across ±π. |
| Analog input and slide vectors, speed multiplier | ≤ 0.001 in normalized input or multiplier units. A multiplier change on the server also advances the exact modifier generation. |
| Gravity, current interpolation rate | ≤ 0.10 m/s² and 0.001/s respectively. Over one second the gravity tolerance corresponds to the velocity budget. |
| Movement stamina | ≤ 0.000001 attribute unit for arithmetic noise. Empty/low, sprint-entry, jump-affordability and full-value decisions must match even within that epsilon. The checkpoint uses f64. |
| Slide, jump and regeneration time remaining | ≤ one physics tick in seconds. The codec stores fractional ticks as f64. Stopped/active flags, roll ticks and ladder ticks are exact. |
| All flags, mode, posture, ladder contact, ledge stage/key, support key | Exact. |
| Adapter permissions and stamina tuning | Compare successive authoritative checkpoints exactly at their wire precision. The eight tuning values are f64. These values come from the server on both sides of this comparison. |

On a match the owner retires the acknowledged commands. On a mismatch it restores the
checkpoint and advances the contiguous pending commands through the shared movement tick,
replacing their post-states. Each uses the authority rate. The player samples live input
once. The endpoint filters carry input, freezes the wire values, steps and publishes the
result, predicts the live wield cue and passes the command to the ordinary packet policy.
A dropped datagram still has a local history entry. Replay uses private movement stamina,
without changing the HUD attribute, playing audio, issuing gameplay requests, applying live impulses, firing weapons or advancing input sequence numbers.

The 128-slot ring is separate from the four-command send buffer. The replay budget is
24 commands per correction. The diagnostic `reasons` dictionary counts changes of reason,
including waits while already suspended. The measurement counts active suspensions separately.
Set `COGITO_PREDICTION_DEBUG=1` on the client to print transitions and their sequences.

| Reason | Condition |
|---|---|
| `fallback` | Authority supplied a legacy checkpoint. |
| `unsupported_mode`, `unsupported_contact` | Invalidated pose, unsupported mode, dynamic obstruction, or a failed contact solve. |
| `awaiting_boundary_ack` | A scoped checkpoint predates the boundary command. After a failed resume the next eligible checkpoint can retry the available suffix. |
| `dynamic_support` | The floor is undeclared dynamic geometry or the checkpoint attachment cannot be resolved in this room. Resume from an eligible checkpoint covering the crossing command. |
| `missing_history`, `replay_budget` | A command or required post-state has expired, the tail has a hole or replay needs more than 24 ticks. |
| `impossible_ack`, `physics_rate` | The ack exceeds the live sequence, regresses within the scope or the physics rates differ. |
| `mode_transition` (PR4) | The generation changed while prediction was active. An intervening legacy pose may have been lost. Reset the audio phase and reconcile the rendered pose on resume. |
| `travel` | The authority started preparing a transfer, or the owner received a load offer. |

During suspension the owner follows the published position and head with the usual PR2
smoothing and continues sending input while alive. An eligible checkpoint with a complete
tail resumes prediction. After a local unsupported contact the ack must also cover the
boundary command. Failed speculative posts are discarded and pending commands are retained.
On an ordinary handoff the camera and mannequin keep their world-space visual offsets.
Resume moves the simulation immediately and decays the visual error with the 50 ms half-life.
Continuous corrections preserve the displayed eye within swept clearance. Excess above
0.25 m closes at half walking speed. Inside that envelope the offset decays with a 50 ms half-life. Clearance also limits the camera offset. A root
discontinuity over 1 m can snap. The check uses the
pre-replay baseline on resume or the matched command error during prediction. The visual offsets do not enter predicted commands or the collision solve.
Switch collision uses its room-bound Scripted provider. Revision and life
changes clear both histories, old effects and the visual offset. In-place respawn preserves the actor's sequence watermark. Removing an
avatar releases the query bodies and its scoped history.

Authority sweeps the standing or crouching prefab hull in the live room. Owner simulation sweeps the corresponding hull in the private query space.
Their query bodies stay on layer zero. Sweeps use the registry movement mask for the active actor profile (33 for the default Advanced player). The clearance query retains the
prefab cast mask (3). Both exclude the actor and its held body. Replaying updates
value states. The replica receives only the final live transform, and the physical
carried object continues following the server anchor. The owning view composes the predicted attachment relative to its presented hand. Granted seats use the private seat record. A supported rigid floor supplies
a tick-indexed attachment. Static ledges, landing rolls and door-driven lifts and platforms
use the same movement step as walking, sprinting, jumping, crouching, stairs, slides,
ladders and swimming.

Gameplay aims from the simulation head. Interaction and carry markers follow this eye.
The camera and wieldable model share the rendered eye. A correction preserves visual
continuity using the world-space offset and handoff rules above.
A swept eye clearance sphere shortens the offset at obstructions. An error over 1 m,
unsafe clearance or a forced pose, seat, room or life change clears the offset. Live
look remains on the actor through ordinary corrections.

#### Scripted colliders and authoring (NS3, protocol 23)

A Scripted shape resolves through the room simulation registry. Its profile exposes a
provider with `pose(tick)` in local coordinates, `world_pose(tick)` in physics space,
and `velocity(tick, local_point)` in world metres per second. Point velocity includes
rotation. Shape tracks expose `shape_at(tick)`. Sampling uses server room ticks, including
fractional observation ticks. It never seeks an AnimationPlayer or fires gameplay callbacks.

| Geometry | Authoring and evaluation |
|---|---|
| Static shell and furniture | The collider's authored transform is the constant segment. The ordinary static shell incurs no per-tick body update. A stationary switch, seat shell or sofa needs no dummy animation. |
| Sliding door or lift | Put CogitoDoor on the AnimatableBody3D, select sliding and set the two local positions and travel time. Lobby `Platform` travels 2.614 m in three seconds with the original one-tick start delay. |
| Rotating CogitoDoor | Author the axis, angles, speed and tolerance. The provider reproduces the physics callback's sampled angular recurrence, including the original sync phase. |
| Procedural segment | Give a custom AnimatableBody3D a Scripted collider profile. At the accepted server transition, call its bound `provider.move_to(local_transform, seconds, easing)`. The easing argument is Godot's `ease` curve, with 1 for linear. Keep offline tween authoring on the offline path. |
| AnimationPlayer | Animate a declared collider, a CollisionShape3D under it, or its Node3D parent. Use position/rotation/scale tracks or whole-property transform, position, rotation, rotation_degrees and scale value tracks. On a shape, disabled and the size, radius and height of its resource can be keyed. One AnimationPlayer controls a property. The binder bakes its collision keys at the physics rate, makes the shape private, and leaves other authored tracks on the player. For a CogitoDoor select animated, assign the player and the opening/closing clips. Container view grants start the fridge's opening clip on the first viewer and reverse it when the last viewer leaves. |

Author relative transforms beneath another Scripted mover for a moving assembly.
Keep the authored node paths stable across peers. World pose composes ancestor providers
at the same tick before applying the child's local pose. The authority installs the
current transform before actor sweeps and supplies the next kinematic target to Jolt.
Owner sequence S replays against tick T + S − ack. The rider or ledge attachment uses
the displacement of its local point between consecutive world poses. Observers use the
room clock. Co-riders, their attachments and the submitted platform mesh share a display
frame. The legacy movement controller also identifies the support from its floor slide so
a remote rider follows the same platform when authority movement is disabled. The local
rider's eye correction uses the displacement at its attachment point.

The authority sends a reliable world revision on a transition. A row describes its
start tick, local endpoints and timing. Baked rows identify the clip and its SHA-256
sample profile, start phase in seconds, direction and speed. Reversing evaluates the
preceding segment at the boundary. The room retains the predecessor and revisions for
128 ticks, covering the owner command history and the 200 ms hit rewind.
Door and plate rows travel with their durable state. Other changed collider rows
use room-local Scripted addresses. A new subscription receives the retained rows and
sample tick silently. Room saves rebase effective ticks at restore. The v6 owner
checkpoint stays 96 B for the header and 612 B for an avatar-only full checkpoint.

Plate occupancy comes from the authority overlap. The first eligible player or weight
starts the downstroke. The last departure starts the return stroke. A blocked upward
sweep holds the tread and a clear sweep resumes it. Each phase change publishes a revision.
The physical tread and cap use the same local transform. Both player controllers can
resolve a rounded rim against the declared box top within the authored stair height and
slope. In solo play the slider still responds to force.

An undeclared animatable or arbitrary procedural callback has no replay trajectory.
Declare collision tracks or publish segments if a player should predict contact with it.
Unresolved dynamic geometry uses the movement handoff.

#### Falling, blasts and actor contacts (NS4b, protocol 25)

Input integrates the configured gravity magnitude and vector on the air step. Air steering
preserves acceleration along gravity. The shared step stays active through `FREE_FALL` and
classifies impact using the pre-landing fall speed. Commit applies the authored lethal
threshold on the server's landing. The owner's health and death arrive on the ordinary
authority streams. Solo Advanced keeps its original threshold and chart timing.

For a scripted displacement, register the NS3 motion provider in the room. On authority call
`actor.authority_movement.follow_motion(actor, provider, first_tick, last_tick)`.
Private record (1, 7) carries the provider key (u32), inclusive first/last room ticks
(i64 each) and provider-local attachment point (vec3f). Input sweeps each tick's
point displacement together with locomotion. Existing footing on that provider already
supplies the same movement. Use this API for a scripted ride on foot.

A custom hazard binds damaging overlaps on authority. Remember affected target IDs for
the lifetime of the explosion, apply damage through the target's normal receiver and call
`player.apply_external_force(velocity_delta, self)` for an Advanced player or
`NetOwnerState.Impulses.apply_body(body, impulse, self)` for a Contact rigid body. The
player parameter adds to the movement request for one tick. The rigid-body parameter
is an impulse in N·s. The avatar uses the next movement tick. For a rigid body the server seals the preceding Contact pose first, then gives Jolt the impulse for the recorded integration step. Client instances may play the visual and sound with monitoring
disabled. A replica never runs the damaging overlap.

Private record (target handle, 6) holds 28 bytes per event, comprising an i64 effective
room tick, opaque u64 authority source ID and vec3f. Its header scopes the target life.
The avatar and the current Contact set can receive records. The owner applies them on
their effective ticks during live simulation and replay. A post-impact checkpoint already
contains the resulting motion. Applying an impulse advances the avatar modifier generation or the Contact set generation, so a missed journal still forces restoration even below the usual position tolerance. Delivery, retransmission and replay cannot debit health
again. The authority retains events for eight ticks after their effective tick. At most
146 events per target fit in a 4096-byte payload. The newest entries fit on the wire and
the authoritative state includes the full result.

The room registry declares `query_layer`, `query_mask` and `blocking` for locomotion,
and `hit_layer` and `hittable` for targeting. Default player layer/mask is 16/33,
NPC 32/49. Two players pass through and keep their standing/crouching hit shapes.
A blocking NPC stops both the offline player and the predicted owner. The owner's
private static hull follows the NPC's observed tick for that command, including on replay.
It samples historical transforms and enabled shapes without applying impulses to the NPC.
Set server `solid_players=true` (CLI `--solid-players true`) to include the player layer
in locomotion. The reliable spawn communicates that profile. Replica meshes still follow
the observation timeline. The server samples hit shapes independently for combat.

#### Contact replay and authoring (NS4a, protocol 24)

A network room owns a separate query World3D. Static proxy bodies share immutable hulls with the
scene. A shape animated by a Scripted track gets a private shape resource. Shape indices resolve
back to the local object, attachment, material and collision layers. Area proxies have no monitoring
callbacks. The owner's standing, crouching and ledge probes query this space at the command's room
tick. Rewinding a lift or plate updates only its proxy. Room retirement releases the RIDs, pose
samples and scoped handles. Solo play uses the original scene physics.

A registered free RigidBody3D with convex gameplay shapes automatically participates in Contact.
Author the hull, masks, mass and damping on the prop. Assign a persistent identity through the normal
room registration, or spawn with the room spawner. Use separate convex shapes for a compound prop.
The server keeps responsibility for physical stacks, effects and grants. The private approximation
integrates gravity and damping at the checkpoint rate, sweeps and slides up to four times and checks
bounded angular substeps. An initial overlap stops the trial. A blocked translation or rotation keeps
the last accepted pose. A custom procedural mover can declare a Scripted trajectory.

Each owner has four additional slots. Load-bearing support ranks first, direct sweep hits next,
then neighbours touching either of those bodies. Stable room handles break ties. Six clear ticks
retain a separated member. A locally discovered member starts provisionally from the newest
authoritative sample at or before the requested tick. An awake seed can advance up to 24 ticks.
Additional bodies supply read-only observed hulls. A missing nearby seed can request an interest
refresh on the next live send. Replay never sends that request. A rider stores a point in its floor's
frame and sweeps the change in its world position. The existing jump and step-off policy supplies
the departure velocity.

Private v6 record type 5 adds a 102-byte payload plus the 16-byte record header. It carries the
basis, origin, velocities, last contact normal, ground handle and local point, sleep/freeze bits
and clear-tick age. The room binding and epoch scope the stable authored and runtime handles.
In simulation schema 2 the authority sends `[persistent_id, handle]` pairs in the reliable
join baseline. A restored room can have fewer authored objects than the fresh client scene.
Each replica binds the handle to the named body before using it for owner prediction.
The admission handshake requires matching simulation schemas.
Four records with the avatar use 1,084 bytes before transport framing. A correction restores the
complete owner set and advances pending commands in order. Observation continues independently.

The push law projects requested horizontal motion onto the inward horizontal contact normal.
The target speed is bounded by 5% of walking speed times the squared approach fraction. Each
actor contributes once per prop. Authority sums normal targets in stable actor order, compares the
result with the same pre-contact velocity and caps the impulse by the contributing force budget.
Opposing equal requests cancel, and a tangent has zero normal contribution. Replay changes only
the predicted velocity. Solo retains the authored slide-contact force.

#### Static movement and handoffs

Both solvers test the standing or crouching hull at the two authored stair heights, apply the
air-step policy and probe down for descent. The slide direction, remaining slide and jump
clocks, jump-from-slide latch, bunny-hop speed, shape and step head offset are part of each
eligible checkpoint. Slide, jump, land and footstep audio follow live movement ticks.

The authority tests eligibility with a trial sweep. When a rider crosses onto undeclared dynamic footing, the adapter commits the collision-limited carry and Advanced solves the rider’s own motion once with automatic platform carry disabled for that tick. Other unsupported contacts and legacy modes also use Advanced.
Static ledge capture and a hard landing into a roll synchronize the chart on the input or impact tick.
Each eligible mode retains the same movement generation. Advanced owns the actor's actual transform,
requested and resolved velocities, main and last momentum, posture, hull, timers and
contact summary throughout the crossing. Its first body solve replaces the static contacts.
Returning to the kernel captures those fields at the new origin. Seats and driver changes invalidate the pose revision and keep local
limited look and driver axes. The next sampled command advances the new seat grant.

Before each movement request both adapters query the standing or crouching hull and the
authored head shape at the simulation pose in the bound room's World3D. The hull uses the
environment and water Area layers. The head uses the prefab's water mask. Ladder direction
and bounds and the water box's surface height come from the room geometry. The ladder key
identifies a continuous overlap so a jump-off cannot recapture the same rungs. Depth is
sampled again on replay. No historical actor transform is installed in the physics world.

Ladder entry checks facing and pitch. The tick counter delays detachment on floor contact.
Swim uses aim-relative input, held jump to rise, held crouch to dive, surface clipping and
idle sinking. A ground or air solve commits water entry, then the next swim tick uses
the command sampled on that tick. Clearance and the pre-swim crouch latch determine the exit posture. Oxygen, suffocation damage and their private HUD updates run on authority time.

Holding jump toward a bank or crate tests the authored ledge cast before displacement.
The authority runs it at the live pose. The owner's disabled ShapeCast runs at the simulated
pose in its bound World3D, including during replay. Both exclude the actor, its collision
exceptions and the held body. The cast checks ladder priority, overhead reach, a horizontal
top and clearance for the crouching hull. A static capture moves upward on that tick.
The checkpoint retains the target through rise, middle (request the crouching hull) and
final (move onto the top). Releasing jump aborts during rise. auto_stand_after_climb
requests standing on completion, subject to clearance. The checkpoint stores a shape/provider key and the lip position in its local frame. Each command resolves that point against the current Scripted segment, swept Contact state or observed actor hull. The full transform includes rotation. A missing ledge releases the grip.

An eligible hard landing enters Rolling on the landing tick. The profile derives the
duration once from the first-person roll clip, rounded up to a whole number of physics
ticks. The shipped clip lasts one second, or 60 ticks at 60 Hz. The entry posture and
overhead clearance govern standing on exit. With disable_roll_anim set, a hard landing
skips the roll. Camera animation and landing audio follow live frames. The public pose
can include roll_phase for the observer's mannequin. Gameplay queries use the
simulation head during the climb and roll.

While suspended the owner continues sending commands.
A supported checkpoint must cover the crossing command and leave a contiguous tail of at most
24 commands. On a generation change the next live tick starts a fresh audio clock. The
remote timeline still interpolates 100 ms behind and extrapolates for at most 50 ms.

The post-tick modifier generation covers effective input block, speed multiplier, jump
permission and posture lock. The authority samples these every simulation tick, including
between publications. A correction re-runs pending input under the checkpoint's restrictions.
Stamina uses the checkpoint's private value, run rates, regen delay, regen phase, previous
world height and jump cost. External spends enter through the next authoritative value.
Only the private reliable attribute stream updates the HUD.

Death releases held actions and clears movement history. A reused actor receives a new life
and fresh ladder contact, swim history, slide, jump and stamina phase, retaining its input sequence watermark. Transfer
preparation suspends the source owner. Successful travel retires the source incarnation and
seeds the destination after token, epoch and binding validation. Failed preparation advances
the source revision. The owner discards commands from loading and waits for a fresh scoped
baseline. Old-life, stale-tick and wrong-binding poses are rejected before reconciliation.

### Movement sounds

Each client plays movement sounds for its own avatar and for other players in its room.
For snapshot playback, `NetAvatar` feeds accepted poses to `net_movement_audio.gd`.
The difference in server ticks advances the walking, sprinting, sneaking or swimming wiggle clock. A rising
crossing of 0.9 triggers a step or swim stroke. The footstep detector casts at the
pose's feet and selects the surface profile at the gait's authored volume.

Entering Jumping from the ground plays the jump cue. A ladder jump-off also plays it.
Ground contact after an airborne pose uses that pose's vertical velocity and Advanced's
landing threshold, volume and pitch settings. Sliding starts and stops the avatar's loop.
The owner hears its player-centric jump. Other players' sounds are spatial. A fresh
timeline, forced pose, seat change or new life starts the audio clock silently.

A listen host keeps simulation audio for its own player and feeds captured poses to the
same presenter for remote players in its audible viewport. Dedicated avatars have no
movement audio players. NPC hearing on both authorities still uses `_network_footstep()`
and the room's NPC listeners. Playing a sound on a replica creates no hearing areas.

The predicting owner feeds one live frame per movement tick to `movement_audio.observe()`. Ladder steps use vertical speed, swim entry and exit play one splash using the authored swim stream, and the simulation head observation toggles the underwater loop.
Replay is silent. Entering or leaving prediction resets the audio clock. The first sample
on the new clock seeds its cadence. Observers continue to use authoritative snapshots.

### Fixed-tick authority movement (PR1b)

The authority enables the kernel by default. For a comparison run, launch
`COGITO_AUTHORITY_MOVEMENT=0 nice -n 19 godot --path .` and host from the multiplayer
menu, or add `--headless -- --server` for a dedicated server. The spawner checks
the prefab's movement profile after an authority avatar enters its room. Both topologies use
the same controller. Owners send the existing four-frame command packets. With owner prediction disabled they follow the published poses.

After input sampling and ordered edge dispatch, the authority reads movement permissions,
posture clearance and the previous contact summary. It samples crouch and eligible jump,
derives heading from the current axes, then asks the shared step for a velocity. Two query
bodies with the prefab's shape offsets sweep from an explicit world transform. Stair checks
try the full and half height, forward motion, wall slide and downward support, as in Advanced.
The final sweep resolves sliding and floor snap. The query bodies have zero collision layer
and only enable their mask during a synchronous query. The room adapter exposes
`blocked(pose)`, `support(pose, standing)` and `solve(pose, state, profile, dt)`.
Re-querying uses the supplied pose and the previous contacts in `state`. A caller using
a collision-disabled avatar can supply the original mask to the constructor.

The actor commits the resulting transform, velocities, posture, eye, shape and contacts.
The chart receives state events for existing animation and gameplay listeners. Its physics
callbacks sleep through the entire commit. Jump and slide cooldowns, run exhaustion and
regeneration use physics time on these ticks. The listen player’s own movement audio, NPC footstep
stimuli and attribute updates run once on authority. Interaction checks use
`movement_grounded()` and slope exhaustion uses `movement_floor_normal()`.

Seats and undeclared blocking geometry use Advanced. An unsupported collision discards
the trial before effects or displacement. The chart resumes with live momentum, pose,
posture, timer phases and the last contacts.
The synchronous seat exit pose supersedes the offline sitting transition delay. Death
freezes the avatar, and respawn invalidates its contacts. Forced positions inside collision
geometry use Advanced penetration recovery. The next supported tick captures the actor
again, including changes made by the legacy mode. Delivery to replicas continues at the
normal snapshot rate.

## World interactions

Listen hosts and dedicated servers validate interactions with doors, including keyed locks,
buttons, switches, keypads, spinners, turnwheels and lockpicks. Pressure plates and cutscene
zones detect occupants on the server. Readable, keypad and device interfaces belong to one viewer. Another player can continue moving or
interacting while a panel is open. Inventory changes, including consumption of a disposable
key, take place in the acting avatar’s server inventory. The owner’s HUD and inventory receive the resulting private update.

### Addresses and requests

Binding a level indexes its objects by `(level_key, CogitoPersistentId.of(object))`. The level
key must match on all peers. Authored scene paths relative to the level already provide
persistent ids. An explicitly restored id takes precedence. A duplicate id produces an
error and excludes every object with that id. The component key is the authored path from the
object to its interaction component. Renaming an object or component changes its default wire
address and requires matching content on all peers. Network lookups use the registration
tables built at bind time.

`CogitoInteractionAction.action_id` defaults to the component’s input action, with `interact`
as the fallback for an empty binding. Pass a fifth constructor argument for a component with
multiple actions. The shipped dual component uses `press` and `hold`. A keypad has an
additional `submit_code` action. Prompt text can change or be translated independently.

The local interaction ray drives the HUD. The existing input and context-menu entry points
send the chosen action to `Session/Players/Interactions` on reliable channel 2. A request
contains `level_key`, `epoch`, `request_id`, `entity_id`, `component_key`, `action_id`,
`expected_revision`, avatar `life` and a phase. It also carries the pose revision and command dependency described below. A payload is optional and schema-checked. The
requester can select a registered action. Its actor, the callable, inventory changes and the
resulting world state are all determined on the server.

1. The server binds the transport sender to its admitted avatar. The listen host enters the
   same path directly as peer 1. All RPCs use `call_remote`.
2. The server checks the active level, epoch and object revision. It raycasts from the server
   avatar’s eye toward the configured target or collider, excluding the actor. Reach is the
   actor’s interaction-ray length plus 0.25 m. Carry, posture, air and interface restrictions,
   enabled actions and attribute thresholds are checked against that actor.
3. Hold start and release are distinct requests. Release validates the target again and uses
   server elapsed time. A short dual press selects the quick action. A short plain hold or a
   cancellation spends nothing. Losing the target or the local input context cancels the hold.
4. The server checks key ownership and code validity before committing. An ordinary open on a
   keyed lock can unlock and open it in the same request. Only the acting inventory spends a
   disposable key. Each changed object publishes its own revision, including linked doors
   and switches used as lamps. A wrong code leaves both keypad and linked doors unchanged.
5. A per-connection, per-level result cache remembers accepted and rejected monotonic request
   ids. Retrying an id returns its original result. A competing request with an old revision
   is rejected as `Stale revision`. Retry a newly selected action against the refreshed state.
   Only the requester receives the result, HUD hint text and icon, or instruction to open a
   readable/keypad. Replayed replies do not repeat private presentation.

### Owner action results and local feedback

Reliable channel 2 carries owner-only ordered results. Each record contains a serial,
action key, extended execution sequence, room tick, status (`accepted`, `rejected`
or `superseded`) and server reason. The private checkpoint includes the last issued
serial and its frame can repeat the most recent 128 unacknowledged outcomes. The owner
buffers out-of-order records, resolves contiguous serials once and acknowledges the
delivered prefix. A later movement ack can repeat while new actions complete.

Interaction and inventory requests use separate monotonic request IDs. They carry
the room binding, actor life, pose revision and originating command sequence (u32 on the wire).
A UI callback between samples has no input dependency and uses −1. Its result
records the last command consumed at commit. The authority waits up to 24 ticks for
a missing input and checks the extended sequence against its consumption history.
An expired command returns `superseded`. Validation of reach, holds, stock and
inventory revision still happens at commit. If a forced pose overtakes a container
dismissal, the owner releases the same grant with a fresh scoped request. A seat change can itself create a new
pose revision. Weapon IDs combine action, ordinal and extended input sequence.
Automatic fire reserves ordinal 32 and above for cadence occurrences. A reliable
claim for an input edge can resolve a completely lost redundant batch. Only the
authority's consumed command can fire or transfer ammo.

Use `avatar.feedback.start(key, policy, play, stop)` at the live input entry point.
Keys end in a monotonic integer within their action domain. A tentative start calls
`play()` immediately. A wait start calls it on `confirm(key)`. An ordered rejection,
timeout (3 s), travel, despawn or scope replacement calls `cancel(key, reason)`
and invokes the registered cleanup. The ordinary replay loop only computes post-state.
The ledger suppresses repeated starts and confirms. Baselines are silent.

| Capability | Policy | Presentation |
|---|---|---|
| Primary fire | Tentative | First-person clip, sound, muzzle flash and beam. Rejection stops the pending clip and removes the sound and beam. |
| Reload and ammo selection | Tentative | Eligible reload, long-use ammo top-up and ammo-wheel selection start the owner clip and sound immediately. The private magazine, reserve display and selection reconcile with Commit. |
| Seat claim, swap and exit | Tentative prompt | The owner sees a pending prompt until Commit confirms or cancels it. Seat animation starts on the grant. |
| Other interactions, pickup, dispenser and vendor | Wait | A successful transaction publishes one grant or shared spawn. The owner receives the private outcome and any authored hint. |
| Quickslot equip, inventory and container operations | Wait | The owner HUD reflects committed revisions and authored hints. |
| Observers | Authoritative events | Fire, reload, impact and replicated world state. Private action keys and outcomes stay with the owner. |

The result retains the precise rejection reason for logs and tests. The HUD displays authored
hint keys or short gameplay messages. Protocol errors map to `Unavailable`. Stale revisions,
old requests, short holds and an immediate repeat of a just-accepted action are silent.

### Continuous devices and private views

Protocol version 4 adds `Session/Players/Interactions/Devices` on reliable channel 2.
Enter through the object's usual MP2 request, with its authored component key, reach, LOS,
posture, attribute and revision checks. The server grants one ongoing device per actor.
A second user of the same spinner, wheel or lock receives `In use`. Each private input
contains the level key and epoch, server-issued session token, operation and one integer. The
receiver resolves ownership from the sender. Reopening a device invalidates its old token.
Device requests keep their parent object's entity id and authored component path. The
spinner and lockpick components each publish a separate state row under their own persistent
id. This lets a lockpick share a door with its ordinary key interaction.

Leaving the level, losing the avatar, death or moving out of interaction range releases
the device. Dismissing a private view also releases input and restores its owner's HUD.

- **Spinner.** The owner's mouse or stick drives the existing virtual ring. Whole steps
  accumulate locally. The server accepts one signed batch of up to four steps per physics
  tick and calls the authored `spin_step` for each. It alone evaluates limits, rise,
  overrotation and directional/goal signals. A replica interpolates the clamped value and
  resulting pose from `value` and `pose`. Each live goal crossing plays its sound once. Destruction at the goal
  sets `removed` for silent late joins.
- **Turnwheel.** Press starts an exclusive MP2a hold. The server rotates the wheel from its
  starting pose at the authored speed, capped at `hold_time`. Release after the minimum
  server-observed interval commits once and passes the instigator to each supported linked
  object. A short release, cancellation or lost target restores the starting pose. Live
  observers interpolate rotation and loop the hold sound between start and stop. Baselines
  snap silently to `rotation` and `turned`, including for an observer arriving mid-turn.
- **Lockpick.** The authority checks the acting inventory and initializes the sweet spot,
  tolerance, pick health and skill adjustment from the authored minigame. The owner positions
  the pick with the mouse or stick and applies tension with the usual right input. The two
  input edges are `press` with an angle in tenths of a degree (−900 through 900), and
  `relax` with zero. Physics time, angle error and the authored damage rates determine
  keyhole travel, breakage and success. Only keyhole movement, jam/break feedback and the
  remaining count reach the picker. A break removes one item from one server stack. A new
  pick requires a fresh press. Success unlocks the registered `doors_to_unlock` and emits
  `lockpick_success` on the server. The public lockpick state contains only `disabled`.
  Losing a pick also updates the owner’s inventory and quickslots.
- **Cutscene.** An authoritative area entry consumes the once flag at start. The entering
  avatar's peer plays the authored camera animation and owns the input context. The server
  consumes that avatar's movement sequences as neutral for the clip duration. The owning
  peer may cancel when `allow_cancel` is enabled. With `allow_repeat` another entry may
  start a new viewing. A baseline contains only `triggered`. Author camera and local
  visual tracks for cutscenes. A track that animates a shared object plays only in the
  viewer's scene. Drive shared gameplay through an authoritative object adapter, especially
  on a listen host where the viewer and server share a scene.

### State, baselines and author extensions

The server assigns an epoch at level bind. Live state, events and private results carry the
level key and epoch. At level-ready the server sends the current states and revisions on
reliable channel 3 in chunks of up to 32 objects. A client load nonce identifies the matching
baseline, even when reloading the same key. An acknowledgement releases queued live changes
on channel 2. Each live record carries a state update and a separate presentation event id.
A replica applies the state first, then plays that event once for its revision. A late join
only applies state. The collision body of a door snaps to the target on baseline and follows
the server-selected motion locally on live updates. Server collision controls passage.

Start with a working offline interactable. Its collider belongs to the `interactable` group
and exposes the interaction components used by the local ray and HUD. Give its object root
a stable level-relative placement or a persistent id, then implement the following contract.

| Member | Contract |
| --- | --- |
| `signal net_changed(event: StringName)` | Emit synchronously on the authority after each committed change, including timer, sensor or linked-object changes. |
| `net_state() -> Dictionary` | Return a fresh, compact dictionary of wire-safe state sufficient to reconstruct pose, collision and visible state. |
| `apply_net_state(state: Dictionary, silent: bool)` | Assign replica fields and visuals without invoking gameplay signals or calling linked objects. With `silent` true, install the final pose immediately. |
| `present_net_event(event: StringName)` | Optional one-shot sound or animation for a live change. Handle listen-host presentation in the authority’s local transition. |
| `net_bind_authority()`, `net_bind_replica()`, `net_unbind()` | Optional hooks to install or release role-specific simulation and presentation. |

On a custom interaction component, return stable choices from `get_actions(actor)` and
implement `net_commit(action_id, actor, payload)` to opt in. The actor argument is the
server-resolved `PlayerInteractionComponent`. Keep eligibility queries side-effect free.
`attribute_passes(actor)` checks the threshold without applying effects or sending hints.
Commit the state and emit `net_changed` before yielding. Capture the explicit actor for any
delayed linked operation and check that it is still live before using it.

Override `net_payload_schema(action_id) -> StringName` to reserve input for a particular
action. The default accepts no payload. The built-in `digits` schema accepts 1–16 ASCII digits
as a string, preserving leading zeroes. For a custom numeric panel, return `&"digits"` for
its submission action, validate the submitted value in game logic, and only then change the
object. Extending the wire schema requires a matching change to the server validator.
`actor.send_hint(icon, text)` addresses the acting peer. Offline controllers continue to call
`interact(actor)` and `perform_action(action)` directly.

## Inventories and shared items

Protocol 5 adds `Session/Players/Inventory` and `Session/Players/Containers` on reliable
channel 2. Once the client acknowledges the level baseline and has its local avatar, it
receives a private inventory baseline. The listen player uses the authoritative resource
directly. An inventory revision covers grid size, cells, wallet and quickslot assignments.
The server assigns each stack an integer id scoped to its inventory. Moving it preserves the
id. Splitting it creates a new id. Replica rows carry an item definition, origin cell,
quantity, rotation and, for wieldables, charge and ammo selection. All occupied cells and
bound quickslots point at the same local stack. An empty delta row removes a stack.

The existing inventory panel, HUD, quickslot bar and wheel read this model. Dragging keeps
a local preview until the player chooses a destination. A custom interface can use
`CogitoNet.player_world.inventory.make_request(op, args)` and `dispatch(request)`, or
`submit(op, args)`. Subscribe to `result_received(result)` for the private outcome. Each
request carries exactly `request_id`, `life` (avatar incarnation), `revision`, `op` and
`args`. The server resolves the actor from the sender and validates the current model.
Arguments below are nonnegative integers bounded by the actual grid, stack or bar.
`source` is a cell in the source inventory, `id` is its observed stack id, and `rotated`
is 0 or 1. The first cell and quickslot both have index 0.

| Operation | Positional args | Effect |
| --- | --- | --- |
| `move` | source, id, destination, quantity, rotated | Move, swap, split or merge if both footprints and the quantity fit. |
| `combine` | source, id, target cell | Consume one of each ingredient and insert the authored recipe result. |
| `drop` | source, id, quantity | Create the authored pickup in front of the server avatar and debit its stack. |
| `use` | source, id | Invoke the item with the server actor. Selecting a wieldable equips its stack, switches to it, or puts it away if already equipped. |
| `ammo` | source, id, ammo index | Select the authored pistol ammo type, equip that stack and start reloading after a change. |
| `bind` / `unbind` | source, id, quickslot / quickslot | Assign or clear the owner's binding. |
| `put`, `take`, `external_move` | source, id, destination, quantity, rotated, token, container revision | Move to, from or within the granted container. |
| `take_all`, `close` | token, container revision | Take fitting quantities or release the grant. |

Retries with the same positive id return the cached outcome. The server remembers the
last 64 results per connection and rejects older requests. A rejected mutation sends the
owner a fresh baseline and refreshes any granted container. The public world baseline
contains neither player inventories nor container contents.

**Item use.** The server calls `use(actor)` with the resolved player and returns changed
attribute current/maximum pairs to that owner. HUD displays receive `attribute_restored`.
Consumables, keys, ammo hints, currency items and combine recipes use their authored
behavior. Holding the use action over a wieldable can pick it up and equip it. Holding over compatible ammo can transfer units into reserve and start a timed reload if they fit.

**Pickups and loot.** A press goes through MP2 reach, sight and revision checks. Extended
pickups offer `press` and `hold`. The authority also processes its avatar's auto-pickup
area. An inventory can accept part of a stack. The remaining world quantity reaches all
level observers. An exhausted authored pickup leaves a removal record for late joiners.
Runtime drops use a server-minted `runtime:<number>` id. The spawn record identifies an
item definition whose authored `drop_scene` supplies the prefab, or a registered level
loot component whose `loot_bag_scene` supplies the bag. Player commands carry only slot
and quantity information. Pickups use the shared MP4 body stream. Movement preserves the pickup's
interaction revision so a falling item remains eligible for a request. Grabbing and releasing the
item advance its revision. Loot tables, bag timers
and respawns run on the authority even with an empty roster.

**Containers and vendors.** An MP2 open grants that player a container token. Several
players can hold grants to the same box. A transfer checks the token, reach and both
revisions before editing the two inventories. Each viewer receives changes to the box.
Take-all sends capacity hints to the actor. The vending machine's ordinary button buys one
unit of the product in its authored pickup scene. Its `sell` action accepts the same product
at the button's authored unit cost. Stock is public and each wallet is private.
A successful purchase charges the buyer and decrements stock immediately. The buyer sees the
machine's `purchased_hint_text` with the currency icon. Everyone in the room hears the dispensing
sound once. After `spawn_delay` the server places one instance of `object_to_spawn` at the
`Spawnpoint` with `spawn_rotation`, just like offline. The first player to pick it up gets it.
Late joiners see any uncollected pickup. Restoring a pending purchase completes the dispense
once, silently. Selling removes one owned unit, credits the seller and returns the unit to stock.
`CurrencyCheck.transaction_success(purchaser)` identifies the player who completed the
transaction, including on ordinary paid buttons.

**Laboratory dispensers and loose ammo.** Each button on the Laboratory vending console
activates its authored spawn zone synchronously on the server, just like offline. Laser ammo and
foam rounds appear for everyone in the room and any player can collect them. The range console
spawns three practice targets through the same lifecycle. The three stone rounds on the counter are
loose inventory pickups. Only fired rounds run the projectile lifespan and impact logic.
A successful pickup transfers the stack to its collector and removes it for all observers
and later arrivals.

**Reconnect.** The active server retains inventories, currencies and quickslot bindings by
durable player id. An identity receives its starter items on its first spawn in that server
run. Rejoin restores the profile and creates a new incarnation, request cache and view grant.

### Authoring items and containers

Save each inventory item definition as an authored `InventoryItemPD` resource with an icon
and ship it on every peer. Set its stack size and grid footprint. To make it droppable, set
`drop_scene` to a pickup scene with a `PickupComponent` holding its authored slot. Give
custom use logic a synchronous `use(actor) -> bool` method. Return success after committing
the effect and use the supplied actor for attributes, currency and hints. Mutable custom
fields beyond the built-in stack row need an extension to the stock codec. Put initial
player stacks in the game's starter list.

Derive a container from `CogitoContainer`, supply its inventory dimensions and cells,
and attach a `BasicInteraction` to its collider as in the shipped container scene. Set
`starter_contents` or use a lootable container with an authored loot table. Supply a stable
entity id if the authored path can change. A custom interface can read the active stock
and token from `CogitoNet.player_world.containers` after the private open.

## Wieldables

Selecting an inventory cell, quickslot or wheel entry sends the same revision-checked
`use(source, stack_id)` transaction. The private inventory baseline and deltas include
`equipped` (zero for empty hands), `generation` and `reloading`. Use
`inventory.local.equipped_stack()` for the owner stack. The existing stack row carries
magazine charge and ammo type. Moving the stack preserves the selection. Removing or
transferring it cancels reload and clears the selection. Reconnecting retains charges and
reserve ammo. A living player rejoins with empty hands. A dead player retains the equipped
stack for the next respawn.

`player_world.avatar_for(id).wield` exposes `public_item` (definition resource path),
`light_on` and `aiming`. The server sends these fields with the initial avatar spawn and
on changes over reliable channel 0. Clients and the listen host display each other
player's equipped mesh on the mannequin's right hand. A runtime `BoneAttachment3D`
follows `Rig/Skeleton3D` bone `DEF-hand.R` through locomotion and reload. Holstering,
dropping the item or dying clears the mesh. Sitting, driving and rolling hide it for
the duration of the pose. The flashlight beam still follows the head. The owner sees
the authored first-person model and its visual animation tracks.

The observer uses the item's `wieldable_mesh` with scripts and collision stripped.
Its hand model uses world-layer geometry and depth-tested copies of the first-person
materials. Walls and the mannequin can occlude it. The owner's materials retain their
authored clip-space depth scale.
The grip is authored in the wieldable scene: a `Marker3D` named `ThirdPersonGrip`, a direct
child of the mesh node, marks the palm (hand-bone frame; +Y runs from the wrist toward the
knuckles). A mesh without the marker uses the default palm offset, 0.075 m along local +Y
(`Wieldables/third_person_grip.gd`). To tune a grip, open
`res://addons/cogito/Wieldables/grip_preview.tscn`, pick the wieldable, move its marker in
the wieldable scene and save: the preview shows the mannequin's hand as observers see it.
Observers build this view locally from the spawn or equipment change in protocol 28.

### Wield input and world commits (NS6, protocol 27)

The owner samples carry first. A grip consumes primary through release, including the
frame after grant loss. For an eligible wield action the same movement command records
the equip generation, aim, ordered edges and fire intent. Bit 29 adds an eight-byte
displayed room tick to the redundant command frame. A trigger edge uses ordinal 0 and
an automatic occurrence uses ordinal 32. Commit validates control, equipment, magazine
and tick-based cooldown once for that sequence. Damage uses the current authority eye.
The server validates the display timestamp for hitscan and bounded melee.

The v6 owner set carries Input record (1, 3) while wielding. Its 56-byte payload holds
equip generation, remaining cooldown and reload ticks, authored durations, weapon and ammo
type, magazine, capacity, reserve units and the next available ammo type. After an ack the
owner restores the record and applies its outstanding commands as value changes. Inventory
revisions also seed the private phase. A rejected action reports its authoritative phase.
The owner HUD can display a projected magazine and reserve while the inventory stack remains
server-owned. Local ADS follows held secondary in the same sample.

Reload starts from the reload edge, a compatible world-ammo hold or an ammo-wheel selection.
A holstered pistol can display the new view and start its reload on wheel selection.
The owner keys each clip and sound to the originating command or transaction. The reliable
reload event confirms that key and starts the clip for observers or a server-originated
reload. The server spends reserve units at the end of the authored interval. An ammo
change checks placement on a copy of the grid, then exchanges reserve and magazine as one
transaction at completion. Consuming the incoming stack can free the only space for the
old rounds. Switching equipment, death or a carry grant interrupts the timer.

Pickup, dispenser use and vendor purchase use the revision-checked interaction endpoint.
Only a successful commit changes stock or balance and creates the shared pickup or updates
the collector’s private inventory. Retries return the original outcome. Two attempts on
one revision can produce exactly one grant. Observers apply the resulting world revision.
The losing requester clears its pending interaction on the private result.

**Hits and consumables.** The laser ray and pickaxe sweep start at the authoritative Advanced
eye and follow the accepted aim, excluding the shooter and using the item's range and damage.
The pickaxe also checks the wielder's stamina. A hit emits the target's existing
`damage_received(amount, shooter, direction, point)` signal. A player target uses its
existing attribute damage entry point. Hitbox listeners receive the shooter as instigator.
MP2-adapted objects such as shootable switches publish their ordinary state changes.
A drink applies its authored consumable effects to the wielder at the end of the server
equip delay and spends one unit. Player attribute changes use the owner’s MP5 meter stream and silent HUD refresh.

**Projectiles.** The toy pistol launches the equipped definition's selected projectile.
A throwable uses its authored override or its drop scene. Each launch gets a fresh
session serial, independent of node identity and the offline pistol pool. The server
evaluates the published launch origin, velocity and gravity on the room clock and sweeps between successive tick positions. First contact ends
that flight before damage or pickup creation. Foam rounds and soft darts deal physical
damage to soft targets. A projectile without material properties, such as the stone round,
also damages hard targets. Cold/poison buildup and elemental damage use the target's element
API. Burning and wet darts apply the authored contact reactions on the server. A recoverable
dart or foam round becomes one MP3a runtime pickup with a separate id and normal pickup
validation. An expired flight simply despawns.

Ready observers receive epoch-scoped reliable launch and end records on channel 2.
A launch publishes the flight ID, shooter life, item and ammo index, launch tick, rate,
origin, velocity, basis and gravity. The Scripted provider evaluates
`origin + velocity * t + gravity * t² / 2` with time in seconds since launch.
The owner starts one tentative mesh and binds it by action key, life and pose revision.
A local visual ray can stop this mesh at geometry. Only the server resolves the impact.
Every three room ticks the server publishes the IDs still clear through that tick.
Observers evaluate their displayed tick up to the latest cleared tick, including when
an end packet is late. Late join receives the launch record and its clear horizon.
Frozen NPC flights save the instantaneous position, velocity and time left.

**Feedback.** Eligible fire and reload play on the sampled tick. A rejection retires
the clip, sound, muzzle flash, beam and tentative launch through the action ledger.
Replay advances the private record without playing effects or invoking gameplay.
Accepted fire, reload and confirmed impact events reach level observers once. A hitscan weapon with an
authored ray scene (the laser rifle's `laser_ray_prefab`) draws it like offline: the owner
predicts it from the viewmodel muzzle to its own camera hit and drops it with a rejected
shot. On an accepted fire event, observers place the flash at the visible weapon's
`Bullet_Point` and draw the rifle beam from there to the server's trace end. If a
weapon switch or a hidden hand makes that muzzle unavailable, the effect uses the
event's firing position. The owner receives the
confirmed impact position and normal for the authored impact effect and decal. Game
presentation code can subscribe to `player_world.combat.presented(actor, event, point)`,
`player_world.projectiles.launched(id, visual)` and `ended(id, impact)`. The dedicated server keeps only simulation data and passes a null visual.

**Authoring.** Give the inventory item an external `WieldableItemPD` definition. Its
`wieldable_scene` can use or extend one of the six shipped wieldable scripts. Configure
damage, range, charges, ammo types and animation names as for offline play. The network
profile reads those exported settings from a detached instance. Keep viewmodel animation
tracks visual. Use a `CogitoProjectile` scene with mesh geometry for a launch, and a
pickup scene with a `PickupComponent` for recovery. These settings provide the owner preview, shared ballistic trajectory, authoritative impact and ordinary damage, element and quest receivers. To add a different behavior, extend
`net_wield_profile.gd` and the authority action in `net_wield.gd`. Add a recipient-side
effect only if the existing visual events are insufficient. Game-specific destructibles
can publish their result with the MP2 state adapter contract above.

### Historical hit registration (NS8, protocol 28)

For each occupied online room the server seals hit geometry at the end of the player
tick, after seat attachment and grab arbitration, alongside the owner checkpoint and
before the next Jolt impulse. A ring holds 32 completed ticks. Each shot can go back
at most 200 ms. The trigger command already contains the fractional displayed tick.
A plausible age is the full measured RTT (downstream before the frame was displayed,
upstream before the command is consumed) plus the server queue age and 100 ms of
observation delay, within 1.5 ticks plus measured jitter. At a round trip above about
100 ms the real view is older than the 200 ms cap, so such shots clamp to the cap. The server also bounds the
hint by snapshots sent and the extrapolation horizon. A future, stale, unavailable
or implausible hint uses the server estimate. Each fresh automatic occurrence gets a
new estimate. The shooter’s current life, room binding and available frame brackets
further limit the interval. Until a first usable frame exists the server checks the
current world.

The rifle traces from the simulation eye through the forward muzzle segment. The pickaxe
sweeps an 8 cm radius sphere over its authored range. Both check initial overlap.
For each query the server places static proxy RIDs in a private World3D. A fractional
sample interpolates matching shape poses. The lower tick selects stance and enabled
shapes. A seated actor's local pose composes with the interpolated vehicle pose. The
holder link and box hull come from the same authority frame as players, NPCs, vehicles
and scripted cover. Door and plate motion is sampled after the authority drive. The
weapon keeps its existing carry, ammo and cadence guards.

The first solid intersection ends the attack. A removed blocker can absorb an older shot.
A missing collider record uses the live obstruction query or rejects the shot when its
obstruction can no longer be checked. Current life and friendly-fire policy govern
damage. A late shot can reach an opponent just after they reach cover. When the displayed
state falls outside the cap, the accepted geometry can differ from the display. NPC
attacks, projectile travel, explosions and thrown-body impacts use server-time physics.

A custom movable hittable registers its physics body at scene bind or runtime spawn.
Declare each participating shape owner in the simulation profile's `hittable` list
and give it a nonzero `hit_layer`. Declare locomotion through `blocking` and
`query_layer` separately. Use the authority shape enable flag for posture changes.
Change the shape resource when replacing a hull. For a discontinuous custom body
move increment its integer `net_hit_revision` metadata at the teleport. Use the normal
avatar forced-pose and life APIs for players. Register each new lifetime with the room.
For damage, implement the existing receiver described above. Immutable shape copies
are shared by retained frames. Static CSG and grid shells participate through the
live room obstruction query.

The rewind cap is the server setting `max_rewind_ms` (default 200, 0..1000) or
`--max-rewind-ms N`; the history ring grows with it. A larger cap compensates players
with a higher round trip fully, at the cost of more hits behind cover for the target.
Set `lag_compensation=false` in the server configuration or pass
`--lag-compensation false` after the engine argument separator to use NS6 server-time
hits. The default is enabled. `COGITO_LAG_COMPENSATION=0` supplies the opt-out default
for the test matrix. The switch is local to the authority. The server signal
`player_world.combat.shot_resolved(record)` reports the commit tick, accepted view
tick, age in milliseconds, timing reason, first blocker, result and query time in
microseconds. The measure scenario publishes age buckets with upper bounds 50, 100,
150 and 200 ms, timing reasons and query CPU percentiles.

## Rigid bodies, carry and seats

Protocol 7 adds the level-scoped `Session/Players/Bodies` stream. Both server topologies
run Godot physics at the project physics rate. Authority Jolt resolves the physical props, buoyancy and impact callbacks. Observers freeze their
replica bodies and interpolate meshes on the room clock. Local interaction rays can still query the
latest accepted collider. First observation and rest install the mesh immediately. Owner movement
and its correction suffix use the private geometry described below.

| Body and observer | Delivery |
| --- | --- |
| Awake within 24 m of any avatar, or driven vehicle | Up to 20 Hz to interested peers |
| Other awake body | Up to 5 Hz |
| Observer farther than 96 m or in another level | No motion traffic to that peer. Server physics continues. |
| First observation or return to interest | Reliable current pose at the next body tick after level acknowledgement, applied immediately |
| Sleep or freeze | One reliable final pose, followed by silence until movement, wake or interest re-entry |

Each ready observer receives at most one body batch per 20 Hz tick. A batch shares a level,
epoch and physics tick. Its rows contain a registered id, transform, linear and angular
velocity and playback flags. Ordinary motion uses unreliable channel 1. A batch containing
an interest baseline or final rest pose uses reliable channel 2, ordered with runtime
spawns. The entry tick distinguishes a new observation even if motion overtakes the baseline.
Playback interpolates position and orientation 100 ms behind the server clock and extrapolates
for at most 50 ms. The holder uses its private grip while prediction is active. An authored
`ImpactSounds` collision sends a one-shot to ready listeners in body interest. Joining or
returning to interest installs the pose silently.

### Carry, release and grip transfer (NS5, protocol 26)

The ordinary interaction request checks the actor, component action, strength, reach,
line of sight and object revision. The server orders eligible grabs in the same room
step by peer ID, preserves each sender's order and grants the whole entity to one actor.
`world.holders` names the holder publicly. The owner receives the private generation
with the room binding and actor life. Before starting a tentative grip, the owner checks
the replicated actor and holder state, the component's action and attribute requirement,
and the same reach and visibility rules as the server. An insufficient-strength request
still returns the authored hint. Repeated presses share one pending preview.
The next common checkpoint supplies the body and actor state for the pending commands.

Both simulations derive the carry target from the sampled actor root, head, look,
authored marker, distance offset and available object bounds. Mouse look moves the
solo marker before the physics command is sampled. Protocol 28 uses bit 24 of the network button word to preserve that timing in
the redundant command history. The local Confirm action is filtered out of this word.
The network room retains the physics order of its authored player and carryables.
A carryable following the player samples the current marker on the pickup tick.
For a carryable running earlier, immediate mouse input rotates the preceding marker,
while movement and head cadence advance on their usual tick. Replay restores the
preceding aim from the actor checkpoint. The sampled interaction ray excludes the
holder and held body. The authority checks the break distance against the reachable
target. Authored CCD and carrier contact notifications also apply while carrying.

Owner prediction and authority apply the final spring velocity and release on the command
where the body reaches the authored break distance from the reachable target. The owner
presents that command as the start of free flight while the release acknowledgement travels.

For a rotation-locked box or cylinder with one non-bouncy shape, the grip preserves the
authored CCD setting. Jolt permits a small overlap with the floor at rest. Owner replay
resolves normal velocity, friction and penetration against up to two static bodies so the
prop can slide and lift off on the same command as the server. An authored CCD body uses
a sweep above Jolt's movement threshold. For a discrete body, the spring preserves the
impact velocity when the end pose reaches the obstacle. A sweep limits a step that would
pass through it. Moving, bouncy and more complex contacts use the swept fallback.

A release from resting contact can leave the free sweep blocked in the initial overlap.
The former owner's running private Jolt flight then supplies the pose from that step.

Contact advances the owner's hull inside its private space. Manual rotation tests
intermediate orientations. The owner's mesh uses the simulated body orientation and
a collision-limited camera translation during correction. Between physics steps,
turning the camera changes the view of the same body pose. Other viewers interpolate
the ordinary body stream on their observation clock.

A direct grip takes precedence in the owner's bounded Contact set. V6 record 5
carries the physical pose and velocities. Record 8 on the same handle uses the grant
generation as its lifetime. Its 50-byte payload contains the previous target, eye
offset, cadence, intensity, component index, initialization flag, remaining flight
ticks and last applied command sequence, operation and rotation vector. Each record
has its own 16-byte header. Restoring these values has no gameplay callbacks.

Secondary plus mouse or right stick collects up to 48 units of rotation per tick.
A throw or drop takes precedence over rotation. Flag 28 in a movement command
introduces a 17-byte trailer containing the grant (i64), operation (u8) and two
rotation components (f32). All four redundant copies refer to the same command.
The carry sampler consumes primary through button-up, including when a grant ends
and the previous weapon becomes available again. Commit validates the generation,
applies the authored mass limits and stamina policy once and publishes an action
result. A stale release cannot affect the next grant. Contact predicts the initial
impulse and up to 12 ticks of flight. The release acknowledgement identifies the entity
and the server tick. During predicted flight the joined holder seeds a layer-zero rigid
body in its private contact space. It continues at the owner’s physics rate through the
handover and impacts. Each new server sample reanchors free flight using fixed steps,
gravity, drag and shape casts. Across a collision, the private physics engine supplies
the bounce or roll. The display horizon is capped at 300 ms.

The release clock retires its lead once the delayed interval also shows little linear
or angular movement. After three seconds a continuously moving body advances at 98%
of real time until the room clock catches up. A reliable rest pose
returns the mesh to the room timeline immediately. Observers use
the ordinary room clock throughout. Death, seat entry, departure, disconnect and excess
distance also release the grant. The carried object's pickup action stays available.

### Seats, drivers and passengers (NS7, protocol 28)

The ordinary seat interaction submits a claim, swap or exit to Commit. The server checks
the actor, reach, posture and authored area. Eligible seat and grip requests share the
consumed-command queue, with peer ID breaking ties. The loser receives `In use` and
the tentative prompt clears. A failed swap preserves the actor's original seat. An
auto-seat can also claim through its authoritative overlap. A successful grant publishes
the durable occupant ID, increments the pose revision and starts the sitting animation.

Both multiplayer and solo try the seat's `placement_on_leave` pose first (ORIGINAL, the
Leave Marker for TRANSFORM and AUTO, or DISPLACEMENT), then the Leave Marker, the approach
displacement relative to the current seat and the original pose, then eight points on a
1.25 m ring. AUTO no longer runs the random navmesh search; the ring replaces it. Each candidate must
fit the player's standing hull. A blocked voluntary exit returns `Exit blocked` and
preserves occupancy. Disconnect, identity takeover, death, departure and seat removal
release the grant once. Driver release zeros the vehicle's momentum. Other seats retain
their grants.

A v6 private record at (1, 4) uses the seat grant generation as its lifetime. Its
125-byte payload contains the vehicle pose, marker basis and offset relative to the
vehicle, linear velocity, turn momentum, driver generation and driving flag. Avatar
life, room binding and pose revision scope the enclosing checkpoint. The shipped chair
uses the same steering, damping and integration for solo, authority and driver prediction.
The first command sampled after a grant can move the vehicle. The owner compares
position, orientation and momentum at the acknowledged command before replaying its tail.
Only the live step emits `vehicle_moved`. Each peer clamps seated yaw and pitch locally.

Other peers sample vehicle motion on the room clock. Passenger and observer presentation
compose the seat marker with the same displayed vehicle pose, including when a driver
looks at the passenger on their own predicted vehicle. In the solid-player profile
the seated actor also retains its declared movement hull at the observed tick. The
default profile lets players pass each other and both profiles block against NPCs.

**Snap slots.** The server's snap area matches the expected scene or its nonempty authored
object name, releases the entering body's carrier and freezes it at `SnapPosition`. The
slot's MP2 row carries `occupied` and `object` (body id). A second overlap cannot claim
the occupied slot. Grabbing or destroying the snapped body releases its slot. Restoring a
slot baseline updates its marker and prompt without playing a placement sound.

**Authoring.** Place a `RigidBody3D` under the bound level, with matching content and a
unique authored path or persistent id on each peer. The level registry indexes plain
bodies as well as `CogitoObject` and `FloatableBody3D`. The spawn service registers runtime
pickup bodies automatically. A custom spawn service must first create the matching object
on each peer and register the same server-issued id with `world.entities.register_runtime`.
Attach a direct `CogitoCarryableComponent` child to the interactable rigid body to allow
grabs. A matching registered body with a supported convex collision shape gets the
shared owner spring, manual rotation when enabled, release prediction and observer
playback. The designer sets the existing component distance, spring gain and break
distance, plus the player interaction handler’s throw and stamina settings. An authored `CogitoBodyDrag` on a rigid body uses this same contract. For a seat,
use `CogitoSittable` with its `BasicInteraction`, sit marker, look marker and optional area
and exit marker. For driving, use `CogitoVehicle` and point `vehicle_node` at the
level-local vehicle body. The vehicle itself is the default network target. For a physical vehicle with
game-specific dynamics, declare a Contact adapter with replayable state and collision
geometry, or publish authoritative Observed motion and attach the seats to that body.
The chair kernel describes the shipped axes and damping. A custom gameplay callback
outside the body's physics loop must check its branch authority.

**Bandwidth.** Motion traffic grows with the number of awake bodies inside each observer's
interest radius. Sleep eliminates repeated rows. Reliable interest entry and world baselines
add bursts. The process harness prints received RPC payload bytes per second per file-bus
client during the physics scenario, including player snapshots, world events and inventory.
These measurements exclude ENet, IP and link headers.

## Attributes, damage and respawn

On dedicated and listen servers, the authoritative avatar advances all its attributes, including sprint and jump costs, regeneration, underwater oxygen, suffocation and sanity. Each hazard and attribute zone tracks its own occupants, delay and hint counters. Leaving a zone removes that player from that zone. Water checks the individual avatar’s head. Online, authored light zones drive the HUD light meter on both server types, so the same level works headless. They affect NPC sight only when the player prefab has its own visibility attribute, as offline. The offline light meter keeps its camera sampling.

| Recipient | Reliable channel 0 payload |
| --- | --- |
| Owner | Every attribute’s exact current and maximum on spawn, join and respawn. Changes send sparse pairs, normally at most once per 100 ms per attribute. Attributed health hits, a cumulative health loss of at least one point, and death bypass the cap. Only the dead owner receives the remaining delay. |
| Same-level observer | Public `health_fraction` (0–1) and `dead` on spawn, health changes and life transitions. Read `player_world.avatar_for(id).health_fraction` and `.actor.is_dead`. |
| Other levels | No avatar vitals. Server-side simulation continues independently of observers. |

To add a meter, attach a direct `CogitoAttribute` child to the player prefab on every peer and give it a unique `attribute_name`. Its current/max pair joins the owner stream automatically, including when `dont_save_current_value` is enabled. Put gameplay ticks in the component’s processing callbacks. Replicas freeze these callbacks and ordinary mutations. `apply_replica_value(current, maximum)` installs authoritative values and emits only `attribute_restored`. Bind custom HUDs to that notification as well as the normal local `attribute_changed` signal.

Player damage enters through `victim.decrease_attribute(name, amount, source)`. Pass the shooter, melee wielder, projectile instigator or attributed body as the source. The server resolves the durable attacker ID and calls `player_world.death.can_damage(attacker_player_id, victim_player_id, source)`. The default allows self-damage and environment/NPC damage (empty attacker ID). With `friendly_fire=false`, another player’s hits, including impacts from a carried or thrown body, leave the victim’s attributes intact. A dead avatar ignores further damage. Games can assign a team-aware `CogitoNet.damage_policy` callable with the same signature before opening the session.

At zero health the server marks the current incarnation dead once, releases its interaction, carry, seat and driver grants, clears held input and holsters the weapon. The mannequin’s rig tips onto its side. Movement, interaction and combat are rejected while dead. Only the owner sees the death screen and countdown. Esc opens their pause menu, the mouse is released and other players and the server clock continue. The default policy retains inventory, wallet, quickslots, selected equipment and quest state. A weapon holstered to carry a body is re-equipped after respawn.

The button sends a reliable request containing only the owner’s observed incarnation. The server resolves the sender, checks death and the monotonic deadline, and selects a spawn. Success assigns a new incarnation and pose revision, discards the old command and interpolation history, sends a private baseline, closes the death screen and restores gameplay input. An early, duplicate or stale request cannot change state. The deadline governs the connected incarnation. On reconnect the persistent profile applies the respawn policy once and restores the holdings left by the original death.

### Authoring respawns

Place `CogitoRespawnPoint` markers in the level. Each has an `enabled` switch and a free-form `tag: StringName`. Only enabled markers in the avatar’s own level instance are candidates. In node-path order the default policy picks the first point at least one metre from every other avatar. If all points are occupied it picks the greatest clearance, breaking ties by path. With no candidates it uses the same spawn selection as a joining player.

Configure game hooks alongside `CogitoNet.spawn_policy` before calling `host`, `start_server` or `join`.

```gdscript
CogitoNet.respawn_policy = preload("res://game/clinic_respawn.tres")
CogitoNet.death_screen_scene = preload("res://ui/player_death.tscn")
CogitoNet.damage_policy = team_rules.can_damage
```

Subclass `CogitoRespawnPolicy` for server rules. Override `select(player_id, level, candidates)` to return a level-local transform, `on_death(player_id)` to apply a penalty once, and `restore_attributes(avatar)` to change recovery. The default restores health, oxygen, stamina and sanity to their maxima. Override `auto_respawn(player_id)` to return true for automatic respawn after the configured delay. The same deadline and life checks apply.

The optional death screen is a `Control` instantiated under the local HUD. Implement `open_online(actor, remaining_seconds, request: Callable)` and `close_online()`. The first method presents the countdown, takes local mouse/input ownership and calls `request.call()` on button activation. The second releases that ownership. The built-in screen also supports Main Menu and Quit. The server exposes private rejection signals on `player_world.death` for custom feedback.

## NPCs, perception and combat

The level server runs each authored `CogitoNPC` even when nobody can see it. Its navigation agent, behaviour chart, detectors, attack timers, hitbox, panic movement and death logic have one authority. A client binds the same actor as a presentation node and registers its movement hull in the owner's historical query space. Its chart stays frozen, its proximity areas and avoidance are disabled, and its animation tree consumes replicated posture and velocity. Offline levels use the authored chart, detectors, damage, ragdoll and save format.

### Perception and target policy

Each physics tick the server evaluates the admitted, live avatars in the NPC’s level. Each player has an independent cone/LOS test, visibility, sight and hearing suspicion, decay timers, distance and last-known point. A wall in front of one player leaves every other player’s ray independent. Sight compares the player's visibility attribute with `minimum_visibility` on the same raw scale as offline `SightDetection`. A player prefab without a visibility attribute is always fully visible, as offline. The meter the server adds in place of a rendered light meter only drives the HUD light meter and does not hide players from NPCs. Footstep and landing stimuli come from the server movement clock. They work with the footstep audio node removed. Thrown-object impacts can carry the responsible player’s identity.

The default `CogitoNpcTargetPolicy` considers visible candidates with positive suspicion. It adds normalized sight suspicion and one quarter of normalized hearing suspicion, then gives the current candidate a configurable `hysteresis` bonus (default 0.15). Equal scores favour the closer player, then the lexicographically smaller stable player ID. A lost target leaves its last-known point for the search. Death, departure, despawn and input-blocking cutscenes remove the candidate. A new avatar incarnation starts with fresh suspicion.

Set `CogitoNPC.target_policy` on an individual NPC, or assign a shared default before opening the session.

```gdscript
CogitoNet.npc_target_policy = preload("res://game/security_targeting.tres")
```

Derive the resource from `CogitoNpcTargetPolicy`. Override `eligible(npc, actor)` for game-specific exclusions. Override `choose(npc, candidates, current)` to return a player ID or an empty string. Candidate rows are keyed by ID and expose `actor`, `sight`, `hearing`, `visibility`, `visible`, `score`, `distance` and `last_known`. Treat them as read-only. A policy can direct investigation to a heard candidate’s last-known point. Firing requires a visible, eligible target in the same incarnation.

### Replication and authoring

| Data | Delivery |
| --- | --- |
| Position, orientation and locomotion velocity | Shared MP4 motion batches within 96 m. Moving NPCs send at up to 20 Hz when a player is within 24 m, otherwise 5 Hz. Replicas use the 100 ms interpolation buffer and up to 50 ms extrapolation. Entry and final rest poses are reliable. Protocol 25 NPC rows also carry the active locomotion-shape bits. Changing the hull of an idle NPC publishes a fresh pose. An unchanged idle pose drops out of subsequent batches. |
| Behaviour, target ID, walk/run, upper-body posture, equipped mesh visibility, melee phase, health fraction and death | The MP2 join baseline includes nearby actors and deaths. Reliable, change-driven interest updates carry the current MP2 revision at up to 20 Hz. An in-progress melee swing includes its age. Joining and returning to interest install state silently. |
| Sight/hearing indicators and combat music | Reliable per-listener updates carry quantized suspicion and a music request. Each client and the listen host resolve requests from their own NPC sources. Leaving interest clears that source. The dedicated server has no listener. |
| Barks, shot, hit and death effects | MP3 combat events go to current observers in range. A hitscan fire event supplies muzzle and impact points for the flash, sound and tracer. Ballistic weapons use the server projectile sweep. An authored bark identifies the processor’s sound property in the shared scene. These one-shot events are absent from baselines. |

Player hits use the server hitbox, including knockback and hit reactions. NPC attacks enter MP5 with an empty attacker player ID. Disabling friendly fire leaves NPC damage enabled. On death the authority publishes the dead actor, runs its death signal once, and spawns the configured pickup or loot component output through the runtime spawner.

### NPC corpses

On death the authority instantiates the NPC's authored ragdoll scene at the NPC's pose.
The dedicated server and listen host start the same full physical-bone simulation as solo.
The mannequin has 40 physical bodies. Their joints, shapes, damping, masses and collision
filters come from the scene. The corpse has one runtime ID.

Protocol 16 appends a bone payload to the MP4 row for a corpse. The batch envelope carries
the level key, epoch and server physics tick.

| Row index | Field | Representation |
| --- | --- | --- |
| 0 | Corpse ID | Runtime ID string |
| 1 | Root frame | Global Transform3D centred on the hips, with the ragdoll root's orientation |
| 2–3 | Linear and angular velocity | Two zero Vector3 values in the shared body header |
| 4–6 | Reset, interest-entry tick, rest | Bool, int, bool |
| 7 | Physical-body poses | One PackedByteArray, in physical simulator child order |
| Per bone, bytes 0–11 | Body origin relative to the root frame | Three little-endian signed int32 millimetre coordinates. Maximum rounding error 0.87 mm in 3D. The range accommodates separated bones during long falls. |
| Per bone, bytes 12–15 | Body orientation relative to the root | One little-endian uint32. Two high bits identify the largest quaternion component. The remaining three components use 10 bits each over ±1/√2. Reconstruction uses a positive omitted component. |

Each mannequin pose takes 640 B. The standalone Variant row for `runtime:1` measures
784 B. A falling mannequin adds 15,680 B/s per observer at 20 Hz when a player is within
24 m, or 3,920 B/s at 5 Hz further away. Each observer's interest ends at 96 m. These
figures exclude shared batch, RPC and transport overhead. A reliable final row records
sleep. Subsequent corpse motion traffic is 0 B/s until a bone wakes or a viewer needs
a new baseline. Unheld joints that remain awake for 10 seconds of simulated room time are
put to sleep together. Carrying suspends this cap. In a headless Godot 4.7.2/Jolt run,
12 separated mannequins falling onto a floor cost a median 0.31 ms of additional process
CPU per awake corpse per 60 Hz physics step (five paired 144-step windows against the
same empty floor, including scene updates, without observers).

Clients sample the root and every physical pose at the room’s observation tick.
A baseline, teleport over 4 m or rest row snaps the whole skeleton. Invalidated subscriptions
get a reliable entry pose on interest re-entry, room travel or reconnect, including when
the corpse is asleep. The client removes the authored body offsets to place skeleton joints
and moves kinematic collision shapes to the displayed physical poses. The interaction ray
can select the authored hip and neck grips. Both use the corpse ID and their own component
path. One exclusive carry grant covers both. The authority validates reach and sight to the
selected bone and drives it in the full joint simulation. Contact advances the selected
bone hull for the holder. Its rendered skin retains the relative poses from the observed
joint stream, aligning their selected hip or neck to the corrected grip. On release
other viewers continue on the same authoritative joint timeline.

A world snapshot stores the runtime spawn spec and the body stream's root and packed pose.
Restart restores each bone and puts it to sleep. An old rigid-box record uses the former
model offset and prone rotation, then settles under joint physics. For pre-MP10 records
the spawner resolves the NPC ID and index using the archetypes cached before NPC removal.


For a custom behaviour, add the server-side state processor and a chart transition from each state that can enter it. Extend `CogitoNPC.net_state()` and `apply_net_state(fields, silent)`, preserving the base fields and calling the base apply method. Store durable animation parameters in those fields, including any phase needed for joining midway. Replica apply must only install presentation values. Send transient cosmetics with `player_world.combat.npc_event(npc, event, point)` on the server and handle custom events on `npc_presented`. Keep damage, item spawns and navigation in server callbacks. NPC state and event payloads must be understood by both content builds.

## Elements

The listen host or dedicated server owns contact reactions, area overlaps, fire spread, heat,
wetness and conduction, cold, poison, resistance, fuel and destruction. Simulation continues
in an empty room. The server drives NPC panic, stun and automatic struggle through the MP6
chart. Player movement edges reach the server through MP1 even while frozen so that a fresh
press can struggle against the ice. The owner can still look around. Authoritative speed and
action restrictions also gate the owner's interaction and wield feedback.

Protocol 11 adds `Session/Players/Elements`. The server samples continuous values at 10 Hz. A flag transition wakes its component for
the next physics tick. It batches changed rows for each ready observer within the MP4 radius of 96 m. A batch carries the level key,
epoch and server simulation time. Each row carries an entity/component identity, revision,
interest-entry flag and packed integers. Avatar rows share reliable channel 0 with spawns.
Props and areas share reliable channel 2 with removal and RESET. Settled values cost no
repeated rows. Continuous element samples leave interaction revisions alone. Toggling an area with a direct
interaction component also advances its MP2 request revision.

| Component | Public state |
| --- | --- |
| Properties | Material flags and burning, wet, charged, chilled, frozen, poisoned and charred bits. Five buildup levels in steps of 1/32 unit. Remaining fuel in tenths of a second. Absolute fuel and buildup expiry times in server deciseconds, with −1 for no deadline. Element props with a health meter also replicate its value to 0.01 for the stand readout. |
| Area or fluid | Enabled and charged flags, dousing/reignition buildup in 1/32 units and the charge-hold deadline. The enabled flag drives the scene's authored visuals. |
| Actor | Stun, speed multiplier in thousandths, action permission and stun, cooldown and refreeze-immunity deadlines. The owning Advanced avatar binds the HUD and vignette. Other players and NPCs show their configured world-space effects. |

On first observation or return to interest the replica installs the current state and
persistent effects silently. Live fire transitions can play the authored sounds; live stun
can flash the owner's vignette. Replicas never start a heat sensor, gameplay timer or panic
transition. Destruction uses the MP3 removal record. The Laboratory RESET button installs
fresh authored stand objects under the same registered IDs, including consumed grass.
DROP BALL releases the authoritative rigid body and MP4 delivers its movement.

Area damage and subsequent burn, cold and poison ticks enter MP5 with an empty attacker ID.
The damage hook still receives the source node. Friendly fire does not protect a player
from a hazard. A direct weapon hit uses the shooter's identity. By default, a rejected hit
also suppresses the dart's exposure. A game can assign a Callable to
`player_world.projectiles.element_contact_policy`. It receives `target, instigator, damage_allowed`
and returns the desired exposure decision. For example, it may allow a protected
player to be soaked by a wet dart. Subsequent status damage is environmental regardless of
who originally applied the buildup. `CogitoNet.damage_policy` can veto those ticks as well. If a game authors `BurnOutResult.DESTROY` on an online actor,
burnout deals its remaining health as environmental fire damage and uses MP5 or MP6 death.
This preserves the player respawn binding and the NPC corpse lifecycle. Both stock actors
use `BurnOutResult.NOTHING`.

For a custom prop, put the normal `CogitoProperties` scene under its stable, level-authored
object and expose it through the object's `cogito_properties` member. For a custom area,
extend `CogitoElementArea`, configure its mask, exposure and `visuals`, and connect a switch
to `set_enabled`. The registry discovers these components at level bind and for MP3 runtime
objects. Give matching components the same names on every peer. Use
`CogitoProperties.replica_updated` for custom visual readouts. Use presentation-only packed scenes for status VFX. Keep gameplay on the existing
authority signals. Custom property fields or novel area reactions need corresponding
capture and silent apply support in `net_element_state.gd`.

## Quests and world flags

A listen host and a dedicated server run the same quest logic. Server physics, validated
MP2 actions, successful MP3 pickups and authoritative destruction can advance a quest.
Each `CogitoQuestUpdater` in Update mode commits once per scope and level-relative trigger
identity. Two players can enter the same area in one tick. Other targets with the same
quest still increment its numeric counter independently. In the Laboratory, destroy five
targets with either player's weapon and check both journals. In the Lobby, either player
can steal and deliver the laptop. The fridge checks its server contents on close. The real
laptop completes delivery and the fake fails it.

### Scope and storage

Save the quest as a standalone `CogitoQuest` resource shipped to every peer. Set its
**Scope** in the inspector. `SHARED` (default) puts it in the world ledger. `PERSONAL` puts
it in the instigator's ledger, keyed by durable `player_id`. The Lobby archive uses
`PERSONAL`. Each player can enter the archive independently. A personal trigger needs an
admitted subject. An actorless environmental signal can progress a shared quest.

`CogitoNet.player_world.quests` owns the ledgers for the lifetime of the session. Use
`world.capture()` and `personal[player_id].capture()` on that endpoint for a detached
dictionary containing revision, quest rows, flag values and one-shot trigger receipts.
Quest keys are resource paths. Objective keys are standalone resource paths or the authored
integer objective ID and its occurrence within the quest for built-ins. Each row holds
quest and objective states. Evaluation copies the quest and each objective and shares
read-only conditions. Descriptions, localization and audio come from the authored asset.
A respawn or connection takeover keeps the same ledgers. A world save publishes the shared ledger in the manifest and each personal ledger in its owner's profile.

Shared flags start with the game's new-world settings. `CogitoWorldPropertySetter` writes
absolute values to the world ledger. An updater applies its authored world flags in the
quest's scope. Boolean values replace and numeric values accumulate. A personal quest
reads world flags overlaid with its own values. Evaluation happens at the authored update
or completion trigger, as in single-player. Completed objectives retain their state after
a drop or departure. A terminal quest ignores subsequent triggers.

### Writing triggers and conditions

Use `CogitoQuestUpdater.update_quest(actor)` from a server gameplay signal. Body entry
passes the entering actor. Synchronous MP2 interactions, MP3 pickups and weapon damage
also supply their server instigator to existing void signals. Capture the actor's identity
before scheduling a delayed personal trigger. For a scripted trigger, use the session
endpoint on authority, pass the stable receipt when an update should be one-shot, and use
`state_of(definition, player_id)` to query gameplay progress.

```gdscript
# actor is the server-resolved CogitoPlayer. This also works in separate level hosts.
var quests := preload("res://addons/cogito/Networking/net_quests.gd").endpoint(self)
var player_id: String = actor.get_meta(&"net_player_id")
quests.advance(definition, CogitoQuestUpdater.UpdateType.START, [], player_id)
quests.advance(definition, CogitoQuestUpdater.UpdateType.UPDATE, flags, player_id, "clinic/fuse")
```

A custom predicate based only on the flag dictionary can keep implementing
`CogitoFlag.check(flags)`. For subject-dependent conditions override
`check_in_context(flags, context)`. A custom group forwards that context from
`meets_in_context(flags, context)` to its children. `CogitoQuestContext` carries scope,
subject ID and the connected party's authoritative actor bindings across levels.
`context.holds(item)` and `holds_all(items)` compare inventory item names as offline.
By default one connected member must hold all items in an AND group. In personal scope
only the subject can satisfy the condition. Set `quests.party_inventory_policy` to a
callable taking `(items, context)` to change shared eligibility or aggregation.

World-unique loot checks retained server inventories, including disconnected holders.
For public quest drops, select the active shared quest in `LootDropEntry.quest_definition`,
or use the existing numeric `quest_id` with a game quest exposing a matching `id`.
`quests.world_drop_policy(entry, quests)` can select another public-drop eligibility rule.

### Delivery and presentation

Reliable channel 0 orders quest data with session admission. Each shared revision goes
to every admitted player regardless of level or spatial interest. Personal revisions go
only to the current owner connection. A live delta contains changed flags, the affected
quest row and its event. Duplicate revisions are ignored. Admission, reconnect and level
binding send full world and owner baselines. Applying a baseline refreshes the open journal
silently. The dedicated server has no recipient journal. The listen player gets the same
local presentation path as a client.

Use `journal()` and `journal(true)` for detached shared and owner views. Subscribe to
`journal_changed` to refresh a custom HUD and `notified(event, definition)` for live hints.
Start, update, completion and failure use the quest's authored audio and the existing
configured transition cues. The optional `audio_on_update` supplies a cue for updates.
Baselines only install state. Award gameplay rewards from the server-only
`committed(event, definition, owner_id)` signal. Shared events have an empty owner ID.

## Current limitations

- Direct address and port entry are required. LAN discovery, relay and NAT traversal are outside the 1.4 feature set.

- Resident levels consume memory until shutdown. Auto-discovery sees targets present on mounted zones at startup. List procedural or script-only routes explicitly. Game code using an autoload, a raw SceneTreeTimer or a wall-clock deadline must bind that work to room time.
- Scenes and controllers attach on the Godot main thread. Cold room activation and synchronous capture can exceed a 60 Hz frame budget. Room activation costs are part of release qualification.
- Historical player attacks have a 200 ms cap. Ballistic replicas can briefly overshoot until the authoritative impact arrives.
- Recovered projectiles become independent rigid pickups. Attachment to moving hit targets and procedural debris need their own lifecycle.
- Living NPCs are bound from each level scene. A game that creates new living NPCs at runtime needs an archetype and spawn adapter. Authored mannequin corpses and loot already have runtime records.
- Custom debris and fragment spawns still need a network archetype. Authored elemental burnout has a level-scoped removal record.
- The synchronous save API can block for a full generation. Normal autosave, leave checkpoints, operator requests and pause-menu saves stage and verify on a worker. A running rebind checks both identities again before the main thread seals the move.
- A linked custom object needs its own state adapter to appear on observers. Use level-authored motion/visual tracks for replica animations. Method, nested-animation and audio tracks on door/switch replica players are removed at bind.
- The sender repeats four frames. A burst that loses every copy of an edge can still lose the action. Artificial loss in the process test covers individual packet loss. LAN feel under jitter and mannequin animation need a visual playtest.

## Verification

The `travel_dedicated` and `travel_listen` process scenarios use the real Lobby and Laboratory. A player stays behind operating the Lobby switch, and the travelling player returns after the rooms diverge. The dedicated scenario also sends both players to the Lab and restarts the world with one saved identity in each room. The authority is pinned to one available CPU on Linux. The harness prints five Godot physics-process monitor samples in milliseconds with both rooms occupied.

Measured on the headless Godot 4.7.2 authority pinned to one logical CPU, with file transport, one player in each demo level and a 60 Hz target. Five samples at 1.05-second intervals followed a 3.1-second warm-up. The gap column measures the longest wall-clock interval between authority physics callbacks while the first player travelled.

| Authority | Occupied-room physics, median (range) | Longest callback gap during the first crossing |
| --- | --- | --- |
| Dedicated | 4.73 ms (4.42–5.56 ms) | 69.19 ms |
| Listen | 4.52 ms (4.19–4.71 ms) | 69.88 ms |

The two live rooms fit the 16.7 ms physics budget in these steady samples. The cold crossing exceeded it. Resource reads and disk publication run in the background. Constructing and attaching the PackedScene, binding its gameplay nodes and capturing a consistent tick still use the main thread. The headless run measures simulation and callback latency; it does not measure GPU frame time.

### Release measurements

Run `python3 tools/check_multiplayer.py --scenario measure --players 4 --rtt 150 --seconds 60`
after import. Each run starts a dedicated authority and fresh clients in Laboratory, then
Lobby. The scripted route turns, walks, sprints, jumps and crouches. The first Lobby owner
operates and rides the lift before joining the route. The tool writes a Markdown table and
a matching JSON file under `reports/`. Use ENet on the release hardware. Add
`--file-transport` for a socket-free smoke run. See the [full matrix and metric definitions](testing.md#release-measurement).

### Resident rooms on one CPU

Headless Godot 4.7.2 with Jolt on one logical CPU (AMD Ryzen 7 5800X3D, `nice -n 19`, 60 Hz). The dedicated memory-transport benchmark added Lobby, Laboratory and the small MP10 West fixture in that order to one empty authority. Each row uses five `Performance.TIME_PHYSICS_PROCESS` readings spaced 1.05 s apart after 3.1 s of warm-up. The two timing columns show median / maximum of these samples in ms. Memory deltas compare consecutive **live** configurations using `OS.get_static_memory_usage()` and Linux `VmRSS` from `/proc/self/status`. The empty authority used 172.05 MiB static and 275.64 MiB RSS. Subsequent rooms can share resources already loaded by earlier rooms.

| Resident rooms | Added room | Δ static MiB | Δ RSS MiB | Empty, during grace (ms) | All frozen (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| 1 | Lobby | 35.42 | 33.83 | 1.128 / 1.531 | 0.023 / 0.059 |
| 2 | Laboratory | 48.43 | 59.57 | 3.914 / 4.339 | 0.030 / 0.037 |
| 3 | West (`travel_a`) | 1.22 | 3.11 | 3.881 / 4.511 | 0.032 / 0.080 |

With both demo rooms live, process RSS was 369.05 MiB. After both froze it was 369.26 MiB.

In separate file-transport runs, client 1 stayed in the Lobby and operated the switch while client 2 crossed to the Laboratory. The fixture sampled the staying avatar's most recent received snapshot timestamp across the crossing. The original MP10 table recorded authority callback intervals only.

| Dedicated Lobby → Laboratory | Longest authority physics callback interval | Longest observed snapshot interval on client 1 |
| --- | ---: | ---: |
| MP10 cold, historical | 69.19 ms | — |
| `stream`, cold, same harness | 65.043 ms | 150.300 ms |
| `preload_all`, frozen destination | 17.868 ms | 50.283 ms |

Preloading removed the cold main-thread scene construction from this crossing. Avatar creation, checkpoint capture and scheduling still cost time. The measurements cover headless simulation and local file transport. GPU frames and LAN latency need separate measurements.

For the empty-room benchmark, supply a fresh data directory and replace CPU 0 with an available CPU on the test machine.

```sh
XDG_DATA_HOME="$(mktemp -d)" taskset -c 0 nice -n 19 godot --headless --path . --max-fps 60 -s res://tests/net/residency_benchmark.gd
python tools/check_multiplayer.py --scenario travel_dedicated --file-transport
python tools/check_multiplayer.py --scenario residency_dedicated --file-transport
```

The persistence process scenarios check manual saves, dirty autosave and restoration of both owners' inventories and poses. Dedicated receives SIGKILL during the next staged generation, then tests a departing client, orderly stop and live rebind. Listen closes through the pause-menu Quit action with a final wallet change. Each remote connection gets a new peer ID.
Use `python tools/check_multiplayer.py --scenario persistent_dedicated` or
`--scenario persistent_listen` for ENet. Add `--file-transport` in a socket-free environment.

```sh
GODOT_BIN=/usr/bin/godot NICE='nice -n 19' bash tools/check.sh multiplayer
```

The loopback ENet harness runs a dedicated server with two clients, then a listen host with one client. Separate temporary user directories preserve the MP0 identity, rejection, disconnect and restart checks. In a small arena it also checks stationary avatars, forward and turning distances, observation by the opposite peer, the late-join pose and removal. Clients drop every tenth command datagram after encoding its redundant history. A jump tap lands on a dropped datagram and the server and observer must see the jump height. The interaction checks also exercise a closed and open collision doorway, duplicate requests, rejection at distance, a button-linked door, wrong/right keypad codes a turnwheel-linked door, a lockpick-locked door and movement by another player during an owner-only cutscene. A third client verifies a silent baseline. In the listen topology the host opens the first door and the client opens the linked door. The same scenarios race an authored pickup, move a runtime drop between players, trade through a shared container and purchase from a vendor. The dedicated scenario also reopens the container on a late joiner and checks inventory after reconnect. The combat fixture checks bounded automatic shots against hitboxes, owner-private magazines, observed fire, projectile impact and recovery, light state and a silent late join. In the listen topology both players shoot the opposite player’s target. The MP4 scenario races the same box, carries it through the open doorway, throws it and checks the final position within 3.5 cm on both peers. It contests and releases a seat, drives a chair and snaps the box for a late joiner. Listen mode repeats the carry in both directions. MP5 adds overlapping hazards, rifle kills, owner-only countdown and Esc, early request rejection, retained inventory and snap-to-marker respawn. A late client checks the surviving player’s public health and the respawned player’s pose. Listen players also kill and respawn each other. A separate friendly-fire-off run fires the rifle at another player and checks health. Each scenario has a 103 s deadline. Select `--scenario dedicated`, `--scenario listen` or `--scenario friendly_fire_off` with `python tools/check_multiplayer.py`. Use `--survival-only` to run the MP5 stages independently. Add `--file-transport` to exercise the same RPCs in separate processes with a local file queue.

The additional `npc_dedicated` and `npc_listen` scenarios stage the arena guard, patrol and occluder. They check listener-specific detection, target loss and reacquisition, fire count against MP5 health, a single death and loot drop, all 40 corpse poses within 2 cm and 3 degrees, zero corpse rows over a second at rest, and a server-authorized drag by the hips (dedicated) or neck (listen). Dedicated also checks a silent late join. The harness prints received file-transport payload bytes per second, including other game traffic. The playing clients measure from the split through corpse settlement. The late client measures from its restored baseline through the first observed drag. For a visual Laboratory check, split up near its two authored NPCs, break sight, compare indicators and music, then kill the armed guard and drag the corpse from each peer.

The regular gdUnit run includes the socket-free codec, jitter, wrap, interpolation, level interest, role, actor-lifecycle, entity identity, validation, concurrent commits, private interfaces, plate and baseline tests in `tests/net/`.

The friendly-fire-off process scenario also operates the Laboratory fire stand, measures
received game payload per client, burns grass away, damages a player and checks a late join.
The listen scenario operates the freezer, holds movement through the lock, then walks after
thaw. The arena instances the same stand scenes as the Laboratory. For the manual check,
toggle each stand from the other window, leave a burning stand beyond 96 m, return after
burnout and press RESET. On the cold stand, drop the ball before resetting it.


The real Laboratory gdUnit fixture collects and equips the authored laser rifle over the
client protocols and fires it at all five targets. The second client loads a different level
and still receives the journal. The process harness also checks a shared door quest, an
owner-only button quest on listen, and a silent late join.
