# Semi-Fragile Watermarks as Byzantine Detectors in Federated Learning

Code and experimental data accompanying the paper.

## Layout

```
pytorchexample/     Flower + PyTorch app (model, watermark, attacks, defenses, strategy)
utility scripts/    Sweep / analysis scripts
results/            Per-run CSV metrics + run_registry.jsonl
pyproject.toml      Dependencies and default run config
```

## Setup

```bash
pip install -e .
```

## Running

```bash
flower-superlink --insecure --simulation &
flwr federation simulation-config @none/default local \
    --num-supernodes 10 --client-resources-num-gpus 0.1 --init-args-num-gpus 1
flwr run . --stream --run-config \
    'defense-method="mad" mad-alpha=4.0 attacker-type="sign_flip" attacker-fraction=0.1 sign-flip-scale=2.0 seed=0'
```

Sweep scripts in `utility scripts/` wrap this loop (cleanup → superlink → configure → run):

- `run_defense_comparison.sh` — 6 defenses × {clean, sign-flip s2/s5, noise} × 3 seeds
- `run_freeze_fc_evasion.sh`, `run_layer_selection.sh`, `run_multilayer_detection.sh`, `run_escalation_full_freeze.sh`, `run_coverage_and_baselines.sh` — Kerckhoffs freeze-FC evasion, layer selection, multi-layer detection, escalation, K-scaling/SOTA
- `run_backdoor_sweep.sh`, `run_backdoor_constrain_scale.sh` — BadNets backdoor (stealthy / model-replacement / constrain-and-scale)
- `run_non_iid_and_fraction.sh` — non-IID (Dirichlet) + attacker-fraction breakdown
- `run_detector_sensitivity.sh` — magnitude sensitivity (s=1) + continuous-margin detector
- `make_figures.py` — figures; `test_defenses.py` — unit tests

Scripts resolve the repo root from their own location and write to `results/` (relative).

## Data

`results/run_<ID>_{server,train,eval,pretrain}.csv` per run (`ID` = UTC timestamp):

- `server.csv` — `round, server_acc, server_loss, server_asr`
- `train.csv` — `round, partition_id, train_loss, watermark_ber, is_attacker, excluded, ber_by_layer`
- `eval.csv` — `round, partition_id, eval_acc, eval_loss`
- `pretrain.csv` — `epoch, task_loss, watermark_loss, total_loss, watermark_ber, lr`

`results/run_registry.jsonl` maps each run ID to its full config. Detection TPR/FPR
follow from `excluded` vs `is_attacker` in `train.csv`; trigger ASR is `server_asr`.

## Notes

- Config keys are declared in `pyproject.toml`; add new ones there before use.
- Results are written to `./results` at run time.
- Provided for reproducibility of the accompanying paper.
