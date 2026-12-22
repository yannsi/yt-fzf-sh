#!/usr/bin/env bash
# ============================================
#  yt-fzf.sh の単体テスト
# ============================================
# yt-fzf.sh の関数だけを読み込み（メイン処理は実行されない）、
# 入力の判定・変換など、画面を使わない部分の結果を確かめる。
# fzf / yt-dlp / ffmpeg は不要（使う関数は偽物に差し替える）。
#
# 使い方: bash tests/unit.sh

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  OK   %s\n' "$1"; }
ng()   { FAIL=$((FAIL + 1)); printf '  NG   %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else ng "$1" "期待: [$3] / 実際: [$2]"; fi; }
yes_() { if "${@:2}"; then ok "$1"; else ng "$1"; fi; }
no_()  { if "${@:2}"; then ng "$1"; else ok "$1"; fi; }
section() { printf '\n== %s\n' "$1"; }

# 読み込み時に ~/.yt-downloader を作るので、本物のホームを汚さないよう一時フォルダにする
TEST_HOME="$(mktemp -d)"
export HOME="$TEST_HOME"
STUB="$(mktemp -d)"
trap 'rm -rf "$TEST_HOME" "$STUB"' EXIT
# 読み込み時の「fzf --no-input」などの確認で本物を呼ばないよう、何もしない fzf を先に置く
printf '#!/bin/sh\nexit 1\n' > "$STUB/fzf"; chmod +x "$STUB/fzf"
PATH="$STUB:$PATH"

# shellcheck source=../yt-fzf.sh
source "${ROOT_DIR}/yt-fzf.sh"
trap 'rm -rf "$TEST_HOME" "$STUB"; cleanup' EXIT

# --------------------------------------------
section "読み込み"
eq "source してもメイン処理は動かない（版だけ読める）" "${VERSION:-}" "$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "${ROOT_DIR}/yt-fzf.sh")"
yes_ "設定ファイルのひな形を作る" test -f "$HOME/.yt-downloader/config"

# --------------------------------------------
section "時間の入力 (_is_valid_time / _to_seconds / _fmt_time)"
for t in 0 90 1:30 01:30 1:20:00 12:05:09; do yes_ "「$t」は正しい" _is_valid_time "$t"; done
for t in "" 1:3 1:300 a:00 1:2:3:4 -1 1:75 0:99 1:60:00; do no_ "「$t」は誤り" _is_valid_time "$t"; done
yes_ "100:00（100 分）は正しい" _is_valid_time "100:00"
eq "08:09 は 489 秒（8進数と誤解しない）" "$(_to_seconds 08:09)" "489"
eq "1:20:00 は 4800 秒"                    "$(_to_seconds 1:20:00)" "4800"
eq "65 秒は 1:05"                          "$(_fmt_time 65)" "1:05"
eq "3725 秒は 1:02:05"                     "$(_fmt_time 3725)" "1:02:05"

# --------------------------------------------
section "URL の判定 (is_collection_url)"
for u in "https://www.youtube.com/watch?v=abc" "https://youtu.be/abc" \
         "https://www.youtube.com/shorts/abc" "https://www.youtube.com/watch?v=abc&list=PL1" \
         "https://www.youtube.com/live/abc"; do
  no_ "動画1本: $u" is_collection_url "$u"
done
for u in "https://www.youtube.com/playlist?list=PL1" "https://www.youtube.com/@someone" \
         "https://www.youtube.com/@someone/videos" "https://www.youtube.com/channel/UC1"; do
  yes_ "プレイリスト・チャンネル: $u" is_collection_url "$u"
done
# YouTube 以外のサイトは判定しない（/@名前/ が動画1本の URL に入るサイトがあるため）
for u in "https://www.tiktok.com/@someone/video/7412345678901234567" "https://mastodon.social/@user/112233" \
         "https://example.com/c/video123" "https://notyoutube.com/@someone"; do
  no_ "YouTube 以外は弾かない: $u" is_collection_url "$u"
done
yes_ "music.youtube.com のプレイリストは弾く" is_collection_url "https://music.youtube.com/playlist?list=PL1"

# --------------------------------------------
section "貼り付けたパスの整形 (_clean_path)"
eq "引用符を外す"                  "$(_clean_path "  '/tmp/a b.mp3'  ")" "/tmp/a b.mp3"
eq "file:// と %20 を戻す"         "$(_clean_path 'file:///tmp/a%20b.mp3')" "/tmp/a b.mp3"
# shellcheck disable=SC2088  # 入力された文字の「~」をそのまま渡している
eq "~ をホームにする"              "$(_clean_path '~/x.mp3')" "${HOME}/x.mp3"
eq "\\ でエスケープされた空白を戻す" "$(_clean_path '/tmp/a\ b.mp3')" "/tmp/a b.mp3"

# --------------------------------------------
section "ファイル名 (_trim_bytes / _unique_path)"
long=$(printf 'あ%.0s' {1..100})   # 300 バイト
t=$(_trim_bytes "$long" 180)
eq "日本語を文字の途中で切らずに 180 バイト以内にする" "$(printf '%s' "$t" | wc -c)" "180"
# 文字の途中で切らないことは、UTF-8 の環境で確かめる（181 バイト指定でも 180 バイト = 60 文字で止まる）
if locale -a 2>/dev/null | grep -qiE '^C\.utf-?8$'; then
  # shellcheck disable=SC2030,SC2031
  eq "181 バイト指定でも文字の途中では切らない" \
     "$( ( export LC_ALL=C.UTF-8; t=$(_trim_bytes "$long" 181); printf '%s' "$t" | wc -c ) )" "180"
  # shellcheck disable=SC2030,SC2031
  eq "バイト数を数えたあとも、文字単位の扱いに戻っている" \
     "$( ( export LC_ALL=C.UTF-8; _byte_len "あい"; x="あい"; echo "$REPLY/${#x}" ) )" "6/2"
fi
d=$(mktemp -d); touch "$d/曲.mp3" "$d/曲 (2).mp3"
eq "同じ名前があれば番号を付ける" "$(_unique_path "$d" 曲 mp3)" "$d/曲 (3).mp3"
rm -rf "$d"

# --------------------------------------------
section "設定ファイルの読み込み (load_config)"
cat > "$CONFIG_FILE" << 'EOF'
SEARCH_COUNT=30
STREAM_FORMAT = 'bv*[height<=720]+ba/b'
CD_MAX_SECONDS=abc
LISTEN_FORMAT=
EVIL=$(touch /tmp/should-not-exist)
EOF
SEARCH_COUNT=15; CD_MAX_SECONDS=4800; LISTEN_FORMAT='ba/b'
load_config
eq "数値の項目を読む"                 "$SEARCH_COUNT" "30"
eq "空白と引用符を許す"               "$STREAM_FORMAT" 'bv*[height<=720]+ba/b'
eq "数字でない値は無視する"           "$CD_MAX_SECONDS" "4800"
eq "空の値は無視する"                 "$LISTEN_FORMAT" "ba/b"
no_ "知らない項目は実行しない"        test -e /tmp/should-not-exist
printf 'SEARCH_COUNT=30 # 多めに\nSTREAM_FORMAT='"'"'best'"'"'   # メモ\n' > "$CONFIG_FILE"; SEARCH_COUNT=15; load_config
eq "値のうしろの # メモ は読み飛ばす（数値）"   "$SEARCH_COUNT" "30"
eq "値のうしろの # メモ は読み飛ばす（引用符）" "$STREAM_FORMAT" "best"
printf 'SEARCH_COUNT=999\n' > "$CONFIG_FILE"; SEARCH_COUNT=15; load_config
eq "範囲外の件数は無視する"           "$SEARCH_COUNT" "15"

# --------------------------------------------
section "CD-Text (_cdtext_str / _write_toc)"
if command -v iconv &>/dev/null; then
  eq "Shift_JIS で表せない文字（絵文字）を除く" "$(_cdtext_str '曲🎵名')" "曲名"
fi
eq "TOC を壊す \" を置き換える"       "$(_cdtext_str 'say "hi"')" "say 'hi'"
toc=$(mktemp)
_write_toc "$toc" "" yes $'/t/01.wav\t一曲目\tA' $'/t/02.wav\t\t'
yes_ "空の CD タイトルは「CD 日付」"      grep -q "TITLE \"CD $(date +%Y-%m-%d)\"" "$toc"
yes_ "空の曲名は「トラック 番号」"        grep -q 'TITLE "トラック 2"' "$toc"
yes_ "アーティストが1人ならその人で埋める" test "$(grep -c 'PERFORMER "A"' "$toc")" -eq 3
rm -f "$toc"

# --------------------------------------------
section "手元のファイルの一覧 (pick_from_folder)"
# 「.」で始まるフォルダの下を指定しても一覧に出る。隠しファイル・隠しフォルダの中身は出ない
d=$(mktemp -d); mkdir -p "$d/.config/music/sub" "$d/.config/music/.hide"
touch "$d/.config/music/a.mp3" "$d/.config/music/sub/b.m4a" "$d/.config/music/.hide/c.mp3" \
      "$d/.config/music/.d.mp3" "$d/.config/music/memo.txt"
out=$( ( fzf() { cat; }; wait_key() { :; }; pick_from_folder "$d/.config/music" >/dev/null 2>&1
         printf '%s\n' "${LOCAL_FILES[@]##*/}" | sort | tr '\n' ' ' ) )
eq "隠しフォルダの下でも一覧に出る（隠しファイルは除く）" "$out" "a.mp3 b.m4a "
rm -rf "$d"

# --------------------------------------------
section "保存先フォルダの一覧 (select_directory)"
# 今のフォルダがリンクでも中が見え（Termux の ~/storage/downloads など）、リンクのフォルダも選べる。
# 隠しフォルダ・ファイル・リンク切れは出ない
d=$(mktemp -d); mkdir -p "$d/real/a b" "$d/real/.hide" "$d/other"; touch "$d/real/file"
ln -s "$d/other" "$d/real/link"; ln -s "$d/none" "$d/real/broken"; ln -s "$d/real" "$d/downloads"
for t in real downloads; do
  out=$( ( fzf() { tail -n +5 >&2; echo "BACK     戻る (変更しない)"; }
           select_directory "$d/$t" 2>&1 >/dev/null | tr '\n' '|' ) )
  eq "中のフォルダとリンクのフォルダが出る（$t）" "$out" "a b|link|"
done
rm -rf "$d"

# --------------------------------------------
section "タグの読み取り (_tag)"
# Opus / OGG はタグが音声の側に付いている。ファイル全体に無ければ、そちらを読む
out=$( ( ffprobe() { case "$*" in *format_tags*) ;; *stream_tags*) echo "曲名" ;; esac; }; _tag x.opus title ) )
eq "ファイル全体に無ければ音声の側のタグを読む" "$out" "曲名"
out=$( ( ffprobe() { case "$*" in *format_tags*) echo "全体" ;; *stream_tags*) echo "音声側" ;; esac; }; _tag x.mp3 title ) )
eq "ファイル全体にあればそちらを使う" "$out" "全体"

