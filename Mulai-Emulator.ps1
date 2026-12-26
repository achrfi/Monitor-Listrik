[CmdletBinding()]
param([switch]$EmulatorOnly, [switch]$UpdateApk)

$ErrorActionPreference = 'Stop'
$avd = if ($env:MONITOR_AVD) { $env:MONITOR_AVD } else { 'Monitor_Listrik' }
if ($avd -notmatch '^[a-zA-Z0-9_.-]+$') { throw 'Nama MONITOR_AVD tidak valid.' }
# Port ini dikecualikan dari pemilihan perangkat di tools/demo_skenario.py.
$port = 5564
$serial = "emulator-$port"
$package = 'com.monitorlistrik.monitor_listrik'
$apk = Join-Path $PSScriptRoot 'app\build\app\outputs\flutter-apk\app-release.apk'

function Find-AndroidTool($override, $relative) {
    if ($override) {
        if (Test-Path -LiteralPath $override -PathType Leaf) {
            return (Get-Item -LiteralPath $override).FullName
        }
        throw "Lokasi tidak ditemukan: $override"
    }
    foreach ($root in @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT,
                        "$env:TEMP\codex-iot-android", "$env:LOCALAPPDATA\Android\Sdk")) {
        if (!$root) { continue }
        $path = Join-Path $root $relative
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    $tool = Get-Command (Split-Path $relative -Leaf) -CommandType Application -ErrorAction SilentlyContinue
    if ($tool) { return $tool.Source }
    throw "$relative tidak ditemukan. Periksa instalasi Android SDK."
}

$adb = Find-AndroidTool $env:MONITOR_ADB 'platform-tools\adb.exe'
$devices = & $adb devices
if ($LASTEXITCODE -ne 0) { throw 'ADB tidak dapat membaca daftar perangkat.' }
if (!($devices -match "^$serial\s")) {
    $emu = Find-AndroidTool $env:MONITOR_EMULATOR 'emulator\emulator.exe'
    $names = & $emu -list-avds
    if ($LASTEXITCODE -ne 0 -or $names -cnotcontains $avd) {
        throw "AVD $avd tidak ditemukan. Periksa Android Device Manager."
    }
    Write-Host "Menyalakan $avd ($serial)..."
    $cmd = "`"$emu`" -avd $avd -port $port -no-snapshot -no-boot-anim -gpu swiftshader_indirect -feature -Vulkan"
    if ($devices -match '^emulator-\d+\s') {
        # Beberapa jendela AVD dapat berjalan bersamaan tanpa menulis ke disk yang sama.
        $cmd += ' -read-only'
        Write-Host 'Ada emulator lain. Perubahan sesi ini tidak disimpan setelah jendela ditutup.'
    }
    $launch = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd }
    if ($launch.ReturnValue -ne 0) { throw "Emulator gagal dijalankan (kode $($launch.ReturnValue))." }
}

Write-Host "Menunggu Android di $serial..."
$deadline = (Get-Date).AddMinutes(3)
while ($true) {
    $devices = & $adb devices
    if ($LASTEXITCODE -ne 0) { throw 'Koneksi ADB gagal saat menunggu emulator.' }
    if ($devices -match "^$serial\s+device\s*$") {
        $boot = & $adb -s $serial shell getprop sys.boot_completed
        if ($LASTEXITCODE -eq 0 -and $boot -eq '1') { break }
    } elseif ($launch -and !(Get-Process -Id $launch.ProcessId -ErrorAction SilentlyContinue)) {
        throw "Emulator berhenti saat boot. Periksa AVD $avd dan port $port."
    }
    if ((Get-Date) -ge $deadline) { throw "Android belum siap setelah 3 menit ($serial)." }
    Start-Sleep -Seconds 2
}
$actual = & $adb -s $serial shell getprop ro.boot.qemu.avd_name
if ($LASTEXITCODE -ne 0 -or $actual -cne $avd) {
    throw "Identitas AVD di $serial tidak cocok dengan $avd. Tidak ada aplikasi yang diubah."
}
& $adb -s $serial shell input keyevent KEYCODE_WAKEUP
if ($EmulatorOnly) { exit 0 }

$installed = & $adb -s $serial shell pm path $package | Select-Object -First 1
$install = $UpdateApk -or !($installed -match '^package:')
if (!(Test-Path -LiteralPath $apk -PathType Leaf)) {
    if ($install) {
        throw "Emulator siap. APK belum tersedia di $apk. Build APK release terlebih dahulu."
    }
    Write-Warning 'APK lokal tidak ditemukan. Membuka aplikasi yang sudah terpasang.'
} elseif (!$install) {
    # Nomor versi dapat tetap sama saat isi build Flutter berubah.
    if ($installed -notmatch '^package:(/data/app/[a-zA-Z0-9_./=~-]+/base\.apk)$') {
        throw 'Lokasi APK emulator tidak dikenali. Gunakan -UpdateApk untuk memasang build lokal.'
    }
    $remote = & $adb -s $serial shell sha256sum $Matches[1]
    if ($LASTEXITCODE -ne 0 -or $remote -notmatch '^([0-9a-f]{64})\s') {
        throw 'Gagal memeriksa APK emulator. Gunakan -UpdateApk untuk memasang build lokal.'
    }
    $install = $Matches[1] -ne (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash
    if (!$install) { Write-Host 'APK emulator sudah sama dengan build lokal.' }
}
if ($install) {
    Write-Host 'Memasang Monitor Listrik...'
    & $adb -s $serial install -r $apk
    if ($LASTEXITCODE -ne 0) { throw 'Instalasi APK gagal. Periksa pesan ADB di atas.' }
}
& $adb -s $serial shell am start -W -n "$package/.MainActivity"
if ($LASTEXITCODE -ne 0) { throw 'Monitor Listrik gagal dibuka.' }
Write-Host 'Untuk server di laptop ini, isi http://10.0.2.2:8080 dan token operator di aplikasi.'
