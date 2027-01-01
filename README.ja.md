# training_webapi

何かを新しい技術を学習したいというお気持ちがあるけど、 API 作るの面倒だしちょっと使えそうなものだけでも作っておくかと思って作った Web API です。

## 動作確認及び開発環境

- macOS
  - Tahoe
  - Golden Gate
- Docker version 29.7.2以上
- Container 1.4.1以上

## 始め方

### macOS

<details>

<summary>開く</summary>

1. ダウンロード

[Releases](https://github.com/nnsnodnb/training_webapi/releases/latest) から CPU アーキテクチャを選択して、 `training-macOS-<your-arch>.zip` をダウンロード・展開する

2. データベースをマイグレーション

```shell
cd /path/to/download_dir
./Training migrate --yes
```

上記コマンドを実行してデータベースをマイグレーションします。  
この操作は、基本的には初回のみ必要です。

```shell
Migrate Command: Prepare
The following migration(s) will be prepared:
+ Training.InitialMigrations on <default>
+ Training.AddUserFieldInCommentMigrations on <default>
Would you like to continue?
y/n> yes
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
Migration successful
```

3. 立ち上げます

```shell
./Training serve --env production --hostname 0.0.0.0 --port 8080
```

上記コマンドを実行して以下のように立ち上がっていたらアプリケーションは起動しています。

```
[ NOTICE ] Server started on http://0.0.0.0:8080
```

`http://127.0.0.1:8080` でアクセス可能です。  
それではがんばりましょう！

</details>

### Docker

<details>

<summary>開く</summary>

1. Docker をインストールしてください

```shell
brew install --cask docker
```

2. 立ち上げます

```shell
docker pull ghcr.io/nnsnodnb/training_webapi:latest
docker run -d -p 8080:8080 --name training-webapi ghcr.io/nnsnodnb/training_webapi:latest
```

3. データベースをマイグレーション

```shell
docker exec -t training-webapi /app/Training migrate --yes
```

上記コマンドを実行してデータベースをマイグレーションします。  
この操作は、基本的には初回のみ必要です。

```shell
Migrate Command: Prepare
The following migration(s) will be prepared:
+ Training.InitialMigrations on <default>
+ Training.AddUserFieldInCommentMigrations on <default>
Would you like to continue?
y/n> yes
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
Migration successful
```

4. 確認

```shell
docker logs training-webapi
```

上記コマンドを実行して以下のように立ち上がっていたらアプリケーションは起動しています。

```
[ NOTICE ] Server started on http://0.0.0.0:8080
```

`http://127.0.0.1:8080` でアクセス可能です。  
それではがんばりましょう！

</details>

### container

<details>

<summary>開く</summary>

1. container をインストールしてください

https://github.com/apple/container#initial-install

2. 立ち上げます

```shell
container i pull ghcr.io/nnsnodnb/training_webapi:latest
container run -d --rm --name training-webapi ghcr.io/nnsnodnb/training_webapi:latest
```

3. データベースをマイグレーション

```shell
container exec -t training-webapi /app/Training migrate --yes
```

上記コマンドを実行してデータベースをマイグレーションします。  
この操作は、基本的には初回のみ必要です。

```shell
Migrate Command: Prepare
The following migration(s) will be prepared:
+ Training.InitialMigrations on <default>
+ Training.AddUserFieldInCommentMigrations on <default>
Would you like to continue?
y/n> yes
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.InitialMigrations]
[ INFO ] [Migrator] Starting prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
[ INFO ] [Migrator] Finished prepare [database-id: sqlite, migration: Training.AddUserFieldInCommentMigrations]
Migration successful
```

4. 確認

```shell
container logs training-webapi
```

上記コマンドを実行して以下のように立ち上がっていたらアプリケーションは起動しています。

```
[ NOTICE ] Server started on http://0.0.0.0:8080
```

コンテナの IP アドレスは以下のように確認ができます。

```shell
container ls
ID               IMAGE                                                OS     ARCH   STATE    IP               CPUS  MEMORY   STARTED
training-webapi  training_webapi:latest                               linux  arm64  running  192.168.64.9/24  4     1024 MB  2026-08-19T05:50:10Z
```

上記の例であれば `http://192.168.64.9:8080` でアクセス可能です。  
それではがんばりましょう！

</details>

## API 仕様

### ドキュメント

ユーザーがタスクを作って、それぞれのタスクに対してコメントをすることが可能です。  
またユーザーが作ったリソースについては作ったユーザーのみがアクセス可能です。

詳細なドキュメントについては、上記セクションでサーバーを起動して `http://{{ WebAPI の IPv4 アドレス }}/docs/swagger/index.html` にアクセスして確認してください。  
Swagger UI のメニューから日本語と英語を選択できます。

### 認可

JWT またはセッションを使用した認証を行います。

#### JWT

`POST /v1/users/sign-in/` にユーザー名とパスワードを送信すると、リフレッシュトークン (`refresh`) とアクセストークン (`access`) が取得できます。有効な TOTP 設定がある場合は、後述の追加認証が必要です。

<details>
<summary>Example</summary>

```shell
curl -X POST http://127.0.0.1:8080/v1/users/sign-in/ \
     -H "Content-Type: application/json" \
     -H "Accept: application/json" \
     -d "{\"username\": \"sample-username\", \"password\": \"super-secret-password\"}"
```
</details>

##### 有効期限

- `refresh` : 1週間
- `access` : 1時間

アクセストークンの有効期限が切れた場合は `/v1/users/refresh/` に `refresh` をキーにリフレッシュトークンを送信してください。

#### セッション

`POST /v1/users/sessions/` にユーザー名とパスワードを送信すると、セッションによるサインインができます。ユーザーが存在しない場合は新規登録されます。

サインインに成功すると、セッション ID を含む `vapor-session` Cookie と `csrf-token` Cookie が設定されます。Cookie の有効期間は1週間です。`vapor-session` は HttpOnly、両方の Cookie は SameSite=Lax です。

```shell
curl -X POST http://127.0.0.1:8080/v1/users/sessions/ \
     -H "Content-Type: application/json" \
     -H "Accept: application/json" \
     -c cookies.txt \
     -d '{"username": "sample-username", "password": "super-secret-password"}'
```

以降のリクエストには `vapor-session` Cookie を送信してください。セッションで認証する保護された API の `POST`、`PUT`、`PATCH`、`DELETE` などのリクエストでは、`csrf-token` Cookie の値を `X-CSRF-Token` ヘッダーにも設定する必要があります。

```shell
curl -X DELETE http://127.0.0.1:8080/v1/users/sessions/ \
     -b cookies.txt \
     -H "X-CSRF-Token: <csrf-token Cookie の値>"
```

この例はセッションを破棄してサインアウトします。`cookies.txt` には認証情報が含まれるため、安全に保管し、リポジトリには追加しないでください。

現在の CORS 設定では、異なるオリジンのブラウザから Cookie を使った認証は利用できません。

#### TOTP と再認証

JWT とセッションのどちらでも TOTP による多要素認証を利用できます。

##### TOTP の設定

認証後、`POST /v1/users/me/totp/` で設定を作成し、レスポンスの `uri` を認証アプリに登録します。  
作成から5分以内に `POST /v1/users/me/totp/confirm/` へ `{"code": "123456"}` の形式で認証アプリのコードを送信すると、TOTP が有効になります。

確認成功時にリカバリーコードが返されます。コードは安全に保管してください。各コードは一度だけ使用できます。

TOTP の作成・削除は、認証時刻から5分以上経過している場合、再認証が必要です。パスワードを `{"password": "パスワード"}` の形式で、JWT の場合は `POST /v1/users/reauth/`、セッションの場合は `POST /v1/users/sessions/reauth/` に送信してください。

##### TOTP を使用したサインインと再認証

有効な TOTP 設定がある場合、パスワードによるサインインまたは再認証では `401` と `reason: "mfa_required"`、`mfa_token` が返されます。`mfa_token` と認証アプリのコード、またはリカバリーコードを `{"mfa_token": "...", "code": "..."}` の形式で、対応するエンドポイントに送信してください。

| 操作 | 認証方式 | TOTP コード | リカバリーコード |
| --- | --- | --- | --- |
| サインイン | JWT | `POST /v1/users/sign-in/totp/` | `POST /v1/users/sign-in/recovery-code/` |
| サインイン | セッション | `POST /v1/users/sessions/totp/` | `POST /v1/users/sessions/recovery-code/` |
| 再認証 | JWT | `POST /v1/users/reauth/totp/` | `POST /v1/users/reauth/recovery-code/` |
| 再認証 | セッション | `POST /v1/users/sessions/reauth/totp/` | `POST /v1/users/sessions/reauth/recovery-code/` |

`mfa_token` の有効期間は5分間で、サインイン用と再認証用を相互に使用することはできません。再認証のリクエストには、JWT のアクセストークンまたはセッション Cookie を引き続き送信してください。セッションでは CSRF トークンも必要です。

JWT の場合、追加認証に成功するとアクセストークンとリフレッシュトークンが返されます。セッションの場合は Cookie が設定されます。再認証成功時にも Cookie が更新されるため、新しい `csrf-token` を使用してください。

### 画像リソースの配信

この Web API では画像を扱うことが可能になっています。ストレージについてはディレクトリに保存しています。  
コンテナ内の `/app/Public` に配置されています。  
また、容量制限については1回につき **15MB** としています。

- `/v1/tasks/`
- `/v1/tasks/{id}/`
- `/v1/tasks/{id}/comments/`
- `/v1/tasks/{id}/comments/{comment_id}/`

画像の ID として Web API からのレスポンスでキーが取得できます。このキーとホスト情報を組み合わせて URL を生成してください。

<details>
<summary>Example</summary>

Web API から以下のように返ってきたら

```text
/images/1B50BE9A-6D64-4F58-8287-267F873B7370/3E224D7F-9682-4156-AD53-8F77268F3C32.png
```

Web API が起動しているマシンの IP アドレスが `127.0.0.1` であるなら

```text
http://127.0.0.1:8080/images/1B50BE9A-6D64-4F58-8287-267F873B7370/3E224D7F-9682-4156-AD53-8F77268F3C32.png
```

上記のようにしてください。

</details>

## WebSocket

タスクのコメントに対して WebSocket によるリアルタイムデータの配信を受け取ることができます。  
Web API 同様に認証を必要としています。

以下は、 [wscat](https://github.com/websockets/wscat) をインストールした状態での接続例です。  
また、 `:taskID` や `${ACCESS_TOKEN}` は自分のものに置き換えてください。

```shell
wscat -c ws://127.0.0.1:8080/v1/tasks/:taskID/comments/ws \
      -H "Authorization: Bearer ${ACCESS_TOKEN}"
Connected (press CTRL+C to quit)
> 
```

この WebSocket エンドポイントでは、 PING 送信のみ受け付けています。その他の送信には応答しません。  
以下の場合に、データが配信されます。

- 新しくコメントが作成されたとき (`POST /v1/tasks/:taskID/comments/`)
- コメントが編集されたとき (`PUT /v1/tasks/:taskID/comments/:commentID`)
- コメントが削除されたとき (`DELETE /v1/tasks/:taskID/comments/:commentID`)

### データ配信の形式

1. 新しくコメントが作成されたとき

```json
{
  "mode": "created",
  "comment": {...}
}
```

`comment` の構造は Web API でレスポンスに含まれるコメントの構造と同じです。

2. コメントが編集されたとき

```json
{
  "mode": "modified",
  "comment": {...}
}
```

`comment` の構造は Web API でレスポンスに含まれるコメントの構造と同じです。

3. コメントが削除されたとき

```json
{
  "mode": "deleted",
  "comment_id": ":commentID"
}
```

## オリジン間リソース共有について

リクエスト内の Origin ヘッダーの値を許可しています。

## メンテナンスモード

下記コマンドでメンテナンスモードを切り替えることができます。

1. macOS

```shell
./Training maintenance on  # メンテナンスモードに入る
Maintenance mode is set to on
./Training maintenance off # メンテナンスモードから抜ける
Maintenance mode is set to off
```

2. Docker

```shell
docker exec -t training-webapi /app/Training maintenance on  # メンテナンスモードに入る
Maintenance mode is set to on
docker exec -t training-webapi /app/Training maintenance off # メンテナンスモードから抜ける
Maintenance mode is set to off
```

3. Container

```shell
container exec -t training-webapi /app/Training maintenance on  # メンテナンスモードに入る
Maintenance mode is set to on
container exec -t training-webapi /app/Training maintenance off # メンテナンスモードから抜ける
Maintenance mode is set to off
```

任意のエンドポイントへのアクセスで以下のようなレスポンスが返ってきます。

```json
{
  "error_detail": {
    "title": "現在サービスはメンテナンス中です。",
    "body": "終了は2021年11月28日 2時00分を予定しています。"
  }
}
```

## アクセストークンの取得

デバッグ用途としてコマンドを実装しています。  
以下のコマンドを実行するとアクセストークンが取得されます。

1. macOS

```shell
./Training access-token -u <your-user-id>
```

2. Docker

```shell
docker exec -t training-webapi /app/Training access-token -u <your-user-id>
```

3. Container

```shell
container exec -t training-webapi /app/Training access-token -u <your-user-id>
```

## テスト実行

```shell
swift test
```

## ライセンス

このソフトウェアはMITライセンスに基づいてライセンスされています。 ([LICENSE](LICENSE)を参照してください。)
