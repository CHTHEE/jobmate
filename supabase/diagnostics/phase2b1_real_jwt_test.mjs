// ISOLATED CLOUD TEST PROJECT ONLY. See phase2b1_release_review.md.
// Uses two real, synthetic users' JWTs obtained BEFORE suspension. Never pass
// a service-role key. No token, signed URL, response body or user ID is logged.
// A failed authorization check can mutate/create SYNTHETIC test records or an
// object if the application is vulnerable. Inspect and clean the disposable
// test project manually; this script does not delete anything or reactivate.
import { randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline/promises';
import { stdin, stdout } from 'node:process';
import { pathToFileURL } from 'node:url';

class TestFailure extends Error {}
export const required = (name) => {
  const value = process.env[name]?.trim();
  if (!value) throw new TestFailure(`Missing ${name}.`);
  return value;
};
const requireUuid = (name) => {
  const value = required(name);
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value)) {
    throw new TestFailure(`Invalid ${name}.`);
  }
  return value.toLowerCase();
};
const jwtPayload = (token) => {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) throw new Error();
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    throw new TestFailure('A provided token has an invalid JWT format.');
  }
};
const expect = (condition, message) => {
  if (!condition) throw new TestFailure(message);
};
let activeInput;

export const storageDenied = (r) => [403, 404].includes(r.status) ||
  (r.status === 400 && (['403', '404'].includes(String(r.data?.statusCode)) ||
    ['Unauthorized', 'AccessDenied', 'not_found'].includes(r.data?.error)));

export const directMutationDenied = (r) => [401, 403].includes(r.status) ||
  (r.status >= 200 && r.status < 300 && Array.isArray(r.data) && r.data.length === 0);

