. (Join-Path $PSScriptRoot 'Settings.ps1')
. (Join-Path $PSScriptRoot 'AsnSnapshotCodec.ps1')
. (Join-Path $PSScriptRoot 'Cache.ps1')
. (Join-Path $PSScriptRoot 'Network.ps1')
. (Join-Path $PSScriptRoot 'RipeStat.ps1')
. (Join-Path $PSScriptRoot 'Route53.ps1')

function New-DdnsAdapter {
    <#
    .SYNOPSIS
        DDNS の入出力を提供するアダプターを組み立てます。
    .PARAMETER RootPath
        ログと IP キャッシュを配置するディレクトリ。
    .PARAMETER Settings
        ログ出力や Route 53 の更新に使う設定。
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'The factory only creates an in-memory adapter. I/O happens when its methods are called.')]
    param([string]$RootPath, $Settings)

    $adapter = [pscustomobject]@{
        Settings  = $Settings
        LogDir    = Join-Path $RootPath 'logs'
        LogFile   = Join-Path $RootPath 'logs/ddns.log'
        CacheFile = Join-Path $RootPath 'ip_cache.json'
    }

    $adapter | Add-Member -MemberType ScriptMethod -Name WriteLog -Value {
        param([string]$Message, [string]$Level = 'INFO')

        $timestamp = Get-Date -Format $this.Settings.DateTimeFormat
        $entry = "[$timestamp] [$Level] $Message"

        if (-not (Test-Path -LiteralPath $this.LogDir)) {
            New-Item -ItemType Directory -Path $this.LogDir -Force | Out-Null
        }
        if ((Test-Path -LiteralPath $this.LogFile) -and (Get-Item -LiteralPath $this.LogFile).Length -gt $this.Settings.MaxLogSize) {
            Move-Item -LiteralPath $this.LogFile -Destination "$($this.LogFile).old" -Force
        }
        Add-Content -LiteralPath $this.LogFile -Value $entry -Encoding UTF8
        Write-Information $entry -InformationAction Continue
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name ReadCache -Value { Read-DdnsCache -Adapter $this }
    $adapter | Add-Member -MemberType ScriptMethod -Name SaveCache -Value {
        param($Cache)
        Save-DdnsCache -Adapter $this -Cache $Cache
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name ReadAsnSnapshot -Value {
        param($Cache, $Asn)
        Read-DdnsAsnSnapshot -Cache $Cache -Asn $Asn
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name SaveAsnSnapshot -Value {
        param($Cache, $Asn, $Snapshot)
        Save-DdnsAsnSnapshot -Adapter $this -Cache $Cache -Asn $Asn -Snapshot $Snapshot
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name GetIPv4 -Value { Get-DdnsIPv4 -Adapter $this }
    $adapter | Add-Member -MemberType ScriptMethod -Name GetIPv6Candidates -Value { Get-NetIPAddress -AddressFamily IPv6 }
    $adapter | Add-Member -MemberType ScriptMethod -Name GetAsnRoutes -Value {
        param($Asn)
        Get-RipeStatPrefix -Asn $Asn
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name GetOriginAsns -Value {
        param($IPAddress)
        Get-DdnsOriginAsn -Adapter $this -IPAddress $IPAddress
    }
    $adapter | Add-Member -MemberType ScriptMethod -Name UpdateRecord -Value {
        param($Name, $Type, $Address)
        Update-Route53Record -Adapter $this -RecordName $Name -RecordType $Type -Value $Address
    }

    return $adapter
}

Export-ModuleMember -Function New-DdnsAdapter, Read-DdnsConfiguration
