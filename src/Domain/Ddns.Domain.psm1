. (Join-Path $PSScriptRoot 'AddressSelection.ps1')
. (Join-Path $PSScriptRoot 'AsnRoutes.ps1')

function Get-DdnsRecordPlan {
    <#
    .SYNOPSIS
        現在の IP アドレスとキャッシュを比較し、各 DNS レコードの更新要否を判定します。
    .PARAMETER Names
        対象の DNS レコード名。
    .PARAMETER Types
        対象の DNS レコードタイプ。
    .PARAMETER Addresses
        レコードタイプごとの現在の IP アドレス。
    .PARAMETER CachedRecords
        レコード名とタイプの組み合わせに対応する前回の IP アドレス。
    #>
    param(
        [string[]]$Names,
        [string[]]$Types,
        [hashtable]$Addresses,
        [hashtable]$CachedRecords
    )

    foreach ($name in $Names) {
        foreach ($type in $Types) {
            $key = "$name|$type"
            $address = $Addresses[$type]
            $cachedAddress = $CachedRecords[$key]
            $status = if (-not $address) {
                'Skipped'
            }
            elseif ($address -eq $cachedAddress) {
                'Unchanged'
            }
            else {
                'Changed'
            }
            [pscustomobject]@{
                Name             = $name
                Type             = $type
                CacheKey         = $key
                Address          = $address
                CachedAddress    = $cachedAddress
                HasCachedAddress = $CachedRecords.ContainsKey($key)
                Status           = $status
            }
        }
    }
}

Export-ModuleMember -Function Get-DdnsRecordPlan, Select-UsableIPv6, Test-GlobalUnicastIPv6,
Select-PreferredIPv6, Merge-AsnPrefix, ConvertTo-AsnRouteIndex, Test-AsnRouteMembership
