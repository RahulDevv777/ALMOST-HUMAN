# Almost Human — everything it can do (living record)

**Purpose.** One place that lists every capability from day one to today, so any later work (the website, the README,
the app's own help) is written from the whole product and not from one session. **Read this before writing any website
copy. Update it whenever a feature ships or changes.** Sources: `docs/PRD.md`, `ROADMAP.md`, `docs/HANDOFF.md`,
`docs/verification/*`, `BUGS.md`, `docs/design/specs/*`.

Status words: **accepted** = the owner tried it on their Mac and said it works. **built** = in the app, not yet tried by
the owner. Do not claim more than the status says.

## 1. The core loop (accepted, locked)
- Tap **Right Shift**: the orb appears, the mic turns on. Talk; short pauses do not cut you off. Stop talking: it thinks,
  does the work, answers out loud, and listens again. As many turns as you like. Tap Right Shift again to turn it off.
- Say "Hey" and the assistant's name to wake it (the wake word is whatever name the owner chose).
- Cut in while it is speaking (a second, echo-cancelled mic is on only while it speaks; a setting turns it off).
- Every request ends with a spoken answer, even "I couldn't do that, because…". No request runs over 90 seconds.
- Speech-to-text (WhisperKit) and the voice (Kokoro) run **on the Mac**. Notch pill and orb show the state.

## 2. Voice, name and identity
- **Name it anything.** The name is also the wake word (one or several words). Asked at first start.
- **Pronouns:** she, he or they, separate from the voice.
- **Voices (on device):** seven feminine and four masculine Kokoro voices; hear before choosing. (Butler/Commander looks were removed.)
- **Voice ID (accepted):** teach it your voice once (eight short sentences); it ignores the TV, other people and, mostly,
  videos. Close calls get a second, more patient look. Typed text counts as the owner's words.
- **Online or offline brain (accepted):** cloud model or a model on the Mac (Ollama), by a switch on the dashboard, in
  Settings → Brains, or by voice ("switch to your local brain / back to online"). The local one is also the last backup.

## 3. Brains
- Free cloud models (NVIDIA, Google AI Studio) or any OpenAI-style service with the owner's own key; backups if one stalls.
- Keys live in the Mac Keychain, never in files or the repo.

## 4. See and use the Mac
- **See:** look at the screen, read any app's window, read a page. Needs Screen Recording. (accepted)
- **Open:** apps, files, folders, links, play music or a video. (accepted)
- **Hands (M2, accepted):** list windows, click by visible words, fill fields, menus, scroll, keys, type. Risky clicks ask first.
- **Point and circle (accepted):** draws a ring on the thing you asked about.
- **Take over the screen** now or at a set time (screen helper, accepted).

## 5. Work with the owner's apps (M3, accepted)
- Files (read, write, move, find), shell commands (risky ones ask), web search and reading pages.
- Calendar, Reminders, Contacts, Notes, Mail, Messages, WhatsApp, Slack.
- Sending by iMessage/SMS/WhatsApp/Slack just does it (with a 5-second pause and warning on scheduled messages).
  **Email, deleting, paying/buying, overwriting a file and risky commands always ask first.**
- Never touches password apps, `.env` files, passwords, keys or backup codes.

## 6. Memory and doing things on its own (M4)
- **Remembers** told facts, and forgets on request (accepted). Learns shortcuts by itself and can be taught by voice (accepted).
- Lists and reminders with snooze (accepted); morning briefing, Gmail and Apple Mail apart (accepted).
- Second-brain **notes folder** and pending notes with a 9 pm spoken reminder (accepted).
- **Scheduled jobs** and scheduled messages (accepted).
- **Background helpers (accepted):** researcher, organizer (tidies a folder, asks Yes/No), maker (drafts a document).
- **Focus mode (accepted):** timer, nudges, distractions added by voice.
- **Skill files (accepted):** teach it a skill as a folder of files.
- Long-conversation tidy-up (accepted).

## 7. Show and teach
- **Drawn cards (accepted):** tables, timelines, parts, sums; bars not yet seen drawing.
- **Ink board (built, checked on screen):** a pencil drawing board with eight kinds (flow, cycle, tree, compare, sequence,
  roadmap, code, scene); pages follow its voice; captions; Tutor mode (Caveman, Intermediate, Pro).
- Orb with eyes that follow the pointer, expressions, soft aura and a row of dots while it speaks or thinks.

## 8. Watches — "keep an eye on X" (accepted)
- **Kinds:** mail (by sender), web page, signed-in page read in a background Safari tab, any Mac app's window (read in the
  background through Accessibility, never opened).
- Modes: once, every, when, new-only. Any timing from 5 seconds. Calls or tells on the Mac, as asked.
- Asks "keep going?", pauses after missed calls, sign-in help ladder. Activity log keeps counts, never words.

## 9. Phone calls (accepted, optional, off by default)
- Rings the owner's phone to tell a result and talk it through; the owner can ring it. Free internet phone line (SIP),
  separate helper program (AGPL). Only the owner's own line, 10 minutes max, caps per hour.

## 10. Connections (MCP)
- Hugging Face, Airtable, Supabase, Intercom with a key; browser sign-in for Netlify, Dropbox, Sentry, Canva, Cloudflare,
  Notion, Vercel; Jira/Confluence, Asana, Google Drive, Slack with the owner's own app; any MCP address of your own.
  (Early ones accepted; later ones not tried live.)
- Food ordering rules exist (`SwiggyRules`): it never pays; the only payment step is showing a UPI QR after a yes.

## 11. The dashboard and the app
- Mac window: Home, Activity, Brains, Voice, Connections, You, Permissions, Phone; menu-bar menu; orb overlay with type bar.
- Online/Offline switch, brain line, voice ID setup, a seven-step setup guide on first open (what it does, name,
  key, permissions, connections, how to talk), opened again from "Setup guide" in the sidebar (built, not yet tried by a new user).

## 12. Safety rules (never change without the owner)
- Model output is a suggestion; deterministic code decides. Asks before sending email, deleting, paying, overwriting.
- Never enters passwords or credentials, never solves CAPTCHAs, never pays, never presses final booking buttons.
- No telemetry, no accounts. Public repo: no personal data and no made-up names or numbers.

## 13. How it grew (from the git and bug history)
- 2 Dec: core, tools, safety gate, free brains, the locked mic, Right Shift, orb, open/look. 2–3 Dec: hands, work apps.
- 3 Dec: memory, lists, reminders, briefing, notes, shortcuts, scheduled jobs and messages.
- 4 Dec: background helpers, talk over, research spoken back. 5 Dec: focus mode, skill files, point and circle, drawn cards, orb looks.
- 6 Dec: MCP connections and sign-in apps. 7 Dec: dashboard, new orb, overlay, first website.
- 9 Dec: phone calls. 10–11 Dec: watches (mail, web, signed-in, apps), Ink board, new dashboard, local brain and switch, voice ID.
- 12 Dec: rebrand to Almost Human; name, pronoun and voice chosen by the user.
