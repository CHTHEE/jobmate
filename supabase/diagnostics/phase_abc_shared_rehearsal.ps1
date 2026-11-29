[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[a-z0-9][a-z0-9-]{1,48}-(rehearsal|isolated)$')]
    [string] $ProjectSlug,

    [Parameter(Mandatory = $true)]
    [string] $AttestationPath,

    [Parameter(Mandatory = $true)]
    [ValidateSet('I CONFIRM ISOLATED REHEARSAL ONLY')]
    [string] $ConfirmTarget
)

$ErrorActionPreference = 'Stop'
$script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:ContainerName = "supabase_db_$ProjectSlug"
$script:ManifestPath = Join-Path $PSScriptRoot 'phase_abc_shared_rehearsal_manifest.json'
$script:Stages = @()

function Assert-RequiredText([object] $Value, [string] $Field) {
    if ([string]::IsNullOrWhiteSpace([string]$Value) -or ([string]$Value).StartsWith('REPLACE_WITH')) {
        throw "Attestation field '$Field' must be completed with reviewed evidence."
    }
}

function Invoke-DockerText([string[]] $Arguments) {
    $nativePreference = $null
    $hasNativePreference = Test-Path variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativePreference) {
        $nativePreference = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    try {
        $output = @(& docker @Arguments 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        if ($hasNativePreference) { $PSNativeCommandUseErrorActionPreference = $nativePreference }
    }
    if ($exitCode -ne 0) {
        throw "Docker command failed (exit $exitCode): $($output -join [Environment]::NewLine)"
    }
    return ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
}

function Invoke-LocalPsql([string] $Sql, [switch] $TuplesOnly) {
    $psqlArgs = @('-X','-v','ON_ERROR_STOP=1','-U','postgres','-d','postgres')
    if ($TuplesOnly) { $psqlArgs += @('-A','-t') }
    $nativePreference = $null
    $hasNativePreference = Test-Path variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativePreference) {
        $nativePreference = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }
    try {
        $output = @($Sql | & docker exec -i $script:ContainerName psql @psqlArgs 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        if ($hasNativePreference) { $PSNativeCommandUseErrorActionPreference = $nativePreference }
    }
    if ($exitCode -ne 0) {
        throw "psql failed (exit $exitCode): $($output -join [Environment]::NewLine)"
    }
    return ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
}

function Invoke-SqlFile([string] $RelativePath, [string] $StageName) {
    $path = Join-Path $script:Root $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing SQL file: $RelativePath" }
    $content = Get-Content -LiteralPath $path -Raw
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Host "[$StageName] Running $RelativePath (SHA-256 $hash)"
    $result = Invoke-LocalPsql -Sql $content
    $script:Stages += [pscustomobject]@{ stage = $StageName; file = $RelativePath; sha256 = $hash; result = 'PASS' }
    if (-not [string]::IsNullOrWhiteSpace($result)) { Write-Host $result }
}

try {
    if ($ConfirmTarget -cne 'I CONFIRM ISOLATED REHEARSAL ONLY') { throw 'Isolation confirmation did not match.' }
    $attestationFullPath = (Resolve-Path -LiteralPath $AttestationPath -ErrorAction Stop).Path
    $attestation = Get-Content -LiteralPath $attestationFullPath -Raw | ConvertFrom-Json
    foreach ($field in @('shared_preflight_results_reference','shared_preflight_reviewed_by',
            'shared_preflight_reviewed_utc','isolated_baseline_source_reference')) {
        Assert-RequiredText $attestation.$field $field
    }
    if (($attestation.review_status -cne 'confirmed') -or
        ($attestation.isolated_baseline_matches_shared_review -ne $true) -or
        ($attestation.target_project_slug -cne $ProjectSlug) -or
        ($attestation.target_container -cne $script:ContainerName)) {
        throw 'Attestation does not confirm the requested isolated clone and reviewed Shared baseline.'
    }
    try { [void][DateTimeOffset]::Parse([string]$attestation.shared_preflight_reviewed_utc) }
    catch { throw 'Attestation shared_preflight_reviewed_utc must be a valid ISO timestamp.' }

    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker CLI is unavailable.' }
    $dockerContext = (Invoke-DockerText @('context','show')).Trim()
    $dockerEndpoint = (Invoke-DockerText @('context','inspect',$dockerContext,'--format','{{(index .Endpoints "docker").Host}}')).Trim()
    if ($dockerEndpoint -notmatch '^npipe://') {
        throw "Docker context '$dockerContext' is not using a local Windows named-pipe endpoint; refusing target."
    }
    $containerInfo = (Invoke-DockerText @('inspect','--format','{{.Name}}|{{.Config.Image}}|{{.State.Status}}',$script:ContainerName)).Trim()
    $parts = $containerInfo.TrimStart('/') -split '\|',3
    if (($parts.Count -ne 3) -or ($parts[0] -cne $script:ContainerName) -or
        ($parts[1] -notmatch 'supabase/postgres') -or ($parts[2] -cne 'running')) {
        throw 'Target must be the explicitly named running local Supabase PostgreSQL container.'
    }
    $dbIdentity = Invoke-LocalPsql -Sql "select current_database() || '|' || current_user;" -TuplesOnly
    if ($dbIdentity.Trim() -cne 'postgres|postgres') { throw "Unexpected target database identity: $dbIdentity" }
    Write-Host "Isolated target verified: local Docker context '$dockerContext', container '$script:ContainerName', database postgres, role postgres."

    $manifest = Get-Content -LiteralPath $script:ManifestPath -Raw | ConvertFrom-Json
    if ($manifest.version -ne 1 -or $manifest.scope -cne 'isolated rehearsal only') { throw 'Manifest scope/version is invalid.' }
    foreach ($entry in $manifest.patches) {
        $full = Join-Path $script:Root $entry.path
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Manifest file missing: $($entry.path)" }
        $actual = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -cne $entry.sha256) { throw "Manifest hash mismatch for $($entry.path); review the SQL before rehearsal." }
    }

    $baselinePreflight = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'phase_abc_shared_rehearsal_preflight.sql') -Raw
    $baselineOutput = Invoke-LocalPsql -Sql $baselinePreflight
    Write-Host '[PASS] Strict read-only Shared-baseline compatibility preflight.'
    if (-not [string]::IsNullOrWhiteSpace($baselineOutput)) { Write-Host $baselineOutput }

    $legacyBeforeText = Invoke-LocalPsql -Sql "select (select count(*) from public.soft_skill_evaluations)::text || '|' || (select count(*) from public.soft_skill_evaluation_ratings)::text;" -TuplesOnly
    if ($legacyBeforeText.Trim() -notmatch '^\d+\|\d+$') { throw 'Could not capture legacy Shift Evaluation counts.' }
    $legacyBefore = $legacyBeforeText.Trim()
    Write-Host "[INFO] Legacy Shift Evaluation baseline counts captured: $legacyBefore (counts only)."

    Invoke-SqlFile 'supabase/patches/job_engagement_closure_production_candidate_phase_a.sql' 'Phase A'
    Invoke-SqlFile 'supabase/patches/job_engagement_closure_status_read.sql' 'Phase A Status RPC'
    Invoke-SqlFile 'supabase/diagnostics/phase_a_status_read_postflight.sql' 'Status RPC postflight'
    Invoke-SqlFile 'supabase/patches/soft_skill_evaluations_application_phase_b.sql' 'Phase B'
    Invoke-SqlFile 'supabase/diagnostics/soft_skill_evaluation_application_phase_b_postflight.sql' 'Phase B security postflight'
    Invoke-SqlFile 'supabase/patches/reputation_mvp_phase_c.sql' 'Phase C'
    Invoke-SqlFile 'supabase/diagnostics/reputation_mvp_phase_c_postflight.sql' 'Phase C security postflight'

    $legacyAfterText = Invoke-LocalPsql -Sql "select (select count(*) from public.soft_skill_evaluations)::text || '|' || (select count(*) from public.soft_skill_evaluation_ratings)::text;" -TuplesOnly
    if ($legacyAfterText.Trim() -cne $legacyBefore) {
        throw "Legacy Shift Evaluation counts changed: before=$legacyBefore after=$($legacyAfterText.Trim())."
    }
    Write-Host '[PASS] Legacy Shift Evaluation row counts unchanged.'
    Write-Host '[PASS] All four patches and required security postflights completed on the isolated rehearsal target.'
    exit 0
}
catch {
    Write-Host "[FAIL] REHEARSAL STOPPED: $($_.Exception.Message)"
    Write-Host 'Do not automatically retry. Inspect whether the current file committed, verify target state, and use the approved recovery procedure.'
    exit 1
}
