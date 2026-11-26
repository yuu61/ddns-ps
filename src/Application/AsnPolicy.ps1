function Get-CachedAsnSnapshot {
    param([hashtable]$Run, [int64]$Asn)

    $key = "$Asn"
    if ($Run.AsnSnapshots.ContainsKey($key)) { return $Run.AsnSnapshots[$key] }

    try {
        $snapshot = $Run.Adapter.ReadAsnSnapshot($Run.Cache, $Asn)
        if ($snapshot) { $Run.AsnSnapshots[$key] = $snapshot }
        return $snapshot
    }
    catch {
        $Run.Adapter.WriteLog("AS$Asn の経路一覧のキャッシュが不正です: $($_.Exception.Message)", "WARN")
        return $null
    }
}

function Get-AsnSnapshot {
    param([hashtable]$Run, [int64]$Asn)

    $key = "$Asn"
    $cached = Get-CachedAsnSnapshot -Run $Run -Asn $Asn
    $fetchedAt = $null
    if ($cached -and $cached.FetchedAt) {
        try { $fetchedAt = ([datetime]$cached.FetchedAt).ToUniversalTime() } catch { $fetchedAt = $null }
    }
    if ($fetchedAt -and ([datetime]::UtcNow - $fetchedAt).TotalHours -lt $Run.AsnCacheHours) {
        return $cached
    }

    try {
        $routes = $Run.Adapter.GetAsnRoutes($Asn)
        $cidrs = @(Merge-AsnPrefix -Prefixes $routes.Prefixes)
        if ($cidrs.Count -eq 0) { throw "起点となる経路が0件でした" }

        $snapshot = @{
            FetchedAt = [datetime]::UtcNow
            QueryTime = $routes.QueryTime
            Cidrs     = $cidrs
        }
        # 後続処理が中断しても取得結果を残す
        $Run.Adapter.SaveAsnSnapshot($Run.Cache, $Asn, $snapshot)
        $Run.AsnSnapshots[$key] = $snapshot
        $Run.Adapter.WriteLog("AS$Asn の経路一覧を取得しました (統合後 $($cidrs.Count) 件, 観測日時 $($routes.QueryTime))")
        return $snapshot
    }
    catch {
        if ($cached) {
            $Run.Adapter.WriteLog("AS$Asn の経路一覧の更新に失敗したため、古いキャッシュを使います: $($_.Exception.Message)", "WARN")
            return $cached
        }
        $Run.Adapter.WriteLog("AS$Asn の経路一覧を取得できませんでした: $($_.Exception.Message)", "WARN")
        return $null
    }
}

function Get-AsnRouteIndex {
    param([hashtable]$Run, [int64]$Asn)

    $key = "$Asn"
    if ($Run.AsnRouteIndexes.ContainsKey($key)) { return $Run.AsnRouteIndexes[$key] }

    $snapshot = Get-AsnSnapshot -Run $Run -Asn $Asn
    if (-not $snapshot) { return $null }

    try {
        $index = ConvertTo-AsnRouteIndex -Cidrs $snapshot.Cidrs
        $Run.AsnRouteIndexes[$key] = $index
        return $index
    }
    catch {
        $Run.Adapter.WriteLog("AS$Asn の経路一覧のキャッシュが不正です: $($_.Exception.Message)", "WARN")
        return $null
    }
}

function Test-AllowedAsn {
    [OutputType([bool])]
    param([hashtable]$Run, [string]$IPAddress, [int64[]]$AllowedAsn)

    if (-not $AllowedAsn) { return $true }

    $address = [System.Net.IPAddress]::Parse($IPAddress)
    $unavailable = @()
    foreach ($asn in $AllowedAsn) {
        $index = Get-AsnRouteIndex -Run $Run -Asn $asn
        if (-not $index) {
            $unavailable += $asn
            continue
        }
        if (Test-AsnRouteMembership -Address $address -Index $index) { return $true }
    }

    # 経路一覧が手に入らなかった AS だけ DNS で確認する
    if ($unavailable.Count -gt 0) {
        foreach ($asn in $Run.Adapter.GetOriginAsns($IPAddress)) {
            if ($asn -in $unavailable) { return $true }
        }
    }

    $allowedText = ($AllowedAsn | ForEach-Object { "AS$_" }) -join ','
    $Run.Adapter.WriteLog("$IPAddress は許可されたAS ($allowedText) の経路に含まれません", "WARN")
    return $false
}
