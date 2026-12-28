export type MemberBanMatch = {
  banId: string;
  participantId?: string;
  participantOrder?: number;
  memberId: string;
  memberNumber: string;
  fullName: string;
  dateOfBirth: string | null;
  reason: string;
  hasPhoto: boolean;
  photoUrl?: string | null;
  hardMatch: boolean;
  declined?: boolean;
  banActive?: boolean;
  revision?: string | null;
};

// Use only the authenticated existing member-photo endpoint; never expose storage paths.
export function staffBanMatch(match: MemberBanMatch, canViewPhoto: boolean): MemberBanMatch {
  return {...match, photoUrl: canViewPhoto && match.hasPhoto
    ? "/api/system/members/photo/" + encodeURIComponent(match.memberId) + "?inline=1" : null};
}
