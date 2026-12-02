#!/bin/bash
# Fix 6 — magnitude sensitivity: unscaled sign-flip (scale=1) vs {none, mad}, 3 seeds.
# Fix 7 — continuous projection-margin detector: clean + sign-flip s2/s5, mad, 3 seeds.
#
# Launch detached:
#   setsid bash "utility scripts/run_detector_sensitivity.sh" > /tmp/fixes67_master.log 2>&1 &

export PATH="$HOME/.local/bin:$PATH"
PROJDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOGDIR="$PROJDIR/results/logs"
mkdir -p "$LOGDIR"
SUMMARY="$LOGDIR/detector_sensitivity_summary.log"
FAILED="$LOGDIR/detector_sensitivity_failed.log"

cleanup() {
    kill -9 $(ps aux | grep -E "ray|flwr" | grep -v grep | awk '{print $2}') 2>/dev/null || true
    sleep 6
    for pid in $(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null); do kill -9 $pid 2>/dev/null; done
    sleep 3
}

completed() {
    local tag="$1"
    local rid
    rid=$(awk -F'\t' -v t="$tag" '$1==t {for(i=1;i<=NF;i++) if($i ~ /^run_id=/) print substr($i,8)}' "$SUMMARY" 2>/dev/null | tail -1)
    [ -z "$rid" ] && return 1
    local p="$PROJDIR/results/run_${rid}_server.csv"
    [ -f "$p" ] && [ "$(($(wc -l < "$p") - 1))" -eq 50 ]
}

run_one() {
    local tag="$1" defense="$2" metric="$3" attack="$4" frac="$5" scale="$6" seed="$7"
    local logfile="$LOGDIR/${tag}.log"

    if completed "$tag"; then echo "=== $(date '+%F %T') SKIP $tag (complete) ==="; return; fi

    echo "=== $(date '+%F %T') START $tag (def=$defense metric=$metric atk=$attack s=$scale seed=$seed) ==="

    cleanup

    flower-superlink --insecure --simulation > /dev/null 2>&1 &
    local SUPERLINK_PID=$!
    sleep 5

    flwr federation simulation-config @none/default local \
        --num-supernodes 10 --client-resources-num-gpus 0.1 --init-args-num-gpus 1 2>&1 || true

    local rc="seed=${seed} defense-method=\"${defense}\" mad-alpha=4.0 ber-metric=\"${metric}\" attacker-type=\"${attack}\" attacker-fraction=${frac} sign-flip-scale=${scale}"

    timeout -k 60 1800 flwr run "$PROJDIR" --stream --run-config "$rc" > "$logfile" 2>&1
    local rc_code=$?

    local RUNID=""
    RUNID=$(grep -oE 'Run ID: [0-9_]+' "$logfile" | head -1 | awk '{print $3}')

    kill "$SUPERLINK_PID" 2>/dev/null || true
    wait "$SUPERLINK_PID" 2>/dev/null || true

    if [ $rc_code -ne 0 ]; then
        echo "=== $(date '+%F %T') FAIL $tag (exit=$rc_code run_id=$RUNID) ==="
        printf '%s\tdefense=%s\tmetric=%s\tattack=%s\tfrac=%s\tscale=%s\tseed=%s\texit=%s\trun_id=%s\n' \
            "$tag" "$defense" "$metric" "$attack" "$frac" "$scale" "$seed" "$rc_code" "$RUNID" >> "$FAILED"
    else
        echo "=== $(date '+%F %T') END   $tag (run_id=$RUNID) ==="
        printf '%s\tdefense=%s\tmetric=%s\tattack=%s\tfrac=%s\tscale=%s\tseed=%s\trun_id=%s\n' \
            "$tag" "$defense" "$metric" "$attack" "$frac" "$scale" "$seed" "$RUNID" >> "$SUMMARY"
    fi
}

# ---- Fix 6: unscaled sign-flip (scale=1) ----
for defense in none mad; do
    for seed in 0 1 2; do
        run_one "f6_s1_${defense}_seed${seed}" "$defense" "hard" "sign_flip" "0.1" "1.0" "$seed"
    done
done

# ---- Fix 7: continuous projection-margin detector ----
for spec in "clean:none:0.0:2.0" "s2:sign_flip:0.1:2.0" "s5:sign_flip:0.1:5.0"; do
    name="${spec%%:*}"; rest="${spec#*:}"
    attack="${rest%%:*}"; rest="${rest#*:}"
    frac="${rest%%:*}"; scale="${rest#*:}"
    for seed in 0 1 2; do
        run_one "f7_continuous_${name}_seed${seed}" "mad" "continuous" "$attack" "$frac" "$scale" "$seed"
    done
done

echo "$(date '+%F %T') FIXES 6+7 COMPLETE (15 runs)" >> "$SUMMARY"
