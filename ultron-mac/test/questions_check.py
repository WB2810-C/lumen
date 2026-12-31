"""Types the answers a person would, in a real terminal: Dutch, a TV link, no cloud key."""

import os
import pty
import re
import select
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
KEYS = os.path.expanduser("~/.openjarvis/cloud-keys.env")
ANSWERS = [
    (r"Your first name.*: $", "Test O'Neil"),
    (r"Your city.*: $", "Leuven"),
    (r"Choose 1 or 2.*: $", "2"),
    (r"Are these right.*: $", "j"),
    (r"Paste the link.*: $", "http://evil.example/?k=1"),
    (r"Paste the link.*: $", "http://192.168.77.77:8765/?k=abc123"),
    (r"Keep this link anyway.*: $", "y"),
    (r"or S to skip setup: $", "10"),
] + [(r"(: |\]:? ?|\?.*: ?)$", "")] * 12  # Enter for all that follows


def drive(args, answers, limit=600):
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.pop("ULTRON_NO_QUESTIONS", None)
        os.execvp(args[0], args)
    seen, turn, answers, end = "", "", list(answers), time.time() + limit
    while time.time() < end:
        if select.select([fd], [], [], 1)[0]:
            try:
                part = os.read(fd, 4096).decode("utf-8", "replace")
            except OSError:
                break
            if not part:
                break
            seen, turn = seen + part, turn + part
        if answers and re.search(answers[0][0], turn.replace("\r", "").split("\n")[-1]):
            os.write(fd, (answers.pop(0)[1] + "\n").encode())
            turn = ""
    code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    print(seen[-3500:])
    return code, seen, answers


code, seen, left = drive([os.path.join(HERE, "..", "install.sh"), "settings"], ANSWERS)
keys = open(KEYS, encoding="utf-8").read()
left = [a for a in left if a[1]]
ok = code == 0 and not left and "That isn't a phone remote link" in seen
want = ["ULTRON_STT_LANGUAGE=nl", "ULTRON_REPLY_LANGUAGE=Dutch", "ULTRON_HOME_CITY=Leuven", "ULTRON_TV_LINK=http://192.168.77.77:8765/?k=abc123", "ULTRON_CREATOR=Test O'Neil"]
missing = [w for w in want if w not in keys.splitlines()]
mode = oct(os.stat(KEYS).st_mode & 0o777)
print("exit", code, "| unanswered", left, "| missing", missing, "| key file", mode)
if not ok or missing or mode != "0o600":
    sys.exit("FAIL  the questions")
print("ok    the questions")
subprocess.run(["open", os.path.expanduser("~/Applications/Ultron.app")], check=True)
for _ in range(90):
    if subprocess.run(["curl", "-fs", "-o", "/dev/null", "http://127.0.0.1:5173/ultron"]).returncode == 0:
        break
    time.sleep(2)
time.sleep(5)
py = os.path.expanduser("~/Library/Ultron/src/.venv/bin/python")
sys.exit(subprocess.run([py, "-u", os.path.join(HERE, "server_check.py"), "nl"]).returncode)
