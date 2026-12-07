---
description: devbox開発環境のルールとベストプラクティス
globs:
  - devbox.json
  - process-compose.yaml
  - justfile
  - just/*.just
  - .envrc
---

# devbox開発環境ルール

## 基本原則

- このプロジェクトの主要開発環境はdevboxである
- 全てのツール（Ruby, Node.js, PostgreSQL, Redis等）はdevbox経由で実行すること
- Docker環境は従来互換として残しているが、日常開発ではdevboxを使用する

## コマンド実行パターン

- justコマンド: `just <name>` → devbox経由で実行される（定義は `justfile` と `just/*.just`、一覧は `just`）
- 名前空間付きのレシピは `just db migrate` のように空白区切りで実行する（`just db::migrate` も同じ）
- 直接実行: `devbox run <script>` でdevbox.jsonのscriptsを呼び出す
- devboxシェル内: `devbox shell` に入れば直接コマンド実行可能
- Docker環境: `Dockerfile` / `docker-compose.yml` は残っているが、just の入口はない

## サービス管理

- `just tui`: 全サービスをTUIモードで起動（PostgreSQL, Redis, Rails, jobs, JS, CSS）
- `just up`: バックグラウンドで起動（非TTY環境ではこちらを使う）
- `just down`: サービス停止
- `just status` / `just health`: サービス状態とHTTP応答の確認
- `just recover` / `just recover-force`: Terminating/Pending や孤児プロセスからの復旧
- PostgreSQLはdevboxプラグインが自動管理

## パッケージ追加

- 新しいシステム依存パッケージは `devbox.json` の `packages` に追加する
- `devbox search <package>` でパッケージ名とバージョンを検索

## Rubyバージョン更新時の注意

- devbox の Ruby をパッチ更新しても、`BUNDLE_PATH`（`.devbox/virtenv/bundle`）に残った**ネイティブ拡張は古い Ruby の dylib にリンクされたまま**で、`bundle install` だけでは再コンパイルされない（gem のバージョンが変わらないため）
- この状態で起動すると `rails` / `jobs` プロセスが `LoadError: linked to incompatible ... libruby-<旧version>.dylib` でクラッシュループする。Rails のロガー初期化より前に落ちるため `log/development.log` には何も残らず原因が分かりにくい
- 対処: 以下を実行してネイティブ拡張を強制的に再コンパイルする

```bash
rm -rf .devbox/virtenv/bundle/ruby/<abi>   # 例: 4.0.0
rm -rf .devbox/virtenv/bootsnap/bootsnap
devbox run -- bash -c "bundle install"
```

- `.ruby-version` / `devbox.json` の `ruby`（ローカル flake のときは `nix/ruby/flake.nix`）/ `Dockerfile` の `FROM ruby:` は3箇所セットで更新する
- Gemfile の `ruby file: '.ruby-version'` がパッチ番号まで照合するため、devbox の Ruby が `.ruby-version` と一致しないと `bundle` が動かない
- nixhub（`devbox search`）の索引は nixpkgs 本体より遅れることがある。必要なパッチ版が nixhub にないときは、
  `devbox.json` の `ruby` を nixpkgs のコミット指定（`"github:NixOS/nixpkgs/<commit>#ruby_4_0": ""`）に置き換える
  - nixpkgs に入っているバージョンは `pkgs/development/interpreters/ruby/default.nix` の `ruby_4_0` で確認する
  - コミット指定では devbox の ruby プラグインが効かないが、このプロジェクトは `GEM_HOME` を `env` で上書きしているため影響はない
  - nixhub が同じバージョンに追いついたら、`"ruby": "<version>"` の指定に戻す
- nixpkgs 本体にもまだ入っていないとき（リリース直後など）は、`nix/ruby/flake.nix` で nixpkgs の `mkRuby` に
  公式 tarball のハッシュを渡してビルドし、`devbox.json` では `"path:./nix/ruby#default": ""` で参照する
  - 未マージの nixpkgs PR のコミットは参照しない。PR の土台のコミットはバイナリキャッシュに揃っている保証がなく、
    rustc などのビルドまで走ることがある。flake の `nixpkgs` には、キャッシュ済みの nixpkgs-unstable のコミットを使う
  - `hash` は ruby-lang.org のリリース告知にある `.tar.gz` の SHA256 を SRI 形式にした値で、
    `nix hash convert --hash-algo sha256 --to sri <16進のSHA256>` で変換する。
    `cargoHash` は YJIT の Cargo 依存が変わらなければ前の版と同じで、違えばビルドが正しい値を示して止まる
  - ローカル flake の Ruby は `devbox.lock` に記録されない。nixpkgs のコミットは `nix/ruby/flake.lock` で固定されるため、これもコミットする
  - ビルドするのは Ruby 本体だけで、Apple Silicon で 8 分ほどかかる。結果は Nix ストアに入るため、ワークツリーでは再ビルドされない
  - nixpkgs に入ったら、コミット指定（上記）か nixhub の版指定に戻し、`nix/ruby/` を削除する

## 環境変数

- devbox.jsonの `env` セクションで基本的な環境変数を設定
- 機密情報（APIキー等）は `.env.development.local` で管理（gitignore対象）
- direnvにより、ディレクトリに入ると自動でdevbox環境がアクティベートされる

## ポート衝突に注意

- devbox環境とDocker環境を同時に起動しないこと（ポート3000が衝突する）
- 本体の PostgreSQL（33991）と Redis（33992）は、他のプロジェクトと同時に起動できるよう専用の番号にしている。標準の 5432 / 6379 に戻さない。変えるときは `devbox.json` と、justfile・`scripts/` の既定値をそろえる
- ワークツリーでは `.worktree.env`（`scripts/worktree_setup` が生成）のポートを devbox の init_hook と justfile が読み込む。ポートを固定値で書かず、`PORT` / `PGPORT` / `REDIS_PORT` / `DEVBOX_PC_PORT_NUM` を参照すること
