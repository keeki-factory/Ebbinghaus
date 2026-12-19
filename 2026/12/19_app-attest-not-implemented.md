# App Attest の `Not implemented` エラー対応（2026/12/19）

## 1. 起きたこと
既存アカウントのパスキーでサインインした後、実機で次のエラーが出ました。
```
Device token registration failed: アプリの正当性を確認できませんでした。(Malformed App Attest data: Not implemented)
```
Edge Function `api` のログ（`supabase logs --remote --service functions`）にも、同じ内容が4回記録されていました。
```
App Attest rejected: Malformed App Attest data: Not implemented
served_by: supabase-edge-runtime-1.79.1 (compatible with Deno v2.1.4)
```

## 2. 原因
- App Attest の初回登録では、端末の証明書 → Apple の中間証明書 → Apple のルート証明書、とつながる**証明書チェーンを検証**します（`supabase/functions/_shared/app_attest.ts`）。
- Apple の中間証明書は **P-384** の鍵で、端末の証明書に **SHA-256** で署名しています。
- Edge Runtime（Deno 2.1.4）の WebCrypto は、**P-384 の鍵 + SHA-256** の組み合わせに対応していません。`NotSupportedError: Not implemented` を投げます。
  - 手元の Deno 2.1.4 で再現を確認しました。P-384 + SHA-384 は OK、P-384 + SHA-256 は `Not implemented` になります。
- 検証に使っていた `@peculiar/x509` の `verify()` は内部で WebCrypto を呼ぶため、本物の証明書では必ず失敗していました。
- その例外を `asAppAttestError` が「Malformed App Attest data」に変換していたので、データの形式が壊れているかのようなメッセージになっていました。

### テストで見つけられなかった理由
`app_attest_test.ts` では、端末の証明書を **P-384 + SHA-384** で署名していました。本物の Apple の証明書と組み合わせが違っていたため、この問題が表に出ませんでした。

## 3. 修正内容
| ファイル | 変更 |
|---|---|
| `supabase/functions/_shared/app_attest.ts` | 証明書チェーンの署名検証を、自前の `verifyCertificate` に置き換えました。証明書を DER から直接読み、ハッシュは WebCrypto、ECDSA の検証は `@noble/curves`（純粋な JavaScript の実装）で行います。有効期限の確認もここで行います。端末の鍵が P-256 であることも、明示的に確認するようにしました |
| `supabase/functions/api/deno.json` / `deno.lock` | `@noble/curves@1.9.7` を追加しました |
| `supabase/functions/_shared/app_attest_test.ts` | 端末の証明書を、Apple と同じ **P-384 + SHA-256** で署名するようにしました（WebCrypto ではこの組み合わせで署名できないので、`@noble/curves` で署名し直しています）。さらに次の3つを追加しました：SHA-384 で署名された証明書も通ること、署名が改ざんされた証明書を拒否すること、期限切れの証明書を拒否すること |

端末からのリクエストごとに行う検証（アサーション）は P-256 + SHA-256 なので、WebCrypto のままで問題ありません。

## 4. 確認したこと
- Deno 2.1.4（Edge Runtime と同じ版）で、`deno test` の2件が成功しました。
- `deno check` で `api/index.ts` の型チェックが通りました。
- テストの実行方法（`deno.lock` が新しい形式のため、Deno 2.1.4 では `--no-lock` が必要です）：
  ```sh
  npx deno@2.1.4 test --no-lock --config supabase/functions/api/deno.json supabase/functions/_shared/app_attest_test.ts
  ```

## 5. 残っている作業
- [x] `supabase functions deploy api` で本番にデプロイする（version 4）
- [x] 実機でサインインし直し、デバイストークンの登録が成功することを確認する（`app_attest_keys` と `device_tokens` に1件ずつ登録済み）
  - 失敗した登録は保存されていないので、アプリを入れ直す必要はありません。

---

## 6. 追加の不具合：解答結果の送信（`results.submit`）が 400 になる

### 原因
- Swift の `UUID` は JSON にすると**大文字**（`E621E1F8-...`）になります。DB から読んだ ID は**小文字**です。
- `submitResult` は、送られてきた `problemId` と DB の `problem.id` を文字列のまま比べていました。そのため一致せず、全問の結果を送っても必ず `Results must cover every problem of the set exactly once.`（400）になっていました。
- 関数のリクエストログ（`supabase logs --remote --service function-edge`）で、10:56:43、10:56:47、10:59:11 に 400 が出ていました。

### 修正（`supabase/functions/api/index.ts`）
- `submitResult`：`problemId` が UUID の形式か確認し、小文字にそろえてから比べます。
- `requireProblems`：ID を小文字にそろえてから重複を確認するようにしました（これまでは確認の後で小文字にしていました）。
- 400 系のエラーも、理由を `console.warn` でログに出すようにしました。
- 他の ID の比較は、DB 側で uuid 型として比べる（`.eq` / `.in`）ので、大文字でも問題ありません。

### 状況
- [x] `deno check` 成功、本番にデプロイ（version 5）
- [ ] 実機で問題を解き終え、結果画面が表示されることを確認する
