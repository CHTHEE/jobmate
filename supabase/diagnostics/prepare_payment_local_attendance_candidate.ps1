param(
  [Parameter(Mandatory = $false)]
  [string] $OutputDirectory = (Join-Path $env:TEMP 'jobmate-payment-test')
)

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$sourcePath = Join-Path $repoRoot 'supabase\migrations\20261114000100_attendance_resolution_candidate.sql'
if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
  throw "Reviewed Attendance candidate not found: $sourcePath"
}

$source = [IO.File]::ReadAllText($sourcePath)
$oldPattern = "WHEN v_dependency\.signature IN \('public\.submit_work_evidence\(uuid,text,text\[\]\)','public\.verify_work_assignment\(uuid\)'\)\s+THEN '\{postgres=X/postgres,service_role=X/postgres\}'"
$newFragment = "WHEN v_dependency.signature IN ('public.submit_work_evidence(uuid,text,text[])','public.verify_work_assignment(uuid)')`r`n       THEN '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'"

$matches = [regex]::Matches($source, $oldPattern)
if ($matches.Count -ne 1) {
  throw "Expected exactly one service_role-only guard fragment; found $($matches.Count). No local candidate was written."
}
if ($source -match "\{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres\}.*public\.submit_work_evidence") {
  throw 'The local-only ACL adjustment is already present in the source; refusing an ambiguous rewrite.'
}

$match = $matches[0]
$output = $source.Substring(0, $match.Index) + $newFragment + $source.Substring($match.Index + $match.Length)
if ($output -eq $source -or $output -match $oldPattern) {
  throw 'The local-only adjustment did not apply exactly; no file was written.'
}

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$outputPath = Join-Path $OutputDirectory '20261114000100_attendance_resolution_local_test_only.sql'
$utf8NoBom = [Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText($outputPath, $output, $utf8NoBom)

$sourceHash = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
$outputHash = (Get-FileHash -LiteralPath $outputPath -Algorithm SHA256).Hash.ToLowerInvariant()
$manifest = @(
  'LOCAL DISPOSABLE TEST COPY ONLY. Never deploy this copy to Shared Supabase.'
  "Source: $sourcePath"
  "Source SHA-256: $sourceHash"
  "Output: $outputPath"
  "Output SHA-256: $outputHash"
  'Only change: the preflight expects authenticated EXECUTE as well as postgres/service_role for submit_work_evidence and verify_work_assignment.'
  'No function body, grant, return contract, authorization rule, or migration operation is changed.'
) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'attendance_local_test_only_manifest.txt'), $manifest, $utf8NoBom)

Write-Output "Prepared local-only Attendance candidate: $outputPath"
Write-Output "SHA-256: $outputHash"
