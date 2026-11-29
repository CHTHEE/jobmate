[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $ProjectDirectory,

    [Parameter(Mandatory = $true)]
    [ValidateSet('I CONFIRM THIS DISPOSABLE LOCAL DATABASE WILL BE DESTROYED')]
    [string] $ConfirmTarget
)

$ErrorActionPreference = 'Stop'
$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:ProjectPath = (Resolve-Path -LiteralPath $ProjectDirectory -ErrorAction Stop).Path
$script:WriteStarted = $false
$script:TargetVerified = $false
$script:ExitCode = 1
$script:ContainerName = $null
$script:ApiUrl = $null
$script:AnonKey = $null
$script:ServiceRoleKey = $null
$script:EnvironmentNames = @(
    'JOBMATE_RUN_PHASE_ABC_LOCAL_E2E',
    'JOBMATE_TEST_SUPABASE_URL',
    'JOBMATE_TEST_SUPABASE_ANON_KEY',
    'JOBMATE_TEST_LOCAL_PROJECT_SLUG',
    'JOBMATE_TEST_EMPLOYER_EMAIL',
    'JOBMATE_TEST_EMPLOYER_PASSWORD',
    'JOBMATE_TEST_WORKER_EMAIL',
    'JOBMATE_TEST_WORKER_PASSWORD',
    'JOBMATE_TEST_OUTSIDER_EMAIL',
    'JOBMATE_TEST_OUTSIDER_PASSWORD',
    'JOBMATE_TEST_COMPANY_ID',
    'JOBMATE_TEST_ELIGIBLE_APPLICATION_ID',
    'JOBMATE_TEST_INCOMPLETE_APPLICATION_ID',
    'JOBMATE_TEST_ELIGIBLE_ASSIGNMENT_ID',
    'JOBMATE_TEST_INCOMPLETE_ASSIGNMENT_ID'
)
$script:OldEnvironment = @{}
foreach ($name in $script:EnvironmentNames) {
    $script:OldEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

function Invoke-NativeChecked([string] $Executable, [string[]] $Arguments, [string] $Label) {
    $nativePreference = $null
    $hasNativePreference = Test-Path variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativePreference) {
        $nativePreference = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    try {
        $output = @(& $Executable @Arguments 2>&1)
        $exit = $LASTEXITCODE
    }
    finally {
        if ($hasNativePreference) { $PSNativeCommandUseErrorActionPreference = $nativePreference }
    }
    if ($exit -ne 0) {
        throw "$Label failed (exit $exit): $($output -join [Environment]::NewLine)"
    }
    return ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
}

function Invoke-LocalPsql([string] $Sql, [string[]] $Variables = @(), [switch] $TuplesOnly) {
    $psqlArgs = @('-X','-v','ON_ERROR_STOP=1','-U','postgres','-d','postgres')
    if ($TuplesOnly) { $psqlArgs += @('-A','-t','-F','|') }
    foreach ($variable in $Variables) { $psqlArgs += @('-v',$variable) }

    $nativePreference = $null
    $hasNativePreference = Test-Path variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativePreference) {
        $nativePreference = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    try {
        $output = @($Sql | & docker exec -i $script:ContainerName psql @psqlArgs 2>&1)
        $exit = $LASTEXITCODE
    }
    finally {
        if ($hasNativePreference) { $PSNativeCommandUseErrorActionPreference = $nativePreference }
    }
    if ($exit -ne 0) {
        throw "Local PostgreSQL command failed (exit $exit): $($output -join [Environment]::NewLine)"
    }
    return ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
}

function Invoke-LocalSqlFile([string] $Path, [string[]] $Variables = @(), [switch] $TuplesOnly) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "SQL file is missing: $Path" }
    $sql = Get-Content -LiteralPath $Path -Raw
    Invoke-LocalPsql -Sql $sql -Variables $Variables -TuplesOnly:$TuplesOnly
}

