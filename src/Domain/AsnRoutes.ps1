function ConvertTo-BigInteger {
    # ネットワークバイトオーダーのアドレスを符号なし整数に変換する
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)

    $littleEndian = [byte[]]::new($Bytes.Length + 1)   # 末尾の0で符号なしとして扱わせる
    for ($i = 0; $i -lt $Bytes.Length; $i++) {
        $littleEndian[$i] = $Bytes[$Bytes.Length - 1 - $i]
    }
    return [System.Numerics.BigInteger]::new($littleEndian)
}

function ConvertFrom-BigInteger {
    param(
        [Parameter(Mandatory = $true)][System.Numerics.BigInteger]$Value,
        [Parameter(Mandatory = $true)][int]$Length
    )

    $littleEndian = $Value.ToByteArray()
    $bytes = [byte[]]::new($Length)
    for ($i = 0; $i -lt $Length -and $i -lt $littleEndian.Length; $i++) {
        $bytes[$Length - 1 - $i] = $littleEndian[$i]
    }
    return [System.Net.IPAddress]::new($bytes)
}

function ConvertTo-AddressInterval {
    # "2001:240::/32" → @{ Family = 'v6'; Start; End; PrefixLength; Cidr = 正規化したCIDR }
    param([Parameter(Mandatory = $true)][string]$Cidr)

    $parts = $Cidr -split '/'
    if ($parts.Count -ne 2 -or $parts[0] -match '%') { throw "CIDRの形式が不正です: $Cidr" }
    $addr = [System.Net.IPAddress]::Parse($parts[0])
    $bytes = $addr.GetAddressBytes()
    $bits = $bytes.Length * 8
    $prefixLength = 0
    if (-not [int]::TryParse($parts[1], [ref]$prefixLength) -or $prefixLength -lt 0 -or $prefixLength -gt $bits) {
        throw "プレフィックス長が不正です: $Cidr"
    }

    $size = [System.Numerics.BigInteger]::Pow(2, $bits - $prefixLength)
    $value = ConvertTo-BigInteger $bytes
    $start = $value - [System.Numerics.BigInteger]::Remainder($value, $size)
    return @{
        Family       = ($bits -eq 32) ? 'v4' : 'v6'
        Start        = $start
        End          = $start + $size - 1
        PrefixLength = $prefixLength
        Cidr         = "$(ConvertFrom-BigInteger -Value $start -Length $bytes.Length)/$prefixLength"
    }
}

function Merge-AddressInterval {
    # 同じアドレス種別の範囲を開始順に並べ、入れ子・重複・隣接をまとめる
    param([object[]]$Intervals)

    $merged = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($iv in $Intervals | Sort-Object { $_.Start }) {
        $last = ($merged.Count -gt 0) ? $merged[$merged.Count - 1] : $null
        if ($last -and $iv.Start -le $last.End + 1) {
            if ($iv.End -gt $last.End) { $last.End = $iv.End }
        }
        else {
            $merged.Add(@{ Start = $iv.Start; End = $iv.End })
        }
    }
    return $merged.ToArray()   # 呼び出し側は @() で受ける
}

function ConvertTo-CidrBlock {
    # 開始〜終了の範囲を、最小個数のCIDRに分解する（Python の collapse_addresses と同じ結果）
    param(
        [Parameter(Mandatory = $true)][System.Numerics.BigInteger]$Start,
        [Parameter(Mandatory = $true)][System.Numerics.BigInteger]$End,
        [Parameter(Mandatory = $true)][int]$Length   # 4 = IPv4 / 16 = IPv6
    )

    $bits = $Length * 8
    while ($Start -le $End) {
        # 開始アドレスの末尾の0ビット数 = 置けるブロックの最大サイズ
        $hostBits = 0
        while ($hostBits -lt $bits -and [System.Numerics.BigInteger]::Remainder($Start, [System.Numerics.BigInteger]::Pow(2, $hostBits + 1)).IsZero) {
            $hostBits++
        }
        while ([System.Numerics.BigInteger]::Pow(2, $hostBits) -gt ($End - $Start + 1)) { $hostBits-- }
        "$(ConvertFrom-BigInteger -Value $Start -Length $Length)/$($bits - $hostBits)"
        $Start += [System.Numerics.BigInteger]::Pow(2, $hostBits)
    }
}

