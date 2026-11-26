#Requires -Version 7
<#
.SYNOPSIS
    DDNSスクリプトをタスクスケジューラーに登録するスクリプト

.DESCRIPTION
    Update-DDNS.ps1を指定間隔で実行するタスクを登録します。
    管理者権限が必要な場合は、UACで承認を求めて起動し直します。

.NOTES
    このスクリプトはWindows上のPowerShell 7で実行してください。
#>

# ============================================
# 設定
# ============================================
$TaskName = "DDNS-Update"
$TaskDescription = "Route53のDDNSレコードを自動更新します"
$ScriptPath = Join-Path $PSScriptRoot "Update-DDNS.ps1"
$TaskIntervalMinutes = 5                    # タスク実行間隔（分）

# ============================================
# ヘルパー関数
# ============================================
function Exit-WithError {
    param([string]$Message)
    Write-Host "エラー: $Message" -ForegroundColor Red
    exit 1
}

# ============================================
# 前提条件の確認
# ============================================

# スクリプトの存在確認
if (-not (Test-Path $ScriptPath)) {
    Exit-WithError "Update-DDNS.ps1 が見つかりません: $ScriptPath"
}

# 管理者権限の確認
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    try {
        $process = Start-Process `
            -FilePath (Join-Path $PSHOME 'pwsh.exe') `
            -ArgumentList ('-NoProfile -File "{0}"' -f $PSCommandPath) `
            -WorkingDirectory $PSScriptRoot `
            -Verb RunAs `
            -Wait `
            -PassThru `
            -ErrorAction Stop
    }
    catch {
        Exit-WithError "UACによる起動に失敗しました: $($_.Exception.Message)"
    }

    if ($process.ExitCode -eq 0) {
        Write-Host "タスク '$TaskName' が正常に登録されました" -ForegroundColor Green
    }
    else {
        Write-Host "エラー: タスク '$TaskName' の登録に失敗しました (終了コード: $($process.ExitCode))" -ForegroundColor Red
    }
    exit $process.ExitCode
}

# ============================================
# 既存タスクの確認と削除
# ============================================
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Write-Host "既存のタスク '$TaskName' を削除します..." -ForegroundColor Yellow
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

# ============================================
# タスクの作成
# ============================================
Write-Host "タスク '$TaskName' を作成します..." -ForegroundColor Cyan

# アクション: PowerShell 7でスクリプトを実行
$action = New-ScheduledTaskAction `
    -Execute "pwsh.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`"" `
    -WorkingDirectory $PSScriptRoot

# トリガー: 指定間隔で繰り返し実行
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes $TaskIntervalMinutes)

# プリンシパル: 最上位特権で実行、ログオンしていなくても実行
$principal = New-ScheduledTaskPrincipal `
    -UserId $env:USERNAME `
    -LogonType S4U `
    -RunLevel Highest

# 設定
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes $TaskIntervalMinutes) `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1)

# タスクの登録
try {
    $task = Register-ScheduledTask `
        -TaskName $TaskName `
        -Description $TaskDescription `
        -Action $action `
        -Trigger $trigger `
        -Principal $principal `
        -Settings $settings `
        -Force `
        -ErrorAction Stop

    Write-Host ""
    Write-Host "========================================" -ForegroundColor Green
    Write-Host " タスクが正常に登録されました" -ForegroundColor Green
    Write-Host "========================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "タスク名: $TaskName"
    Write-Host "実行間隔: ${TaskIntervalMinutes}分"
    Write-Host "スクリプト: $ScriptPath"
    Write-Host ""
    Write-Host "タスクの状態を確認するには:" -ForegroundColor Cyan
    Write-Host "  Get-ScheduledTask -TaskName '$TaskName' | Format-List"
    Write-Host ""
    Write-Host "手動でタスクを実行するには:" -ForegroundColor Cyan
    Write-Host "  Start-ScheduledTask -TaskName '$TaskName'"
    Write-Host ""
    Write-Host "タスクを削除するには:" -ForegroundColor Cyan
    Write-Host "  Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false"
    Write-Host ""
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    Exit-WithError "タスクの登録に失敗しました"
}
