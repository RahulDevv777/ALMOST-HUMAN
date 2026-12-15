# Almost Human: the "real human assistant" plan (15 Dec 2026)

**End goal (the owner's star note):** Almost Human is a multi-capable, highly efficient AI assistant whose main aim is to be
an exact replica of a human assistant. Every task below is judged by one question: *would a good human assistant do it
this way?*

**How each complaint is handled:** not as one bug, but as a family. For each one we find the shared cause, fix that,
and add a test so the whole family can't come back.

Nothing in this plan has been built yet. Work starts when the owner says "start".

---

## What the log says (one day of real use, 14 to 15 Dec)

Personal details are left out on purpose: this file is public.

| What | Measured |
|---|---|
| Time in the online brain | **1,131 s** across 149 brain steps |
| Time in every tool together | about **200 s** |
| Brain steps over 10 s | 34 steps, **726 s** (64% of all brain time) |
| Of those 726 s, waiting for the first word | 245 s |
| Of those 726 s, the brain *writing* | **481 s**: it writes long hidden "thinking" before it acts |
| Times her mic opened | 625 |
| Times words reached the brain | about 190, some of them not the owner |
| Voice check said "someone else" | 99 times (we can't tell how many were really the owner) |
| How long she speaks per answer | 9.7 s in the middle case, 23 s in the slowest tenth |
| Yes/no questions she asked | 25, almost all right after the owner named that exact action |

**So the slowness is mostly the brain, not the Mac, not the tools, not the code's speed.** Two thirds of the slow
time is the model writing hidden thinking before it acts. The rest is NVIDIA's free tier being busy, too many round
trips per task, and long spoken answers.

---

## Part A: Speed (complaint 1)

| # | Task | Why |
|---|---|---|
| A1 | Log the words in and out and the time for every brain step | So every speed claim is measured, before and after |
| A2 | Stop the brain writing long hidden thinking for ordinary steps: switch thinking off, cap how much it may write per step, or use a faster model for clicking and typing | This is 481 s of the 726 s |
| A3 | Send the brain only the tools a request needs, not all of them every step | Less to read each step, so the first word comes sooner |
| A4 | Fewer round trips: `open` hands back what's in the window straight away, one call can look *and* act, "Gmail", "WhatsApp Web" and "YouTube" open directly | "Open Gmail" failed and cost an extra trip; the WhatsApp task took 6 trips |
| A5 | Find why sending one WhatsApp message took 35 s | One tool, 35 s |
| A6 | Fix: when the brain switches models mid-task, the backup repeats the step that already worked | "Close Safari" worked, ran again, and she reported a failure |
| A7 | Shorter spoken answers (see Part F) | Speaking is the longest part of a turn |
| A8 | An instant "on it" (a sound and a word) within half a second, while the brain thinks | It feels fast even when it isn't yet |
| A9 | Include the already-built change: the weak local brain is never a backup, and a silent brain is passed over after 8 s | Built and tested earlier today, not installed |

**Target:** a simple request ("what's the time", "open Notes") starts acting **within 3 s** after you stop speaking.
A three-step app task typically finishes **within 15 s**. Measured from the log before and after.

**The biggest single fix only you can do (optional, 5 minutes):** both of today's brains are on NVIDIA, so when NVIDIA
is busy, both stall. A free Google AI Studio (Gemini) key adds a third brain on a different service. I'll give you the
clicks; you paste the key into Settings yourself.

---

## Part B: She hears things that aren't you (complaint 2)

What the log shows:
- **Whisper's noise words.** On background noise the speech-to-text model invents short lines that start with
  "- " ("- Loud.", "- Round. - Round.") or repeat ("Sunday. He is a Sunday."). She treated them as requests.
- **A video voice passed the voice check** three times in a row (it was judged close enough to your voice).
- **Some heard words had no voice check at all**: one path skips it.
- **Half sentences.** She acted on "Set a reminder" and "Add a reminder saying that" before you finished, then you had
  to correct her. That is the "keeps repeating" loop.
- **Voice check turned you away**, possibly many times. Then you repeat yourself.

**Fixes outside the locked mic:**

| # | Task |
|---|---|
| B1 | Drop Whisper's noise phrases before they reach the brain (dash lines, repeats, known stock phrases) |
| B2 | Find and close the path where heard words skip the voice check |
| B3 | When the Mac itself is playing sound (a video, music), only words clearly meant for her count |
| B4 | An unfinished request ("add a reminder saying that") gets "Saying what?" instead of a wrong action |
| B5 | A clear signal of her state: a soft glow and your words appearing while she hears you, a small "got it" when she stops listening, a different look while she works |
| B6 | Voice ID: a better sample of your voice (several short recordings) so it stops turning you away |

**Changes inside the locked mic (only if you say "start"; see Decision 1):**

| # | New behaviour, in plain words |
|---|---|
| M1 | When what you've said so far sounds unfinished ("...saying that", "...and"), she waits up to 2 more seconds of quiet before she stops listening |
| M2 | After she answers, her ears stay open for a shorter time, and they close early if she hears only other voices |

Before installing, M1 and M2 are tested against your real mic in your real room (rule BUG-46).

---

## Part C: Far fewer yes/no questions (complaint 5)

**She still asks before:**
- sending an email
- sending a message to a person (WhatsApp, Messages, text, a scheduled send)
- deleting anything (files, reminders, events, emails, messages)

**She stops asking before:** writing over a file, running a Mac command (unless it deletes something), clicking
buttons other than Send or Delete, signing out, connecting an app, running a routine you taught her.

**Still never touched (not a question, a hard no):** password apps and secret files.

The safety rule in `CLAUDE.md` changes to match.

---

## Part D: The board draws real pictures (complaint 3)

Today each picture is 3 to 8 straight pencil lines written by hand in the code: that's why they look like stick
figures. Three ways to fix it:

| Option | What you get | Cost |
|---|---|---|
| D-a: Image model | A real artist-style pencil sketch of anything you ask for, drawn onto the board line by line | Needs internet, a few seconds per picture; may need a key, and maybe money past the free amount |
| D-b: Big picture library | Hundreds of proper line drawings (people, animals, machines, plants, body parts…) bundled in the app with an open licence, drawn stroke by stroke | Instant and offline, but only things in the library |
| **D-c: Both (my pick)** | Library first, so it's instant; image model for anything not in it | The cost of D-a only when the library has no match |

---

## Part E: Watch her work (complaint 4)

| # | Task |
|---|---|
| E1 | A visible pointer glides to each button before she clicks it, with a soft highlight |
| E2 | Typing appears at a readable pace; apps come to the front and she waits until you can see them open |
| E3 | A one-line live caption near the notch: "Opening WhatsApp → Finding the chat → Typing → Waiting for your OK" |

Each step gets about a quarter of a second slower so you can follow it. Settings will have a "work quickly" switch.

---

## Part F: She talks like a person (complaint 6)

| # | Task |
|---|---|
| F1 | New speaking rules: short, warm, plain. No tool talk ("I used operate"), no reading lists aloud unless asked |
| F2 | A natural start ("On it.") and a natural close ("Done, it's sent." / "Anything else?"), varied, not the same every time |
| F3 | A test of 30 sample requests that fails if a reply is too long or uses robot phrases |

---

## Part G: "Everything feels glitchy" and the full audit

| # | Task |
|---|---|
| G1 | Audit every source file, folder by folder (about 32,500 lines in 130 files): bugs, slow paths, confusing behaviour. Findings go in one file, each fix with a test |
| G2 | Find why actions sometimes happen twice (a reminder added twice, deleted twice) |
| G3 | Add the rule to `CLAUDE.md`: every complaint is fixed as a family, not a single case |

The audit can't promise nothing will ever break again. It can promise every fix has a test that guards it.

---

## Part H: Finish

1. All tests, three times, with `scripts/install.sh`.
2. The real-mic test for M1 and M2.
3. I tell you to install. The install resets macOS permissions (BUG-02).
4. After you install: I check crash reports and the log, and give you a short list of things to try.

---

## Skydive and Almost Human: where Almost Human can be far better

**Where Almost Human already leads:**
- **It works when you aren't looking.** Watches, scheduled jobs, background helpers, reminders, phone calls to you.
  Skydive only works while you sit in front of it.
- **It knows you.** Memory of your preferences, and know-how it learns from tasks it has done.
- **It's yours.** Free, private, can run offline, your own name for her, your own wake word, your voice only.
- **It explains.** The board teaches with drawings while she talks.
- **Its safety lives in code.** The code, not the model, decides what needs your yes.

**Where Skydive leads today, and the task in this plan that closes each gap:**

| Skydive | Almost Human after this plan |
|---|---|
| About 17 times faster than OpenAI's old computer control (their claim) | Part A: measured targets of 3 s and 15 s |
| Always seeing, feels present | Parts B and E: clear signals, live captions, a visible pointer |
| Natural voice conversation | Part F |
| Ignores background talk | Part B: noise filter, video guard, better voice check |

**What would make Almost Human far ahead, after this plan (not in this plan):**
1. **Learn an app once.** After doing a task in a new app, she saves how and never relearns it.
2. **Hear while working.** You can say "stop" or "no, the other one" mid-task. This is a locked-mic change.
3. **Mark up the screen.** Arrows and boxes on top of any app while she explains.
4. **Morning brief and check-ins.** She starts the conversation like a real assistant would.

"100 times better" isn't something I can measure or promise. Turn times and how often she gets a task right first
time can be measured, before and after.

---

## Decisions your "start" settles

1. **The mic.** Saying "start" is your OK for M1 and M2 exactly as written above, and nothing else in the mic.
2. **Paying and posting publicly.** My default: she **asks before paying or buying anything**, and a public post counts
   as sending a message, so she asks. Say if you want otherwise.
3. **When you already said it.** If you say "delete the reminder about the dentist", she still asks "Shall I delete
   it?", as you said. Say "don't ask if I named it" if you'd rather she just does it.
4. **The board.** D-c (library plus image model) unless you pick another.
5. **Working without stopping.** For this run I fix findings without stopping to tell you each one first, and report
   them all at the end. The mic stays the exception.
6. **Optional:** a free Gemini key. If you want it, I give you the clicks before I start.
