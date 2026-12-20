# カタログの参照整合性

移行前に取り込みと編集を止め、開発環境では `just db backup` を実行する。次の SQL で孤立した参照を抽出する。結果が空になるまで移行しない。

```sql
SELECT t.id, t.jan_code FROM tracks t LEFT JOIN albums a USING (jan_code) WHERE a.id IS NULL;
SELECT s.code, s.original_code FROM original_songs s LEFT JOIN originals o ON o.code = s.original_code WHERE o.code IS NULL;
SELECT l.id, l.original_song_code FROM tracks_original_songs l LEFT JOIN original_songs s ON s.code = l.original_song_code WHERE s.code IS NULL;
SELECT p.id, p.original_song_code FROM spotify_playlists p LEFT JOIN original_songs s ON s.code = p.original_song_code WHERE p.original_song_code IS NOT NULL AND s.code IS NULL;
```

バックアップと取り込み元から親を特定する。親の欠落は元のキーで復元し、誤った参照は対象行の ID と旧値の両方を条件に正しいキーへ更新する。曲の JAN を訂正するときは全配信元の親と ISRC の重複も確認する。親を特定できない場合は削除や推測による紐付けを避けて移行を保留する。

訂正はトランザクション内で行い、対象件数と再監査結果が想定と違えばロールバックする。修復後は `just db migrate` で制約を追加する。以後、原曲を削除してもプレイリストは残り、対応コードだけが空になる。JAN・作品コード・原曲コードの変更には全参照を移す専用の移行が必要になる。
