$script:RipeStatUri = 'https://stat.ripe.net/data/ris-prefixes/data.json'

function Get-RipeStatPrefix {
    param([int64]$Asn)

    $query = "resource=AS$Asn&list_prefixes=true&types=o&af=v4,v6&noise=filter&sourceapp=ddns-ps"
    $response = Invoke-RestMethod -Uri "${script:RipeStatUri}?$query" -TimeoutSec 30
    if ($response.status -ne 'ok' -or "$($response.data.resource)" -ne "$Asn") {
        throw "応答が要求したASと一致しません (status=$($response.status), resource=$($response.data.resource))"
    }

    $prefixes = @{}
    foreach ($family in 'v4', 'v6') {
        $values = @($response.data.prefixes.$family.originating | Where-Object { $_ })
        $count = [int]$response.data.counts.$family.originating
        if ($values.Count -ne $count) {
            throw "$family の経路一覧が欠落しています (件数 $count / 一覧 $($values.Count))"
        }
        $prefixes[$family] = $values
    }

    $queryTime = $response.data.query_time
    if ($queryTime -is [datetime]) { $queryTime = $queryTime.ToString('yyyy-MM-ddTHH:mm:ss') }
    return @{ Prefixes = $prefixes; QueryTime = "$queryTime" }
}
