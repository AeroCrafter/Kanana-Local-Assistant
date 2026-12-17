# Dubu AI · A Korean assistant that runs on your iPhone

[한국어](README.md) · **Powered by Kanana** · iOS 17+ · SwiftUI · [MIT app code](LICENSE) · [Model license](weights/LICENSE)

Dubu helps you turn a casual Korean message into a polite reply, pick out the important lines in a notice, and compare prices per item including delivery fees. The interface is in Korean. After setup, these three tools run on the phone without an AI service, API key, or connected Mac.

[Try a Korean test case](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues/1) · [First contribution · VoiceOver](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues/2) · [Number-preservation tests](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues/3)

[![Watch a 30-second demo on an iPhone 12 Pro](media/preview.jpg)](media/DubuAI-30s.mp4)

[Watch the demo](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/raw/main/media/DubuAI-30s.mp4) · [Download build 30 source](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/archive/refs/tags/v1.0.30.zip) · [Release and weights](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/tag/v1.0.30)

## Try it

This is a development build. You need a Mac with Xcode, an Apple account, and an iPhone running iOS 17 or later. The Xcode project is included. If you are upgrading, keep your signing team, app and extension IDs, and shared keychain group to preserve access to existing data. Do not delete the installed app.

1. Unzip the source and open `iOS/KananaRelayT7.xcodeproj`. Sign in under Xcode → Settings → Accounts.
2. Select the project, go to Build Settings → All and set `DUBU_APP_ID` to a unique reverse-domain ID for Debug and Release. The extension and shared keychain group inherit this ID. For a previous custom group, retain the old suffix in `DUBU_INBOX_ID`.
3. In Signing & Capabilities, select the same Team for KananaRelayT7 and KananaShare with automatic signing. Connect and unlock the phone, select the KananaRelayT7 scheme and your device, and press Run. Follow any trust or Developer Mode prompts. [Apple explains device installation](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device) and [free signing limits](https://developer.apple.com/support/compare-memberships/).
4. Open **설정** (Settings) → **8비트 모델 받기** (Download 8-bit model). Keep the app open and allow about 3 GB of free space for download and installation. The 1.37 GB model comes from GitHub. Alternatively, import the [original ZIP](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/download/v1.0.30/Kanana-DubuAI-Q8.zip) or the extracted .q8 file with **ZIP 또는 가중치 파일 열기**. The app checks the file size and SHA-256 before replacing a model.
5. Open **답장 다듬기** (Rewrite a reply) → **예시 넣기** (Use example) → **답장 만들기** (Draft). Look for **직접 생성 · 8비트** under the output. Review the draft before copying it. Dubu does not send it for you.

For example, try “오늘 회의에 10분 늦을 것 같아. 미안해.” In our demo, Dubu rewrote this as “오늘 회의에 10분 늦을 것 같습니다. 죄송합니다.” The time and apology are preserved, and the tone is more formal.

## What runs locally?

| Tool | How it works |
|---|---|
| 답장 다듬기 · Reply | Kanana-2-o-1.3B with 8-bit weights. Check dates, amounts, recipients and commitments before use. |
| 공지 세 줄 요약 · Notice | Apple Vision reads an image. The app selects up to three original sentences from text. |
| 묶음 가격 비교 · Price | Enter pack price, count and shipping for two equally sized products. The app calculates unit costs. |

The last two tools work without model weights. Search, weather, cloud-hosted files and opening external services can require a network. Optional Omni and advanced tool features require [separate BF16 files](README.md#전체-패키지-복원). The Q8 file is specific to Dubu.

## Measurements on one iPhone 12 Pro

The edited demo shows a 1.5-second reply in build 30. With the model prepared, the median of ten short replies in the 8-bit-only run was 1.16 seconds. The comparison below uses a separate wireless run in build 29.

| Ten Korean rewrites | BF16 | 8-bit | 4-bit |
|---|---:|---:|---:|
| Median generation time | 3.69 s | 1.19 s | 1.03 s |
| Passed format checks within 5 seconds | 9/10 | 10/10 | 8/10 |
| Exact match to BF16 | Reference | 10/10 | 2/10 |
| Estimated whole-device battery use | 0.662 pp | 0.279 pp | 0.199 pp |

The 8-bit outputs also matched BF16 on three short chat prompts. Two 4-bit drafts kept the informal tone. These are repeated development examples, not a blind language benchmark. Power Profiler estimates include the screen and network activity. Model preparation is excluded. Results vary by device, load and prompt. [Read the methodology and per-prompt records](benchmarks/iphone12pro/).

## Help test Korean on-device inference

[Report a reproducible issue](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues/new) with your device model, iOS version, build, precision, expected behavior, and a **fictional** prompt. We are especially interested in changes to dates, numbers, negation or who promised to do what. No code is required. Please omit private messages, screenshots containing personal details, credentials and signing files.

For a code contribution, see [open issues](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues) and [contribution guidelines](CONTRIBUTING.md). Run Q8SetupUI/testSettingsEntry in the simulator. After installing Q8, run DubuUI/testThree and include the results in your pull request.

## License

Dubu is an independent project. The original app code, tests and build settings are [MIT licensed](LICENSE). The weights, derivatives, tokenizer and model resources are governed separately by the [Kanana Open License Agreement](weights/LICENSE). Follow the prohibited-use policy in section 2.2 and pass those obligations on to recipients when redistributing. Review sections 3 and 4 before distributing or offering commercial services. The code license excludes artwork and video. See the [model card](MODEL_CARD.md) and [notice](Notice).
