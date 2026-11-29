[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$BaseUrl = 'http://127.0.0.1:54321'
$SyntheticAdminEmail = 'phase3d-simple-admin@example.invalid'
$SyntheticEmployerEmail = 'phase3d-simple-employer@example.invalid'
$SyntheticSeekerEmail = 'phase3d-simple-seeker@example.invalid'
$CompanyMarker = 'PHASE3D SIMPLE REST COMPANY '
$PublishedMarker = 'PHASE3D SIMPLE REST PUBLISHED '
$DraftMarker = 'PHASE3D SIMPLE REST DRAFT '
$script:AnonKey = $null
$script:PassCount = 0

function Get-LocalAnonKey {
    # Run CLI status in the isolated local Supabase project. Capture only the
    # ANON_KEY line; other env output is discarded and no key is printed.
    $localProjectDirectory = 'C:\Users\LAPTOP\jobmate-phase3d-local'
    if (-not (Test-Path -LiteralPath $localProjectDirectory -PathType Container)) {
        throw 'The isolated local Supabase project directory was not found.'
    }

    $cliOutput = $null
    $cliExitCode = -1
    $originalErrorActionPreference = $ErrorActionPreference
    $hasNativeErrorPreference = Test-Path variable:PSNativeCommandUseErrorActionPreference
    if ($hasNativeErrorPreference) {
        $originalNativeErrorPreference = $PSNativeCommandUseErrorActionPreference
    }
    $previousLocation = Get-Location
    try {
        Set-Location -LiteralPath $localProjectDirectory
        $ErrorActionPreference = 'Continue'
        if ($hasNativeErrorPreference) { $PSNativeCommandUseErrorActionPreference = $false }
        $cliOutput = & npx.cmd supabase status -o env 2>&1
        $cliExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $originalErrorActionPreference
        if ($hasNativeErrorPreference) {
            $PSNativeCommandUseErrorActionPreference = $originalNativeErrorPreference
        }
        Set-Location -LiteralPath $previousLocation.Path
    }

    if ($cliExitCode -ne 0) {
        throw 'Could not obtain ANON_KEY from `npx.cmd supabase status -o env` in the isolated local project.'
    }
    $anonLine = $cliOutput | Where-Object { [string]$_ -match '^\s*ANON_KEY\s*=' } | Select-Object -First 1
    if (-not $anonLine -or $anonLine -notmatch '^\s*ANON_KEY\s*=\s*(.*?)\s*$') {
        throw 'Successful local Supabase status output did not contain ANON_KEY.'
    }
    $key = $Matches[1].Trim()
    if ($key.Length -ge 2 -and
        (($key.StartsWith('"') -and $key.EndsWith('"')) -or
         ($key.StartsWith("'") -and $key.EndsWith("'")))) {
        $key = $key.Substring(1, $key.Length - 2)
    }
    if (-not $key) { throw 'Local Supabase status did not provide an ANON_KEY.' }
    return $key
}

function Read-ResponseBody($Response) {
    if ($Response -is [System.Net.Http.HttpResponseMessage]) {
        return $Response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    }
    $stream = $Response.GetResponseStream()
    if ($null -eq $stream) { return '' }
    $reader = New-Object System.IO.StreamReader($stream)
    try { return $reader.ReadToEnd() }
    finally { $reader.Dispose() }
}

function Invoke-LocalApi {
    param(
        [Parameter(Mandatory=$true)][string]$Method,
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$false)]$Body,
        [Parameter(Mandatory=$false)][string]$Token
    )
    $uri = [Uri]($BaseUrl + $Path)
    if ($uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1' -or $uri.Port -ne 54321) {
        throw 'Safety stop: refusing a non-local Supabase URL.'
    }

    $request = [System.Net.HttpWebRequest]::Create($uri)
    $request.Method = $Method
    $request.Timeout = 20000
    $request.Proxy = $null
    $request.Headers['apikey'] = $script:AnonKey
    if ($Token) { $request.Headers['Authorization'] = 'Bearer ' + $Token }
    if ($null -ne $Body) {
        $request.ContentType = 'application/json'
        $json = ConvertTo-Json -InputObject $Body -Depth 30 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $request.ContentLength = $bytes.Length
        $stream = $request.GetRequestStream()
        try { $stream.Write($bytes, 0, $bytes.Length) }
        finally { $stream.Dispose(); $json = $null; $bytes = $null }
    }

    $response = $null
    try {
        $response = $request.GetResponse()
        $status = [int]$response.StatusCode
        $content = Read-ResponseBody $response
    }
    catch [System.Net.WebException] {
        $response = $_.Exception.Response
        if ($null -eq $response) {
            throw 'Local Supabase API request failed before receiving an HTTP response. Check that only the local stack is running.'
        }
        $status = [int]$response.StatusCode
        $content = Read-ResponseBody $response
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
    }
    return [pscustomobject]@{ StatusCode=$status; Content=$content }
}

