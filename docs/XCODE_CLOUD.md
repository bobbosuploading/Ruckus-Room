# Xcode Cloud setup

Goal: every pull request runs the tests, and every merge to `main` puts fresh builds of both
apps on TestFlight so you (and friends) can install the controller on several phones.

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

## 2. Create the first workflow (controller)
1. Open `RuckusRoom.xcodeproj`, select the **RuckusRoomController** scheme.
2. **Integrate › Create Workflow…** (or Report navigator › Cloud › Get Started).
3. Pick the product **RuckusRoomController**. Xcode offers to create the App Store Connect app
   record; accept and name it "Ruckus Room Controller".
4. Grant Xcode Cloud access to the GitHub repo when prompted (it opens GitHub to install the
   Xcode Cloud app on that repo).
5. Edit the default workflow into **"PR Checks"** (below), then save. It runs once immediately.

### Workflow: PR Checks (product: Controller)
- **General › Environment:** Xcode "Latest Release", macOS "Latest Release". Clean build: off.
- **Start condition:** *Pull Request Changes*, source branch: any, target branch: `main`.
  Turn on **Auto-cancel builds** so new pushes cancel stale runs.
  Under **Files and Folders**, choose "Don't start a build if only these change": `docs/`, `*.md`
  (saves compute hours).
- **Actions:**
  - *Test*: scheme `RuckusRoomController`, platform iOS, destination one recent iPhone simulator.
    This runs all `RuckusCore` tests (wired into the scheme's test action by `project.yml`).
  - *Build*: scheme `RuckusRoomTV`, platform tvOS. Catches TV compile errors on every PR.
    (If the action editor only lets you choose the controller scheme here, put this Build action
    in a PR workflow on the TV product instead.)
- **Post-actions:** none (results show on the GitHub PR as a check).

### Workflow: TestFlight (product: Controller)
- **Start condition:** *Branch Changes*, branch `main`. Same Files and Folders filter.
- **Actions:** *Archive*: scheme `RuckusRoomController`, platform iOS,
  Deployment Preparation **TestFlight (Internal Testing Only)**.
- **Post-actions:** *TestFlight Internal Testing* → a group, e.g. "Playtesters".
  `ci_post_xcodebuild.sh` writes the "What to Test" notes from the last 10 commits.

## 3. TV product workflows
1. Switch to the **RuckusRoomTV** scheme, **Integrate › Create Workflow…**, product
   **RuckusRoomTV**, let it create the "Ruckus Room" app record (platform tvOS).
2. Workflow **"TestFlight TV"**: start on Branch Changes to `main`; Archive scheme `RuckusRoomTV`,
   platform tvOS, TestFlight (Internal Testing Only); post-action TestFlight Internal Testing.

**Before the first TV archive**, add tvOS icons or the upload fails validation:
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
| Running out of compute hours | Keep the Files and Folders filters, enable Auto-cancel, and skip the tvOS Build in PR Checks if needed. |
