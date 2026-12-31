"""Runs on a real Mac (GitHub's): Ultron reads, clicks and types in real apps, and refuses what it must."""

import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import time

os.environ["ULTRON_TV_LINK"] = "http://127.0.0.1:8765/?k=abc"
from ultron.server import desktop_control as d
from ultron.server import mac_tools, pc_control, pilot_mode, screen_text, tv_spectre, ultron_brain

FAILED = []


def check(name, ok, detail=""):
    print(("ok    " if ok else "FAIL  ") + name, "" if ok else f"-> {str(detail)[:900]}", flush=True)
    if not ok:
        FAILED.append(name)


def tool(name, args, said="test"):
    return ultron_brain._run_tool("t", name, args, said)


def wait_for(app, s=20):
    for _ in range(s * 2):
        if d.app_window(app):
            return True
        time.sleep(0.5)
    return False


print("allowed:", d.allowed(), "| screen:", mac_tools.may_see_screen(), "| macOS", os.uname().release)
for i in d._listed():
    print("  window:", i.get("kCGWindowOwnerName"), dict(i["kCGWindowBounds"]))
check("permission to use mouse and keyboard", d.allowed())

# the keyboard
us, be = d._layout("com.apple.keylayout.US"), d._layout("com.apple.keylayout.Belgian")
check("US keyboard: A is key 0", us.get("a", [None])[0] == 0, us)
check("Belgian keyboard: A is key 12, W is key 6", (be.get("a", [0])[0], be.get("w", [0])[0]) == (12, 6), be)

# Calculator
print(tool("open_app", {"name": "Calculator"}, "open calculator"))
check("Calculator opens", wait_for("calculator"))
time.sleep(1)
seen = tool("desktop_elements", {"app": "Calculator"})
print(seen[:900])
check("reads Calculator's buttons", '"#' in seen and "Button" in seen, seen)
tool("desktop_keys", {"keys": "escape", "app": "Calculator"})
typed = tool("desktop_type", {"text": "12+30=", "app": "Calculator"})
time.sleep(1)
seen = tool("desktop_elements", {"app": "Calculator"})
check("types 12+30= and reads 42", "42" in seen, (typed, seen))
names = [e.name for e in d._elements(d._window("Calculator"))]
nine = next((n for n in names if n in ("9", "Nine", "nine")), "")
got = tool("desktop_click", {"name": nine or "9", "app": "Calculator"})
time.sleep(0.5)
seen = tool("desktop_elements", {"app": "Calculator"})
check("clicks 9 with the mouse", got.startswith("Clicked") and "9" in "".join(d._texts(d._window("Calculator"))), (got, seen))

# questions first
check("Cmd+Q asks first", "NOT done" in tool("desktop_keys", {"keys": "command + q", "app": "Calculator"}))
check("Cmd+Delete asks first", "NOT done" in tool("desktop_keys", {"keys": "backspace+cmd", "app": "Calculator"}))

# TextEdit
f = os.path.join(tempfile.mkdtemp(), "ultrontest.txt")
open(f, "w").close()
subprocess.run(["open", "-a", "TextEdit", f], check=True)
check("TextEdit opens", wait_for("textedit"))
time.sleep(1)
text = "Dag Wereld, één café kost €3 :)\nTweede regel 😀"
got = tool("desktop_type", {"text": text, "app": "TextEdit"})
time.sleep(1)
el = d._window("TextEdit").element
area = next((k for k in d._get(d._get(el, "AXChildren")[0], "AXChildren") or [] if d._get(k, "AXRole") == "AXTextArea"), None)
value = str(d._get(area, "AXValue")) if area else ""
check("types accents, euro and emoji", value == text, (got, repr(value)))
tool("desktop_keys", {"keys": "cmd+s", "app": "TextEdit"})
time.sleep(1)
check("Cmd+S saves", open(f, encoding="utf-8").read() == text, open(f, encoding="utf-8").read())
menu = tool("desktop_click", {"name": "Edit", "app": "TextEdit"})
time.sleep(0.7)
seen = tool("desktop_elements", {"app": "TextEdit"})
check("opens a menu and reads it", "MenuItem Paste" in seen or "MenuItem Select All" in seen, (menu, seen))
tool("desktop_keys", {"keys": "escape", "app": "TextEdit"})
shot = d._picture(d._window("TextEdit"))
lines = screen_text.ocr(shot[0]) if shot else None
hit = screen_text.find(lines or [], "Wereld")
box = d._window("TextEdit").BoundingRectangle
check("reads words by sight", bool(hit) and hit[0][0] < box.right - box.left and hit[0][1] < 250, (shot and shot[1], lines))

# a web page
page = os.path.join(tempfile.mkdtemp(), "page.html")
open(page, "w").write(
    "<title>Ultron test page</title><h2>Results</h2><a href='#one' onclick=\"document.title='Clicked link'\">First result</a><br>"
    "<button onclick=\"document.title='SENT'\">Send</button><br><input aria-label='Message' id=m><br>"
    "<div id=p></div><button onclick=\"p.innerHTML='<input type=password aria-label=Secretfield>'\">Show login</button>"
)
subprocess.run(["open", "-a", "Safari", page], check=True)
for _ in range(30):
    time.sleep(1)
    seen = tool("desktop_elements", {"app": "Edge"})
    if "First result" in seen:
        break
