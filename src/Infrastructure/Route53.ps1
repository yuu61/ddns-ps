function Update-Route53Record {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        $Adapter,
        [Parameter(Mandatory = $true)]
        [string]$RecordName,
        [Parameter(Mandatory = $true)]
        [string]$RecordType,
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    # レコード名が.で終わっていない場合は追加
    $fqdn = $RecordName.EndsWith(".") ? $RecordName : "$RecordName."
    if (-not $PSCmdlet.ShouldProcess("$fqdn ($RecordType)", "Route 53 のレコードを $Value に更新")) {
        return $false
    }

    $changeBatch = @{
        Comment = "DDNS update - $(Get-Date -Format $Adapter.Settings.DateTimeFormat)"
        Changes = @(
            @{
                Action            = "UPSERT"
                ResourceRecordSet = @{
                    Name            = $fqdn
                    Type            = $RecordType
                    TTL             = $Adapter.Settings.TTL
                    ResourceRecords = @(@{ Value = $Value })
                }
            }
        )
    } | ConvertTo-Json -Depth 10

    # 一時ファイルにJSON保存（PS7: -Encoding utf8 はBOMなし）
    $tempFile = [System.IO.Path]::GetTempFileName()

    try {
        $changeBatch | Set-Content -LiteralPath $tempFile -Encoding utf8 -NoNewline -ErrorAction Stop
        $result = aws route53 change-resource-record-sets `
            --hosted-zone-id $Adapter.Settings.HostedZoneId `
            --change-batch "file://$tempFile" `
            --profile $Adapter.Settings.AwsProfile 2>&1

        if ($LASTEXITCODE -eq 0) {
            $Adapter.WriteLog("$fqdn の $RecordType レコードを更新しました: $Value", "INFO")
            return $true
        }
        $Adapter.WriteLog("$fqdn の $RecordType レコードの更新に失敗しました: $result", "ERROR")
        return $false
    }
    catch {
        $Adapter.WriteLog("$RecordType レコードの更新中にエラーが発生しました: $_", "ERROR")
        return $false
    }
    finally {
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}
