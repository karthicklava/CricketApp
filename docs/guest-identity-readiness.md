# Guest scoring and registered identity readiness

The guest scorer retains a local SQLite dataset. Firebase phone sign-in and an authenticated backup are the boundary for cross-device access. Match ownership belongs to the scorer. A reconciled participant may read a completed scorecard.

## Implementation audit

| Requirement | Classification | Evidence and outstanding work |
|---|---|---|
| 1. Guest scoring | Partially implemented | Drift stores scoring, teams, players, memberships, match squads, deliveries, and local results. SyncManager exits before a cloud write when Firebase has no current user. Guest selection is in-memory and returns to Welcome on restart. Verify an offline restart and an in-place upgrade on an emulator. |
| 2. Authenticated backup | Partially implemented | GuestBackupService uses existing IDs and deterministic match and innings mappings. It queues a match with its local final status before the deliveries and reports success after triggering queue processing. The persisted backup intent can therefore clear before ledger reconciliation. |
| 3. Canonical identity | Partially implemented | The milestone 10 unique index caps active claimed players at one per profile. The participant migration's claim RPC updates every matching unclaimed player to the same profile. This conflicts with that index once a canonical row exists. |
| 4. Registration before backup | Missing | No verified end-to-end attribution of earlier unbacked matches. A guest scorer's later upload must retain the historical player UUID and must preserve the registered player's preferences. |
| 5. Multiple scorers | Blocked | The 10-match, 300-run fixture requires a stable association across three independent historical player IDs and ledger-gated eligibility. |
| 6. Registered precedence | Partially implemented | Existing canonical name triggers protect established names. The profile edit dialog presents preference controls, but its save handler writes personalization fields only. Guest backup now omits the claimed-profile field entirely. |
| 7. Backup before registration | Partially implemented | The pending profile-setup migration and onboarding UI cover prefill in local tests. The migration picks the latest matching name without checking ambiguity and must be revised before rollout. |
| 8. Conflicts | Missing | Existing verified-phone participant access does not assess the correctness of the guest-entered number. A player linked to a different profile needs to stay unresolved. See the proposed policy below. |
| 9. Concurrent resolution | Partially implemented | Unique indexes constrain cardinality. The pending setup RPC locks by Firebase UID. It does not serialize a guest upload against registration by verified phone and the claim operation is incompatible with the canonical constraint. |
| 10. Historical references | Partially implemented | Keep the original player rows and references. See the inventory below. |
| 11. History and stats | Partially implemented | Account refresh runs on resume and restores shared scorecards. Statistics currently expands local IDs via phone or equal name. Name or phone searches in SQLite cannot serve as reconciliation evidence. |
| 12. Ownership and RLS | Partially implemented | The prior staging check confirmed a participating account could restore a completed scorecard. The local PostgreSQL suite rejects participant updates to match and delivery rows. The existing registered-player number lookup should be reviewed separately for enumeration and country-code handling. |
| 13. Delivery compatibility | Partially implemented | Normal match completion checks an exact cloud delivery ledger. Guest backup bypasses that finalization gate by uploading the final status on the match row. End-to-end interrupted guest backup and retry remain pending. |
| 14. Logout and isolation | Missing | P0. AuthRepository.signOut calls clearAllData, which deletes scoring data and the whole sync queue. Retaining rows in the current shared database without account isolation would expose them to the next session. |
| 15. Staging matrix | Blocked | Two-emulator results for the new workflows require the identity and backup fixes, a verified staging build, and staging migration approval. |
| 16. Implementation and rollout | Partially implemented | Local fixes and a read-only preflight are available. The pending onboarding SQL is included for review and remains unapplied. |

## Historical references

The migration sources include player foreign keys in team default captain, team membership, match captain and wicketkeeper, match participation, and delivery striker, non-striker, bowler, dismissed player, and fielder. Opening players and innings batter/bowler fields must also be checked against the deployed schema and the app's saved snapshots. The preflight inventories actual foreign keys. The chosen implementation should leave playing-XI rows, per-match roles, and event UUIDs attached to their original historical player IDs. Career reads should expand the canonical identity into approved historical player IDs, group by match ID, and count each active delivery once.

## Proposed conflict policy

Use an exact normalized E.164 phone from the signed Firebase token as the eligible account lookup key. It proves control of the current number. A guest-entered association is still evidence supplied by the scorer. For comparisons, normalize case, punctuation and spacing. Where a registered name already exists, allow exact name matches and explainable token prefixes or initials that agree with the full registered name. For example, Arjun, Arjun K. and A Kumar are compatible with Arjun Kumar if they resolve to a single candidate account. Keep conflicting names, multiple plausible identities, prior claims to another account, and suspected reassigned numbers unresolved. Before registration, lock a historical name only when eligible records agree under the conservative equivalence policy. Where that is insufficient, the smallest additional control is explicit confirmation or a scorer correction for the disputed historical association.

