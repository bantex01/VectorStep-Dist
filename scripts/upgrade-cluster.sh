#!/usr/bin/env bash
# Restart the cluster's VectorStep pods so they pull the image a release just published, then check
# that they are running that version.
#
#   VS_CLUSTER_KUBECTL="kubectl --context prod" scripts/upgrade-cluster.sh 0.1.37
#   scripts/upgrade-cluster.sh 0.1.37 --dry-run      # print what it would run, change nothing
#
# cut-release.sh runs this for you with --upgrade-cluster, after the images are built.
#
# Needs VS_CLUSTER_KUBECTL: the kubectl command to run, including any context or ssh hop, e.g.
#   "kubectl --context prod"   or   "ssh my-host /opt/homebrew/bin/kubectl"
# It is deliberately not defaulted: this repo is public and a hostname does not belong in it.
# Optional: VS_CLUSTER_NAMESPACE (default vectorstep), ROLLOUT_TIMEOUT (default 300s).
#
# Why a restart is enough: the manifests in k8s/ use the :latest tag, which the image workflow moves
# on every release, and :latest is pulled afresh when a pod starts. A cluster that pins a version tag
# needs its manifest changed instead; this script then fails at the version check rather than
# claiming success.
#
# What it costs: the service Deployment uses strategy Recreate (replicas must be 1), so there is a
# short gap while it restarts, and any run in flight is cut off. Check the Runs page first.
set -euo pipefail

VERSION=""; DRY=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    -*) echo "unknown option: $arg" >&2; exit 2 ;;
    *) VERSION="${arg#v}" ;;
  esac
done
[ -n "$VERSION" ] || { echo "usage: upgrade-cluster.sh VERSION [--dry-run]" >&2; exit 2; }
[ -n "${VS_CLUSTER_KUBECTL:-}" ] || { echo "error: set VS_CLUSTER_KUBECTL to the kubectl command for the cluster (see the header of this script)" >&2; exit 1; }

NS="${VS_CLUSTER_NAMESPACE:-vectorstep}"
TIMEOUT="${ROLLOUT_TIMEOUT:-300s}"
read -r -a KUBECTL <<<"$VS_CLUSTER_KUBECTL"
k() { "${KUBECTL[@]}" -n "$NS" "$@"; }

# deployment -> container whose image carries VECTORSTEP_VERSION. The Gateway goes first so the
# service finds the new Gateway when it comes back.
TARGETS=("vectorstep-gateway:vectorstep-gateway" "vectorstep:vectorstep")

echo "==> upgrade the cluster to v$VERSION (namespace $NS)"
if [ "$DRY" = 1 ]; then
  for t in "${TARGETS[@]}"; do
    echo "  would run: ${KUBECTL[*]} -n $NS rollout restart deploy/${t%%:*}"
    echo "  would run: ${KUBECTL[*]} -n $NS rollout status deploy/${t%%:*} --timeout=$TIMEOUT"
    echo "  would check: ${t%%:*} reports VECTORSTEP_VERSION=$VERSION"
  done
  echo "dry run: nothing was changed."
  exit 0
fi

for t in "${TARGETS[@]}"; do
  k get "deploy/${t%%:*}" -o name >/dev/null 2>&1 \
    || { echo "error: deployment ${t%%:*} not found in namespace $NS (check VS_CLUSTER_KUBECTL and VS_CLUSTER_NAMESPACE); nothing was restarted" >&2; exit 1; }
done

for t in "${TARGETS[@]}"; do
  d="${t%%:*}"; c="${t##*:}"
  echo "  restarting $d"
  k rollout restart "deploy/$d" >/dev/null
  k rollout status "deploy/$d" --timeout="$TIMEOUT" \
    || { echo "error: $d did not become ready within $TIMEOUT; inspect: ${KUBECTL[*]} -n $NS describe deploy/$d" >&2; exit 1; }
  got="$(k exec "deploy/$d" -c "$c" -- printenv VECTORSTEP_VERSION 2>/dev/null | tr -d '\r' || true)"
  if [ "$got" = "$VERSION" ]; then
    echo "  OK:   $d is running v$got"
  else
    echo "error: $d is running '${got:-unknown}', not v$VERSION. The image may be cached or pinned: check imagePullPolicy, and that the Deployment uses the :latest tag." >&2
    exit 1
  fi
done
echo "Cluster upgraded to v$VERSION."
