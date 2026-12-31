# `apps/mobile` — Sirius (Expo / React Native)

The Lesswhelmed mobile app captures URLs, notes, images, and voice memos. See the [architecture guide](../../docs/architecture.md) for how captures become posts. The app uses Expo, React Native, and Expo Router; see [`package.json`](./package.json) for installed version constraints.

## Routes and AI features

See the [mobile route map](./docs/ROUTES.md) for tabs, screens, and deep links. For which AI features run on the server or on-device, see the [LLM source of truth](../../docs/llm/LLM-SOURCE-OF-TRUTH.md).

## Develop

Use the [development runbook](../../docs/development.md#run-locally) for first-time setup, simulator selection, and the commands for running with or without mobile. If Xcode builds the app but it crashes on launch, see [iOS 27.3 launch crash](../../docs/development.md#ios-273-launch-crash).

Expo prebuild generates `ios/` and `android/`. Both are gitignored; make lasting native changes in tracked configuration or plugins rather than editing generated projects.

## Release builds (EAS)

Cloud builds via EAS (`eas.json`). Three profiles/channels: `development` (dev client,
localhost), `preview` (internal, `lesswhelmed.com`), `production` (store). Every `build:*`
script runs `verify:native-ai` first. Root one-liners:

```sh
bun run mobile:build:ios | :android | :all     # eas build --profile production
bun run mobile:build:preview                   # eas build --profile preview
bun run mobile:build:dev                        # eas build --profile development
bun run mobile:submit:ios | :android           # eas submit  --profile production
```

EAS `requireCommit: true` → build from a clean, committed tree. `runtimeVersion.policy:
"fingerprint"` → OTA updates only reach builds with a matching native fingerprint.
