# Xcode Cloud setup

> **One of two ways to get the apps onto your iPhone and Apple TV.** Your Mac (Sequoia 15.8,
> Xcode 26.x) handles editing, `make build`, and `make test-core`, but has no simulators and can't
> install directly on iOS/tvOS 27.2.1. The free way is archiving in Xcode and uploading to
> TestFlight yourself (`docs/PLAN.md` section 2a). Use these **manual TestFlight** workflows
> (sections 2 and 3, plus the tvOS icon) when that's too slow, or once App Store Connect stops
> accepting Xcode 26 uploads. PR Checks is optional.

Goal: pull requests to `main` run the tests, and you put builds on TestFlight **when you ask
for one**, all while staying inside the free 25 compute hours a month. Those hours are shared with
every app on your developer account, so this setup is deliberately frugal (see section 1a).

Menu names below are from recent Xcode versions; if one has moved, the Report navigator's
**Cloud** tab and App Store Connect's **Xcode Cloud** tab have the same settings.

## 0. Before you start
- [ ] Apple Developer Program membership (Xcode Cloud includes 25 compute hours/month).
- [ ] The repo is on GitHub and **`RuckusRoom.xcodeproj` is committed** (run `make project` first).
- [ ] `Config/Shared.xcconfig` has your real `BUNDLE_ID_PREFIX` and `DEVELOPMENT_TEAM`.
- [ ] `ci_scripts/*.sh` are executable in git. Check with `git ls-files -s ci_scripts`
      (mode should be `100755`). Fix with `git update-index --chmod=+x ci_scripts/*.sh`.
- [ ] The project builds locally for both schemes, and `make test-core` passes.

## 1. Two products, one repo
Xcode Cloud ties workflows to an App Store Connect app ("product"). Ruckus Room is two apps:

| Product | Scheme | Platform | Bundle ID |
|---|---|---|---|
| Ruckus Room (TV) | `RuckusRoomTV` | tvOS | `<prefix>.ruckusroom` |
| Ruckus Room Controller | `RuckusRoomController` | iOS | `<prefix>.ruckusroom.controller` |

App Store Connect needs a unique name per app record, so give the controller its own record name
(e.g. "Ruckus Room Controller"); the home-screen name stays "Ruckus Room" (`CFBundleDisplayName`).

## 1a. Staying inside the free 25 hours

Rough costs per run for a project this size (check your real numbers after the first few runs
on the **Usage** page of the Xcode Cloud section in App Store Connect):

| Run | Approx. compute time |
|---|---|
| PR Checks (one simulator test) | 5–10 min |
| TestFlight archive, one app | 10–15 min |

A busy month for this project, say 15 PRs with 2–3 pushes each plus 6 TestFlight builds of each
app, comes to roughly 5–8 hours. That leaves most of the 25 hours for your other app. A quiet month
is well under that.

What keeps it low:
- Builds start only for **pull requests to `main`**, never for plain pushes.
- **Auto-cancel** stops a run as soon as you push a newer commit to the same PR.
- **One simulator**, one Test action, no duplicate tvOS test run.
- **TestFlight is manual**: nothing archives unless you press Start.
- Docs, markdown, and content-only changes don't trigger builds.
- Habit: run `make test-core` on your Mac (seconds, free) before opening or updating a PR, and
  push several commits at once rather than one at a time.

If you get close to the limit, Xcode Cloud stops starting builds until the next month (it doesn't
bill you unless you buy a bigger plan). You can always build and test on your Mac in the meantime.
Check usage monthly, and pause the PR Checks workflow (Disable in its settings) during heavy
iteration weeks if needed.

## 2. Create the first workflow (controller)
1. Open `RuckusRoom.xcodeproj`, select the **RuckusRoomController** scheme.
2. **Integrate › Create Workflow…** (or Report navigator › Cloud › Get Started).
3. Pick the product **RuckusRoomController**. Xcode offers to create the App Store Connect app
   record; accept and name it "Ruckus Room Controller".
4. Grant Xcode Cloud access to the GitHub repo when prompted (it opens GitHub to install the
   Xcode Cloud app on that repo).
5. Edit the default workflow into **"TestFlight"** (below; manual start only), then save. Skip
   PR Checks unless `make test-core` can't run on your Mac.

### Workflow: PR Checks (product: Controller) — optional
- **General › Environment:** Xcode "Latest Release", macOS "Latest Release". Clean build: **off**
  (cached builds are faster, so they use fewer minutes).
- **Start condition:** *Pull Request Changes*, source branch: any, target branch: `main`.
  Do **not** add a Branch Changes condition, so ordinary pushes to feature branches don't build.
  Turn on **Auto-cancel builds** so a new push cancels the run it replaces.
  Under **Files and Folders**, choose "Don't start a build if only these change": `docs/`,
  `*.md`, `Content/`.
- **Actions:** one *Test* action: scheme `RuckusRoomController`, platform iOS, destination
  **one** iPhone simulator (not "Recommended iPhones", which runs on several and multiplies minutes).
  This runs all `RuckusCore` tests, which is where the logic lives.
