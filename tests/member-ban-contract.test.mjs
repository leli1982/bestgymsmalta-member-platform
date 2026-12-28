import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
const read = p => existsSync(new URL('../'+p, import.meta.url)) ? readFileSync(new URL('../'+p, import.meta.url),'utf8') : '';
test('member ban has two protected tables, a permanent-account guard, and payment/activation enforcement', () => {
  const sql=read('supabase/migrations/20261228_090000_member_bans.sql');
  assert.match(sql,/create table public\.bgm_member_bans/i);
  assert.match(sql,/create table public\.bgm_member_ban_reviews/i);
  assert.match(sql,/enable row level security/ig);
  assert.match(sql,/bgm_set_member_ban/);
  assert.match(sql,/bgm_member_ban_restore_guard/);
  assert.match(sql,/bgm_member_ban_payment_guard/);
  assert.match(sql,/bgm_member_ban_membership_guard/);
  assert.match(sql,/different_person/);
});
test('staff and Super Admin have distinct authenticated ban routes and a photo confirmation dialog', () => {
  assert.match(read('app/api/system/admin/members/[memberId]/ban/route.ts'),/requireSuperAdmin/);
  const review=read('app/api/system/members/applications/[applicationId]/ban-review/route.ts');
  assert.match(review,/requireSystemPermission/);
  assert.match(review,/bgm_review_member_ban/);
  assert.match(read('components/staff/SuperAdminMemberAccountActions.tsx'),/Ban member/);
  const dialog=read('components/staff/MemberBanWarning.tsx');
  assert.match(dialog,/Different person — please proceed/i);
  assert.match(dialog,/Same person — decline membership/i);
  assert.match(dialog,/photoUrl/);
  assert.match(read('components/staff/StaffMembershipReviewModal.tsx'),/MemberBanWarning/);
  assert.match(read('components/staff/StaffMemberBrowser.tsx'),/MemberBanWarning/);
  assert.match(read('components/staff/StaffRenewalEnrollmentPage.tsx'),/MemberBanWarning/);
});
test('exact banned number lookup and offline sync route use server-authoritative matching; preview cannot use LIVE', () => {
  assert.match(read('app/api/system/members/search/route.ts'),/bgm_member_ban_lookup/);
  assert.match(read('app/api/system/members/offline-sync/route.ts'),/bgm_get_pending_ban_matches/);
  assert.match(read('lib/supabaseAdminConfig.ts'),/feature\/member-ban-20261228/);
});
test('stale popup cannot confirm a different identity and a confirmed decline remains an application hold', () => {
  const sql=read('supabase/migrations/20261228_090000_member_bans.sql');
  assert.match(sql,/md5\(c\.identity_revision\) is distinct from p_expected_revision/);
  assert.match(sql,/r\.application_id=p_application_id and r\.decision='same_person'/);
  assert.match(read('app/api/system/members/applications/[applicationId]/ban-review/route.ts'),/p_expected_revision:body\.revision/);
  assert.match(read('components/staff/StaffMembershipReviewModal.tsx'),/revision:match\.revision/);
  assert.match(read('app/api/system/members/offline-sync/route.ts'),/blockedByBan\?\{offlineIdentityConflict:true,reason:"possible_renewal"\}/);
});
