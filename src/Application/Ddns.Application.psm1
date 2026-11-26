Import-Module (Join-Path $PSScriptRoot '../Domain/Ddns.Domain.psm1') -ErrorAction Stop
. (Join-Path $PSScriptRoot 'AsnPolicy.ps1')
. (Join-Path $PSScriptRoot 'AddressDiscovery.ps1')

function Invoke-DdnsUpdate {
    <#
    .SYNOPSIS
        現在の IP アドレスを確認し、対象の DNS レコードとキャッシュを更新します。
    .PARAMETER Settings
        更新対象のレコードや許可する AS 番号などの設定。
    .PARAMETER Adapter
        IP 取得、DNS 更新、ログ出力、キャッシュ保存に使うアダプター。
    .OUTPUTS
        System.Boolean。IPv4 の取得が必須で取得できないときは False を返します。
        一部のレコード更新に失敗した場合はログに記録し、次回の実行で再試行できるようにします。
    #>
    [OutputType([bool])]
    param($Settings, $Adapter)

    $Adapter.WriteLog("===== DDNS更新処理を開始します =====")
    $cache = $Adapter.ReadCache()
    $run = @{
        Adapter         = $Adapter
        Cache           = $cache
        AsnCacheHours   = $Settings.AsnCacheHours
        AsnSnapshots    = @{}
        AsnRouteIndexes = @{}
    }

    $addresses = @{}
    if ('A' -in $Settings.RecordTypes) {
        $ipv4 = $Adapter.GetIPv4()
        if (-not $ipv4) {
            $Adapter.WriteLog("IPv4アドレスの取得に失敗しました。処理を中断します。", "ERROR")
            return $false
        }
        $Adapter.WriteLog("取得したIPv4: $ipv4")
        if (Test-AllowedAsn -Run $run -IPAddress $ipv4 -AllowedAsn $Settings.IPv4ASN) {
            $addresses.A = $ipv4
        }
        else {
            $Adapter.WriteLog("IPv4が許可されたASではないため、Aレコードの更新をスキップします", "WARN")
        }
    }

    if ('AAAA' -in $Settings.RecordTypes) {
        $ipv6 = Get-GlobalIPv6 -Run $run -InterfacePatterns $Settings.IPv6Interface -AllowedAsn $Settings.IPv6ASN
        if ($ipv6) {
            $Adapter.WriteLog("取得したIPv6: $ipv6")
            $addresses.AAAA = $ipv6
        }
        else {
            $Adapter.WriteLog("IPv6アドレスが取得できないため、AAAAレコードの更新をスキップします", "WARN")
        }
    }

    $newRecords = @{}
    $allSucceeded = $true
    $anyChanged = $false
    $plan = Get-DdnsRecordPlan -Names $Settings.RecordNames -Types $Settings.RecordTypes -Addresses $addresses -CachedRecords $cache.Records
    foreach ($record in $plan) {
        $label = "$($record.Name) ($($record.Type))"
        switch ($record.Status) {
            'Skipped' {
                $Adapter.WriteLog("${label}: 登録できるIPが無いためスキップします", "WARN")
                if ($record.HasCachedAddress) { $newRecords[$record.CacheKey] = $record.CachedAddress }
            }
            'Unchanged' {
                $Adapter.WriteLog("${label} に変更はありません: $($record.Address)")
                $newRecords[$record.CacheKey] = $record.Address
            }
            'Changed' {
                $Adapter.WriteLog("${label} のIPが変更されました: $($record.CachedAddress) -> $($record.Address)")
                $anyChanged = $true
                if ($Adapter.UpdateRecord($record.Name, $record.Type, $record.Address)) {
                    $newRecords[$record.CacheKey] = $record.Address
                }
                else {
                    $allSucceeded = $false
                    if ($null -ne $record.CachedAddress) { $newRecords[$record.CacheKey] = $record.CachedAddress }
                }
            }
        }
    }

    $cache.Records = $newRecords
    $Adapter.SaveCache($cache)

    if (-not $allSucceeded) {
        $Adapter.WriteLog("一部のレコード更新に失敗しました（次回再試行されます）", "WARN")
    }
    elseif ($anyChanged) {
        $Adapter.WriteLog("Route53レコードが更新されました")
    }
    else {
        $Adapter.WriteLog("更新は不要でした")
    }

    $Adapter.WriteLog("===== DDNS更新処理が完了しました =====")
    return $true
}

Export-ModuleMember -Function Invoke-DdnsUpdate
