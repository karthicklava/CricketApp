const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');
const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');

const id = (n) => `10000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const readMigration = (file) => readFileSync(`supabase/migrations/${file}`, 'utf8');

async function main() {
  const db = new PGlite({ extensions: { pgcrypto } });
  try {
    await db.exec('create role anon; create role authenticated; create role service_role bypassrls;');
    await db.exec(readMigration('20260825_milestone7_hardened_rls_and_identity_bridge.sql'));
    await db.exec(readMigration('20261129_participant_completed_match_history.sql'));
    await db.exec(readMigration('20261123_push_notification_system.sql'));
    await db.exec(readMigration('20261129_sync_normal_match_completion.sql'));
    await db.exec(readMigration('20261130120000_reconcile_historical_players.sql'));
    await db.exec(readMigration('20261130121000_guest_player_profile_setup.sql'));
    await db.exec(readMigration('20261130_delete_owned_match_draft.sql'));

    const owner = id(1);
    const member = id(2);
    const newMember = id(3);
    const outsider = id(4);
    const registeredPlayer = id(10);
    const historicPlayer = id(11);
    const opponent = id(12);
    const conflictingPlayer = id(13);
    const teamA = id(20);
    const teamB = id(21);
    const completed = id(30);
    const live = id(31);
    const unrelated = id(32);
    const conflict = id(33);
    const historicalPhone = '+15550000003';

    for (const [profileId, uid, phone] of [
      [owner, 'owner', '+15550000001'],
      [member, 'member', '+15550000002'],
      [outsider, 'outsider', '+15550000004'],
    ]) {
      await db.query('insert into profiles(id,firebase_uid,phone_normalized) values ($1,$2,$3)',
        [profileId, uid, phone]);
    }
    for (const [playerId, name, phone, claimed] of [
      [registeredPlayer, 'Registered player', '+15550000002', member],
      [historicPlayer, 'Historical player', historicalPhone, null],
      [opponent, 'Opponent', '+15550000001', owner],
      [conflictingPlayer, 'Different owner', historicalPhone, outsider],
    ]) {
      await db.query(`insert into players(id,display_name,phone_normalized,created_by_profile_id,claimed_by_profile_id)
        values ($1,$2,$3,$4,$5)`, [playerId, name, phone, owner, claimed]);
    }
    for (const [teamId, name] of [[teamA, 'Club A'], [teamB, 'Club B']]) {
      await db.query('insert into teams(id,name,short_name,owner_profile_id) values ($1,$2,$2,$3)',
        [teamId, name, owner]);
    }
    for (const [matchId, status, squad] of [
      [completed, 'completed', [registeredPlayer, historicPlayer]],
      [live, 'live', [registeredPlayer, historicPlayer]],
      [unrelated, 'completed', [opponent]],
      [conflict, 'completed', [conflictingPlayer]],
    ]) {
      await db.query(`insert into matches(id,status,team1_id,team2_id,created_by_profile_id)
        values ($1,$2,$3,$4,$5)`, [matchId, status, teamA, teamB, owner]);
      for (const playerId of squad) {
        await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
          [matchId, playerId, teamA]);
      }
    }
    await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
      [completed, opponent, teamB]);
    await db.query(`insert into match_players(match_id,player_id,team_id,is_playing_xi)
      values ($1,$2,$3,false)`, [unrelated, registeredPlayer, teamB]);
    await db.query('insert into innings(id,match_id,innings_number) values ($1,$2,1)',
      [id(40), completed]);
    await db.query('insert into deliveries(match_id,innings_id,over_number,ball_number) values ($1,$2,0,1)',
      [completed, id(40)]);

    async function signIn(uid, phone) {
      await db.exec('set role authenticated');
      await db.query("select set_config('request.jwt.claims',$1,false)",
        [JSON.stringify({ sub: uid, phone_number: phone })]);
    }
    async function visibleMatches() {
      return (await db.query('select id from matches order by id')).rows.map((row) => row.id);
    }
    async function directory() {
      return (await db.query(
        'select get_participant_scorecard_directory_rpc($1::uuid[]) as directory',
        [[completed, live, unrelated]],
      )).rows[0].directory;
    }

    await signIn('member', '+15550000002');
    assert.deepEqual(await visibleMatches(), [completed]);
    for (const [table, count] of [['innings', 1], ['match_players', 3], ['deliveries', 1]]) {
      assert.equal((await db.query(`select count(*)::int as count from ${table}`)).rows[0].count, count);
    }
    const memberDirectory = await directory();
    assert.equal(memberDirectory.teams.length, 2);
    assert.equal(memberDirectory.players.find((p) => p.id === opponent).phone_normalized, undefined);
    assert.equal((await db.query('select count(*)::int as count from teams')).rows[0].count, 0);
    assert.equal((await db.query('select count(*)::int as count from players')).rows[0].count, 1);
    assert.equal((await db.query("update matches set match_name='blocked' where id=$1 returning id", [completed])).rows.length, 0);
    assert.equal((await db.query('update deliveries set runs_batter=6 where match_id=$1 returning id', [completed])).rows.length, 0);

    await signIn('new-member', historicalPhone);
    assert.deepEqual(await visibleMatches(), []);
    assert.equal((await db.query('select get_guest_player_profile_setup_rpc() as result')).rows[0].result.name,
      'Historical player');
    await db.exec('reset role');
    await db.query('insert into profiles(id,firebase_uid,phone_normalized) values ($1,$2,$3)',
      [newMember, 'new-member', historicalPhone]);
    await signIn('new-member', historicalPhone);
    assert.deepEqual(await visibleMatches(), []);
    await signIn('new-member', undefined);
    assert.deepEqual(await visibleMatches(), []);
    assert.equal((await db.query('select get_guest_player_profile_setup_rpc() as result')).rows[0].result, null);
    const spoofedClaim = await db.query('select claim_player_identity_rpc($1) as result',
      [historicalPhone]);
    assert.equal(spoofedClaim.rows[0].result.claimed_count, 0);
    await signIn('new-member', historicalPhone);
    const setup = await db.query(
      "select complete_player_profile_setup_rpc('Replacement name', 'bowler', 'leftHand', 'rightArmSpin') as result");
    assert.equal(setup.rows[0].result.display_name, 'Historical player');
    assert.deepEqual((await db.query('select role, batting_style, bowling_style from players where id = $1',
      [setup.rows[0].result.player_id])).rows,
    [{ role: 'bowler', batting_style: 'leftHand', bowling_style: 'rightArmSpin' }]);
    assert.deepEqual(await visibleMatches(), [completed]);
    const historical = (await db.query('select reconcile_my_historical_players_rpc() as result')).rows[0].result;
    assert.deepEqual(historical.historical_player_ids, [historicPlayer]);
    assert.equal(historical.canonical_player_id, setup.rows[0].result.player_id);
    assert.equal(historical.unresolved_count, 1);
    assert.equal((await directory()).players.find((p) => p.id === historicPlayer).phone_normalized, undefined);
    await signIn('outsider', '+15550000004');
    assert.deepEqual(await visibleMatches(), []);
    assert.deepEqual(await directory(), { teams: [], players: [] });
    await db.exec('reset role');
    await db.query('insert into innings(id,match_id,innings_number) values ($1,$2,1)',
      [id(41), live]);
    await db.query('insert into deliveries(id,match_id,innings_id,over_number,ball_number) values ($1,$2,$3,0,1)',
      [id(42), live, id(41)]);
    await signIn('owner', '+15550000001');
    const completion = {
      match_id: live,
      status: 'completed',
      ended_at: '2026-11-29T12:00:00Z',
      winner_team_id: teamA,
      result_text: 'Club A won by 3 runs',
    };
    const complete = (deliveryIds) => db.query('select complete_scoring_match_rpc($1::jsonb)',
      [JSON.stringify({ ...completion, delivery_ids: deliveryIds })]);
    await assert.rejects(() => complete([]), { code: '40001' });
    await complete([id(42)]);
    await complete([id(42)]);
    assert.deepEqual((await db.query('select status, ended_manually from matches where id=$1', [live])).rows,
      [{ status: 'completed', ended_manually: false }]);
    assert.deepEqual((await db.query('select status from innings where match_id=$1', [live])).rows,
      [{ status: 'completed' }]);
    await signIn('member', '+15550000002');
    assert.deepEqual(await visibleMatches(), [completed, live]);
    await db.exec('reset role');
    const sent = (await db.query(
      "select recipient_profile_id, count(*)::int as count from notifications where reference_id=$1 and notification_type='match_completed' group by recipient_profile_id order by recipient_profile_id",
      [live],
    )).rows;
    assert.deepEqual(sent, [
      { recipient_profile_id: member, count: 1 },
    ]);
    await db.exec('reset role; set role anon');
    await assert.rejects(() => db.query('select * from matches'), { code: '42501' });
    await assert.rejects(directory, { code: '42501' });
    await db.exec('reset role');
    const draft = id(34);
    await db.query(`insert into matches(id,team1_id,team2_id,created_by_profile_id,status)
      values ($1,$2,$3,$4,'draft')`, [draft, teamA, teamB, owner]);
    await signIn('new-member', historicalPhone);
    await db.query('select delete_owned_match_draft_rpc($1, now())', [draft]);
    await db.exec('reset role');
    assert.equal((await db.query('select deleted_at from matches where id=$1', [draft])).rows[0].deleted_at, null);
    await signIn('owner', '+15550000001');
    await db.query('select delete_owned_match_draft_rpc($1, now())', [draft]);
    await db.query('select delete_owned_match_draft_rpc($1, now())', [draft]);
    await db.query('select delete_owned_match_draft_rpc($1, now())', [completed]);
    await db.exec('reset role');
    assert.ok((await db.query('select deleted_at from matches where id=$1', [draft])).rows[0].deleted_at);
    assert.equal((await db.query('select deleted_at from matches where id=$1', [completed])).rows[0].deleted_at, null);
    await db.exec(readMigration('20261204120000_reconcile_guest_players_by_verified_phone.sql'));
    // Production lacked the players.id default even though staging had it.
    await db.exec('ALTER TABLE public.players ALTER COLUMN id DROP DEFAULT');
    const arjunPhone = '+15550000045';
    await signIn('arjun-registered', arjunPhone);
    await assert.rejects(
      db.query("select complete_player_profile_setup_rpc('Arjun Kumar','allRounder','rightHand','rightArmSpin')"),
      { code: '23502', table: 'players', column: 'id' },
    );
    await db.exec('reset role');
    await db.exec(readMigration('20261205090000_restore_player_id_default.sql'));
    await signIn('arjun-registered', arjunPhone);
    const arjun = (await db.query(
      "select complete_player_profile_setup_rpc('Arjun Kumar','allRounder','rightHand','rightArmSpin') as result",
    )).rows[0].result;
    await db.exec('reset role');
    const historicalMatches = [];
    let matchNumber = 0;
    for (const [index, alias, count] of [
      [1, 'Arjun', 5], [2, 'Arjun K.', 3], [3, 'A Kumar', 2],
      [4, 'Arjun guest 2', 1],
    ]) {
      const scorer = id(100 + index);
      const aliasPlayer = id(110 + index);
      const scorerPhone = '+1555000005' + index;
      const scorerUid = 'scorer-' + index;
      await db.query('insert into profiles(id,firebase_uid,phone_normalized) values ($1,$2,$3)',
        [scorer, scorerUid, scorerPhone]);
      await db.query(`insert into players(id,display_name,phone_normalized,created_by_profile_id,role)
        values ($1,$2,$3,$4,'batter')`, [aliasPlayer, alias, arjunPhone, scorer]);
      for (let matchIndex = 0; matchIndex < count; matchIndex++) {
        const matchId = id(200 + matchNumber);
        const inningsId = id(300 + matchNumber);
        const finalization = { match_id: matchId, status: 'completed',
          ended_at: '2026-11-29T12:00:00Z', delivery_ids: [] };
        await db.query(`insert into matches(id,status,team1_id,team2_id,created_by_profile_id)
          values ($1,'live',$2,$3,$4)`, [matchId, teamA, teamB, scorer]);
        await db.query('insert into match_players(match_id,player_id,team_id) values ($1,$2,$3)',
          [matchId, aliasPlayer, teamA]);
        await db.query('insert into innings(id,match_id,innings_number) values ($1,$2,1)',
          [inningsId, matchId]);
        for (let ball = 1; ball <= 5; ball++) {
          const deliveryId = id(1000 + matchNumber * 10 + ball);
          finalization.delivery_ids.push(deliveryId);
          await db.query(`insert into deliveries(id,match_id,innings_id,over_number,ball_number,
            event_sequence,striker_id,runs_batter) values ($1,$2,$3,0,$4,$4,$5,6)`,
          [deliveryId, matchId, inningsId, ball, aliasPlayer]);
        }
        await signIn(scorerUid, scorerPhone);
        await db.query('select complete_scoring_match_rpc($1::jsonb)', [JSON.stringify(finalization)]);
        await db.query('select complete_scoring_match_rpc($1::jsonb)', [JSON.stringify(finalization)]);
        await db.exec('reset role');
        historicalMatches.push(matchId);
        matchNumber++;
      }
      await signIn('arjun-registered', arjunPhone);
      const accepted = (await db.query('select reconcile_my_historical_players_rpc() as result')).rows[0].result;
      const repeated = (await db.query('select reconcile_my_historical_players_rpc() as result')).rows[0].result;
      assert.equal(repeated.claimed_count, 0);
      assert.deepEqual(accepted.historical_player_ids, repeated.historical_player_ids);
      assert.deepEqual(await visibleMatches(), historicalMatches);
      assert.equal((await db.query('select coalesce(sum(runs_batter),0)::int as runs from deliveries')).rows[0].runs,
        historicalMatches.length * 30);
      if (index === 3) assert.equal(historicalMatches.length, 10);
      if (index === 4) {
        assert.equal(repeated.unresolved_count, 0);
        assert.equal(repeated.historical_player_ids.length, 4);
      }
      await db.exec('reset role');
    }
    assert.equal(historicalMatches.length, 11);
    assert.deepEqual((await db.query(`select p.display_name, c.role, c.batting_style, c.bowling_style
      from profiles p join players c on c.claimed_by_profile_id=p.id where p.id=$1`,
    [arjun.profile_id])).rows, [{
      display_name: 'Arjun Kumar', role: 'allRounder',
      batting_style: 'rightHand', bowling_style: 'rightArmSpin',
    }]);
    assert.deepEqual((await db.query(`select created_by_profile_id, count(*)::int as matches
      from matches where id=any($1::uuid[]) group by created_by_profile_id order by created_by_profile_id`,
    [historicalMatches])).rows, [5, 3, 2, 1].map((matches, index) => ({
      created_by_profile_id: id(101 + index), matches,
    })));
    await db.exec(readMigration('20261205093000_add_registered_player_phone_lookup.sql'));
    const profileWithoutPlayer = id(97);
    const repairPhone = '+15550000097';
    await db.exec('reset role');
    await db.query(`insert into profiles(id,firebase_uid,phone_normalized,display_name)
      values ($1,'canonical-repair',$2,'Backfilled player')`, [profileWithoutPlayer, repairPhone]);
    await signIn('canonical-repair', repairPhone);
    const lookupOwnProfile = async () => (await db.query(
      'select find_registered_player_by_phone_rpc($1) as result', [repairPhone])).rows[0].result;
    assert.deepEqual(await lookupOwnProfile(), { found: false });
    const { rows: [repair] } = await db.query(
      'select sync_user_identity_rpc($1,$2) as result', [repairPhone, 'Backfilled player'],
    );
    assert.equal(repair.result.profile_id, profileWithoutPlayer);
    const repairedLookup = await lookupOwnProfile();
    assert.equal(repairedLookup.found, true);
    const { rows: [repeatRepair] } = await db.query(
      'select sync_user_identity_rpc($1,$2) as result', [repairPhone, 'Backfilled player'],
    );
    assert.equal((await lookupOwnProfile()).player_id, repairedLookup.player_id);
    assert.equal(repeatRepair.result.profile_id, repair.result.profile_id);
    assert.equal((await db.query(
      'select count(*)::int as count from players where claimed_by_profile_id=$1 and deleted_at is null',
      [profileWithoutPlayer],
    )).rows[0].count, 1);

    await signIn('owner', '+15550000001');
    const findRegistered = async (phone) => (await db.query(
      'select find_registered_player_by_phone_rpc($1) as result', [phone])).rows[0].result;
    const found = await findRegistered(arjunPhone);
    assert.equal(found.player_id, arjun.player_id);
    assert.equal(found.display_name, 'Arjun Kumar');
    assert.deepEqual(await findRegistered(arjunPhone.slice(-10)), { found: false });
    assert.deepEqual(await findRegistered('+4475550000045'), { found: false });
    await db.exec('reset role; set role anon');
    await assert.rejects(() => findRegistered(arjunPhone), { code: '42501' });
    await db.exec('reset role');
    await db.exec(readFileSync('supabase/checks/guest_identity_production_preflight.sql', 'utf8'));
    console.log('Participant scorecard access, verified phone history, and isolation checks passed.');
  } finally {
    await db.close();
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
