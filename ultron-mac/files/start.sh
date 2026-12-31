#!/bin/bash
# Starts Ultron: the offline AI, the server and the window. Run by the Ultron app. Prints what went wrong.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src"; LOG="$ROOT/logs"; RUN="$ROOT/run"
URL=http://127.0.0.1:5173/ultron
export PATH="$ROOT/bin:$ROOT/node/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export LANG="${LANG:-en_US.UTF-8}"
mkdir -p "$LOG" "$RUN"
up() { curl -fsS -o /dev/null --max-time 3 "$1" 2>/dev/null; }

if ! up http://127.0.0.1:11434/api/tags; then
    OLLAMA_MODELS="$ROOT/models" OLLAMA_HOST=127.0.0.1:11434 nohup "$ROOT/ollama/ollama" serve >"$LOG/ollama.log" 2>&1 </dev/null &
    echo $! > "$RUN/ollama.pid"
    for _ in $(seq 60); do up http://127.0.0.1:11434/api/tags && break; sleep 0.5; done
    up http://127.0.0.1:11434/api/tags || { echo "The offline AI didn't start. $LOG/ollama.log says why."; exit 1; }
fi
cd "$SRC" || { echo "Ultron isn't installed. Run the installer again."; exit 1; }
if ! up http://127.0.0.1:8000/health; then
    .venv/bin/ultron start --port 8000 >"$LOG/server.log" 2>&1 </dev/null
    for _ in $(seq 180); do up http://127.0.0.1:8000/health && break; sleep 0.5; done
    up http://127.0.0.1:8000/health || { echo "Ultron's server didn't start. $LOG/server.log says why."; exit 1; }
fi
if ! up "$URL"; then
    nohup .venv/bin/ultron gui --no-server --no-browser >"$LOG/window.log" 2>&1 </dev/null &
    echo $! > "$RUN/window.pid"
    for _ in $(seq 180); do up "$URL" && break; sleep 0.5; done
    up "$URL" || { echo "Ultron's window didn't start. $LOG/window.log says why."; exit 1; }
fi
[ "${1:-}" = quiet ] || open "$URL"
exit 0
