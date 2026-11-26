#Requires -Version 7.2
<#
.SYNOPSIS
    Route53のサブドメインに対してグローバルIPアドレスを自動更新するDDNSスクリプト

.DESCRIPTION
    - グローバルIPv4/IPv6アドレスを取得
    - 前回のIPアドレスとキャッシュ比較
    - 変更があった場合のみRoute53を更新
    - ログ出力

.NOTES
    AWS CLIがインストールされ、適切な認証情報が設定されている必要があります
    設定はスクリプトと同じフォルダの .env から読み込みます（.env.example を参照）
#>

try {
    Import-Module (Join-Path $PSScriptRoot 'src/Infrastructure/Ddns.Infrastructure.psm1') -ErrorAction Stop
    Import-Module (Join-Path $PSScriptRoot 'src/Application/Ddns.Application.psm1') -ErrorAction Stop

    $settings = Read-DdnsConfiguration -Path (Join-Path $PSScriptRoot '.env')
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
        throw "AWS CLIがインストールされていません。"
    }
}
catch {
    Write-Error "[ERROR] $($_.Exception.Message)"
    exit 1
}

$adapter = New-DdnsAdapter -RootPath $PSScriptRoot -Settings $settings
if (-not (Invoke-DdnsUpdate -Settings $settings -Adapter $adapter)) {
    exit 1
}