async function main() {
  expect(required('JOBMATE_ISOLATED_TEST') === 'YES_DISPOSABLE_PROJECT',
    'Set JOBMATE_ISOLATED_TEST for a disposable test project.');
  const ref = required('TEST_SUPABASE_PROJECT_REF');
  expect(/^[a-z0-9]+$/.test(ref), 'Invalid test project reference.');
  const origin = new URL(required('TEST_SUPABASE_URL'));
  expect(origin.protocol === 'https:' && origin.hostname === `${ref}.supabase.co` &&
    !origin.port && origin.pathname === '/' && !origin.search && !origin.hash,
  'The test URL must be the exact HTTPS Supabase project URL for the test reference.');
  const apiKey = required('TEST_SUPABASE_PUBLISHABLE_KEY');
  if (!apiKey.startsWith('sb_publishable_')) {
    expect(jwtPayload(apiKey).role === 'anon', 'Use only a publishable or legacy anon key.');
  }

  const seeker = { id: requireUuid('TEST_SEEKER_ID'), token: required('TEST_SEEKER_JWT') };
  const employer = { id: requireUuid('TEST_EMPLOYER_ID'), token: required('TEST_EMPLOYER_JWT') };
  const companyId = requireUuid('TEST_COMPANY_ID');
  const jobId = requireUuid('TEST_JOB_ID');
  const applicationId = requireUuid('TEST_OFFER_APPLICATION_ID');
  const assignmentId = requireUuid('TEST_OWN_ASSIGNMENT_ID');
  const otherAssignmentId = requireUuid('TEST_OTHER_ASSIGNMENT_ID');
  const resumePath = required('TEST_RESUME_PATH');
  expect(seeker.id !== employer.id && assignmentId !== otherAssignmentId,
    'Use distinct synthetic identities and assignments.');
  const resumeParts = resumePath.split('/');
  expect(resumeParts.length === 3 && resumeParts[0] === seeker.id &&
    /^[0-9a-f-]{36}$/i.test(resumeParts[1]) && resumeParts[2] === 'document.pdf',
  'The test resume path must be the synthetic seeker ID, resume UUID and document.pdf.');
  for (const actor of [seeker, employer]) {
    actor.claims = jwtPayload(actor.token);
    expect(actor.claims.sub === actor.id && actor.claims.role === 'authenticated' &&
      actor.claims.iss === `${origin.origin}/auth/v1` &&
      Number.isFinite(actor.claims.iat) && Number.isFinite(actor.claims.exp),
    'A test JWT does not match the expected project, role or synthetic user.');
    expect(actor.claims.exp * 1000 > Date.now() + 15000,
      'Both pre-suspension JWTs must still be valid.');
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
    if (response.ok && path.startsWith('/storage/v1/object/authenticated/')) {
      await response.body?.cancel();
      return { status: response.status, data: null };
    }
    const text = await response.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { /* not JSON */ }
    return { status: response.status, data };
  }
  const rpc = (actor, name, args = {}) => request(actor, 'POST', `/rest/v1/rpc/${name}`, args);
  const profile = (actor) => request(actor, 'GET',
    `/rest/v1/users?user_id=eq.${actor.id}&select=user_id,role,status`);
  const storagePath = resumeParts.map(encodeURIComponent).join('/');
  const signedUrl = (actor) => request(actor, 'POST',
    `/storage/v1/object/sign/jobmate-resumes/${storagePath}`, { expiresIn: 600 });
  const verifyAuth = async (actor) => {
    const result = await request(actor, 'GET', '/auth/v1/user');
    expect(result.status === 200 && result.data?.id === actor.id &&
      typeof result.data.email === 'string' && result.data.email.toLowerCase().endsWith('@example.invalid'),
    'Auth validation failed or an account does not use the synthetic test domain.');
  };
  const expectProfile = async (actor, role, status) => {
    const result = await profile(actor);
    expect(result.status === 200 && Array.isArray(result.data) && result.data.length === 1 &&
      result.data[0].user_id === actor.id && result.data[0].role === role && result.data[0].status === status,
    `Expected the synthetic ${role} profile to have status ${status}.`);
  };

  // Baseline proves that the project accepted both JWTs before suspension,
  // that the supplied fixtures are relevant, and that the PDF exists.
  await verifyAuth(seeker);
  await verifyAuth(employer);
  await expectProfile(seeker, 'job_seeker', 'active');
  await expectProfile(employer, 'employer', 'active');
  const applications = await rpc(seeker, 'list_my_job_applications');
  expect(applications.status === 200 && Array.isArray(applications.data) &&
    applications.data.some((a) => a.application_id === applicationId && a.job_id === jobId && a.status === 'offered'),
  'The synthetic offered application fixture is unavailable.');
  const company = await request(employer, 'GET',
    `/rest/v1/companies?company_id=eq.${companyId}&select=company_id,created_by,verification_status`);
  expect(company.status === 200 && Array.isArray(company.data) && company.data.length === 1 &&
    company.data[0].created_by === employer.id && company.data[0].verification_status === 'verified',
  'The test Company must be verified and created by the synthetic employer.');
  const jobs = await rpc(employer, 'list_employer_job_postings', { p_company_id: companyId });
  const job = Array.isArray(jobs.data) ? jobs.data.find((j) => j.job_id === jobId) : null;
  expect(jobs.status === 200 && job?.created_by === employer.id &&
    job?.company_id === companyId && job?.status === 'published' && job?.salary_visible === false &&
    (job.salary_min != null || job.salary_max != null),
  'The synthetic published job must have a non-null hidden salary.');
  const assignments = await rpc(seeker, 'list_my_work_assignments');
  expect(assignments.status === 200 && Array.isArray(assignments.data) &&
    assignments.data.length <= 100 &&
    assignments.data.some((a) => a.assignment_id === assignmentId) &&
    !assignments.data.some((a) => a.assignment_id === otherAssignmentId),
  'The synthetic assignment fixtures are not scoped as expected.');
  const companyAssignments = await rpc(employer, 'list_company_work_assignments', { p_company_id: companyId });
  expect(companyAssignments.status === 200 && Array.isArray(companyAssignments.data) &&
    companyAssignments.data.some((a) => a.assignment_id === assignmentId && a.worker_id === seeker.id) &&
    companyAssignments.data.some((a) => a.assignment_id === otherAssignmentId && a.worker_id !== seeker.id),
  'The other synthetic assignment must belong to a different worker in the test company.');
  const expectedAssignmentIds = new Set(assignments.data.map((a) => a.assignment_id));
  const baselineSign = await signedUrl(seeker);
  expect(baselineSign.status >= 200 && baselineSign.status < 300 &&
    typeof (baselineSign.data?.signedURL ?? baselineSign.data?.signedUrl) === 'string',
  'The synthetic resume must exist and be signable before suspension.');
  console.log('Baseline passed. Suspend both synthetic accounts in the test project using an authorized Admin.');
  const input = createInterface({ input: stdin, output: stdout });
  activeInput = input;
  await input.question('After both suspensions commit, press Enter to test the SAME access tokens. ');
  await verifyAuth(seeker);
  await verifyAuth(employer);
  await expectProfile(seeker, 'job_seeker', 'suspended');
  await expectProfile(employer, 'employer', 'suspended');
  for (const actor of [seeker, employer]) {
    const result = await rpc(actor, 'get_my_account_restriction');
    const changedAt = Date.parse(result.data?.performed_at);
    expect(result.status === 200 && typeof result.data?.reason === 'string' &&
      Number.isFinite(changedAt) && actor.claims.iat * 1000 < changedAt,
    'Could not verify this token was issued before the recorded suspension.');
  }

  let failures = 0;
  async function check(name, fn) {
    try {
      await fn();
      console.log(`PASS ${name}`);
    } catch (error) {
      failures++;
      console.log(`FAIL ${name}: ${error instanceof TestFailure ? error.message : 'request failed'}`);
    }
  }
  const deniedMessage = async (actor, name, args, message) => {
    const r = await rpc(actor, name, args);
    expect(r.status >= 400 && r.status < 500 && r.data?.message === message,
      'Expected a server authorization denial while the JWT remains valid.');
  };
  await check('new application denied', () => deniedMessage(seeker, 'submit_job_application',
    { p_job_id: jobId, p_resume_id: null, p_cover_note: null }, 'An active Job Seeker account is required.'));
  await check('offer acceptance denied', () => deniedMessage(seeker, 'respond_to_job_application',
    { p_application_id: applicationId, p_action: 'accept_offer' }, 'You are not authorized to manage this application.'));
  await check('new posting denied', () => deniedMessage(employer, 'save_employer_job_posting',
    { p_company_id: companyId, p_values: { title: 'Synthetic test', employment_type: 'part_time', work_arrangement: 'remote' }, p_job_id: null, p_expected_status: 'draft' },
    'Not authorized to manage this company.'));
  await check('posting close denied', () => deniedMessage(employer, 'close_employer_job_posting',
    { p_company_id: companyId, p_job_id: jobId }, 'You are not authorized to manage this company.'));
  await check('company jobs helper denies suspended employer', async () => {
    const r = await rpc(employer, 'can_manage_company_jobs', { p_company_id: companyId });
    expect(r.status === 200 && r.data === false, 'Expected the helper to return false.');
  });
  await check('direct application update denied', async () => {
    const r = await request(seeker, 'PATCH',
      `/rest/v1/job_applications?application_id=eq.${applicationId}&select=application_id,status`,
      { status: 'hired' }, { Prefer: 'return=representation' });
    expect(directMutationDenied(r),
    'Direct update was not denied or filtered; inspect the synthetic fixture.');
  });
  await check('direct posting update denied', async () => {
    const r = await request(employer, 'PATCH',
      `/rest/v1/job_postings?job_id=eq.${jobId}&select=job_id,title`,
      { title: 'Synthetic unauthorized update' }, { Prefer: 'return=representation' });
    expect(directMutationDenied(r),
    'Direct update was not denied or filtered; inspect the synthetic fixture.');
  });
  await check('new resume signed URL denied', async () => {
    const r = await signedUrl(seeker);
    expect(storageDenied(r), 'Expected Storage authorization denial.');
  });
  await check('authenticated resume download denied', async () => {
    const r = await request(seeker, 'GET', `/storage/v1/object/authenticated/jobmate-resumes/${storagePath}`);
    expect(storageDenied(r),
      'Expected Storage denial; inspect RLS and any previously cached response.');
  });
  await check('resume upload denied', async () => {
    const path = `${seeker.id}/${randomUUID()}/document.pdf`;
    const response = await fetch(`${origin.origin}/storage/v1/object/jobmate-resumes/${path}`, {
      method: 'POST', redirect: 'error',
      headers: { apikey: apiKey, Authorization: `Bearer ${seeker.token}`, 'Content-Type': 'application/pdf' },
      body: '%PDF-1.4\n% synthetic test only\n%%EOF\n',
    });
    const responseText = await response.text();
    let data = null;
    try { data = responseText ? JSON.parse(responseText) : null; } catch { /* not JSON */ }
    expect(storageDenied({ status: response.status, data }),
      'Upload was not denied; inspect the synthetic test bucket.');
  });
  await check('own assignment history only', async () => {
    const r = await rpc(seeker, 'list_my_suspended_assignment_history', { p_limit: 101, p_offset: 0 });
    expect(r.status === 200 && Array.isArray(r.data) &&
      r.data.length === expectedAssignmentIds.size &&
      r.data.every((a) => expectedAssignmentIds.has(a.assignment_id)) &&
      r.data.some((a) => a.assignment_id === assignmentId) &&
      !r.data.some((a) => a.assignment_id === otherAssignmentId),
    'Expected only the suspended worker’s own assignment history.');
  });
  await check('unregistered evidence path is not authorized', async () => {
    const path = `${assignmentId}/synthetic-unregistered-${randomUUID()}.pdf`;
    const r = await rpc(seeker, 'can_read_work_evidence_file', { p_storage_path: path });
    expect(r.status === 200 && r.data === false,
      'The worker Storage authorization helper accepts an unregistered evidence path.');
  });
  await check('hidden salary is not exposed by direct SELECT', async () => {
    const r = await request(seeker, 'GET',
      `/rest/v1/job_postings?job_id=eq.${jobId}&select=salary_visible,salary_min,salary_max`);
    const denied = [401, 403].includes(r.status) ||
      (r.status === 200 && Array.isArray(r.data) && (r.data.length === 0 ||
        r.data.every((j) => j.salary_min == null && j.salary_max == null)));
    expect(denied, 'A hidden synthetic salary is visible through direct table SELECT.');
  });
  await verifyAuth(seeker);
  await verifyAuth(employer);
  console.log('Unexpired JWT checks finished. Manually inspect synthetic fixture state and the test bucket.');
  const expiry = Math.max(seeker.claims.exp, employer.claims.exp);
  console.log(`Both access tokens expire by ${new Date(expiry * 1000).toISOString()}. Do not refresh them.`);
  await input.question('After that time, press Enter to test the SAME expired access tokens. ');
  input.close();
  expect(Date.now() > expiry * 1000 + 1000, 'The test tokens have not both expired yet.');
  await check('expired seeker JWT rejected', async () => {
    const r = await request(seeker, 'GET', '/auth/v1/user');
    expect(r.status === 401, 'Expected expired-token authentication failure.');
  });
  await check('expired employer JWT rejected', async () => {
    const r = await request(employer, 'GET', '/auth/v1/user');
    expect(r.status === 401, 'Expected expired-token authentication failure.');
  });
  if (failures) throw new TestFailure(`${failures} check(s) failed; see the labels above.`);
  console.log('All real-token checks passed in the isolated project.');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    activeInput?.close();
    console.error(error instanceof TestFailure ? error.message : 'Test could not complete; check the isolated project and inputs.');
    process.exitCode = 1;
  });
}
