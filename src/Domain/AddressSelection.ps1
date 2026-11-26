function Select-UsableIPv6 {
    param([object[]]$Candidates, [string[]]$InterfacePatterns)

    foreach ($candidate in $Candidates) {
        if ($candidate.IPAddress -and $candidate.AddressState -eq 'Preferred' -and
            $candidate.IPAddress -notlike 'fe80:*') {
            if (-not $InterfacePatterns -or
                @($InterfacePatterns | Where-Object { $candidate.InterfaceAlias -like $_ }).Count -gt 0) {
                $candidate
            }
        }
    }
}

function Test-GlobalUnicastIPv6 {
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$IPAddress
    )
    try {
        $bytes = [System.Net.IPAddress]::Parse($IPAddress).GetAddressBytes()
        # 2000::/3 の判定（先頭3ビットが 001）
        return (($bytes[0] -band 0xE0) -eq 0x20)
    }
    catch {
        return $false
    }
}

function Select-PreferredIPv6 {
    <#
    .SYNOPSIS
        グローバルIPv6候補の中から、DDNSのAAAAに載せる1件を選ぶ

    .DESCRIPTION
        判断材料になるプロパティ:
          SuffixOrigin    Random = RFC4941の一時アドレス（数時間で失効・入れ替わる）
                          Link   = 安定アドレス（プレフィックスが変わらない限り不変）
          SkipAsSource    True   = 送信元に使わない指定のアドレス（Tailscale等の仮想IF）
          ValidLifetime   RAで配布された寿命。同一RA由来だと候補間で同値になりやすい
          InterfaceIndex  同じ/64が複数NICに乗る場合（有線とWi-Fiが同一L2など）の綱引き
    #>
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Candidates
    )

    # 除外ではなく「後回し」にすることで、一時アドレスしか無い環境でも最後の砦として使える
    return $Candidates | Sort-Object `
    @{ Expression = { if ($_.SkipAsSource -eq $true) { 1 } else { 0 } } }, `
    @{ Expression = { if ($_.SuffixOrigin -eq 'Random') { 1 } else { 0 } } }, `
    @{ Expression = { $_.ValidLifetime }; Descending = $true }, `
        InterfaceIndex `
    | Select-Object -First 1
}
