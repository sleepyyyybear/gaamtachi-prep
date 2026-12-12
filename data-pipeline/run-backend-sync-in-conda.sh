#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
corpus_dir="${BACKEND_SYNC_CORPUS_DIR:-${script_dir}/data/curated}"
env_file="${BACKEND_SYNC_ENV_FILE:-}"
conda_env="${PIPELINE_CONDA_ENV:-gamatachi-data-pipeline-intel}"

usage() {
  cat <<'USAGE'
Usage: run-backend-sync-in-conda.sh [--corpus-dir DIR] [--env-file FILE] [--conda-env NAME] [--] [backend-sync-options ...]

Runs the backend-sync Python CLI in the local Conda environment. Set
DATABASE_URL and DATABASE_ADMIN_URL, and the embedding/Qdrant variables when
seeding is enabled, or provide --env-file.

Options:
  --corpus-dir DIR       Curated corpus directory (default: data/curated).
  --env-file FILE        Environment file containing database and backend settings.
  --conda-env NAME       Conda environment (default: gamatachi-data-pipeline-intel;
                         also configurable via PIPELINE_CONDA_ENV).
  -h, --help             Show this help.
USAGE
}

while (($#)); do
  case "$1" in
    --corpus-dir)
      if (($# < 2)); then
        printf 'Missing value for --corpus-dir\n' >&2
        exit 2
      fi
      corpus_dir="$2"
      shift 2
      ;;
    --env-file)
      if (($# < 2)); then
        printf 'Missing value for --env-file\n' >&2
        exit 2
      fi
      env_file="$2"
      shift 2
      ;;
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

if [[ ! -d "$corpus_dir" ]]; then
  printf 'Corpus directory does not exist: %s\n' "$corpus_dir" >&2
  exit 2
fi
corpus_dir="$(cd -- "$corpus_dir" && pwd)"

if [[ -n "$env_file" ]]; then
  if [[ ! -f "$env_file" ]]; then
    printf 'Environment file does not exist: %s\n' "$env_file" >&2
    exit 2
  fi
  env_file="$(cd -- "$(dirname -- "$env_file")" && pwd)/$(basename -- "$env_file")"
else
  for required_var in DATABASE_URL DATABASE_ADMIN_URL; do
    if [[ -z "${!required_var:-}" ]]; then
      printf '%s is required; set it in the environment or provide --env-file\n' "$required_var" >&2
      exit 2
    fi
  done
fi

if ! command -v conda >/dev/null 2>&1; then
  printf 'conda was not found on PATH. Create the environment with: conda env create --file "%s/environment-intel.yml"\n' "$script_dir" >&2
  exit 127
fi

cd "$script_dir"
if [[ -n "$env_file" ]]; then
  python_code='
import sys
from dotenv import load_dotenv
from pipeline.cli import main

env_file, corpus_dir, *arguments = sys.argv[1:]
load_dotenv(env_file, override=False)
sys.argv = ["gamatachi-pipeline", "backend-sync", "--input-dir", corpus_dir, *arguments]
main()
'
  exec conda run --no-capture-output --name "$conda_env" \
    python -c "$python_code" "$env_file" "$corpus_dir" "$@"
fi

exec conda run --no-capture-output --name "$conda_env" \
  gamatachi-pipeline backend-sync --input-dir "$corpus_dir" "$@"