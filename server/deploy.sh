#!/bin/bash
#
# 配達係（deploy.sh）
#
# GitHub の公開リポジトリにある「apps」フォルダの中身を、
# https://toyw3377.com/apps/ に反映します。Xサーバーの Cron から10分ごとに動かします。
#
# 守っていること
#   ・公開場所で書き換えるのは public_html/apps だけ。ブログや晩ご飯診断には触らない
#   ・パスワードや秘密鍵は使わない（公開されているファイルを受け取るだけ）
#   ・画像やHTMLなど、許可した種類のファイル以外が混ざっていたら、公開せずに止まる
#   ・失敗したときは、今公開中の内容をそのまま残す
#   ・1つ前の内容を previous フォルダに残す

set -u
umask 022
export PATH=/usr/local/bin:/usr/bin:/bin
export LC_ALL=C

# ---- 設定 ----
URL='https://codeload.github.com/toyw37-rgb/toyw3377-site/tar.gz/refs/heads/main'
PUBLIC='/home/xs954989/toyw3377.com/public_html'   # ブログの場所（ここ自体は書き換えない）
WORK='/home/xs954989/apps-deploy'                  # 作業場所（外からは見えない）
MAX_BYTES=104857600                                # 受け取る上限（100MB）

# 公開してよいファイルの種類
ALLOWED='html|css|js|mjs|json|webmanifest|map|txt|xml|md|jpg|jpeg|png|gif|webp|avif|svg|ico|woff|woff2|ttf|otf|mp3|m4a|wav|ogg|mp4|webm|pdf|wasm'
# 名前の途中にあっても断る種類（サーバー上で動いてしまうプログラム）
BLOCKED='php[0-9]*|phtml|phar|cgi|pl|py|rb|sh|shtml|asp|aspx|jsp'

# ---- ここから下は変更不要 ----
TARGET="$PUBLIC/apps"
MARK='.managed-by-apps-deploy'     # 「配達係が作ったフォルダ」の目印
STATUS='deploy-status.txt'         # 結果の表示（https://toyw3377.com/apps/deploy-status.txt）
LOG="$WORK/deploy.log"
TMP="$WORK/tmp"

now() { TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M:%S'; }

log() { printf '%s %s\n' "$(now)" "$1" >> "$LOG"; }

# 結果を1行だけ書いたファイルを、apps の中に置く
write_status() {
  [ -d "$TARGET" ] && [ ! -L "$TARGET" ] && [ -f "$TARGET/$MARK" ] || return 0
  printf '%s %s\n' "$(now)" "$1" > "$WORK/status.new" &&
    mv -fT "$WORK/status.new" "$TARGET/$STATUS"
}

fail() {
  log "ERROR: $1"
  write_status "ERROR: $1"
  rm -rf "$TMP"
  exit 1
}

mkdir -p "$WORK" && touch "$LOG" || exit 1

for c in curl tar flock find grep sed mv; do
  command -v "$c" > /dev/null || fail "command not found: $c"
done

# 前の回がまだ動いていたら、何もせず終わる
exec 9> "$WORK/lock" || exit 1
flock -n 9 || exit 0

# 記録が増えすぎないようにする
if [ "$(wc -l < "$LOG" 2> /dev/null || echo 0)" -gt 1000 ]; then
  tail -n 500 "$LOG" > "$LOG.new" && mv -f "$LOG.new" "$LOG"
fi

# ---- 1. 置き場所の確認 ----
[ -d "$PUBLIC" ] && [ ! -L "$PUBLIC" ] || fail 'public_html not found'
if [ -L "$TARGET" ]; then
  fail 'apps is a link'
fi
if [ -e "$TARGET" ] && [ ! -f "$TARGET/$MARK" ]; then
  fail 'apps already exists and was not made by this script'
fi

# ---- 2. 新しい内容があるときだけ受け取る ----
rm -rf "$TMP"
mkdir -p "$TMP/src" || fail 'cannot make tmp'

etag=''
if [ -d "$TARGET" ] && [ -f "$WORK/etag" ]; then
  etag=$(cat "$WORK/etag")
fi

code=$(curl -sS --proto '=https' --connect-timeout 20 --max-time 300 \
  --max-filesize "$MAX_BYTES" -H "If-None-Match: $etag" \
  -D "$TMP/headers" -o "$TMP/site.tar.gz" -w '%{http_code}' "$URL" 2> "$TMP/curl.err") ||
  fail 'download failed'

if [ "$code" = 304 ]; then
  write_status 'OK (no change)'
  rm -rf "$TMP"
  exit 0
fi
[ "$code" = 200 ] || fail "download failed (HTTP $code)"
[ "$(wc -c < "$TMP/site.tar.gz")" -le "$MAX_BYTES" ] || fail 'download is too large'

# ---- 3. 中身の検査 ----
tar -xzf "$TMP/site.tar.gz" -C "$TMP/src" --strip-components=1 \
  --no-same-owner --no-same-permissions 2> "$TMP/tar.err" || fail 'broken download'

NEW="$TMP/src/apps"
[ -d "$NEW" ] && [ ! -L "$NEW" ] || fail 'no apps folder in the repository'

find "$NEW" -type f -name .gitkeep -delete
[ -n "$(find "$NEW" -type f -name index.html -print -quit)" ] || fail 'no index.html in apps'
[ -z "$(find "$NEW" ! -type f ! -type d -print -quit)" ] || fail 'links are not allowed'
[ -z "$(find "$NEW" -mindepth 1 -name '.*' -print -quit)" ] || fail 'hidden files are not allowed'
[ ! -e "$NEW/$STATUS" ] || fail "$STATUS is a reserved name"
[ -z "$(find "$NEW" -regextype posix-extended -type f ! -iregex ".*\.($ALLOWED)" -print -quit)" ] ||
  fail 'a file type that is not allowed was found'
[ -z "$(find "$NEW" -regextype posix-extended -iregex ".*\.($BLOCKED)(\.[^/]*)?" -print -quit)" ] ||
  fail 'a program file was found'

find "$NEW" -type d -exec chmod 755 {} +
find "$NEW" -type f -exec chmod 644 {} +
: > "$NEW/$MARK" || fail 'cannot write mark'

# ---- 4. 入れ替え（失敗したら元に戻す） ----
if [ -d "$TARGET" ]; then
  rm -rf "$WORK/previous"
  mv -T "$TARGET" "$WORK/previous" || fail 'cannot move the current apps'
fi
if ! mv -T "$NEW" "$TARGET"; then
  [ -d "$WORK/previous" ] && [ ! -e "$TARGET" ] && mv -T "$WORK/previous" "$TARGET"
  fail 'cannot publish; restored the previous version'
fi

sed -n 's/^[Ee][Tt][Aa][Gg]: *\([^[:space:]]*\).*$/\1/p' "$TMP/headers" | tail -n 1 > "$WORK/etag"
log 'OK: published'
write_status 'OK (published)'
rm -rf "$TMP"
