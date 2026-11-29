// MUTATING synthetic-fixture integration harness. Run only in a disposable
// isolated Supabase project. It toggles a synthetic restriction, closes two
// synthetic jobs, and transitions synthetic applications. It leaves resulting
// status, history, notification, reservation, and closed-job records intact.
// Never print or pass service-role credentials. Uses only publishable/anon key
// plus authenticated synthetic-user JWTs.

class TestFailure extends Error {}
const need = (n) => { const v=process.env[n]?.trim(); if (!v) throw new TestFailure(`Missing ${n}.`); return v; };
const id = (n) => { const v=need(n); if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)) throw new TestFailure(`Invalid ${n}.`); return v.toLowerCase(); };
const claims = (token) => { try { return JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8')); } catch { throw new TestFailure('A synthetic JWT is invalid.'); } };
const ok = (x,m) => { if (!x) throw new TestFailure(m); };
const hasId = (rows, value) => Array.isArray(rows) && rows.some((r)=>r.job_id===value);

async function main() {
  ok(need('JOBMATE_TEST_TARGET')==='YES_DISPOSABLE_PROJECT', 'This mutating harness runs only on a disposable project.');
  const ref=need('TEST_SUPABASE_PROJECT_REF');
  ok(/^[a-z0-9]+$/.test(ref), 'Invalid project reference.');
  const origin=new URL(need('TEST_SUPABASE_URL'));
  ok(origin.protocol==='https:' && origin.hostname===`${ref}.supabase.co` && !origin.port && origin.pathname==='/' && !origin.search && !origin.hash,
    'The URL must match the explicitly selected disposable project.');
  const key=need('TEST_SUPABASE_PUBLISHABLE_KEY');
  if (!key.startsWith('sb_publishable_')) ok(claims(key).role==='anon','Use only a publishable or legacy anon key.');
  const admin={id:id('TEST_ADMIN_ID'),token:need('TEST_ADMIN_JWT')};
  const employer={id:id('TEST_EMPLOYER_ID'),token:need('TEST_EMPLOYER_JWT')};
  const seeker={id:id('TEST_SEEKER_ID'),token:need('TEST_SEEKER_JWT')};
  const company=id('TEST_RESTRICTED_COMPANY_ID');
  const otherCompany=id('TEST_OTHER_COMPANY_ID');
  const listingJob=id('TEST_RESTRICTED_LIST_JOB_ID');
  const directCloseJob=id('TEST_RESTRICTED_DIRECT_CLOSE_JOB_ID');
  const rpcCloseJob=id('TEST_RESTRICTED_RPC_CLOSE_JOB_ID');
  const editJob=id('TEST_RESTRICTED_EDIT_JOB_ID');
  const applyJob=id('TEST_RESTRICTED_OPEN_APPLICATION_JOB_ID');
  const normalJob=id('TEST_UNRESTRICTED_JOB_ID');
  const normalHiddenSalaryJob=id('TEST_UNRESTRICTED_HIDDEN_SALARY_JOB_ID');
  const hiredApplication=id('TEST_RESTRICTED_HIRED_APPLICATION_ID');
  const submittedProgressApplication=id('TEST_RESTRICTED_SUBMITTED_PROGRESS_APPLICATION_ID');
  const submittedRejectApplication=id('TEST_RESTRICTED_SUBMITTED_REJECT_APPLICATION_ID');
  const shortlistedApplication=id('TEST_RESTRICTED_SHORTLISTED_APPLICATION_ID');
  const interviewApplication=id('TEST_RESTRICTED_INTERVIEW_APPLICATION_ID');
  const offeredAcceptApplication=id('TEST_RESTRICTED_OFFERED_ACCEPT_APPLICATION_ID');
  const offeredDeclineApplication=id('TEST_RESTRICTED_OFFERED_DECLINE_APPLICATION_ID');
  const offeredWithdrawApplication=id('TEST_RESTRICTED_OFFERED_WITHDRAW_APPLICATION_ID');
  const existingAssignment=id('TEST_EXISTING_RESTRICTED_ASSIGNMENT_ID');
  const historyApplication=id('TEST_EXISTING_RESTRICTED_APPLICATION_ID');
  const historyJob=id('TEST_EXISTING_RESTRICTED_APPLICATION_JOB_ID');
  ok(new Set([admin.id,employer.id,seeker.id]).size===3,'Synthetic actors must be distinct.');
  ok(company!==otherCompany,'Restricted and comparison Companies must differ.');
  for (const [actor,label] of [[admin,'Admin'],[employer,'Employer'],[seeker,'Seeker']]) {
    const c=claims(actor.token);
    ok(c.sub===actor.id && c.role==='authenticated' && c.iss===`${origin.origin}/auth/v1` && Number(c.exp)*1000>Date.now(),`${label} JWT is invalid or belongs to another project.`);
  }

  async function request(actor,method,path,body,prefer) {
    const response=await fetch(`${origin.origin}${path}`,{
      method,redirect:'error',headers:{apikey:key,...(actor?{Authorization:`Bearer ${actor.token}`} : {}),
        ...(body===undefined?{}:{'Content-Type':'application/json'}),...(prefer?{Prefer:prefer}:{})},
      ...(body===undefined?{}:{body:JSON.stringify(body)}),
    });
    const raw=await response.text(); let data=null;
    try { data=raw?JSON.parse(raw):null; } catch { /* status is sufficient */ }
    return {status:response.status,data};
  }
  const rpc=(actor,name,args={})=>request(actor,'POST',`/rest/v1/rpc/${name}`,args);
  const rest=(actor,method,path,body,prefer='return=representation')=>request(actor,method,`/rest/v1/${path}`,body,prefer);
  const deny=async (r,label)=>ok(r.status>=400,`${label} unexpectedly succeeded (HTTP ${r.status}).`);
  const pass=(label)=>process.stdout.write(`PASS ${label}\n`);

  for (const actor of [admin,employer,seeker]) {
    const r=await request(actor,'GET','/auth/v1/user');
    ok(r.status===200 && r.data?.id===actor.id && String(r.data.email||'').toLowerCase().endsWith('@example.invalid'),'Synthetic Auth validation failed.');
  }
  const employerAuth=await rpc(employer,'can_manage_company_jobs',{p_company_id:company});
  ok(employerAuth.status===200 && employerAuth.data===true,'Employer fixture must pass the existing company authorization before restriction.');
  const directory=await rpc(admin,'list_managed_companies',{p_limit:101,p_offset:0});
  ok(directory.status===200 && Array.isArray(directory.data) && directory.data.some((r)=>r.company_id===company && r.restriction_status==='active'),
    'Synthetic Company must be active before this test; refusing to change an unexpected starting state.');
  ok(directory.data.some((r)=>r.company_id===otherCompany && r.restriction_status==='active'),
    'Comparison Company must exist and be active for the cross-company update test.');
  const ownership=await rpc(employer,'list_employer_job_postings',{p_company_id:company});
  ok(ownership.status===200 && Array.isArray(ownership.data) && hasId(ownership.data,listingJob),'Employer must see its own job before restriction.');
  const initialListing=await rpc(seeker,'list_published_jobs');
  ok(initialListing.status===200 && hasId(initialListing.data,normalJob) && hasId(initialListing.data,normalHiddenSalaryJob),
    'Normal visible/hidden-salary Job fixtures must appear in the original listing.');
  const initiallyHidden=initialListing.data.find((r)=>r.job_id===normalHiddenSalaryJob);
  ok(initiallyHidden.salary_visible===false && initiallyHidden.salary_min==null && initiallyHidden.salary_max==null && initiallyHidden.salary_period==null,
    'Listing RPC exposed a hidden salary before the restriction test.');

  const start=new Date(Date.now()+45*86400000); start.setMilliseconds(0);
  const end=new Date(start.getTime()+8*3600000);
  const schedule={p_application_id:hiredApplication,p_scheduled_start:start.toISOString(),p_scheduled_end:end.toISOString(),p_workplace_location:'Synthetic Phase 3D location'};
  const reserve=await rpc(employer,'reserve_work_assignment_request',schedule);
  ok(reserve.status===200 && typeof reserve.data==='string','Fixture reservation failed before restriction.');
  const requestId=reserve.data;

  let restrictionAttempted=false;
  try {
    restrictionAttempted=true;
    const r=await rpc(admin,'set_company_restriction',{p_company_id:company,p_action:'restrict',p_reason:'Synthetic Phase 3D integration test.'});
    ok(r.status===200,'Admin could not restrict the synthetic Company.');
    pass('Admin restriction RPC');

    const listing=await rpc(seeker,'list_published_jobs');
    ok(listing.status===200 && Array.isArray(listing.data) && !hasId(listing.data,listingJob) && hasId(listing.data,normalJob)
      && hasId(listing.data,normalHiddenSalaryJob),'Public listing did not hide only restricted-company jobs.');
    const stillHidden=listing.data.find((r)=>r.job_id===normalHiddenSalaryJob);
    ok(stillHidden.salary_visible===false && stillHidden.salary_min==null && stillHidden.salary_max==null && stillHidden.salary_period==null,
      'Company restriction filtering changed hidden-salary masking.');
    pass('Public listing filter and normal job visibility');

    const seekerDirect=await rest(seeker,'GET',`job_postings?job_id=eq.${listingJob}&select=job_id,title,status`);
    ok(seekerDirect.status===200 && Array.isArray(seekerDirect.data) && seekerDirect.data.length===0,'Restricted Job remained directly visible to the Job Seeker.');
    const employerDirect=await rest(employer,'GET',`job_postings?job_id=eq.${listingJob}&select=job_id,title,status`);
    ok(employerDirect.status===200 && Array.isArray(employerDirect.data) && employerDirect.data.length===1,'Employer lost authorized read access to its own restricted Job.');
    pass('Direct REST read visibility');

    const draft={company_id:company,created_by:employer.id,title:'PHASE3D forbidden direct insert',employment_type:'full_time',work_arrangement:'remote',status:'draft'};
    await deny(await rest(employer,'POST','job_postings',draft,'return=representation'),'Direct Job INSERT');
    await deny(await rest(employer,'PATCH',`job_postings?job_id=eq.${editJob}`,{title:'PHASE3D forbidden edit'}),'Direct Job UPDATE');
    await deny(await rest(employer,'PATCH',`job_postings?job_id=eq.${editJob}`,{status:'closed',title:'PHASE3D forbidden combined edit'}),'Combined close and edit');
    await deny(await rest(employer,'PATCH',`job_postings?job_id=eq.${editJob}`,{company_id:otherCompany}),'Cross-company Job transfer');
    await deny(await rest(employer,'DELETE',`job_postings?job_id=eq.${editJob}`,undefined,'return=representation'),'Direct Job DELETE');
    const saveCreate=await rpc(employer,'save_employer_job_posting',{p_company_id:company,p_values:{title:'PHASE3D forbidden RPC insert',employment_type:'full_time',work_arrangement:'remote',role_overview:'Synthetic',status:'draft'},p_job_id:null,p_expected_status:'draft'});
    await deny(saveCreate,'save_employer_job_posting create');
    const saveEdit=await rpc(employer,'save_employer_job_posting',{p_company_id:company,p_values:{title:'PHASE3D forbidden RPC edit'},p_job_id:editJob,p_expected_status:'published'});
    await deny(saveEdit,'save_employer_job_posting edit');
    pass('Restricted creation, publishing/edit, and deletion denials');

    const directClose=await rest(employer,'PATCH',`job_postings?job_id=eq.${directCloseJob}`,{status:'closed'});
    ok(directClose.status>=200 && directClose.status<300,'Status-only direct REST close should be allowed.');
    const rpcClose=await rpc(employer,'close_employer_job_posting',{p_company_id:company,p_job_id:rpcCloseJob});
    ok(rpcClose.status===200,'Authorized close RPC should remain available.');
    pass('Status-only close remains available');

    await deny(await rpc(seeker,'submit_job_application',{p_job_id:applyJob,p_resume_id:null,p_cover_note:'Synthetic blocked application'}),'Restricted application RPC');
    for (const [application,status] of [[submittedProgressApplication,'shortlisted'],[shortlistedApplication,'interview'],[interviewApplication,'offered']]) {
      await deny(await rpc(employer,'update_job_application_status',{p_application_id:application,p_new_status:status,p_note:'Synthetic blocked progression'}),`Restricted employer transition to ${status}`);
    }
    const rejected=await rpc(employer,'update_job_application_status',{p_application_id:submittedRejectApplication,p_new_status:'rejected',p_note:'Synthetic permitted rejection'});
    ok(rejected.status>=200 && rejected.status<300,'Restricted company could not reject an existing application.');
    await deny(await rest(employer,'PATCH',`job_applications?application_id=eq.${submittedProgressApplication}`,{status:'shortlisted'}),'Direct application status UPDATE');
    await deny(await rest(seeker,'POST','job_applications',{job_id:applyJob,applicant_id:seeker.id,status:'submitted'}),'Direct application INSERT');
    for (const [application,action,expected] of [
      [offeredAcceptApplication,'accept_offer','hired'],
      [offeredDeclineApplication,'decline_offer','declined'],
      [offeredWithdrawApplication,'withdraw','withdrawn'],
    ]) {
      const response=await rpc(seeker,'respond_to_job_application',{p_application_id:application,p_action:action});
      ok(response.status>=200 && response.status<300 && response.data===expected,`Applicant ${action} on a pre-existing offer was blocked or returned an unexpected status.`);
    }
    const seekerApps=await rpc(seeker,'list_my_job_applications');
    ok(seekerApps.status===200 && Array.isArray(seekerApps.data)
      && seekerApps.data.some((a)=>a.application_id===offeredAcceptApplication && a.status==='hired')
      && seekerApps.data.some((a)=>a.application_id===offeredDeclineApplication && a.status==='declined')
      && seekerApps.data.some((a)=>a.application_id===offeredWithdrawApplication && a.status==='withdrawn'),
      'Applicant offer responses were not persisted to their expected statuses.');
    pass('Restricted recruitment progression denied; rejection and existing offer responses retained');
    const appHistory=await rpc(seeker,'list_my_job_applications');
    ok(appHistory.status===200 && Array.isArray(appHistory.data) && appHistory.data.some((a)=>a.application_id===historyApplication),'Seeker lost access to historical application.');
    const employerApplicants=await rpc(employer,'list_job_applicants',{p_job_id:historyJob});
    ok(employerApplicants.status===200 && Array.isArray(employerApplicants.data) && employerApplicants.data.some((a)=>a.application_id===historyApplication),'Employer lost access to historical application.');
    pass('New application denied; historical application reads retained');

    const otherSchedule={...schedule,p_scheduled_start:new Date(start.getTime()+86400000).toISOString(),p_scheduled_end:new Date(end.getTime()+86400000).toISOString()};
    await deny(await rpc(employer,'reserve_work_assignment_request',otherSchedule),'New assignment reservation');
    await deny(await rpc(employer,'create_work_assignment_request',{p_request_id:requestId,...schedule}),'Pending request assignment creation');
    const legacy={...schedule,p_scheduled_start:new Date(start.getTime()+2*86400000).toISOString(),p_scheduled_end:new Date(end.getTime()+2*86400000).toISOString()};
    await deny(await rpc(employer,'create_work_assignment',legacy),'Legacy assignment creation');
    const assignments=await rpc(employer,'list_company_work_assignments',{p_company_id:company});
    ok(assignments.status===200 && Array.isArray(assignments.data) && assignments.data.some((a)=>a.assignment_id===existingAssignment),
      'Employer lost access to the existing assignment fixture.');
    pass('Reservation and assignment creation denied; existing assignment list retained');

    const restore=await rpc(admin,'set_company_restriction',{p_company_id:company,p_action:'restore',p_reason:'Synthetic Phase 3D restoration test.'});
    ok(restore.status===200,'Admin could not restore the synthetic Company.');
    restrictionAttempted=false;
    const restoredListing=await rpc(seeker,'list_published_jobs');
    ok(restoredListing.status===200 && hasId(restoredListing.data,listingJob),'Restored Company did not return its still-published Job to listing.');
    const restoredProgression=await rpc(employer,'update_job_application_status',{
      p_application_id:submittedProgressApplication,p_new_status:'shortlisted',p_note:'Synthetic post-restore progression check',
    });
    ok(restoredProgression.status>=200 && restoredProgression.status<300,
      'Restoring the Company did not restore valid employer application progression.');
    pass('Restore returns eligible jobs to listing');
  } finally {
    if (restrictionAttempted) {
      try { await rpc(admin,'set_company_restriction',{p_company_id:company,p_action:'restore',p_reason:'Synthetic harness cleanup restore.'}); }
      catch { /* Preserve the original failure; inspect the synthetic Company's state manually. */ }
    }
  }
  process.stdout.write('Phase 3D real-client checks completed. Synthetic application transitions, reservation, closed jobs, history, and notifications are retained.\n');
}

main().catch((e)=>{ process.stderr.write(`FAIL ${e.message}\n`); process.exitCode=1; });
