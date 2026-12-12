#!/usr/bin/env python3
"""Developer check for the phone helper: Almost Human's line calls you, says a sentence, listens to what you say,
then plays your own words back. Usage: ./try-call.py ALMOSTHUMAN_USER YOUR_USER GREETING.wav HERE_IS_WHAT_I_HEARD.wav
The password is typed in a hidden prompt and passed to the helper only through its environment."""
import getpass, json, os, subprocess, sys, threading, queue, time

user, to, greet, back = sys.argv[1:5]
env = dict(os.environ, ALMOSTHUMAN_PHONE_PASSWORD=getpass.getpass("Almost Human's line password (hidden, not saved): "), ALMOSTHUMAN_PHONE_DEBUG="1")
p = subprocess.Popen([os.path.join(os.path.dirname(__file__), ".build/debug/almost-human-phone-helper")], stdin=subprocess.PIPE,
                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=env)
events = queue.Queue()
threading.Thread(target=lambda: [events.put(json.loads(l)) for l in p.stdout if l.startswith('{')], daemon=True).start()
def send(**c): p.stdin.write(json.dumps(c) + "\n"); p.stdin.flush()
def wait(kind, timeout=60, wav=None):
    end = time.time() + timeout
    while time.time() < end:
        try: e = events.get(timeout=1)
        except queue.Empty: continue
        if e["ev"] == "level": print("  level", e["db"], end="\r"); continue
        print(e)
        if e["ev"] == "error": return None
        if e["ev"] == kind and (wav is None or e.get("wav") == wav): return e
    return None

wait("ready")
send(cmd="start", user=user, domain="sip.linphone.org", enc="srtp")
if wait("registered"):
    send(cmd="call", to=to)
    while True:
        e = wait("state", 60)
        if not e or e["call"] in ("connected", "ended"): break
    if e and e["call"] == "connected":
        send(cmd="say", wav=greet); wait("spoke", 30, greet)
        send(cmd="listen", maxWaitMs=10000, endSilenceMs=1200)
        h = wait("heard", 20)
        if h and h["wav"]:
            send(cmd="say", wav=back); wait("spoke", 30, back)
            send(cmd="say", wav=h["wav"]); wait("spoke", 30, h["wav"]); time.sleep(0.5)
        else:
            print("Nothing heard.")
        send(cmd="hangup"); wait("state", 10)
send(cmd="quit")
time.sleep(1)
