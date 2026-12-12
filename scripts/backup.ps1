<#
  Backs up what people made and cannot be rebuilt: every PostgreSQL database with the logins
  (accounts, vocabulary, corrections, the model registry, ...) and MongoDB (the transcripts).

    .\stack.ps1 backup                          into $env:LIKHO_BACKUP_DIR, else ..\..\likho-data\backups
    .\scripts\backup.ps1 -Destination E:\likho  somewhere else: best another disk, or a synced folder
    .\scripts\backup.ps1 -KeepDays 30

  Not backed up: the audio in the object store (too big: keep the originals where they came from),
  Meilisearch (likho-search rebuilds it from the transcripts) and ClickHouse (analytics).

  Restore, with the stack up and the services stopped:
    docker compose cp <folder>\postgres.sql.gz postgres:/tmp/ ; docker compose exec postgres sh -c "gunzip -c /tmp/postgres.sql.gz | psql -U postgres"
    docker compose cp <folder>\mongo.archive.gz mongo:/tmp/   ; docker compose exec mongo mongorestore --drop --gzip --archive=/tmp/mongo.archive.gz
#>
param(
  [string]$Destination = $env:LIKHO_BACKUP_DIR,
  [int]$KeepDays = 14
)
$ErrorActionPreference = 'Continue'
$infra = Split-Path -Parent $PSScriptRoot
Set-Location $infra
$env:COMPOSE_ENV_FILES = if (Test-Path '.env.development.local') { '.env.development,.env.development.local' } else { '.env.development' }
if (-not $Destination) { $Destination = Join-Path (Split-Path -Parent (Split-Path -Parent $infra)) 'likho-data\backups' }

$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$folder = Join-Path $Destination $stamp
New-Item -ItemType Directory -Force $folder | Out-Null

# Dumped inside each container and copied out: Windows PowerShell would mangle a binary stream on a pipe.
$steps = @(
  @{ Name = 'PostgreSQL'; Service = 'postgres'; File = 'postgres.sql.gz'; Dump = 'pg_dumpall -U postgres --clean --if-exists > /tmp/postgres.sql && gzip -f /tmp/postgres.sql' },
  @{ Name = 'MongoDB'; Service = 'mongo'; File = 'mongo.archive.gz'; Dump = 'mongodump --quiet --gzip --archive=/tmp/mongo.archive.gz' }
)
$failed = 0
foreach ($step in $steps) {
  docker compose exec -T $step.Service sh -c $step.Dump
  if ($LASTEXITCODE -eq 0) { docker compose cp "$($step.Service):/tmp/$($step.File)" (Join-Path $folder $step.File) *> $null }
  $target = Join-Path $folder $step.File
  if ($LASTEXITCODE -eq 0 -and (Test-Path $target) -and (Get-Item $target).Length -gt 0) {
    '{0,-11} {1,8:N1} MB' -f $step.Name, ((Get-Item $target).Length / 1MB)
  } else {
    Write-Warning "$($step.Name) was not backed up. Is the stack up? (.\stack.ps1 ps)"
    $failed++
  }
  docker compose exec -T $step.Service rm -f "/tmp/$($step.File)" *> $null
}

if ($failed -gt 0) { Write-Warning "Backup $folder is incomplete."; exit 1 }
"Backup written to $folder"

# Old backups go only after a good one exists.
Get-ChildItem $Destination -Directory |
  Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}_\d{4}$' -and $_.CreationTime -lt (Get-Date).AddDays(-$KeepDays) } |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force; "Removed $($_.Name) (older than $KeepDays days)" }
