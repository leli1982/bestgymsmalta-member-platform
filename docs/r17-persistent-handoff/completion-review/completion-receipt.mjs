// R17 generated-metadata correlation review only. No DB, API route, physical data,
// terminal credential, biometric processing, attendance write, or runtime release.
// A future runtime must receive the exact receipt directly from the atomic DB transaction.
// Never attach request identifiers to a legacy response to make it appear correlated.
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const UTC = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
const RESULTS = new Set(['one_match','no_match','ambiguous','cancelled']);
const BASE = ['recognitionId','launchId','terminalId','outcome','attendanceRecorded','generatedOnly','completedAt'];
const ids = ['recognitionId','launchId','terminalId'];
const reject = () => { throw new Error('Completion not confirmed; no automatic retry.'); };
const isUuid = v => typeof v === 'string' && UUID.test(v);
function exact(value, fields) {
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    Object.getPrototypeOf(value) === Object.prototype &&
    Reflect.ownKeys(value).length === fields.length &&
    fields.every(k => Object.hasOwn(value,k) && Object.getOwnPropertyDescriptor(value,k)?.get === undefined);
}
function stamp(value) {
  if(typeof value !== 'string' || !UTC.test(value)) reject();
  const t = Date.parse(value);
  if(!Number.isFinite(t) || new Date(t).toISOString() !== value) reject();
  return t;
}
export function assertRuntimeRelease() { throw new Error('Generated metadata review only; runtime locked.'); }
// expected is protected worker context captured at recognition start, NOT supplied by the UI.
// Receipt identity must come out of the DB transaction. A successful response for another
// recognition, terminal or launch is still a failure. No response may trigger a new punch.
export function validateCompletionReceipt(receipt, expected, now) {
  if(!exact(expected,[...ids,'result','issuedAt','expiresAt']) ||
      !ids.every(k => isUuid(expected[k])) || !RESULTS.has(expected.result) ||
      ![expected.issuedAt,expected.expiresAt,now].every(Number.isSafeInteger) ||
      expected.issuedAt > now || expected.expiresAt <= expected.issuedAt ||
      expected.expiresAt-expected.issuedAt > 60000) reject();
  const matched = expected.result === 'one_match';
  if(!exact(receipt,matched?[...BASE,'punchEventId','sessionId']:BASE) ||
     !ids.every(k => isUuid(receipt[k]) && receipt[k] === expected[k]) ||
     receipt.generatedOnly !== true || typeof receipt.attendanceRecorded !== 'boolean') reject();
  const completed = stamp(receipt.completedAt);
  // The actual committed transaction may be received after expiry; do not reject a confirmed
  // event merely because HTTP delivery was slow. Its completion time must be in-window.
  if(completed < expected.issuedAt || completed >= expected.expiresAt || completed > now) reject();
  const result = {reviewOnly:true, recognitionId:receipt.recognitionId, launchId:receipt.launchId,
    terminalId:receipt.terminalId, outcome:receipt.outcome, completedAt:receipt.completedAt,
    attendanceRecorded:receipt.attendanceRecorded};
  if(!matched) {
    if(receipt.outcome !== expected.result || receipt.attendanceRecorded !== false) reject();
    return Object.freeze(result);
  }
  if(receipt.outcome === 'duplicate_ignored') {
    // Do not display any historical punch ID as a newly recorded event.
    if(receipt.attendanceRecorded !== false ||
        !(receipt.punchEventId === null || isUuid(receipt.punchEventId)) ||
        !(receipt.sessionId === null || isUuid(receipt.sessionId))) reject();
    return Object.freeze(result);
  }
  if(!['clocked_in','clocked_out'].includes(receipt.outcome) ||
      receipt.attendanceRecorded !== true || !isUuid(receipt.punchEventId) || !isUuid(receipt.sessionId)) reject();
  return Object.freeze({...result,punchEventId:receipt.punchEventId,sessionId:receipt.sessionId});
}
// Caller may clear its in-flight hold only on a validated direct transaction receipt.
// An unconfirmed event requires reconciliation; there is deliberately no retry callback.
export function classifyGeneratedCompletion(receipt,expected,now) {
  try { return Object.freeze({state:'confirmed',allowAutomaticRetry:false,receipt:validateCompletionReceipt(receipt,expected,now)}); }
  catch { return Object.freeze({state:'review_required',allowAutomaticRetry:false}); }
}