function Invoke-Supabase([string[]] $Arguments, [string] $Label) {
    Push-Location $script:ProjectPath
    try { Invoke-NativeChecked 'supabase' $Arguments $Label }
    finally { Pop-Location }
}

function Get-EnvOutputValue([string] $Output, [string] $Name) {
    foreach ($line in ($Output -split "`r?`n")) {
        if ($line -match ('^(?:export\s+)?' + [regex]::Escape($Name) + '=(.*)$')) {
            return $Matches[1].Trim().Trim('"').Trim("'")
        }
    }
    return $null
}

function New-RandomPassword {
    $bytes = New-Object byte[] 36
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','Q').Replace('/','R') + 'Aa9!')
}

function New-LocalSyntheticAuthUser([string] $Email, [string] $Name, [string] $Role) {
    $password = New-RandomPassword
    $body = @{
        email = $Email
        password = $password
        email_confirm = $true
        user_metadata = @{ name = $Name; requested_role = $Role }
    } | ConvertTo-Json -Depth 5 -Compress
    $headers = @{
        apikey = $script:ServiceRoleKey
        Authorization = "Bearer $($script:ServiceRoleKey)"
    }
    try {
        $user = Invoke-RestMethod -Method Post `
            -Uri "$($script:ApiUrl.TrimEnd('/'))/auth/v1/admin/users" `
            -Headers $headers -ContentType 'application/json' -Body $body
    }
    catch {
        throw "Local Auth could not create the synthetic $Role account. No credential was written to source. $($_.Exception.Message)"
    }
    if ([string]::IsNullOrWhiteSpace([string]$user.id) -or
        ([string]$user.email).ToLowerInvariant() -cne $Email.ToLowerInvariant()) {
        throw "Local Auth returned an invalid synthetic $Role account response."
    }
    return [pscustomobject]@{ id = [string]$user.id; email = $Email; password = $password }
}

function Restore-ProcessEnvironment {
    foreach ($name in $script:EnvironmentNames) {
        [Environment]::SetEnvironmentVariable($name, $script:OldEnvironment[$name], 'Process')
    }
}