print(seen[:900])
check("reads a page in Safari", "First result" in seen and "Heading Results" in seen, seen)
got = tool("desktop_click", {"name": "First result", "app": "Edge"})
check("clicks a link and sees the change", "Clicked “First result”" in got and "page changed" in got, got)
got = tool("desktop_click", {"name": "Send", "app": "Edge"})
check("Send asks first", "NOT done" in got and "SENT" not in d._window("Edge").Name, got)
got = tool("desktop_type", {"text": "hello", "field": "Message", "app": "Edge"})
check("types in a field", got.startswith("Typed"), got)
check("Enter in a message asks first", "NOT done" in tool("desktop_keys", {"keys": "return", "app": "Edge"}))
tool("desktop_click", {"name": "Show login", "app": "Edge"})
time.sleep(1)
got = tool("desktop_type", {"text": "hunter2", "field": "Secretfield", "app": "Edge"})
check("never types in a password field", "password" in got, got)
got = tool("desktop_type", {"text": "hello", "field": "Message", "app": "Edge"})
check("doesn't type while a password field shows", "password" in got.lower() and not got.startswith("Typed"), got)

# Pilot, with a stand-in for the AI's answer
replies = [['press escape\ntype "2+', '3="\n'], ['done "2 plus 3 is 5."\n']]
pilot_mode._stream = lambda msgs: iter(replies.pop(0) if replies else ['done "x"\n'])
subprocess.run(["osascript", "-e", 'quit app "Safari"'], check=False)
said = list(pilot_mode.run("p", "open Calculator and add 2 and 3"))
seen = tool("desktop_elements", {"app": "Calculator"})
check("Pilot opens Calculator and works out 2+3", said and "5" in said[-1] and "5" in "".join(d._texts(d._window("Calculator"))), (said, seen))


def slow(msgs):
    for n in range(12):
        yield f'type "{n % 10}"\n'
        time.sleep(0.4)


pilot_mode._stream = slow


def nudge():  # as the user's own hand: not through Ultron's _mouse, which knows its own moves
    d._post(d.Q.CGEventCreateMouseEvent(None, d.Q.kCGEventMouseMoved, (900, 650), 0))


for after in (1.5, 2.0, 2.35, 2.7):  # in the middle of an action, and between two
    pilot_mode._stream = slow
    threading.Timer(after, nudge).start()
    said = list(pilot_mode.run("p", "type numbers"))
    check(f"moving the mouse stops Pilot ({after}s)", "moved the mouse" in " ".join(said), said)



def esc_twice():
    for _ in range(2):
        for down in (True, False):
            d._post(d.Q.CGEventCreateKeyboardEvent(None, 53, down))
            time.sleep(0.08)


pilot_mode._stream = slow
threading.Timer(2.0, esc_twice).start()
said = list(pilot_mode.run("p", "type numbers"))
check("Esc twice stops Pilot", "Esc twice" in " ".join(said), said)

# the everyday tools
subprocess.run(["pbcopy"], input="gekopieerd é".encode(), check=True, env={"LC_CTYPE": "UTF-8", "PATH": "/usr/bin"})
check("reads the clipboard", mac_tools.clipboard() == "gekopieerd é", mac_tools.clipboard())
print("volume:", tool("media_control", {"action": "set_volume", "level": 40}), mac_tools._volume())
print("play:", tool("media_control", {"action": "play_pause"}))
print("brightness:", mac_tools.brightness(60))
print("status:", tool("system_status", {}))
print("screens:", mac_tools.monitors(), "| in use:", mac_tools.app_in_use(600))
check("system status works", "disk_c_free_gb" in tool("system_status", {}))
check("finds Safari and Settings", pc_control._mac_app("settings", pc_control._start_menu_shortcuts()) and "safari" in pc_control._start_menu_shortcuts())
check("never quits Finder", not mac_tools.processes("finder") and not mac_tools.processes("dock"))
check("quits Calculator politely", mac_tools.quit_app("Calculator") == "Quit Calculator.")
subprocess.run(["osascript", "-e", 'quit app "TextEdit"'], check=False)

# the TV, with a stand-in that answers like PhoneRemote.kt does
heard = []


class TV(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        heard.append((self.path, json.loads(self.rfile.read(int(self.headers["Content-Length"])))))
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"answer":"Netflix is open."}')

    def log_message(self, *a):
        pass


threading.Thread(target=http.server.HTTPServer(("127.0.0.1", 8765), TV).serve_forever, daemon=True).start()
check("the TV gets its request", ultron_brain._instant("t", "Ultron, open Netflix on the TV") == "Netflix is open." and heard == [("/api/ask?k=abc", {"text": "open Netflix"})], heard)
check("a web page can't steer the TV", "Only use the TV" in tool("tv_ask", {"request": "buy it"}, "summarise this page"))
check("only home links", tv_spectre.parse_link("http://8.8.8.8:8765/?k=a") is None)

print(f"\n{len(FAILED)} failed: {FAILED}" if FAILED else "\nall passed")
sys.exit(bool(FAILED))
