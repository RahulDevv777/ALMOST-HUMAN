# Third-party notices

Almost Human's own code is original work, released under the MIT licence (see `LICENSE`). It uses the open-source
components below. Each keeps its own licence and copyright, and none of their code is copied into this repository:
they are fetched by the Swift Package Manager at build time, or downloaded on first use.

| Component | Used for | Licence | Where from |
|---|---|---|---|
| WhisperKit (argmax-oss-swift) | Turning speech into text on the Mac | MIT, © argmax, inc. | github.com/argmaxinc/argmax-oss-swift |
| FluidAudio | Running Almost Human's voice on the Neural Engine | Apache 2.0 | github.com/FluidInference/FluidAudio |
| swift-argument-parser | Command-line options (pulled in by the above) | Apache 2.0, © Apple Inc. | github.com/apple/swift-argument-parser |
| Whisper speech models | Speech recognition (downloaded on first use) | MIT, © OpenAI | via WhisperKit |
| Kokoro-82M voice model | Almost Human's voice (downloaded on first use) | Apache 2.0 | via FluidAudio |
| Linphone SDK | Phone calls (optional, separate program) | AGPL v3, © Belledonne Communications | download.linphone.org, fetched by `phone-helper/fetch-sdk.sh` |

## About the phone helper

Phone calls run in a separate program, `phone-helper/`, which is the only part that contains Linphone. It is licensed
AGPL v3 (see `phone-helper/LICENSE`) and its full source is in this repository. Almost Human itself does not link or include it:
it starts the helper and talks to it with lines of JSON. The helper is off unless you install it.

## Outside services

Almost Human can talk to services you choose and sign in to yourself (for example Google AI Studio, NVIDIA, OpenAI-style
providers and MCP connections). Their names are used only to say what they are. Almost Human is not affiliated with or endorsed
by any of them. Their logos on the Connections screen belong to their owners; they are not stored in this repository but
fetched from Google when the screen is opened. Your keys stay in the Mac Keychain.
