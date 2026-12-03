#!/usr/bin/env bash
# Run every check CI runs: gdlint/gdformat, Godot warnings, gdUnit4
# tests and a smoke run of the demo scenes.
#
# Usage: tools/check.sh [--jobs N] [lint|warnings|profiles|tests|goldens|smoke|multiplayer|multiplayer-quick|mpq|census ...]
# Env:   GODOT_BIN (default: godot), NICE (default: "nice -n 19"; set NICE= in CI),
#        JOBS (default 1). With N > 1 gdUnit suites run in N shards (each with its own
#        user data and report directory), smoke scenes run together and multiplayer
#        scenarios run N at a time. Each multiplayer scenario starts 2-4 Godot processes.
#
# Needs: godot 4.7.x, python3, and uv (uvx) or gdtoolkit==4.5.0 installed.
set -uo pipefail

cd "$(dirname "$0")/.."
GODOT_BIN="${GODOT_BIN:-$(command -v godot)}"
export GODOT_BIN
NICE="${NICE-nice -n 19}"
JOBS="${JOBS:-1}"
STEPS=()
while [ $# -gt 0 ]; do
	case "$1" in
	-j | --jobs) JOBS="$2"; shift 2 ;;
	-j* | --jobs=*) JOBS="${1#-j}"; JOBS="${JOBS#--jobs=}"; shift ;;
	mpq) STEPS+=(multiplayer-quick); shift ;;
	*) STEPS+=("$1"); shift ;;
	esac
