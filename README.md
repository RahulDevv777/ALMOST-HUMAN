<div align="center">

# Almost Human

**A voice assistant that lives on your Mac.**
Tap **Right Shift**, say what you need, and Almost Human does it, then tells you out loud.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-blue)
![No telemetry](https://img.shields.io/badge/telemetry-none-2ea44f)

[Download](../../releases/latest) · [Build from source](#build-from-source) · [Report a bug](../../issues)

</div>

---

## What it does

| | |
|---|---|
| **Talk, don't type** | Tap Right Shift or say "Hey" and the name you gave it. Cut in any time while it speaks. |
| **Use your apps** | Music, Messages, Calendar, Reminders, Mail, Safari and more. |
| **See and point** | Reads your screen and circles what you ask about. |
| **Work in the background** | Research, tidy a folder, draft a document. It asks before anything risky. |
| **Keep an eye on things** | "Keep an eye on my mail from Priya and call me", or a web page, or a signed-in site. It checks for days, calls you when it happens, and takes it forward. |
| **Connect services** | Swiggy, Notion, Gmail, Slack and many more, from one screen. Shopping and payment services are look-up only. |
| **Call you** | Optional: it rings your phone to tell you a result and talk it through. |
| **Any brain** | Use your own key from Google, NVIDIA, Groq, OpenAI, Anthropic, OpenRouter, Mistral, xAI, DeepSeek, Together AI, Cerebras or any OpenAI-style service. It picks a model that works; you can change it. |
| **Yours to name** | Choose its name, how it is referred to (she, he or they) and its voice. The name you choose is also the wake word. |
| **Only your voice** | Teach it your voice once and it ignores the TV and other people. |
| **Online or offline** | Switch between a cloud model and a model on your Mac, with one switch or by voice. |

## Private and safe by design

- Its voice and your speech recognition run **on your Mac**.
- It **asks first** before sending email, deleting, paying, writing over a file, or running risky commands and clicks.
  Messages by iMessage, SMS, WhatsApp and Slack send when you ask.
- Your keys live in the **Mac Keychain**, never in files or in this repo.
- **No telemetry.** No Almost Human account and no Almost Human server.
- **What leaves your Mac:** what you say (as text), and screen pictures or files when a task needs them, go to the AI
  service you choose. Use a local model to keep that on the Mac. The Connections screen fetches service logos from Google.

## Install

1. Download `Almost-Human.dmg` from the [latest release](../../releases/latest) and open it.
2. Drag **Almost Human** into Applications.
3. It is not notarised by Apple, so macOS blocks the first open. Go to **System Settings > Privacy & Security**, scroll
   down and choose **Open Anyway**.
4. Allow the permissions macOS asks for: Microphone, Speech Recognition, and the apps you want it to use.
5. The setup guide asks for a name, a voice and one AI key. Later, keys and brains are in **Settings > Brain**.

**Requirements:** macOS 14 or later, a Mac with Apple Silicon, a microphone.

## First open

The dashboard walks you through setup: what it can do, naming your assistant, adding an AI key, the macOS
permissions, connecting services, and how to talk to it. Open it again any time from **Setup guide** in the sidebar.

## Build from source

The app is signed with your own certificate, so macOS keeps its permissions between builds. Make one once: open
**Keychain Access**, then **Certificate Assistant > Create a Certificate**, name it `Almost Human Dev`, type
**Code Signing**.

```bash
git clone https://github.com/RahulDevv777/ALMOST-HUMAN.git
cd ALMOST-HUMAN
swift test
scripts/build-app.sh release
open "build/Almost Human.app"
```

Needs the Swift 6 toolchain (Xcode 16 or later).

## Project layout

| Folder | What is in it |
|---|---|
| `Sources/AlmostHumanCore` | The brain: memory, safety rules, tools, model clients (no UI) |
| `Sources/AlmostHumanMac` | Mac integrations: speech, calendar, contacts, messages, phone line |
| `Sources/AlmostHuman` | The app: orb, dashboard, menu bar |
| `phone-helper` | Optional phone engine, a separate program (AGPL v3) |
| `Tests` | Unit tests for all of the above |
| `docs` | What Almost Human can do |

## Phone calls (optional)

Almost Human can ring your phone over a free internet phone line. It is off by default and needs the separate helper in
`phone-helper/`, which contains Linphone and is licensed AGPL v3. Almost Human itself does not include or link it. Install it
with `scripts/install-phone.sh`.

## Contributing

Use made-up names and numbers in tests and docs, never real ones, and run
`scripts/check-public.py` before you push.

## Licence

Almost Human is released under the [MIT licence](LICENSE). The libraries and models it uses keep their own licences; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
