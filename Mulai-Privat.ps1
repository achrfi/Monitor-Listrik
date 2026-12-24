[CmdletBinding()]
param([int]$Port = 8080, [switch]$AllowLanDashboard, [switch]$GantiToken, [switch]$LocalOnly)

$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'MonitorListrik'
$private = Join-Path $base 'private'
$exe = Join-Path $base 'mosquitto\mosquitto.exe'
$env:IOT_MQTT_CONFIG = Join-Path $PSScriptRoot 'server\data\mqtt.json'
$config = Get-Content -Raw -LiteralPath $env:IOT_MQTT_CONFIG | ConvertFrom-Json
if (!$config.tls -or !$config.ca_file -or !(Test-Path -LiteralPath $config.ca_file)) {
    throw 'Konfigurasi MQTT privat atau sertifikat CA tidak tersedia.'
}
if ($config.host -ne '127.0.0.1') {
    throw 'Broker privat harus memakai 127.0.0.1 untuk koneksi dari Flask.'
}
$listener = Get-NetTCPConnection -LocalAddress '0.0.0.0' -LocalPort $config.port -State Listen -ErrorAction SilentlyContinue
if ($listener -and ((Get-Process -Id $listener.OwningProcess).Path -ne $exe)) {
    throw "Port MQTT $($config.port) sedang dipakai aplikasi lain."
}
if (!$listener) {
    $broker = Start-Process -FilePath $exe -WorkingDirectory $private -ArgumentList '-c broker.conf' `
        -RedirectStandardOutput (Join-Path $private 'broker-stdout.log') `
        -RedirectStandardError (Join-Path $private 'broker-error.log') -WindowStyle Hidden -PassThru
    if ($broker.WaitForExit(800)) {
        throw "Broker berhenti. Periksa $private\broker-error.log dan broker.log."
    }
}
Write-Host "MQTT privat: $env:COMPUTERNAME.local:$($config.port) (TLS)"
& (Join-Path $PSScriptRoot 'Mulai-Monitor.ps1') -Port $Port `
    -LocalOnly:$LocalOnly -AllowLanDashboard:$AllowLanDashboard -GantiToken:$GantiToken
