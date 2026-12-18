// Generated-metadata integration review only: no endpoint, transport, roster,
// device credential, biometric data, attendance write, or runtime release.
// A future authenticated receiver must project these five fields from the DB
// response, with independently protected launch/terminal binding and an
// authoritative server observation from the same clock. Never pass the roster
// or use UI fields, Date.now(), OS clock, or an unverified client timestamp.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const utc = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
const ids = ['recognitionId','launchId','terminalId'];
const window = ['issuedAt','expiresAt'];
const allowed = new Set(['one_match','no_match','ambiguous','cancelled']);
const deny = () => { throw new Error('Recognition start not confirmed; no automatic retry.'); };
const isUuid = v => typeof v === 'string' && uuid.test(v);

function fields(value,names) {
  return value !== null && typeof value === 'object' &&
    Object.getPrototypeOf(value) === Object.prototype &&
    Reflect.ownKeys(value).length === names.length &&
    names.every(n => { const d=Object.getOwnPropertyDescriptor(value,n); return !!d && Object.hasOwn(d,'value'); });
}
function stamp(v) {
  if(typeof v !== 'string' || !utc.test(v)) deny();
  const t=Date.parse(v);
  if(!Number.isSafeInteger(t) || new Date(t).toISOString()!==v) deny();
  return t;
}
function validWindow(i,e) {
  return Number.isSafeInteger(i) && Number.isSafeInteger(e) && e>i && e-i<=60000;
}

export function assertRecognitionStartRuntimeRelease() { throw new Error('Generated metadata review only; runtime locked.'); }

export function captureGeneratedRecognitionStart(metadata,protectedBinding,serverObservedAt) {
  if(!fields(metadata,[...ids,...window]) || !fields(protectedBinding,['launchId','terminalId']) ||
     !ids.every(n=>isUuid(metadata[n])) ||
     !['launchId','terminalId'].every(n=>isUuid(protectedBinding[n]) && metadata[n]===protectedBinding[n])) deny();
  const issuedAt=stamp(metadata.issuedAt),expiresAt=stamp(metadata.expiresAt),observed=stamp(serverObservedAt);
  // A stale begin cannot open a new recognition. A completed receipt, by contrast,
  // may arrive late and is validated by the existing completion contract.
  if(!validWindow(issuedAt,expiresAt) || observed<issuedAt || observed>=expiresAt) deny();
  return Object.freeze({reviewOnly:true, recognitionId:metadata.recognitionId,
    launchId:metadata.launchId,terminalId:metadata.terminalId,issuedAt,expiresAt});
}

export function buildGeneratedCompletionExpected(protectedStart,result) {
  if(!fields(protectedStart,['reviewOnly',...ids,...window]) || protectedStart.reviewOnly!==true ||
     !ids.every(n=>isUuid(protectedStart[n])) || !validWindow(protectedStart.issuedAt,protectedStart.expiresAt) ||
     !allowed.has(result)) deny();
  // Only the already-established protected context may supply these values.
  // This is a shape adapter; durability and authentication must be established
  // by the future integrated worker, not by accepting an object from a browser.
  return Object.freeze({recognitionId:protectedStart.recognitionId,launchId:protectedStart.launchId,
    terminalId:protectedStart.terminalId,result,issuedAt:protectedStart.issuedAt,expiresAt:protectedStart.expiresAt});
}
