function Read-DdnsCache {
    param($Adapter)

    # Records は「レコード名|タイプ」、AsnSnapshots は AS 番号をキーにする
    $cache = @{ Records = @{}; AsnSnapshots = @{} }
    if (Test-Path -LiteralPath $Adapter.CacheFile) {
        try {
            $loaded = Get-Content -LiteralPath $Adapter.CacheFile -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable
            if ($loaded.Records -is [hashtable]) { $cache.Records = $loaded.Records }
            if ($loaded.AsnSnapshots -is [hashtable]) { $cache.AsnSnapshots = $loaded.AsnSnapshots }
        }
        catch {
            $Adapter.WriteLog("キャッシュファイルの読み込みに失敗しました: $_", "WARN")
        }
    }
    return $cache
}

function Save-DdnsCache {
    param($Adapter, [hashtable]$Cache)

    # 設定から外れた AS の経路一覧は捨てる
    $activeAsns = @($Adapter.Settings.IPv4ASN + $Adapter.Settings.IPv6ASN | ForEach-Object { "$_" })
    $snapshots = [ordered]@{}
    foreach ($key in @($Cache.AsnSnapshots.Keys) | Sort-Object { [int64]$_ }) {
        if ($key -in $activeAsns) { $snapshots[$key] = $Cache.AsnSnapshots[$key] }
    }

    [ordered]@{
        Records      = $Cache.Records
        LastUpdated  = (Get-Date -Format $Adapter.Settings.DateTimeFormat)
        AsnSnapshots = $snapshots
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $Adapter.CacheFile -Encoding UTF8
}

function Read-DdnsAsnSnapshot {
    param([hashtable]$Cache, [int64]$Asn)

    $data = $Cache.AsnSnapshots["$Asn"]
    if (-not ($data -is [string]) -or -not $data) { return $null }

    $snapshot = Expand-AsnSnapshot -Data $data
    if ($snapshot.schema_version -ne 1 -or $snapshot.source -ne $script:RipeStatUri -or
        @($snapshot.asns).Count -ne 1 -or [int64]@($snapshot.asns)[0] -ne $Asn -or
        @($snapshot.cidrs).Count -eq 0) {
        throw "スナップショットの形式またはASが一致しません"
    }
    return @{ Cidrs = $snapshot.cidrs; FetchedAt = $snapshot.fetched_at }
}

function Save-DdnsAsnSnapshot {
    param($Adapter, [hashtable]$Cache, [int64]$Asn, [hashtable]$Snapshot)

    $key = "$Asn"
    $serialized = @{
        schema_version = 1
        source         = $script:RipeStatUri
        fetched_at     = $Snapshot.FetchedAt.ToString('yyyy-MM-ddTHH:mm:ss.ffffff+00:00')
        asns           = @($Asn)
        query_times    = @{ $key = $Snapshot.QueryTime }
        cidrs          = $Snapshot.Cidrs
    }
    $Cache.AsnSnapshots[$key] = Compress-AsnSnapshot -Snapshot $serialized
    Save-DdnsCache -Adapter $Adapter -Cache $Cache
}
