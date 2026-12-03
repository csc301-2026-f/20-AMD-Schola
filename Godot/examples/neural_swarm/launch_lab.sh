#!/usr/bin/env bash
# Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
set -euo pipefail

if [[ $# -lt 2 || ( "$1" != start && "$1" != resume ) ]]; then
    echo "Usage: $0 start HOURS [--warm-start CHECKPOINT]"
    echo "       $0 resume HOURS RUN_DIRECTORY"
    exit 2
fi

action="$1"
hours="$2"
shift 2
source "/virtual/$USER/neural-swarm/env.sh"

"$ARENA_ROOT/venv/bin/python" -c \
    'import math,sys; value=float(sys.argv[1]); assert math.isfinite(value) and value > 0, "Hours must be positive"' "$hours"

case "$(hostname)" in
    dh2010pc12) seed=1 ;;
    dh2010pc17) seed=2 ;;
    dh2010pc18) seed=3 ;;
    *) echo "Unknown lab machine; run train.py directly with an explicit seed"; exit 2 ;;
esac

cd "$ARENA_ROOT/repo"
mkdir -p "$ARENA_ROOT/runs"
stamp="$(date +%Y%m%d-%H%M%S)-$$"
if [[ "$action" == start ]]; then
    run_dir="$ARENA_ROOT/runs/selfplay-seed${seed}-${stamp}"
    arguments=(--output "$run_dir" --mode selfplay --seed "$seed")
    explicit_warm_start=false
    for argument in "$@"; do
        if [[ "$argument" == --warm-start || "$argument" == --warm-start=* ]]; then
            explicit_warm_start=true
        fi
    done
    if [[ "$explicit_warm_start" == false ]]; then
        pilot_checkpoint=$("$ARENA_ROOT/venv/bin/python" - "$ARENA_ROOT/runs" "$seed" <<'PY'
from pathlib import Path
import sys
checkpoints = list(Path(sys.argv[1]).glob(f"pilot-seed{sys.argv[2]}-*/checkpoint_final"))
print(max(checkpoints, key=lambda path: path.stat().st_mtime) if checkpoints else "")
PY
)
        if [[ -n "$pilot_checkpoint" ]]; then
            arguments+=(--warm-start "$pilot_checkpoint")
            echo "Warm start: $pilot_checkpoint"
        else
            echo "No matching pilot checkpoint found; starting a new policy."
        fi
    fi
else
    if [[ $# -ne 1 ]]; then
        echo "Resume requires exactly one run directory"
        exit 2
    fi
    run_dir="$1"
    shift
    if [[ ! -f "$run_dir/latest.json" ]]; then
        echo "No latest.json found in $run_dir"
        exit 2
    fi
    arguments=(--resume "$run_dir")
fi

if [[ -e "$run_dir/run.lock" ]]; then
    echo "Run is locked. Check its PID before resuming; see README recovery instructions."
    exit 1
fi
console_log="$run_dir.console-${stamp}.log"
nohup "$ARENA_ROOT/venv/bin/python" -u Godot/examples/neural_swarm/train.py \
    --godot "$ARENA_ROOT/bin/godot" --gpu --hours "$hours" \
    "${arguments[@]}" "$@" > "$console_log" 2>&1 < /dev/null &
training_pid=$!
printf '%s\n' "$training_pid" > "$run_dir.pid"
echo "PID: $training_pid"
echo "Run: $run_dir"
echo "Console: $console_log"
echo "Stop gracefully: kill -TERM $training_pid"
