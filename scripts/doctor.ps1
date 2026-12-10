# Checks that this machine can run the Likho stack: Docker, free ports, tools, memory.
$ErrorActionPreference = 'Continue'
$problems = 0
function Ok($text) { Write-Host "  ok    $text" }
function Bad($text) { Write-Host "  FIX   $text" -ForegroundColor Yellow; $script:problems++ }

Write-Host 'Docker'
docker info --format '{{.ServerVersion}}' *> $null
if ($LASTEXITCODE -eq 0) {
  $mem = [math]::Round([double](docker info --format '{{.MemTotal}}') / 1GB, 1)
  Ok "daemon is running ($mem GB available to containers)"
} else { Bad 'Docker Desktop is not running. Start it and try again.' }

Write-Host 'Ports of the stack (from .env.development, .env.development.local or the defaults)'
# The host ports compose.yaml publishes, with its defaults. The stack reads .env.development and
# then .env.development.local (COMPOSE_ENV_FILES in stack.ps1), so the same files are read here.
$ports = @{
  GATEWAY_PORT = 8080; POSTGRES_PORT = 5433; REDIS_PORT = 6380; MONGO_PORT = 27017; NATS_PORT = 4222
  NATS_MONITOR_PORT = 8222; S3_PORT = 9000; MEILI_PORT = 7700; CLICKHOUSE_PORT = 8123
  CLICKHOUSE_NATIVE_PORT = 9100; GRAFANA_PORT = 3000; OTLP_GRPC = 4317; OTLP_HTTP = 4318
}
foreach ($file in '.env.development', '.env.development.local') {
  $path = Join-Path (Split-Path -Parent $PSScriptRoot) $file
  if (Test-Path $path) {
    Get-Content $path | Where-Object { $_ -match '^\s*([A-Z_]+_PORT)\s*=\s*(\d+)' } | ForEach-Object { $ports[$Matches[1]] = [int]$Matches[2] }
  }
}
foreach ($name in $ports.Keys | Sort-Object) {
  $port = $ports[$name]
  $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $conn) { Ok "$name $port is free"; continue }
  $owner = (Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue).ProcessName
  if ($owner -match 'docker|wslrelay|vpnkit') { Ok "$name $port is held by Docker (the stack is up)" }
  else { Bad "$name $port is used by '$owner'. Set another port in .env.development.local." }
}

Write-Host 'Ports of the services (dev.ps1)'
# dev.ps1 takes a part whose port answers as already running, so a stranger on one of these ports
# keeps that part from starting.
$appPorts = [ordered]@{
  'likho-api' = 4000; 'likho-media' = 4010; 'likho-transcription' = 4020; 'likho-language' = 4030
  'likho-search' = 4040; 'likho-insights' = 4050; 'likho-connector-ameyo' = 4060; 'likho-analytics' = 4070
  'likho-ml' = 4080; 'web-shell' = 5273; 'app-library' = 5274; 'app-transcript' = 5275
  'app-admin' = 5276; 'app-vocabulary' = 5277; 'app-insights' = 5278
}
foreach ($name in $appPorts.Keys) {
  $port = $appPorts[$name]
  $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $conn) { Ok "$name $port is free"; continue }
  $owner = (Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue).ProcessName
  Write-Host "  note  $name $port is in use by '$owner': fine if that is $name already running, otherwise dev.ps1 will not start it"
}

Write-Host 'Tools'
foreach ($tool in 'git', 'node', 'npm', 'uv', 'go') {
  if (Get-Command $tool -ErrorAction SilentlyContinue) { Ok $tool } else { Bad "$tool is not installed" }
}
foreach ($tool in 'gh', 'pnpm') {
  if (Get-Command $tool -ErrorAction SilentlyContinue) { Ok $tool } else { Write-Host "  note  $tool is not installed (needed for GitHub work / the web apps)" }
}

Write-Host 'Memory'
$os = Get-CimInstance Win32_OperatingSystem
$free = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
$total = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
if ($free -ge 3) { Ok "$free GB free of $total GB" } else { Bad "only $free GB free of $total GB; the speech model needs about 2.5 GB" }

if ($problems -eq 0) { Write-Host 'Ready.' } else { Write-Host "$problems thing(s) to fix." -ForegroundColor Yellow; exit 1 }
