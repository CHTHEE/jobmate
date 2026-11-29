param(
  [string]$Container = 'supabase_db_jobmate-phase3d-local',
  [int]$SessionTimeoutSeconds = 20,
  [int]$LockHoldSeconds = 2
)

$ErrorActionPreference = 'Stop'
$dockerCommand = Get-Command docker -ErrorAction SilentlyContinue
if ($null -eq $dockerCommand) {
  throw 'Docker CLI is unavailable. No database connection or fixture setup was attempted.'
}
if ($SessionTimeoutSeconds -lt ($LockHoldSeconds + 8)) {
  throw 'SessionTimeoutSeconds must exceed LockHoldSeconds by at least 8 seconds.'
}

$setupPath = Join-Path $PSScriptRoot 'job_engagement_closure_concurrency_setup.sql'
$cleanupPath = Join-Path $PSScriptRoot 'job_engagement_closure_concurrency_cleanup.sql'
$runTag = [Guid]::NewGuid().ToString('N').Substring(0, 12).ToUpperInvariant()
$fixtureCreated = $false
$results = [System.Collections.Generic.List[object]]::new()

function Quote-Arg([string]$Value) {
  '"' + $Value.Replace('"', '\"') + '"'
}

function New-PsqlProcess {
  $info = [System.Diagnostics.ProcessStartInfo]::new()
  $info.FileName = $dockerCommand.Source
  $argumentText = @(
    'exec', '-i', $Container, 'psql', '-X', '-q', '-A', '-t', '-v', 'ON_ERROR_STOP=1',
    '-U', 'postgres', '-d', 'postgres'
  ) | ForEach-Object { Quote-Arg ([string]$_) }
  $info.Arguments = [string]::Join(' ', [string[]]$argumentText)
  $info.UseShellExecute = $false
  $info.CreateNoWindow = $true
  $info.RedirectStandardInput = $true
  $info.RedirectStandardOutput = $true
  $info.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::new()
  $p.StartInfo = $info
  if (-not $p.Start()) { throw 'Could not start docker exec / psql.' }
  [pscustomobject]@{
    Process = $p
    Stdout = $p.StandardOutput.ReadToEndAsync()
    Stderr = $p.StandardError.ReadToEndAsync()
    InputClosed = $false
    Completed = $false
  }
}

function Stop-PsqlProcess($Session) {
  if ($null -eq $Session -or $Session.Completed) { return }
  try {
    if (-not $Session.Process.HasExited) { $Session.Process.Kill(); [void]$Session.Process.WaitForExit(5000) }
  } catch { }
  try { $null = $Session.Stdout.Wait(5000) } catch { }
  try { $null = $Session.Stderr.Wait(5000) } catch { }
  try { $Session.Process.Dispose() } catch { }
  $Session.Completed = $true
}

function Write-PsqlInput($Session, [string]$Sql, [string]$Name) {
  if ($Session.InputClosed) { throw "$Name stdin was already closed." }
  if ($Session.Process.HasExited) {
    throw "$Name exited before receiving SQL (exit code $($Session.Process.ExitCode))."
  }
  try {
    $Session.Process.StandardInput.Write($Sql)
    $Session.Process.StandardInput.Close()
    $Session.InputClosed = $true
  } catch {
    throw "$Name could not write SQL to its live process: $($_.Exception.Message)"
  }
}

function Complete-PsqlProcess($Session, [string]$Name) {
  if (-not $Session.Process.WaitForExit($SessionTimeoutSeconds * 1000)) {
    Stop-PsqlProcess $Session
    $out = if ($Session.Stdout.IsCompleted) { $Session.Stdout.Result } else { '<stdout unavailable after termination>' }
    $err = if ($Session.Stderr.IsCompleted) { $Session.Stderr.Result } else { '<stderr unavailable after termination>' }
    throw "$Name timed out after $SessionTimeoutSeconds seconds (possible lock wait/deadlock); process was terminated. Output: $out $err"
  }
  $out = $Session.Stdout.Result
  $err = $Session.Stderr.Result
  $code = $Session.Process.ExitCode
  $Session.Process.Dispose()
  $Session.Completed = $true
  [pscustomobject]@{ Name=$Name; ExitCode=$code; Output=$out; Error=$err }
}

