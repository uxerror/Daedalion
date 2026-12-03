# Daedalion

Daedalion is a first person immersive sim framework for Godot 4. It started as a fork of
**COGITO** by [Philip Drobar](https://www.philipdrobar.com) and contributors and is developed as
its own project: since 2.0 it makes no attempt to stay compatible or mergeable with Cogito
(scenes, scripts and saves differ). Credits and licenses of the original work are kept in
[docs/credits.md](docs/credits.md) and `addons/cogito/cogito_credit_list.txt`.

[![Daedalion 1.4.0](https://img.shields.io/badge/Daedalion-1.4.0-0E887A)](docs/changelog.md) [![Based on COGITO](https://img.shields.io/badge/based_on-COGITO_1.2-35A1D7?labelColor=0E887A)](https://codeberg.org/Phazorknight/Cogito) [![GodotEngine](https://img.shields.io/badge/Godot_4.7.2_stable-blue?logo=godotengine&logoColor=white)](https://godotengine.org/)

`main` targets **Godot 4.7.2** and is where 2.0 is developed (plan:
[docs/dev/modularity-plan.md](docs/dev/modularity-plan.md)). The 1.4 release is tagged `v1.4.0`.

> [!NOTE]
> The git history was rewritten when the fork was created
> (`git filter-repo --invert-paths --path .tmp.driveupload --path .godot` removed ~1.5 GiB of
> accidentally committed files), so commit hashes differ from Cogito's from the first commit on.

## Multiplayer

1. Open **Multiplayer → Host** on the machine that will run the world.
2. Name a new world or select an existing one, then choose the port and player limit.
3. On a second machine, open **Multiplayer → Join**, enter a name and the host’s address and port.
4. Open the pause menu for the roster. The listen host can save or kick a player.
5. To run an unattended world, follow the [dedicated server guide](docs/dedicated-server.md).

## Checks

Every push runs [`.github/workflows/checks.yml`](.github/workflows/checks.yml); locally the same
checks run with:

```sh
tools/check.sh                 # all: lint, warnings, tests, smoke
tools/check.sh tests           # only some steps: lint | warnings | tests | smoke
```

- **lint**: `gdlint` + `gdformat` (gdtoolkit 4.5.0, config in `gdlintrc`) via `tools/lint.py`.
  Any finding or unformatted script fails the check; format a script with
  `tools/lint.py --format <file>`.
- **warnings**: Godot's own static warnings (unused variables, shadowing, unsafe calls...),
  collected from the editor's language server by `tools/gd_warnings.py`. Any warning fails the
  check. `addons/cogito` is included in the warning checks
  (`debug/gdscript/warnings/directory_rules`), so the editor shows them too.
- **tests**: [gdUnit4](https://github.com/godot-gdunit-labs/gdUnit4) suites in `tests/`
  (also runnable from the editor's gdUnit panel).
- **smoke**: the demo scenes run for 400 frames headless without script errors.

## License and credits

MIT, same as Cogito; see [LICENSE](LICENSE). Cogito is © 2023 Phazorknight; see the
[Cogito credits, contributors and license](https://codeberg.org/Phazorknight/Cogito/wiki/Credits%2C-Contributors%2C-License).
Please report problems with changes that exist only in Daedalion here, not on the Cogito tracker.

---

## Original Cogito README

![COGITO_banner](addons/cogito/COGITO_banner.jpg)
### COGITO
[![GodotEngine](https://img.shields.io/badge/Godot_4.7.2_stable-blue?logo=godotengine&logoColor=white)](https://godotengine.org/) [![Daedalion 1.4.0](https://img.shields.io/badge/Daedalion-1.4.0-0E887A)](docs/changelog.md)

## What is it?
Cogito is a First Person Immersive Sim Template Project for Godot 4, providing a framework for creating interactable objects, various items to use and mechanics to influence the player and game environment.
In short, with COGITO you get a quick start for a fully-featured first person game with a great variety of mechanics and a solid base to create your own.

### [Daedalion documentation and tutorials](docs/README.md)
### [Cogito Community Space](https://community.thresholdanomaly.com/index.php?r=space%2Fspace&cguid=f29b9340-dc21-4a3c-8883-7e33bb804c27)
### [Cogito in the Godot Asset Store](https://store.godotengine.org/asset/philip-drobar/cogito/)

### Current Features
- State-based first person player controller:
  - Sprinting, jumping, crouching, sliding, stairs handling, ladder handling, sitting, swimming
  - Lots of exposed properties to tweak to your liking (speeds, headbob, fall damage, bunnyhop, etc.)
  - Easy-to-use dynamic footstep sound system
- Player Attribute System
  - Health, Stamina, Visibility for stealth, etc
  - Customize how attributes get displayed in the HUD (or stay hidden)
  - Also useable for RPG-like attributes (Strength, Wisdom, etc)
  - Interactions can check attributes (eg. you can only lift a box if you're strong enough)
- Interaction System
  - Component-based interactions makes it easy to turn your own objects interactive quickly and customize existing ones
  - Examples for interactive objects like doors, drawers, boxes to carry, turn-wheels, elevators, notes, keypads
- Inventory System
  - Flexible resource-based inventories
  - Grid-based (think Resident Evil 4)
  - Inventory UI separate from inventory logic
  - Examples for multiple item types (consumables, keys, ammo, weapons, combinable Items)
  - Base class to easily add your custom item types
  - Containers with their own inventories
- Cogito NPC
  - NavigationAgent based general purpose NPC with state machine + animation states
  - Player detection system based on line-of-sight + simulated hearing.
- Main menu, pause menu and Options menu
- Rebindable controls
- Basic Quest System
- Save and Load System as well as scene persistency
- Gamepad bindings for movement, interaction and inventory. See the [Daedalion roadmap](docs/roadmap.md) for planned coverage.
- Localization!
- Support for other plugins:
  - Works with Dialogic
  - Works with Dialgue Manager
- Work in progress:
  - Systemic Properties (wet/dry, flammable/on fire, soft, etc) (very WIP)

### Comes with fully featured Demo Scenes
- Set up like a game level including a variety of objects, weapons and quests
- Demo scenes contains hints that explain how objects in the scene were set up

COGITO is made by [Philip Drobar](https://www.philipdrobar.com) with help from [these contributors](https://codeberg.org/Phazorknight/Cogito/wiki/Credits%2C-Contributors%2C-License).

## Principles of this template
The structure of this template always tries to adhere to the following principles:
- **Complete**: When you download COGITO and press play, you get a functioning project out of the box. Game menu, save slot select, options and a playable level are all included.
- **Versatile**: Whether your game is set in the future, the past or the present, use melee, projectile or no weapons at all, have low poly, stylized or realistic graphics, the template will have features for you.
- **Modular**: Do not want to use a feature? You will be able to hide it, ignore it or strip it out without breaking COGITO. At the same time, COGITO is designed to be extendable with your own custom features or other add-ons.
- **Approachable**: While there will always be a learning curve, we strive to make COGTIO approachable and intuitive to use, so it doesn't get in your way of making your game.
- **No Generative AI**: All included code and assets are made by humans and listed in our credits and cotnributors page.

> [!IMPORTANT]  
> COGITO v1.2 is not 100% bug-free. While most features are set, be aware that this open source software is offered "as is". Use at your own risk and check Issues and Discussion pages for more information.

[Original Cogito credits, contributors and license](https://codeberg.org/Phazorknight/Cogito/wiki/Credits%2C-Contributors%2C-License)