# --------------------------------------------
section "まとめて保存の中断 (batch_download)"
# do_download の戻り値: 0 保存 / 1 失敗 / 2 中断 / 3 既にある。中断したら残りはやめる
out=$( ( ask_download_options() { DL_LABEL=x; return 0; }; fzf_menu() { echo "AUDIO    まとめて音声保存"; }
         wait_key() { :; }; n=0
         do_download() { n=$((n + 1)); case "$n" in 1) return 0 ;; 2) return 3 ;; 3) return 2 ;; *) return 0 ;; esac; }
         batch_download $'a\tid1\tnot_live' $'b\tid2\tnot_live' $'c\tid3\tnot_live' $'d\tid4\tnot_live' $'e\tid5\tnot_live' 2>&1 ) )
yes_ "中断したら残りの本数を知らせる"       grep -q "残りの 3 本は保存していません" <<< "$out"
yes_ "保存できた本数・既にあった本数を数える" grep -q "保存: 1 本 / 既にあった: 1 本 / うまくいかなかった: 0 本" <<< "$out"

# --------------------------------------------
section "クリップボード (copy_to_clipboard)"
# wl-copy と xclip の両方が入った X11 では、xclip でコピーできること
printf '#!/bin/sh\nexit 1\n' > "$STUB/wl-copy"
printf '#!/bin/sh\ncat > "%s/clip"\n' "$STUB" > "$STUB/xclip"
chmod +x "$STUB/wl-copy" "$STUB/xclip"
( unset WAYLAND_DISPLAY; DISPLAY=:0 copy_to_clipboard "https://x" )
eq "X11 では wl-copy が入っていても xclip を使う" "$(cat "$STUB/clip" 2>/dev/null)" "https://x"
rm -f "$STUB/clip"
( WAYLAND_DISPLAY=wayland-0 DISPLAY=:0 copy_to_clipboard "https://y" )
eq "wl-copy が失敗したら次を試す"                 "$(cat "$STUB/clip" 2>/dev/null)" "https://y"
rm -f "$STUB/wl-copy" "$STUB/xclip"
if command -v pbcopy &>/dev/null; then :; else
  ( unset WAYLAND_DISPLAY DISPLAY; copy_to_clipboard "z" ); eq "ツールが無ければ失敗を返す" "$?" "1"
