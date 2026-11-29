#!/usr/bin/env bash
# Fake Loom backend for headless smoke tests (no disk operations).
# Usage: fake-backend.sh <list-disks|validate|--config> ... [--fail]
set -euo pipefail
cmd="${1:-}"
case "$cmd" in
  list-disks)
    printf '%s\n' '[{"path":"/dev/vda","size":"10 GiB","model":"FAKE-VIRTIO","serial":"FAKE001"}]'
    ;;
  validate)
    printf '%s\n' '{"ok":true,"errors":[]}'
    ;;
  --config)
    fail=false
    for a in "$@"; do [ "$a" = "--fail" ] && fail=true; done
    for s in preflight validate prepare facter eval disko target install passwords cleanup; do
      printf '{"type":"step","id":"%s","label":"%s","state":"start"}\n' "$s" "$s"
      printf '{"type":"log","line":"[00:00:00] doing %s"}\n' "$s"
      sleep 0.12
      if [ "$fail" = true ] && [ "$s" = disko ]; then
        printf '{"type":"step","id":"disko","state":"fail"}\n'
        printf '{"type":"done","ok":false,"msg":"fake disko failure"}\n'
        exit 1
      fi
      printf '{"type":"step","id":"%s","state":"done"}\n' "$s"
    done
    printf '{"type":"step","id":"export","label":"export","state":"skip"}\n'
    printf '{"type":"done","ok":true,"msg":""}\n'
    ;;
  *) echo "fake-backend: unknown command: $cmd" >&2; exit 2 ;;
esac
