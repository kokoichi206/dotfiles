---
name: search-past-sessions
description: 過去の Claude Code と Codex のセッションをキーワード検索し、経緯・結論の確認や resume コマンドの提示を行う。過去の議論・決定を記憶で答えず、ログを検索してから答える。トリガー - 前のセッション, 〜してたセッション探して, どのセッションでやってたっけ, resume したい, あの続き, セッションなかったっけ, 前にやってたやつ, なんで〜だっけ, 結論どうなったんだっけ, 前に話したよね, あれどうなったっけ, 何をやろうとしてたか
---

# 過去セッション検索 + resume

「前に〜してたセッション」をキーワードで探し、日時・冒頭プロンプト・プロジェクトを一覧化して、
resume コマンドまで提示する。Claude Code と Codex のどちらから呼ばれても、両方のログを探す。
問いが「どの Orca の workspace でやっていたか」なら、`orca worktree ps` で workspace ごとの PR と各エージェントの直近のやりとりを見る。

## Claude Code のセッションログ

- 置き場所: `~/.claude/projects/<encoded-path>/<session-id>.jsonl`
  - `<encoded-path>` はプロジェクト絶対パスの `/` と `.` を `-` に置換したもの
    （例: `-Users-kokoichi206-ghq-github-com-kokoichi206-dotfiles`）。
  - `<session-id>` は jsonl のファイル名（拡張子除く）で、そのまま resume に使える。
- 1 行 1 JSON。人間の発話は `.type == "user"` の `.message.content`。
  `content` は string または block 配列で、配列のときは `.type == "text"` の要素だけが発話
  （`tool_result` block は人間発話ではない）。
- **`<project>/<session-id>/subagents/` 配下の jsonl はサブエージェントのログなので検索対象から除外する。**
  glob をトップレベル（`~/.claude/projects/*/*.jsonl`）に限定すれば自然に除外される。

## Codex のセッションログ

- 置き場所: `~/.codex/sessions/YYYY/MM/DD/` の `rollout-<時刻>-<id>` で始まるファイル。
  アーカイブしたセッション（`codex archive` など）は、古さに関係なく `~/.codex/archived_sessions/` に移る。
  - どちらにも平文の `.jsonl` と zstd 圧縮の `.jsonl.zst` が混在する。
    `zstd -dcqf <file>` は圧縮ファイルを展開し、平文はそのまま出すので、jq にはこれを通して渡す。
  - ディレクトリとファイル名の時刻はローカル時刻、各行の `timestamp` は UTC。
  - 1 つのセッションが `_<segment>` 付きの複数ファイルに分かれることがある。
    `session_meta` の `id` が同じファイルは 1 セッションとしてまとめ、開始日時と冒頭の発話は最も早いファイルから取る。
- 1 行 1 JSON。先頭の `.type == "session_meta"` の `.payload` に `id`（resume に使う）・`timestamp`・`cwd`・`originator`・`source` がある。
  利用者が対話したセッションを探すときは、次の 2 種類を除く。
  - `source` が `"exec"` のもの（他のエージェントが `codex exec` で相談・レビューに使った実行）
  - `source` が `subagent` キーを持つもの（subagent・guardian・review のログで、親エージェントが書いた依頼文が発話として残る）
- 人間の発話は `.type == "event_msg"` の行にある。
  - `.payload.type == "item_completed"` かつ `.payload.item.type == "UserMessage"` の行では、`.payload.item.content[]` のうち `.type == "text"` の要素。
  - 古いバージョンの Codex が書いた記録では、`.payload.type == "user_message"` の行の `.payload.message`。
  - `.type == "response_item"` の user メッセージには AGENTS.md や環境情報の自動注入も入るので、発話の抽出に使わない。

## Orca から起動したセッション

Orca が送る定型文も、人間の発話と同じ形で記録される。
英語で Orca・orchestration・coordinator・SOUL.md などに触れる書き出しは、人間の発話として要約しない。
前置きのあとに本文が続く場合は、本文だけを使う。主な書き出しは次のとおり。

- `You are working inside Orca`
- `You have 1 orchestration message`
- `Please carry out this task from my Orca coordinator`
- `──── From:`
- `[Orca:`
- `[Your SOUL.md was updated`

## 手順

1. **キーワードで検索する**
   - ユーザーの発話から検索語を決める（日本語・英語両方でヒットしうるので、固有名詞があればそれを優先する）。

     ```bash
     rg -l -i '<keyword>' ~/.claude/projects/*/*.jsonl
     # 圧縮ファイルを読むため -z を付ける。-z と -l の組み合わせはディレクトリの並列検索で一致を取りこぼすので、-c で数えてファイル名を取る
     rg -z -c -i '<keyword>' ~/.codex/sessions/ ~/.codex/archived_sessions/ | sed 's/:[0-9]*$//'
     ```

   - ヒットが多すぎる場合はキーワードを足すか期間で絞る。
     Claude Code は `ls -t` や `find -newermt`、Codex は日付のディレクトリ（`~/.codex/sessions/YYYY/MM/DD/`）やファイル名の時刻で絞る。
   - Codex は自動注入や他エージェントの出力にもキーワードが出るので、次の手順で人間の発話を確かめてから候補にする。

2. **ヒットしたセッションの概要を取る**
   - 各ファイルについて、開始日時と冒頭の人間プロンプトを抽出する。

     ```bash
     # Claude Code: 開始日時
     jq -r 'select(.timestamp) | .timestamp' <file> | head -1

     # Claude Code: 冒頭の人間プロンプト（1 件目）
     jq -r 'select(.type == "user" and ((.isSidechain // false) | not))
            | .message.content
            | if type == "string" then . else (map(select(.type == "text") | .text) | join(" ")) end
            | select(length > 0)' <file> | head -5

     # Codex: 開始日時・起動元・source・cwd・id
     zstd -dcqf <file> 2>/dev/null \
       | jq -r 'select(.type == "session_meta") | .payload | [.timestamp, .originator, (.source | tostring), .cwd, .id] | @tsv' | head -1

     # Codex: 冒頭の人間プロンプト
     zstd -dcqf <file> 2>/dev/null \
       | jq -r 'select(.type == "event_msg")
                | if .payload.type == "user_message" then .payload.message
                  elif .payload.type == "item_completed" and .payload.item.type == "UserMessage"
                  then (.payload.item.content[] | select(.type == "text") | .text)
                  else empty end' | head -5
     ```

3. **一覧化して提示する**
   - 「日時 / ツール（Claude Code か Codex） / プロジェクト（Claude Code は encoded-path を復元したパス、Codex は `cwd`） / 冒頭プロンプトの要約 / session id」の形で列挙し、
     どれが探していたものか特定できる情報を出す。
   - 経緯や結論を答えるときは、ログに出た PR・ブランチ・issue の今の状態を `gh` / `git` で確かめ、ログの時点の記述と分けて報告する。

4. **resume コマンドを提示する**
   - resume は **そのセッションのプロジェクトディレクトリで実行する**。

     ```bash
     # Claude Code のセッション
     cd <プロジェクトパス>
     claude --resume <session-id>

     # Codex のセッション（Codex の cwd に移動してから）
     cd <cwd>
     codex resume <id>
     ```

   - Codex の `codex exec` のセッションに続けて依頼するときは `codex exec resume <id> "<依頼>"` を使う。
   - 候補が 1 つに絞れないときは、上の一覧を提示してユーザーに選んでもらう。
