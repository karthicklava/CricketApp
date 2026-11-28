const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');

const migration = readFileSync('supabase/migrations/20261123_correct_delivery_position_unique_constraint.sql', 'utf8');
const preflight = readFileSync('supabase/tests/delivery_position_preflight.sql', 'utf8');
const historicalPreview = readFileSync('supabase/tests/historical_ball_count_preview.sql', 'utf8');
const historicalRepair = readFileSync('supabase/tests/historical_ball_count_repair_review.sql', 'utf8');
const match = '00000000-0000-0000-0000-000000000001';
const innings = '00000000-0000-0000-0000-000000000002';
const ids = [3, 4, 5, 6, 7, 8, 9].map(n => '00000000-0000-0000-0000-00000000000' + n);
const sixthBallWide = '1144c74c-6c3b-4acd-8b7d-530be0555fd6';
const firstInningsRuns = [4, 1, 2, 0, 4, 0, 0, 6, 0, 1, 0, 1, 4];

async function verifyLegacySixthBallCollision(db) {
  await db.exec('begin');
  try {
    await db.query(`insert into deliveries(id,match_id,innings_id,over_number,ball_number,
      event_sequence,sequence_in_over,is_legal,wide_runs)
      values ($1,$2,$3,0,6,6,6,false,1)`, [sixthBallWide, match, innings]);
    await assert.rejects(() => db.query(`insert into deliveries(id,match_id,innings_id,
      over_number,ball_number,event_sequence,sequence_in_over,is_legal)
      values ($1,$2,$3,0,6,7,7,true)`, [ids[0], match, innings]),
    { code: '23505', constraint: 'uq_delivery_position' });
  } finally {
    await db.exec('rollback');
  }
}
async function verifyHistoricalRecovery(db) {
  const affected = '9e2c6b07-c55b-4eb2-a8b5-df460110bb23';
  const first = 'ce7a97d3-684f-5467-a52f-6f771cb21038';
  const second = 'e0544451-7b83-5c6e-aa9e-1686741eea47';
  const fixtureId = n => `10000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
  const inningsRows = [
    ['13f79c31-4107-45e7-8b73-178d887ae141', fixtureId(1), fixtureId(2), 9, 12],
    ['77f05ed4-9320-43e3-90cf-b52e48f0f4ae', fixtureId(3), fixtureId(4), 12, 11],
    [affected, first, second, 12, 5],
    ['f39b2882-e454-4f8b-81d2-32c7cb576728', fixtureId(6), fixtureId(7), 12, 12],
  ];
  await db.exec('reset role');
  for (const [index, [matchId, firstId, secondId, balls1, balls2]] of inningsRows.entries()) {
    await db.query('insert into matches(id,created_by_profile_id) values ($1,$2)', [matchId, match]);
    for (const [number, inningsId, balls, preceding] of [
      [1, firstId, balls1, 0], [2, secondId, balls2, balls1],
    ]) {
      await db.query(`insert into innings(id,match_id,innings_number,total_runs,total_wickets,total_overs,total_balls)
        values ($1,$2,$3,$4,0,$5,0)`, [
        inningsId, matchId, number, matchId === affected && number === 1 ? 24 : 0,
        Math.floor(balls / 6) + (balls % 6) / 10,
      ]);
      const affectedFirst = matchId === affected && number === 1;
      for (let ball = 1; ball <= balls + (affectedFirst ? 1 : 0); ball++) {
        const sequence = preceding + ball + (matchId === affected && number === 2 ? 1 : 0);
        if (affectedFirst && sequence === 7) continue;
        const wide = affectedFirst && sequence === 6;
        const over = affectedFirst ? Number(sequence >= 8) : Math.floor((ball - 1) / 6);
        const position = affectedFirst ? (over === 1 ? sequence - 7 : sequence) : (ball - 1) % 6 + 1;
        await db.query(`insert into deliveries(id,match_id,innings_id,over_number,ball_number,
          event_sequence,sequence_in_over,runs_batter,is_legal,extras_type,extras_runs,wide_runs)
          values ($1,$2,$3,$4,$5,$6,$5,$7,$8,$9,$10,$10)`, [
          wide ? sixthBallWide : fixtureId(100 + index * 30 + sequence), matchId, inningsId,
          over, position, sequence, affectedFirst ? firstInningsRuns[sequence - 1] : 0,
          !wide, wide ? 'wide' : 'none', wide ? 1 : 0,
        ]);
      }
    }
  }
  const preview = async () => (await db.exec(historicalPreview)).flatMap(result => result.rows);
  let rows = await preview();
  assert.equal(rows.filter(row => row.eligible).length, 7);
  assert.equal(rows.find(row => row.requires_event_7).ledger_balls, 11);
  const afterEvent7 = historicalRepair.replace("= 'complete';", "= 'after_event_7';")
    .replace("original_event_7_id = ''", `original_event_7_id = '${fixtureId(167)}'`);
  await assert.rejects(() => db.exec(afterEvent7), /Historical repair blocked/);
  await db.exec('rollback');
  const rehearsal = await db.exec(historicalRepair);
  assert.equal(rehearsal.flatMap(result => result.rows).length, 7);
  assert.ok((await preview()).every(row => row.stored_balls === 0));

  await db.exec(`set role authenticated; set turfscore.profile = '${match}'`);
  const payload = { id: fixtureId(167), match_id: affected, innings_id: first,
    innings_number: 1, over_number: 0, ball_number: 6, event_sequence: 7,
    sequence_in_over: 7, runs_batter: 0, is_legal: true };
  const replay = () => db.query('select upsert_delivery_event_rpc($1::jsonb)', [payload]);
  const before = await db.query('select id,event_sequence from deliveries where match_id=$1 order by event_sequence', [affected]);
  assert.equal(before.rows.length, 17);
  await replay();
  await replay();
  const restored = await db.query('select id,event_sequence from deliveries where match_id=$1 order by event_sequence', [affected]);
  assert.equal(restored.rows.length, 18);
  assert.equal(restored.rows[5].id, sixthBallWide);
  assert.equal(restored.rows[6].id, payload.id);
  assert.deepEqual(restored.rows.filter(row => row.event_sequence !== 7), before.rows);
  assert.equal(restored.rows[6].event_sequence, 7);
  rows = await preview();
  const recovered = rows.find(row => row.requires_event_7);
  assert.equal(recovered.ledger_balls, 12);
  assert.equal(recovered.stored_runs, 24);
  assert.equal(recovered.stored_balls, 0);
  assert.equal(recovered.eligible, true);
  await db.exec('reset role');
  // Commit on the disposable fixture only, then verify future updates.
  await db.exec(historicalRepair.replace('ROLLBACK;', 'COMMIT;'));
  await db.exec(afterEvent7.replace('ROLLBACK;', 'COMMIT;'));
  assert.ok((await preview()).every(row => row.eligible && row.stored_balls === row.legal_balls));
  await db.exec(`set role authenticated; set turfscore.profile = '${match}'`);
  const last = restored.rows.at(-1).id;
  await db.query('select tombstone_delivery_rpc($1,$2)', [last, affected]);
  await db.query('select upsert_delivery_event_rpc($1::jsonb)', [{
    ...payload, id: fixtureId(999), innings_id: second, innings_number: 2,
    over_number: 0, ball_number: 5, sequence_in_over: 5, event_sequence: 18,
  }]);
  assert.equal((await db.query('select total_balls from innings where id=$1', [second])).rows[0].total_balls, 5);
  console.log('PASS historical recovery: 17→18 events, original ID replay, seven-plus-one repair, subsequent undo/replacement');
}
async function verify(type) {
  const db = new PGlite();
  const innRef = type === 'uuid' ? 'references innings(id)' : '';
  await db.exec(`
    create role anon;
    create role authenticated;
    create function current_profile_id() returns uuid language sql stable as
      $$ select current_setting('turfscore.profile', true)::uuid $$;
    create table matches(id uuid primary key, created_by_profile_id uuid not null, deleted_at timestamptz, balls_per_over int default 6);
    create table innings(id uuid primary key, match_id uuid references matches(id), innings_number int,
      batting_team_id uuid, bowling_team_id uuid, deleted_at timestamptz,
      total_runs int not null default 0, total_wickets int not null default 0, total_overs double precision default 0.0);
    create table deliveries(
      id uuid primary key, match_id uuid not null references matches(id), innings_id ${type} not null ${innRef},
      over_number int not null, ball_number int not null, event_sequence int, sequence_in_over int default 1,
      striker_id uuid, non_striker_id uuid, bowler_id uuid, runs_batter int, extras_type text, extras_runs int,
      wide_runs int, no_ball_runs int, bye_runs int, leg_bye_runs int, penalty_runs int, is_legal bool,
      is_boundary_four bool, is_boundary_six bool, wicket_type text, dismissed_player_id uuid, fielder_id uuid,
      scorer_device_id text, deleted_at timestamptz);
    ${type === 'uuid'
      ? 'alter table deliveries add constraint uq_delivery_position unique(innings_id,over_number,ball_number)'
      : 'alter table deliveries add constraint old_ball_position unique(innings_id,over_number,ball_number)'};
    alter table deliveries enable row level security;
    create policy own on deliveries for all to authenticated
      using (exists(select 1 from matches m where m.id=match_id and m.created_by_profile_id=current_profile_id()));
    grant select on matches to authenticated;
    grant select,insert,update on innings to authenticated;
    grant select,insert,update on deliveries to authenticated;
    insert into matches values ('${match}', '${match}');
    insert into innings(id,match_id,innings_number,total_runs,total_wickets,total_overs) values ('${innings}', '${match}', 1, 0, 0, 0);
  `);
  if (type === 'uuid') await db.exec('alter table innings add total_balls int not null default 0');
  if (type === 'uuid') await verifyLegacySixthBallCollision(db);
  const exec = sql => db.exec(sql);
  const query = (sql, params) => db.query(sql, params);
  await exec(`insert into deliveries(id,match_id,innings_id,over_number,ball_number,event_sequence,sequence_in_over)
    values('${ids[0]}','${match}','${innings}',0,1,1,0)`);
  await assert.rejects(() => exec(migration), /Invalid delivery sequence/);
  await exec('rollback');
  assert.equal((await query("select to_regclass('public.delivery_tombstones') as registry, sequence_in_over from deliveries")).rows[0].registry, null);
  assert.equal((await query('select sequence_in_over from deliveries')).rows[0].sequence_in_over, 0);
  await exec('update deliveries set sequence_in_over=1');
  if (type === 'uuid') await exec(preflight);
  await exec(migration);
  await exec(migration);
  assert.equal((await query("select coalesce(to_regclass('public.old_ball_position'), to_regclass('public.uq_delivery_position')) as old_key")).rows[0].old_key, null);
  assert.equal((await query('select count(*)::int as n from deliveries')).rows[0].n, 1);
  await exec(`set role authenticated; set turfscore.profile = '${match}'`);
  const send = (id, sequence, extra = {}) => query('select upsert_delivery_event_rpc($1::jsonb) AS result', [{
    id, match_id: match, innings_id: innings, innings_number: 1, over_number: 1,
    ball_number: 1, event_sequence: sequence + 1, sequence_in_over: sequence, ...extra
  }]);
  const undo = id => query('select tombstone_delivery_rpc($1,$2)', [id, match]);
  const wide = { extras_type: 'wide', extras_runs: 1, wide_runs: 1, is_legal: false };
  const noBall = { extras_type: 'noBall', extras_runs: 1, no_ball_runs: 1, is_legal: false };
  await send(ids[1], 1, wide);
  await send(ids[2], 2, noBall);
  await send(ids[3], 3, wide);
  await send(ids[3], 3, wide);
  await assert.rejects(() => send(ids[3], 3, noBall), {code: '22000'});
  await assert.rejects(() => send(ids[4], 3), {code: '23505'});
  await assert.rejects(() => send(ids[4], 3, {over_number: 2}), {code: '22000'});
  await undo(ids[3]);
  await undo(ids[3]);
  await send(ids[4], 3);
  assert.equal((await send(ids[3], 3, wide)).rows[0].result.status, 'tombstoned');
  await undo(ids[5]);
  assert.equal((await send(ids[5], 4)).rows[0].result.status, 'tombstoned');
  await assert.rejects(() => exec(`insert into deliveries(id,match_id,innings_id,over_number,ball_number,sequence_in_over)
    values('${ids[5]}','${match}','${innings}',1,1,4)`), {code: '22000'});
  await assert.rejects(() => send(ids[6], 0), {code: '23514'});
  assert.equal((await query('select count(*)::int as n from deliveries where over_number=1 and deleted_at is null')).rows[0].n, 3);
  assert.deepEqual((await query('select total_runs, total_wickets, total_overs from innings')).rows[0],
    { total_runs: 2, total_wickets: 0, total_overs: 0.1 });
  if (type === 'uuid') {
    assert.equal((await query('select total_balls from innings')).rows[0].total_balls, 1);
  }
  await exec(`update deliveries set deleted_at = now() where id = '${ids[0]}'`);
  await assert.rejects(() => exec(`update deliveries set deleted_at = null where id = '${ids[0]}'`),
    {code: '22000'});
  await exec('update innings set total_runs = 20');
  await send(ids[6], 4, wide);
  assert.equal((await query('select total_runs from innings')).rows[0].total_runs, 20);
  await exec(`set turfscore.profile = '${ids[6]}'`);
  await assert.rejects(() => undo(ids[4]), {code: '42501'});
  assert.equal((await query('select count(*)::int as n from deliveries')).rows[0].n, 0);
  if (type === 'uuid') await verifyHistoricalRecovery(db);
  await db.close();
  console.log(`PASS (${type} innings_id): preflight, rollback, old key removal, extras, exact retry, conflicts, undo, late upload, legacy insert, RLS`);
}

(async () => {
  await verify('text');
  await verify('uuid');
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
