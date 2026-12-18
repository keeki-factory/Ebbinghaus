# Ebbinghaus
## 概要
- このアプリは教育用アプリケーションである。
- このファイルには技術的な要素を記述する。
- mdファイルへの書き込みは、このファイルのみとする。claudeは、README.mdやOverview.mdへの書き込みはしてはいけない。


## 技術構成
- クライアント：Swift, SwiftUI, DCAttestService, Supabase
	- SwiftUI: UI作成
	- DCAttestService: SupabaseのEdgeFunction機能を用いた中間サーバとアテステーションを行う。
	- Supabase: supabaseクライアントの作成
- サーバ: Supabase
	- DB: Supabaseを用いる。
	- EdgeFunction: APIキーはEdgeFunctionで管理し、App Attestにより改竄されていないクライアントとのみ通信を行う。
	- cron: DBテーブルの内容をもとに、指定のクライアントにプッシュ通知を行う。

## 構成
<img src="./arch.png" width="500px">

## スキーマ
現在のソースコードを参考にしてください。
以下にSupabaseに追加されているテーブルの構造を示しますが、相違があるかもしれません。ソースコードの方が正確なので、適宜反映させてください。

## 実装したいこと
以下のことを実装したい


- Ebbinghaus
	- [ ] Phase3 : Push通知の作成 2h
	- [ ] phase4 : Cardの挙動
		- 長押しで削除, 問題&解答一覧, 編集が可能
	- [ ] Phase5 : 認証にPasskeyを作成 3h
	- [ ] Phase6 : API Keyの取得 ← App Attestによる真正性検証 5h
	- [ ] Phase7 : CardView長押し時の挙動 2h
		- [ ] 削除
		- [ ] 編集
		- [ ] 一覧を見る（問題、回答、解説。回答解説は隠したりできる）👀
	- [ ] Phase8 : 課金要素の追加 5h
		- [ ] Jevによる回答判定
		- [ ] 他のユーザの問題追加機能
			- （これは投稿する形になる）（キーワードで検索）
		- [ ] 問題自動作成
	- [ ] Phase10 : 問題フローの修正
		- 問題追加時に、問題セットまで決めたら、一回問題を一通り解いてもらい、その後に変更点がなければ問題をサーバに追加、という処理にしたい
		- この時の問題解答は、解いた回数に含めない
		- 問題を追加したとき、1日後に通知が来る（解いたら1回目の復習完了）
			その後、3日後, 7日後, 14日後, 30日後に通知が来る。




今回アカウントを作成したことで他の人が作った問題を検索して追加できる機能も作成したい

## 画面

- ログイン
<img src="./login.png" width="500px">

- 問題追加
<img src="./addProblems.png" width="500px">

- 結果
<img src="./result.png" width="500px">

## 