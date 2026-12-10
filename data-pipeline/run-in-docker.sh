#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd -- "${script_dir}/.." && pwd)"
image="${PIPELINE_DOCKER_IMAGE:-gamatachi-data-pipeline:local}"
docker_context="${DOCKER_CONTEXT:-kiri}"
docker_gpus="${PIPELINE_DOCKER_GPUS:-}"
build_image=true

usage() {
  cat <<'USAGE'
Usage: run-in-docker.sh [--docker-context NAME] [--image TAG] [--gpus VALUE] [--no-build] [--] [pipeline-command ...]

With no pipeline command, runs `seed-all` against data/curated. Any pipeline CLI
command and its arguments can be passed through, for example `crawl`, `triage`,
`export-mobile`, or `index-qdrant`.

Options:
  --docker-context NAME  Select a Docker context (default: kiri; also configurable via DOCKER_CONTEXT).
  --image TAG            Override the image tag (default: gamatachi-data-pipeline:local).
  --gpus VALUE           Forward Docker GPU access, e.g. `all` (also configurable via PIPELINE_DOCKER_GPUS).
  --no-build             Run the existing image without building it first.
  -h, --help             Show this help.
USAGE
}

while (($#)); do
  case "$1" in
    --docker-context)
      if (($# < 2)); then
        printf 'Missing value for --docker-context\n' >&2
        exit 2
      fi
      docker_context="$2"
      shift 2
      ;;
    --image)
      if (($# < 2)); then
        printf 'Missing value for --image\n' >&2
        exit 2
      fi
      image="$2"
      shift 2
      ;;
    --gpus)
      if (($# < 2)); then
        printf 'Missing value for --gpus\n' >&2
        exit 2
      fi
      docker_gpus="$2"
      shift 2
      ;;
    --no-build)
      build_image=false
      shift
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

docker_cmd=(docker)
if [[ -n "$docker_context" ]]; then
  docker_cmd+=(--context "$docker_context")
fi

if [[ "$build_image" == true ]]; then
  "${docker_cmd[@]}" build \
    --file "${script_dir}/Dockerfile" \
    --tag "$image" \
    "$script_dir"
fi

if (($# == 0)); then
  set -- seed-all
fi

run_args=(run --rm)
if [[ -n "$docker_gpus" ]]; then
  run_args+=(--gpus "$docker_gpus")
fi
if [[ -n "${GEMINI_API_KEY:-}" ]]; then
  run_args+=(--env GEMINI_API_KEY)
fi
if [[ -n "${TRANSLATION_MODEL:-}" ]]; then
  run_args+=(--env TRANSLATION_MODEL)
fi

"${docker_cmd[@]}" "${run_args[@]}" \
  --mount "type=bind,source=${repo_root},target=/workspace" \
  --mount "type=volume,source=gamatachi-pipeline-hf-cache,target=/root/.cache/huggingface" \
  --workdir /workspace/data-pipeline \
  "$image" "$@"