- **No tvOS action here.** The TV app is built when you run the TV TestFlight workflow, or on
  your Mac. Add a tvOS *Build* action only if TV compile breaks start slipping through.
- **Post-actions:** none (results show on the GitHub PR as a check).

### Workflow: TestFlight (product: Controller)
- **Start condition:** **Manual only** (remove every automatic start condition). Start it from
  Xcode (Report navigator › Cloud › the workflow › Start Build) or App Store Connect when you want
  a build on phones, e.g. before a playtest.
- **Actions:** *Archive*: scheme `RuckusRoomController`, platform iOS,
  Deployment Preparation **TestFlight (Internal Testing Only)**. No Test action (PR Checks
  already ran the tests).
- **Post-actions:** *TestFlight Internal Testing* → a group, e.g. "Playtesters".
  `ci_post_xcodebuild.sh` writes the "What to Test" notes from the last 10 commits.

## 3. TV product workflows
1. Switch to the **RuckusRoomTV** scheme, **Integrate › Create Workflow…**, product
   **RuckusRoomTV**, let it create the "Ruckus Room" app record (platform tvOS).
2. Workflow **"TestFlight TV"**: **Manual only** start; Archive scheme `RuckusRoomTV`,
   platform tvOS, TestFlight (Internal Testing Only); post-action TestFlight Internal Testing.
   You only need a new TV build when the TV app changed, which is less often than the controller.

**tvOS icons:** placeholder art is already in the project (layered icon plus Top Shelf). To replace it with real artwork:
1. In Xcode open `RuckusRoomTV/Assets.xcassets`, **+ › tvOS › tvOS App Icon & Top Shelf Image**.
2. Fill the App Icon (small 400×240, large 1280×768, each at least 2 layers) and Top Shelf images
   (1920×720 and 2320×720). Placeholders are fine for internal TestFlight.
3. In `project.yml` set the TV target's `ASSETCATALOG_COMPILER_APPICON_NAME` to
   `App Icon & Top Shelf Image`, run `make project`, commit.

The iOS controller already has a placeholder 1024×1024 icon.

## 4. What the ci_scripts do
Xcode Cloud runs these automatically because `ci_scripts/` sits next to the `.xcodeproj`.

| Script | When | What |
|---|---|---|
| `ci_post_clone.sh` | after clone | If `RuckusRoom.xcodeproj` is missing, installs XcodeGen and generates it. Normally a no-op. |
| `ci_pre_xcodebuild.sh` | before each build/test/archive | Logs workflow info; fails the build if any `Content/**/*.json` is invalid. |
| `ci_post_xcodebuild.sh` | after each action | After a successful archive, writes `TestFlight/WhatToTest.en-US.txt` from recent commits. |

Useful built-in variables: `CI_WORKFLOW`, `CI_XCODEBUILD_ACTION`, `CI_BRANCH`,
`CI_PULL_REQUEST_NUMBER`, `CI_BUILD_NUMBER`, `CI_PRIMARY_REPOSITORY_PATH`.
Secrets (needed later for the relay, e.g. an API token) go in the workflow's
**Environment › Environment Variables** with *Secret* checked, never in the repo.

## 5. Build numbers and versions
- `MARKETING_VERSION` (0.1.0) lives in `project.yml`; bump it there.
- Xcode Cloud sets the build number (`CFBundleVersion`) itself when archiving, so
  `CURRENT_PROJECT_VERSION` in the project doesn't matter for TestFlight. If you ever upload
  manually with a higher number, set **next build number** in the product's Xcode Cloud settings.

## 6. Getting the controller onto friends' phones
- **Internal testers** (up to 100): must be users on your App Store Connect team (role
  "Developer" or "Marketing" is enough). Builds are available right after processing.
- **External testers**: add an external group and share a public link; the first build of each
  version needs a short Beta App Review. Best option for party guests.
- Both apps set `ITSAppUsesNonExemptEncryption = false`, so TestFlight doesn't stop to ask about
  export compliance.

## 7. Troubleshooting
| Symptom | Fix |
|---|---|
| "Project RuckusRoom.xcodeproj does not exist" | Commit the generated project (`make project`, `git add RuckusRoom.xcodeproj`). |
| Scripts don't run / "permission denied" | `git update-index --chmod=+x ci_scripts/*.sh`, commit. |
| "Scheme … is not shared" | Schemes come from `project.yml` and are shared; regenerate and commit `xcshareddata/`. |
| Package resolution fails | `RuckusCore` is a local package; make sure the folder is committed. Delete any stale `Package.resolved` and rebuild locally. |
| Signing errors on archive | Check `DEVELOPMENT_TEAM` and that the bundle IDs match the App Store Connect records. Xcode Cloud manages certificates and profiles itself. |
| tvOS archive rejected for missing icons | See section 3. |
| Running out of compute hours | See section 1a: check that only PR Checks starts automatically, Auto-cancel is on, and the Test action uses one simulator. |
