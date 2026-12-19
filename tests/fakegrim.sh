#!/usr/bin/env bash
# Deterministic grim stand-in for tests/tgrimclient.nim. No real vault or gpg.
case "$1 $2" in
  "vault list")
    echo '[{"id":"a","name":"Alpha"},{"id":"b","name":"Beta"}]'
    ;;
  "vault get")
    echo "{\"id\":\"$3\",\"name\":\"Vault $3\",\"description\":\"desc\",\"gpg_recipient\":\"ABC\",\"created\":\"2026-01-01\",\"updated\":\"2026-01-02\",\"secret\":\"s1\"}"
    ;;
  "vault create")
    if [ "${FAKE_GRIM_FAIL:-0}" = "1" ]; then
      echo 'grim: test create failure' >&2
      exit 1
    fi
    # Record which grim home the TUI selected for this creation.
    if [ -n "${FAKE_GRIM_LOG:-}" ]; then
      echo "create ${3:-?} GRIM_HOME=${GRIM_HOME:-<unset>}" >> "$FAKE_GRIM_LOG"
    fi
    echo "{\"id\":\"${3:-v}\",\"name\":\"${3:-v}\"}"
    ;;
  "vault edit")
    exit 0
    ;;
  "item list")
    echo '[{"id":"i1","title":"API key","category":"LOGIN","vault":{"id":"a","name":"Alpha"},"created_at":"2026-01-01","updated_at":"2026-01-02"}]'
    ;;
  "item get")
    reveal=0
    for arg in "$@"; do [ "$arg" = "--reveal" ] && reveal=1; done
    if [ "$reveal" = "1" ]; then
      echo '{"id":"i1","title":"API key","category":"LOGIN","vault":{"id":"a","name":"Alpha"},"fields":[{"id":"password","type":"CONCEALED","value":"sekrit","reference":"op://Alpha/API%20key/password"}]}'
    else
      echo '{"id":"i1","title":"API key","category":"LOGIN","vault":{"id":"a","name":"Alpha"},"fields":[{"id":"password","type":"CONCEALED","value_enc":"ENC","reference":"op://Alpha/API%20key/password"}]}'
    fi
    ;;
  "boom boom")
    echo 'grim: something failed' >&2
    exit 1
    ;;
  "usage bad")
    echo 'grim: unknown option: --bad' >&2
    exit 2
    ;;
  "run --")
    # Mimic `grim run` forwarding the child's exit code.
    echo "fake child output"
    exit 7
    ;;
  *)
    echo 'grim: unexpected test invocation' >&2
    exit 2
    ;;
esac
