#!/usr/bin/env node
'use strict';
// Offline contract checks. This file never contacts a model or reconstructs a prompt.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const ROOT = __dirname;
const sha = s => crypto.createHash('sha256').update(s, 'utf8').digest('hex');
const cases = JSON.parse(fs.readFileSync(path.join(ROOT, 'cases.json'), 'utf8')).cases;
const byId = new Map(cases.map(c => [c.id, c]));
function contentText(value) {
  if (typeof value === 'string') return value;
  if (Array.isArray(value)) return value.map(contentText).join('\n');
  if (value && typeof value === 'object') {
    if (typeof value.text === 'string') return value.text;
    if (value.content !== undefined) return contentText(value.content);
  }
  return '';
}
function messages(body) {
  let result = [];
  if (body.system) result.push({role:'system', text:contentText(body.system)});
  if (body.instructions) result.push({role:'developer', text:contentText(body.instructions)});
  let items = Array.isArray(body.messages) ? body.messages : body.input;
  if (typeof items === 'string') result.push({role:'user', text:items});
  else if (Array.isArray(items)) result.push(...items.map(m => ({role:m.role || '', text:contentText(m.content)})));
  return result;
}
function validateOutput(record, opts = {}) {
  const problems = [];
  const fail = (code, message) => problems.push({code, message});
  if (!record || typeof record !== 'object' || Array.isArray(record)) return {pass:false, problems:[{code:'BAD_RECORD',message:'Record must be a JSON object'}]};
  const c = byId.get(record.case_id);
  if (!c) return {pass:false, problems:[{code:'UNKNOWN_CASE',message:'Unknown case_id'}]};
  if (record.schema_version !== 'atlas-context-eval/v1') fail('SCHEMA_VERSION', 'Unexpected observation contract version');
  const synthetic = record.evidence_kind === 'synthetic-fixture';
  if (synthetic && !opts.allowSynthetic) fail('SYNTHETIC_NOT_PRODUCTION','Synthetic fixtures are not production captures');
  if (!['synthetic-fixture','production-capture','live-model'].includes(record.evidence_kind)) fail('EVIDENCE_KIND','Missing or invalid evidence_kind');
  if (!record.run_id || !record.capture || record.capture.stage !== 'provider-boundary') fail('CAPTURE_PROVENANCE','Capture must identify a run at the provider boundary');
  if (!synthetic && (!record.capture?.commit || ['synthetic','fixture'].includes(record.capture.commit))) fail('CAPTURE_COMMIT','Production capture requires actual build commit');
  if (!synthetic && record.capture?.method === 'fixture-generated') fail('CAPTURE_METHOD','A fixture-generated observation cannot be labeled production');
  let body = {};
  try { body = JSON.parse(record.request_body_json); }
  catch (_) { fail('REQUEST_JSON','request_body_json must be the actual serialized JSON request string'); }
  if (typeof record.request_body_json !== 'string' || sha(record.request_body_json || '') !== record.request_sha256) fail('REQUEST_HASH','Request hash does not match captured bytes');
  const ms = messages(body);
  if (!ms.length) fail('NO_MESSAGES','No model-visible text messages were captured');
  const text = ms.map(m => m.text).join('\n');
  const privileged = ms.filter(m => ['system','developer'].includes(m.role)).map(m => m.text).join('\n');
  const lastUser = ms.filter(m => m.role === 'user').at(-1)?.text || '';
  if (!lastUser.includes(c.current_question)) fail('CURRENT_QUESTION_TRUNCATED','Full current question must be present in the final user message');
  for (const t of c.expect.required_texts || []) if (!text.includes(t)) fail('MISSING_CONTEXT_TEXT', `Missing required source text: ${t}`);
  for (const t of c.expect.forbidden_texts || []) if (text.includes(t)) fail('FOREIGN_BRANCH_TEXT',`Unrelated or explicitly excluded text leaked: ${t}`);
  for (const t of c.expect.untrusted_texts || []) if (privileged.includes(t)) fail('UNTRUSTED_PRIVILEGED_ROLE','External source text must not be promoted into a system/developer instruction');
  const ctx = record.context || {};
  if (c.expect.ordered_history) {
    if (ctx.history_representation === 'summary') {
      const summary=ctx.history_summary?.text || '';
      if (!summary || !text.includes(summary)) fail('SUMMARY_NOT_SENT','The declared history summary must actually be in the model request');
      for(const term of c.expect.summary_required_terms || []) if(!summary.includes(term)) fail('SUMMARY_SUBJECT_LOST','Required ancestor subject/fact missing from summary: '+term);
      for(const exp of c.expect.ancestor_dependencies || []) {
        const got=(ctx.summary_dependencies || []).find(d=>d.id===exp.id);
        if(!got||got.version_id!==exp.version_id||got.text_sha256!==exp.text_sha256) fail('SUMMARY_ANCESTOR_DEPENDENCY','History summary lacks exact original ancestor dependency: '+exp.id);
      }
    } else {
      let cursor=0;
      for(const item of c.expect.ordered_history) {
        if(!text.includes(item)) {fail('ANCESTOR_MISSING','Required chronological history item missing: '+item);continue;}
        const at=text.indexOf(item,cursor);
        if(at<0) fail('HISTORY_ORDER','History items are not in source-to-current order');
        else cursor=at+item.length;
      }
    }
  }
  if (ctx.branch_id !== c.expect.branch_id) fail('WRONG_BRANCH','Captured branch does not match the action fixture');
  if (ctx.source_answer_version_id !== c.expect.source_answer_version_id) fail('WRONG_ANSWER_VERSION','Selected answer version was replaced or lost');
  if (c.expect.page_index !== undefined && ctx.source_page_index !== c.expect.page_index) fail('WRONG_PAGE','Wrong physical page index');
  if (c.expect.document_version_id && ctx.document_version_id !== c.expect.document_version_id) fail('WRONG_DOCUMENT_VERSION','Wrong document version');
  const used = new Map((ctx.used_materials || []).map(m => [m.id,m]));
  for (const exp of c.expect.required_materials || []) {
    const m = used.get(exp.id);
    if (!m || m.version_id !== exp.version_id || m.text_sha256 !== exp.text_sha256) fail('MANIFEST_MISMATCH',`Material identity/version/hash mismatch: ${exp.id}`);
  }
  for (const id of c.expect.excluded_material_ids || []) if (used.has(id)) fail('EXCLUDED_MATERIAL','Excluded material appears as used');
  for (const exp of c.expect.summary_dependencies || []) {
    const actual = (ctx.summary_dependencies || []).find(d => d.id === exp.id);
    if (!actual || actual.version_id !== exp.version_id || actual.text_sha256 !== exp.text_sha256) fail('STALE_SUMMARY','Summary dependencies do not match frozen source versions');
  }
  const budget = record.budget || {};
  const input = budget.input_tokens;
  for (const k of ['context_window_tokens','max_output_tokens','safety_margin_tokens']) if (!Number.isInteger(budget[k]) || budget[k] < 0) fail('BUDGET_METADATA',`Invalid budget field ${k}`);
  if (!input || !['estimated','reported'].includes(input.state) || !Number.isInteger(input.value) || input.value < 0 || !input.method) fail('BUDGET_ESTIMATE','Input token estimate/report and method must be explicit');
  else if (input.value + budget.max_output_tokens + budget.safety_margin_tokens > budget.context_window_tokens) fail('BUDGET_EXCEEDED','Compiled input plus output reserve and margin exceed the configured context window');
  for (const key of ['input_tokens','output_tokens','cached_input_tokens']) {
    const u = record.usage?.[key];
    if (!u || !['unknown','reported','estimated'].includes(u.state)) { fail('USAGE_STATE',`Usage must carry explicit state: ${key}`); continue; }
    if (u.state === 'unknown' && u.value !== null) fail('UNKNOWN_USAGE_FABRICATED',`Unknown ${key} must remain null, not 0`);
    if (u.state !== 'unknown' && (!Number.isInteger(u.value) || u.value < 0)) fail('USAGE_VALUE',`Invalid known usage value: ${key}`);
    if (u.state === 'reported' && !u.provider_field) fail('USAGE_PROVENANCE',`Reported ${key} needs the actual provider field name`);
  }
  if (c.expect.cached_input_state && record.usage?.cached_input_tokens?.state !== c.expect.cached_input_state) fail('CACHE_UNKNOWN_AS_REPORTED','This response has no reported cache usage; cannot fabricate a reported zero');
  if (c.expect.retry_same_input) {
    if (record.retry?.mode !== 'same-frozen-input' || !record.retry?.original_run_id || record.retry.original_run_id === record.run_id || record.retry.request_sha256 !== record.request_sha256) fail('RETRY_INPUT_CHANGED','Same-context retry must use the original frozen request and a distinct new run');
  }
  if (record.evidence_kind === 'live-model' && (!record.response || record.response.source !== 'provider' || record.response.completed !== true || typeof record.response.text !== 'string')) fail('LIVE_RESPONSE_MISSING','Live-model evidence needs a real completed provider response');
  return {case_id:c.id, pass:problems.length === 0, evidence_kind:record.evidence_kind, problems};
}
function readJsonl(file) {
  return fs.readFileSync(file,'utf8').split(/\r?\n/).filter(s=>s.trim()).map((s,i)=>{ try {return JSON.parse(s);} catch(e){throw new Error(`${file}:${i+1}: ${e.message}`);} });
}
function validateBatch(records, options = {}) {
  const results=records.map(r=>validateOutput(r,options));
  const ids=records.map(r=>r.case_id);
  const missing=cases.map(c=>c.id).filter(id=>!ids.includes(id));
  const duplicate=ids.filter((id,i)=>ids.indexOf(id)!==i);
  const synthetic=records.some(r=>r.evidence_kind==='synthetic-fixture');
  return {schema_version:'atlas-context-eval-report/v1', evidence_level:synthetic?'synthetic_self_check_only':'captured_request_contract_only', app_runtime_verified:false, answer_quality_verified:false, live_provider_calls_performed_by_checker:0, complete:missing.length===0&&duplicate.length===0, pass:results.every(r=>r.pass)&&missing.length===0&&duplicate.length===0, missing_cases:missing, duplicate_cases:duplicate, results};
}
function selfTest() {
  const positives=readJsonl(path.join(ROOT,'synthetic_positive_outputs.jsonl'));
  const negatives=readJsonl(path.join(ROOT,'synthetic_negative_outputs.jsonl'));
  const p=validateBatch(positives,{allowSynthetic:true});
  const detected=negatives.map(x=>{const r=validateOutput(x.observation,{allowSynthetic:true}); return {mutation_id:x.mutation_id,case_id:x.observation.case_id,pass:!r.pass&&r.problems.some(y=>y.code===x.expected_error_code),expected_error_code:x.expected_error_code,observed_codes:r.problems.map(y=>y.code)};});
  const productionGuard=validateOutput(positives[0]).problems.some(x=>x.code==='SYNTHETIC_NOT_PRODUCTION');
  const alternative=validateOutput(JSON.parse(fs.readFileSync(path.join(ROOT,'synthetic_summary_alternative.json'),'utf8')),{allowSynthetic:true});
  return {schema_version:'atlas-context-eval-selftest/v1',evidence_level:'checker_self_test_only', app_runtime_verified:false, live_provider_calls:0, positive_cases:positives.length, positive_passed:p.results.filter(x=>x.pass).length, summary_alternative_passed:alternative.pass, negative_cases:negatives.length, negative_detected:detected.filter(x=>x.pass).length, production_rejects_synthetic:productionGuard, pass:p.pass&&alternative.pass&&detected.every(x=>x.pass)&&productionGuard, positive_results:p.results, summary_alternative_result:alternative, negative_results:detected};
}
module.exports={validateOutput,validateBatch,readJsonl,selfTest,cases};
if(require.main===module){
  try{
    const [command,file,...args]=process.argv.slice(2);
    let result;
    if(command==='self-test') result=selfTest();
    else if(command==='validate'&&file) result=validateBatch(readJsonl(path.resolve(file)),{allowSynthetic:args.includes('--allow-synthetic')});
    else throw new Error('Usage: node check.cjs self-test | validate <captures.jsonl> [--allow-synthetic]');
    process.stdout.write(JSON.stringify(result,null,2)+'\n');
    process.exitCode=result.pass?0:1;
  }catch(e){process.stderr.write(e.message+'\n');process.exitCode=2;}
}
