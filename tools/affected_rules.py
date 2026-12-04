"""Stage checkpoints: exact runnable targets and the production invariant that selects them."""

LAB = "behavior/flick/COGITO_4_Laboratory/1/150/listen-client/False"
CONTROL = "prediction.dedicated_plate_walk"
CORE = (
    "tests/world/game_boot_test.gd", "tests/net/profile_admission_test.gd",
    "tests/player/actor_command_schema_test.gd", "tests/net/net_owner_codec_test.gd",
    "tests/net/net_prediction_test.gd", "goldens", CONTROL,
)
# Each row adds edges; matching a second row never removes a target.
RULES = (
    (("addons/daedalion/modules/movement/motor/*", "*/cogito_movement*.gd", "*/cogito_player*.gd",
      "*/cogito_player_advanced.tscn", "*/motor_*.gd", "*/legacy_locomotion*.gd", "addons/cogito/CogitoObjects/*_rule.gd",
      "addons/daedalion/modules/input/actor/*", "*/demo_actor_*", "*/net_input_source.gd",
      "addons/cogito/CogitoObjects/*eye*.gd", "addons/cogito/Networking/*checkpoint*.gd",
      "addons/cogito/Networking/*replay*.gd", "*/net_prediction*.gd", "*/net_owner_state.gd"),
     "motor/input/replay: command order, movement and solo carry ray",
     ("tests/world/character_motor_test.gd", "tests/player/prop_contact_test.gd",
      "tests/net/net_prediction_test.gd", "flick_lab", LAB)),
    (("*/net_carry.gd", "*/net_grip*.gd", "*/net_contact*.gd", "*/grip_route.gd",
      "*/COGITO_4_Laboratory.tscn", "*/prop_contact_test.gd"),
     "grip and Laboratory placement: attachment against independent solo",
     ("tests/player/prop_contact_test.gd", "tests/net/net_barrel_flick_test.gd", "flick_lab", LAB)),
    (("*/gui_flick_look.json", "*/grip_route.gd", "*/COGITO_4_Laboratory.tscn"),
     "recorded 180 Hz Laboratory presentation", ("flick_gui",)),
    (("*/net_authority_movement.gd", "*/net_owner_codec.gd", "*/net_command_channel.gd"),
     "authority and owner checkpoints", ("tests/net/net_authority_movement_test.gd",
                                         "tests/net/net_owner_codec_test.gd", "flick_lab", LAB)),
)
# Unmatched paths also widen. Include autoloads explicitly when a narrow glob might match.
BROAD = ("project.godot", "*.import", "*/autoload/*", "*/framework.gd", "*/input_router.gd",
         "*protocol*", "*/net_command_channel.gd", "*/net_snapshot.gd", "tools/*",
         ".github/workflows/*", "tests/net/process_*", "tests/net/*_suite.gd")
