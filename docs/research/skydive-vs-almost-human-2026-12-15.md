# Skydive (OpenAI) compared with Almost Human — report, 2026-12-15

**Source.** OpenAI's launch stream "Introducing Skydive in ChatGPT: Use your computer at the speed of thought",
streamed 2026-12-15, 23 min. I read the whole transcript (YouTube's own, auto-made). I did **not** see the pictures, only the
words. Every Skydive claim below is OpenAI's own, said by its own team on a launch stream: nothing here is independently tested.
Almost Human facts come from `docs/CAPABILITIES.md`, `docs/HANDOFF.md` and the code (Hands, Screen, Agent loop).

## 1. What Skydive is, in plain words

A mode inside the ChatGPT Mac app. You click a button, it listens, and **while you talk it sees your screen live and clicks and
types at the same time**. You steer it mid-action ("make it bigger", "faster", "no, go back").

What the stream showed:
- Played the game 2048 on spoken commands, then on its own, "as fast as you can".
- Drafted a Gmail with many fonts and underlines, **waited for a yes before sending**.
- Opened Excalidraw and **drew what the team was saying, live**.
- Found a moment in a video ("man with sunglasses on stage"), scrubbed and paused there.
- Rock-paper-scissors in Photo Booth: labelled people, kept score, took a photo when someone won.
- Drew a clock in Illustrator, a program the presenter said he had never used; it recovers from its own mistakes, can use
  unfamiliar software by "reading manuals or looking at the UI", and "is aware of the passage of time".
- A video editor with a hand injury cut and graded video in Premiere by voice only. The team's main emotional point is
  **accessibility**: "faster than the keyboard and mouse".

Their stated reasons it is fast:
- One model takes **audio and a video stream of the screen directly, together with its thinking** (no speech-to-text step,
  no screenshot-then-decide turns).
- It can tell **background conversation from commands** ("it can still hear me, it's just ignoring").

Numbers they gave: sees and clicks about **17× faster** than their old computer use (26× in "fastest" mode, over 300 clicks a
minute); a 2-hour office task in under 2 minutes (OSWorld); built on their newest model.

Safety and privacy they described:
- Old computer use was turn by turn, which gave natural stopping points for checks. Live use has none, so they built a
  **two-stage check**: a fast classifier looking inside the model flags risky actions, and a second slower reasoner reviews only
  flagged ones. They claim it is as safe or safer than the old version.
- **Video and audio are not kept and not used for training.**

How you get it: **Mac only, Pro and business-premium plans**, Windows and Europe "soon", free holiday trial for cheaper plans.
It is cloud-only and "a bit compute intensive".

## 2. Side by side

| | Skydive | Almost Human today |
|---|---|---|
| How it listens | Model hears audio directly, always on during a session | Right Shift, then Whisper turns speech to text on the Mac; one turn at a time; wake word; voice ID |
| How it sees | Continuous live video of the screen | A picture only when it decides to `look`; plus reading the app's structure (Accessibility) and finding words on screen (Vision) |
| How it acts | Clicks while you speak, can be steered mid-action | Plans steps, runs them (click by words, fill, menu, scroll, keys), then answers. Default 12 steps / 90 s per request |
| Speed | 17×–26× faster than OpenAI's old version | **Not measured.** Each step is a cloud-brain round trip |
| Background talk | Model judges it | Voice ID + a "talking in the room" filter; a video playing nearby was once heard as a command (open item in HANDOFF) |
| Unfamiliar apps | Claims to learn by reading UI and manuals | Works on what Accessibility exposes; canvas apps (drawing, video) are untested and likely weak |
| Draws on your screen | Yes, anywhere | A ring that points at things; separate pencil board and cards. Not marks on top of your own apps |
| Risky actions | Waits for a yes (email, payment) + safety probe | Asks for delete, overwrite, send, pay; never touches password apps; code decides, not the model |
| Cost | Paid plan | Free brains or your own key; works with a model on the Mac, offline |
| Privacy | Screen video goes to OpenAI, "not kept" | Ears and voice run on the Mac; your choice of brain; no telemetry, no accounts; open source |
| Beyond the screen | Only "use the computer" | Memory, reminders, lists, morning briefing, **watches** (mail, web, apps), **phone calls to you**, scheduled jobs, notes, focus mode, skill files, helpers, 20+ app connections |
| Looks and name | One product voice | Your name, wake word, pronouns, voice, looks |

## 3. The honest reading

**Where Skydive is clearly ahead** (these are what people will compare):
1. **Speed and "feel".** One continuous loop versus our step-by-step loop. This is the whole story of the launch.
2. **Steering while it works.** You can say "faster" and it changes course. Ours finishes its plan first. Our talk-over
   exists, but it is the locked mic part, and BUGS notes the first words are lost when you talk over her.
3. **Not needing to be told "look".** It always sees.
4. **Creative and canvas apps** (Illustrator, Premiere) and games. Ours depends on what the app lets Accessibility read.
5. **The accessibility story.** A powerful, human reason to exist. Almost Human has hands-free voice but has never been
   presented or tested as that.
6. **A published safety design.**

**Where Almost Human is ahead or different** (Skydive does not show any of this):
1. **It lives with you, not just on your screen.** Memory, watches, calling your phone, scheduled jobs. Skydive is a tool
   you start; Almost Human keeps working when you are away.
2. **Free, private, yours.** Own key or free brains, ears and voice on the Mac, offline mode, open source, no account.
3. **Your assistant's identity:** a name, a wake word, a personality, a voice that only obeys you.
4. **Many accepted doors beyond the screen:** Mail, Calendar, WhatsApp, Slack, files, MCP connections.
5. **Deterministic safety:** code, not the model, decides what needs a yes.

## 4. What to take from it, for "something new"

Ranked by fit. Mic, Right Shift and the coordinator are **locked**: anything marked 🔒 needs your OK in words first.

1. **Faster hands, measured first.** Time one real task today (open app, click three things, type). Then cut the round trips:
   send several steps in one go, take fewer pictures, keep the app's structure between steps. Does not touch the mic.
2. **"Learns an app once, never forgets."** Skydive learns fresh every time. We already have skill files: after a first
   guided try in an unfamiliar app (say a drawing or video app), save what worked as a skill. This is something Skydive does not
   claim and fits our memory. Does not touch the mic.
3. **Mark up the screen while she talks:** extend the point ring to arrows, underlines and boxes on top of any app. Closest to
   the "draws what we talk about" demo. Does not touch the mic.
4. 🔒 **Steer mid-action** ("faster", "stop", "no, back"): lets a running plan listen. Needs the mic/talk-over code, so
   it needs your OK first.
5. **A "hands-free for tired hands" mode** and a page/video for people with RSI or other limits: a story and some
   settings, little new code. Strong reason for people to choose Almost Human.
6. **A short safety page** like theirs: what asks, what never happens, what stays on your Mac.

**My suggestion:** 1 then 2, because they give the most visible gain without risking the locked mic.

## 5. Things I could not tell from the video
- Real latency, accuracy and failure rate: only OpenAI's own numbers.
- Whether Skydive works well for a normal person on a normal Mac, or only in rehearsed demos.
- Price after the holiday trial.
- How Almost Human actually compares in speed: **must be measured**, I have not.

## 6. State of the project when this was written
Milestone: M5 "show and talk", latest install 2026-12-15 night (commit `0635cf9`), owner still to try it by voice.
`scripts/check-mic-lock.sh` says the locked file `Audio/Transcriber.swift` differs from the tag. This matches the recorded
2026-12-15 move (the half-downloaded voice model fix), so I did not touch it.
Nothing was changed in the app for this report.

---

## 7. How Skydive listens, and how Almost Human listens (added the same evening)

**Sources.** The launch video (words only) and OpenAI's own engineering post "How we built a realtime system for responsive voice AI in
six months" (3 Aug 2026, https://openai.com/index/continuous-voice-interaction-with-gpt-live/) about their voice system **GPT-Live**.
The post says that system now powers ChatGPT's new "control your computer" ability. The word "Skydive" is not on that page, so
that link is my reading, not their statement. OpenAI has not published how it ignores background talk.

### Skydive / GPT-Live
- **No turn detector, no separate speech-to-text.** Audio streams into the model all the time. The model is "full-duplex": it
  listens and speaks at the same time and decides itself when to talk or stay quiet. Older systems guessed the end of your
  sentence from silence; a pause or a noise could cut you off or make it wait too long.
- **Background talk is judged by the model, by meaning.** In the video they say it "can tell what background conversation means",
  keeps hearing but ignores it, and knows the talk is still about the current task. OpenAI's launch notes also say it is more robust to
  traffic and nearby conversation. Nothing published says it matches *whose voice* it is. Not known.
- **Hearing and doing run together:** video of the screen and the audio arrive interleaved with the thinking, so it can act while
  you speak. Deep reasoning and tools run on a separate side path so they never stall the voice.
- Audio and video are not kept and not used for training (their claim).

### Almost Human (read from the code; the mic files are locked, nothing changed)
1. **Opening and closing the mic:** Right Shift (or the wake name) opens it. The end of your sentence is found from loudness
   (`SilenceDetector`): speech must stand about 2.5× above this room's quietest moment, and about 1 s of quiet ends it. It adapts to the
   room and the mic volume. Apple's voice cleanup is on the mic; one listen lasts 20 s at most.
2. **Hearing:** WhisperKit turns the speech into text on the Mac (the Neural Engine). Nothing is sent to a cloud for this.
3. **Whose voice:** optional **Voice ID** (speaker embeddings, FluidAudio) answers only the owner; close calls get a second look.
4. **Room talk by meaning (the same idea as Skydive):** the brain is told a TV or other people may be heard; if the words do not make
   sense as something said to her it answers only `[not for me]`, which is thrown away, nothing said, nothing remembered
   (`Overheard.swift`, `AgentBrain.swift`).
5. **Talking over her:** while she speaks (and now while she thinks) a second echo-cancelled mic listens for you.

### The honest comparison
- **Almost Human has two layers (voice, then meaning); Skydive is known to have one (meaning, inside the model).** Voice ID is something
  OpenAI has not shown. It is also on-device.
- **Skydive hears while it works; Almost Human hears, then works.** Hers is a chain: ears → text → brain → tools → voice. A new
  sentence during a long task is the "talk over" path, which is locked, and BUGS notes the first words are lost then.
- **Known weak spots of ours:** a video as loud as you cannot be told from you; a video once played near the Mac was taken as an
  order (HANDOFF "open items"); 20 s listen limit; loud steady noise (open in ROADMAP: "steady-noise voice rejections").
- **What would close the gap** (all touch the locked mic, so each needs the owner's OK in words first): keep the ears open while
  tools run so "faster" or "stop" lands at once; keep the first words when she is talked over; a quick "is this for me" check on the
  text before the big brain runs (to save time on room noise).

## 8. Faster hands — what was found and changed (2026-12-15)
- **Evidence (activity log):** the hands themselves are quick: `look` about 0.1 s, `inspect` 0.2 s, `operate` about 1.2 s on average.
  Between two steps the wait is the brain's round trip, about 2–5 s each. The log holds too few real hands tasks for a full
  benchmark, and this shell may not use Accessibility (`AXIsProcessTrusted` false), so a real window read could not be timed here.
- **Cause found in the code:** `operate` walked the app's whole window (up to 3000 elements, up to 3 s) **before every step**, even
  for steps that never look at a control: a key, typing, scrolling, waiting, a click at a spot.
- **Change:** `StepRunner` now walks the window only for `click_text`, `fill` and `choose` (and the rare Open-window case). Same
  results, same safety checks. Test `stepsThatNeedNoControlsDontWalkTheWindow` fails on the old code (6 walks for 5 simple steps)
  and passes now (1, the closing "Now showing" read).
- **Not done / next:** the brain round trip is the bigger cost; ideas: a cheaper, faster brain for hands-only turns, telling the brain
  to batch whole tasks into one `operate` call (it already says so), and measuring on the Mac with real apps once the owner tries it.
