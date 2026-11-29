// Isolated Supabase Cloud project only. Uses synthetic accounts and jobs.
// The unrestricted application submission intentionally creates one synthetic
// application, history entry and employer notification. It does not clean them
// up; inspect/remove fixtures only in the disposable project after testing.
// Never use production credentials, users, jobs or application records.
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
const jwt = (token) => {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) throw new Error();
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    throw new TestFailure('A provided synthetic access token is invalid.');
  }
};
const expect = (ok, message) => { if (!ok) throw new TestFailure(message); };

async function main() {
  expect(required('JOBMATE_ISOLATED_TEST') === 'YES_DISPOSABLE_PROJECT',
    'Set the disposable-project sentinel before running this harness.');
  const ref = required('TEST_SUPABASE_PROJECT_REF');
  expect(/^[a-z0-9]+$/.test(ref), 'Invalid test project reference.');
  const origin = new URL(required('TEST_SUPABASE_URL'));
  expect(origin.protocol === 'https:' && origin.hostname === `${ref}.supabase.co` &&
    !origin.port && origin.pathname === '/' && !origin.search && !origin.hash,
  'The URL must be the exact HTTPS URL for the isolated project reference.');
  const apiKey = required('TEST_SUPABASE_PUBLISHABLE_KEY');
  if (!apiKey.startsWith('sb_publishable_')) {
    expect(jwt(apiKey).role === 'anon', 'Use only a publishable or legacy anon key.');
  }

  const seeker = {
    id: uuid('TEST_SEEKER_ID'),
    token: required('TEST_SEEKER_JWT'),
  };
  const employer = {
    id: uuid('TEST_EMPLOYER_ID'),
    token: required('TEST_EMPLOYER_JWT'),
  };
  const restrictedJobId = uuid('TEST_RESTRICTED_JOB_ID');
  const normalJobId = uuid('TEST_NORMAL_JOB_ID');
  const existingApplicationId = uuid('TEST_EXISTING_APPLICATION_ID');
  const hiddenSalaryJobId = uuid('TEST_HIDDEN_SALARY_JOB_ID');
  expect(seeker.id !== employer.id && restrictedJobId !== normalJobId,
    'Use distinct synthetic actors and jobs.');

  for (const actor of [seeker, employer]) {
    actor.claims = jwt(actor.token);
    expect(actor.claims.sub === actor.id && actor.claims.role === 'authenticated' &&
      actor.claims.iss === `${origin.origin}/auth/v1` &&
      Number.isFinite(actor.claims.exp) && actor.claims.exp * 1000 > Date.now(),
    'A JWT does not match its synthetic actor or isolated project.');
  }

  async function request(actor, method, path, body, extraHeaders = {}) {
    const response = await fetch(`${origin.origin}${path}`, {
      method,
      redirect: 'error',
      headers: {
        apikey: apiKey,
        Authorization: `Bearer ${actor.token}`,
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }),
        ...extraHeaders,
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    });
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { /* retain status only */ }
    return { status: response.status, data };
  }
  const rpc = (actor, name, args = {}) =>
    request(actor, 'POST', `/rest/v1/rpc/${name}`, args);
  const denied = (result) => result.status === 401 || result.status === 403 ||
    (result.status >= 200 && result.status < 300 && Array.isArray(result.data) && result.data.length === 0);
  const checkAuth = async (actor) => {
    const result = await request(actor, 'GET', '/auth/v1/user');
    expect(result.status === 200 && result.data?.id === actor.id &&
      typeof result.data.email === 'string' && result.data.email.toLowerCase().endsWith('@example.invalid'),
    'Synthetic Auth session validation failed.');
  };

  await checkAuth(seeker);
  await checkAuth(employer);

  const listed = await rpc(seeker, 'list_published_jobs');
  expect(listed.status === 200 && Array.isArray(listed.data),
    'list_published_jobs did not return a successful row list.');
  expect(!listed.data.some((row) => row.job_id === restrictedJobId),
    'A restricted job was returned in the public listing.');
  const normal = listed.data.find((row) => row.job_id === normalJobId);
  expect(normal != null, 'An unrestricted published job disappeared from the listing.');
  const hiddenSalaryRow = listed.data.find((row) => row.job_id === hiddenSalaryJobId);
  expect(hiddenSalaryRow?.salary_visible === false,
    'The hidden-salary listing fixture must be a visible published job with salary_visible=false.');
  for (const row of listed.data) {
    if (row.salary_visible === false) {
      expect(row.salary_min == null && row.salary_max == null && row.salary_period == null,
        'The public RPC returned hidden salary values.');
    }
  }

  const ownBefore = await rpc(seeker, 'list_my_job_applications');
  expect(ownBefore.status === 200 && Array.isArray(ownBefore.data) &&
    ownBefore.data.some((row) => row.application_id === existingApplicationId &&
      row.job_id === restrictedJobId),
  'The existing synthetic application on the restricted job is not readable by its applicant.');
  expect(!ownBefore.data.some((row) => row.job_id === normalJobId),
    'Use a fresh synthetic seeker with no existing application for the normal test job.');
  const existingHistory = await rpc(seeker, 'list_application_history', {
    p_application_id: existingApplicationId,
  });
  expect(existingHistory.status === 200 && Array.isArray(existingHistory.data) && existingHistory.data.length > 0,
    'The applicant lost access to existing application history.');
  const existingEmployerRows = await rpc(employer, 'list_job_applicants', {
    p_job_id: restrictedJobId,
  });
  expect(existingEmployerRows.status === 200 && Array.isArray(existingEmployerRows.data) &&
    existingEmployerRows.data.some((row) => row.application_id === existingApplicationId),
  'The employer lost access to historical applicants for a restricted posting.');

  const deniedRestricted = await rpc(seeker, 'submit_job_application', {
    p_job_id: restrictedJobId,
    p_resume_id: null,
    p_cover_note: null,
  });
  expect(deniedRestricted.status >= 400 && deniedRestricted.status < 500 &&
    /restricted/i.test(deniedRestricted.data?.message ?? ''),
  'The server did not reject a new application to the restricted job.');

  const employerSubmission = await rpc(employer, 'submit_job_application', {
    p_job_id: normalJobId,
    p_resume_id: null,
    p_cover_note: null,
  });
  expect(employerSubmission.status >= 400 && employerSubmission.status < 500 &&
    /active Job Seeker/i.test(employerSubmission.data?.message ?? ''),
  'The application RPC accepted an authenticated non-Job-Seeker actor.');

  const hiddenSalaryVisibleRow = await request(seeker, 'GET',
    `/rest/v1/job_postings?job_id=eq.${hiddenSalaryJobId}&select=job_id,salary_visible`);
  expect(hiddenSalaryVisibleRow.status === 200 && Array.isArray(hiddenSalaryVisibleRow.data) &&
    hiddenSalaryVisibleRow.data.length === 1 &&
    hiddenSalaryVisibleRow.data[0].job_id === hiddenSalaryJobId &&
    hiddenSalaryVisibleRow.data[0].salary_visible === false,
  'The hidden-salary fixture must be readable through the existing job_postings row policy.');
  const hiddenSalary = await request(seeker, 'GET',
    `/rest/v1/job_postings?job_id=eq.${hiddenSalaryJobId}&select=job_id,salary_min,salary_max,salary_period`);
  const columnPermissionDenied = hiddenSalary.status === 400 && hiddenSalary.data?.code === '42501';
  const salaryValuesMasked = hiddenSalary.status === 200 && Array.isArray(hiddenSalary.data) &&
    hiddenSalary.data.length === 1 && hiddenSalary.data[0].job_id === hiddenSalaryJobId &&
    hiddenSalary.data[0].salary_min == null && hiddenSalary.data[0].salary_max == null &&
    hiddenSalary.data[0].salary_period == null;
  expect(hiddenSalary.status === 401 || hiddenSalary.status === 403 ||
    columnPermissionDenied || salaryValuesMasked,
  'Direct job_postings SELECT exposed a hidden salary. This is a known release blocker until the base-table grants/projection are fixed.');

  const notificationsBefore = await rpc(employer, 'list_my_notifications', {
    p_limit: 50,
    p_offset: 0,
  });
  expect(notificationsBefore.status === 200 && Array.isArray(notificationsBefore.data),
    'Could not capture the employer notification baseline.');
  const previousNotificationIds = new Set(
    notificationsBefore.data.map((row) => row.notification_id).filter((id) => typeof id === 'string'),
  );

  const created = await rpc(seeker, 'submit_job_application', {
    p_job_id: normalJobId,
    p_resume_id: null,
    p_cover_note: 'Synthetic unrestricted integration regression.',
  });
  expect(created.status === 200 && typeof created.data === 'string' &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(created.data),
  'Unrestricted application submission failed or returned no application UUID.');
  const newApplicationId = created.data;

  const ownAfter = await rpc(seeker, 'list_my_job_applications');
  expect(ownAfter.status === 200 && Array.isArray(ownAfter.data) &&
    ownAfter.data.some((row) => row.application_id === newApplicationId && row.status === 'submitted'),
  'The applicant cannot read the new application through the existing RPC.');
  const newHistory = await rpc(seeker, 'list_application_history', {
    p_application_id: newApplicationId,
  });
  expect(newHistory.status === 200 && Array.isArray(newHistory.data) &&
    newHistory.data.some((row) => row.new_status === 'submitted'),
  'The initial application history event was not recorded or readable.');

  for (const table of ['job_applications', 'application_status_history']) {
    const idColumn = table === 'job_applications' ? 'application_id' : 'application_id';
    const direct = await request(seeker, 'GET',
      `/rest/v1/${table}?${idColumn}=eq.${newApplicationId}&select=application_id`);
    expect(denied(direct), `Direct authenticated SELECT unexpectedly accessed ${table}.`);
  }

  const employerRows = await rpc(employer, 'list_job_applicants', { p_job_id: normalJobId });
  expect(employerRows.status === 200 && Array.isArray(employerRows.data) &&
    employerRows.data.some((row) => row.application_id === newApplicationId),
  'Employer applicant access failed for an unrestricted job.');
  const notificationRows = await rpc(employer, 'list_my_notifications', {
    p_limit: 50,
    p_offset: 0,
  });
  expect(notificationRows.status === 200 && Array.isArray(notificationRows.data) &&
    notificationRows.data.some((row) => row.notification_type === 'application_received' &&
      row.title === 'New Job Application' &&
      typeof row.notification_id === 'string' && !previousNotificationIds.has(row.notification_id) &&
      typeof row.message === 'string' && row.message.includes(normal.title)),
  'The normal application notification was not delivered to the employer.');

  console.log('PASS listing excludes restricted jobs and masks hidden salary in its RPC projection');
  console.log('PASS existing applicant/employer history remains available for the restricted job');
  console.log('PASS restricted application is rejected; normal application workflow remains available');
  console.log('PASS direct application-table reads remain denied');
  console.log('Review the isolated project for the synthetic application and notification created by this test.');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(error instanceof TestFailure ? error.message : 'Test could not complete; inspect only the isolated project configuration.');
    process.exitCode = 1;
  });
}