try {
    if ($ConfirmTarget -cne 'I CONFIRM THIS DISPOSABLE LOCAL DATABASE WILL BE DESTROYED') {
        throw 'Explicit disposable-target confirmation did not match.'
    }
    $repoPrefix = $script:RepoRoot.TrimEnd('\') + '\'
    if ($script:ProjectPath.Equals($script:RepoRoot,[StringComparison]::OrdinalIgnoreCase) -or
        $script:ProjectPath.StartsWith($repoPrefix,[StringComparison]::OrdinalIgnoreCase)) {
        throw 'The Local Supabase project must be in a separate directory outside this repository.'
    }

    $configPath = Join-Path $script:ProjectPath 'supabase\config.toml'
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw 'The separate Supabase project has no supabase/config.toml.'
    }
    $config = Get-Content -LiteralPath $configPath -Raw
    if ($config -notmatch '(?m)^\s*project_id\s*=\s*"(?<slug>[a-z0-9-]+)"\s*$') {
        throw 'Could not identify project_id in the separate Supabase config.'
    }
    $slug = $Matches.slug
    if ($slug -notmatch '^jobmate-phaseabc-[a-z0-9]{8}-isolated$' -or
        $slug -ceq 'jobmate-phase3d-local') {
        throw 'Project ID must be a fresh jobmate-phaseabc-XXXXXXXX-isolated identity.'
    }
    $script:ContainerName = "supabase_db_$slug"

    foreach ($tool in @('docker','supabase','flutter')) {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "$tool CLI is unavailable." }
    }

    $dockerContext = (Invoke-NativeChecked 'docker' @('context','show') 'Docker context lookup').Trim()
    $dockerEndpoint = (Invoke-NativeChecked 'docker' @('context','inspect',$dockerContext,'--format','{{(index .Endpoints "docker").Host}}') 'Docker endpoint lookup').Trim()
    if ($dockerEndpoint -notmatch '^npipe://') {
        throw 'Docker must use the local Windows named-pipe context; remote Docker contexts are refused.'
    }
    $container = (Invoke-NativeChecked 'docker' @('inspect','--format','{{.Name}}|{{.Config.Image}}|{{.State.Status}}',$script:ContainerName) 'Local database container inspection').Trim()
    $parts = $container.TrimStart('/') -split '\|',3
    if ($parts.Count -ne 3 -or $parts[0] -cne $script:ContainerName -or
        $parts[1] -notmatch 'supabase/postgres' -or $parts[2] -cne 'running') {
        throw 'The exact named Supabase PostgreSQL container is not running locally.'
    }

    $status = Invoke-Supabase @('status','--output','env') 'Supabase Local status'
    $script:ApiUrl = Get-EnvOutputValue $status 'API_URL'
    $script:AnonKey = Get-EnvOutputValue $status 'ANON_KEY'
    $script:ServiceRoleKey = Get-EnvOutputValue $status 'SERVICE_ROLE_KEY'
    if ([string]::IsNullOrWhiteSpace($script:ApiUrl) -or
        [string]::IsNullOrWhiteSpace($script:AnonKey) -or
        [string]::IsNullOrWhiteSpace($script:ServiceRoleKey)) {
        throw 'Supabase status did not provide local API_URL, ANON_KEY and SERVICE_ROLE_KEY.'
    }
    $api = [Uri]$script:ApiUrl
    if ($api.Scheme -cne 'http' -or
        $api.Host -notin @('localhost','127.0.0.1') -or $api.Port -eq 0) {
        throw 'Supabase API URL must use an HTTP loopback address.'
    }
    $script:TargetVerified = $true
    Write-Host "Local target verified: Docker named pipe; project '$slug'; container '$($script:ContainerName)'; loopback API port $($api.Port)."
    Write-Host 'Checking installed Phase A/B/C contracts read-only; no patch is installed by this runner.'

    $readinessPath = Join-Path $script:RepoRoot 'supabase\diagnostics\reputation_phase_abc_local_readiness.sql'
    $readiness = Invoke-LocalSqlFile $readinessPath
    Write-Host '[PASS] Read-only Local readiness gate and pinned Phase A/B/C function bodies.'
    if (-not [string]::IsNullOrWhiteSpace($readiness)) { Write-Host $readiness }

    # All following operations persist Auth/profile/business records. From this
    # point the separately named project is stopped with --no-backup in finally.
    $script:WriteStarted = $true
    $tag = [Guid]::NewGuid().ToString('N').Substring(0,8)
    $employerEmail = "jobmate-phaseabc-$tag-employer@example.invalid"
    $workerEmail = "jobmate-phaseabc-$tag-worker@example.invalid"
    $outsiderEmail = "jobmate-phaseabc-$tag-outsider@example.invalid"
    Write-Host 'Provisioning three synthetic Auth users through the Local Auth Admin endpoint.'
    $employer = New-LocalSyntheticAuthUser $employerEmail 'Synthetic Phase ABC Employer' 'employer'
    $worker = New-LocalSyntheticAuthUser $workerEmail 'Synthetic Phase ABC Job Seeker' 'job_seeker'
    $outsider = New-LocalSyntheticAuthUser $outsiderEmail 'Synthetic Phase ABC Unrelated Employer' 'employer'

    $fixtureSqlPath = Join-Path $script:RepoRoot 'supabase\diagnostics\reputation_phase_abc_local_fixture_setup.sql'
    $fixtureArgs = @(
        "fixture_tag=$tag",
        "employer_id=$($employer.id)",
        "worker_id=$($worker.id)",
        "outsider_id=$($outsider.id)",
        "employer_email=$employerEmail",
        "worker_email=$workerEmail",
        "outsider_email=$outsiderEmail"
    )
    $fixtureOutput = Invoke-LocalSqlFile $fixtureSqlPath -Variables $fixtureArgs -TuplesOnly
    $fixtureLine = ($fixtureOutput -split "`r?`n" | Where-Object { $_ -match '^JOBMATE_PHASEABC_FIXTURE\|' } | Select-Object -Last 1)
    if ([string]::IsNullOrWhiteSpace($fixtureLine)) { throw 'Fixture setup did not return its IDs marker.' }
    $fields = $fixtureLine.Trim() -split '\|'
    if ($fields.Count -ne 6) { throw 'Fixture setup returned an invalid ID marker.' }
    $uuidPattern = '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    for ($i=1; $i -lt $fields.Count; $i++) {
        if ($fields[$i] -notmatch $uuidPattern) { throw 'Fixture setup returned a malformed UUID.' }
    }

    $testValues = @{
        JOBMATE_RUN_PHASE_ABC_LOCAL_E2E = 'YES_DISPOSABLE_LOCAL_ONLY'
        JOBMATE_TEST_SUPABASE_URL = $script:ApiUrl
        JOBMATE_TEST_SUPABASE_ANON_KEY = $script:AnonKey
        JOBMATE_TEST_LOCAL_PROJECT_SLUG = $slug
        JOBMATE_TEST_EMPLOYER_EMAIL = $employer.email
        JOBMATE_TEST_EMPLOYER_PASSWORD = $employer.password
        JOBMATE_TEST_WORKER_EMAIL = $worker.email
        JOBMATE_TEST_WORKER_PASSWORD = $worker.password
        JOBMATE_TEST_OUTSIDER_EMAIL = $outsider.email
        JOBMATE_TEST_OUTSIDER_PASSWORD = $outsider.password
        JOBMATE_TEST_COMPANY_ID = $fields[1]
        JOBMATE_TEST_ELIGIBLE_APPLICATION_ID = $fields[2]
        JOBMATE_TEST_INCOMPLETE_APPLICATION_ID = $fields[3]
        JOBMATE_TEST_ELIGIBLE_ASSIGNMENT_ID = $fields[4]
        JOBMATE_TEST_INCOMPLETE_ASSIGNMENT_ID = $fields[5]
    }
    foreach ($entry in $testValues.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($entry.Key,[string]$entry.Value,'Process')
    }

    Write-Host '[RUN] One authenticated Local integration test; test failures are not retried.'
    Push-Location $script:RepoRoot
    try {
        $testOutput = Invoke-NativeChecked 'flutter' @('test','test/reputation_phase_abc_local_integration_test.dart') 'Flutter authenticated Phase A/B/C integration test'
    }
    finally { Pop-Location }
    if (-not [string]::IsNullOrWhiteSpace($testOutput)) { Write-Host $testOutput }
    $script:ExitCode = 0
}
catch {
    Write-Host "[FAIL] Local Phase A/B/C integration stopped: $($_.Exception.Message)"
    Write-Host 'No patch is automatically applied or retried. If fixture setup or the test began, the finally block attempts to destroy only the confirmed disposable project.'
    $script:ExitCode = 1
}
finally {
    Restore-ProcessEnvironment
    if ($script:WriteStarted -and $script:TargetVerified) {
        try {
            Write-Host "[CLEANUP] Stopping and deleting local data volumes for '$($script:ContainerName)'."
            $cleanup = Invoke-Supabase @('stop','--no-backup') 'Disposable Local project cleanup'
            if (-not [string]::IsNullOrWhiteSpace($cleanup)) { Write-Host $cleanup }
            Write-Host '[PASS] Disposable Local project volumes removed; integration records cannot persist.'
        }
        catch {
            Write-Host "[CLEANUP FAIL] Local project cleanup did not complete: $($_.Exception.Message)"
            Write-Host 'Do not reuse this project. Inspect its exact slug and run supabase stop --no-backup from its project directory before proceeding.'
            $script:ExitCode = 2
        }
    }
    elseif ($script:TargetVerified) {
        Write-Host '[INFO] No persistent test writes started; Local project left running and unchanged.'
    }
}
exit $script:ExitCode
