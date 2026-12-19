# migration 入門（2026/12/19）

「migration って何？」という人向けの資料です。このプロジェクト（Supabase）での使い方に絞って説明します。
今日のエラー対応は `2026/12/19_db-push-error.md` にあります。

---

## 1. migration とは

**DB の構造（テーブル・列・権限など）を変更する SQL を、ファイルとして順番に残したもの**です。

たとえるなら「DB のための git のコミット」です。

| git | migration |
|---|---|
| ソースコードの変更を1コミットずつ記録する | DB の構造の変更を1ファイルずつ記録する |
| `git log` で履歴が見える | `supabase migration list` で履歴が見える |
| `git push` でリモートに送る | `supabase db push --remote` で本番DBに反映する |

### 何が入っていて、何が入っていないか
- ✅ 入っている：テーブルの作成、列の追加、インデックス、RLS ポリシー、権限（grant / revoke）、関数、cron ジョブ
- ❌ 入っていない：ユーザーが作った**データそのもの**（問題セットや問題の中身）

migration は「入れ物の形」を変えるもので、「中身」を運ぶものではありません。

## 2. なぜ使うのか（SQL エディタで直接書き換えるのと何が違うか）

Supabase のダッシュボードにある SQL エディタで直接 `create table ...` を実行しても、DB は変わります。ただし次の問題があります。

1. **記録が残らない**：誰が・いつ・何を変えたかがわからない。
2. **再現できない**：新しい環境（手元のDB、テスト用プロジェクト）を同じ状態に作り直せない。
3. **どこまで適用したかわからない**：「この SQL、本番に流したっけ？」が起きる。

migration にすると、SQL がリポジトリに残り、レビューでき、どの環境にも同じ順番で同じ変更を適用できます。

> 実際このプロジェクトでも、`ProblemSet`・`Problem`・`correctRate` の3テーブルは SQL エディタ（またはテーブルエディタ）で作られたため、それを作る SQL がリポジトリにありません（`2026/12/19.md` Q-G）。

## 3. 仕組み

### 3.1 ファイルの置き場所と名前
```
supabase/migrations/
  20261127120000_passkey_auth.sql
  20261128150000_problem_set_delete.sql
  20261219120000_app_attest_gateway.sql
  20261219120100_push_review_cron.sql
```
- 先頭の14桁は**日時（年月日時分秒）**で、これがそのまま migration の ID になります。
- **ID の小さい順（古い順）に実行されます。** 後の migration は前の migration の結果を前提に書かれています。
- `_` 以降は人間向けの名前です。

### 3.2 「どこまで反映したか」の記録
反映先の DB の中に、**履歴テーブル `supabase_migrations.schema_migrations`** があります。
`db push` は次のように動きます。

```
1. 履歴テーブルを読む（反映済みの ID の一覧）
2. supabase/migrations/ のファイルと比べる
3. 履歴にない ID だけを、古い順に実行する
4. 1ファイル成功するたびに、その ID を履歴に書き込む
```

なので、**同じ `db push` を何回実行しても、同じ migration が2回流れることはありません。**

> このプロジェクトの本番DBには、2026/12/19 時点で履歴テーブルがまだありません（一度も `db push` していないため）。初回の `db push` で自動的に作られます。

### 3.3 反映先は2種類ある

```
            supabase/migrations/*.sql（リポジトリ）
                 │                        │
   supabase db push              supabase db push --remote
                 ▼                        ▼
   ローカルDB（自分の Mac）          本番DB（Supabase 上）
   Docker で動く・壊してもOK          ユーザーのデータがある
   127.0.0.1:54322                   pbqqfsquqtlvzteogfcg
```

- **ローカルDB**：`supabase start` で Docker 上に立ち上げる、練習用の DB です。Docker が起動していないと使えません。
- **本番DB**：アプリが実際に使う DB です。
- **Supabase CLI 3.x では `db push` の既定はローカルです。本番に反映するときは必ず `--remote` を付けてください。**（今日のエラーの原因はこれです）

## 4. よく使うコマンド

最初に一度だけ、プロジェクトとつなぎます（Mac ごとに1回。結果は `supabase/.temp/` に保存され、git には入りません）。
```sh
supabase login
supabase link --project-ref pbqqfsquqtlvzteogfcg
```

