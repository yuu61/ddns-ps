# Python の base64.b85encode / b85decode と同じ文字集合（RFC 1924）
$script:Base85Chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#$%&()*+-;<=>?@^_`{|}~'

function ConvertTo-Base85 {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]]$Bytes)

    $padding = (4 - $Bytes.Length % 4) % 4
    $padded = [byte[]]::new($Bytes.Length + $padding)
    [Array]::Copy($Bytes, $padded, $Bytes.Length)

    $sb = [System.Text.StringBuilder]::new()
    $chunk = [char[]]::new(5)
    for ($i = 0; $i -lt $padded.Length; $i += 4) {
        [uint64]$word = ([uint64]$padded[$i] -shl 24) -bor ([uint64]$padded[$i + 1] -shl 16) -bor
        ([uint64]$padded[$i + 2] -shl 8) -bor [uint64]$padded[$i + 3]
        for ($j = 4; $j -ge 0; $j--) {
            $chunk[$j] = $script:Base85Chars[[int]($word % 85)]
            $word = [Math]::Floor($word / 85)
        }
        [void]$sb.Append($chunk)
    }
    return $sb.ToString(0, $sb.Length - $padding)
}

function ConvertFrom-Base85 {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    $padding = (5 - $Text.Length % 5) % 5
    $padded = $Text + ('~' * $padding)
    $out = [byte[]]::new($padded.Length / 5 * 4)
    for ($i = 0; $i -lt $padded.Length; $i += 5) {
        [uint64]$word = 0
        for ($j = 0; $j -lt 5; $j++) {
            $v = $script:Base85Chars.IndexOf($padded[$i + $j])
            if ($v -lt 0) { throw "base85として不正な文字があります: $($padded[$i + $j])" }
            $word = $word * 85 + $v
        }
        if ($word -gt [uint32]::MaxValue) { throw "base85の値が範囲外です" }
        $o = $i / 5 * 4
        $out[$o] = ($word -shr 24) -band 0xFF
        $out[$o + 1] = ($word -shr 16) -band 0xFF
        $out[$o + 2] = ($word -shr 8) -band 0xFF
        $out[$o + 3] = $word -band 0xFF
    }
    $result = [byte[]]::new($out.Length - $padding)
    [Array]::Copy($out, $result, $result.Length)
    return , $result
}

function Compress-AsnSnapshot {
    # スナップショット → キー順を揃えたコンパクトJSON → zlib → base85
    param([Parameter(Mandatory = $true)][System.Collections.IDictionary]$Snapshot)

    # Python の json.dumps(sort_keys=True, separators=(",", ":")) と同じキー順（序数順）
    $keys = [string[]]@($Snapshot.Keys)
    [Array]::Sort($keys, [StringComparer]::Ordinal)
    $sorted = [ordered]@{}
    foreach ($k in $keys) { $sorted[$k] = $Snapshot[$k] }
    $json = $sorted | ConvertTo-Json -Depth 5 -Compress

    $ms = [System.IO.MemoryStream]::new()
    $zs = [System.IO.Compression.ZLibStream]::new($ms, [System.IO.Compression.CompressionLevel]::SmallestSize)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $zs.Write($bytes, 0, $bytes.Length)
    $zs.Dispose()
    return ConvertTo-Base85 $ms.ToArray()
}

function Expand-AsnSnapshot {
    # base85 → zlib展開 → JSON → スナップショット
    param([Parameter(Mandatory = $true)][string]$Data)

    $stream = [System.IO.MemoryStream]::new((ConvertFrom-Base85 $Data))
    $zs = [System.IO.Compression.ZLibStream]::new($stream, [System.IO.Compression.CompressionMode]::Decompress)
    $reader = [System.IO.StreamReader]::new($zs, [System.Text.Encoding]::UTF8)
    try {
        return ($reader.ReadToEnd() | ConvertFrom-Json -AsHashtable)
    }
    finally {
        $reader.Dispose()
    }
}
