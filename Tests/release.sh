#!/bin/sh
# Test release orchestration against a disposable local remote with a stand-in DMG.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git init -q --bare -b main "$tmp/origin.git"
git init -q -b main "$tmp/work"
cp release "$tmp/work/"
cd "$tmp/work"
git config user.name 'Release Test'
git config user.email 'test@example.invalid'
git remote add origin "$tmp/origin.git"
echo '0.1.2 3' > VERSION
echo '# Changes' > CHANGELOG.md
echo 'dist/' > .gitignore
cat > build-app.sh <<'SH'
#!/bin/sh
set -eu
[ "$1" = --dmg ]
mkdir -p dist
cd dist
name="Blackrim-$2-build$3-arm64.dmg"
git rev-parse HEAD > "$name"
shasum -a 256 "$name" > "$name.sha256"
SH
chmod +x build-app.sh
git add .
git commit -qm initial
git tag v0.1.2
git push -q origin main v0.1.2

reject() {
  if ./release "$@"; then echo "Unexpected success: $*" >&2; exit 1; fi
}
check_release() {
  version=$1
  build=$2
  [ "$(cat VERSION)" = "$version $build" ]
  [ -z "$(git status --porcelain)" ]
  grep -Fxq "## ${version}（ビルド ${build}）" CHANGELOG.md
  [ "$(git rev-parse HEAD)" = "$(git --git-dir=../origin.git rev-parse main)" ]
  [ "$(git rev-parse HEAD)" = "$(git --git-dir=../origin.git rev-parse "v$version^{commit}")" ]
  (cd releases && shasum -a 256 -c "Blackrim-$version-build$build-arm64.dmg.sha256")
}
reject invalid
reject patch
echo 'change' > feature
reject patch
git add feature
git commit -qm patch
./release patch
check_release 0.1.3 4
git commit --allow-empty -qm minor
./release minor
check_release 0.2.0 5

# Reject the tag and confirm the branch stays unchanged until the retry.
git commit --allow-empty -qm major
printf '%s\n' '#!/bin/sh' '[ "$1" != refs/tags/v1.0.0 ]' > ../origin.git/hooks/update
chmod +x ../origin.git/hooks/update
reject major
[ "$(git --git-dir=../origin.git rev-parse main)" = "$(git rev-parse 'v0.2.0^{commit}')" ]
mv ../origin.git/hooks/update ../origin.git/hooks/update.disabled
git push --atomic --no-follow-tags origin refs/heads/main refs/tags/v1.0.0
check_release 1.0.0 6