function Get-ErrorText([string]$Content) {
    try {
        $obj = ConvertFrom-Json -InputObject $Content
        $parts = @()
        foreach ($name in @('message','details','hint','code')) {
            $property = $obj.PSObject.Properties[$name]
            if ($property -and $property.Value) { $parts += [string]$property.Value }
        }
        if ($parts.Count) { return ($parts -join ' ') }
    } catch { }
    return $Content
}

function Assert-Pass([string]$Name, [bool]$Condition, [string]$Failure) {
    if (-not $Condition) { throw ($Name + ': ' + $Failure) }
    $script:PassCount++
    Write-Host ('[PASS] ' + $Name) -ForegroundColor Green
}

function Invoke-Rpc {
    param([string]$Name, [hashtable]$Arguments, [string]$Token)
    $body = Invoke-LocalApi -Method 'POST' -Path ('/rest/v1/rpc/' + $Name) -Body $Arguments -Token $Token
    if ($body.StatusCode -lt 200 -or $body.StatusCode -ge 300) {
        $safeMessage = Get-ErrorText $body.Content
        throw ("RPC $Name returned HTTP $($body.StatusCode): $safeMessage")
    }
    $data = $null
    if ($body.Content) { $data = ConvertFrom-Json -InputObject $body.Content }
    return [pscustomobject]@{ StatusCode=$body.StatusCode; Content=$body.Content; Data=$data }
}

function Assert-ExpectedDenial {
    param([string]$Name, [string]$Method, [string]$Path, $Body, [string]$Token, [string]$ExpectedPattern)
    $response = Invoke-LocalApi -Method $Method -Path $Path -Body $Body -Token $Token
    $message = Get-ErrorText $response.Content
    if ($response.StatusCode -ge 200 -and $response.StatusCode -lt 300) {
        throw ($Name + ': operation unexpectedly succeeded.')
    }
    if ($message -notmatch $ExpectedPattern) {
        throw ("${Name}: denied for an unexpected reason (HTTP $($response.StatusCode)).")
    }
    $script:PassCount++
    Write-Host ('[PASS] ' + $Name) -ForegroundColor Green
}

