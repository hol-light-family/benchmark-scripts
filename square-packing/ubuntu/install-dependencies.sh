#!/bin/bash
# install-dependencies.sh <SquarePacking dir>
#
# The n10 and n12 proofs call untrusted Python oracles that need NumPy and
# SciPy. Creates <SquarePacking dir>/.venv (the interpreter the builds use by
# default) and installs them there, unless .venv/bin/python can already import
# both. Needs python3 with the venv module (Ubuntu: python3-venv).
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "install-dependencies.sh <SquarePacking dir>" >&2
  exit 1
fi
root=$(cd "$1" && pwd)
venv="$root/.venv"

if [ -x "$venv/bin/python" ] && "$venv/bin/python" -c 'import numpy, scipy' 2>/dev/null; then
  echo "NumPy and SciPy already available in $venv"
  exit 0
fi
python3 -m venv "$venv"
"$venv/bin/pip" install --quiet --upgrade pip
"$venv/bin/pip" install --quiet numpy scipy
"$venv/bin/python" -c 'import numpy, scipy; print("numpy", numpy.__version__, "scipy", scipy.__version__)'
