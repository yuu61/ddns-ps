function Get-GlobalIPv6 {
    param([hashtable]$Run, [string[]]$InterfacePatterns, [int64[]]$AllowedAsn)

    $adapter = $Run.Adapter
    try {
        $usable = @(Select-UsableIPv6 -Candidates ($adapter.GetIPv6Candidates()) -InterfacePatterns $InterfacePatterns)
        if ($InterfacePatterns.Count -gt 0 -and $usable.Count -eq 0) {
            $adapter.WriteLog("IPv6Interface ($($InterfacePatterns -join ', ')) に有効なIPv6アドレスがありません", "WARN")
            return $null
        }

        $globalCandidates = @($usable | Where-Object { Test-GlobalUnicastIPv6 -IPAddress $_.IPAddress })

        # 同じ /64 は一度だけ AS を確認する
        if ($globalCandidates.Count -gt 0 -and $AllowedAsn.Count -gt 0) {
            $asnResultByPrefix = @{}
            $globalCandidates = @($globalCandidates | Where-Object {
                    $candidateIP = $_.IPAddress
                    $bytes = [System.Net.IPAddress]::Parse($candidateIP).GetAddressBytes()
                    $prefix = [Convert]::ToHexString($bytes, 0, 8)
                    if (-not $asnResultByPrefix.ContainsKey($prefix)) {
                        $asnResultByPrefix[$prefix] = Test-AllowedAsn -Run $Run -IPAddress $candidateIP -AllowedAsn $AllowedAsn
                    }
                    $asnResultByPrefix[$prefix]
                })
            if ($globalCandidates.Count -eq 0) {
                $allowedText = ($AllowedAsn | ForEach-Object { "AS$_" }) -join ','
                $adapter.WriteLog("許可されたAS ($allowedText) のIPv6アドレスがありません", "WARN")
                return $null
            }
        }

        if ($globalCandidates.Count -gt 0) {
            $selected = Select-PreferredIPv6 -Candidates $globalCandidates
            $adapter.WriteLog("IPv6候補 $($globalCandidates.Count) 件から選択: $($selected.IPAddress) [IF=$($selected.InterfaceAlias) / SuffixOrigin=$($selected.SuffixOrigin)]")
            if ($selected.SuffixOrigin -eq 'Random') {
                $adapter.WriteLog("一時アドレスが選ばれています。数時間ごとにAAAAが変動します: $($selected.IPAddress)", "WARN")
            }
            return $selected.IPAddress
        }

        $ula = $usable | Where-Object { $_.IPAddress -match '^(?i)f[cd]' } | Select-Object -ExpandProperty IPAddress -First 1
        if ($ula) {
            $adapter.WriteLog("グローバルIPv6(2000::/3)が見つからず、ULAのみ検出されました: $ula", "WARN")
        }
        else {
            $adapter.WriteLog("グローバルIPv6アドレスが見つかりませんでした", "WARN")
        }
        return $null
    }
    catch {
        $adapter.WriteLog("IPv6アドレスの取得に失敗しました: $_", "ERROR")
        return $null
    }
}