fi

# --------------------------------------------
section "yt-dlp の更新方法の案内 (ytdlp_update_cmd)"
mkdir -p "$STUB/pipx/venvs/yt-dlp/bin" "$STUB/pip" "$STUB/bin"
printf '#!/usr/bin/python3\n' > "$STUB/pipx/venvs/yt-dlp/bin/yt-dlp"
printf '#!/usr/bin/python3\n' > "$STUB/pip/yt-dlp"
printf '\x7fELF' > "$STUB/bin/yt-dlp"
chmod +x "$STUB/pipx/venvs/yt-dlp/bin/yt-dlp" "$STUB/pip/yt-dlp" "$STUB/bin/yt-dlp"
# 各ケースは ( ) の中で PATH を差し替える（外の PATH は変えない）
# shellcheck disable=SC2030,SC2031
_cmd() { ( pacman() { return 1; }; PATH="$1:$PATH"; ytdlp_update_cmd ); }
eq "pipx で入れた → pipx upgrade"  "$(_cmd "$STUB/pipx/venvs/yt-dlp/bin")" "pipx upgrade yt-dlp"
eq "pip で入れた → pip install -U" "$(_cmd "$STUB/pip")" 'python3 -m pip install -U "yt-dlp[default]"'
eq "配布バイナリ → yt-dlp -U"      "$(_cmd "$STUB/bin")" "yt-dlp -U"
# shellcheck disable=SC2030,SC2031
eq "pacman で入れた → pacman -Syu" "$( ( pacman() { return 0; }; PATH="$STUB/bin:$PATH"; ytdlp_update_cmd ) )" "sudo pacman -Syu yt-dlp"

# --------------------------------------------
section "JavaScript 実行環境の案内 (notice_js_runtime)"
rm -f "$JS_RUNTIME_NOTICE_FILE"
out=$( ( has_js_runtime() { return 1; }; notice_js_runtime < /dev/null ) )
yes_ "deno が無ければ案内する"        grep -q 'deno' <<< "$out"
out=$( ( has_js_runtime() { return 1; }; notice_js_runtime < /dev/null ) )
eq "案内は一度だけ"                   "$out" ""
( has_js_runtime() { return 0; }; notice_js_runtime )
no_ "deno が入ったら記録を消す（また無くなったら案内する）" test -f "$JS_RUNTIME_NOTICE_FILE"

# --------------------------------------------
section "Android（Termux）対応 — Linux では今までどおり"
# テストは Linux で動かすので、ここまでのテストはすべて「Termux ではない」状態で行っている
# shellcheck disable=SC2016  # $1 などは bash -c の中で展開する
no_  "Linux では Termux 扱いしない"            bash -c 'unset TERMUX_VERSION; PREFIX=/usr; source "$1"; is_termux' _ "${ROOT_DIR}/yt-fzf.sh"
eq   "Linux の保存先の標準は ~/Downloads のまま" "$DEFAULT_DIR" "${HOME}/Downloads"
eq   "Linux では yt-dlp に引数を足さない"       "${#YTDLP_EXTRA_ARGS[@]}" "0"
eq   "Linux では保存場所の案内を出さない"       "$(notice_termux_storage < /dev/null)" ""
TSTUB="$(mktemp -d)"
printf '#!/bin/sh\ncat > "%s/clip"\n' "$TSTUB" > "$TSTUB/termux-clipboard-set"; chmod +x "$TSTUB/termux-clipboard-set"
# shellcheck disable=SC2030,SC2031
( unset WAYLAND_DISPLAY DISPLAY TERMUX_VERSION; PREFIX=/usr; PATH="$TSTUB:$PATH"; copy_to_clipboard "https://l" )
no_  "Linux では termux-clipboard-set を使わない" test -e "$TSTUB/clip"

