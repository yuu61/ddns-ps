# ddns-ps

Windows 上で動く PowerShell 7 製の DDNS スクリプトです。
自宅などのグローバル IP アドレス（IPv4 / IPv6）を取得し、Amazon Route 53 の A / AAAA レコードを自動更新します。

- IPv4 は [ipify](https://www.ipify.org/) から取得
- IPv6 は自機の NIC からグローバルユニキャストアドレス（2000::/3）を取得
  - 一時アドレス（RFC 4941）や Tailscale などの仮想 IF より、安定アドレスを優先
- 前回値をキャッシュし、変化があったときだけ Route 53 を更新（UPSERT）
- ログ出力とサイズによるローテーション
- タスクスケジューラーへの登録スクリプト付き

## 必要なもの

- Windows 10 / 11
- [PowerShell 7.2 以降](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows)
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
- Route 53 のパブリックホストゾーン

## セットアップ

### 1. IAM ユーザー（またはロール）を用意する

対象ホストゾーンのレコード変更だけを許可する最小権限の例です。`<HOSTED_ZONE_ID>` を置き換えてください。

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "route53:ChangeResourceRecordSets",
      "Resource": "arn:aws:route53:::hostedzone/<HOSTED_ZONE_ID>"
    }
  ]
}
```

### 2. AWS CLI のプロファイルを作成する

```powershell
aws configure --profile ddns
```

### 3. `.env` を作成する

```powershell
Copy-Item .env.example .env
notepad .env
```

| キー | 説明 | 既定値 |
| --- | --- | --- |
| `HostedZoneId` | Route 53 のホストゾーン ID（必須） | なし |
| `Records` | 更新するレコード名。カンマ区切りで複数指定可（必須） | なし |
| `Types` | 更新するレコードタイプ。`A`、`AAAA`、または `A,AAAA` | `A,AAAA` |
| `IPv6Interface` | AAAA に使う IPv6 を取るインターフェース名（`Get-NetAdapter` の Name）。ワイルドカード・カンマ区切り可 | 全インターフェース |
| `IPv4ASN` / `IPv6ASN` | 許可する AS 番号（`AS2497` や `2497`、カンマ区切り可）。取得した IP がこの AS でなければ更新しない | 制限なし |
| `AsnCacheHours` | AS の経路一覧を取り直すまでの時間（時間） | `24` |
| `AwsProfile` | AWS CLI のプロファイル名 | `default` |
| `TTL` | レコードの TTL（秒） | `300` |
| `MaxLogSize` | ログのローテーションサイズ（`KB` / `MB` / `GB`） | `10MB` |
| `DateTimeFormat` | ログの日時フォーマット | `yyyy-MM-dd HH:mm:ss` |

### 4. 手動で実行して確認する

```powershell
pwsh -File .\Update-DDNS.ps1
```

ログは `logs\ddns.log`、前回値のキャッシュは `ip_cache.json` に保存されます。

### 5. タスクスケジューラーに登録する

PowerShell 7 で次を実行します。通常のウィンドウから実行すると UAC が表示されるので、承認すると管理者権限でタスクを登録します。既定では 5 分ごとに実行されます（間隔は `Register-DDNSTask.ps1` の `$TaskIntervalMinutes` で変更できます）。

```powershell
.\Register-DDNSTask.ps1
```

タスクは、登録時に管理者権限で実行したユーザーのアカウントで、ログオンしていなくても実行されるよう S4U で登録されます。UAC で別の管理者アカウントの資格情報を入力した場合は、そのアカウントでタスクが実行されます。AWS CLI の認証情報は、タスクを実行するユーザーの `%USERPROFILE%\.aws` から読み込まれます。

登録したタスクを削除するには次を実行します。

```powershell
Unregister-ScheduledTask -TaskName 'DDNS-Update' -Confirm:$false
```

## コード構成

- `Update-DDNS.ps1` は設定を読み込み、各層を組み立てて更新処理を起動します。実行時は `src/` も同じディレクトリに配置します。
- `src/Domain/` は DNS レコードの更新要否、IPv6 アドレスの選択、AS 経路の CIDR 照合を扱います。
- `src/Application/` はアドレス取得から更新・キャッシュ保存までの手順と、AS 経路取得に失敗した場合のフォールバックを扱います。
- `src/Infrastructure/` は `.env`、ログ、キャッシュ、IP アドレスや AS 経路の取得、AWS CLI による Route 53 更新を扱います。

## 注意

- `.env`、`ip_cache.json`、`logs/` には IP アドレスやドメイン名が含まれるため、`.gitignore` でリポジトリから除外しています。
- AAAA レコードには、スクリプトを実行したマシン自身の IPv6 アドレスが登録されます。
- IPv6 アドレスが取得できない場合、AAAA レコードの更新はスキップされます（A レコードは更新されます）。`IPv6Interface` を指定した場合も、そのインターフェースにアドレスが無ければ他のインターフェースで代用せずスキップします。
- モバイル回線（WWAN）の IPv4 は多くの場合 CGNAT（100.64.0.0/10 など）で外部から到達できません。その場合は `Types=AAAA` とし、`IPv6Interface` に WWAN のインターフェース名を指定してください。
- A レコードの IPv4 は既定ルートの出口（ipify の結果）です。`IPv6Interface` は IPv4 には影響しません。
- ノート PC などで、決まった回線にいるときだけ更新したい場合は `IPv4ASN` / `IPv6ASN` を指定してください。
  - 例: IIJ = `AS2497`、OPTAGE = `AS17511`
  - 指定した AS が起点の経路（CIDR）を [RIPEstat の ris-prefixes](https://stat.ripe.net/docs/data-api/api-endpoints/ris-prefixes) から取得し、重複・隣接する経路を統合して `ip_cache.json` にキャッシュします（`AsnCacheHours` ごとに取り直し）。応答の AS や件数が合わない場合や、プライベートアドレスなど公開経路として不自然な CIDR が含まれる場合は、応答ごと採用しません。
  - キャッシュは AS ごとに、キー順を揃えた JSON を zlib で圧縮して base85 にした 1 行の文字列です。中身は Python で確認できます。

    ```python
    import base64, json, zlib
    print(json.loads(zlib.decompress(base64.b85decode("<AsnSnapshots の値>"))))
    ```

  - 判定時は CIDR を開始・終了アドレスの整数に変換し、2 分探索で照合します。通常の実行では外部への問い合わせは発生しません。
  - RIPEstat から取得できないときは古いキャッシュを使い、キャッシュも無ければ [Team Cymru](https://www.team-cymru.com/ip-asn-mapping) の DNS で IP の AS を確認します（この場合、IP アドレスが問い合わせとして送られます）。どちらでも確認できなければ、安全のため更新しません。
  - 経路一覧は「その AS が起点として広告しているプレフィックス」です。顧客が独自 AS で IIJ のアドレス空間の一部を広告しているようなケースも、包含するプレフィックスに含まれれば許可として扱います。
