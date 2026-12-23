#!/usr/bin/env bash
# Đăng APK sang kho công khai VietAppManager và cập nhật apps.json
# Cách gọi: publish.sh <app_id> <file.apk> [file_ghi_chu]
set -euo pipefail
ID="$1"; SRC="$2"; NOTES_FILE="${3:-}"
REPO="loveuhp/VietAppManager"
[ -n "${GH_TOKEN:-}" ] || { echo "::error::Thiếu secret RELEASE_TOKEN"; exit 1; }
[ -f "$SRC" ] || { echo "::error::Không thấy APK: $SRC"; exit 1; }

BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -n1)
"$BT/apksigner" verify "$SRC" || { echo "::error::APK chưa được ký"; exit 1; }
INFO=$("$BT/aapt" dump badging "$SRC")
PKG=$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<<"$INFO")
CODE=$(sed -n "s/^package:.* versionCode='\([^']*\)'.*/\1/p" <<<"$INFO")
VER=$(sed -n "s/^package:.* versionName='\([^']*\)'.*/\1/p" <<<"$INFO")
NAME=$(sed -n "s/^application-label:'\(.*\)'$/\1/p" <<<"$INFO")
NOTES=""
if [ -n "$NOTES_FILE" ] && [ -f "$NOTES_FILE" ]; then NOTES=$(head -c 4000 "$NOTES_FILE"); fi

# Không có ghi chú thì vẫn hiện một dòng mặc định
[ -n "${NOTES//[[:space:]]/}" ] || NOTES="- Cập nhật lên phiên bản $VER."

[ -n "$VER" ] && [ -n "$CODE" ] || { echo "::error::Không đọc được phiên bản từ APK"; exit 1; }
# Tên phiên bản có thể chứa dấu cách, ngoặc... nên làm sạch trước khi đặt tag
SAFE=$(printf '%s' "$VER" | LC_ALL=C tr -cs 'A-Za-z0-9._' '-' | sed 's/^[-.]*//; s/[-.]*$//; s/\.\.*/./g')
TAG="$ID-v$SAFE-$CODE"
echo "Phiên bản: '$VER' ($CODE), tag: $TAG"
WORK=$(mktemp -d)
FILE="$WORK/$ID-$SAFE-$CODE.apk"
cp "$SRC" "$FILE"
SHA=$(sha256sum "$FILE" | cut -d' ' -f1)

gh release create "$TAG" "$FILE" --repo "$REPO" --title "$NAME $VER" --notes "$NOTES" \
  || gh release upload "$TAG" "$FILE" --repo "$REPO" --clobber

git clone -q "https://x-access-token:${GH_TOKEN}@github.com/$REPO.git" "$WORK/repo"
cd "$WORK/repo"
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
for i in 1 2 3 4 5; do
  git fetch -q origin main
  git reset -q --hard origin/main
  [ -f apps.json ] || echo '{"apps":[]}' > apps.json
  OLD=$(jq -r --arg id "$ID" '[.apps[] | select(.id==$id) | .versionCode][0] // 0' apps.json)
  if [ "$OLD" -gt "$CODE" ]; then echo "apps.json đang có bản mới hơn ($OLD), giữ nguyên"; exit 0; fi
  jq --arg id "$ID" --arg name "$NAME" --arg pkg "$PKG" --argjson code "$CODE" \
     --arg ver "$VER" --arg sha "$SHA" --arg notes "$NOTES" \
     --arg url "https://github.com/$REPO/releases/download/$TAG/$(basename "$FILE")" \
     '.apps = ([.apps[] | select(.id != $id)] + [{id:$id,name:$name,package:$pkg,versionCode:$code,versionName:$ver,url:$url,sha256:$sha,notes:$notes}])' \
     apps.json > apps.tmp
  mv apps.tmp apps.json
  git add apps.json
  git diff --cached --quiet && exit 0
  git commit -qm "$ID $VER ($CODE)"
  git push -q origin HEAD:main && { echo "Đã đăng $NAME $VER"; exit 0; }
  sleep $((i * 5))
done
echo "::error::Không cập nhật được apps.json"; exit 1
