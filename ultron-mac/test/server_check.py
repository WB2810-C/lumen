"""The running server on a real Mac: a quick answer, the voice, and hearing it back."""

import io
import os
import subprocess
import sys
import time

import httpx

API = "http://127.0.0.1:5173"  # through the window's own address, as the browser does
LANG = sys.argv[1] if len(sys.argv) > 1 else "en"
SAID, WORD = ("What is the weather in Leuven tomorrow?", "weather") if LANG == "en" else ("Wat wordt het weer morgen in Leuven?", "weer")
failed = []


def check(name, ok, detail=""):
    print(("ok    " if ok else "FAIL  ") + name, "" if ok else f"-> {str(detail)[:600]}", flush=True)
    if not ok:
        failed.append(name)


def reply(text, wait=30):
    return httpx.post(f"{API}/v1/ultron/reply", json={"conversation_id": "t", "messages": [{"role": "user", "content": text}]}, timeout=wait)


r = reply("what time is it")
check("answers the time at once", r.status_code == 200 and "It's" in r.json()["text"], r.text)
r = reply("Pilot mode")
print("pilot:", r.text)
if LANG == "en":
    check("Pilot switches on from the app itself", "Pilot mode on" in r.text, r.text)
reply("exit pilot mode")

r = httpx.post(f"{API}/v1/ultron/speak", json={"text": SAID}, timeout=60)
check("speaks", r.status_code == 200 and len(r.content) > 40000, (r.status_code, r.content[:200]))
if r.status_code == 200:
    began = time.time()
    t = httpx.post(f"{API}/v1/speech/transcribe", files={"file": ("a.wav", io.BytesIO(r.content))}, data={"language": LANG}, timeout=600)
    print("first (with download):", f"{time.time() - began:.1f}s", t.text[:300])
    began = time.time()
    t = httpx.post(f"{API}/v1/speech/transcribe", files={"file": ("a.wav", io.BytesIO(r.content))}, data={"language": LANG}, timeout=600)
    print("again:", f"{time.time() - began:.1f}s")
    check(f"hears it back ({LANG})", t.status_code == 200 and WORD in t.text.lower(), t.text)
began = time.time()
try:
    r = reply("In one word, what is the capital of France?", 400)
    print("offline AI:", f"{time.time() - began:.0f}s", r.status_code, r.text[:300])
    if r.status_code != 503:  # 503: too slow on this machine
        check("the offline AI answers", r.status_code == 200 and ("paris" in r.text.lower() or LANG == "nl" and "parijs" in r.text.lower()), r.text)
except httpx.TimeoutException:
    print("offline AI: too slow on this machine")
who = subprocess.run(["lsof", "-nP", "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout
ours = [line for line in who.splitlines() if any(f":{p} " in line for p in (8000, 5173, 11434))]
print("\n".join(ours))
check("only this Mac can reach it", ours and all("127.0.0.1:" in line or "[::1]:" in line for line in ours), ours)
sys.exit(bool(failed))
