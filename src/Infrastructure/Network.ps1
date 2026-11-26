function Get-DdnsIPv4 {
    param($Adapter)

    try {
        $ip = (Invoke-RestMethod -Uri "https://api.ipify.org?format=json" -TimeoutSec 10).ip

        # IPv4形式の検証（PS7: 三項演算子）
        return ($ip -match '^\d{1,3}(\.\d{1,3}){3}$') ? $ip : $(
            $Adapter.WriteLog("無効なIPv4形式が返されました: $ip", "ERROR")
            $null
        )
    }
    catch {
        $Adapter.WriteLog("IPv4アドレスの取得に失敗しました: $_", "ERROR")
        return $null
    }
}

function Get-DdnsOriginAsn {
    <#
    .SYNOPSIS
        IPアドレスの経路広告元AS番号を Team Cymru の DNS (TXT) で調べる
    .OUTPUTS
        AS番号の配列（複数ASから広告されている場合あり）。調べられなければ空
    #>
    param($Adapter, [Parameter(Mandatory = $true)][string]$IPAddress)

    $addr = [System.Net.IPAddress]::Parse($IPAddress)
    if ($addr.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
        $octets = $IPAddress -split '\.'
        $query = "$($octets[3]).$($octets[2]).$($octets[1]).$($octets[0]).origin.asn.cymru.com"
    }
    else {
        $hex = -join ($addr.GetAddressBytes() | ForEach-Object { $_.ToString('x2') })
        $query = (($hex.ToCharArray())[31..0] -join '.') + '.origin6.asn.cymru.com'
    }

    try {
        # 応答例: "2497 | 2001:240::/32 | JP | apnic | 2000-03-08"
        $txt = (Resolve-DnsName -Name $query -Type TXT -DnsOnly -ErrorAction Stop |
                Where-Object { $_.Strings } | Select-Object -First 1).Strings -join ''
        $asnField = ($txt -split '\|')[0].Trim()
        return @($asnField -split '\s+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int64]$_ })
    }
    catch {
        $Adapter.WriteLog("AS番号の取得に失敗しました ($IPAddress): $($_.Exception.Message)", "WARN")
        return @()
    }
}
