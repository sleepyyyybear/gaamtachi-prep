#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
conda_env="${PIPELINE_CONDA_ENV:-gamatachi-data-pipeline-intel}"

usage() {
  cat <<'USAGE'
Usage: run-in-conda.sh [--conda-env NAME] [--] [pipeline-command ...]

Runs the pipeline CLI in the local Conda environment. With no pipeline command,
runs `seed-all` against data/curated.

Options:
  --conda-env NAME  Select a Conda environment (default: gamatachi-data-pipeline-intel;
                    also configurable via PIPELINE_CONDA_ENV).
  -h, --help        Show this help.
USAGE
}

while (($#)); do
  case "$1" in
    --conda-env)
      if (($# < 2)); then
        printf 'Missing value for --conda-env\n' >&2
        exit 2
      fi
      conda_env="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    *)
      break
      ;;
  esac
done

if ! command -v conda >/dev/null 2>&1; then
  printf 'conda was not found on PATH. Create the environment with: conda env create --file "%s/environment-intel.yml"\n' "$script_dir" >&2
  exit 127
fi

if (($# == 0)); then
  set -- seed-all
fi

cd "$script_dir"
conda run --no-capture-output --name "$conda_env" gamatachi-pipeline "$@"