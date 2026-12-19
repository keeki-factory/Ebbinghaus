# `supabase db push` のエラー対応（2026/12/19）

`2026/12/19.md` §3 手順4「migration を反映します」で出たエラーの原因と対応をまとめます。
migration そのものの説明は `2026/12/19_migration-guide.md` にあります。

---

## 1. 起きたこと

```
% supabase db push
Target: local stack (127.0.0.1:54322)
failed to connect to postgres: ... dial error (connect ECONNREFUSED 127.0.0.1:54322)
Make sure Docker is running, then run: supabase start
```

`Target: local stack` とあるとおり、**本番（Supabase 上のDB）ではなく、自分の Mac 上のDB に反映しようとしていました。**
Mac 上の DB は Docker で動かすものですが、起動していないため接続を拒否されました。

## 2. 原因（2つ）

| # | 原因 | 根拠 |
|---|---|---|
| 1 | **Supabase CLI 3.x では `db push` の反映先がローカルが既定になった**。本番へ反映するには `--remote` が必要 | `supabase db push --help` の `TARGET: Local by default. Pass --remote for the linked project`（インストール済みは 3.7.0） |
| 2 | **プロジェクトとのリンク情報が古い形式だった**。`supabase/.temp/linked-project.json` はあったが、3.x が読む `supabase/.temp/project-ref` がなかったため「未リンク」扱いになっていた | `--remote` だけを付けると `ProjectRefNotLinkedError: Cannot find project ref` が出た |

> Docker を起動して `supabase start` すれば、エラーは消えます。ただしそれは**手元のDBに反映されるだけで、本番には何も反映されません**。今回やりたいことは本番への反映なので、エラーメッセージの指示に従うのは誤りです。

## 3. 対応したこと

1. `supabase link --project-ref pbqqfsquqtlvzteogfcg` を実行し、リンクを張り直しました。
   - `supabase/.temp/` に `project-ref` などが作られただけで、**本番には何も変更していません**。
   - `supabase/.temp/` は `.gitignore` 対象です。別の Mac で作業する人は、各自で同じ `supabase link` を実行してください。
2. 以降、本番への反映コマンドは次のとおりです。
   ```sh
   supabase db push --remote --dry-run   # 何が反映されるかを見るだけ（変更なし）
   supabase db push --remote             # 実際に反映する
   ```
3. `2026/12/19.md` §3 手順4 のコマンドを `supabase db push --remote` に直しました。

## 4. 確認したこと（すべて読み取りのみ。本番は変更していません）

### 4.1 dry-run の結果
```
Target: project Ebbinghaus (pbqqfsquqtlvzteogfcg) · production
Would push these migrations:
 • 20261127120000_passkey_auth.sql
 • 20261128150000_problem_set_delete.sql
 • 20261219120000_app_attest_gateway.sql
 • 20261219120100_push_review_cron.sql
```
今日の2本だけでなく、**11月の2本も未反映**でした。本番には migration の履歴テーブル（`supabase_migrations.schema_migrations`）自体がまだなく、これまで migration が一度も反映されていません。

### 4.2 本番DBの今の状態
| 項目 | 状態 | 判断 |
|---|---|---|
| `public` のテーブル | `Problem`, `ProblemSet`, `correctRate` のみ | `passkey_*` テーブルもないので、11月の migration は手動でも適用されていない → **4本を順番に流してよい** |
| ポリシー | `Individuals can manage their own ...` の3つ | 11月の migration の `create policy` と名前が重ならないので、エラーにならない |
| 拡張機能 | `pg_cron`, `pg_net` なし | `20261219120100` が作成する |
| Vault | `project_url`, `push_cron_secret` 登録済み | 手順3 は完了済み |
| Edge Function | `api`, `push-review` ともに ACTIVE | 手順2 は完了済み |
| secrets | `APPLE_*`, `APNS_*`, `PUSH_CRON_SECRET`, `APP_ATTEST_ALLOW_DEVELOPMENT` 登録済み | 手順1 は完了済み。ただし下記の注意あり |

4本は「古い順」に流す必要があります。`20261219120000` は `20261128150000` で作る関数 `delete_problem_set` の権限を外すので、順番が逆だと失敗します。`db push` は自動で古い順に流すので、そのまま実行して大丈夫です。

## 5. ⚠️ 反映する前に決めてほしいこと

**`REQUIRE_PASSKEY` が未設定です。** 未設定だと「パスキー必須」として動きます（`supabase/functions/api/index.ts:29`）。
一方、今のアプリはパスキーでサインインし直さないので（`2026/12/19.md` §4 Q-B）、このまま migration を反映すると次のようになります。

- **今の App Store / TestFlight 版**：DB への直接アクセスが禁止されるため、問題が読み込めなくなります（これは想定どおり）。
- **新しいアプリ**：API がすべて 403 を返すので、**こちらも問題が読み込めなくなります。**

Q-B が決まるまでは、反映の前に次を実行しておくのがおすすめです。
```sh
supabase secrets set REQUIRE_PASSKEY=false
```

## 6. 反映の手順

```sh
supabase secrets set REQUIRE_PASSKEY=false   # Q-B が決まるまで（§5）
supabase db push --remote --dry-run          # 4本が表示されることを確認
supabase db push --remote                    # 確認を聞かれたら y
supabase migration list --remote             # Local と Remote の両方に4本が並べば成功
```

反映後の確認（SQL エディタ）：
```sql
select jobname, schedule from cron.job;                       -- push-review-every-15-minutes があるか
select tablename from pg_tables where schemaname = 'public';  -- app_attest_* / device_tokens などが増えているか
```

途中で失敗した場合、それより前の migration は反映済みとして履歴に残り、失敗した migration は履歴に載りません。直してからもう一度 `supabase db push --remote` を実行すると、続きから反映されます。エラー文を見せてもらえれば対応します。

---

## 7. 実施結果（2026/12/19 実施済み）

1. `supabase secrets set REQUIRE_PASSKEY=false` を実行しました（Q-B が決まったら見直してください）。
2. `supabase db push --remote` で4本すべてを反映しました。エラーはありませんでした。
3. 反映後に確認したこと（読み取りのみ）
   - `supabase migration list --remote`：4本とも Local と Remote の両方に表示されている
   - テーブル：`app_attest_challenges`, `app_attest_keys`, `device_tokens`, `notification_log`, `passkey_*` が追加された
   - 拡張機能：`pg_cron`, `pg_net` が有効になった
   - cron：`push-review-every-15-minutes`（`*/15 * * * *`）が登録された
   - `authenticated` ロールの `ProblemSet` / `Problem` / `correctRate` に対する権限：なし（API 経由でしか操作できない）

**残っている作業**：実機での動作確認（`2026/12/19.md` §3 手順5）
