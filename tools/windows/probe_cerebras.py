"""Send one small, text-only, streamed request to inkling-2-small on Cerebras, the way
Stardive does, and print the raw stream (never the key). For diagnosing empty replies.

  $env:CEREBRAS_API_KEY = Read-Host 'Cerebras key'; python -I tools/windows/probe_cerebras.py
"""
import json
import os
import sys
import urllib.error
import urllib.request

SYSTEM = (
    "You operate an iPhone for the user. You are given the user's instruction and a numbered list "
    "of visible elements.\nReply with actions only, one per line, no other text:\n"
    "tap <number>\nopen \"<app name>\"\nhome\ndone \"<few words>\""
)
USER = "Instruction: Open the calculator\nElements:\n1 Phone\n2 Calculator\n3 Safari"

key = os.environ.get("CEREBRAS_API_KEY")
if not key:
    raise SystemExit("set $env:CEREBRAS_API_KEY first")

# --stardive: Stardive's own system prompt (ActionPrompt.system, points), word for word.
STARDIVE_SYSTEM = """You operate the user's iPhone. Each message gives their instruction, the steps already taken, the screen size, a numbered list of visible elements and usually a screenshot.

You have no tools. Reply in plain text with actions only, one per line, nothing else:
tap <n>                 tap element n of the list
tap_xy <x> <y>          tap a point in screen points (not 0-1000), origin top left
type "<text>"           type into the focused field
enter                   press the keyboard's Return, Search or Send key
swipe <up|down|left|right>
home                    go to the Home Screen
open "<app name>"       open an app directly
wait <seconds>
confirm "<what>"        announce a risky action before it
say "<text>"            a short answer for the user
done "<few words>"      the instruction is complete

Rules:
- Emit every action you can decide from this screen, in order, then stop. Unless you emitted done, you will then be shown the new screen. Stop after an action that leads to a screen you cannot see yet.
- Prefer tap <n>. Use tap_xy only for something in the screenshot that no listed element fits. Copy its y from a listed element in the same row and its x from one in the same column; otherwise read it from the screenshot, which is one pixel per point.
- A key listed as "unlabelled key" is on screen but the phone gave no name for it: tell which key it is from the screenshot at that position.
- The dark pill at the top centre of the screenshot is this assistant's own status. Ignore it.
- type needs a focused field: tap the field first unless the keyboard is up.
- Right before an action that sends, posts, pays, buys or deletes, emit confirm "<what it will do>".
- Answer questions with say, from what is on the screen.
- An instruction marked unfinished is cut off mid-sentence: the user is still speaking, and you will be asked again as they say more. Emit only the steps that are already certain whatever they say next, such as opening the app they named, then stop. If nothing is certain yet, reply with just: wait
- When the instruction is complete, or your actions will complete it, end with done.
- Steps already taken were performed on earlier screens. Their numbers refer to those screens, not this one; the name in brackets is what was tapped. Continue after them; never redo a step that is ok. If one failed, try another way."""
STARDIVE_USER = """Instruction: Open calculator
Steps already taken: none
Screen: 440x956 points, app com.apple.springboard
Elements:
1 Icon "Phone" at 70,880
2 Icon "Safari" at 170,880
3 Icon "Messages" at 270,880
4 Icon "Calculator" at 370,880
5 Icon "Settings" at 70,120"""

def app_view():
    """The element list exactly as the Stardive app builds it (GET /look on its debug port,
    during a silent session), formatted as ActionPrompt.userText does."""
    base = "http://127.0.0.1:8201"
    post = lambda path: urllib.request.urlopen(urllib.request.Request(base + path, data=b"", method="POST"), timeout=60).read()
    post("/start-without-speech")
    try:
        look = json.loads(urllib.request.urlopen(base + "/look", timeout=30).read())
    finally:
        post("/stop")
    w, h = look["size"]
    text = (f"Instruction: Open calculator\nSteps already taken: none\n"
            f"Screen: {round(w)}x{round(h)} points, app {look['app']}\nElements:\n" + "\n".join(look["elements"]))
    print(f"app view: {len(look['elements'])} elements, app {look['app']}")
    if "--nudge" in sys.argv:
        # Candidate fix: inkling-2-small sometimes decides in its reasoning and then writes no
        # answer. End the message with an explicit request for the lines.
        text += "\n\nNow reply with the action lines only, at least one."
        print("nudge: on")
    return text


user_content = USER
if "--app" in sys.argv:
    SYSTEM, USER = STARDIVE_SYSTEM, app_view()
    user_content = USER
    sys.argv.append("--stardive")
elif "--stardive" in sys.argv:
    SYSTEM, USER = STARDIVE_SYSTEM, STARDIVE_USER
    user_content = USER
if "--screen" in sys.argv:
    # Add a real screenshot from the phone, as Stardive does (JPEG, 1 px per point, quality 0.5).
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "vendor", "iCTRL", "Scripts"))
    import ictrl_rpc as rpc  # noqa: E402
    shot = rpc.call("127.0.0.1:8200", "screenshot", {"format": "jpeg", "scale": 1, "quality": 0.5}, timeout=20.0)
    image_b64 = shot["result"]["data"]
    print(f"screenshot: {len(image_b64) * 3 // 4 // 1024} KB")
    user_content = [
        {"type": "text", "text": USER if "--stardive" in sys.argv else "Instruction: Open the calculator\n(Use the screenshot; reply with an action line.)"},
        {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image_b64}},
    ]

body = {
    "model": "inkling-2-small",
    "stream": True,
    "max_tokens": 2000,
    "stream_options": {"include_usage": True},
    "messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": user_content}],
}
reps = 3 if "--app" in sys.argv else 1
for rep in range(reps):
    req = urllib.request.Request(
        "https://api.cerebras.ai/v1/chat/completions",
        data=json.dumps(body).encode(),
        headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"},
        method="POST",
    )
    fields, content, reasoning, shown, finish = set(), "", "", 0, None
    print(f"--- request {rep + 1} of {reps}")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            for raw in resp:
                line = raw.decode("utf-8", "replace").strip()
                if not line:
                    continue
                if shown < 4 and rep == 0:
                    print("RAW:", line[:300])
                    shown += 1
                if not line.startswith("data:") or line.endswith("[DONE]"):
                    continue
                chunk = json.loads(line[5:])
                for choice in chunk.get("choices") or []:
                    delta = choice.get("delta") or {}
                    fields.update(delta.keys())
                    content += delta.get("content") or ""
                    reasoning += delta.get("reasoning") or delta.get("reasoning_content") or ""
                    finish = choice.get("finish_reason") or finish
                if chunk.get("usage"):
                    print("usage:", chunk["usage"])
    except urllib.error.HTTPError as e:
        print("HTTP", e.code, e.read().decode("utf-8", "replace")[:500])
        raise SystemExit(1)
    print("finish_reason:", finish, "| delta fields:", sorted(fields))
    print("content:", repr(content[:500]))
    print("reasoning (end):", repr(reasoning[-400:]))