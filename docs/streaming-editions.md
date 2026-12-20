# 配信版の選択と誤リンクの修復

JAN ごとの内部アルバムと、JAN・ISRC ごとの内部楽曲を維持する。別 JAN での再収録、同一 JAN の再配信、同一タイトルの別作品を区別する。共有動画や同じ ISRC だけで統合しない。

## 移行前後の確認

1. 取り込みと公開用ファイルの配布を止める。`just health` で接続先を確認し、`just db backup` で退避する。Spotify の同一外部 ID が複数あると一意制約の追加に失敗するため、あらかじめ `devbox run -- bin/rails spotify:dedupe_albums` の確認モードで調べる。
2. `just db migrate` で Apple Music と YouTube Music の単独候補を初期採用する。複数候補は未選択になる。Spotify は active を維持する。既存の単独候補にも誤対応があり得るため、以下の照合まで公開を再開しない。
3. `devbox run -- bin/rails streaming:audit` で未採用の JAN、同じ楽曲の複数候補、内部の親子矛盾、Spotify の外部親 ID 不一致を確認する。各版の子の ID と曲順も確認する。別 JAN の同一 browse ID と、Apple Music に対してアーティストが一致せず曲名一致率が 25% 未満の版は要調査。翻訳や客演で差が出るので自動削除しない。
4. 管理画面のアルバム詳細から「配信版と判断履歴」を開く。候補ごとに判断理由を添えてプレビューし、対象・変更前後・曲数を確認して確定する。Solid Queue の jobs が必要。採用はサービスごとに最大 1 件。候補・却下は通常の参照から外れ、採用版を外してもほかの候補は昇格しない。Spotify は全曲検証済みの版への切り替えに限る。

## 初回の照合対象

別環境でも JAN と外部 ID、収録内容が一致する場合だけ適用する。下記の変更はマイグレーションに含まれない。