function Invoke-PsqlText([string]$Sql, [string]$Name) {
  $session = New-PsqlProcess
  try {
    Write-PsqlInput $session $Sql $Name
    Complete-PsqlProcess $session $Name
  } catch {
    Stop-PsqlProcess $session
    throw
  }
}

function Add-Result([string]$Name, [scriptblock]$Action) {
  try {
    & $Action
    $results.Add([pscustomobject]@{ Case=$Name; Result='PASS'; Detail='Expected lock ordering and database outcome observed.' })
    Write-Host "[PASS] $Name"
  } catch {
    $results.Add([pscustomobject]@{ Case=$Name; Result='FAIL'; Detail=$_.Exception.Message })
    Write-Host "[FAIL] $Name - $($_.Exception.Message)"
  }
}

function Assert-PsqlSuccess($Result, [string]$Name) {
  if ($Result.ExitCode -ne 0) {
    throw ($Name + ' exited ' + $Result.ExitCode + '. ' + $Result.Error.Trim() + ' ' + $Result.Output.Trim())
  }
}

function Get-FixtureRows {
  $sql = @"
SELECT substring(j.title from length('PHASEA CONCURRENCY $runTag ')+1)||'|'||
       a.application_id::text||'|'||j.job_id::text||'|'||a.applicant_id::text||'|'||wa.assignment_id::text
FROM public.job_postings j
JOIN public.job_applications a ON a.job_id=j.job_id
JOIN public.work_assignments wa ON wa.application_id=a.application_id
WHERE j.title LIKE 'PHASEA CONCURRENCY $runTag %'
ORDER BY 1;
"@
  $result = Invoke-PsqlText $sql 'fixture identity query'
  Assert-PsqlSuccess $result 'Fixture identity query'
  $map = @{}
  foreach ($line in ($result.Output -split "`r?`n" | Where-Object { $_ -match '\|' })) {
    $parts = $line.Split('|')
    if ($parts.Count -eq 5) { $map[$parts[0]] = [pscustomobject]@{ App=$parts[1]; Job=$parts[2]; Worker=$parts[3]; Assignment=$parts[4] } }
  }
  if ($map.Count -ne 9) { throw "Expected 9 tagged applications with verified seed shifts; found $($map.Count)." }
  $ownerSql = "SELECT id::text FROM auth.users WHERE email='phasea-conc-owner-$runTag@example.invalid';"
  $ownerResult = Invoke-PsqlText $ownerSql 'Employer identity query'
  Assert-PsqlSuccess $ownerResult 'Employer identity query'
  $owner = ($ownerResult.Output -split "`r?`n" | Where-Object { $_ -match '^[0-9a-f-]{36}$' } | Select-Object -First 1)
  if (-not $owner) { throw 'Could not resolve the dedicated synthetic Employer ID.' }
  $requestSql = "SELECT request_id::text||'|'||application_id::text||'|'||scheduled_start::text||'|'||scheduled_end::text||'|'||replace(workplace_location,'|','/') FROM public.work_assignment_creation_requests WHERE actor_id='$owner'::uuid AND application_id='$($map.close_first_reservation.App)'::uuid AND assignment_id='$($map.close_first_reservation.Assignment)'::uuid;"
  $requestResult = Invoke-PsqlText $requestSql 'idempotency request query'
  Assert-PsqlSuccess $requestResult 'Idempotency request query'
  $requestLine = ($requestResult.Output -split "`r?`n" | Where-Object { $_ -match '^[0-9a-f-]{36}\|' } | Select-Object -First 1)
  if (-not $requestLine) { throw 'The tagged pre-created idempotency request is missing.' }
  $requestParts = $requestLine.Split('|')
  if ($requestParts.Count -ne 5) { throw 'The trusted fixture query returned an invalid idempotency request record.' }
  $disputeSql = "SELECT a.application_id::text||'|'||(SELECT count(*) FROM public.disputes d WHERE d.application_id=a.application_id OR d.assignment_id IN (SELECT wa.assignment_id FROM public.work_assignments wa WHERE wa.application_id=a.application_id))::text||'|'||(SELECT count(*) FROM public.job_engagement_closures c WHERE c.application_id=a.application_id)::text FROM public.job_applications a JOIN public.job_postings j ON j.job_id=a.job_id WHERE j.title LIKE 'PHASEA CONCURRENCY $runTag %' ORDER BY j.title;"
  $disputeResult = Invoke-PsqlText $disputeSql 'fixture isolation query'
  Assert-PsqlSuccess $disputeResult 'Fixture isolation query'
  $isolationLines = @($disputeResult.Output -split "`r?`n" | Where-Object { $_ -match '^[0-9a-f-]{36}\|' })
  if ($isolationLines.Count -ne 9) { throw "Expected 9 application-isolation rows; found $($isolationLines.Count)." }
  foreach ($line in $isolationLines) {
    $parts = $line.Split('|')
    if ($parts.Count -ne 3 -or $parts[1] -ne '0' -or $parts[2] -ne '0') {
      throw "Fixture isolation failed for application $($parts[0]): found $($parts[1]) disputes and $($parts[2]) closure rows before concurrency cases."
    }
  }
  return [pscustomobject]@{ Cases=$map; Owner=$owner; LookupRequest=$requestParts[0]; LookupApp=$requestParts[1]; LookupStart=$requestParts[2]; LookupEnd=$requestParts[3]; LookupLocation=$requestParts[4] }
}

