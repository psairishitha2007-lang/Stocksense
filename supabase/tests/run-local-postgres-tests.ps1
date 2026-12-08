param(
  [string]$PostgreSqlBin = 'C:\Program Files\PostgreSQL\16\bin'
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$migrationRoot = Join-Path $repoRoot 'supabase\migrations'
$testRoot = Join-Path $repoRoot 'supabase\tests'
$pgCtl = Join-Path $PostgreSqlBin 'pg_ctl.exe'
$initDb = Join-Path $PostgreSqlBin 'initdb.exe'
$psql = Join-Path $PostgreSqlBin 'psql.exe'
$pgBench = Join-Path $PostgreSqlBin 'pgbench.exe'

foreach ($required in @($pgCtl, $initDb, $psql, $pgBench)) {
  if (-not (Test-Path -LiteralPath $required)) {
    throw "Required PostgreSQL tool not found: $required"
  }
}

$clusterRoot = Join-Path $env:TEMP ("stocksense-pg-tests-" + [guid]::NewGuid().ToString('N'))
$dataDirectory = Join-Path $clusterRoot 'data'
$logFile = Join-Path $clusterRoot 'postgres.log'
$passwordFile = Join-Path $clusterRoot 'postgres.pass'
$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
$listener.Start()
$port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
$listener.Stop()
$serverStarted = $false
$previousPgPassword = $env:PGPASSWORD
$passwordBytes = New-Object byte[] 32
$randomNumberGenerator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$randomNumberGenerator.GetBytes($passwordBytes)
$randomNumberGenerator.Dispose()
$testPassword = [Convert]::ToBase64String($passwordBytes)

function Invoke-Checked {
  param(
    [string]$Executable,
    [string[]]$Arguments
  )

  & $Executable @Arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Command failed with exit code $LASTEXITCODE`: $Executable $($Arguments -join ' ')"
  }
}

function Invoke-Psql {
  param(
    [string[]]$Arguments
  )

  Invoke-Checked -Executable $psql -Arguments (@(
    '-X', '-q', '-v', 'ON_ERROR_STOP=1', '-h', '127.0.0.1', '-p', "$port",
    '-U', 'postgres', '-d', 'postgres'
  ) + $Arguments)
}

try {
  New-Item -ItemType Directory -Path $clusterRoot | Out-Null
  Set-Content -LiteralPath $passwordFile -Value $testPassword -Encoding ASCII -NoNewline
  Invoke-Checked -Executable $initDb -Arguments @(
    '-D', $dataDirectory, '-U', 'postgres', '--auth=scram-sha-256',
    "--pwfile=$passwordFile", '--encoding=UTF8', '--no-locale'
  )
  Remove-Item -LiteralPath $passwordFile -Force
  $env:PGPASSWORD = $testPassword
  Invoke-Checked -Executable $pgCtl -Arguments @(
    '-D', $dataDirectory, '-l', $logFile, '-o', "-h 127.0.0.1 -p $port", 'start'
  )
  $serverStarted = $true

  Invoke-Psql -Arguments @('-f', (Join-Path $testRoot 'local_postgres_bootstrap.sql'))

  $migrationNames = @(
    '202610240001_business_workspaces.sql',
    '202612030001_normalized_business_data.sql',
    '202612030002_transactional_sales.sql',
    '202612030003_transactional_purchases.sql',
    '202612030004_transactional_production.sql',
    '202612030005_legacy_workspace_backfill.sql',
    '202612030006_business_scoped_repositories.sql',
    '202612030007_protect_legacy_business_profiles.sql'
  )
  foreach ($migrationName in $migrationNames) {
    $migrationPath = Join-Path $migrationRoot $migrationName
    if (-not (Test-Path -LiteralPath $migrationPath)) {
      throw "Expected migration is missing: $migrationPath"
    }
    Write-Host "Applying $migrationName"
    Invoke-Psql -Arguments @('-f', $migrationPath)
    if ($migrationName -eq '202612030005_legacy_workspace_backfill.sql') {
      Invoke-Psql -Arguments @('-f', (Join-Path $testRoot 'local_pre_business_seed.sql'))
    }
  }

  Write-Host 'Running local PostgreSQL integration scenarios'
  Invoke-Psql -Arguments @('-f', (Join-Path $testRoot 'local_postgres_integration.sql'))

  $businessId = (& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "select id from public.businesses where owner_id = '00000000-0000-0000-0000-000000000001' and name = 'Custom A & B Trading'")
  if ($LASTEXITCODE -ne 0 -or -not $businessId) {
    throw 'Unable to resolve the test business for concurrent stock updates.'
  }
  $beforeQuantity = [decimal](& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "select quantity from public.inventory_items where owner_id = '00000000-0000-0000-0000-000000000001' and business_id = '$businessId' and id = 'flour-1'")
  $beforeMovements = [int](& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "select count(*) from public.inventory_movements where owner_id = '00000000-0000-0000-0000-000000000001' and business_id = '$businessId'")
  if ($LASTEXITCODE -ne 0) {
    throw 'Unable to read the concurrency test baseline.'
  }

  $concurrentScript = Join-Path $clusterRoot 'concurrent-stock-in.sql'
  $concurrentSql = @"
\set request_key random(1000, 999999999)
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
set role authenticated;
select public.record_my_business_stock_in(
  '$businessId'::uuid, 'all-businesses',
  jsonb_build_object('id','flour-1','name','Flour','sku','FL-1','type','Raw Material',
    'category','Ingredients','quantity',1,'unit','kg','costPerUnit',1.75,
    'currencyCode','USD','sellingPrice',null,'sellingPriceCurrencyCode','USD',
    'reorderLevel',2,'location','Warehouse'),
  1, 'Concurrent receipt', current_date,
  'concurrent-' || :client_id || '-' || :request_key,
  'parallel update', 'Warehouse'
);
"@
  Set-Content -LiteralPath $concurrentScript -Value $concurrentSql -Encoding ASCII
  Write-Host 'Running two concurrent transactions against one inventory row'
  Invoke-Checked -Executable $pgBench -Arguments @(
    '-n', '-c', '2', '-j', '2', '-t', '1', '-h', '127.0.0.1', '-p', "$port",
    '-U', 'postgres', '-f', $concurrentScript, 'postgres'
  )

  $quantityCheck = (& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "select (select quantity from public.inventory_items where owner_id = '00000000-0000-0000-0000-000000000001' and business_id = '$businessId' and id = 'flour-1') = $($beforeQuantity + 2)")
  $movementCheck = (& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "select count(*) = $($beforeMovements + 2) from public.inventory_movements where owner_id = '00000000-0000-0000-0000-000000000001' and business_id = '$businessId'")
  if ($LASTEXITCODE -ne 0 -or $quantityCheck.Trim() -ne 't' -or $movementCheck.Trim() -ne 't') {
    throw 'Concurrent inventory updates did not preserve both quantity changes and movements.'
  }

  $persistence = (& $psql -X -qAt -h 127.0.0.1 -p "$port" -U postgres -d postgres -c `
    "set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001'; set role authenticated; select quantity from public.inventory_items where business_id = '$businessId' and id = 'flour-1'")
  if ($LASTEXITCODE -ne 0 -or $persistence.Trim() -ne "$($beforeQuantity + 2)") {
    throw 'Records were not persisted and readable from a fresh authenticated connection.'
  }
  Write-Host 'PASS: fresh connection sees persisted data after concurrent updates'
  Write-Host 'PASS: all eight migrations, transactional scenarios, RLS/FK checks and concurrency test completed'
}
finally {
  if ($null -eq $previousPgPassword) {
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  } else {
    $env:PGPASSWORD = $previousPgPassword
  }
  if ($serverStarted) {
    & $pgCtl -D $dataDirectory -m fast stop | Out-Host
  }
  $resolvedClusterRoot = [System.IO.Path]::GetFullPath($clusterRoot)
  $resolvedTempRoot = [System.IO.Path]::GetFullPath($env:TEMP)
  if ($resolvedClusterRoot.StartsWith($resolvedTempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
      (Test-Path -LiteralPath $resolvedClusterRoot)) {
    Remove-Item -LiteralPath $resolvedClusterRoot -Recurse -Force
  }
}