| JAN | サービス | 判断と根拠 |
| --- | --- | --- |
| 4582736137299 | ytmusic | イノライ「Inferno」の [公式曲目](https://booth.pm/ko/items/7289702) と全6曲が一致する `MPREb_GUOw9D0oUqP` を採用。別アーティストの `MPREb_YliLHshW0qS` は却下 |
| 4582736137169 | apple_music | 「フユウタウ」は7曲の ISRC と曲長が一致し頒布記録と合う2025年版 `1863862359` を採用。2024年版 `1863874052` は候補として保存 |
| 4580547311440 | ytmusic | 「東方猫鍵盤9」に紐付いた「10」の `MPREb_76cduj7MBOS` を却下。「10」側は維持 |
| 4580547335088 | ytmusic | インスト版と通常版で全8動画が共通の `MPREb_kQq9s0Loa0d` はインスト版側を候補に戻す。音源の照合まで保留 |
| 4582736136452 | spotify | 「EUROBEAT HOLIC EXIII」の現行版 `2yNkxbwUzmb0QB5mQ20P1r` の55曲を維持。別版50曲は下記の照合まで除外 |

コマンドでも確認できる。状態は変更する版だけ指定する。実行前に表示された内容を確認し、同じ引数に `APPLY=1 CONFIRM=<表示されたtoken>` を追加して適用する。確認後に親・子が変わると中止する。

```sh
JAN=4582736137299 SERVICE=ytmusic STATUSES='{"MPREb_GUOw9D0oUqP":"selected","MPREb_YliLHshW0qS":"rejected"}' REASON='公式曲順とチャンネルを照合' devbox run -- bin/rails streaming:select
JAN=4582736137169 SERVICE=apple_music STATUSES='{"1863862359":"selected","1863874052":"candidate"}' REASON='全7曲と頒布記録を照合' devbox run -- bin/rails streaming:select
JAN=4580547311440 SERVICE=ytmusic STATUSES='{"MPREb_76cduj7MBOS":"rejected"}' REASON='別巻の12曲' devbox run -- bin/rails streaming:select
JAN=4580547335088 SERVICE=ytmusic STATUSES='{"MPREb_kQq9s0Loa0d":"candidate"}' REASON='インスト版の音源未確認' devbox run -- bin/rails streaming:select
```

## Spotify の親を確認する

```sh
SPOTIFY_IDS=19YkcT7yHOo2ReVKuwFXSJ,2yNkxbwUzmb0QB5mQ20P1r devbox run -- bin/rails streaming:spotify_metadata
JAN=4582736136452 SPOTIFY_ID=19YkcT7yHOo2ReVKuwFXSJ devbox run -- bin/rails streaming:repair_spotify_parent
```

日本での再生可否は別に確認する。親の修復は市場指定なしで全ページと各曲を照会する。429 の場合は利用制限の解除を待つ。UPC・レーベル・曲 ID・ISRC・曲順の不一致、再リンク、情報不足では移動しない。API が応答しない場合も混入した URL は通常の参照に使わない。

対象が別版の50曲だけであることを確認し、後者のコマンドに同じく `APPLY=1 CONFIRM=<表示されたtoken>` を追加する。既存の曲 UUID と Audio Features を維持し、非採用の親へ移す。別版の不足曲は自動補完しない。旧版1,030件の整理は [別件](https://github.com/shiroemons/touhou_music_discover/issues/570) で扱う。誤削除を防ぐため `spotify:dedupe_albums` の `MODE=same_jan` は確認専用。

## YouTube Music の動画 ID と再生先の確認

複数枚組の先頭盤でアルバム曲目と保存済みの動画 ID が異なる場合は、通常の YouTube 側で確認済みの別動画を保護するため汎用修復を中止する。

`devbox run -- bin/rails streaming:audit` の `youtube_video_conflicts` で JAN・browse ID・採用状態・曲数・保留理由を確認する。各曲は `row`（保存列）、`track_payload`（楽曲の取得内容）、`album_payload`（アルバム曲目の候補）を比較し、判明した他社の盤・曲番と動画情報の ID も表示する。監査と修復プレビューでは外部通信も DB 更新も行わない。通常の YouTube と Music で同じ曲に別 ID が付く場合もあり、差分は誤配信の確定を意味しない。

1. `JAN_CODES=<対象JANをカンマ区切り> devbox run -- bin/rails ytmusic:repair_videos` で、採用版に保存されたアルバム曲目を基準に差分を確認する。採用中の Apple Music または Spotify の曲名・アーティスト・総曲数・曲順と照合する。ほかの採用版が一部欠けていても、既知の盤・曲番がすべて矛盾しなければ完全な版で補える。曲番が重複・欠落している場合や手動訂正済みの配信日がある場合は中止する。
2. 公開中のアルバムの曲目・再生先と照合し、対象の全差分を確認できた場合だけ、取り込みを停止して `just db backup` で退避する。同じコマンドに `APPLY=1 CONFIRM=<表示されたtoken>` を追加すると、変更先と集計に不足する動画情報を取得後、ロックして再照合する。取得失敗や競合があれば全件を中止する。
3. 適用後にプレビューの `changes` が空になり、動画情報と配信日、楽曲 UUID・ISRC・原曲の対応が意図どおりであることを確認する。通常取得と `ytmusic:repair_degraded_album_payloads` では既存の動画 ID を差し替えない。

## YouTube Music 複数枚組の楽曲の修復

通常取得では採用版のディスクと曲番で整列し、YouTube Music の通し順に対応させる。盤ごとの採番と通し採番の両方に対応する。曲順に欠落・重複がある場合や採用中の他社間で内部楽曲の並びが異なる場合は自動採用しない。通常取得では既存の動画 ID を変更しない。

既存の盤内曲番による誤対応は、取り込みを止めて開発 DB をバックアップした後、以下で確認する。対象は「深秘的楽曲集」「暗黒能楽集・心綺楼」「TOHO COMPLETE BOX」「TOHO COMPLETE BOX2」「WiNGS - 10th anniversary BEST」の順に 15・17・65・41・15 曲。初回は計 153 曲。別の環境では全件を改めて照合する。

```sh
export JAN_CODES=4580547313000,4580547313017,4580547337174,4580547337181,4582736131617
devbox run -- bin/rails ytmusic:repair_multidisc
```

1. 公開中の YouTube Music アルバムと保存曲目が一致することを確認し、プレビューを保存する。JAN・browse ID・ISRC・楽曲 UUID・配信楽曲 UUID・新旧の動画 ID と URL・曲名・曲番を照合する。同一作品に重複しない誤リンクも対象になる。先頭盤の同名別 ID は変更しない。
2. Apple Music と Spotify の盤と曲番・ISRC・曲長、少なくとも一社の曲名が合うことを確認する。差し替えが必要な行だけが出たら、同じコマンドの先頭に `APPLY=1 CONFIRM=<表示されたtoken>` を追加する。新動画と集計に不足する動画の公開日を先に取得し、ロック後に再照合する。取得失敗や競合時は全作品の変更を中止する。
3. 再度確認用コマンドを実行し、`changes` が空であることを確認する。動画 ID、通し曲番、配信日、原曲との対応を照合する。配信版の採用履歴は変更しないため `streaming:undo_selection` の対象外。切り戻しには事前に退避したデータを使う。
4. 出力先を退避して `REVIEW=1 just export streaming` と `ALGOLIA_OUTPUT_DIR=tmp/export/multidisc/algolia just export for-algolia` を実行し、`unset JAN_CODES` で対象指定を解除する。公開先は承認後に JAN・ISRC と旧 URL を照合し、該当する楽曲と YouTube Music の対象レコードだけを更新する。同じ動画を参照していた別の曲は一括置換しない。

## 確認用の出力と公開先の修正

```sh
REVIEW=1 just export streaming
export JAN_CODES=4582736137299,4582736137169,4582736136452,4580547311440,4580547335088
devbox run -- bin/rails streaming:corrections
ALGOLIA_OUTPUT_DIR=tmp/export/corrections/algolia just export for-algolia
unset JAN_CODES
```

確認用も `tmp/export` の同名ファイルを置き換えるため、旧ファイルは先に別の場所へ退避する。アルバム・通常版・スリム版を一時ディレクトリに生成し、JAN・ISRC の集合、件数、列数、各社 URL を照合後、ファイル単位で差し替える。保留サービスの欄は空になり、残りのサービスと楽曲行は残る。`streaming_audit.json` は内部確認用。通常の `just export streaming` と個別の3つの TSV 出力は保留・親子矛盾・採用版内の競合があると停止する。確認用をそのまま配布しない。

以下の作業は公開先の承認後に行う。ローカルの出力処理は公開先へ送信しない。

1. 現在の公開データとインデックスを退避する。東方編曲録で実際に使われている取込元、管理画面、対象作品の ID を確認する。`tmp/export/corrections/link_changes.tsv` は照合用の差分。現行サイトへの直接インポート形式は未確認。ISRC が空の行はアルバム、ほかは JAN と ISRC で楽曲を特定し、サービス名と `expected_url` も一致する行だけを対象にする。既に一致していれば変更不要。リンクの形式が異なる場合は外部 ID と曲名を再確認する。
2. `replace` は `replacement_url` に変更し、`unlink` は該当作品・楽曲との関連だけを外す。空欄で旧 URL が消えるとは限らない。同じ URL を持つ別 JAN へ波及させない。Apple Music の旧版と Spotify の別版は、旧リンクが実際に掲載されている場合のみ差し替え候補とする。
3. Algolia はサービスごとに `corrections/algolia` の JSON を確認する。既存の objectID と JAN、対象のインデックスを照合し、変更対象だけをレコード単位で更新する。5作品の差分で全インデックスを置換しない。YouTube Music の保留2作品は JSON に含まれないため、`corrections/algolia_removal_candidates.json` の objectID・JAN・旧 URL が一致するレコードのみ削除を検討する。
4. 反映後はキャッシュ更新を確認し、公開ページと検索結果の両方で「Inferno」の全6動画、保留2作品のリンク、Spotify の55曲、Apple Music の7曲を再照合する。誤差があればそれ以上の反映を止め、外部側は退避した該当レコードから戻す。

## 開発 DB の切り戻し

`CHANGE_ID=<履歴UUID> devbox run -- bin/rails streaming:undo_selection` で対象を確認し、`APPLY=1` を追加する。変更直後と一致する場合だけ、採用状態または楽曲の所属を戻す。履歴と新設した非採用の親は残る。別の変更が入った場合は再監査する。DB 全体の復元は事前確認を取ってから行う。