Keep claimed_by_profile_id for the canonical row. A separate relationship from historical player to the existing canonical player is the minimal addition if the deployed schema has no suitable alias relationship. Apply identity selection transactionally around a shared lock for the normalized phone and protect the link against reassignment. RLS and statistics must consume accepted links, including for aliases uploaded after the registered profile was created. Preserve the registered display name and playing preferences on the canonical row throughout.

## Staging test matrix

| Scenario | Expected | Observed and status |
|---|---|---|
| 1. Offline guest | Complete and review a match offline | Drift scoring covered by local tests. Two-emulator run pending. |
| 2. Guest without authentication | Can score with no Firebase session | Guest scoring observed in the reported emulator scenario. Full offline run pending. |
| 3. Guest cloud writes | No cloud cricket rows before backup | Firebase gate verified in source. Staging row comparison pending. |
| 4. Backup before signup | Prefilled profile and restored history | Local widget and SQL fixtures pass on the test schema. Deployed canonical-index compatibility is outstanding. |
| 5. Signup before backup | History arrives after backup | Pending reconciliation fix. |
| 6. Different registered and guest names | Registered name retains precedence | Pending staging. |
| 7. Same phone across matches | All eligible matches appear once | Pending staging. |
| 8. Multiple scorers | Ten matches, 300 runs, three owners | Pending staging. |
| 9. Concurrent registration and backup | Exactly one canonical player | Unique index exists in migrations. Transaction race unverified. |
| 10. Conflicting names | Preserve unresolved records | Pending conflict policy implementation. |
| 11. Incorrect number | No silent association | Current phone-only eligibility fails this requirement. |
| 12. Stale guest preferences | Registered choices stay authoritative | Backup field protection changed locally. End-to-end pending. |
| 13. Repeated backup | Counts remain stable | Deterministic IDs present. Staging repeat pending. |
| 14. Interrupted backup | No incomplete scorecards or stats | Current backup can publish early. |
| 15. Restart during backup | Resume durable sync | Backup intent can clear early. Staging pending. |
| 16. Wides and no-balls | Correct legal-ball and statistics totals | Existing local regressions cover these events. Guest backup verification pending. |
| 17. Undo and replacement | Tombstone survives retry | Existing scoring regressions cover these events. Guest backup verification pending. |
| 18. Career stats | Five matches and 150 runs, ten and 300 | Pending eligible alias aggregation. |
| 19. Match ownership | Original scorer owns each match | Backup payload assigns the resolved scorer profile. Multi-owner staging verification pending. |
| 20. Participant write denial | Read-only scorecard access | Local PostgreSQL match and delivery update checks pass. Full staging matrix pending. |
| 21. Subsequent login | Home opens without onboarding | Existing widget regression passes. Register-and-backup scenario pending. |
| 22. Pending sync on logout | Preserve state for original account | Fails source audit. App data was left intact. |
| 23. Account isolation | No inherited rows or writes | Existing logout achieves separation by clearing local data. Secure preservation is outstanding. |
| 24. In-place upgrade | Preserve guest and queue rows | Pending emulator verification. |
| 25. Same-session history refresh | Visible after sync without logout | App resume triggers refresh. New alias arrival pending. |

## Verification evidence

The full Flutter suite passed 443 tests. The local PostgreSQL suite passed and reproduced SQLSTATE 23505 when the existing claim RPC ran with the canonical unique index installed. Its other fixtures verify completed-scorecard restore eligibility, rejection of participant writes to matches and deliveries, verified-phone profile lookup, and normal match ledger finalization. The production preflight ran successfully against that local schema.

A read-only staging catalog query found zero duplicate Firebase UIDs and zero duplicate active canonical players at the time of the check. Staging has unique profile Firebase UID and normalized-phone indexes. Its players table has a unique primary key and no unique claimed_by_profile_id index. The normal completion RPC is installed and the pending guest prefill RPC is absent. The catalog confirms 12 player foreign keys across teams, team memberships, matches, match participants, and deliveries. Some delete rules cascade into scoring history, which is a reason to retain the historical rows. No migration was applied and neither emulator's data was cleared.

## Rollout dependencies and verdict