| やりたいこと | コマンド | 本番が変わるか |
|---|---|---|
| 新しい migration ファイルを作る | `supabase migration new <名前>` | 変わらない（空のファイルができるだけ） |
| 反映済みかどうかを見る | `supabase migration list --remote` | 変わらない |
| 何が反映されるかを見る | `supabase db push --remote --dry-run` | 変わらない |
| **本番に反映する** | `supabase db push --remote` | **変わる** |
| 手元の練習用DBを起動する | `supabase start`（Docker が必要） | 変わらない |
| 手元のDBを作り直して全 migration を流す | `supabase db reset` | 変わらない（手元のみ。`--remote` は付けないこと） |

`migration list` の見方：
```
Local          | Remote         | Time
20261127120000 | 20261127120000 | ...   ← 両方にある：反映済み
20261219120000 |                | ...   ← Local だけ：未反映（次の push で流れる）
```

## 5. 新しく DB を変更するときの流れ

例：`ProblemSet` に `memo` 列を追加したい場合

```sh
# 1. ファイルを作る
supabase migration new add_memo_to_problem_set
#   → supabase/migrations/2026xxxxxxxxxx_add_memo_to_problem_set.sql ができる

# 2. ファイルに SQL を書く
#   alter table public."ProblemSet" add column if not exists memo text;

# 3. （できれば）手元のDBで試す
supabase start
supabase db reset

# 4. 本番に何が流れるか確認する
supabase db push --remote --dry-run

# 5. 本番に反映する
supabase db push --remote

# 6. git にコミットする（migration ファイルもソースコードの一部です）
```

## 6. 守ってほしいルール

1. **一度本番に反映した migration ファイルは、書き換えない・消さない。**
   直したいときは、修正用の migration を新しく作ります。
   反映済みのファイルを書き換えても本番には二度と流れないので、「ファイルと本番が違う」状態になります。
2. **本番に反映する前に `--dry-run` で確認する。**
3. **SQL エディタで本番の構造を直接変えない。** 変えたくなったら migration を作ります。
   もし直接変えてしまったら、同じ内容の migration を作り、`supabase migration repair --status applied <ID> --remote` で「反映済み」と記録します（SQL を流さずに履歴だけ書き込むコマンドです）。
4. **何度流しても壊れない書き方にする。** `create table if not exists`、`create index if not exists`、`create or replace function` など。
5. **アプリとの順番に気をつける。** 権限を外す migration（今回の `app_attest_gateway`）は、新しい Edge Function を先にデプロイしてから反映します。逆にすると、その間アプリが動きません。

## 7. このプロジェクトの migration

| ID | 内容 |
|---|---|
| `20261127120000_passkey_auth` | 自前パスキー用のテーブル（`passkey_*`）と、`ProblemSet`・`Problem` の RLS ポリシー |
| `20261128150000_problem_set_delete` | 問題セットを問題ごと削除する関数 `delete_problem_set` |
| `20261219120000_app_attest_gateway` | App Attest・デバイストークン・通知ログのテーブル。アプリから DB への直接アクセスを禁止し、Edge Function `api` 経由のみにする |
| `20261219120100_push_review_cron` | `pg_cron` で15分ごとに Edge Function `push-review`（プッシュ通知）を呼ぶ |

## 8. よくあるエラー

| エラー | 原因 | 対処 |
|---|---|---|
| `Target: local stack` … `ECONNREFUSED 127.0.0.1:54322` | `--remote` を付け忘れて、起動していないローカルDBに接続しようとした | 本番なら `supabase db push --remote`。ローカルなら Docker を起動して `supabase start` |
| `ProjectRefNotLinkedError: Cannot find project ref` | この Mac でプロジェクトとリンクしていない | `supabase link --project-ref pbqqfsquqtlvzteogfcg` |
| `Remote migration versions not found in local migrations directory` | 本番の履歴にあるのに、手元にファイルがない（他の人が push した、ファイルを消した） | `git pull` で最新のファイルを取得する |
| `relation "xxx" already exists` / `policy "xxx" already exists` | SQL エディタなどで同じものが既に作られている | `if not exists` を付けるか、`migration repair` で反映済みとして記録する |

## 9. 参考資料

- 🌐 [Database Migrations（Supabase）](https://supabase.com/docs/guides/deployment/database-migrations)
- 🌐 [Local development with schema migrations（Supabase）](https://supabase.com/docs/guides/local-development/overview)
- 🌐 [Supabase CLI リファレンス](https://supabase.com/docs/reference/cli/introduction)：`db push`、`migration list`、`migration repair` など
- 手元で確認する場合：`supabase db push --help`（インストール済みの CLI に合った説明が出ます）