section "Android（Termux）対応 — Termux のとき"
# shellcheck disable=SC2016  # $1 などは bash -c の中で展開する
yes_ "TERMUX_VERSION があれば Termux"          bash -c 'TERMUX_VERSION=0.118; source "$1"; is_termux' _ "${ROOT_DIR}/yt-fzf.sh"
# shellcheck disable=SC2016  # $1 などは bash -c の中で展開する
yes_ "PREFIX が com.termux なら Termux"        bash -c 'unset TERMUX_VERSION; PREFIX=/data/data/com.termux/files/usr; source "$1"; is_termux' _ "${ROOT_DIR}/yt-fzf.sh"
# shellcheck disable=SC2016
eq   "Termux の保存先の標準はスマホの Download" \
     "$(bash -c 'TERMUX_VERSION=1; source "$1"; echo "$DEFAULT_DIR"' _ "${ROOT_DIR}/yt-fzf.sh" 2>/dev/null)" "${HOME}/storage/downloads"
printf '#!/bin/sh\n' > "$TSTUB/node"; chmod +x "$TSTUB/node"
# shellcheck disable=SC2030,SC2031
eq   "deno が無く node があれば --js-runtimes node を付ける" \
     "$( ( TERMUX_VERSION=1; PATH="$TSTUB"; setup_ytdlp_extra_args; echo "${YTDLP_EXTRA_ARGS[*]}" ) )" "--js-runtimes node"