done
if ! [[ "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
	echo "--jobs needs a positive integer, got '$JOBS'" >&2
	exit 2
fi
export JOBS
[ ${#STEPS[@]} -eq 0 ] && STEPS=(lint warnings tests goldens smoke multiplayer)
SMOKE_SCENES=(
	res://addons/cogito/DemoScenes/COGITO_0_MainMenu.tscn
	res://addons/cogito/DemoScenes/COGITO_3_Lobby.tscn
	res://addons/cogito/DemoScenes/COGITO_4_Laboratory.tscn
)

if command -v gdlint >/dev/null 2>&1; then
	PY=(python3)
else
	PY=(uvx -q --from gdtoolkit==4.5.0 python)
fi

failed=()

step_import() {
	# The first import of a fresh checkout prints font/theme errors; they are harmless.
	if [ ! -d .godot/imported ]; then
		echo "== import"
		$NICE "$GODOT_BIN" --headless --path . --import >/dev/null 2>&1
	fi
}

step_lint() {
	echo "== lint (gdlint + gdformat + test map)"
	"${PY[@]}" tools/lint.py
}

step_warnings() {
	echo "== Godot warnings (LSP)"
	$NICE python3 tools/gd_warnings.py
}

step_profiles() {
	python3 tools/profile_check.py
}

step_tests() {
	step_profiles || return $?
	echo "== gdUnit4 tests"
	if [ "$JOBS" -gt 1 ]; then
		step_tests_sharded
		return
	fi
	# user:// (app_userdata/Daedalion) holds the real playtest saves:
	# run the tests against a throwaway user data dir.
	local data_home
	data_home=$(mktemp -d)
	XDG_DATA_HOME="$data_home" $NICE timeout 1200 bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode -a res://tests 2>&1 \
		| grep -vE '^\s*$' | grep -E 'FAILED|ERROR|Overall Summary|Exit code|Run tests ends|SCRIPT ERROR|Parse Error'
	local rc=${PIPESTATUS[0]}
	rm -rf "$data_home"
	return "$rc"
}

step_tests_sharded() {
	# Balance suites by test count (largest first) over $JOBS shards. Every shard gets
	# its own throwaway user data and report directory so saves and reports never collide.
	local work rc=0 i pids=()
	work=$(mktemp -d)
	python3 - "$JOBS" "$work" <<'EOF'
import pathlib, re, sys
jobs, work = int(sys.argv[1]), pathlib.Path(sys.argv[2])
suites = []
for path in pathlib.Path("tests").rglob("*.gd"):
	count = len(re.findall(r"^func test_", path.read_text(errors="replace"), re.M))
	if count:
		suites.append((count, f"res://{path.as_posix()}"))
bins = [[0, []] for _ in range(min(jobs, len(suites)))]
for count, suite in sorted(suites, reverse=True):
	target = min(bins, key=lambda b: b[0])
	target[0] += count
	target[1].append(suite)
for index, (count, members) in enumerate(bins):
	(work / f"shard{index}.args").write_text("".join(f"-a\n{m}\n" for m in members))
	print(f"shard {index}: {len(members)} suites, {count} cases")
EOF
	for args in "$work"/shard*.args; do
		i=$(basename "$args" .args)
		mkdir -p "$work/$i.data"
		(
			mapfile -t suite_args <"$args"
			XDG_DATA_HOME="$work/$i.data" $NICE timeout 1200 bash addons/gdUnit4/runtest.sh --headless --ignoreHeadlessMode \
				-rd "$work/$i.reports" "${suite_args[@]}" >"$work/$i.log" 2>&1
		) &
		pids+=($!)
	done
	for i in "${!pids[@]}"; do
		wait "${pids[$i]}" || rc=1
	done
	for log in "$work"/shard*.log; do
		echo "-- $(basename "$log" .log)"
		grep -vE '^\s*$' "$log" | grep -E 'FAILED|ERROR|Overall Summary|Exit code|Run tests ends|SCRIPT ERROR|Parse Error'
	done
	python3 tools/verify_gdunit.py "$work"/shard*.reports/report_*/results.xml || rc=1
	if [ -n "${GDUNIT_ARTIFACTS:-}" ]; then
		mkdir -p "$GDUNIT_ARTIFACTS"
		cp -r "$work"/shard*.reports "$work"/shard*.log "$GDUNIT_ARTIFACTS/" || rc=1
	fi
	rm -rf "$work"
	return "$rc"
}

step_goldens() {
	local scene out rc=0 data_home
	data_home=$(mktemp -d)
	for scene in golden_runner volume_golden_runner; do
		out=$(XDG_DATA_HOME="$data_home" $NICE timeout 180 "$GODOT_BIN" --headless --path . \
			--fixed-fps 60 "res://tests/player/$scene.tscn" 2>&1) || rc=1
		if grep -E 'SCRIPT ERROR|Parse Error' <<<"$out"; then rc=1; fi
		if [ "$scene" = golden_runner ]; then
			grep -Fx 'GOLDEN PASS a0f2bf7a14e28601964cf21e41c199ec2345268b6cb399920cb4a7f0f0e9dc86' <<<"$out" || rc=1
		else
			grep '^VOLUME GOLDEN ladder ' <<<"$out" && grep '^VOLUME GOLDEN swim ' <<<"$out" || rc=1
		fi
	done
	rm -rf "$data_home"
	return "$rc"
}

smoke_scene() {
	local out
	out=$($NICE timeout 300 "$GODOT_BIN" --headless --path . "$1" --quit-after 400 2>&1) || { echo "$out"; return 1; }
	# Leaks reported at exit are known and harmless; anything else fails.
	if grep -E 'SCRIPT ERROR|Parse Error|^ERROR' <<<"$out" \
		| grep -vE 'leaked at exit|still in use at exit|Pages in use exist at exit'; then
		echo "FAIL $1"
		return 1
	fi
	echo "ok   $1"
}

step_smoke() {
	echo "== smoke: demo scenes"
	local rc=0 scene pid pids=()
	for scene in "${SMOKE_SCENES[@]}"; do
		if [ "$JOBS" -gt 1 ]; then
			smoke_scene "$scene" &
			pids+=($!)
		else
			smoke_scene "$scene" || rc=1
		fi
	done
	for pid in "${pids[@]}"; do
		wait "$pid" || rc=1
	done
	return $rc
}

step_census() {
	NICE="$NICE" python3 tools/census.py
}

step_multiplayer_quick() {
	echo "== multiplayer quick: headless ENet processes"
	NICE="$NICE" python3 tools/check_multiplayer.py --quick --jobs "$JOBS"
}

step_multiplayer() {
	echo "== multiplayer: headless ENet processes"
	NICE="$NICE" python3 tools/check_multiplayer.py --jobs "$JOBS" || return $?
	local extra=(
		"env COGITO_AUTHORITY_MOVEMENT=0 COGITO_OWNER_PREDICTION=0 python3 tools/check_multiplayer.py --file-transport --scenario prediction --jobs 1"
		"env COGITO_AUTHORITY_MOVEMENT=0 COGITO_OWNER_PREDICTION=1 python3 tools/check_multiplayer.py --file-transport --scenario prediction --jobs 1"
		"python3 tools/check_multiplayer.py --file-transport --scenario latency"
		"python3 tools/check_multiplayer.py --file-transport --scenario measure --seconds 4"
	)
	local cmd rc=0 i pids=() work
	if [ "$JOBS" -le 1 ]; then
		for cmd in "${extra[@]}"; do
			NICE="$NICE" $cmd || return $?
		done
		return 0
	fi
	# File-transport passes use per-scenario bus directories, so they can share the machine.
	work=$(mktemp -d)
	for i in "${!extra[@]}"; do
		NICE="$NICE" ${extra[$i]} >"$work/$i.log" 2>&1 &
		pids+=($!)
	done
	for i in "${!pids[@]}"; do
		if wait "${pids[$i]}"; then
			echo "-- PASS ${extra[$i]}"
		else
			rc=1
			echo "-- FAIL ${extra[$i]}"
		fi
		cat "$work/$i.log"
	done
	rm -rf "$work"
	return $rc
}

step_import
for s in "${STEPS[@]}"; do
	if ! "step_${s//-/_}"; then
		failed+=("$s")
	fi
done

if [ ${#failed[@]} -gt 0 ]; then
	echo "FAILED: ${failed[*]}"
	exit 1
fi
echo "ALL CHECKS PASSED"