function Auth-Setup([string]$Actor, [string]$App) {
  "SET LOCAL ROLE authenticated;`nSELECT set_config('request.jwt.claim.sub','$Actor',true);`nSELECT set_config('request.jwt.claim.role','authenticated',true);`nSELECT set_config('request.jwt.claims',jsonb_build_object('sub','$Actor','role','authenticated')::text,true);"
}

function Assert-Interleaving([string]$Name, [string]$App, [string]$FirstSessionSql, [string]$SecondSessionSql, [bool]$RequireClosureCommitFirst = $false) {
  $first = New-PsqlProcess
  $second = $null
  $firstAppName = "phasea-conc-$runTag-first"
  $secondAppName = "phasea-conc-$runTag-second"
  try {
    Write-PsqlInput $first $FirstSessionSql "$Name session 1"
    $ready = $false
    $deadline = (Get-Date).AddSeconds(8)
    while ((Get-Date) -lt $deadline) {
      $probe = Invoke-PsqlText "SELECT pid::text||'|'||application_name||'|'||state||'|'||coalesce(wait_event_type,'')||'|'||coalesce(wait_event,'') FROM pg_catalog.pg_stat_activity WHERE application_name='$firstAppName' AND state='active' AND query ILIKE '%pg_sleep%';`n" 'first-session barrier probe'
      Assert-PsqlSuccess $probe 'lock-holder readiness probe'
      $firstLine = $probe.Output -split "`r?`n" | Where-Object { $_ -match '^\d+\|' } | Select-Object -First 1
      if ($firstLine) { $ready = $true; break }
      Start-Sleep -Milliseconds 100
    }
    if (-not $ready) { throw "$Name first session did not reach its lock-holding barrier within 8 seconds." }
    $firstPid = ($firstLine.Split('|'))[0]
    Write-Host "[TRACE] $Name app=$App first_pid=$firstPid first_barrier=pg_sleep observed_at=$([DateTimeOffset]::Now.ToString('o'))"
    $second = New-PsqlProcess
    Write-PsqlInput $second $SecondSessionSql "$Name session 2"
    $waitConfirmed = $false
    $waitDeadline = (Get-Date).AddSeconds([Math]::Min($SessionTimeoutSeconds - 5, $LockHoldSeconds + 5))
    while ((Get-Date) -lt $waitDeadline) {
      $probeSql = "SELECT pid::text||'|'||coalesce(wait_event_type,'')||'|'||coalesce(wait_event,'')||'|'||pg_blocking_pids(pid)::text||'|'||state FROM pg_catalog.pg_stat_activity WHERE application_name='$secondAppName';`n"
      $waitProbe = Invoke-PsqlText $probeSql "$Name session 2 lock probe"
      Assert-PsqlSuccess $waitProbe "$Name session 2 lock probe"
      $waitLine = $waitProbe.Output -split "`r?`n" | Where-Object { $_ -match '^\d+\|' } | Select-Object -First 1
      if ($waitLine) {
        $waitParts = $waitLine.Split('|')
        Write-Host "[TRACE] $Name second_pid=$($waitParts[0]) wait_type=$($waitParts[1]) wait_event=$($waitParts[2]) blockers=$($waitParts[3]) observed_at=$([DateTimeOffset]::Now.ToString('o'))"
        if ($waitParts[1] -eq 'Lock' -and $waitParts[3] -match "(^|[{},])$firstPid([{},]|$)") { $waitConfirmed = $true; break }
      }
      if ($second.Process.HasExited) { break }
      Start-Sleep -Milliseconds 100
    }
    $r1 = Complete-PsqlProcess $first "$Name session 1"
    Write-Host "[TRACE] $Name session1_exit=$($r1.ExitCode) output=$($r1.Output.Trim()) error=$($r1.Error.Trim())"
    if ($RequireClosureCommitFirst -and ($r1.Output + $r1.Error) -notmatch 'MILESTONE\|COMMIT\|CLOSURE_FIRST\|') {
      throw "$Name Session 1 did not report its closure COMMIT milestone."
    }
    $closureProbe = Invoke-PsqlText "SELECT count(*)||'|'||coalesce(max(closed_at)::text,'') FROM public.job_engagement_closures WHERE application_id='$App'::uuid;`n" "$Name committed closure visibility"
    Assert-PsqlSuccess $closureProbe "$Name committed closure visibility"
    Write-Host "[TRACE] $Name closure_row_after_session1=$($closureProbe.Output.Trim()) checked_at=$([DateTimeOffset]::Now.ToString('o'))"
    if ($RequireClosureCommitFirst -and $closureProbe.Output.Trim() -notmatch '^1\|') {
      throw "$Name did not find exactly one committed closure before Session 2 completed."
    }
    $r2 = Complete-PsqlProcess $second "$Name session 2"
    Write-Host "[TRACE] $Name session2_exit=$($r2.ExitCode) output=$($r2.Output.Trim()) error=$($r2.Error.Trim())"
    Assert-PsqlSuccess $r1 "$Name session 1"
    Assert-PsqlSuccess $r2 "$Name session 2"
    if (-not $waitConfirmed) { throw "$Name did not prove session 2 waited on a PostgreSQL lock held by session 1 (first_pid=$firstPid). Outcomes: session1=$($r1.ExitCode), session2=$($r2.ExitCode)." }
    if (($r1.Output + $r1.Error + $r2.Output + $r2.Error) -notmatch 'PASS:') {
      throw "$Name finished but did not emit its expected PASS marker."
    }
  } finally {
    foreach ($pending in @($first,$second)) {
      Stop-PsqlProcess $pending
    }
  }
}

