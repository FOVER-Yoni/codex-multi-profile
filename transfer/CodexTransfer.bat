@echo off
setlocal
title CodexTransfer
set "SELF=%~f0"
set "PS1=%TEMP%\codex-transfer-%RANDOM%%RANDOM%.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:SELF,[Text.Encoding]::UTF8);$m='#@@PS@@';$i=$t.LastIndexOf($m);if($i -lt 0){exit 1};[IO.File]::WriteAllText($env:PS1,$t.Substring($i+$m.Length),(New-Object Text.UTF8Encoding($true)))"
if errorlevel 1 ( echo Failed to unpack helper script & pause & exit /b 1 )
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -BatDir "%~dp0." -Self "%SELF%"
set "RC=%ERRORLEVEL%"
del "%PS1%" >nul 2>&1
echo.
pause
endlocal
exit /b %RC%
#@@PS@@
# CodexTransfer — переносит Codex Multi-Profile (с патчем «время сброса лимитов» под полосками)
# и все сохранённые аккаунты на другой ноутбук.
#
# Этот же скрипт делает две вещи, смотря что лежит рядом с .bat:
#   * рядом нет папки payload  -> СБОРКА: собирает codex-transfer.zip рядом с .bat
#   * рядом есть папка payload -> УСТАНОВКА: распаковывает туда всё на новом ноутбуке
#
# Параметры нужны только для автотеста; из .bat передаётся лишь -BatDir и -Self.
[CmdletBinding()]
param(
    [string]$BatDir = $PSScriptRoot,
    [string]$Self = '',
    [string]$LocalAppData = $env:LOCALAPPDATA,
    [string]$UserProfile = $env:USERPROFILE,
    [string]$Desktop = [Environment]::GetFolderPath('Desktop'),
    [string]$StartMenu = [Environment]::GetFolderPath('Programs'),
    [switch]$SkipShortcuts,
    [switch]$SkipWatcher,
    [switch]$SkipStoreCheck,
    [switch]$SkipClose,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Say([string]$m) { Write-Host $m }
function Head([string]$m) {
    Write-Host ''
    Write-Host ('=== ' + $m + ' ===') -ForegroundColor Cyan
    Write-Host ''
}
function Fail([string]$m) {
    Write-Host ''
    Write-Host ('ОШИБКА: ' + $m) -ForegroundColor Red
    Write-Host ''
    exit 1
}

function Get-CodexHomePath { return (Join-Path $UserProfile '.codex') }
function Get-InstallRoot { return (Join-Path $LocalAppData 'CodexMultiProfile') }

# ---------------------------------------------------------------- сборка пакета

function Export-Package {
    Head 'РЕЖИМ: СБОРКА ПАКЕТА НА ЭТОМ НОУТБУКЕ'
    $root = Get-InstallRoot
    if (-not (Test-Path -LiteralPath $root)) {
        Fail ("Установка не найдена: " + $root + "`nСначала установите Codex Multi-Profile на этом ноутбуке.")
    }
    $codexHome = Get-CodexHomePath
    $zipPath = Join-Path $BatDir 'codex-transfer.zip'
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('codex-transfer-' + [guid]::NewGuid().ToString('n').Substring(0, 8))
    $payload = Join-Path $stage 'payload'
    $dstRoot = Join-Path $payload 'CodexMultiProfile'
    $dstHome = Join-Path $payload 'codex-home'
    New-Item -ItemType Directory -Force -Path $dstRoot, $dstHome | Out-Null
    try {
        Say ('Собираю установку: ' + $root)
        Copy-Item -Path (Join-Path $root '*') -Destination $dstRoot -Recurse -Force
        # Логи и служебные метки в пакете не нужны.
        Get-ChildItem -LiteralPath $dstRoot -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '*.log' -or $_.Name -eq 'last-reopen.txt' } |
            Remove-Item -Force -ErrorAction SilentlyContinue

        $sw = Join-Path $dstRoot 'switcher-inject.js'
        if (-not (Test-Path -LiteralPath $sw)) { Fail 'В установке нет switcher-inject.js' }
        if (-not (Select-String -LiteralPath $sw -Pattern 'usageResetNow' -SimpleMatch -Quiet)) {
            Say 'ВНИМАНИЕ: в switcher-inject.js нет патча «время сброса лимитов». Пакет будет со старой версией.' -ForegroundColor Yellow
        } else {
            Say 'Патч «время сброса лимитов» на месте (switcher-inject.js).'
        }

        # Вход Codex (активный аккаунт) и основная конфигурация.
        $copiedHome = @()
        foreach ($f in 'auth.json', 'config.toml', 'hooks.json', 'AGENTS.md') {
            $s = Join-Path $codexHome $f
            if (Test-Path -LiteralPath $s) {
                Copy-Item -LiteralPath $s -Destination (Join-Path $dstHome $f) -Force
                $copiedHome += $f
            }
        }
        if ($copiedHome -notcontains 'auth.json') {
            Say 'ВНИМАНИЕ: не найден ~/.codex/auth.json — активный вход в пакет не попадёт (сохранённые аккаунты всё равно перенесутся).' -ForegroundColor Yellow
        } else {
            Say ('Из ~/.codex взято: ' + ($copiedHome -join ', '))
        }

        # Сам .bat кладём в корень архива, чтобы на новом ноутбуке сразу запустить его после распаковки.
        if ($Self -and (Test-Path -LiteralPath $Self)) { Copy-Item -LiteralPath $Self -Destination (Join-Path $stage 'CodexTransfer.bat') -Force }
        Set-Content -LiteralPath (Join-Path $stage 'README-TRANSFER.txt') -Encoding UTF8 -Value @(
            'Перенос Codex Multi-Profile (с патчем "время сброса лимитов" в меню аккаунтов)',
            '',
            'На новом ноутбуке:',
            '  1. Установите Codex из Microsoft Store (OpenAI Codex) и один раз запустите его.',
            '  2. Распакуйте этот архив в любую папку.',
            '  3. Запустите CodexTransfer.bat — он сам поставит программу, аккаунты и ярлык "Codex".',
            '  4. Закройте Codex, если он был открыт, и откройте его ярлыком "Codex" на рабочем столе.',
            '',
            'ВАЖНО: в архиве лежат токены ваших аккаунтов ChatGPT. Никому его не отправляйте;',
            'после переноса архив лучше удалить.'
        )

        # Список аккаунтов для отчёта (только маскированные адреса).
        $names = @(Get-ChildItem -LiteralPath (Join-Path $dstRoot 'accounts') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        # Собираем архив вручную: Compress-Archive и ZipFile::CreateFromDirectory на .NET Framework
        # пишут в именах файлов обратные слэши, и такой архив ломается не-Windows-распаковщиками.
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object {
                $rel = $_.FullName.Substring($stage.Length).TrimStart('\', '/') -replace '\\', '/'
                [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal)
            }
        }
        finally { $zip.Dispose() }
        $size = [Math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB, 0)
        Say ''
        Say ('Готово: ' + $zipPath + ' (' + $size + ' КБ)')
        Say ('Аккаунты в пакете (' + $names.Count + '): ' + ($names -join ', '))
        Say 'Скопируйте этот архив на новый ноутбук, распакуйте и запустите CodexTransfer.bat из архива.'
        Say 'ВНИМАНИЕ: внутри токены аккаунтов — не публикуйте архив и удалите его после переноса.' -ForegroundColor Yellow
    }
    finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------- установка на новом ноутбуке

function New-CodexShortcut([string]$Path, [string]$Root, [string]$Icon) {
    $launch = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $Root 'Start-CodexAccounts.ps1') + '"'
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath = Join-Path $env:WINDIR 'System32\conhost.exe'
    $lnk.Arguments = $launch
    $lnk.WindowStyle = 7
    $lnk.WorkingDirectory = $Root
    $lnk.Description = 'Codex with the account list in the avatar menu'
    if ($Icon -and (Test-Path -LiteralPath $Icon)) { $lnk.IconLocation = $Icon }
    $lnk.Save()
}

function Test-OwnShortcut([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $args = (New-Object -ComObject WScript.Shell).CreateShortcut($Path).Arguments
        return ([string]$args -like '*Start-CodexAccounts.ps1*')
    } catch { return $false }
}

function Import-Package {
    Head 'РЕЖИМ: УСТАНОВКА НА НОВОМ НОУТБУКЕ'
    $payload = Join-Path $BatDir 'payload'
    $srcRoot = Join-Path $payload 'CodexMultiProfile'
    $srcHome = Join-Path $payload 'codex-home'
    if (-not (Test-Path -LiteralPath $srcRoot)) { Fail ('В архиве нет папки payload\CodexMultiProfile: ' + $srcRoot) }

    if (-not $SkipStoreCheck) {
        $pkg = @(Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue)
        if (-not $pkg.Count) {
            Fail ("Не установлен Codex из Microsoft Store (пакет OpenAI.Codex).`nУстановите его из Microsoft Store, один раз запустите, закройте и запустите CodexTransfer.bat снова.")
        }
        Say 'Codex из Microsoft Store найден.'
    }

    if (-not $SkipClose) {
        $running = @(Get-Process -Name 'ChatGPT' -ErrorAction SilentlyContinue)
        if ($running.Count -and -not $NonInteractive) {
            Say ''
            Say 'Codex сейчас открыт — его нужно закрыть, чтобы заменить файлы.'
            [void](Read-Host 'Enter — продолжить, Ctrl+C — отмена')
        }
        Say 'Закрываю Codex и фоновые помощники, если они запущены...'
        foreach ($n in @('CodexAccountsWatcher', 'ChatGPT')) {
            Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object { try { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } catch { } }
        }
        try {
            Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -match 'Start-CodexAccounts\.ps1' } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        } catch { }
        Start-Sleep -Milliseconds 900
    }

    $root = Get-InstallRoot
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    if (Test-Path -LiteralPath $root) {
        $bak = $root + '.old-' + $stamp
        try {
            Move-Item -LiteralPath $root -Destination $bak -Force
            Say ('Прежняя установка сохранена как ' + $bak)
        } catch {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Copy-Item -LiteralPath $srcRoot -Destination $root -Recurse -Force
    Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
        ForEach-Object { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue }
    Say ('Установка скопирована: ' + $root)

    # Вход Codex и конфигурация: auth.json — активный вход, кладём на место (старый сохраняем);
    # config.toml / hooks.json / AGENTS.md — только если на новом ноутбуке их ещё нет.
    $codexHome = Get-CodexHomePath
    New-Item -ItemType Directory -Force -Path $codexHome | Out-Null
    $srcAuth = Join-Path $srcHome 'auth.json'
    if (Test-Path -LiteralPath $srcAuth) {
        $dstAuth = Join-Path $codexHome 'auth.json'
        if (Test-Path -LiteralPath $dstAuth) { Copy-Item -LiteralPath $dstAuth -Destination (Join-Path $codexHome ('auth.json.bak-' + $stamp)) -Force }
        Copy-Item -LiteralPath $srcAuth -Destination $dstAuth -Force
        Say 'Активный вход Codex скопирован (~/.codex/auth.json).'
    }
    foreach ($f in @('config.toml', 'hooks.json', 'AGENTS.md')) {
        $s = Join-Path $srcHome $f
        $d = Join-Path $codexHome $f
        if ((Test-Path -LiteralPath $s) -and -not (Test-Path -LiteralPath $d)) {
            Copy-Item -LiteralPath $s -Destination $d -Force
            Say ('Скопирован ' + $f)
        }
    }

    # Иконка: если в пакете нет — достаём из Codex.
    $icon = Join-Path $root 'codex.ico'
    if (-not (Test-Path -LiteralPath $icon)) {
        try {
            $p = @(Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue)[0]
            if ($p) {
                Add-Type -AssemblyName System.Drawing
                $ico = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $p.InstallLocation 'app\ChatGPT.exe'))
                $fs = [IO.File]::Create($icon)
                try { $ico.Save($fs) } finally { $fs.Dispose() }
            }
        } catch { }
    }

    if (-not $SkipShortcuts) {
        $deskLnk = Join-Path $Desktop 'Codex.lnk'
        if ((Test-Path -LiteralPath $deskLnk) -and -not (Test-OwnShortcut $deskLnk)) {
            $bakLnk = Join-Path $Desktop ('Codex.lnk.bak-' + $stamp)
            Move-Item -LiteralPath $deskLnk -Destination $bakLnk -Force
            Say ('Старый ярлык Codex сохранён как ' + $bakLnk)
        }
        New-CodexShortcut -Path $deskLnk -Root $root -Icon $icon
        $startLnk = Join-Path $StartMenu 'Codex (accounts).lnk'
        New-CodexShortcut -Path $startLnk -Root $root -Icon $icon
        Say 'Ярлыки созданы: «Codex» на рабочем столе и «Codex (accounts)» в меню Пуск.'
    }

    if (-not $SkipWatcher) {
        $exe = Join-Path $root 'CodexAccountsWatcher.exe'
        if (Test-Path -LiteralPath $exe) {
            $runKey = 'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run'
            New-Item -Path $runKey -Force | Out-Null
            Set-ItemProperty -Path $runKey -Name 'CodexMultiProfile' -Value ('"' + $exe + '"')
            Start-Process -FilePath $exe
            Say 'Автозапуск фонового помощника (watcher) включён.'
        } else {
            Say 'ВНИМАНИЕ: в пакете нет CodexAccountsWatcher.exe — меню появится только при запуске Codex ярлыком «Codex».' -ForegroundColor Yellow
        }
    }

    # Проверка: аккаунты читаются, патч на месте.
    Say ''
    try {
        Import-Module (Join-Path $root 'CodexAccounts.psm1') -Force
        $accs = @(Get-CodexAccounts -Root $root)
        Say ('Сохранённые аккаунты (' + $accs.Count + '):')
        foreach ($a in $accs) {
            $em = Hide-AuthEmail -Email ([string]$a.Email)
            Say ('  - ' + $a.Name + '  ' + $em)
        }
    } catch {
        Say ('ВНИМАНИЕ: не удалось прочитать список аккаунтов: ' + $_.Exception.Message) -ForegroundColor Yellow
    }
    $sw = Join-Path $root 'switcher-inject.js'
    if (Test-Path -LiteralPath $sw) {
        if (Select-String -LiteralPath $sw -Pattern 'usageResetNow' -SimpleMatch -Quiet) { Say 'Патч «время сброса лимитов» на месте.' }
        else { Say 'ВНИМАНИЕ: патч «время сброса лимитов» в switcher-inject.js не найден.' -ForegroundColor Yellow }
    }

    Say ''
    Say 'Готово. Откройте Codex ярлыком «Codex» на рабочем столе, затем кликните аватар внизу слева —'
    Say 'под вашим именем будут аккаунты с полосками 5h/week и временем сброса под ними.'
    if (-not $NonInteractive) {
        $ans = Read-Host 'Запустить Codex сейчас? (д/н)'
        if ($ans -match '^(д|да|y|yes)$') {
            $lnk = Join-Path $Desktop 'Codex.lnk'
            if (Test-Path -LiteralPath $lnk) { Start-Process -FilePath $lnk }
            else {
                Start-Process -FilePath (Join-Path $env:WINDIR 'System32\conhost.exe') -ArgumentList ('--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $root 'Start-CodexAccounts.ps1') + '"')
            }
        }
    }
}

# ---------------------------------------------------------------- main

if (Test-Path -LiteralPath (Join-Path $BatDir 'payload')) { Import-Package }
else { Export-Package }