function Get-PasswordToken([string]$Email, [string]$Label) {
    $secure = Read-Host -Prompt ("Password for local synthetic {0} ({1})" -f $Label,$Email) -AsSecureString
    $pointer = [IntPtr]::Zero
    $password = $null
    try {
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        $password = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        $auth = Invoke-LocalApi -Method 'POST' -Path '/auth/v1/token?grant_type=password' `
            -Body @{ email=$Email; password=$password }
        if ($auth.StatusCode -lt 200 -or $auth.StatusCode -ge 300) {
            throw ("Local Auth sign-in failed for the synthetic {0}; HTTP {1}. Password and response body were not logged." -f $Label,$auth.StatusCode)
        }
        $authData = ConvertFrom-Json -InputObject $auth.Content
        if (-not $authData.access_token -or -not $authData.user.id -or
            $authData.user.email -ine $Email -or $authData.user.email -notmatch '@example\.invalid$') {
            throw ("Local Auth returned an unexpected identity for synthetic {0}." -f $Label)
        }
        return [pscustomobject]@{ Id=[string]$authData.user.id; Token=[string]$authData.access_token }
    }
    finally {
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
        $password = $null
        $auth = $null
        $authData = $null
        $secure.Dispose()
    }
}

try {
    $script:AnonKey = Get-LocalAnonKey
    $admin = Get-PasswordToken -Email $SyntheticAdminEmail -Label 'Admin'
    $employer = Get-PasswordToken -Email $SyntheticEmployerEmail -Label 'Employer'
    $seeker = Get-PasswordToken -Email $SyntheticSeekerEmail -Label 'Job Seeker'

    # Discover dedicated fixture IDs through the authorized Admin/Employer RPCs.
    $companies = Invoke-Rpc -Name 'list_managed_companies' `
        -Arguments @{ p_limit=101; p_offset=0 } -Token $admin.Token
    $company = @($companies.Data | Where-Object { $_.company_name -like ($CompanyMarker + '*') })
    if ($company.Count -ne 1 -or $company[0].restriction_status -ne 'restricted') {
        throw 'Expected exactly one restricted PHASE3D SIMPLE REST Company; run the local setup SQL first.'
    }
    $companyId = [string]$company[0].company_id
    $employerJobs = Invoke-Rpc -Name 'list_employer_job_postings' `
        -Arguments @{ p_company_id=$companyId } -Token $employer.Token
    $published = @($employerJobs.Data | Where-Object { $_.title -like ($PublishedMarker + '*') })
    $draft = @($employerJobs.Data | Where-Object { $_.title -like ($DraftMarker + '*') })
    if ($published.Count -ne 1 -or $published[0].status -ne 'published' -or
        $draft.Count -ne 1 -or $draft[0].status -ne 'draft') {
        throw 'Expected one published and one draft synthetic Job; refusing to test other data.'
    }
    $publishedId = [string]$published[0].job_id
    $draftId = [string]$draft[0].job_id

    $seekList = Invoke-Rpc -Name 'list_published_jobs' -Arguments @{} -Token $seeker.Token
    Assert-Pass 'Job Seeker listing hides restricted Company Job' $(-not (@($seekList.Data | Where-Object { [string]$_.job_id -eq $publishedId }).Count)) 'Synthetic Job was returned.'

    $seekerDirect = Invoke-LocalApi -Method 'GET' `
        -Path ("/rest/v1/job_postings?job_id=eq.{0}&select=job_id" -f $publishedId) `
        -Token $seeker.Token
    $seekerRows = @()
    if ($seekerDirect.StatusCode -eq 200 -and $seekerDirect.Content) {
        $seekerRows = @(ConvertFrom-Json -InputObject $seekerDirect.Content)
    }
    $seekerBody = ([string]$seekerDirect.Content).Trim()

$directReadOk = (
    $seekerDirect.StatusCode -eq 200 -and
    $seekerBody -match '^\[\s*\]$'
)

Write-Host ("[DEBUG] Direct REST: HTTP={0}, EmptyJsonArray={1}, BodyLength={2}" -f `
    $seekerDirect.StatusCode, `
    ($seekerBody -match '^\[\s*\]$'), `
    $seekerBody.Length)
    $directReadFailure = 'Expected HTTP 200 with an empty RLS-filtered result.'
    if (-not $directReadOk) {
        $errorCode = 'unavailable'
        $errorMessage = 'No PostgREST error message.'
        try {
            $errorObject = ConvertFrom-Json -InputObject $seekerDirect.Content
            if ($errorObject.code) {
                $errorCode = ([string]$errorObject.code -replace '[^A-Za-z0-9_.-]', '')
                if ($errorCode.Length -gt 40) { $errorCode = $errorCode.Substring(0,40) }
            }
            if ($errorObject.message) {
                $errorMessage = ([string]$errorObject.message -replace '[\r\n\t]', ' ')
                if ($errorMessage.Length -gt 240) { $errorMessage = $errorMessage.Substring(0,240) }
            }
        } catch { }
        $directReadFailure = "Expected HTTP 200 with an empty RLS-filtered result; received HTTP $($seekerDirect.StatusCode). PostgREST code=$errorCode; message=$errorMessage"
    }
    Assert-Pass 'Job Seeker direct REST SELECT hides restricted Job' `
        $directReadOk $directReadFailure

    $employerDirect = Invoke-LocalApi -Method 'GET' `
        -Path ("/rest/v1/job_postings?job_id=eq.{0}&select=job_id,title,status" -f $publishedId) `
        -Token $employer.Token
    $employerRows = @()
    if ($employerDirect.Content) { $employerRows = @(ConvertFrom-Json -InputObject $employerDirect.Content) }
    Assert-Pass 'Authorized Employer direct REST read remains available' `
        ($employerDirect.StatusCode -eq 200 -and $employerRows.Count -eq 1 -and [string]$employerRows[0].job_id -eq $publishedId) 'Employer could not read the owned Job.'

    $salaryDirect = Invoke-LocalApi -Method 'GET' `
        -Path ("/rest/v1/job_postings?job_id=eq.{0}&select=salary_min,salary_max,salary_period" -f $publishedId) `
        -Token $seeker.Token
    $salaryMessage = Get-ErrorText $salaryDirect.Content
    Assert-Pass 'Job Seeker cannot select protected salary columns directly' `
        ($salaryDirect.StatusCode -ge 400 -and $salaryMessage -match '(?i)42501|permission denied|privilege|not allowed|column.*(select|access)') 'Expected a database column-privilege denial.'

    $employerSalary = @($employerJobs.Data | Where-Object { [string]$_.job_id -eq $publishedId })[0]
    Assert-Pass 'Authorized Employer RPC retains its own salary details' `
        ([decimal]$employerSalary.salary_min -eq 85 -and [decimal]$employerSalary.salary_max -eq 105 -and $employerSalary.salary_visible -eq $false) 'Employer RPC salary projection changed.'

    $adminJob = Invoke-Rpc -Name 'get_admin_job_moderation' `
        -Arguments @{ p_job_id=$publishedId } -Token $admin.Token
    Assert-Pass 'Job Moderation Admin detail RPC remains available' `
        ([string]$adminJob.Data.job_id -eq $publishedId -and $adminJob.Data.moderation_status -eq 'unflagged') 'Admin could not inspect the non-conflicted synthetic Job.'

    $createValues = @{ title=('PHASE3D SIMPLE REST DENIED CREATE ' + [Guid]::NewGuid().ToString('N').Substring(0,8)); employment_type='full_time'; work_arrangement='remote'; role_overview='Synthetic denied create.'; status='draft' }
    Assert-ExpectedDenial 'Employer RPC cannot create Job while restricted' 'POST' '/rest/v1/rpc/save_employer_job_posting' `
        @{ p_company_id=$companyId; p_values=$createValues; p_job_id=$null; p_expected_status='draft' } `
        $employer.Token '(?i)cannot create Job Postings while restricted|cannot create Job Postings.*restriction record'

    $directInsert = @{ company_id=$companyId; created_by=$employer.Id; title=('PHASE3D SIMPLE REST DENIED DIRECT ' + [Guid]::NewGuid().ToString('N').Substring(0,8)); employment_type='full_time'; work_arrangement='remote'; role_overview='Synthetic denied direct insert.'; status='draft' }
    Assert-ExpectedDenial 'Employer direct REST INSERT cannot create Job while restricted' 'POST' '/rest/v1/job_postings' `
        $directInsert $employer.Token '(?i)cannot create Job Postings while restricted|cannot create Job Postings.*restriction record'

    Assert-ExpectedDenial 'Employer RPC cannot publish existing Draft while restricted' 'POST' '/rest/v1/rpc/save_employer_job_posting' `
        @{ p_company_id=$companyId; p_values=@{ status='published' }; p_job_id=$draftId; p_expected_status='draft' } `
        $employer.Token '(?i)cannot publish Job Postings while restricted|cannot publish Job Postings.*restriction record'

    Assert-ExpectedDenial 'Employer direct REST UPDATE cannot publish existing Draft while restricted' 'PATCH' `
        ("/rest/v1/job_postings?job_id=eq.{0}" -f $draftId) @{ status='published' } `
        $employer.Token '(?i)cannot publish Job Postings while restricted|cannot publish Job Postings.*restriction record'

    Assert-ExpectedDenial 'Job Seeker application to restricted Company is denied' 'POST' '/rest/v1/rpc/submit_job_application' `
        @{ p_job_id=$publishedId; p_resume_id=$null; p_cover_note='Synthetic Local REST smoke test.' } `
        $seeker.Token '(?i)Company is restricted or has no restriction record'

    # Temporarily restore to prove the listing's hidden-salary mask, then
    # restore the restricted fixture state even if an assertion fails.
    $restore = Invoke-Rpc -Name 'set_company_restriction' `
        -Arguments @{ p_company_id=$companyId; p_action='restore'; p_reason='Synthetic Local REST salary-mask check.' } -Token $admin.Token
    if ([string]$restore.Data -ne 'active') { throw 'Temporary test restore did not return active.' }
    try {
        $activeListing = Invoke-Rpc -Name 'list_published_jobs' -Arguments @{} -Token $seeker.Token
        $activeRows = @($activeListing.Data | Where-Object { [string]$_.job_id -eq $publishedId })
        Assert-Pass 'Restored Job reappears and public listing masks hidden salary' `
            ($activeRows.Count -eq 1 -and $activeRows[0].salary_visible -eq $false -and
             $null -eq $activeRows[0].salary_min -and $null -eq $activeRows[0].salary_max -and
             $null -eq $activeRows[0].salary_period) 'Restored listing visibility or salary mask changed.'
    }
    finally {
        $restricted = Invoke-Rpc -Name 'set_company_restriction' `
            -Arguments @{ p_company_id=$companyId; p_action='restrict'; p_reason='Synthetic Local REST smoke fixture remains restricted.' } -Token $admin.Token
        if ([string]$restricted.Data -ne 'restricted') { throw 'Could not return the synthetic Company to restricted state.' }
    }

    Write-Host ("RESULT: PASS - {0} authenticated Local REST/RLS checks passed. Company fixture left restricted for cleanup." -f $script:PassCount) -ForegroundColor Green
    exit 0
}
catch {
    Write-Host ('[FAIL] ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host ("RESULT: FAIL - {0} checks passed before failure." -f $script:PassCount) -ForegroundColor Red
    exit 1
}
finally {
    $script:AnonKey = $null
    $admin = $null
    $employer = $null
    $seeker = $null
}
