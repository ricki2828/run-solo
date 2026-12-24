---
name: verify
description: How to prove a change to Run Supreme (this repo) really works. Use before saying a change is done, before opening or updating a pull request, and when reviewing somebody else's change here. Covers which checks run on the arm64 Linux dev host, which only GitHub can run, reading the screen pictures (goldens), and what only a phone can show.
---

# Prove a change here

This repository is **public**: no real runs, names, server addresses, keys or private links in code, tests, pictures, commit
messages or pull requests. Commands marked "ran" were run on 24 Dec 2026 on main `1bace58`.
Most of the proof comes from GitHub. The dev host (arm64 Linux, shared, no Android SDK) covers the parts below.

## 1. On the dev host

Check free memory first (`free -m`, "available" above 2500 MB) and run one heavy thing at a time. A Dart SDK of the version that
the pinned Flutter carries is enough; call it `$DART`. Set `TMPDIR` and `PUB_CACHE` to a disk with room.

| What changed | Command | Good result |
|---|---|---|
| Laps, metrics, verdicts, plans (`packages/run_engine`) | `cd packages/run_engine && $DART pub get && $DART test -r compact` | ran: 1,813 pass, 40 s |
| Any Dart file | `$DART format --output=none --set-exit-if-changed <files>` | ran: "0 changed" |
| Event names in the app | `python3 tools/check_event_names.py` | ran: "event names: ok" |
| Run-file examples shared by Kotlin and Dart | `diff -r android/core-jvm/src/test/fixtures/contract packages/run_engine/test/fixtures/contract` | ran: no output |
| Server (`companion-server`) | from that folder, in its own Python environment: `python -m pytest -p no:cacheprovider -o addopts= -q tests/test_<area>.py` | ran on `test_facts.py` and `test_timeutil.py`: 38 pass |

- The engine tests read `assets/plans`. In a partial checkout without that folder, 5 tests in `plan_templates_test.dart` fail. That is
  the checkout, not the code.
- `dart format` warns that it cannot find `flutter_lints`. Harmless.
- Format before you push: it is one of the first steps on GitHub, and a failure there skips the checks behind it.
- The full server suite takes over 25 minutes here and about 9 on GitHub. Here, run the files that touch what you changed.
- Do not try to build the Android app here. `flutter analyze` and `flutter test` often get killed for memory: GitHub is the gate.
- Once per change: break your code on purpose and see your test fail.

## 2. On GitHub

Push a **draft** pull request. Read every line of `gh pr checks <number>`; an exit code is not a result.

| You touched | What runs |
|---|---|
| App, engine, Android | `ci`: analyse, packages, app tests in three parts (unit-1, unit-2, golden), Kotlin core, debug APK, brand and map checks |
| `companion-server/`, `coach/`, brand or font files, their `.md` too | `companion-server`: all server tests and card pictures. Outside `companion-server/`, code (not `.md`) also runs `ci` |
| Only `docs/`, or `*.md` elsewhere | nothing |
| Emulators, all replays, release build | only with the label `full-ci`. Without it they show "skipped", which is **not** a pass |

- A change to the server's answers that only touches `companion-server/` never runs the app's own reading tests
  (`test/overlay_server_v2_fixture_test.dart`). Touch that test too when the format changes.
- In a red job, later steps may never have run. Search the log for your test's name: not there means not tested.
- A new run-file field needs a new schema number, a guard for old readers and both the Kotlin and the Dart side.

## 3. Look at the screens

Pictures ("goldens") are only right when GitHub draws them. A new or changed one fails once **by design**; the new pictures are
published as release `goldens-pr-<number>`:

    gh release download goldens-pr-<number> -p goldens.zip -D <empty folder>

1. The release text names a CI run number: it must be the latest `ci` run of your branch (`gh run list --workflow ci.yml --branch <branch>`). The
   commit it names is GitHub's test merge, not yours. Releases are deleted after a few days.
2. Open every changed picture beside the old one, also the large-text versions. Green only means "same as what you committed".
3. A picture that changed where your feature does not show is a fault, not an update to accept.
4. Copy the good ones into `test/golden/goldens`, commit, and the next run must be green. Shared parts (`packages/supreme_kit`) use
   release `kit-goldens-pr-<number>` and `packages/supreme_kit/test/goldens`.

Look and colours: `DESIGN.md`. Colour carries data here (zones, run types), so a colour change is a meaning change.

## 4. What none of this shows

Say these are not tested when they matter: GPS outdoors, heart-rate straps, voice and music together, screen off for a whole run,
battery, the real map, watch and health links. They need the dogfood build on a phone (README, "Dogfood build").

## 5. Say what you proved

Verdict first (works / does not work / not proven), then commands with counts, what you broke to test the test, pictures you opened,
checks that were skipped, and what nobody checked. Merging also builds the dogfood app: never merge yourself.
