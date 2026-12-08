# GYM TRACKER V1 - compilação web reproduzível.
# Uso: powershell -ExecutionPolicy Bypass -File scripts\build_web.ps1 -Revisao R001 [-Base /gym-tracker/] [-Destino entregas\R001\web]
param(
  [Parameter(Mandatory = $true)][string]$Revisao,
  [string]$Base = '/gym-tracker/',
  [string]$Destino = '',
  [string]$BuildId = '',
  [switch]$Publica
)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent $PSScriptRoot
$flutter = Join-Path $raiz 'ferramentas\flutter\bin\flutter.bat'
if (-not (Test-Path $flutter)) { $flutter = 'flutter' }
$agora = Get-Date
$builtAt = $agora.ToString('dd/MM/yyyy HH:mm')
if (-not $BuildId) { $BuildId = "$Revisao-" + $agora.ToString('yyyyMMddHHmmss') }
if (-not $Destino) { $Destino = Join-Path $raiz "entregas\$Revisao\web" }

Write-Host "GYM TRACKER V1 - build $Revisao ($BuildId) base=$Base"
Push-Location (Join-Path $raiz 'app')
try {
  & $flutter build web --release --wasm --no-web-resources-cdn --pwa-strategy=none `
    --base-href $Base `
    "--dart-define=GT_REVISION=$Revisao" "--dart-define=GT_BUILT_AT=$builtAt" "--dart-define=GT_BUILD_ID=$BuildId" $(if ($Publica) { '--dart-define=GT_PUBLIC=true' } else { '--dart-define=GT_PUBLIC=false' })
  if ($LASTEXITCODE -ne 0) { throw "flutter build falhou ($LASTEXITCODE)" }
} finally { Pop-Location }

$build = Join-Path $raiz 'app\build\web'
$extra = @(); if ($Publica) { $extra += '--publica' }
python -I (Join-Path $PSScriptRoot 'gt_postbuild.py') $build $Revisao $BuildId $builtAt @extra
if ($LASTEXITCODE -ne 0) { throw "pós-processamento falhou ($LASTEXITCODE)" }

if (Test-Path $Destino) { throw "Destino já existe (não sobrescrevo entregas): $Destino" }
New-Item -ItemType Directory -Force (Split-Path -Parent $Destino) | Out-Null
Copy-Item -Recurse $build $Destino
Write-Host "Entrega: $Destino"
