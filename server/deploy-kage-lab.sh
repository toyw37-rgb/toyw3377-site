#!/bin/bash
#
# 自動公開プログラム（kage-lab.site 用）
#
# GitHub の公開リポジトリにある「site」フォルダの中身を、
# https://kage-lab.site/ に反映します。Xサーバーの Cron から10分ごとに動かします。
#
# 守っていること
#   ・公開場所で書き換えるのは kage-lab.site の中だけ。toyw3377.com には触らない
#   ・消すのは、前にこのプログラムが置いたファイルだけ
#     （サーバーの設定ファイル .htaccess などは、そのまま残す）
#   ・パスワードや秘密鍵は使わない（公開されているファイルを受け取るだけ）
#   ・画像やHTMLなど、許可した種類のファイル以外が混ざっていたら、公開せずに止まる
#   ・受け取りや検査に失敗したときは、今公開中の内容をそのまま残す
#   ・1つ前の内容を previous フォルダに残す

set -u
umask 022
export PATH=/usr/local/bin:/usr/bin:/bin
export LC_ALL=C

# ---- 設定 ----
URL='https://codeload.github.com/toyw37-rgb/toyw3377-site/tar.gz/refs/heads/main'
PUBLIC='/home/xs954989/kage-lab.site/public_html'  # 公開場所
WORK='/home/xs954989/kage-lab-deploy'              # 作業場所（外からは見えない）
MAX_BYTES=104857600                                # 受け取る上限（100MB）
# 注意：ファイルを消す行（rm）では、間違いを防ぐため、場所を変数にせず直接書いています。
#       場所を変えるときは、rm の行も一緒に直してください。

# 公開してよいファイルの種類
ALLOWED='html|css|js|mjs|json|webmanifest|map|txt|xml|md|jpg|jpeg|png|gif|webp|avif|svg|ico|woff|woff2|ttf|otf|mp3|m4a|wav|ogg|mp4|webm|pdf|wasm'
# 名前の途中にあっても断る種類（サーバー上で動いてしまうプログラム）
BLOCKED='php[0-9]*|phtml|phar|cgi|pl|py|rb|sh|shtml|asp|aspx|jsp'

# ---- ここから下は変更不要 ----
STATUS='deploy-status.txt'         # 結果の表示（https://kage-lab.site/deploy-status.txt）
LOG="$WORK/deploy.log"
LIST="$WORK/published.list"        # 前にこのプログラムが置いたファイルの一覧
TMP="$WORK/tmp"

now() { TZ=Asia/Tokyo date '+%Y-%m-%d %H:%M:%S'; }

log() { printf '%s %s\n' "$(now)" "$1" >> "$LOG"; }

clean_tmp() { rm -rf /home/xs954989/kage-lab-deploy/tmp; }

# 結果を1行だけ書いたファイルを、公開場所に置く
write_status() {
  [ -d "$PUBLIC" ] && [ ! -L "$PUBLIC" ] && [ ! -d "$PUBLIC/$STATUS" ] || return 0
  printf '%s %s\n' "$(now)" "$1" > "$WORK/status.new" &&
    mv -fT "$WORK/status.new" "$PUBLIC/$STATUS"
}

fail() {
  log "ERROR: $1"
  write_status "ERROR: $1"
  clean_tmp
  exit 1
}

mkdir -p "$WORK" && touch "$LOG" "$LIST" || exit 1

for c in curl tar flock find grep sed mv cp sort comm; do
  command -v "$c" > /dev/null || fail "command not found: $c"
done

# 前の回がまだ動いていたら、何もせず終わる
exec 9> "$WORK/lock" || exit 1
flock -n 9 || exit 0

# 記録が増えすぎないようにする
if [ "$(wc -l < "$LOG")" -gt 1000 ]; then
  tail -n 500 "$LOG" > "$LOG.new" && mv -f "$LOG.new" "$LOG"
fi

# ---- 1. 置き場所の確認 ----
[ -d "$PUBLIC" ] && [ ! -L "$PUBLIC" ] || fail 'public_html not found'
[ ! -e "$PUBLIC/wp-config.php" ] || fail 'WordPress was found here'

# ---- 2. 新しい内容があるときだけ受け取る ----
clean_tmp
mkdir -p "$TMP/src" || fail 'cannot make tmp'

etag=''
if [ -f "$PUBLIC/index.html" ] && [ -s "$LIST" ] && [ -f "$WORK/etag" ]; then
  etag=$(cat "$WORK/etag")
fi

code=$(curl -sS --proto '=https' --connect-timeout 20 --max-time 300 \
  --max-filesize "$MAX_BYTES" -H "If-None-Match: $etag" \
  -D "$TMP/headers" -o "$TMP/site.tar.gz" -w '%{http_code}' "$URL" 2> "$TMP/curl.err") ||
  fail 'download failed'

if [ "$code" = 304 ]; then
  write_status 'OK (no change)'
  clean_tmp
  exit 0
fi
[ "$code" = 200 ] || fail "download failed (HTTP $code)"
[ "$(wc -c < "$TMP/site.tar.gz")" -le "$MAX_BYTES" ] || fail 'download is too large'

