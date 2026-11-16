#!/usr/bin/env bash
# Cria .build/instapay-faulty: worktree destacado do ../instapay (HEAD) + filtro de regressão proposital
# (25% de 500, +600 ms). Nada vai para uma branch do InstaPay: o commit fica só no worktree destacado.
# Uso: make demo-canary FAULTY_SRC=$(scripts/faulty-release.sh)
set -euo pipefail
cd "$(dirname "$0")/.."
dst=$PWD/.build/instapay-faulty
[[ -d "$dst" ]] || git -C ../instapay worktree add -q --detach "$dst" HEAD
cp loadtest/faulty-release/ReleaseRegressionFilter.java "$dst/payment-service/payment-adapters/src/main/java/com/instapay/payment/adapters/web/"
git -C "$dst" add -A
git -C "$dst" -c user.name=platformops-demo -c user.email=demo@platformops.local commit -qm "demo: regressão proposital" >/dev/null 2>&1 || true
echo "$dst"
