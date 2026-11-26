function Read-EnvFile {
    # KEY=VALUE 形式を読み込む（空行と # で始まる行は無視、= は最初の1つで分割）
    param([Parameter(Mandatory = $true)][string]$Path)

    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction Stop) {
        $trimmed = $line.Trim()
        if (-not $trimmed -or $trimmed.StartsWith('#')) { continue }

        $idx = $trimmed.IndexOf('=')
        if ($idx -lt 1) { continue }

        $key = $trimmed.Substring(0, $idx).Trim()
        $value = $trimmed.Substring($idx + 1).Trim()
        # 前後のクォートを除去
        if ($value.Length -ge 2 -and (
                ($value.StartsWith('"') -and $value.EndsWith('"')) -or
                ($value.StartsWith("'") -and $value.EndsWith("'")))) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        $values[$key] = $value
    }
    return $values
}

function ConvertTo-ByteSize {
    # "10MB" / "512KB" / "1GB" / "1048576" をバイト数に変換
    param([Parameter(Mandatory = $true)][string]$Value)

    if ($Value -notmatch '^\s*(\d+)\s*(KB|MB|GB)?\s*$') {
        throw "MaxLogSize の形式が不正です: $Value （例: 10MB）"
    }
    $multiplier = switch ($Matches[2]) {
        'KB' { 1KB }
        'MB' { 1MB }
        'GB' { 1GB }
        default { 1 }
    }
    return [int64]$Matches[1] * $multiplier
}

function Split-ListValue {
    param([string]$Value)
    return @(($Value -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-EnvValue {
    param([hashtable]$Values, [string]$Key, [string]$Default)
    $v = $Values[$Key]
    return [string]::IsNullOrWhiteSpace($v) ? $Default : $v
}

function ConvertTo-AsnList {
    # "2497" / "AS2497" / "AS2497,AS17511" を AS番号の配列に変換
    param([string]$Key, [string]$Value)

    foreach ($item in Split-ListValue $Value) {
        if ($item -notmatch '^(?i)(AS)?(\d+)$') {
            throw "$Key の形式が不正です: $item （例: AS2497）"
        }
        [int64]$Matches[2]
    }
}

function Read-DdnsConfiguration {
    <#
    .SYNOPSIS
        .env から DDNS の設定を読み込み、必要な項目と値を検証します。
    .PARAMETER Path
        読み込む .env のパス。
    #>
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw ".env が見つかりません: $Path （.env.example をコピーして作成してください）"
    }
    $envValues = Read-EnvFile -Path $Path

    $ttlRaw = Get-EnvValue -Values $envValues -Key 'TTL' -Default '300'
    $ttl = 0
    if (-not [int]::TryParse($ttlRaw, [ref]$ttl) -or $ttl -le 0) {
        throw "TTL の値が不正です: $ttlRaw"
    }

    $recordTypes = @(Split-ListValue (Get-EnvValue -Values $envValues -Key 'Types' -Default 'A,AAAA') | ForEach-Object { $_.ToUpperInvariant() })
    foreach ($t in $recordTypes) {
        if ($t -notin @('A', 'AAAA')) {
            throw "Types には A または AAAA を指定してください: $t"
        }
    }

    $asnCacheHoursRaw = Get-EnvValue -Values $envValues -Key 'AsnCacheHours' -Default '24'
    $asnCacheHours = 0
    if (-not [int]::TryParse($asnCacheHoursRaw, [ref]$asnCacheHours) -or $asnCacheHours -le 0) {
        throw "AsnCacheHours の値が不正です: $asnCacheHoursRaw"
    }

    $settings = [pscustomobject]@{
        HostedZoneId   = Get-EnvValue -Values $envValues -Key 'HostedZoneId'
        TTL            = $ttl
        AwsProfile     = Get-EnvValue -Values $envValues -Key 'AwsProfile' -Default 'default'
        MaxLogSize     = ConvertTo-ByteSize (Get-EnvValue -Values $envValues -Key 'MaxLogSize' -Default '10MB')
        DateTimeFormat = Get-EnvValue -Values $envValues -Key 'DateTimeFormat' -Default 'yyyy-MM-dd HH:mm:ss'
        IPv6Interface  = @(Split-ListValue (Get-EnvValue -Values $envValues -Key 'IPv6Interface'))
        IPv4ASN        = @(ConvertTo-AsnList -Key 'IPv4ASN' -Value (Get-EnvValue -Values $envValues -Key 'IPv4ASN'))
        IPv6ASN        = @(ConvertTo-AsnList -Key 'IPv6ASN' -Value (Get-EnvValue -Values $envValues -Key 'IPv6ASN'))
        AsnCacheHours  = $asnCacheHours
        RecordNames    = @(Split-ListValue (Get-EnvValue -Values $envValues -Key 'Records'))
        RecordTypes    = $recordTypes
    }

    if ([string]::IsNullOrWhiteSpace($settings.HostedZoneId) -or $settings.HostedZoneId -in @("hosted-zone-id", "YOUR_HOSTED_ZONE_ID")) {
        throw "HostedZoneIdが設定されていません。.env を編集してください。"
    }
    if ($settings.RecordNames.Count -eq 0) {
        throw "更新対象のRecordsが設定されていません。.env を編集してください。"
    }
    if ($recordTypes.Count -eq 0) {
        throw "Typesが設定されていません。.env を編集してください。"
    }

    return $settings
}