Production is blocked. Resolve the P0 logout data-loss and incomplete-ledger publication paths first. Resolve the P1 canonical claim, conflict handling, and historical statistics gaps before sign-off. Persist profile preferences from normal editing and verify guest restart behavior before release.

Before deploying, verify the actual staging indexes, functions and RLS. Stage an identity and ledger migration that supersedes the pending onboarding SQL, then install the matching app build in place. Run the 25-case matrix with synthetic accounts, inspect the exact counts and owners, and repeat backup after interruption. Production review starts with the read-only preflight. Production deployment requires independent approval.

## Interim logout protection

The workspace now removes the destructive logout call. A populated shared database blocks in-app sign-out before Firebase sign-out or push deactivation. This preserves local-only data and failed undo operations, including when the queue is the only table with rows. It also blocks sign-out when the database contains only synced data, because account-scoped database switching is still required to retain those rows privately. Empty-database sign-out remains available. This is a data-loss guard and does not complete the account-switch acceptance criterion.

## Account-scoped storage implementation

The app selects a separate Drift database and durable queue for Guest mode and each Firebase UID within a Supabase environment. The first upgrade binds the old database to its recorded account, or to Guest mode for a previously unauthenticated installation. If a previous authenticated session cannot be safely attributed, the old file stays on disk and remains unopened. The binding is saved before the app opens the store and survives account switches. The database file and SQLite sidecars are retained in place.

The sync manager rejects guest and mismatched Firebase sessions. In-app sign-out pauses and drains pending network work for the current manager before Firebase sign-out; switching stores does not clear queue rows. Guest backup still reads the guest database for the account that authorized the transfer. Ledger gating and durable backup completion remain separate work.

Local tests exercise upgrading an on-disk database with a failed undo, signing out, isolating the next account and Guest mode, and returning to the first account. An emulator run is needed for real Firebase sign-in and an in-place installation over each existing test device. The debug build targets staging Supabase and still uses the repository's existing Firebase Android configuration.

## Historical player reconciliation rollout candidate

The migration `20261130120000_reconcile_historical_players.sql` installs the canonical uniqueness constraint, replaces profile bootstrap for the older deployed staging schema, and adds a private historical-to-canonical player link. Apply it before `20261130121000_guest_player_profile_setup.sql`, which replaces the earlier unapplied prefill draft. The app refreshes reconciled player IDs before pulling scorecards, then calculates career statistics using those IDs and the active local delivery ledger. Registered profile names and playing preferences survive later guest backups. Historical player and delivery IDs and scorer ownership stay intact.

The local PostgreSQL suite passed both signup orders, one canonical player under the unique constraint, a 5-match/150-run checkpoint, 10 matches/300 runs across three distinct scorers, repeated finalization and reconciliation, and exclusion of a conflicting name at the same phone. Local Flutter regression passed 447 tests. These fixtures do not constitute real staging Firebase sign-in or two-emulator evidence.

Before rollout, review the full migrations and get staging approval. Existing cloud scorecards already cached on a device are retained locally. Reconciliation scope controls fresh cloud access and which player IDs contribute to refreshed statistics. Recycled number cases or uncertain aliases require separate confirmation. The current normal profile-edit save path for playing details remains outstanding.

## Production P0 preflight

The two-signed-in-accounts scenario on one device is deferred. Staging already passed guest and authenticated data isolation, both signup orders, and the verified-phone test where the guest label differed. In that test, the participant restored the completed match and verified the six batting runs in career statistics.

The production read-only check confirmed the delivery and undo RPCs, delivery tombstone table, corrected active-delivery position index, opening-player RPC, manual end RPC, and match squad table are present. Normal ledger finalization, owner-only draft deletion, participant scorecard access, historical reconciliation, first-time setup, and the canonical player unique index are absent. The preflight found zero duplicate active canonical groups. Production notification tables are absent and remain a separate rollout dependency.

Review and approve the P0 migrations against the production schema before rollout. The scoring and identity migration sequence is:

1. `20261129_sync_normal_match_completion.sql`
2. `20261130_delete_owned_match_draft.sql`
3. `20261129_participant_completed_match_history.sql`
4. `20261130120000_reconcile_historical_players.sql`
5. `20261130121000_guest_player_profile_setup.sql`
6. `20261204120000_reconcile_guest_players_by_verified_phone.sql`

The identity steps must be reviewed as a single rollout unit so an intermediate claim policy does not run in production. If notification infrastructure is included, install and verify its prerequisites before enabling the notification dispatch path. Build the signed release from a reviewed commit that includes the required app changes. The workspace currently contains uncommitted and untracked release changes. No production write was executed during this preflight.
