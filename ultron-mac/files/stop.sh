#!/bin/bash
# Stops what start.sh started, and nothing else.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$ROOT/bin:$ROOT/node/bin:/usr/bin:/bin:/usr/sbin:/sbin"
end() { # end name: only if that number still belongs to Ultron's own program
    local pid; pid="$(cat "$ROOT/run/$1.pid" 2>/dev/null)" || return 0
    rm -f "$ROOT/run/$1.pid"
    case "$(ps -o command= -p "$pid" 2>/dev/null)" in *"$ROOT/"*|*.venv/bin/ultron*) ;; *) return 0;; esac
    kill "$pid" 2>/dev/null || return 0
    for _ in $(seq 20); do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.25; done
    kill -9 "$pid" 2>/dev/null
}
end window
[ ! -x "$ROOT/src/.venv/bin/ultron" ] || (cd "$ROOT/src" && .venv/bin/ultron stop >/dev/null 2>&1)
end ollama
exit 0
