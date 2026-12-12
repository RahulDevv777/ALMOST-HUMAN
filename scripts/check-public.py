#!/usr/bin/env python3
"""Before a push: does anything the user fed Almost Human appear in the files going to GitHub?
Reads the records on this Mac (never copies them into the repo) and the tracked files. Run: scripts/check-public.py
Exit 1 when something needs looking at. Values are shown shortened."""
import json, os, re, sqlite3, subprocess, sys

DATA = os.path.expanduser("~/Library/Application Support/Almost Human/")
# Everyday words that turn up as search or contact arguments; not personal.
ORDINARY = {"google", "cloud", "safari", "claude", "music", "youtube", "mail", "notes", "whatsapp", "priya", "sam", "mom"}
KEYS = r"nvapi-[A-Za-z0-9_-]{40,}|AIza[0-9A-Za-z_-]{35}|sk-[A-Za-z0-9]{32,}"


def rows(name, sql):
    path = DATA + name
    if not os.path.exists(path):
        return []
    return sqlite3.connect(f"file:{path}?mode=ro", uri=True).execute(sql).fetchall()


def private_values():
    found = {}
    for (data,) in rows("activity.sqlite", "SELECT data FROM events"):
        args = json.loads(data).get("args")
        if isinstance(args, dict):
            for key in ("to", "name", "contact", "recipient"):
                value = args.get(key)
                if isinstance(value, str) and len(value.strip()) >= 3 and not re.fullmatch(r"[\d: T-]+", value):
                    found[value.strip()] = "name"
        for number in re.findall(r"(?<!\d)\+?\d[\d ]{8,14}\d(?!\d)", data):
            digits = re.sub(r"\D", "", number)
            if 10 <= len(digits) <= 13:
                found[digits[-10:]] = "phone"
        for mail in re.findall(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}", data):
            found[mail] = "email"
    for (text,) in rows("memory.sqlite", "SELECT text FROM facts"):
        found[text.strip()] = "memory"
    for word in os.popen("id -F").read().split() + [os.environ.get("USER", "")]:
        if len(word) >= 4:
            found[word] = "owner's name"
    return {v: k for v, k in found.items() if v.lower() not in ORDINARY}


def main():
    files = subprocess.check_output(["git", "ls-files"], text=True).split("\n")
    texts = {}
    for f in filter(None, files):
        try:
            texts[f] = open(f, encoding="utf-8").read()
        except (UnicodeDecodeError, FileNotFoundError):
            pass
    hits = []
    for value, kind in private_values().items():
        if kind == "phone":
            pattern = r"[\s-]?".join(value)
        else:
            pattern = r"(?<![A-Za-z0-9])" + re.escape(value) + r"(?![A-Za-z0-9])"
        where = [f for f, t in texts.items() if re.search(pattern, t, re.I)]
        if where:
            hits.append(f"{kind} {value[:3]}… in {', '.join(where[:4])}")
    hits += [f"key-shaped text in {f}" for f, t in texts.items() if re.search(KEYS, t) and not f.startswith("Tests/")]
    for line in hits:
        print(line)
    print(f"PUBLIC CHECK: {'look at the ' + str(len(hits)) + ' line(s) above' if hits else 'ok'}")
    sys.exit(1 if hits else 0)


main()
