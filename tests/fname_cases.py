"""yt-fzf.sh の FNAME_ARGS（ファイル名の整理）を、yt-dlp 自身の仕組みで例に当てはめて確かめる。

使い方: python3 tests/fname_cases.py FNAME_ARGS の中身...
（tests/unit.sh と tests/compat.sh から呼ばれる。yt-dlp の Python モジュールが必要）
結果を「OK 説明」「NG 説明: 期待 / 実際」の形で1行ずつ出す。
"""
import sys

import yt_dlp
from yt_dlp.postprocessor.metadataparser import MetadataParserPP

# (元のタイトル, 期待するファイル名の部分, 説明)
CASES = [
    ('【公式】米津玄師 - Lemon 【MV】 🍋✨ #米津玄師 #Lemon', '米津玄師 - Lemon', '絵文字・【公式】【MV】・#タグを取る'),
    ('猫がかわいすぎる😻【4K】#shorts', '猫がかわいすぎる', 'くっついた飾りも取る'),
    ('【ドラクエ】レベル上げ (Official Music Video)', '【ドラクエ】レベル上げ', '中身のある【】は残す'),
    ('Song [Lyric Video] (HD)', 'Song', '英語の飾りも取る'),
    ('C# 入門 ｜ 第1回', 'C# 入門 ｜ 第1回', '「C#」の # は取らない'),
    ('ゼルダ実況 #1', 'ゼルダ実況 #1', '「#1」のような番号は残す（続きものが同じ名前にならない）'),
    ('ゼルダの伝説 #12 ボス戦 #ゼルダ #4K', 'ゼルダの伝説 #12 ボス戦', '番号は残し、ハッシュタグは取る'),
    ('実況＃３【後編】', '実況＃３【後編】', '全角の番号も残す'),
    ('#shorts #cat', '#shorts', '先頭のハッシュタグは残す（空にしない）'),
    ('【MV】', '【MV】', '全部取ると空になるときは元のタイトル'),
    ('ニュース｜　速報　 ｜ ', 'ニュース｜ 速報', '空白をまとめ、うしろの区切りを取る'),
    ('あ' * 80, 'あ' * 60 + '…', '60 文字より長いと切って「…」'),
]

o = yt_dlp.parse_options(sys.argv[1:] + ['--ignore-config', 'https://x.invalid/'])
actions = [p['actions'] for p in o.ydl_opts['postprocessors'] if p['key'] == 'MetadataParser']
if not actions:
    print('NG FNAME_ARGS が yt-dlp の設定として読み込めなかった')
    sys.exit(0)
with yt_dlp.YoutubeDL({'quiet': True}) as ydl:
    for title, want, note in CASES:
        info = {'title': title, 'id': 'x'}
        for a in actions:
            _, info = MetadataParserPP(ydl, a).run(info)
        got = info.get('fname')
        if got == want and info['title'] == title:
            print(f'OK {note}')
        else:
            print(f'NG {note}: 期待 [{want}] / 実際 [{got}]（タイトル: {info["title"]}）')