# ---- 3. 中身の検査 ----
# 別の場所を指すリンクなどが入っていたら、取り出す前に断る
tar -tvzf "$TMP/site.tar.gz" > "$TMP/contents" 2> "$TMP/tar.err" || fail 'broken download'
if grep -q '^[^d-]' "$TMP/contents"; then
  fail 'links are not allowed'
fi
tar -xzf "$TMP/site.tar.gz" -C "$TMP/src" --strip-components=1 \
  --no-same-owner --no-same-permissions 2> "$TMP/tar.err" || fail 'broken download'

NEW="$TMP/src/site"
[ -d "$NEW" ] && [ ! -L "$NEW" ] || fail 'no site folder in the repository'

[ -f "$NEW/index.html" ] && [ ! -L "$NEW/index.html" ] || fail 'no index.html in site'
[ -z "$(find "$NEW" ! -type f ! -type d -print -quit)" ] || fail 'links are not allowed'
[ -z "$(find "$NEW" -mindepth 1 -name '.*' -print -quit)" ] || fail 'hidden files are not allowed'
[ -z "$(find "$NEW" -name '*[[:cntrl:]]*' -print -quit)" ] || fail 'a strange file name was found'
[ ! -e "$NEW/$STATUS" ] || fail "$STATUS is a reserved name"
[ -z "$(find "$NEW" -regextype posix-extended -type f ! -iregex ".*\.($ALLOWED)" -print -quit)" ] ||
  fail 'a file type that is not allowed was found'
[ -z "$(find "$NEW" -regextype posix-extended -iregex ".*\.($BLOCKED)(\.[^/]*)?" -print -quit)" ] ||
  fail 'a program file was found'

find "$NEW" -type d -exec chmod 755 {} +
find "$NEW" -type f -exec chmod 644 {} +
find "$NEW" -type f -printf '%P\n' | sort > "$TMP/new.list"
sort "$LIST" > "$TMP/old.list"
comm -23 "$TMP/old.list" "$TMP/new.list" > "$TMP/gone.list"
comm -13 "$TMP/old.list" "$TMP/new.list" > "$TMP/added.list"

# 置き先の途中にリンクがあると、別の場所を書き換えてしまうので止まる
while IFS= read -r d; do
  [ ! -L "$PUBLIC/$d" ] || fail 'a folder on the server is a link'
done < <(cat "$TMP/new.list" "$TMP/old.list" | while IFS= read -r f; do
  while [ "$f" != "${f%/*}" ]; do f=${f%/*}; printf '%s\n' "$f"; done
done | sort -u)

# ---- 4. 今の内容を控える ----
mkdir -p "$TMP/previous" "$WORK/original" || fail 'cannot make backup'
while IFS= read -r f; do
  if [ -f "$PUBLIC/$f" ]; then
    (cd "$PUBLIC" && cp -p --parents -- "./$f" "$TMP/previous/") || fail 'cannot back up'
  fi
done < "$TMP/old.list"
# このプログラムが置いたのではない同名のファイル（サーバーの初期ページなど）も控える
while IFS= read -r f; do
  if [ -f "$PUBLIC/$f" ]; then
    (cd "$PUBLIC" && cp -p --parents -- "./$f" "$WORK/original/") || fail 'cannot back up'
  fi
done < "$TMP/added.list"
rm -rf /home/xs954989/kage-lab-deploy/previous
mv -T "$TMP/previous" "$WORK/previous" || fail 'cannot save backup'

# ---- 5. 反映（ページより先に画像などを置く） ----
# 途中で止まっても次の回で続きができるよう、先に一覧を保存する
sort -u "$TMP/old.list" "$TMP/new.list" > "$LIST.new" && mv -f "$LIST.new" "$LIST" ||
  fail 'cannot save list'
rm -f /home/xs954989/kage-lab-deploy/etag

while IFS= read -r f; do
  if [ -n "$f" ] && [ -f "$PUBLIC/$f" ]; then
    rm -f -- /home/xs954989/kage-lab.site/public_html/"$f" || fail 'cannot remove an old file'
  fi
  case "$f" in
    */*) (cd "$PUBLIC" && rmdir -p --ignore-fail-on-non-empty -- "${f%/*}" 2> /dev/null) ;;
  esac
done < "$TMP/gone.list"

while IFS= read -r f; do
  case "$f" in
    */*) mkdir -p -- "$PUBLIC/${f%/*}" || fail 'cannot make a folder' ;;
  esac
  mv -fT -- "$NEW/$f" "$PUBLIC/$f" || fail 'cannot publish a file'
done < <(grep -v '\.html$' "$TMP/new.list"; grep '\.html$' "$TMP/new.list")

cp "$TMP/new.list" "$LIST.new" && mv -f "$LIST.new" "$LIST" || fail 'cannot save list'
sed -n 's/^[Ee][Tt][Aa][Gg]: *\([^[:space:]]*\).*$/\1/p' "$TMP/headers" | tail -n 1 > "$WORK/etag"
log 'OK: published'
write_status 'OK (published)'
clean_tmp