try {
  $status = Invoke-PsqlText "SELECT current_database()||'|'||current_user;`n" 'Local database identity check'
  Assert-PsqlSuccess $status 'Local database identity check'
  if (($status.Output -split "`r?`n" | Where-Object { $_ -match '\|' } | Select-Object -First 1) -ne 'postgres|postgres') {
    throw 'The target is not the expected Local postgres database; refusing fixture setup.'
  }

  $fixtureCreated = $true
  $setup = (Get-Content -Raw $setupPath).Replace(':{?run_tag}', 'on').Replace(':''run_tag''', "'$runTag'")
  $setupResult = Invoke-PsqlText $setup 'Local fixture setup'
  Assert-PsqlSuccess $setupResult 'Local fixture setup'
  Write-Host "Created disposable synthetic fixtures with tag $runTag."
  $fixture = Get-FixtureRows

  $cases = @(
    @{ Kind='reservation'; First='close_first_reservation'; Second='reservation_first' },
    @{ Kind='assignment'; First='close_first_assignment'; Second='assignment_first' },
    @{ Kind='direct'; First='close_first_direct'; Second='direct_first' },
    @{ Kind='dispute'; First='close_first_dispute'; Second='dispute_first' }
  )

  foreach ($scenario in $cases) {
    $closeApp = $fixture.Cases[$scenario.First].App
    $worker = $fixture.Cases[$scenario.First].Worker
    $closeAuth = Auth-Setup $fixture.Owner $closeApp
    $lockAndClose = @"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SET application_name='phasea-conc-$runTag-first';
DO `$lock`$
DECLARE v_expected uuid:='$closeApp'::uuid; v_locked uuid; v_rows integer;
BEGIN
  IF current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'Application lock fixture step must execute as postgres.';
  END IF;
  SELECT a.application_id INTO v_locked
  FROM public.job_applications a
  WHERE a.application_id=v_expected
  FOR UPDATE;
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 OR v_locked IS DISTINCT FROM v_expected THEN
    RAISE EXCEPTION 'Application row lock assertion failed: expected %, locked %, rows %.',
      v_expected,v_locked,v_rows;
  END IF;
  RAISE NOTICE 'MILESTONE|APP_LOCK_HELD|pid=%|app=%|xid=%|isolation=%|at=%',
    pg_backend_pid(),v_locked,txid_current(),current_setting('transaction_isolation'),clock_timestamp();
END
`$lock`$;
$(Auth-Setup $fixture.Owner $closeApp)
SELECT pg_catalog.pg_sleep($LockHoldSeconds);
SELECT 'MILESTONE|CLOSURE_RPC_RETURNED|'||pg_backend_pid()::text||'|'||clock_timestamp()::text||'|'||public.close_job_engagement('$closeApp'::uuid,'Concurrency harness closure first.')::text;
COMMIT;
SELECT 'MILESTONE|COMMIT|CLOSURE_FIRST|'||pg_backend_pid()::text||'|'||clock_timestamp()::text;
SELECT 'PASS: closure committed first';
"@
    $blocked = switch ($scenario.Kind) {
      'reservation' { "PERFORM public.reserve_work_assignment_request('$closeApp'::uuid,clock_timestamp()+interval '200 days',clock_timestamp()+interval '200 days 1 hour','Synthetic concurrent reservation');" }
      'assignment' { "PERFORM public.create_work_assignment('$closeApp'::uuid,clock_timestamp()+interval '200 days',clock_timestamp()+interval '200 days 1 hour','Synthetic concurrent assignment');" }
      'direct' {
        $row = $fixture.Cases[$scenario.First]
        "INSERT INTO public.work_assignments(application_id,job_id,worker_id,company_id,scheduled_start,scheduled_end,workplace_location,created_by) SELECT '$closeApp'::uuid,'$($row.Job)'::uuid,'$worker'::uuid,j.company_id,clock_timestamp()+interval '200 days',clock_timestamp()+interval '200 days 1 hour','Synthetic concurrent direct insert','$($fixture.Owner)'::uuid FROM public.job_postings j WHERE j.job_id='$($row.Job)'::uuid;"
      }
      'dispute' { (Auth-Setup $worker $closeApp) + "SELECT public.submit_dispute('recruitment','$closeApp'::uuid,'Synthetic concurrent dispute after closure.');" }
    }
    if ($scenario.Kind -ne 'dispute') {
      $secondAuth = if ($scenario.Kind -eq 'direct') { '' } else { Auth-Setup $fixture.Owner $closeApp }
      $secondSql = @"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
$('SET application_name=''phasea-conc-' + $runTag + '-second'';')
$secondAuth
DO `$expect`$
BEGIN
  BEGIN
    RAISE NOTICE 'MILESTONE|OPERATION_BEGIN|%|%',pg_backend_pid(),clock_timestamp();
    $blocked
    RAISE NOTICE 'MILESTONE|OPERATION_RETURNED|%|%',pg_backend_pid(),clock_timestamp();
    RAISE EXCEPTION 'Harness expected the post-closure operation to be denied.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM ILIKE '%Harness expected the post-closure operation%' THEN RAISE; END IF;
    IF SQLERRM NOT ILIKE '%closed%' THEN RAISE; END IF;
    RAISE NOTICE 'PASS: post-closure operation rejected: %',SQLERRM;
  END;
END
`$expect`$;
COMMIT;
"@
      Add-Result "Closure-first vs $($scenario.Kind)" { Assert-Interleaving "Closure-first vs $($scenario.Kind)" $closeApp $lockAndClose $secondSql $true }
    } else {
      # Disputes intentionally remain admissible after closure; this verifies
      # the documented integration boundary rather than expecting rejection.
      $secondSql = @"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SET application_name='phasea-conc-$runTag-second';
$(Auth-Setup $worker $closeApp)
SELECT 'MILESTONE|SESSION2_STARTED|'||pg_backend_pid()::text||'|'||clock_timestamp()::text||'|'||current_setting('transaction_isolation')||'|$closeApp';
SELECT public.submit_dispute('recruitment','$closeApp'::uuid,'Synthetic dispute after closed engagement.');
COMMIT;
SELECT 'MILESTONE|COMMIT|DISPUTE_AFTER_CLOSURE|'||pg_backend_pid()::text||'|'||clock_timestamp()::text;
SELECT 'PASS: dispute submission remains allowed after closure';
"@
      Add-Result 'Closure-first vs dispute submission (allowed after close)' { Assert-Interleaving 'Closure-first vs dispute submission' $closeApp $lockAndClose $secondSql $true }
    }

    $firstApp = $fixture.Cases[$scenario.Second].App
    $firstWorker = $fixture.Cases[$scenario.Second].Worker
    $firstAuth = Auth-Setup $fixture.Owner $firstApp
    $operation = switch ($scenario.Kind) {
      'reservation' { "SELECT public.reserve_work_assignment_request('$firstApp'::uuid,clock_timestamp()+interval '210 days',clock_timestamp()+interval '210 days 1 hour','Synthetic concurrent reservation');" }
      'assignment' { "SELECT public.create_work_assignment('$firstApp'::uuid,clock_timestamp()+interval '210 days',clock_timestamp()+interval '210 days 1 hour','Synthetic concurrent assignment');" }
      'direct' {
        $row = $fixture.Cases[$scenario.Second]
        "INSERT INTO public.work_assignments(application_id,job_id,worker_id,company_id,scheduled_start,scheduled_end,workplace_location,created_by) SELECT '$firstApp'::uuid,'$($row.Job)'::uuid,'$firstWorker'::uuid,j.company_id,clock_timestamp()+interval '210 days',clock_timestamp()+interval '210 days 1 hour','Synthetic concurrent direct insert','$($fixture.Owner)'::uuid FROM public.job_postings j WHERE j.job_id='$($row.Job)'::uuid;"
      }
      'dispute' { (Auth-Setup $firstWorker $firstApp) + "SELECT public.submit_dispute('recruitment','$firstApp'::uuid,'Synthetic concurrent dispute before closure.');" }
    }
    $operationRole = if ($scenario.Kind -eq 'direct') { '' } else { $firstAuth }
    $operationFirstSql = @"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
$operationRole
SET application_name='phasea-conc-$runTag-first';
SELECT 'MILESTONE|SESSION1_STARTED|'||pg_backend_pid()::text||'|'||clock_timestamp()::text||'|'||current_setting('transaction_isolation')||'|$firstApp';
$operation
SELECT 'MILESTONE|OPERATION_RETURNED|'||pg_backend_pid()::text||'|'||clock_timestamp()::text||'|'||current_setting('transaction_isolation');
SELECT pg_catalog.pg_sleep($LockHoldSeconds);
COMMIT;
SELECT 'MILESTONE|COMMIT|OPERATION_FIRST|'||pg_backend_pid()::text||'|'||clock_timestamp()::text;
SELECT 'PASS: operation committed first';
"@
    $expectedClosure = switch ($scenario.Kind) {
      'reservation' { 'unresolved Shift reservation' }
      'assignment' { 'Every Shift must be completed and verified' }
      'direct' { 'Every Shift must be completed and verified' }
      'dispute' { 'unresolved related Dispute' }
    }
    $closeAfter = @"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
$('SET application_name=''phasea-conc-' + $runTag + '-second'';')
$(Auth-Setup $fixture.Owner $firstApp)
SELECT 'MILESTONE|SESSION2_STARTED|'||pg_backend_pid()::text||'|'||clock_timestamp()::text||'|'||current_setting('transaction_isolation')||'|$firstApp';
DO `$expect`$
BEGIN
  BEGIN
    PERFORM public.close_job_engagement('$firstApp'::uuid,'Concurrency harness closure after operation.');
    RAISE EXCEPTION 'Harness expected closure to be denied after the operation committed.';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM ILIKE '%Harness expected closure%' THEN RAISE; END IF;
    IF SQLERRM NOT ILIKE '%$expectedClosure%' THEN RAISE; END IF;
    RAISE NOTICE 'PASS: closure rejected after first operation: %',SQLERRM;
  END;
END
`$expect`$;
COMMIT;
"@
    Add-Result "$($scenario.Kind)-first vs closure" { Assert-Interleaving "$($scenario.Kind)-first vs closure" $firstApp $operationFirstSql $closeAfter }
  }

  Add-Result 'Idempotent existing assignment lookup after closure' {
    $case=$fixture.Cases.close_first_reservation
    $sql=@"
BEGIN;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
$(Auth-Setup $fixture.Owner $case.App)
DO `$idem`$
DECLARE v_assignment uuid; v_repeat uuid;
BEGIN
  v_assignment:=public.lookup_work_assignment_request('$($fixture.LookupRequest)'::uuid);
  IF v_assignment IS DISTINCT FROM '$($case.Assignment)'::uuid THEN RAISE EXCEPTION 'Lookup changed the existing assignment result.'; END IF;
  v_repeat:=public.create_work_assignment_request(
    '$($fixture.LookupRequest)'::uuid,
    '$($fixture.LookupApp)'::uuid,
    '$($fixture.LookupStart)'::timestamptz,
    '$($fixture.LookupEnd)'::timestamptz,
    '$($fixture.LookupLocation)');
  IF v_repeat IS DISTINCT FROM v_assignment THEN RAISE EXCEPTION 'Idempotent creation retry changed the assignment result.'; END IF;
END
`$idem`$;
COMMIT;
SELECT 'PASS: idempotent lookup preserved';
"@
    $result=Invoke-PsqlText $sql 'Idempotent lookup after closure'
    Assert-PsqlSuccess $result 'Idempotent lookup after closure'
    if (($result.Output+$result.Error) -notmatch 'PASS: idempotent lookup preserved') { throw 'Idempotent lookup assertion did not emit PASS.' }
  }
} finally {
  if ($fixtureCreated) {
    $cleanup = (Get-Content -Raw $cleanupPath).Replace(':{?run_tag}', 'on').Replace(':''run_tag''', "'$runTag'")
    $cleanupResult = Invoke-PsqlText $cleanup 'Scoped fixture cleanup'
    if ($cleanupResult.ExitCode -eq 0) {
      Write-Host '[PASS] Scoped synthetic fixture cleanup'
      $results.Add([pscustomobject]@{ Case='Scoped synthetic fixture cleanup'; Result='PASS'; Detail='Tagged synthetic fixtures were removed and cleanup postflight passed.' })
    } else {
      Write-Host "[FAIL] Cleanup failed. Retain run tag for manual cleanup: $runTag"
      Write-Host $cleanupResult.Error
      $results.Add([pscustomobject]@{ Case='Scoped synthetic fixture cleanup'; Result='FAIL'; Detail=$cleanupResult.Error.Trim() })
    }
  }
}

Write-Host "`nConcurrency verification summary (tag $runTag):"
$results | Format-Table -AutoSize
$testResults = @($results | Where-Object Case -ne 'Scoped synthetic fixture cleanup')
$failedResults = @($results | Where-Object Result -ne 'PASS')
if (-not $fixtureCreated -or $testResults.Count -ne 9 -or $failedResults.Count -ne 0 -or $results.Count -ne 10) {
  exit 1
}
exit 0
