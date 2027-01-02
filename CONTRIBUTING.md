# Contributing to PackLog

Thanks for wanting to help! Bug reports, ideas and pull requests are all
welcome. This page explains how to get the app running and what a good pull
request looks like.

## Before you start

- **Small fixes** (a typo, a translation, an obvious bug): open a pull request
  directly.
- **Anything bigger** (a new feature, a database change, a new dependency):
  [open an issue](https://github.com/davidetarsi/PackLog/issues/new/choose)
  first, so we can agree on the idea before you spend time on it.
- Issues labelled
  [`good first issue`](https://github.com/davidetarsi/PackLog/labels/good%20first%20issue)
  are a good place to start.

## Running the app

You need Flutter **3.38.5** (the version used in CI) with Android tooling.

```bash
git clone https://github.com/davidetarsi/PackLog.git
cd PackLog
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

### Backend

PackLog syncs through [Supabase](https://supabase.com) and signs users in with
Google, so the app needs a Supabase project of your own. The maintainer's keys
are not shared.

The simplest path is a free project on supabase.com. Running Supabase locally
works too, with a few extra steps noted below.

1. **Database.** Apply the schema in `supabase/migrations` with the
   [Supabase CLI](https://supabase.com/docs/guides/cli):
   `supabase link` then `supabase db push` for a hosted project, or
   `supabase start` then `supabase db reset` for a local one (needs Docker).
   From the Android emulator a local API is at `http://10.0.2.2:54321`.
2. **Google sign-in.** In Google Cloud create an OAuth client of type
   *Web application*, plus an *Android* client for
   `com.davidetarsi.packlog.dev` with the SHA-1 of your debug key
   (`cd android && ./gradlew signingReport`). Then enable the Google provider
   with the Web client: from the dashboard on a hosted project, or with an
   `[auth.external.google]` section in `supabase/config.toml` locally
   (with `skip_nonce_check = true`, required for local Google sign-in).
3. **Edge functions** (optional). The AI scan, weather, place search and
   packing suggestions call them. They need these secrets:
   `ANTHROPIC_API_KEY`, `OPENAI_KEY`, `GEOAPIFY_KEY`, `OPEN_METEO_API_KEY`,
   `TYPESAFE_API_KEY`. Put them in `supabase/functions/.env` (ignored by git)
   and run `supabase functions serve`, or set them with `supabase secrets set`
   and `supabase functions deploy` on a hosted project. Without them the
   features that call those functions don't work.

### Keys

Copy the example file and fill in your values. `dart_defines.json` is ignored
by git.

```bash
cp dart_defines.example.json dart_defines.json
flutter run --flavor dev -t lib/main_dev.dart --dart-define-from-file=dart_defines.json
```

In the `dev` flavor only `SUPABASE_URL`, `SUPABASE_ANON_KEY` and
`GOOGLE_WEB_CLIENT_ID` matter. Sentry, Amplitude and tgram-analytics keys can
stay missing: the app logs a warning and starts anyway. VS Code users can use
`.vscode/launch.json.example` instead.

## Checks

Before opening a pull request, run what CI runs:

```bash
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
```

Generated files (`*.g.dart`, `*.freezed.dart`) are ignored by git: don't
commit them.

## How the code is organised

The code is feature-first: each folder in `lib/features/` holds one feature.
The full rules are in
[`cursor/rules/ARCHITECTURE_RULES.md`](cursor/rules/ARCHITECTURE_RULES.md);
the essentials:

- Widgets talk to providers, providers to repositories, repositories to DAOs.
  The UI never accesses the database directly.
- One Riverpod provider per model, with code generation (`@riverpod`).
- Models are Freezed classes; enums are real enums, not strings.
- Drift tables live in `lib/core/database/tables/`, DAOs in
  `lib/core/database/daos/`. A schema change needs a new `schemaVersion` and a
  migration.
- Trips store immutable snapshots of items (`TripItem`): never turn them into
  references to the original item.
- Every user-facing text goes in both `assets/translations/it-IT.json` and
  `assets/translations/en-US.json`.
- Never commit secrets or signing keys.

## Branches and pull requests

1. Fork the repository and create a branch from **`develop`**, named after the
   change: `fix/short-description`, `feat/short-description`,
   `docs/short-description`.
2. Write commits in the
   [Conventional Commits](https://www.conventionalcommits.org) style:
   `fix(trips): …`, `feat(items): …`. English or Italian are both fine.
3. Open the pull request against **`develop`**, never `main`: `main` only
   receives releases from `develop`.
4. Fill in the pull request template. Add screenshots when the UI changes.
5. CI runs the checks on every pull request. The maintainer reviews it, may
   ask for changes, and merges it when it is ready.

### Releases (maintainer)

A release is a pull request from `develop` to `main` with exactly one label:
`version:major`, `version:minor` or `version:patch`. A workflow bumps
`pubspec.yaml` on `develop` from the label, and CI checks it. The release
must also bring new Play Store notes in `distribution/whatsnew/`
(`whatsnew-it-IT` and `whatsnew-en-US`): CI fails if either is empty or the
same as on `main`.

GitHub reads the message of the last commit on `develop`, title **and**
description, also for pull request workflows: if it contains `[skip ci]`,
no check and no bump runs on the release, and merging it fails because the
version tag already exists. Before opening a release, make sure the last
commit on `develop` does not contain it (squash merges copy the pull request
description into the message).

## License

By submitting a contribution you agree that it is released under the
[Mozilla Public License 2.0](LICENSE), the same license as the project.

The name **PackLog** and its logo are not covered by the license.

## Code of conduct

Everyone taking part in this project follows the
[Code of Conduct](CODE_OF_CONDUCT.md).
