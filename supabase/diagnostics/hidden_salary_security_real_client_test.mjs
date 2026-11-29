// Read-only authenticated-client regression checks for an isolated JobMate
// project, or explicitly approved shared-dev project. Uses synthetic JWTs and
// a publishable/anon API key only. Never use service-role or production data.
import { pathToFileURL } from 'node:url';

class TestFailure extends Error {}
const required = (name) => {
  const value = process.env[name]?.trim();
  if (!value) throw new TestFailure(`Missing ${name}.`);
  return value;
};
const uuid = (name) => {
  const value = required(name);
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)) {
    throw new TestFailure(`Invalid ${name}.`);
  }
  return value.toLowerCase();
};
const jwtClaims = (token) => {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) throw new Error();
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    throw new TestFailure('A supplied synthetic access token is invalid.');
  }
};
const expect = (condition, message) => {
  if (!condition) throw new TestFailure(message);
};
const includesSalaryValue = (value) => {
  if (Array.isArray(value)) return value.some(includesSalaryValue);
  if (value == null || typeof value !== 'object') return false;
  for (const [key, child] of Object.entries(value)) {
    if (['salary_min', 'salary_max', 'salary_period'].includes(key) && child != null) return true;
    if (includesSalaryValue(child)) return true;
  }
  return false;
};