printf '#!/bin/sh\n' > "$TSTUB/deno"; chmod +x "$TSTUB/deno"
# shellcheck disable=SC2030,SC2031
eq   "deno があれば何も足さない（yt-dlp が deno を使う）" \
     "$( ( TERMUX_VERSION=1; PATH="$TSTUB"; setup_ytdlp_extra_args; echo "${#YTDLP_EXTRA_ARGS[@]}" ) )" "0"
rm -f "$TSTUB/deno"
# shellcheck disable=SC2016  # $1 などは bash -c の中で展開する
yes_ "node があれば JavaScript 実行環境ありとみなす" bash -c 'TERMUX_VERSION=1; source "$1"; PATH="$2:$PATH"; has_js_runtime' _ "${ROOT_DIR}/yt-fzf.sh" "$TSTUB"
# shellcheck disable=SC2030,SC2031
( unset WAYLAND_DISPLAY DISPLAY; TERMUX_VERSION=1; PATH="$TSTUB:$PATH"; copy_to_clipboard "https://t" )
eq   "termux-clipboard-set でコピーする"       "$(cat "$TSTUB/clip" 2>/dev/null)" "https://t"
mkdir -p "$TSTUB/pip"; printf '#!/data/data/com.termux/files/usr/bin/python3\n' > "$TSTUB/pip/yt-dlp"; chmod +x "$TSTUB/pip/yt-dlp"
# shellcheck disable=SC2030,SC2031
eq   "pip で入れた yt-dlp の更新は [default] を付けない" \
     "$( ( TERMUX_VERSION=1; pacman() { return 1; }; PATH="$TSTUB/pip:$PATH"; ytdlp_update_cmd ) )" "pip install -U yt-dlp yt-dlp-ejs"

# 再生: 動画は取り出した URL を am start で動画プレーヤーに渡す
printf '#!/bin/sh\necho "https://direct.example/v"\n' > "$TSTUB/yt-dlp"
printf '#!/bin/sh\necho "$@" > "%s/am.log"\n' "$TSTUB" > "$TSTUB/am"
chmod +x "$TSTUB/yt-dlp" "$TSTUB/am"
# shellcheck disable=SC2030,SC2031
( TERMUX_VERSION=1; wait_key() { :; }; PATH="$TSTUB:$PATH"; play_stream "https://youtu.be/x" video t > /dev/null 2>&1 )
eq   "動画は動画プレーヤーのアプリに渡す" "$(cat "$TSTUB/am.log" 2>/dev/null)" "start -a android.intent.action.VIEW -t video/* -d https://direct.example/v"
# 映像と音声が1つになった形式が無ければ（yt-dlp が何も返さなければ）、動画のページを開く
printf '#!/bin/sh\necho "ERROR: Requested format is not available" >&2\nexit 1\n' > "$TSTUB/yt-dlp"
rm -f "$TSTUB/am.log"
# shellcheck disable=SC2030,SC2031
( TERMUX_VERSION=1; wait_key() { :; }; PATH="$TSTUB:$PATH"; play_stream "https://youtu.be/x" video t > /dev/null 2>&1 )
eq   "渡せる形式が無ければ動画のページを開く" "$(cat "$TSTUB/am.log" 2>/dev/null)" "start -a android.intent.action.VIEW -d https://youtu.be/x"
# 音声は mpv で映像なし再生。yt-dlp の出力は fd 3 で受け取り、標準入力（キーボード）は空けておく
printf '#!/bin/sh\necho DATA\n' > "$TSTUB/yt-dlp"
printf '#!/bin/bash\necho "$*" > "%s/mpv.log"; cat <&3 >> "%s/mpv.log"\n' "$TSTUB" "$TSTUB" > "$TSTUB/mpv"
chmod +x "$TSTUB/yt-dlp" "$TSTUB/mpv"
# shellcheck disable=SC2030,SC2031
( TERMUX_VERSION=1; wait_key() { :; }; PATH="$TSTUB:$PATH"; play_stream "https://youtu.be/x" audio t > /dev/null 2>&1 < /dev/null )
yes_ "音声は映像なしで再生する"        grep -q -- '--vid=no' "$TSTUB/mpv.log"
yes_ "音声のデータは fd 3 で mpv に渡す" grep -qx 'DATA' "$TSTUB/mpv.log"
# 手元のファイルの再生: mpv の画面出力は画面のまま（ファイルに向けるとキー操作が効かなかった）
printf '#!/bin/bash\necho MPVOUT\n' > "$TSTUB/mpv"; chmod +x "$TSTUB/mpv"
# shellcheck disable=SC2030,SC2031,SC2329
( TERMUX_VERSION=1; wait_key() { :; }; clear() { :; }; PATH="$TSTUB:$PATH"
  play_local /tmp/a.mp3 > "$TSTUB/screen" 2>&1 < /dev/null; cat "$TSTUB/screen" "$TEMP_PLAYLOG" > "$TSTUB/both"
  grep -c MPVOUT "$TEMP_PLAYLOG" > "$TSTUB/inlog" )
yes_ "mpv の出力は画面に出す"            grep -q MPVOUT "$TSTUB/screen"
eq   "mpv の出力を記録ファイルに向けない" "$(cat "$TSTUB/inlog")" "0"
rm -rf "$TSTUB"

# --------------------------------------------
section "字幕 (fetch_subtitles / _sub_lang_meta)"
eq "ja は jpn 日本語"       "$(_sub_lang_meta ja)" "jpn 日本語"
eq "en-US は eng English"   "$(_sub_lang_meta en-US)" "eng English"
eq "ほかの言語は und"       "$(_sub_lang_meta fr)" "und fr"
SSTUB="$(mktemp -d)"; SDIR="$(mktemp -d)"
# 偽の yt-dlp: -P と -o から字幕ファイルの名前を作る（本物と同じく「名前.言語.srt」）
cat > "$SSTUB/yt-dlp" << 'STUB'
#!/bin/bash
while [ $# -gt 0 ]; do case "$1" in -P) d="$2"; shift ;; -o) o="$2"; shift ;; esac; shift; done
[ -n "${NO_SUBS:-}" ] && exit 0
b="${o%.%(ext)s}"; b="${b//%%/%}"
for l in ja en-US; do printf '1\n00:00:00,000 --> 00:00:00,500\nこんにちは\n' > "$d/$b.$l.srt"; done
STUB
chmod +x "$SSTUB/yt-dlp"
saved="$SDIR/曲 [0-00_1-00] 100%.mp4"
# 偽の ffmpeg（失敗する）: 字幕ファイルを見つけられたかを、失敗時の一覧の表示で確かめる
printf '#!/bin/sh\nexit 1\n' > "$SSTUB/ffmpeg"; chmod +x "$SSTUB/ffmpeg"
# shellcheck disable=SC2030,SC2031
out=$( ( DL_SUBS=embed; PATH="$SSTUB:$PATH"; fetch_subtitles "https://youtu.be/x" "$saved" 2>&1 ) )
yes_ "名前に [ ] や % があっても字幕ファイルを見つける" grep -q "曲 \[0-00_1-00\] 100%.ja.srt" <<< "$out"
yes_ "動画に入れられなかったら、字幕ファイルは横に残す" test -f "$SDIR/曲 [0-00_1-00] 100%.en-US.srt"
rm -f "$SDIR"/*.srt "$SSTUB/ffmpeg"
# shellcheck disable=SC2030,SC2031
out=$( ( DL_SUBS=embed; NO_SUBS=1; export NO_SUBS; PATH="$SSTUB:$PATH"; fetch_subtitles "https://youtu.be/x" "$saved" 2>&1; echo "rc=$?" ) )
yes_ "字幕が無い動画は、そう知らせて成功扱い" grep -q "字幕がありませんでした" <<< "$out"
yes_ "字幕が無くても失敗にしない"            grep -q "rc=0" <<< "$out"
if command -v ffmpeg &>/dev/null && command -v ffprobe &>/dev/null; then
  ffmpeg -nostdin -hide_banner -loglevel error -f lavfi -i "sine=duration=1" -c:a aac "$saved"
  # shellcheck disable=SC2030,SC2031
  ( DL_SUBS=embed; PATH="$SSTUB:$PATH"; fetch_subtitles "https://youtu.be/x" "$saved" > /dev/null 2>&1 )
  eq  "EMBED: 字幕を2言語入れる（言語の印つき）" \
      "$(ffprobe -v error -select_streams s -show_entries stream_tags=language -of csv=p=0 "$saved" | tr '\n' ' ')" "jpn eng "
  no_ "EMBED: 入れたあとの字幕ファイルは消す" test -f "$SDIR/曲 [0-00_1-00] 100%.ja.srt"
fi
rm -rf "$SSTUB" "$SDIR"
# 字幕の質問は VIDEO のときだけ（各メニューで先頭の選択肢を選んだことにする）
# shellcheck disable=SC2030,SC2031
hv=$( ( fzf_menu() { echo "$1" >&2; echo "$2"; }; ask_download_options video no ) 2>&1 >/dev/null )
# shellcheck disable=SC2030,SC2031
ha=$( ( fzf_menu() { echo "$1" >&2; echo "$2"; }; ask_download_options audio no ) 2>&1 >/dev/null )
yes_ "VIDEO では字幕を聞く"   grep -q "字幕" <<< "$hv"
no_  "AUDIO では字幕を聞かない" grep -q "字幕" <<< "$ha"

# --------------------------------------------
section "ファイル名の整理 (FNAME_ARGS)"
# yt-dlp の Python モジュールがあるときだけ（GitHub Actions では tests/compat.sh で確かめる）
if python3 -c 'import yt_dlp' 2>/dev/null; then
  while IFS= read -r line; do
    case "$line" in OK\ *) ok "${line#OK }" ;; *) ng "${line#NG }" ;; esac
  done < <(python3 "${ROOT_DIR}/tests/fname_cases.py" "${FNAME_ARGS[@]}" 2>&1)
else
  printf '  （yt-dlp の Python モジュールが無いので飛ばします）\n'
fi
eq "保存の名前は整理した fname を使う" "$( ( fzf_menu() { echo "$2"; }; ask_download_options audio no; echo "$DL_OUTPUT_TMPL" ) | tail -1 )" "%(fname).${TITLE_MAX_BYTES}B.%(ext)s"

# --------------------------------------------
section "URL を渡して起動 (open_url_menu / main URL)"
# 操作メニューは偽物にして、どの URL で開いたかだけを見る
# shellcheck disable=SC2030,SC2031
u_menu() { ( show_action_menu() { echo "MENU $1 | $3"; }; wait_key() { :; }; open_url_menu "$1" ) 2>&1; }
eq "動画の URL は操作メニューを開く" "$(u_menu "https://youtu.be/abc?si=xyz")" "MENU https://youtu.be/abc?si=xyz | URL 指定の動画"
eq "前後の空白・改行は取る" "$(u_menu $' https://youtu.be/abc\n')" "MENU https://youtu.be/abc | URL 指定の動画"
eq "空なら何もしない" "$(u_menu "")" ""
yes_ "プレイリストの URL は案内だけ" grep -q "対応していません" <<< "$(u_menu "https://www.youtube.com/playlist?list=PL1")"
no_  "プレイリストの URL では操作メニューを開かない" grep -q "MENU" <<< "$(u_menu "https://www.youtube.com/playlist?list=PL1")"
# main を通す（依存チェックなどは偽物。メインメニューでは EXIT を選んだことにする）
# shellcheck disable=SC2030,SC2031
u_main() {
  ( check_dependency() { :; }; notice_js_runtime() { :; }; notice_termux_storage() { :; }
    clear() { :; }; show_action_menu() { echo "MENU $1"; }
    fzf_menu() { echo "MAIN" >&2; echo "EXIT     終了"; }
    main "$@" ) 2>&1
}
eq "yt-fzf URL で、その動画の操作メニューから始まり、戻るとメインメニュー" "$(u_main "https://www.youtube.com/watch?v=abc")" $'MENU https://www.youtube.com/watch?v=abc\nMAIN'
eq "URL なしなら今までどおりメインメニューから" "$(u_main)" "MAIN"
eq "URL でもオプションでもないものは今までどおり断る" "$( (main "abc") 2>&1 | head -1 )" "不明なオプション: abc"
yes_ "ヘルプに URL の使い方が載る" grep -q "URL       その動画の操作メニュー" <<< "$(show_help)"

# --------------------------------------------
section "画面を使わない使い方 (--search / --save / --listen)"
CSTUB="$(mktemp -d)"
# 偽物の yt-dlp: 引数を記録し、検索なら決まった 2 行を出す。-o - なら音の代わりの文字を出す
cat > "$CSTUB/yt-dlp" <<NISE
#!/usr/bin/env bash
echo "yt-dlp \$*" >> "$CSTUB/log"
case "\$*" in
  *ytsearch*) printf '[ch] 曲 [3:00]\\tid1\\t\\n[ch] 配信 []\\tid2\\tis_live\\n' ;;
  *"-o -"*) echo SOUND ;;
esac
NISE
# 偽物の mpv: 引数と受け取った中身を記録し、MPV_RC で終わる
cat > "$CSTUB/mpv" <<NISE
#!/usr/bin/env bash
echo "mpv \$* | \$(cat)" >> "$CSTUB/log"
exit \${MPV_RC:-0}
NISE
chmod +x "$CSTUB/yt-dlp" "$CSTUB/mpv"
# shellcheck disable=SC2030,SC2031
c_run() { ( PATH="$CSTUB:$PATH"; "$@" ) 2>&1; }
eq "検索結果は「表示<TAB>ID<TAB>状態」で、配信中には印を付ける" "$(c_run search_youtube "沖縄 民謡")" \
  "$(printf '[ch] 曲 [3:00]\tid1\tnot_live\n[LIVE] [ch] 配信\tid2\tis_live')"
yes_ "検索の言葉と件数を yt-dlp に渡す" grep -qF "ytsearch${SEARCH_COUNT}:沖縄 民謡" "$CSTUB/log"
# 保存: do_download を偽物にして、決まった設定で呼ばれるかを見る
# shellcheck disable=SC2030,SC2031,SC2329
c_save() { ( do_download() { echo "DL $1 $2 $3 $4 | ${DL_FORMAT_ARGS[*]} | $DL_DO_NORM $DL_SUBS ${#DL_SECTION_ARGS[@]}"; return 3; }; cli_save "$@"; echo "rc=$?" ) 2>&1; }
eq "--save audio は M4A（変換なし）でいつもの保存先へ" "$(c_save audio "https://youtu.be/a")" \
  "$(printf 'DL https://youtu.be/a audio %s no | -x --audio-format m4a --audio-quality 0 -S acodec:m4a | 0 none 0\nrc=3' "$TARGET_DIR")"
eq "--save video は 1080p の MP4" "$(c_save video "https://youtu.be/a" | head -1)" \
  "DL https://youtu.be/a video $TARGET_DIR no | -S res:1080,vcodec:h264,acodec:m4a --merge-output-format mp4 | 0 none 0"
yes_ "--save の種類が違えば使い方を出して 1" grep -q "使い方.*rc=1" <<< "$(c_save mp3 "https://youtu.be/a" | tr '\n' ' ')"
yes_ "--save にプレイリストの URL は 1" grep -q "対応していません.*rc=1" <<< "$(c_save audio "https://www.youtube.com/playlist?list=PL1" | tr '\n' ' ')"
yes_ "--save に URL が無ければ 1" grep -q "rc=1" <<< "$(c_save audio "")"
eq "--save audio mp3 は MP3 に変換" "$(c_save audio "https://youtu.be/a" mp3 | head -1)" \
  "DL https://youtu.be/a audio $TARGET_DIR no | -x --audio-format mp3 --audio-quality 0 | 0 none 0"
eq "--save audio flac は FLAC" "$(c_save audio "https://youtu.be/a" flac | head -1)" \
  "DL https://youtu.be/a audio $TARGET_DIR no | -x --audio-format flac --audio-quality 0 | 0 none 0"
eq "--save video 720 は 720p" "$(c_save video "https://youtu.be/a" 720 | head -1)" \
  "DL https://youtu.be/a video $TARGET_DIR no | -S res:720,vcodec:h264,acodec:m4a --merge-output-format mp4 | 0 none 0"
eq "--save video best は最高画質" "$(c_save video "https://youtu.be/a" best | head -1)" \
  "DL https://youtu.be/a video $TARGET_DIR no | -S res,fps,vcodec,acodec --merge-output-format mp4 | 0 none 0"
yes_ "--save に知らない形式は 1" grep -q "知らない形式・画質です: ogg.*rc=1" <<< "$(c_save audio "https://youtu.be/a" ogg | tr '\n' ' ')"
yes_ "--save で音声に動画の画質は 1" grep -q "rc=1" <<< "$(c_save audio "https://youtu.be/a" 720)"
# メニューで選んだときも、今までと同じ設定になる（各メニューで選ぶ答えを順に渡す）
# shellcheck disable=SC2030,SC2031,SC2329
# （fzf_menu は $( ) の中で呼ばれるので、何番目の答えかはファイルに覚えておく）
c_menu() { ( kotae=("$@"); kazu="$(mktemp)"; echo 1 > "$kazu"
  fzf_menu() { local i; i=$(cat "$kazu"); echo "${kotae[$i]}"; echo $((i + 1)) > "$kazu"; }
  ask_download_options "${kotae[0]}" no; echo "${DL_FORMAT_ARGS[*]}"; rm -f "$kazu" ); }
eq "メニューの 720p" "$(c_menu video "NO       正規化しない" "720p / MP4" "NONE     字幕なし")" \
  "-S res:720,vcodec:h264,acodec:m4a --merge-output-format mp4"
eq "メニューの M4A" "$(c_menu audio "NO       正規化しない" "M4A      YouTube の元データのまま（劣化なし）")" \
  "-x --audio-format m4a --audio-quality 0 -S acodec:m4a"
eq "メニューの MP3 と音量正規化は、変換の中で正規化する" "$(c_menu audio "YES      正規化する" "MP3      どの機器でも再生できる")" \
  "-x --audio-format mp3 --audio-quality 0 --postprocessor-args ExtractAudio:-af $LOUDNORM_FILTER -ar 48000"
# 再生: yt-dlp の出力を mpv に流し、表示・キー操作なしで音だけ鳴らす
: > "$CSTUB/log"
eq "--listen は mpv が止められた（4）なら 0" "$(MPV_RC=4 c_run cli_listen "https://youtu.be/a"; echo "rc=$?")" "rc=0"
yes_ "--listen は表示なし・映像なしで、yt-dlp の出力を受け取る" grep -q -- "--vid=no --terminal=no .* - | SOUND" "$CSTUB/log"
yes_ "--listen は LISTEN の形式で取る" grep -qF -- "-f $LISTEN_FORMAT" "$CSTUB/log"
eq "--listen は mpv の失敗を返す" "$(MPV_RC=2 c_run cli_listen "https://youtu.be/a" >/dev/null; echo "rc=$?")" "rc=2"
eq "--listen に URL が無ければ 1" "$(c_run cli_listen "" >/dev/null; echo "rc=$?")" "rc=1"
# main から呼べる（メニューは開かない）
# shellcheck disable=SC2030,SC2031,SC2329
c_main() { ( PATH="$CSTUB:$PATH"; check_dependency() { :; }; fzf_menu() { echo "MENU"; }; main "$@" ); echo "rc=$?"; }
eq "yt-fzf --search で結果だけ出して終わる" "$(c_main --search "x" | tail -1)" "rc=0"
eq "yt-fzf --search はメニューを開かない" "$(c_main --search "x" | grep -c MENU)" "0"
eq "yt-fzf --search に言葉が無ければ 1" "$(c_main --search 2>/dev/null | tail -1)" "rc=1"
printf '#!/bin/sh\nexit 1\n' > "$CSTUB/yt-dlp"
eq "--search は yt-dlp が失敗したら 0 以外を返す" "$(c_main --search "x" | tail -1)" "rc=1"
yes_ "ヘルプに --save が載る" grep -q -- "--save audio URL" <<< "$(show_help)"
rm -rf "$CSTUB"

# --------------------------------------------
section "保存の作業フォルダと重なる名前 (_do_download / _place_file)"
KSTUB="$(mktemp -d)"; KDIR="$(mktemp -d)"
# 偽の yt-dlp: 本物と同じように、作業フォルダに作って、動画の情報とパスを記録する。
# 題名はどの動画でも同じ。URL の最後の「=」のあとを ID にし、ファイルの中身は URL にする
cat > "$KSTUB/yt-dlp" << 'STUB'
#!/bin/bash
echo run >> "$KLOG"
while [ $# -gt 0 ]; do case "$1" in
  -P) d="$2"; shift ;; -o) o="$2"; shift ;; --audio-format) e="$2"; shift ;;
  --print-to-file) case "$2" in before*) b="$3" ;; *) a="$3" ;; esac; shift 2 ;; esac; url="$1"; shift; done
id="${url##*=}"; w="$d/$id-${o#*-}"; w="${w%/*}/曲.${e:-mp4}"
mkdir -p "${w%/*}"; printf '%s\t%s\n' "${KSRC:-webm}" "$w" >> "$b"
printf '%s' "$url" > "$w"; printf '%s\t%s\t%s\n' "$url" "$id" "$w" >> "$a"
STUB
chmod +x "$KSTUB/yt-dlp"; export KLOG="$KSTUB/log"; : > "$KLOG"
# shellcheck disable=SC2030,SC2031,SC2329
k_save() { ( PATH="$KSTUB:$PATH"; TARGET_DIR="$KDIR"; _tag() { [ "$2" == comment ] && cat "$1"; }
  normalize_file() { echo "NORM"; }
  set_default_download_options "$1" "${3:-}"; DL_NORM_IN_CONVERT="${KNORM:-}"
  do_download "https://www.youtube.com/watch?v=$2" "$1" "$KDIR" no; echo "rc=$?" ) 2>&1; }
yes_ "1 本目は題名のまま保存する" grep -q "rc=0" <<< "$(k_save audio AAAAAAAAAAA)"
yes_ "題名が同じ別の動画も保存する" grep -q "rc=0" <<< "$(k_save audio BBBBBBBBBBB)"
eq   "2 本目は動画の ID を付け、1 本目はそのまま" "$(cat "$KDIR/曲.m4a") $(cat "$KDIR/曲 [BBBBBBBBBBB].m4a")" \
     "https://www.youtube.com/watch?v=AAAAAAAAAAA https://www.youtube.com/watch?v=BBBBBBBBBBB"
n=$(grep -c run "$KLOG")
yes_ "同じ動画をもう一度なら 3" grep -q "rc=3" <<< "$(k_save audio BBBBBBBBBBB)"
eq   "そのとき yt-dlp は呼ばない" "$(grep -c run "$KLOG")" "$n"
rm -f "$SAVED_LOG"
yes_ "記録が無くても、同じ動画なら上書きも重複もしない（3）" grep -q "rc=3" <<< "$(k_save audio AAAAAAAAAAA)"
eq   "ファイルは 2 つのまま" "$(find "$KDIR" -type f | wc -l | tr -d ' ')" "2"
yes_ "別の形式なら保存する" grep -q "rc=0" <<< "$(k_save audio AAAAAAAAAAA mp3)"
yes_ "先に保存した M4A は残る" test -f "$KDIR/曲.m4a"
rm -f "$KDIR/曲.m4a"
yes_ "ファイルを消したら、もう一度保存できる" grep -q "rc=0" <<< "$(k_save audio AAAAAAAAAAA)"
no_  "作業フォルダは残さない" test -e "$KDIR/$WORK_DIR_NAME"
yes_ "元データが初めから MP3 なら、あとから正規化する" grep -q NORM <<< "$(KSRC=mp3 KNORM=mp3 k_save audio CCCCCCCCCCC mp3)"
no_  "変換の中で正規化したときは、もう一度はしない" grep -q NORM <<< "$(KNORM=mp3 k_save audio DDDDDDDDDDD mp3)"
eq   "youtu.be と watch?v= は同じ動画とみなす" "$(_saved_key "https://youtu.be/AAAAAAAAAAA?si=x")" "$(_saved_key "https://www.youtube.com/watch?v=AAAAAAAAAAA&list=PL1")"
rm -rf "$KSTUB" "$KDIR"; unset KLOG

# --------------------------------------------
section "翻訳の字幕 (_drop_translated_subs)"
d=$(mktemp -d); touch "$d/曲.ja.srt" "$d/曲.ja-en.srt" "$d/曲.en-US.srt"
_drop_translated_subs "曲" ja en "$d/曲.ja-en.srt" "$d/曲.ja.srt"
eq  "ふつうの日本語字幕があれば翻訳は使わない" "${REPLY_SUBS[*]##*/}" "曲.ja.srt"
no_ "使わない翻訳の字幕ファイルは消す" test -e "$d/曲.ja-en.srt"
touch "$d/曲.ja-en.srt"
_drop_translated_subs "曲" ja en "$d/曲.ja-en.srt"
eq  "翻訳しか無ければ使う" "${REPLY_SUBS[*]##*/}" "曲.ja-en.srt"
rm -rf "$d"

# --------------------------------------------
if command -v ffmpeg &>/dev/null && command -v ffprobe &>/dev/null; then
  section "加工で引き継ぐもの (convert_local_file)"
  d=$(mktemp -d); ff=(ffmpeg -nostdin -loglevel error -y)
  if "${ff[@]}" -f lavfi -i sine=d=1 -metadata title=曲A -metadata artist=歌手B -c:a libopus "$d/a.opus" 2>/dev/null; then
    for k in mp3 m4a flac; do
      convert_local_file "$d/a.opus" "$d/o.$k" "$k" "" "" "" 2>/dev/null
      eq "Opus → $k で曲名・アーティストを引き継ぐ" "$(_tag "$d/o.$k" title)/$(_tag "$d/o.$k" artist)" "曲A/歌手B"
    done
  fi
  printf '1\n00:00:00,000 --> 00:00:05,000\nこんにちは\n' > "$d/s.srt"
  if "${ff[@]}" -f lavfi -i testsrc=d=6:s=64x64 -f lavfi -i sine=d=6 -i "$d/s.srt" -map 0 -map 1 -map 2 \
       -c:v libx264 -c:a aac -c:s mov_text -metadata:s:s:0 language=jpn "$d/v.mp4" 2>/dev/null; then
    convert_local_file "$d/v.mp4" "$d/v2.mp4" same "" "" volume=3dB 2>/dev/null
    eq "音量を変えても字幕が残る" "$(ffprobe -v error -select_streams s -show_entries stream_tags=language -of csv=p=0 "$d/v2.mp4")" "jpn"
    convert_local_file "$d/v.mp4" "$d/v3.mp4" same 1 3 "" 2>/dev/null
    yes_ "切り出しても字幕が残る" _has_subs "$d/v3.mp4"
    eq "切り出した長さは変わらない" "$(_duration "$d/v3.mp4")" "3"
  fi
  rm -rf "$d"
fi

# --------------------------------------------
section "版の一致"
eq "yt-fzf.sh の VERSION と PKGBUILD の pkgver が同じ" "$VERSION" "$(sed -n 's/^pkgver=//p' "${ROOT_DIR}/PKGBUILD")"

printf '\n結果: 成功 %d 件 / 失敗 %d 件\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
