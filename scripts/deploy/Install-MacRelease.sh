#!/bin/bash
# Install reviewed copies for this checkout only. Do not change GitHub or the Git client.
set -euo pipefail
umask 077
cd "$(git rev-parse --show-toplevel)"
if [[ $(uname -s) != Darwin || ! -d .git ]] || git config --get core.hooksPath >/dev/null; then
    echo 'Use the primary Mac checkout with the default Git hooks directory.' >&2
    exit 1
fi
case "$(git remote get-url --push origin)" in
    https://github.com/houranigit/NAGS.OperationSystem|https://github.com/houranigit/NAGS.OperationSystem.git) ;;
    *) echo 'Expected the NAGS GitHub HTTPS push remote.' >&2; exit 1 ;;
esac
dest=.git/nags-release
hook=.git/hooks/reference-transaction
mkdir -p .git/hooks "$dest/android"
candidate=$(mktemp "$dest/hook.XXXXXX")
trap 'rm -f "$candidate"' EXIT
cat >"$candidate" <<'HOOK'
#!/bin/sh
# NAGS local release. Only a completed local update of origin/main may start work.
[ "$1" = committed ] || exit 0
while read -r old new ref; do
    [ "$ref" = refs/remotes/origin/main ] && [ "$old" != "$new" ] || continue
    cd "$(dirname "$0")/../.." || exit 0
    umask 077
    dir=.git/nags-release
    /usr/bin/python3 -I -B "$dir/mac_release.py" push "$new" </dev/null >>"$dir/release.log" 2>&1 ||
        echo 'Local release could not start. Check .git/nags-release/release.log.' >&2
    break
done
exit 0
HOOK
if [[ -L "$hook" ]] || { [[ -e "$hook" ]] && ! cmp -s "$hook" "$candidate"; }; then
    echo "Keeping the existing $hook. Review it before installing." >&2
    exit 1
fi
for file in mac_release.py package_local_release.py release_versions.py android/version.py android/Build-LocalAndroid.sh; do
    install -m 600 "scripts/deploy/$file" "$dest/$file"
done
chmod 700 "$candidate"
mv "$candidate" "$hook"
echo "Installed $hook for future main pushes. Log at $dest/release.log"
