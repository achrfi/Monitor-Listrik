[CmdletBinding()]
param([int]$Port = 8080, [switch]$LocalOnly)

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if (-not (Test-Path -LiteralPath 'app/build/web/index.html')) {
        Write-Warning 'Dashboard web belum dibangun. Jalankan flutter build web dari folder app.'
    }

    $data = Join-Path $PSScriptRoot 'server\data'
    New-Item -ItemType Directory -Path $data -Force | Out-Null
    if (-not $env:IOT_MQTT_CONFIG) { $env:IOT_MQTT_CONFIG = Join-Path $data 'mqtt.json' }
    if (-not (Test-Path -LiteralPath $env:IOT_MQTT_CONFIG)) {
        throw 'Salin server\mqtt.example.json ke server\data\mqtt.json dan isi konfigurasi broker.'
    }
    $python = Join-Path $PSScriptRoot '.venv\Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $python)) {
        python -m venv .venv
        if ($LASTEXITCODE -ne 0) { throw 'Gagal menyiapkan Python.' }
    }
    & $python -c 'import flask, waitress, paho.mqtt.client as mqtt; assert mqtt.CallbackAPIVersion.VERSION2'
    if ($LASTEXITCODE -ne 0) {
        & $python -m pip install -r requirements.txt
        if ($LASTEXITCODE -ne 0) { throw 'Gagal memasang dependensi server.' }
    }

    if (-not $env:IOT_OPERATOR_TOKEN) {
        $keyPath = Join-Path $data 'operator.txt'
        if (-not (Test-Path -LiteralPath $keyPath)) {
            & $python -c 'import secrets; print(secrets.token_urlsafe(24))' | Set-Content -Encoding ascii $keyPath
        }
        $env:IOT_OPERATOR_TOKEN = (Get-Content -Raw -LiteralPath $keyPath).Trim()
    }

    Write-Host "Dashboard di laptop: http://localhost:$Port"
    $bindAddress = '127.0.0.1'
    if (-not $LocalOnly) {
        $bindAddress = '0.0.0.0'
        Write-Host "Untuk HP, pakai IP Wi-Fi laptop dan port $Port."
    }
    Write-Host "Token operator: $env:IOT_OPERATOR_TOKEN"
    & $python -m server --host $bindAddress --port $Port
    if ($LASTEXITCODE -ne 0) { throw 'Server berhenti karena terjadi kesalahan.' }
} finally {
    Pop-Location
}
