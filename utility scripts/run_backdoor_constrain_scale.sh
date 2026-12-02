#!/bin/bash
# Pillar C — constrain-and-scale backdoor (Bagdasaryan et al.).
#
# The attacker scales its backdoor update by badnets-scale=10 (model replacement),
# then clips the L2 norm to `badnets-constrain * ||raw_update||` so the sent update
# keeps the backdoor DIRECTION but has benign MAGNITUDE. Combined with a small
# badnets-poison-frac (subtle direction), this is the attempt to evade distance
# methods (krum/fltrust) while still perturbing the FC layer (watermark catches).
#
# Matrix: poison-frac x constrain x {none,mad,krum,fltrust} x seeds.
#   POISON_FRACS=(0.1 0.3)  CONSTRAINS=(2.0 4.0)
#   pilot = seed 0 only (16 runs); full = 3 seeds (48 runs).
#
# Usage:
#   setsid bash "utility scripts/run_backdoor_constrain_scale.sh" pilot > /tmp/backdoor_sweep_cs_master.log 2>&1 &
#   setsid bash "utility scripts/run_backdoor_constrain_scale.sh" full  > /tmp/backdoor_sweep_cs_master.log 2>&1 &

export PATH="$HOME/.local/bin:$PATH"
PROJDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOGDIR="$PROJDIR/results/logs"
mkdir -p "$LOGDIR"
SUMMARY="$LOGDIR/backdoor_constrain_scale_summary.log"
FAILED="$LOGDIR/backdoor_constrain_scale_failed.log"

MODE="${1:-pilot}"
POISON_FRACS=(0.1 0.3)
CONSTRAINS=(2.0 4.0)
DEFENSES=(none mad krum fltrust)
SCALE=10.0

cleanup() {
    kill -9 $(ps aux | grep -E "ray|flwr" | grep -v grep | awk '{print $2}') 2>/dev/null || true
    sleep 6
    for pid in $(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null); do kill -9 $pid 2>/dev/null; done
    sleep 3
}

# True if the summary already has this tag with a complete (50-round) server CSV.
completed() {
    local tag="$1"
    local rid
    rid=$(awk -F'\t' -v t="$tag" '$1==t {for(i=1;i<=NF;i++) if($i ~ /^run_id=/) print substr($i,8)}' "$SUMMARY" 2>/dev/null | tail -1)
    [ -z "$rid" ] && return 1
    local p="$PROJDIR/results/run_${rid}_server.csv"
    [ -f "$p" ] || return 1
    [ "$(($(wc -l < "$p") - 1))" -eq 50 ]
}

run_one() {
    local tag="$1" defense="$2" pfrac="$3" constrain="$4" seed="$5"
    local logfile="$LOGDIR/backdoor_sweep_${tag}.log"

    echo "=== $(date '+%F %T') START $tag (def=$defense pfrac=$pfrac constrain=$constrain seed=$seed) ==="

    cleanup

    flower-superlink --insecure --simulation > /dev/null 2>&1 &
    local SUPERLINK_PID=$!
    sleep 5

    flwr federation simulation-config @none/default local \
        --num-supernodes 10 --client-resources-num-gpus 0.1 --init-args-num-gpus 1 2>&1 || true

    local rc="seed=${seed} defense-method=\"${defense}\" mad-alpha=4.0 attacker-type=\"badnets\" attacker-fraction=0.1 badnets-scale=${SCALE} badnets-constrain=${constrain} badnets-poison-frac=${pfrac} badnets-target=0 badnets-trigger-size=4 badnets-trigger-value=1.0 badnets-trigger-pos=\"bottom-right\""

    timeout -k 60 1800 flwr run "$PROJDIR" --stream --run-config "$rc" > "$logfile" 2>&1
    local rc_code=$?

    local RUNID=""
    RUNID=$(grep -oE 'Run ID: [0-9_]+' "$logfile" | head -1 | awk '{print $3}')

    kill "$SUPERLINK_PID" 2>/dev/null || true
    wait "$SUPERLINK_PID" 2>/dev/null || true

    if [ $rc_code -ne 0 ]; then
        echo "=== $(date '+%F %T') FAIL $tag (exit=$rc_code run_id=$RUNID) ==="
        printf '%s\tdefense=%s\tpfrac=%s\tconstrain=%s\tseed=%s\texit=%s\trun_id=%s\n' \
            "$tag" "$defense" "$pfrac" "$constrain" "$seed" "$rc_code" "$RUNID" >> "$FAILED"
    else
        echo "=== $(date '+%F %T') END   $tag (run_id=$RUNID) ==="
        printf '%s\tdefense=%s\tattack=badnets\tpoison-frac=%s\tconstrain=%s\tscale=%s\tseed=%s\trun_id=%s\n' \
            "$tag" "$defense" "$pfrac" "$constrain" "$SCALE" "$seed" "$RUNID" >> "$SUMMARY"
    fi
}

SEEDS=(0)
[ "$MODE" = "full" ] && SEEDS=(0 1 2)

for pfrac in "${POISON_FRACS[@]}"; do
    for constrain in "${CONSTRAINS[@]}"; do
        for defense in "${DEFENSES[@]}"; do
            for seed in "${SEEDS[@]}"; do
                tag="cs_p${pfrac}_c${constrain}_${defense}_seed${seed}"
                if completed "$tag"; then
                    echo "=== $(date '+%F %T') SKIP $tag (already complete) ==="
                    continue
                fi
                run_one "$tag" "$defense" "$pfrac" "$constrain" "$seed"
            done
        done
    done
done

echo "$(date '+%F %T') PILLAR C CONSTRAIN-AND-SCALE COMPLETE ($MODE)" >> "$SUMMARY"
