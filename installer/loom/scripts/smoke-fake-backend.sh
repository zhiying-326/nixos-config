#!/usr/bin/env bash
# Fake Loom backend for headless smoke tests (no disk operations).
# Speaks protocol v1.5: list-disks (with tran), preflight --json, validate,
# plan --json (step checklist), and install with optional --dry-run (5
# evaluate-only steps, no disk changes) or --fail (fail at disko). During the
# install step it streams v1.2 progress events (done 1..8 / total 8) plus
# copying-path log lines so the smoke test can assert continuous gauge
# movement and a readable package log.
# Usage: smoke-fake-backend.sh <list-disks|preflight|validate|plan|--config> ... [--fail] [--dry-run]
set -euo pipefail
cmd="${1:-}"
case "$cmd" in
  list-disks)
    # Three disks exercise the transport badges + relative size bar:
    # virtio (no tran), nvme, and a removable usb stick (warning).
    printf '%s\n' '[{"path":"/dev/vda","size":"10 GiB","model":"FAKE-VIRTIO","serial":"FAKE001","tran":""},{"path":"/dev/nvme0n1","size":"20 GiB","model":"FAKE-NVME","serial":"FAKE002","tran":"nvme"},{"path":"/dev/sda","size":"8 GiB","model":"FAKE-USB","serial":"FAKE003","tran":"usb"}]'
    ;;
  preflight)
    # All ok except memory: a non-fatal warning (exercises the yellow row).
    printf '%s\n' '{"checks":[{"id":"root","label":"Running as root","ok":true,"detail":"uid 0","fatal":true},{"id":"arch","label":"x86_64 architecture","ok":true,"detail":"x86_64","fatal":true},{"id":"uefi","label":"Booted in UEFI mode","ok":true,"detail":"/sys/firmware/efi","fatal":true},{"id":"live","label":"Running from live ISO","ok":true,"detail":"nixos live","fatal":true},{"id":"mnt","label":"Target not mounted","ok":true,"detail":"no mounts on target","fatal":true},{"id":"network","label":"Network reachable","ok":true,"detail":"cache.nixos.org","fatal":true},{"id":"memory","label":"Enough memory","ok":false,"detail":"low memory: 1.8 GiB (2 GiB recommended)","fatal":false},{"id":"tools","label":"Required tools present","ok":true,"detail":"nix, disko, facter","fatal":true}]}'
    ;;
  validate)
    printf '%s\n' '{"ok":true,"errors":[]}'
    ;;
  plan)
    # v1.4 step plan; mirrors the step events emitted below.
    dry=false
    for a in "$@"; do
      if [ "$a" = "--dry-run" ]; then dry=true; fi
    done
    if [ "$dry" = true ]; then
      steps='[{"id":"preflight","label":"preflight","weight":1},{"id":"validate","label":"validate","weight":1},{"id":"prepare","label":"prepare","weight":2},{"id":"facter","label":"facter","weight":4},{"id":"eval","label":"eval","weight":10}]'
    else
      steps='[{"id":"preflight","label":"preflight","weight":1},{"id":"validate","label":"validate","weight":1},{"id":"prepare","label":"prepare","weight":2},{"id":"facter","label":"facter","weight":4},{"id":"eval","label":"eval","weight":10},{"id":"disko","label":"disko","weight":6},{"id":"target","label":"target","weight":1},{"id":"agekey","label":"agekey","weight":1},{"id":"install","label":"install","weight":66},{"id":"passwords","label":"passwords","weight":1},{"id":"export","label":"export","weight":4},{"id":"cleanup","label":"cleanup","weight":3}]'
    fi
    printf '{"protocol":"1.5","dryRun":%s,"steps":%s,"phases":{"fetch":0.45,"build":0.55}}\n' "$dry" "$steps"
    ;;
  --config)
    fail=false
    dry=false
    for a in "$@"; do
      [ "$a" = "--fail" ] && fail=true
      [ "$a" = "--dry-run" ] && dry=true
    done
    if [ "$dry" = true ]; then
      steps="preflight validate prepare facter eval"
    else
      steps="preflight validate prepare facter eval disko target agekey install passwords cleanup"
    fi
    for s in $steps; do
      printf '{"type":"step","id":"%s","label":"%s","state":"start"}\n' "$s" "$s"
      printf '{"type":"log","line":"[00:00:00] doing %s"}\n' "$s"
      sleep 0.12
      if [ "$s" = install ]; then
        # v1.3: two phases with per-phase counters + live package log.
        # fetch 8 paths (download + local copy), build 4 derivations.
        # v1.5: activity events feed the dynamic panel; one long-lived
        # download spans the whole install so smoke frames always catch it.
        printf '{"type":"activity","id":900,"kind":"download","name":"fixture-source.tar.gz","state":"start","done":0,"total":410000000}\n'
        pkgs="hello-2.12.3 coreutils-9.5 bash-5.2p32 glibc-2.40 gcc-13.3.0 vim-9.1 git-2.46.0 curl-8.9.1"
        i=0
        for p in $pkgs; do
          i=$((i + 1))
          printf '{"type":"activity","id":%d,"kind":"copy","name":"%s","state":"start","done":0,"total":0}\n' "$i" "$p"
          printf '{"type":"progress","id":"install","phase":"fetch","done":%d,"total":8}\n' "$i"
          printf '{"type":"activity","id":900,"kind":"download","name":"","state":"progress","done":%d,"total":410000000}\n' "$((i * 49200000))"
          line="[00:00:$(printf '%02d' "$i")] copying path '/nix/store/aaaa-$p' from 'https://cache'..."
          printf '{"type":"log","line":"%s"}\n' "$line"
          sleep 0.12
          printf '{"type":"activity","id":%d,"kind":"copy","name":"","state":"stop","done":0,"total":0}\n' "$i"
        done
        i=0
        for d in loom-marker-1.0 hello-2.12.3 vim-9.1 git-2.46.0; do
          i=$((i + 1))
          printf '{"type":"activity","id":%d,"kind":"build","name":"%s","state":"start","done":0,"total":0}\n' "$((100 + i))" "$d"
          printf '{"type":"progress","id":"install","phase":"build","done":%d,"total":4}\n' "$i"
          printf '{"type":"log","line":"[00:01:00] building '\''/nix/store/bbbb-$d.drv'\''..."}\n'
          sleep 0.12
          printf '{"type":"activity","id":%d,"kind":"build","name":"","state":"stop","done":0,"total":0}\n' "$((100 + i))"
        done
        printf '{"type":"activity","id":900,"kind":"download","name":"","state":"stop","done":410000000,"total":410000000}\n'
      fi
      if [ "$fail" = true ] && [ "$s" = disko ]; then
        printf '{"type":"step","id":"disko","state":"fail"}\n'
        printf '{"type":"done","ok":false,"msg":"fake disko failure"}\n'
        exit 1
      fi
      printf '{"type":"step","id":"%s","state":"done"}\n' "$s"
    done
    if [ "$dry" = true ]; then
      printf '{"type":"done","ok":true,"msg":"dry-run complete"}\n'
    else
      printf '{"type":"step","id":"export","label":"export","state":"skip"}\n'
      printf '{"type":"done","ok":true,"msg":""}\n'
    fi
    ;;
  *) echo "fake-backend: unknown command: $cmd" >&2; exit 2 ;;
esac