# 公開経路として許可しない範囲（AS の経路一覧に混ざっていたら応答ごと不正として扱う）
$script:NonPublicIntervals = @(
    '0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
    '172.16.0.0/12', '192.0.0.0/24', '192.0.2.0/24', '192.168.0.0/16', '198.18.0.0/15',
    '198.51.100.0/24', '203.0.113.0/24', '224.0.0.0/3',
    '2001:db8::/32'
) | ForEach-Object { ConvertTo-AddressInterval $_ }

function Test-PublicInterval {
    [OutputType([bool])]
    param([Parameter(Mandatory = $true)][hashtable]$Interval)

    if ($Interval.PrefixLength -eq 0) { return $false }
    # IPv6はグローバルユニキャスト(2000::/3)の中だけ
    if ($Interval.Family -eq 'v6' -and -not (Test-GlobalUnicastIPv6 -IPAddress ($Interval.Cidr -split '/')[0])) {
        return $false
    }
    foreach ($np in $script:NonPublicIntervals) {
        if ($np.Family -eq $Interval.Family -and $Interval.Start -le $np.End -and $np.Start -le $Interval.End) {
            return $false
        }
    }
    return $true
}

function Test-AddressInInterval {
    # bisect_right(starts, target) - 1 の範囲だけを見ればよい（範囲は統合済みで重ならない）
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][System.Numerics.BigInteger]$Target,
        [Parameter(Mandatory = $true)][hashtable]$Interval
    )

    $starts = $Interval.Starts
    if ($starts.Count -eq 0) { return $false }
    $index = [Array]::BinarySearch($starts, $Target)
    if ($index -lt 0) { $index = (-bnot $index) - 1 }   # 見つからなければ Target より小さい最後の開始
    return ($index -ge 0 -and $Target -le $Interval.Ends[$index])
}

function Merge-AsnPrefix {
    param([hashtable]$Prefixes)

    foreach ($family in 'v4', 'v6') {
        $intervals = foreach ($cidr in $Prefixes[$family]) {
            $interval = ConvertTo-AddressInterval $cidr
            if ($interval.Family -ne $family) { throw "$family の一覧に別の種別の経路があります: $cidr" }
            if (-not (Test-PublicInterval $interval)) { throw "公開経路として許可できないCIDRです: $cidr" }
            $interval
        }

        # 重複と隣接経路だけを統合し、許可範囲は広げない
        $length = ($family -eq 'v4') ? 4 : 16
        foreach ($interval in Merge-AddressInterval @($intervals)) {
            ConvertTo-CidrBlock -Start $interval.Start -End $interval.End -Length $length
        }
    }
}

function ConvertTo-AsnRouteIndex {
    param([string[]]$Cidrs)

    $index = @{}
    $intervals = @($Cidrs | ForEach-Object { ConvertTo-AddressInterval $_ })
    foreach ($family in 'v4', 'v6') {
        # キャッシュを読み込むときも重なりを統合する
        $merged = @(Merge-AddressInterval @($intervals | Where-Object { $_.Family -eq $family }))
        $index[$family] = @{
            Starts = [System.Numerics.BigInteger[]]@($merged | ForEach-Object { $_.Start })
            Ends   = [System.Numerics.BigInteger[]]@($merged | ForEach-Object { $_.End })
        }
    }
    return $index
}

function Test-AsnRouteMembership {
    [OutputType([bool])]
    param([System.Net.IPAddress]$Address, [hashtable]$Index)

    $family = ($Address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) ? 'v4' : 'v6'
    $target = ConvertTo-BigInteger $Address.GetAddressBytes()
    return (Test-AddressInInterval -Target $target -Interval $Index[$family])
}
