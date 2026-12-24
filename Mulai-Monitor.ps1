[CmdletBinding()]
param([int]$Port = 8080, [switch]$LocalOnly, [switch]$AllowLanDashboard, [switch]$GantiToken)

$ErrorActionPreference = 'Stop'
$private = Join-Path $env:LOCALAPPDATA 'MonitorListrik\private'
$cert = Join-Path $private 'dashboard.pem'
$key = Join-Path $private 'dashboard.key'
$https = $Port -eq 8080 -and (Test-Path -LiteralPath $cert) -and (Test-Path -LiteralPath $key)

function Show-DashboardAddress([bool]$Lan) {
    Write-Host "Dashboard di laptop: http://127.0.0.1:$Port/"
    if (!$Lan) {
        Write-Host 'Akses hanya dari laptop.'
        return
    }
    Write-Host 'Dashboard memakai HTTP di semua antarmuka IPv4. Gunakan jaringan tepercaya.'
    if ($https) {
        Write-Host "Tambah Wi-Fi dari HP: https://$env:COMPUTERNAME.local:8443/"
        Write-Host 'Gunakan sertifikat CA dari laptop. Jangan abaikan peringatan sertifikat.'
    }
    $addresses = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4Address -and $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
        ForEach-Object { $_.IPv4Address.IPAddress }
    foreach ($ip in $addresses) {
        Write-Host "HP di jaringan yang sama: http://${ip}:$Port/"
        if ($https) { Write-Host "HTTPS jika IP ada di sertifikat: https://${ip}:8443/" }
    }
    if (!$addresses) { Write-Host "Untuk HP, pakai IP Wi-Fi laptop dan port $Port." }
}

Push-Location $PSScriptRoot
try {
    if ($LocalOnly -and $AllowLanDashboard) {
        throw 'Pilih salah satu: -LocalOnly atau -AllowLanDashboard.'
    }
    if ($GantiToken -and $env:IOT_OPERATOR_TOKEN) {
        throw 'Token diatur lewat IOT_OPERATOR_TOKEN. Ganti di sumbernya dan restart dashboard.'
    }
    $data = Join-Path $PSScriptRoot 'server\data'
    $keyPath = Join-Path $data 'operator.txt'
    $python = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'
    $listener = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalAddress -in '127.0.0.1', '0.0.0.0', '::' } | Select-Object -First 1
    if ($listener) {
        $process = Get-CimInstance Win32_Process -Filter "ProcessId = $($listener.OwningProcess)"
        $fileArg = '--operator-file\s+"?' + [regex]::Escape($keyPath) + '"?(?:\s|$)'
        if ($process.CommandLine -notmatch '\-m\s+server\s' -or $process.CommandLine -notmatch $fileArg) {
            throw "Port $Port dipakai proses lain atau server tanpa dukungan berkas token. Token tidak diubah."
        }
        Write-Host "Dashboard sudah aktif (PID $($listener.OwningProcess))."
        $lanActive = $listener.LocalAddress -in '0.0.0.0', '::'
        Show-DashboardAddress $lanActive
        if ($lanActive -ne (!$LocalOnly)) {
            Write-Warning 'Mode akses server aktif belum berubah. Hentikan dashboard lalu jalankan ulang untuk mengganti mode.'
        }
        if (!$GantiToken) {
            Write-Host 'Untuk mengganti token, jalankan lagi dengan -GantiToken.'
            return
        }
    }
    if (-not (Test-Path -LiteralPath 'app/build/web/index.html')) {
        Write-Warning 'Dashboard web belum dibangun. Jalankan flutter build web dari folder app.'
    }

    New-Item -ItemType Directory -Path $data -Force | Out-Null
    if (-not $env:IOT_MQTT_CONFIG) { $env:IOT_MQTT_CONFIG = Join-Path $data 'mqtt.json' }
    if (-not (Test-Path -LiteralPath $env:IOT_MQTT_CONFIG)) {
        throw 'Salin server\mqtt.example.json ke server\data\mqtt.json dan isi konfigurasi broker.'
    }
    if (-not (Test-Path -LiteralPath $python)) {
        python -m venv .venv
        if ($LASTEXITCODE -ne 0) { throw 'Gagal menyiapkan Python.' }
    }
    & $python -c 'import flask, waitress, paho.mqtt.client as mqtt; assert mqtt.CallbackAPIVersion.VERSION2'
    if ($LASTEXITCODE -ne 0) {
        & $python -m pip install -r requirements.txt
        if ($LASTEXITCODE -ne 0) { throw 'Gagal memasang dependensi server.' }
    }

    $tokenArgs = @()
    if (!$env:IOT_OPERATOR_TOKEN) {
        $options = @()
        if ($GantiToken) { $options += '--rotate' }
        & $python .\server\operator_token.py $keyPath @options
        if ($LASTEXITCODE -ne 0) { throw 'Gagal menyiapkan token operator.' }
        if ($GantiToken) { Write-Host 'Token baru sudah dibuat. Silakan masuk ulang.' }
        Write-Host "Token operator tersimpan di server\data\operator.txt. Jangan bagikan isinya."
        $tokenArgs = @('--operator-file', $keyPath)
    }
    if ($listener) { return }

    $bindAddress = if ($LocalOnly) { '127.0.0.1' } else { '0.0.0.0' }
    $tlsArgs = @()
    if ($https) {
        $tlsArgs = @('--https-port', '8443', '--cert', $cert, '--key', $key)
    }
    Show-DashboardAddress (!$LocalOnly)
    & $python -m server --host $bindAddress --port $Port @tokenArgs @tlsArgs
    if ($LASTEXITCODE -ne 0) { throw 'Server berhenti karena terjadi kesalahan.' }
} finally {
    Pop-Location
}
