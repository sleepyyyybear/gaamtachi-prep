#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "${script_dir}/.." && pwd)"
conda_env="${PIPELINE_CONDA_ENV:-gamatachi-data-pipeline-intel}"

usage() {
  cat <<'USAGE'
Usage: run-in-conda.sh [--conda-env NAME] [--] [pipeline-command ...]

Runs the pipeline CLI in the local Conda environment. With no pipeline command,
runs `seed-all` against data/curated. `seed-all` and `export-mobile` also run the
Flutter Dart index checker on the generated bundle and require Dart on PATH.

Options:
  --conda-env NAME  Select a Conda environment (default: gamatachi-data-pipeline-intel;
                    also configurable via PIPELINE_CONDA_ENV).
  -h, --help        Show this help.
USAGE
}

mobile_bundle_for_command() {
  local command="${1:-}"
  shift || true
  local bundle_path=""

  case "$command" in
    seed-all)
      bundle_path="../flutter/assets/models/knowledge_corpus.zvec.bundle"
      while (($#)); do
        case "$1" in
          --mobile-zvec)
            if (($# < 2)); then break; fi
            bundle_path="$2"
            shift 2
            ;;
          --mobile-zvec=*)
            bundle_path="${1#*=}"
            shift
            ;;
          *) shift ;;
        esac
      done
      ;;
    export-mobile)
      bundle_path="../flutter/assets/models/knowledge_corpus.zvec.bundle"
      while (($#)); do
        case "$1" in
          --out-file|--out-dir|-o)
            if (($# < 2)); then break; fi
            bundle_path="$2"
            shift 2
            ;;
          --out-file=*|--out-dir=*|-o=*)
            bundle_path="${1#*=}"
            shift
            ;;
          *) shift ;;
        esac
      done
      ;;
  esac

  if [[ -n "$bundle_path" && "$bundle_path" != /* ]]; then
    bundle_path="${script_dir}/${bundle_path}"
  fi
  printf '%s' "$bundle_path"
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

mobile_bundle="$(mobile_bundle_for_command "$@")"
if [[ -n "$mobile_bundle" ]] && ! command -v dart >/dev/null 2>&1; then
  printf 'dart was not found on PATH; it is required to validate the exported mobile Zvec bundle.\n' >&2
  exit 127
fi

cd "$script_dir"
if [[ -n "$mobile_bundle" ]]; then
  PIPELINE_SKIP_FLUTTER_ZVEC_CHECK=1 conda run --no-capture-output --name "$conda_env" gamatachi-pipeline "$@"
  (cd "${repo_root}/flutter" && dart run tool/check_zvec_index.dart "$mobile_bundle")
else
  conda run --no-capture-output --name "$conda_env" gamatachi-pipeline "$@"
fi