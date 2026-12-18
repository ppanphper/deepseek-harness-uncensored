#!/usr/bin/env bash
# Update this fork's macOS Desktop app in one run: sync the fork's main from DSHU on GitHub, merge it into main-ext,
# build the unsigned arm64 package, replace the app in /Applications (the old one goes to the Trash) and push main-ext.
# Usage: scripts/dshu-update-macos.sh [--force]
#   --force  rebuild and reinstall even when the installed app already matches main-ext.
set -euo pipefail

FORK=ppanphper/deepseek-harness-uncensored
APP="/Applications/DeepSeek Harness Uncensored.app"
# The newest Xcode for macOS 15 ships Swift 6.2, which rejects the Computer Use helper; Swift 6.3 builds it with this SDK.
XCODE=/Applications/Xcode-26.3.0.app/Contents/Developer
SWIFT_TOOLCHAIN="$HOME/Library/Developer/Toolchains/swift-6.3.3-RELEASE.xctoolchain"

die() { echo "dshu-update: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
plist_version() { /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$1/Contents/Info.plist"; }
mount= ld_shim=
cleanup() {
  if [ -n "$mount" ]; then hdiutil detach "$mount" >/dev/null && rmdir "$mount"; fi
  if [ -n "$ld_shim" ]; then rm "$ld_shim/ld" && rmdir "$ld_shim"; fi
}
trap cleanup EXIT

force=0
case "${1-}" in
  --force) force=1 ;;
  "") ;;
  *) die "usage: $0 [--force]" ;;
esac

cd "$(dirname "$0")/.."
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || die "this script builds the macOS arm64 package on an Apple silicon Mac"
[ "$(git branch --show-current)" = main-ext ] || die "check out main-ext first"
[ -z "$(git status --porcelain)" ] || die "commit or stash local changes first"
[ -d "$XCODE" ] || die "missing $XCODE (install Xcode 26.3, for example with: xcodes install 26.3)"
[ -d "$SWIFT_TOOLCHAIN" ] || die "missing $SWIFT_TOOLCHAIN (install swift-6.3.3-RELEASE-osx.pkg from swift.org with: installer -pkg <pkg> -target CurrentUserHomeDirectory)"

step "Sync $FORK main from its DSHU parent"
gh repo sync "$FORK" --branch main
git fetch origin
git merge --ff-only origin/main-ext >/dev/null || die "local main-ext has diverged from origin/main-ext"

if git merge-base --is-ancestor origin/main HEAD; then
  echo "main-ext already contains origin/main"
else
  step "Merge origin/main into main-ext"
  git log --oneline HEAD..origin/main
  message=$(printf '合入 DSHU main（%s）\n\n%s\n' "$(git rev-parse --short origin/main)" "$(git log --format='- %s' HEAD..origin/main)")
  if ! git merge --no-ff origin/main -m "$message"; then
    git merge --abort
    die "merging origin/main failed (conflict or merge hook); main-ext is unchanged, resolve the merge by hand"
  fi
fi

head=$(git rev-parse HEAD)
built=$(node -e '
  const { existsSync, readFileSync, readdirSync } = require("node:fs")
  const root = "apps/desktop/.desktop-build/packaging-runs"
  let runs = []
  try { runs = readdirSync(root).sort().reverse() } catch (error) { if (error.code !== "ENOENT") throw error }
  for (const run of runs) {
    try {
      const record = JSON.parse(readFileSync(`${root}/${run}/run.json`, "utf8"))
      const result = JSON.parse(readFileSync(`${root}/${run}/result.json`, "utf8"))
      if (result.success && record.target === "mac-arm64" && record.unsigned && !record.dirty) {
        const dmg = existsSync(result.artifacts) ? readdirSync(result.artifacts).find(name => name.endsWith(".dmg")) : undefined
        console.log(`${record.commit} ${record.version} ${dmg ? `${result.artifacts}/${dmg}` : ""}`)
        break
      }
    } catch (error) { if (error.code !== "ENOENT") throw error } // an interrupted run has no result.json
  }')
read -r built_commit built_version built_dmg <<<"$built"
installed=$([ -d "$APP" ] && plist_version "$APP" || echo none)
if [ "$force" = 0 ] && [ "$built_commit" = "$head" ] && [ "$built_version" = "$installed" ]; then
  echo "Installed $installed was built from main-ext $head; nothing to rebuild (use --force to reinstall)"
else
  if [ "$force" = 0 ] && [ "$built_commit" = "$head" ] && [ -f "$built_dmg" ]; then
    dmg=$built_dmg
    echo "Reusing $built_version already built from main-ext $head"
  else
    step "Install dependencies"
    pnpm install --frozen-lockfile

    step "Build the unsigned macOS arm64 package"
    # The open-source Swift toolchain links with the first ld on PATH; another ld (for example Anaconda's) rejects its flags.
    ld_shim=$(mktemp -d -t dshu-ld)
    ln -s /usr/bin/ld "$ld_shim/ld"
    log=$(mktemp -t dshu-package)
    PATH=$ld_shim:$PATH DEVELOPER_DIR=$XCODE \
      TOOLCHAINS=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$SWIFT_TOOLCHAIN/Info.plist") \
      pnpm run package:desktop:mac:arm64:unsigned 2>&1 | tee "$log"
    dmg=$(sed -n 's/^DMG: //p' "$log" | tail -1)
    [ -f "$dmg" ] || die "packaging reported no DMG; see $log"
  fi

  if pgrep -f "$APP/Contents/MacOS/" >/dev/null; then
    step "Quit the running app"
    osascript -e 'quit app "DeepSeek Harness Uncensored"'
    echo "If the app asks to confirm because tasks are running, answer it; waiting up to 10 minutes"
    for _ in $(seq 600); do pgrep -f "$APP/Contents/MacOS/" >/dev/null || break; sleep 1; done
    if pgrep -f "$APP/Contents/MacOS/" >/dev/null; then die "the app is still running; quit it and rerun the script"; fi
  fi

  step "Install $dmg"
  mount=$(mktemp -d -t dshu-dmg)
  hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg" >/dev/null
  new="$mount/DeepSeek Harness Uncensored.app"
  codesign --verify --deep --strict "$new"
  if [ -d "$APP" ]; then
    trashed="$HOME/.Trash/DeepSeek Harness Uncensored $installed $(date +%Y%m%d-%H%M%S).app"
    [ ! -e "$trashed" ] || die "$trashed already exists"
    mv "$APP" "$trashed"
    echo "Moved $installed to $trashed"
  fi
  ditto "$new" "$APP"
  hdiutil detach "$mount" >/dev/null && rmdir "$mount" && mount=
  codesign --verify --deep --strict "$APP"
  echo "Installed $(plist_version "$APP")"
  open "$APP"
fi

if [ -n "$(git rev-list origin/main-ext..HEAD)" ]; then
  step "Push main-ext"
  git push origin main-ext
fi