async function main() {
  expect(['YES_DISPOSABLE_PROJECT', 'YES_SHARED_DEV_READ_ONLY'].includes(
    required('JOBMATE_TEST_TARGET')),
  'Set an explicit isolated-project or shared-dev read-only sentinel.');
  const projectRef = required('TEST_SUPABASE_PROJECT_REF');
  expect(/^[a-z0-9]+$/.test(projectRef), 'Invalid test project reference.');
  const origin = new URL(required('TEST_SUPABASE_URL'));
  expect(origin.protocol === 'https:' && origin.hostname === `${projectRef}.supabase.co` &&
    !origin.port && origin.pathname === '/' && !origin.search && !origin.hash,
  'The URL must match the explicitly selected isolated project.');
  const apiKey = required('TEST_SUPABASE_PUBLISHABLE_KEY');
  if (!apiKey.startsWith('sb_publishable_')) {
    expect(jwtClaims(apiKey).role === 'anon', 'Use only a publishable or legacy anon API key.');
  }

  const seeker = { id: uuid('TEST_SEEKER_ID'), token: required('TEST_SEEKER_JWT') };
  const employer = { id: uuid('TEST_EMPLOYER_ID'), token: required('TEST_EMPLOYER_JWT') };
  const ownCompanyId = uuid('TEST_EMPLOYER_COMPANY_ID');
  const otherCompanyId = uuid('TEST_OTHER_COMPANY_ID');
  const hiddenJobId = uuid('TEST_OWN_HIDDEN_SALARY_JOB_ID');
  const foreignHiddenJobId = uuid('TEST_OTHER_HIDDEN_SALARY_JOB_ID');
  const visibleJobId = uuid('TEST_VISIBLE_SALARY_JOB_ID');
  const existingApplicationId = uuid('TEST_HIDDEN_JOB_APPLICATION_ID');
  expect(seeker.id !== employer.id && ownCompanyId !== otherCompanyId &&
    hiddenJobId !== foreignHiddenJobId && hiddenJobId !== visibleJobId,
  'Use distinct synthetic actors, companies and jobs.');

  for (const actor of [seeker, employer]) {
    const claims = jwtClaims(actor.token);
    expect(claims.sub === actor.id && claims.role === 'authenticated' &&
      claims.iss === `${origin.origin}/auth/v1` && Number.isFinite(claims.exp) &&
      claims.exp * 1000 > Date.now(),
    'A synthetic JWT is expired, belongs to another actor, or another project.');
  }

  async function request(actor, method, path, body) {
    const response = await fetch(`${origin.origin}${path}`, {
      method,
      redirect: 'error',
      headers: {
        apikey: apiKey,
        ...(actor ? { Authorization: `Bearer ${actor.token}` } : {}),
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { /* status remains useful */ }
    return { status: response.status, data };
  }
  const rpc = (actor, name, args = {}) =>
    request(actor, 'POST', `/rest/v1/rpc/${name}`, args);
  async function verifyAuth(actor) {
    const result = await request(actor, 'GET', '/auth/v1/user');
    expect(result.status === 200 && result.data?.id === actor.id &&
      typeof result.data.email === 'string' &&
      result.data.email.toLowerCase().endsWith('@example.invalid'),
    'Synthetic Auth validation failed.');
  }
  await verifyAuth(seeker);
  await verifyAuth(employer);

  // The public listing remains the supported Job Seeker projection.
  const listing = await rpc(seeker, 'list_published_jobs');
  expect(listing.status === 200 && Array.isArray(listing.data),
    'list_published_jobs did not return rows.');
  const hiddenPublic = listing.data.find((row) => row.job_id === hiddenJobId);
  const visiblePublic = listing.data.find((row) => row.job_id === visibleJobId);
  expect(hiddenPublic?.salary_visible === false && hiddenPublic.salary_min == null &&
    hiddenPublic.salary_max == null && hiddenPublic.salary_period == null,
  'The public RPC did not mask the hidden salary fixture.');
  expect(visiblePublic?.salary_visible === true && visiblePublic.salary_min != null &&
    visiblePublic.salary_max != null && visiblePublic.salary_period != null,
  'A visible salary stopped appearing in the public listing RPC.');
  expect(!includesSalaryValue(listing.data.filter((row) => row.salary_visible === false)),
  'A hidden salary was returned by the public listing RPC.');

  // Existing application history remains reachable through party RPCs and
  // must not become an alternate hidden-salary projection for the applicant.
  const seekerApplications = await rpc(seeker, 'list_my_job_applications');
  expect(seekerApplications.status === 200 && Array.isArray(seekerApplications.data),
    'Applicant application history RPC did not return rows.');
  const ownApplication = seekerApplications.data.find((row) =>
    row.application_id === existingApplicationId && row.job_id === hiddenJobId);
  expect(ownApplication != null, 'Applicant lost access to its synthetic existing application.');
  expect(!includesSalaryValue(ownApplication),
  'Applicant RPC exposed hidden salary values for the related job.');
  const employerApplicants = await rpc(employer, 'list_job_applicants', {
    p_job_id: hiddenJobId,
  });
  expect(employerApplicants.status === 200 && Array.isArray(employerApplicants.data) &&
    employerApplicants.data.some((row) => row.application_id === existingApplicationId),
  'Employer lost access to existing applicant records for its own job.');
  expect(!includesSalaryValue(seekerApplications.data),
    'Applicant application RPC returned a salary value.');

  // The checked attendance projections use SECURITY DEFINER RPCs and return
  // job titles/statuses rather than salary fields. These calls are read-only.
  const workerAssignments = await rpc(seeker, 'list_my_work_assignments');
  expect(workerAssignments.status === 200 && Array.isArray(workerAssignments.data) &&
    !includesSalaryValue(workerAssignments.data),
  'Worker assignment history failed or returned salary fields.');
  const companyAssignments = await rpc(employer, 'list_company_work_assignments', {
    p_company_id: ownCompanyId,
  });
  expect(companyAssignments.status === 200 && Array.isArray(companyAssignments.data) &&
    !includesSalaryValue(companyAssignments.data),
  'Employer assignment history failed or returned salary fields.');

  // Confirm row visibility first, then require SQL privilege denial when
  // salary columns are requested. Do not accept a 401 as proof of column ACL.
  const safeRow = await request(seeker, 'GET',
    `/rest/v1/job_postings?job_id=eq.${hiddenJobId}&select=job_id,salary_visible`);
  expect(safeRow.status === 200 && Array.isArray(safeRow.data) &&
    safeRow.data.length === 1 && safeRow.data[0].salary_visible === false,
  'The seeker fixture is not visible through the expected published-job row policy.');
  const wildcard = await request(seeker, 'GET',
    `/rest/v1/job_postings?job_id=eq.${hiddenJobId}&select=*`);
  const wildcardDenied = wildcard.status === 400 && wildcard.data?.code === '42501';
  const wildcardFiltered = wildcard.status === 200 && Array.isArray(wildcard.data) &&
    wildcard.data.length === 1 && !includesSalaryValue(wildcard.data);
  expect(wildcardDenied || wildcardFiltered,
    'select=* returned a hidden salary or did not fail safely.');
  for (const [actor, jobId, label] of [
    [seeker, hiddenJobId, 'Job Seeker hidden salary'],
    [employer, foreignHiddenJobId, 'Employer foreign-company hidden salary'],
    [employer, hiddenJobId, 'Employer direct-table salary'],
  ]) {
    const direct = await request(actor, 'GET',
      `/rest/v1/job_postings?job_id=eq.${jobId}&select=job_id,salary_min,salary_max,salary_period`);
    expect(direct.status === 400 && direct.data?.code === '42501',
      `${label} was not denied by the base-table column privileges.`);
  }

  // Employer salary is available only through its company-scoped RPC.
  const employerJobs = await rpc(employer, 'list_employer_job_postings', {
    p_company_id: ownCompanyId,
  });
  expect(employerJobs.status === 200 && Array.isArray(employerJobs.data),
    'Employer could not list jobs for its own company through the authorized RPC.');
  const ownHidden = employerJobs.data.find((row) => row.job_id === hiddenJobId);
  expect(ownHidden?.salary_visible === false && ownHidden.salary_min != null &&
    ownHidden.salary_max != null && ownHidden.salary_period != null,
  'Employer lost full salary details for its own hidden-salary job.');

  const otherCompany = await rpc(employer, 'list_employer_job_postings', {
    p_company_id: otherCompanyId,
  });
  const otherDenied = otherCompany.status === 401 || otherCompany.status === 403 ||
    (otherCompany.status === 400 &&
      ['42501', 'P0001'].includes(otherCompany.data?.code)) ||
    (otherCompany.status >= 200 && otherCompany.status < 300 &&
      Array.isArray(otherCompany.data) && otherCompany.data.length === 0);
  expect(otherDenied && !(Array.isArray(otherCompany.data) &&
    otherCompany.data.some((row) => row.job_id === foreignHiddenJobId)),
  'Employer RPC exposed another company’s job or salary.');

  const anonymous = await request(null, 'GET',
    `/rest/v1/job_postings?job_id=eq.${hiddenJobId}&select=job_id,salary_min,salary_max,salary_period`);
  expect(anonymous.status === 401 || anonymous.status === 403 ||
    (anonymous.status === 400 && anonymous.data?.code === '42501') ||
    (anonymous.status === 200 && Array.isArray(anonymous.data) && anonymous.data.length === 0),
  'Anonymous direct access unexpectedly returned a row.');

  console.log('PASS authenticated Job Seeker sees masked hidden salary through listing RPC');
  console.log('PASS select=* is denied or omits hidden salary values');
  console.log('PASS direct salary-column requests are denied for Job Seeker and Employer');
  console.log('PASS applicant and employer retain authorized access to existing application data');
  console.log('PASS worker and Employer assignment history remains readable without salary fields');
  console.log('PASS Employer retains own full salary through company-scoped RPC');
  console.log('PASS Employer cannot obtain another company’s job salary');
  console.log('PASS anonymous access does not return job salary rows');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(error instanceof TestFailure ? error.message :
      'Test could not complete; inspect only the synthetic isolated project configuration.');
    process.exitCode = 1;
  });
}
