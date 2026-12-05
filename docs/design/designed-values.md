# Designed values and behaviours

A standing register of every value or behaviour **chosen by us** rather than
taken from the client, its tables or NexusForever (NF). Each entry gives the
choice, why, and where it lives, so it can be tuned or replaced when better
evidence turns up.

**Rule:** whoever chooses a value or behaviour adds it here, under its
functional area, in the same change. Format:

`value or behaviour` — why (basis) — where (module:attribute or config key) —
status

Status is one of: **designed** (our choice, no source), **NF-default** (a value
NF seeds that we keep, listed only where it is a gap-filler), **to tune**
(needs play-testing), **NF deviation** (we do something different from NF, on
purpose), **user decision** (the project owner chose it), or **basis unknown**
(found in code, no source traced; check before relying on it).

Values copied straight from client tables or NF are *not* listed unless we
deviate from them or NF's value is a placeholder in its source.

Within each area the most gameplay-relevant entries come first.

## How to change a value

* Most values are **module attributes** (`@aggro_range 15.0`): edit the
  attribute named in the entry, recompile, restart the world server. The
  "where" of each entry is `module:attribute` unless it names a config key.
* A few are **config keys** (`config :bezgelor_world, key: value`, set in
  `config/dev.exs` or `config/runtime.exs`): `gm_commands_for_all`,
  `taxi_flight`, `taxi_flight_speed`. Prefer this route for anything
  that is a tunable rather than a protocol constant: **when you touch a
  "to tune" attribute, move it to config** (read it with
  `Application.get_env(:bezgelor_world, :key, @default)`, as
  `BezgelorWorld.Taxi.flight_speed/0` does) and update the entry's "where".
* Values that come from a data file (`creature_auto_attacks.json` and the other
  extracted JSON) are changed in `tools/tbl_extractor/` and re-extracted, not
  in Elixir.

## Combat: player

- **Group loot stays tradable to the group for two hours** (a community contribution). A bind-on-pickup item that
  does not stack and no quest wants, looted by a grouped player, may be traded by that player to the members who were
  eligible for it, once, until it is equipped. The client is told with ServerItemModified, again at login. A server
  restart ends every window, and loot that arrives by mail (full bags) gets none. Two hours is GameFormula 1205
  (unlabelled); who is listed is our choice. Where: `trade/group_window.ex`, `trade/rules.ex`, `zone/loot.ex`.
  Status: designed.
- **Logout waits 30 seconds, except in the capitals and a residence** (a community contribution). The client counts
  the time the server sends; the server keeps it too, so a confirm before the end (the exit window's button) is
  carried out when the countdown ends, less 1 s for the reply's travel. No wait in Thayd (122), Illium (2191) and the
  residences' zone (1630). Nothing cancels a countdown on damage or movement, and closing the client still removes
  the character at once. 30 s is NexusForever's; the instant places are our choice. Where:
  `bezgelor_protocol` `handler/logout_handler.ex`, `handler/logout_confirm_handler.ex`. Status: designed.
- **ThreatTransfer moves threat, it does not lose it** (a community contribution). The share of a Code Red holder's
  damage, healing and absorb threat goes to the aura's caster, who joins the creature's list if not on it; shares
  over 100% in total are scaled down together. The share and its direction are the client's (tooltips); the scaling
  and the joining are our choice. Where: `zone/heal_threat.ex` `split/3`. Status: designed.
- **Damage Taken Multiplier applies to every unit** (a community contribution). UnitProperty2 159-161 (Physical, Tech,
  Magic) multiply a hit after armor and before Vulnerability, crit and glance, never below 0. The properties and their
  default 1.0 are the client's; the order is our choice. This brings the client's modifier rows on both sides into
  effect: tank stances and defensive cooldowns, and creatures' own damage reductions and vulnerability debuffs. Where:
  `spell/damage_calculator.ex` `taken_multiplier/2`. Status: designed (order).
- **A knocked-down player gets up with a dive** (a community contribution). A direction pressed while knocked down
  (ClientCCStateKnockdownBreak) casts the dive of GameFormula 477-480, which costs a dash; its CCStateBreak effects
  49672-49675 are overridden to the Knockdown bit (`spell_effect_overrides.json`), so only a dive that was paid for
  gets the player up. The server refuses a break in the first 700 ms (GameFormula 614, 900 ms, less 200 ms for
  latency; the longer lockouts some knockdowns name are left to the client), and allows the dive's distance in the
  movement check only when the cast starts. Where: `zone/mobility.ex` `decide/4`. Status: designed.
- **A cast is refused by the caster's own state** (a community contribution). A player's press and a unit's activation
  are checked against Spell4Conditions (dead, in combat, stealthed) and Spell4CCConditions (the crowd-control states
  that block the spell), and refused with the client's CastResult for the state, the conditions first and then the
  lowest crowd-control state, as the client orders them. Casts a spell starts are not checked. Left to the client: the
  falling, moving, vehicle, taxi, swimming, jumping and sprinting conditions, the request field that skips a "cannot
  be" crowd-control refusal, and the school checks of Disarm, Silence and Subdue. Where: `spell/caster.ex`
  `check_caster_state/3`. Status: designed (the tables and codes are the client's).
- **Auto-attack swing timer: 1000 ms per swing**, on its own global-cooldown
  channel (GlobalCooldownEnum 2), so abilities don't wait for it. Basis: the
  GlobalCooldownEnum tables; the channel split is ours (NF applies only enum 0
  and notes "research GlobalCooldownEnum"). Where: `spell/caster.ex`
  `@gcd_own`, `@gcd_abilities`. Status: designed (value from tables, channel
  split designed).
- **A spell with GlobalCooldownEnum 3 starts no global cooldown**, whatever its
  globalCooldownId, and does not wait for one: every class innate ability's
  activate spell (the Warrior's Stance: Onslaught 46867, SpellCoolDown 109 =
  1500 ms) and 34 abilities the classes learn (SpellLevel; 32 with a row of
  250 to 1500 ms: Kick, Grapple, Power Link, Crush, Urgency, Preparation and
  the like). Basis: the client's routine that starts its global cooldown for a
  cast (0x14046afc0) returns for an enum above 1 before it reads the
  globalCooldownId, so enums 0 and 1 start one and 2 and 3 do not; a player's
  account of retail agrees (Rampage, Onslaught, Rampage with no pause). NF
  starts the global cooldown for every enum and checks it for enum 0 only.
  Enum 1 (Bum Rush, Breaching Strikes, Spatial Shift) starts the abilities'
  channel, as in the client. Where: `spell/caster.ex` `starting_channel/1`,
  `@gcd_none`. Status: derived (client).
- **Effect timing:** effects run at the earliest effect `delayTime`, so blows
  land with the animation (Kick 166 ms, Relentless Strikes 266 ms). NF ignores
  delayTime. Later delays are not staggered further. Where: `spell/caster.ex`
  `effect_delay/1`. Status: NF deviation.
- **A player's ServerSpellGo goes out when the cast goes off**, not after the effect delay.
  The client plays a spell's Go-stage visuals (the weapon trail, the swing sound) when
  ServerSpellGo arrives, while ServerSpellConfirmCast had already started the animation, so a
  Go held for the delay put them a quarter second behind the swing (Kick 166 ms, Relentless
  Strikes 266 ms). The cast keeps the skipped delay as `go_shift` and adds it back everywhere
  else, so the damage lands exactly when it did: hits land `go_shift` later, a Damage, Heal,
  DistanceDependentDamage, DistributedDamage, HealShields or DamageShields row carries it as its
  EffectInfo DelayTime (the client shows such a result after DelayTime plus its own part,
  docs/research/2026-10-22-hit-timing.md), and a proxy and ServerSpellFinish wait for it too.
  Creatures are unchanged. Side effects, by at most the effect delay of a pressed ability
  (Kick 166 ms to Smackdown 433 ms): the cast's auras and crowd control apply at the Go, the
  cooldown starts then, and a player's telegraph targets are taken then. Only a player's own
  press goes early: a spell set off for the player (a proxy, a periodic proxy, a proc, a
  designed link: `user_initiated: false`) has no swing of its own, and its delay is when it is
  due (Core Decay 3 s, the Series C heals 5 s, Insight's suit power removal 5 s, Remove
  Offense Stance 300 ms); in 1.1.1 every row of such a spell but its hits, heals and proxies
  landed the whole delay early, so it waits for its delay as before. Basis: checked in game on
  a level 3 Warrior (the trail and the sound play with the swing). Where: `spell/caster.ex`
  `start/6`, `early_go?/2`, `go_timing/3`, `target_infos/4`;
  `config :bezgelor_world, player_go_waits_for_effect_delay: true` makes a press wait too, as
  before 1.1.1. Status: designed.
- **A missile's hit lands when the missile arrives**: a Damage, Heal,
  DistanceDependentDamage, DistributedDamage, HealShields or DamageShields row
  with Spell4Effects flags 0x1, of a spell with a first client missile, takes
  its health (with the combat log and threat) after the client's flight time:
  clientDelay + birthDuration (castStage 0) + 3D distance / speedMps x 1000 +
  Spell4 minMissileSpeed; ServerSpellGo still goes out at the Go and lists the
  result (Mind Burst at 15 m: 99 + 500 + 85 ms). Basis: the client's SpellGo
  effect setup 0x1405d77a0 and flight time 0x140543460
  (docs/research/2026-10-21-missile-timing.md); NF applies every effect at the
  Go. Designed: a target that died or left the zone meanwhile takes nothing; a
  player caster who left the zone lands nothing; a creature caster that left
  the zone lands nothing, one that died meanwhile still lands it (the client
  has the hit queued); an interrupt after the Go stops nothing. The caster's
  animation event a missile waits for (modelEventIdDelayedBy) is added (next
  entry). Where: `spell/missile.ex`, `spell/hit_timing.ex`, `spell/caster.ex`
  `on_impact/6`, `zone/instance.ex` `{:spell_impact, ...}`,
  `{:creature_spell_impact, ...}`. Status: derived (timing), designed (cancel
  rules).
- **A swing's hit lands when the swing connects**: the same rows without flags
  0x1 take their health (with the combat log and threat) when the caster's
  spell animation reaches its Hit (ModelEvent 2), the time the client holds the
  number for: the spell's primary caster sequence (ModelSequenceByWeapon-swapped
  for the caster's weapon) on the caster's model, read from the M3 (a yeti's
  Default_Attack_L2R 533 ms, a garr's 667 ms; ModelEvents.json,
  `tools/tbl_extractor/model_events.py`). A missile with modelEventIdDelayedBy
  adds that event's time to its flight. Basis: 0x1405d77a0, 0x140542e70, the
  model's event lookup 0x1402f6fd0 (docs/research/2026-10-22-hit-timing.md).
  Designed: a sequence with variants (the client picks one at random per cast,
  by weight) uses the weighted mean of their times; a player's weapon is the
  class's (each class has one weapon type); swimming, hovering, flying and
  seats (ModelSequenceByMode, BySeatPosture) do not swap the sequence; a
  humanoid creature's weapon is the first weapon among its display's
  itemDisplayIds. Where: `spell/hit_timing.ex` `@class_weapons`,
  `tools/tbl_extractor/model_events.py` `hit_times/5`. Status: derived (timing),
  designed (variants, mode and seat swaps, creature weapons).
- **A cast blocked only by the global cooldown is queued** (one slot per
  channel) rather than rejected. NF rejects. Where: `spell/caster.ex`
  `queue/4`. Status: NF deviation.
- **A press of a spell whose cast bar is still running is refused**
  (SpellAlreadyCasting 0x0D to the client's object for the press; a
  continuous-casting resend without one is ignored) and the cast goes on:
  a double-tap never cancels or repeats the cast. The check comes before the
  global cooldown queue. Not for RapidTap, ChargeRelease and PressHold, whose
  presses belong to the cast. Basis: the client's own check (WildStar64.exe
  0x1403afb10) refuses a press with SpellAlreadyCasting while the current
  cast has more time left than its queue window, and queues it within the
  window; the window's length is not read yet, so the server treats it as 0.
  NF starts a second cast. Where: `spell/caster.ex` `check_not_casting/5`,
  `spell/cast_method.ex` `repress_belongs_to_cast?/1`. Status: designed
  (client check read; window unread).
- **A held class ability key is pressed again by the server: first after
  250 ms, then every 100 ms**, until the key's release, the player turning
  a casting option off (below), riding (a mount, a
  taxi, a vehicle seat), dying, or leaving the zone. With several keys held
  the last one pressed repeats, and when it comes up the one before it goes
  on. Each repeat is handled as a press (ignored while the spell is still
  cast, queued behind the global cooldown, the next tap of a RapidTap spell),
  aimed at the player's current target; a refused repeat sends no
  ServerSpellCastResult, and the release drops a repeat still queued. A repeat
  waits while a press of the player's own is queued or another ability's cast
  bar runs, so a click (the mount's button) is not cut short. Mount and recall
  slots are not repeated. Basis: the client sends ClientCastSpellContinuous
  once when the key goes down and once when it comes up, and nothing in
  between: its press function (0x1403bd3d0) returns early for a key already
  in its held list, and a server log of 2026-12-02 agrees (250 packets in
  strict press and release alternation, one key down for 0.9 s with no packet
  until its release). The client sends the release only while casting flag
  0x2 (cvar spell.holdToContinueCasting) is on, so no hold starts without it,
  and turning flag 0x8 (spell.useButtonDownForAbilities) off clears its held
  keys without releases (0x1403f7580), so either going off ends every hold
  (NexusForever's CastingOptionFlags names 0x2 and 0x8 the other way round;
  the setters 0x1403f7480 and 0x1403f7580 write the cvars). The build 6658 patch notes (May 2014) say held
  skills queue on the server and are recast when available. The first delay
  is longer than a tap (median 64 ms in that log), so a tap casts once; both
  delays are ours. First proposed in #461 (one held key, readiness polled
  every 100 ms). Where: `zone/instance.ex` `hold_cast/3`, `@held_first_ms`,
  `@held_repeat_ms`, `spell/caster.ex` `drop_held_resends/2`,
  `held_repeat_waits?/3`. Status: designed.
- **Proxied casts are not blocked by the global cooldown**; only the cast the
  player started is. NF blocks them. Where: `spell/caster.ex`
  `check_global_cooldown/4`. Status: NF deviation.
- **Telegraph rows: the rows the client never draws are the hit areas.** In
  one execution (after the phase filter), when any Spell4Telegraph row has
  TelegraphDamageFlags 0x40, only those rows select targets; the other rows
  are decals. Without a 0x40 row every row is a hit area. Telekinetic Strike
  (rows 64, 1568, 4640) and Mind Burst (64, 9760) hit once; Bolt Caster hits
  with its phase's hidden lane, not with the three drawn lanes; Ice Field and
  Trample hit with the advancing segment, not with the long decal in every
  phase. Basis: the client never draws a 0x40 row (cast-time spawner
  0x140542d90 skips 0x40 and 0x100; both targeting previews 0x1405ca010 and
  0x1405ca390 skip 0x40), so it exists only for the server; over the data, no
  0x40 row has bit 0x20 and 77% of the other rows of those spells do, and the
  hidden rows never repeat a geometry (docs/research/2026-10-13-telegraph-rows.md).
  NF adds one target per row and unit. Where: `spell/telegraph_rows.ex`
  `hit_areas/1`, called by `spell/caster.ex` `select_targets/4`; tests
  `test/combat/telegraph_rows_test.exs`, `test/spell/telegraph_rows_test.exs`.
  Status: NF deviation (derived from the client's draw code; the server rule
  itself is not in the client).
- **Without a hidden row, rows of identical geometry are one target** (shape,
  parameters, placement and facing): two preview decals (displayFlags 1 and
  2), a placement reticle (0x100) and its decal, duplicated data (Precision
  Strike, Whirling Dervish, Artillery Pulse). Rows of different geometry still
  hit separately, as in NF (Gamma Rays' three lanes). 820 of 7,753 multi-row
  executions need this. Basis: the classes' builders being tuned alike; no
  client code or retail source states it. Where: `spell/telegraph_rows.ex`
  `geometry_key/1`, `merge_identical?/1`. Status: guess (stop-gap), to confirm
  in the client.
- **Caster vital requirements and costs are checked** (Spell4
  `casterInnateRequirement`, innate costs) before the global cooldown, so an
  unaffordable cast is not queued. NF doesn't check them. Where:
  `spell/caster.ex` `check_cast/5`. Status: NF deviation.
- **Heals:** the client's effect value formula (`base_value/3`) with 95-102% variance and the healer's crit,
  no mitigation of any kind; only friendly living players, capped at missing
  health. NF has no heal handler. Where: `spell/damage_calculator.ex` `heal/4`,
  `spell/support_effects.ex`. Status: designed.
- **Ratings become chances with the client's own formula** (decompiled
  rating routine 0x140453b60): `k = datafloat0 / level x datafloat01` percent
  per point, linear to the soft cap `datafloat02`, then
  `datafloat02 + k e cos(e / (e + datafloat03) x pi/2)`, plus the base
  property, capped at `dataint01` percent. NF read the percent as a fraction
  (100x: 1500 crit rating at level 50 gave 375%) and had no soft cap; armor is
  on the curve from 0 with the school's resist added. Where:
  `spell/damage_calculator.ex` `rating_value/4`, `mitigation/2`. Status:
  NF deviation (from the client).
- **Strikethrough takes from deflect; the excess becomes armor pierce;
  pierce cuts mitigation as `1 - resist x (1 - pierce)`.** Basis: Reloaded
  "Deep Dive: Combat Stat Revamp" (reference) and a 2017 player damage model
  (greenyneko, reference, medium). Where: `calculate/4`. Status: reference.
- **Deflect critical hit (1236) takes from the attacker's crit chance;
  critical mitigation (1242, as the client maps it) shrinks the crit bonus
  as `bonus x (1 - mitigation)`.** The multiplicative reading is ours (the
  Deep Dive says it "counters crit severity"). Where: `crit/4`. Status:
  designed (formula), client (rows).
- **Vulnerability (CCState 9, a Moment of Opportunity): +50% damage taken**,
  flagged `target_vulnerable` in the combat log. Basis: the MoO spells'
  tooltip "takes 50% extra damage" (client strings 473960/1). Where:
  `calculate/4`. Status: from the client.
- **Rating percentages are kept within 0 and their formula's cap**; crit
  severity is at least 100%; ShieldMitigationMax is used within 0-100%.
  NF caps only the top, so a debuffed (negative) glance amount or shield
  share added damage and a shield could absorb a negative amount (found by
  `test/combat/damage_properties_test.exs`). Where: `spell/damage_calculator.ex`
  `rating_percent/2`, `crit/3`, `calculate/4`. Status: NF deviation.
- **Absorption:** same formula without crit; one pool per player (the largest
  unexpired grant), `durationTime` ms, taken before health. Where:
  `spell/support_effects.ex`. Status: designed.
- **ForcedMove (Gate):** moves the caster `dataBits02` metres (20) along its
  facing, height kept. Where: `spell/support_effects.ex`. Status: designed
  (data value, behaviour ours).
- **ProxyRandomExclusive:** weighted pick, so the Spellslinger auto-attack is
  50/50 Pistol Shot 1 / 2. Where: `spell/support_effects.ex`. Status: designed.
- **ModifySpellCooldown** modes and selectors, as the client applies the effect
  (WildStar64.exe 1.7.8.16042: factory 0x140718120 case 0x49, init 0x1405d9850
  copying dataBits00-03, apply 0x1405d9930 -> 0x14046b7f0 -> 0x14046b920; the
  action bar's copy 0x1405a7380). Each of the unit's running cooldowns that the
  selector (dataBits00, with dataBits01) matches gets a new remaining time from
  the mode (dataBits02) and the float dataBits03 `v`. Selector 0 its Spell4Base
  (any tier), 1 its Spell4 id (the two fields Lua `Spell:GetBaseSpellId`
  0x1405e96a0 and `Spell:GetId` 0x1405e95f0 read), 2 a spell group it is in, 3
  one of its shared cooldown ids (Spell4 spellCoolDownId00-02; that the three
  values the client reads are these columns is derived from the data: of the 68
  rows, 46 name ids only spellCoolDownId00-02 use, 17 ids only
  spellCoolDownIdGlobal uses and 5 ids used as both; every row naming a global
  one has a duration or flags 0x2, and all 13 rows with neither name ids of the
  00-02 columns). Mode
  0 `remaining x v` but never longer, 1 `remaining x v`, 2 `remaining + v` (at
  least 0), 3 `v` ms. The developers' test spells agree: 29213 "Reduces Spell
  Group by 50%" (2, mode 1, 0.5), 29214 "Reduces 29212 by 30 seconds" (1, 2,
  -30000), 29215 "Sets 29212 to 5s" (1, 3, 5000), 29216 "Reduce GCD by 50%" (3,
  0, 0.5, for 10 s). Surged Charged Shot: C1 sets 0 s, the second stage 4 s. Rows
  (selector, mode): 0/0 53, 0/2 37, 0/3 178, 1/0 11, 1/2 22, 1/3 47, 2/0 10,
  2/1 13, 2/2 76, 2/3 6, 3/0 26, 3/2 10, 3/3 32, and one malformed row (29191,
  mode 219). The new cooldowns are sent after ServerSpellGo, since the client
  applies the effect itself when the Go lists it. Not yet modelled: a row with a
  duration or Spell4Effects flags 0x2 (Well Equipped, Stalwart, Technician,
  timed GCD reductions) also stays on the unit while it lasts and changes
  cooldowns as they start (0x14046a890, also used by `Spell:GetCooldownTime`);
  global cooldowns aren't matched by selector 3. Where:
  `spell/cooldown_modifier.ex`, `spell/caster.ex` `modify_cooldowns/3`. Status:
  from the client (modes, selectors 0-2), derived (selector 3's columns).
- **AMP property effects on other spells** (`docs/design/amp-spell-effects.md`).
  Four UnitProperty2 values that AMP augment spells modify are read by the spell
  system, each a multiplier that defaults to 1.0 (so no AMP, no change):
  136 CooldownReductionModifier scales a spell's own Spell4 cooldown (rounded;
  0 starts none; not the global cooldown, charges or ModifySpellCooldown);
  135 FocusCostModifier scales Focus costs only (the client's Character window
  shows it times 100); 162 HealingMultiplierOutgoing (healer) and 163
  HealingMultiplierIncoming (healed unit) scale what a Heal effect restores,
  after the crit (not HealShields or absorbs). Which spells each applies to is
  our reading of the property names; no table or client text lists them. Where:
  `spell/caster.ex` `start_cooldown/4`, `spell/vital.ex` `scale_costs/2`,
  `spell/damage_calculator.ex` `heal/4`. Status: designed (values from the
  tables, scope ours).
- **Spell search margin: 20 units** beyond a telegraph's radius when
  collecting candidate targets. Where: `spell/caster.ex` `@search_margin`.
  Status: designed, to tune.
- **Multi-tap (threshold) spells:** Update is sent with the new stage index (1
  after the first tap); after the last row Update then Clear; taps use the
  normal global cooldown (and queue); the cooldown starts on Clear. NF has
  only the packet models. Where: `spell/caster.ex`, see
  `docs/research/2026-10-10-spell-thresholds.md`. Status: designed, awaiting
  client check.
- **ChargeRelease:** the current stage fires 200 ms after the key is released
  unless pressed again (guards against the client's press/release pairs about
  100 ms apart). NF ignores releases. Where: `spell/caster.ex`
  `@release_grace`. Status: designed.
- **Default attack** follows the client: the Class table's
  `spell4IdAttackPrimary00` with a weapon in slot 16, else
  `spell4IdAttackUnarmed00`. NF reads the packet and does nothing. Where:
  `spell/default_attack.ex`. Status: designed (from client decomp).
- **Esper and Engineer default attacks hold their own cooldown** (2026-12-01, reports 247, 258). Spell4 960 and
  40510 have no global cooldown id, so each holds its own global cooldown channel (enum 2) for the longer of the
  cast builder's global cooldown and its cast bar (1250 ms; Psychic Frenzy 750 ms). A press inside the hold is
  queued without a reply. Basis: the other classes' default attacks share their builder's global cooldown id; the
  client's own pacing of these two is not read. Where: `spell/caster.ex` `paces_builder?/2`, `builder_hold/1`.
  Status: designed.
- **UnderSpell (15) and Spell221 prerequisites:** 221 is read as "on the
  Limited Action Set" (from the Warrior auto-attack's proxy chain); UnderSpell
  reads the unit's auras (the aura framework, see "Spells: auras and
  effects"). Where: `spell/prerequisite.ex`. Status: designed.
- **InCombat prerequisite (28)** is evaluated (NF has no handler): players are
  "in combat" while on a creature's threat list. Where: `spell/prerequisite.ex`,
  `zone/instance.ex` `update_players_in_combat/1`. Status: designed.
- **Property modifiers end with their aura.** NF never removes them. Where:
  `spell/property_modifiers.ex`. Status: NF deviation.
- **Hit radius: the model's, else the display's, else 1.0.** Creature2ModelInfo.hitRadius x modelScale when the
  creature's model row exists (creature2ModelInfoId > 0). Otherwise Creature2DisplayInfo.hitRadius x the
  display's scale x modelScale, the display of its group's first entry (the weight-0 pick; a spawn picks by
  weight, and the spawn's own display is not known here). A hit radius of 0 in a row that exists is data, not
  a gap: invisible casters and ground effects are points (Kraggar Cloud 26762, Infused Ground 57144 and the
  Eldan Tower 57042 have 0 and keep it). 1.0 (NF's default) only when neither row exists. Where:
  `spell/unit.ex` (`hit_radius/1`), also used by `Zone.SpeedPads` and `Zone.PassThrough`. Status: derived
  (the data) / designed (the first-entry pick).
- **Player max health in ServerEntityCreate is `200 + 50 x level`**, a
  "simple formula for now", while the zone's authoritative value comes from
  `PlayerProperties` (BaseHealth 200 per level plus gear). The two disagree, so
  the client's own health ceiling is not the server's. Where:
  `bezgelor_protocol/packets/world/server_entity_create.ex`. Status: designed
  placeholder, to replace (see inventory research TODO on
  ServerEntityPropertiesUpdate).

- **Lifesteal heals for its share of what a hit takes off health and
  shield.** A player's lifesteal (RatingLifesteal 25 over BaseLifesteal 137
  through GameFormula 1233, the value the character sheet shows) heals the
  player for that share of each hit's damage to the victim's health and
  shield, direct hits and damage-over-time ticks alike. What an absorb takes
  and overkill do not count. The heal is capped at full health and a dead
  player gets none. Creatures' lifesteal is not applied. Each such hit sends
  the client's own LifeSteal combat log entry (type 9: the unit, the health
  stolen and an absorption of 0, which the client's parser reads whole) with
  the whole share, as retail did after every player hit (#473's captures).
  Whether the client also shows a floating heal number for it was not checked
  in a client.
  Before, lifesteal was computed and never
  healed (the Stalker's +5%, a player report). Basis: the stat's meaning is the
  client's; which part of a hit counts, and leaving creatures out, are ours.
  Where: `Spell.Caster` `lifesteal_heal/2`, `Spell.DamageCalculator.lifesteal/1`.
  Status: designed.

## Spells: auras and effects

- **Multi-Hit** (2026-12-04). Chance and share come from the client's rating formulas (UnitProperty2 29 and 154,
  60 and 112); trigger 251 fires on one. Ours: the extra hit is a share of the hit before the critical roll, after
  armor, damage-taken and Vulnerability; it lands after the main hit on what the absorb and health have left; it does
  not use the shield or glance; PvP scaling applies to it; damage-over-time ticks do not Multi-Hit. Besides the hit's additional result in
  ServerSpellGo it has its own combat log entry (the client's CombatLogMultiHit, type 6, laid out as the damage
  entry), with combat result Hit; when it is the killing blow, its entry and not the main hit's says so. Where:
  `Spell.DamageCalculator`, `Spell.Caster`, `ServerCombatLog`. Status: designed (the rules, and that the entry is
  sent for every Multi-Hit), client (the formulas and the entry's layout).

- **Crowd control lasts the holder's CC duration factor, and none at 0.** A
  crowd control's duration on a unit is multiplied by its factor: property 165
  (CC Duration Modifier, 1.0 by default) less its CC resilience (GameFormula
  1274 on Rating CC Resilience 64, at most 40 %), clamped to 0..2.0, as the
  client computes it (0x140466000). Designed: a factor that leaves less than
  1 ms (0: maximum resilience with every modifier that lowers it) puts no state
  on, because an aura of 0 ms lasts until removed; every CC state is scaled,
  DisableCinematic (26) and AbilityRestriction (27) included (the client's text
  531940 says every crowd control; retail is not known for those two); the
  SpellGo still shows the table's duration as the time remaining. Where:
  `Spell.CCResilience`, `Spell.AuraEffects` (CCStateSet). Status: client
  formula; the zero case and states 26 and 27 designed. First proposed in #450.
- **Sleep breaks on damage, other crowd control does not:** a hit or a
  damage-over-time tick that takes health off a unit (player or creature)
  under Sleep (CCState 1) removes that Sleep effect, and only it: the cast's
  other lasting effects and any other crowd control stay. Basis: CCStates
  `defaultBreakProbability` is 1.0 for Sleep and 0 for the other 27 states,
  and the client's tooltips for Sleep, which say any damage wakes the target
  (texts 14341, 77509 and 192082). Designed: a hit an absorb shield takes whole deals 0 and does not
  wake (the tooltips can be read either way); script damage
  (`zone/instance.ex` `script_effect({:damage, ...})`) bypasses the caster and
  does not wake; the probability is not drawn (only 1.0 and 0 occur) and the
  rule is coded for Sleep rather than read from CCStates. Where:
  `spell/caster.ex` `cc_breaks/2`, `zone/instance.ex` `run_periodic_auras/2`.
  Status: client table and text; absorbed hits and script damage designed.
  First proposed in #451.
- **Movement cancels only a Stationary cast:** a cast is cancelled by the
  caster's movement (CastResult CasterMovement) only when its spell has
  Spell4 propertyFlags 0x200, for every cast method: a single cast still in
  its cast time, a channel, a multiphase cast. Every other cast (a "Mobile"
  one) goes on while the caster moves. With 0x200 about 2,230 single cast-time
  spells and 700 channel or multiphase spells are Stationary: among class rows
  Gather Focus (39330, 3 s), Meditate (32818, a channel), Rapid Fire's tap
  76431 and Charged Shot's 34721; also the 2 s Generic Quest Spell 1817 (on
  3,652 units), quest activations such as 34512 and 34493, and the mount and
  hoverboard summons (propertyFlags 0x608, which the tooltip calls Stationary
  too). Mobile, they pulse while the caster runs: Discharge, Emission, Quantum
  Cascade, Electrocute, Flak Cannon, Particle Ejector, Whirlwind, Soothe,
  Preparation, Target Acquisition (0x40 without 0x200; until 2026-12-03 the
  server read 0x40 and cancelled them). The Esper's Telekinetic Strike (19102,
  1.25 s) has neither and stays Mobile. A unit's activate spell follows that spell's own flag:
  the unit's Creature2 overrides (its cast time, text, ranges and visual group,
  the client's record built at 0x140561040 and applied at 0x14053d1f0) carry no
  movement rule. A ClientSideInteraction window still open is left to the
  client, which fails it when the player strays. Basis: the client's own label.
  Its tooltip (ToolTips.lua, "Mobility") calls every spell with a cast time
  "Stationary" when Spell:IsMovingInterrupted is true and "Mobile" otherwise.
  That function (0x1405ee7b0) returns bit 0x40 of a runtime word, not of the
  table column: the client builds the word from the Spell4 row's propertyFlags
  (+0x160) and uiFlags (+0x164) with the bits remapped (0x1405688f6-0x140568cf3),
  and runtime 0x40 is propertyFlags bit 9, 0x200 (`shr 9; shl 6` at
  0x1405689b2). The table's 0x40 becomes runtime 0x20, which the cast queue
  reads (0x1403afc0c), and 0x400 becomes runtime 0x80, which no movement code
  was found to read; so a mount summon is Stationary like any other 0x200
  spell. Read as 0x40 until 2026-12-03 (#462 found the error). The client never
  cancels a cast for movement itself (its ClientSpellStopCast senders
  0x14039cc30 and 0x14039cce0 pass SpellCancelled, SpellInterrupted or 0, never
  CasterMovement). The owner approved following that label (2026-10-21,
  bez-i8x: "If it's marked mobile then it shouldn't be cancelled while if
  stationary, it should"). NexusForever cancels every cast with a cast time.
  The data: Spell4Casting.json keeps a row with a cost, 0x200 or 0x40
  (`tools/tbl_extractor/extract_game_data.py`); a data directory extracted
  before 2026-12-03 lacks the 0x200-only rows, and those spells read as Mobile
  until it is extracted again. Where: `spell/caster.ex` `moved/3`
  (`interrupted_by_movement?/1`), `spell/cast_method.ex`
  `moving_interrupted?/1`. Status: derived (the client's Mobile/Stationary
  label), user decision.
- **A Stationary cast pressed while moving goes off:** a cast that movement
  cancels (above; Meditate's channel 32818, or Gather Focus 39330) is not cancelled by
  movement in its first **1000 ms**, nor afterwards by drift that keeps the
  caster within **1.0 m** (horizontal) of where it stood when that grace ended;
  moving further cancels it. Basis: the owner's call (2026-10-19, bez-vzd): a
  press made while running died on the next movement packet with its global
  cooldown spent; the game leans towards the fight, so no refusal and no
  stop-start. Where: `stationary_cast_grace_ms` and `stationary_cast_drift_m`
  (config, `spell/caster.ex` `moved/3`). Status: designed, to tune.
- **Stack types (Spell4StackGroup.stackTypeEnum):** 0 and 2 count a group's
  applications per caster, 1 and 3 across casters; 4 and 5 (and group 2, the
  default for 26,699 spells) don't group. Upgraded Bolster (group 2410) counts
  per caster because its type-60 cast prerequisite limits only that caster's
  stacks. Each upgraded Bolster cast keeps its own tick and expiry timers up
  to the group's two-application cap. Other same-spell reapplications replace
  the earlier application, carrying one more stack up to stackCap. A cast
  competing for a full group's slot replaces the lowest stackPriority (oldest
  first) or is refused when everything there outranks it. Basis: how the tables use the
  types (debuffs from several players are type 1, self buffs type 0); no
  client or NF source names them. Where: `spell/auras.ex` `rule/1`,
  `add_application/3`. Status: designed.
- **A stack is carried by the newest cast:** the old application's buff is
  removed (ServerSpellBuffRemove) and the new one gets the count
  (ServerSpellBuffsUpdate). Where: `spell/auras.ex`, `spell/aura_packets.ex`.
  Status: designed (client handlers 0x1405a5980 / 0x1405a5aa0 read for the
  packet semantics).
- **ServerSpellBuffRemove only when a cast's last aura on a unit goes**; an
  aura that ends early while others of its cast stay is left to the client's
  own TimeRemaining. Where: `spell/aura_packets.ex`. Status: designed.
- **Effect flag 0x2 means "lasts until removed"** when durationTime is 0
  (8,694 UnitPropertyModifier, 3,390 Fluff, 2,637 Proc rows: stance
  passives, Spell Surge's buff). Where: `spell/aura_effects.ex` `lasting?/1`.
  Status: designed (from the tables).
- **An until-removed effect of a spell that has a duration lasts the
  spell's duration** (Spell4.spellDuration: Aura cast method fields such as
  Nullifier's 6 s field, whose periodic proxy is flagged 0x2). Read
  literally, every field kept damaging forever (found by the level 15 e2e
  run). Where: `spell/aura_effects.ex` `bounded/2`. Status: designed.
  The periodic Damage and Transference rows of such fields (a tickTime, no
  durationTime, flag 0x2: 519 rows, 81 of player abilities, all of the Aura
  cast method, such as Telekinetic Storm's 7 s, Pyrokinetic Flame's 6 s and
  Unsteady Miasma's 3 s) are bounded the same way and tick as a
  damage-over-time aura on each unit the field hit when it was cast; read
  without a durationTime they were taken for an instant hit and struck once.
  A unit that walks into the field later is not hit (the field does not pick
  its targets again each tick). A spell of endless duration (0xFFFFFFFF,
  158 such rows) keeps its single hit. Where: `spell/caster.ex`
  `bound_periodic_damage/2`. Status: designed.
- **A player's Proxy waits out its delayTime** (beyond the earliest effect
  delay its spell already waited): the proxied spell is cast that much later,
  from wherever the player then stands; a player who died, left the zone or
  logged out meanwhile casts nothing. Basis: Spell4Effects delayTime on Proxy
  rows (Leap's ForcedMove 43051 proxies its landing hit 43046 at 700 ms, the
  jump takes 500 ms, the landing camera shake VisualEffect 23920 has
  startDelay 700); the tables give no cancel rule, so death, logout and zone
  change dropping it is ours. Where: `spell/caster.ex` `delays_proxies?/1`,
  `zone/instance.ex` `{:spell_delayed_cast, ...}`. Status: derived (timing),
  designed (cancel rule). Creatures still need the `delay_proxies` opt-in
  (#303).
- **Cast ids (ServerUniqueId) come from one server-wide sequence, wrapped to
  1..2^32-1**: every caster, player or creature, in every zone, takes the next
  value of the VM's monotonic unique integer (shared with effect ids, so ids are
  not consecutive). Basis: the client keeps all spell objects in one map keyed by
  this id (0x140561c30) and re-uses an object when a ServerSpellStart repeats an id
  (0x140561780), replaying the old spell's visuals on the old caster;
  NexusForever's GlobalSpellManager.NextCastingId is one counter too. The
  wrap past 2^32-1 (skipping 0) is ours; NexusForever's uint would wrap to 0.
  Where: `spell/caster.ex` `next_cast_id/0`. Status: derived (one sequence),
  designed (the wrap).
- **ServerSpellFinish for a single cast after its effects ran their course, its
  auras are gone and its threshold window closed** (#392): after the last
  execution, the longest Spell4Effects delayTime + durationTime of its rows (a
  ForcedMove row counts its move time, dataBits03; a row that lands as an aura only
  its delay, the aura itself is waited for), less the delay the execution already
  waited, capped at 60 s; then, if a unit still holds an aura of the cast,
  again 100 ms after the latest of them should expire, or every 30 s while one
  lasts until removed; a cast that opened a threshold window (Relentless Strikes,
  Charged Shot) waits for the window's close, and a cast waits for the casts its
  Proxy effects started (Leap's press, jump and landing end together after the
  landing). Instant hits finish at once. Basis:
  the client drops a spell object only on Finish, Interrupted, the last target's
  BuffRemove, a failed CastResult or the caster's removal (no timeout); Finish
  (0x14053e1b0 reason 8) detaches the visuals without stopping them (0x14053ff40)
  but drops every target entry, the buffs the Go listed included, as BuffRemove does
  per unit (0x1407177b0). NexusForever leaves its Finish commented out with a TODO
  to wait for the effects' durations. The cap, the 100 ms margin, the 30 s
  re-check and waiting for proxied casts (a precaution for the 0x4000000 list at
  unit +0x15f8, 0x14053dd00 / 0x14053ff40) are ours. Channels and multiphase casts keep their Finish at the last
  execution, as before. Where: `spell/caster.ex` `finish_hold/1`,
  `finish_due/4`, `zone/spell_finish.ex`. Status: derived (when), guess (cap,
  margin, re-check, waiting for proxied casts).
- **A player's own ability press is answered with ServerSpellConfirmCast, not
  ServerSpellStart** (#393): a ClientCastSpell with a client cast id, cast as the
  very spell pressed or its class mechanic's alternate (a Spell Surge press), gets
  ServerSpellConfirmCast to the caster (client id, cast
  id, primary target, position, yaw, initial and telegraph positions) and
  ServerSpellStart to everyone else. Threshold taps, ChargeRelease stages,
  ClientCastSpellContinuous and all other casts keep
  ServerSpellStart. Basis: the client makes its own spell object when it sends the
  cast (0x1403988d0 -> 0x140561780, id from its local counter set in 0x14053c500)
  and ConfirmCast binds and starts it (0x1405a4e60 -> 0x14055de80, 0x14053dd00);
  a Start makes a second object and leaves the first in the pending list;
  NexusForever's message notes say the server confirms client casts with it and
  that its first field is the ClientCastSpell id. The third field is stored as the
  spell's primary target (spell +0x158), sent as ServerSpellStart's would be. Which
  casts are left on Start (another spell than the one the client predicted) is
  ours. Where: `spell/caster.ex` `start_packets/5`, `confirm_cast?/3`,
  `handler/cast_spell_handler.ex` (`config :bezgelor_world, confirm_own_casts`).
  Status: derived, to tune in the client (#396).
- **ServerSpellGo TargetInfo flags: 0x4 on every unit the spell targets; the
  caster's entry only when it is the target; CombatResult Critical (1) for a
  critical hit** (#394): the unit's selection flags (caster 0x1, primary 0x2,
  telegraph 0x4) with 0x4 added for any unit other than the caster, and 0x2|0x4 on
  the caster's entry when a self-or-ally spell lands on it or every effect row of
  the spell aims at the caster. Basis: the client plays target visuals (hit
  reactions, impacts) on a TargetInfo unit only for flags & 0x4 (0x140541130), and
  16,218 spells with such visuals reach their target only as the primary target,
  so retail must have set 0x4 on primary targets too; self-only spells (Absorption
  Shield, Tactical Retreat) carry target visuals, mixed ones (Brawler Rush: a
  ForcedMove on the caster, damage on the target) would play the hit on the
  caster. The client picks the critical stage for a CombatResult 1 entry on the
  primary target (0x14053e5a0). NexusForever writes 1 and Hit. Where:
  `spell/caster.ex` `target_info_flags/3`, `target_combat_result/1`. Status:
  derived (the 0x4 bit), guess (bits 0x1/0x2 kept, the caster rule).
- **A periodic Proxy casts dataBits01 each tick** (dataBits00, when set, once
  on landing): Volatile Injection's gain (78061) and the Juggernaut stance's
  5 s proxy only fill dataBits01. Where: `spell/aura_effects.ex`. Status:
  designed (from the tables).
- **Proc triggers** (Spell4Effects 14 dataBits00): 0 holder died, 12 dealt
  damage, 16 took damage, 20 landed a heal (on itself or another, a heal over
  time's ticks too, even at full health: designed), 44 left combat, 51 avoided an attack, 145 landed a
  critical hit or heal (direct ones: periodic ticks do not fire it), 217 / 218
  entered / left stealth; other triggers never fire. Target dataBits03 4 and
  12 are the event's other unit, else the holder; dataBits02 chance. Basis:
  proc and target spell names (see `spell/procs.ex`; for 12 the AMP tooltips,
  Debilitative Armor's "apply an Expose to your attacker"); for 145, the
  tooltips of the 117 rows that use it (Pyropulse, Probing Strike, Reactive
  Armor: "critical hit or heal"). Where: `spell/procs.ex`. Status: designed.
- **How often a proc fires**: at most dataBits05 times (at least once) in a
  window of dataBits04 ms that opens at its first firing; 0xFFFFFFFF is no
  window and no limit; a proc is never used up. Basis: the client's tooltips
  ("This can only occur $(eff=91364.data05rawint) times every
  $(eff=91364.data04ms)s", "Can occur ... data05 times every ... data04"; 334
  print dataBits04 alone as "Can only occur every Ns"); no row has a dataBits05
  of 0, so it is not "charges, 0 unlimited"; 0xFFFFFFFF rows say "Whenever you
  kill an enemy". That the window opens at the first firing (not a sliding
  one) is designed. Where: `spell/auras.ex` `proc_ready?/2`, `proc_fired/3`.
  Status: derived.
- **Proc conditions**: dataBits06 is a Prerequisite tested on the proc's
  target, dataBits09 one tested on the holder, each with the event's other
  unit as the other side; a type with no rule here is not met, so the proc
  does not fire. Basis: the AMP tooltips (Bloodlust "a foe below 20% health"
  44179 in 06; Cornered "Dropping below 30% health" 24618 in 09; Strike Me
  Once... "while Sprinting" 24723 in 09; Debilitative Armor "from a player"
  1050 in 06, its target the attacker). Where: `spell/procs.ex`. Status:
  derived.
- **The spells that set a proc off** (dataBits07 a selector, dataBits08 an
  id): 0 a Spell4Base, 1 a Spell4, 2 a spell group, as ModifySpellCooldown's
  selector (read from the client's code, `spell/cooldown_modifier.ex`); 0 and
  0 is any spell. A hit matches when the Spell4 that landed or the cast its
  chain began with (the ability a proxy came from) matches; an event without a
  spell (death, stealth, leaving combat) sets off only procs that name none.
  Basis: the ids under each selector are rows of that table, and the groups
  fit the AMP tooltips (Trigger Fingers' "Quick Draw or Rapid Fire" is group
  558, Laceration's "sword attacks" 300, The Humanity's "Finisher" 236;
  "When you take direct damage" is group 333 in 129693). Where:
  `spell/procs.ex` `set_off?/2`. Status: derived.
- **Procs do not set off procs**: a hit from a spell one of the attacker's own
  procs cast (the proc's spell, or one with it as root) fires no procs, the
  attacker's or the victim's (dealt, took, critical, avoided). Basis: none in
  the client or NexusForever; without it Entrapment's damage proc (79864, no
  spells named) and Precision's (70985, in its own group 463) would set
  themselves off, and two damage procs could set each other off. Where:
  `spell/procs.ex` `from_proc?/2`, `zone/instance.ex` `damage_procs/4`. Status:
  designed.
- **Class On Start passives: the Warrior's (46707), and the Multi-Hit rows of
  the Engineer's (58450) and the Medic's (52081)**, on world entry with the
  AMP and stance passives (their procs, as every proc, are never used up).
  The Warrior's trigger-145 row gives Breaching Strikes' Fluff 54378, which
  the ability's cast prerequisite 22726 asks for. The Medic's trigger-251 row
  (130893) gives Atomize's Fluff 54913 (prerequisite 22952) while Atomize is
  on the action set; the Engineer's (139875) casts 58451 on its own
  condition. Nothing else grants these Fluffs. On the Engineer's and Medic's
  passives only trigger 251 fires: their other rows on triggers the server
  fires would give every character tier effects (Gamma Rays' tier-8 actuator
  names only its spells and no condition on the holder). Esper 75261, Stalker
  70634 and Spellslinger 69704 have no trigger-251 row and are not cast.
  Basis: Spell4 "<Class> - On Start" and Spell4Base spellClass 40; that retail
  cast them on entry is not shown by any table or capture (first proposed in
  #460, "retail packet data", not supplied). Where: `zone/spec_hooks.ex`
  `@class_start`, `spell/procs.ex` `@only_triggers`. Status: designed.
- **ForcedMove kinds (dataBits00):** 0, 1, 3 along the caster's facing; 4, 12
  away (the caster backwards, others away from the caster); 9, 10 to the
  primary target (the caster) or pulled to the caster (others); 8, 13 pulled;
  others nothing. Only hostile creatures are pushed or pulled. Where:
  `spell/support_effects.ex` `self_move/4`, `target_move/4`. Status:
  designed (from how the tables use the kinds).
- **Interrupting crowd control** (Stun, Sleep, Silence, Polymorph, Fear,
  Hold, Knockdown, Disorient, Disable, Blind, Knockback, Pushback, Pull,
  PositionSwitch, Interrupt, Subdue) uses a point of interrupt armor and is
  blocked while any is left; the rest never uses armor. Where:
  `spell/interrupt_armor.ex` `@interrupts`. Status: designed.
- **Interrupt armor recharges a point every InterruptArmor_RechargeTime
  (property 45) after the last point was taken, RechargeCount (46) points
  at a time; 5000 ms when the creature has no value** (CreatureLevel leaves
  45 at 0; Creature2OverrideProperties, not extracted, most often sets 5000).
  Retail: "IA regenerates very quickly; dump your CC all at once" (fan wiki,
  Carbine loading tip). Evade restores it to full. Where: `zone/creatures.ex`
  `recharge_armor/2`, `@default_recharge_ms`. Status: designed, to tune.
- **Moment of Opportunity:** a creature whose cast with a cast bar is
  interrupted by CC casts "MoO - 4s" (Spell4 30334: Vulnerability on itself
  for 4 s, 2.5 s for difficulty 6 by its own prerequisites); the cast's
  viewers get ServerSpellFinish. Vulnerability stops the creature acting.
  Basis: retail MoO (stunned, purple bar, +50% damage; reference); the spell
  choice (the data's only non-dungeon MoO) and the Finish packet are ours.
  Where: `zone/combat_hooks.ex`, `zone/creature_combat.ex` `@cc_incapacitate`.
  Status: designed.
- **A Moment of Opportunity names the creature itself as its target**, so a
  MoO spell whose rows aim at the primary target lands (the tutorial turrets'
  85472, targetFlags 2; "MoO - 4s" aims at the caster); and a Proxy row of a
  creature's self-named cast that aims at the primary target (not the caster)
  and meets its target prerequisite proxies its spell naming the creature too
  (85472's delayed Turret Immune). Other proxies keep no target: the Proxy
  effect doesn't check prerequisiteIdTargetApply (966 rows, many of
  unhandled types), and passing the target on more widely let the Ultimate
  Protogames' Elemental Master put on gated buffs. Where:
  `zone/combat_hooks.ex`, `spell/caster.ex` `self_proxy?/3`. Status: designed.
- **A ground-targeted cast goes off at the point the player placed**
  (Spell4TargetMechanics targetType 4: ClientMoveToCast, ClientCastObjectiveAbility and
  ClientItemUse carry it): its target-placed telegraphs (targetTypeFlags 0x2) are placed and
  hit there, and ServerSpellStart's FieldPosition, ServerSpellConfirmCast's Position and
  ServerSpellGo's PrimaryDestination name it. Basis: the client's senders (0x14039ab8c,
  0x14039b8f4, 0x140399131) and its telegraph placement (0x140541130 -> 0x140543630 draws such
  a spell's target-placed shapes at the spell's field position):
  docs/research/2026-10-21-ground-targeted-casts.md. Ours: a point more than the spell's range
  **plus 5 m** from the caster is pulled back onto that circle (the client checks the range
  itself; the server checks no other cast's range); and a ground cast whose spell names no
  positional unit (next entry) and is aimed at no unit runs its Proxy rows aimed at the primary
  target once, at the point. A proxy at the caster or at no unit inherits the point. Where:
  `spell/caster.ex` `ground_position/3`, `@ground_reach_margin`, `ground_proxies/5`,
  `with_ground_position/3`. Status: designed.
- **A ground cast's field unit lives as long as its cast, at most 60 s, and is no unit's target
  but its own cast's**: a player's ground-targeted cast whose Spell4Base names a
  `creature2IdPositionalAoe` (Creature2 4064, 12045, 16623: "Invisible Unit for Field Spell
  Visuals", a Simple entity drawn as `InvisibleMan.m3`) spawns that unit at the point, facing as
  the caster, as the cast's primary target (ServerSpellStart's and ServerSpellConfirmCast's
  PrimaryTargetId; the client sends missiles with targetFlags 0x2 to it, 0x140545760, so Fear
  Fetish's water ball flies to the point). Ours: it goes when its cast's ServerSpellFinish goes
  out or the cast ends without running (retail's lifetime is not in the data), and at the latest
  **60 s** after it appeared (a caster who left); no telegraph or AoE takes it, it is not among
  the units a spell is said to have hit (quest SpellSuccess), and the casts its cast proxies at it
  carry it and the point on. Basis: docs/research/2026-10-21-ground-targeted-casts.md, "The
  field unit". Where: `spell/field_unit.ex` (`@max_lifetime_ms`), `spell/caster.ex`
  `field_unit/4`, `field_unit_gone/1`, `zone/instance.ex` `spawn_field_unit/2`. Status: designed.
- **An area spell takes at most its AoE target count, the units it is for, by its selection rule**
  (bez-l2d4). The data (derived): Spell4 `spell4AoeTargetConstraintsId` names a
  Spell4AoeTargetConstraints row whose `targetCount` the tooltips print as `$(spell=N.aoeTc)`
  (Mending Probes 41333, "yourself and $(spell=41333.aoeTc) allies": row 454, 4; 1,603 tooltip
  uses); the caster is the rows' caster target (0x1), not one of the count, so "yourself and 4
  allies" is five units. `targetSelection` is the client's `Spell.CodeEnumAOESelectionType`
  (WildStar64.exe 0x1405e8230: None 0, Closest 1, Furthest 2, Random 3, LowestAbsoluteHealth 4,
  MissingMostHealth 5), and the tooltips agree (Crisis Wave 5 "prioritizing allies missing the most
  health", Collapse 2 "the furthest foes", Energy Barrage 3 "random targets"); Mending Probes is
  1, Closest: its tooltip does not say lowest health. Spell4 `prerequisiteIdAoePreferredTarget`
  (73 spells) names whom to take first: Mending Probes' 43686 is "no spell of group 743 (its own
  HoT) cast by this caster" (Prerequisite type 130). Ours (designed): the units counted are those
  the spell is for (rows that only harm: foes; only heal: allies; else Spell4TargetMechanics flags
  0x10 foes, 0x8 allies; else any); preferred units first, then by `targetSelection`, ties to the
  nearer unit, then the lower guid; distances from the cast's point, else the caster; per
  execution (a channel's pulse chooses again; a heal or damage over time stays on the units its
  cast took). The client only reports these values (`Spell:GetAOETargetInfo`): which units retail
  took is not in it. Where: `spell/aoe_targets.ex` (`choose/5`, `order/3`, `disposition/1`), called
  by `spell/caster.ex` `select_targets/4`. Status: designed (the count and the order's meaning
  derived; whom it counts, the ties and the origin a guess).
- **A cast the server makes at another unit names that unit as its primary target** (bez-njow,
  Mending Probes): the Proxy row of 41333 casts the HoT 41334 at the Medic and at each ally it took;
  the HoT's missile (Spell4ClientMissile 5333, revolver, `originUnitEnum` 0, `targetFlags` 0x2) is
  sent by the client from the caster to ServerSpellStart's PrimaryTargetId (0x140545760), which was
  the caster for every ally's cast, so every probe circled the Medic. Now a server-made cast
  (`user_initiated` false: proxies, periodic proxies) at a unit other than the caster names it; a
  player's press keeps naming the caster (NexusForever). That retail named the ally is inferred from
  the client's missile rule, not captured. Where: `spell/caster.ex` `primary_target/2`;
  docs/research/2026-10-23-mending-probes.md. Status: derived (the client's rule) / inferred (retail's value).
- **A cast placed at a point with no telegraph takes its telegraph targets by its AoE target
  constraints** (Spell4 spell4AoeTargetConstraintsId: Tether Mine's tether 38861, 1 unit in 0-5
  m; Eldan EMP's 34169, 3 units in 0-5 m): the units within the row's range of the point and
  arc of the caster's facing, chosen as above (the units the spell is for, its selection rule, at
  most `targetCount`); casts without a point keep the strict reading (no telegraph, no telegraph
  targets). Basis: the rows and the tooltips ("The first foe that walks into the mine will be
  Tethered"); Tether's constraints (108) have `targetSelection` 1, as 457 of the 690 rows, and its
  base names no AoE TargetGroup. Where: `spell/aoe_targets.ex`. Status: designed.
- **A SummonTrap's mine waits at the point and its owner casts its spell at the first foe**:
  SummonTrap (0x6A, no NexusForever handler) places dataBits00's Creature2 where the row lands
  (the field unit) for durationTime (Tether Mine: 26850 for 30 s), armed after dataBits02 ms,
  noticing the nearest unit its owner may hurt within dataBits04 (a float: 5.2 m); then the
  **owner** casts dataBits01 (38861) at that unit, placed at the trap and from it (the cast's
  `origin_unit`), and the trap is **spent** (one foe per mine, from the tooltip): it stays, set
  off no more, for the **longest durationTime of its spell's effects** (Tether Mine: the 7.5 s
  Tether, so the tether keeps its anchor), then goes. It also goes when its owner leaves the
  zone. dataBits05 is read (from the data: a Prerequisite the unit that sets it off must meet;
  Tether Mine's 29445 keeps class pets out, Prerequisite type 44 InTargetGroup); dataBits03 and
  dataBits06 to dataBits08 (flags, none set on Tether Mine) are not read; the trap's duration does
  not hold its cast's ServerSpellFinish. Basis: the 64 SummonTrap rows and Tether Mine's tooltip
  (311984). Where: `spell/traps.ex`, `zone/traps.ex`. Status: designed.
- **A Tether is anchored on the unit its cast comes from, and cuts a creature's moves at its
  circle**: from the client, CCState 20's length is the CCStateSet row's CCStateAdditionalData
  (dataBits07) `dataFloat00`, else GameFormula 988 (10 m; 0x45de60), and the client holds its own
  player within it of the unit ServerEntityCCTetherUnit names (0x1403ed870, 0x3a5583). Ours: the
  anchor is the trap that set the cast off (Tether Mine's mine, 3 m), else the caster, at its
  position **when the tether lands**; the tethered player is sent ServerEntityCCTetherUnit; a
  tethered creature's combat, evade and scripted moves end at the circle (measured on the ground),
  so one caught outside it can only move inwards. Basis: `spell/tether.ex`'s evidence. Where:
  `spell/tether.ex`, `zone/creature_combat.ex` `move/5`, `zone/player_auras.ex`. Status: designed.
- **A SummonCreature's creatures stand where the row puts them, for its duration, on the
  summoner's side**: SummonCreature (0x15, no NexusForever handler) puts dataBits02 of dataBits00's
  Creature2 where the row lands (Fear Fetish Mojo: 31530 at the field unit for 10 s). Ours: each
  **dataBits03-dataBits04 m** away (a random distance between them) in the direction
  **dataBits05 degrees round from the caster's facing**, facing as the caster, on the summoner's
  faction and level; a **player's** creatures start no fight (passive), a **creature's** join its
  fight on its target; a row with no durationTime lasts **300 s**; they go when the duration
  runs out, the summoner leaves the zone, or (put into a creature's fight) that fight ends: the
  summoner evades and resets, dies or is gone. A creature with a **creature script** (an
  encounter) puts none: its script places its adds on its own timings and spots and clears them
  on a reset, so its SummonCreature rows are left to it. dataBits01 and dataBits06 to dataBits09
  are not read.
  The row's durationTime still holds the cast's ServerSpellFinish (and with it a ground cast's
  field unit). Basis: the 1,951 rows (`spell/summons.ex`). Where: `spell/summons.ex`
  (`@undated_ms`), `zone/summons.ex`. Status: designed.
- **SpellEffectImmunity (79) does not stop the holder's own effects**: rows
  from other casters of the type in dataBits00 leave it out, a Damage row with
  CombatLogImmune; its own spells still land on it (a boss's "Immune to
  CCStates" would otherwise block its own Moment of Opportunity). The client
  code that reads the type is not found. Where: `spell/caster.ex` `immune?/3`.
  Status: designed.
- **A creature's crowd control on itself lands** (otherwise CC needs a hostile
  target). Players' self-targeted CC rows are still skipped. Where:
  `spell/aura_effects.ex` `self_cc?/2`. Status: designed.
- **Interrupt armor:** a creature's base is its spawn stat 21 (NF capture);
  players have none of their own. Base armor comes back to full when the last
  crowd control on the creature ends; aura armor goes first. The client's
  recharge properties (23/24/45/46, 1000 ms / 1 by default) aren't used: when
  their timer starts is unknown. Where: `spell/interrupt_armor.ex`,
  `zone/creatures.ex` `recharge_armor_after_cc/3`. Status: designed, to tune.
- **An interrupting CC that lands cancels the unit's casts** (CastResult
  CCInterrupt 0x101). Where: `zone/instance.ex` `interrupt_player_cast/2`.
  Status: designed.
- **Taunt and Pacify (Detaunt) diminish:** at most 3 applications on a unit
  in any rolling 10 s, each 25% shorter (100%, 75%, 50%); a 4th is refused.
  The only published DR rule (patch notes 07/31/2014, reference); the other
  CC categories have no DR (their curve was never published). Creatures
  only (taunts target creatures). Where: `spell/diminishing_returns.ex`,
  `zone/creatures.ex` `apply_aura/4`. Status: reference (rule), designed
  (scope).
- **Taunt (CCState 13):** the creature attacks the taunter while the taunt
  lasts. Where: `zone/creature_combat.ex` `taunter/3`. Status: designed.
- **Stealth:** creatures don't aggro on stealthed players and drop them from
  their target choice; a user cast breaks stealth unless its
  Spell4.spellCastStealthChange is 2 (0 and 1 break it). Damage cancels
  stealth only with the data's AMP proc (59389), not by default. Where:
  `zone/creature_combat.ex`, `zone/instance.ex` `aura_action/3`
  (`:cast_started`). Status: designed (break rule), from the tables (damage).
- **AggroImmune (Spell4Effects type 77):** while a player holds the aura, an
  idle creature does not start a fight with it. Unlike stealth, a fight under
  way goes on (the player stays on the threat lists it is on), and the holder
  can still start one by attacking. Only a row with an end counts (1 to 60 s,
  or its spell's duration); the 16 until-removed rows are listed for the
  client and do nothing. Basis: the 67 spells' own labels ("No Aggro",
  "Aggro Immune - Cinematic", the holoring boosts); the two that mean to end
  a fight carry ThreatModification (46) beside it (75768, "Clear Aggro"
  75992), which the server already runs; the until-removed rows end by other
  spells (SpellForceRemove 31284, 75769) or with a vehicle the server does
  not model (Hycrest's "Piloting Security Bot" 49814, applied by the
  adventure's script and never removed), so live they would leave a player
  ignored until a zone change. Players only: rows aimed at creatures do
  nothing. Where: `spell/aura_effects.ex` `aggro_immune_row?/1`,
  `zone/creature_combat.ex` `aggro_target/3`. Status: designed (fights under
  way, endless rows), from the tables (meaning, labels only).
- **Spell Surge:** the surged spell is cast while the caster is under a spell
  of spell group 615 (Spell Surge's buff); its own innate cost is the 25 Spell
  Power. Surged and normal versions keep separate cooldowns (their own
  Spell4 ids). Where: `spell/caster.ex` `mechanic_alternate/3`. Status:
  designed (group from SpellForceRemove 111668), cooldown sharing to check.
- **Prerequisite types read by meaning:** Unknown50 as "under spell or has the
  AMP", Unknown64 as "resource slot objectId compared with the value" (Spell
  Surge persists above 25 Spell Power), Faction243 / BaseFaction250 as the
  unit's faction, Stealth116 as stealthed. Where: `spell/prerequisite.ex`.
  Status: designed. The client's evaluator (semantic registry,
  `priv/semantics/prerequisites.json`) reads Stealth116 the same way, never
  evaluates Faction243 (always false: a server-side type) and matches
  Unknown50 against the spell being evaluated as well as the aura, so the
  Unknown50 reading stays a hypothesis.
- **Persistence prerequisites are checked every zone tick** (250 ms) for
  auras that have one; failing removes the aura. Where:
  `zone/player_auras.ex` `check_persistence/3`. Status: designed.
- **Death removes a player's timed auras and its pets**; until-removed auras
  (stances) stay. Where: `zone/instance.ex` `player_died/2`. Status:
  designed.
- **Auras are not kept across a zone change or relog**; innate passives are
  cast again on every zone entry (Class spell4IdInnateAbilityPassive00 when
  its prerequisite is met; 01/02 come from their activation spells). Basis:
  no table marks auras as saved (Spell4 has no such flag); NF keeps none.
  Where: `zone/instance.ex` `{:innate_passives, guid}`. Status: designed.
- **Right-click cancel (ClientCancelEffect)** works for Spell4Base spellClass
  36 (BuffDispellable) and 14 (BuffNonDispelRightClickOk). NF answers with
  ServerSpellFinish only. Where: `spell/auras.ex` `cancellable?/1`. Status:
  designed (from the class names), NF deviation.
- **Threat:** damage threat is the damage times the effect's
  threatMultiplier and the caster's ThreatMultiplier property (132). NF counts
  the damage only. Where: `spell/caster.ex` `threat/4`. Status: NF deviation.
- **Threat from healing and absorbs (#37, #111):** a heal makes threat equal
  to the **effective** health restored (no threat for overheal) times the
  effect's threatMultiplier times the healer's ThreatMultiplier property (the
  tank stances' +275% applies); an absorb makes the same on the shield's size
  times **0.5**; HealShields counts as a heal. The threat is **split evenly**
  among the creatures in combat that have the healed unit on their threat list
  and goes onto each list for the healer (a healer not yet listed is added, so
  the creature may turn on them), at least 1 per creature. The healer does not
  become a combat participant (no kill credit from healing alone). Only
  players' heals make threat. Basis: the Heal/Absorption/HealShields effect
  rows carry a threatMultiplier (retail scaled heal threat per effect); PN
  07/31/2014 "absorbs generate 50% less threat"; the heal rate of 1.0 per
  point (the same as damage) and the even split are the genre's usual rule
  (WoW: split among enemies, effective healing only), not found in a
  WildStar source. NF has none. Where: `zone/heal_threat.ex` `@heal_rate`,
  `@absorb_factor`; events `combat.heal_threat` (rollup), `combat.heal_aggro`.
  Status: designed, to tune with group play (client check C12).
- **ThreatModification dataBits00 2 drops the caster** from the target's
  threat list (Tactical Retreat); other modes do nothing. Where:
  `spell/aura_effects.ex`. Status: designed.
- **Absorb shields show as buffs:** the Absorption effect is listed in
  ServerSpellGo with its duration and kept as an aura that goes when the
  shield is used up. Where: `spell/support_effects.ex`, `zone/instance.ex`
  `{:consume_absorb, ...}`. Status: designed.
- **Engineer bots attack with their own pet spells:** a bot has no
  Creature2ModelInfo, so no model auto-attack; the summoning spell's bot name
  ("Pet Summon - Artillery Bot - ...") finds "Engineer - Pet - Artillery Bot -
  Auto Attack - Tier 1" (34521) or the Bruiser Bot's Crush (35503). Before,
  Engineer bots never attacked. Where: `zone/pets.ex` `pet_attack/1`,
  `zone/creature_combat.ex` `profile/1` (`:pet_attack`). Status: designed (link).
- **Spectral Swarm's Phantoms attack with "Esper - Spectral Swarm - Auto Attack #1 - Tier N"**
  (and its #2), N the tier of the summon ("Esper - Spectral  Swarm- Summon Pet - Tier N"): the
  tier's ability tooltip names that spell's damage row (tier 2: 132866 of 55682). Before, the
  Phantoms swung with their model's attack, Shadow Peep's 4495 (Moxie and Assault Power only),
  and hit for 0. Where: `zone/pets.ex` `pet_attack/1`. Status: designed (link).
- **A pet casts with its owner's power:** its unit for its own casts takes the owner's unit
  properties over its own (`Zone.Pets.with_owner_power/2`), so a pet's hit is what the summoning
  ability's tooltip prints, which the client computes with the player as the caster. Basis: the
  tooltips; the pet rows' tiers raise only their Assault Power coefficient (Spectral Swarm
  0.05316, 0.0579, 0.06264 ...), which a pet without its owner's power would never use; the
  2016-08-31 patch note "the pet would inherit a 0 base healing multiplier". The pet stays a
  non-player caster (GameFormula 712). Level 20, base Assault Power: a Phantom hits for about
  60 before mitigation (57 on its own). Applies to every class pet (bots, Geist). Where:
  `zone/pets.ex`, `zone/instance.ex` `update_creature_caster/3`. Status: designed (owner's call).
- **A creature's spell with no telegraph whose effects target "telegraph"
  hits its primary target** (the Bruiser Bot's Crush channel, targetFlags 4,
  no Spell4Telegraph row). NF would hit nothing; players keep the strict
  reading. Where: `spell/caster.ex` `select_targets/4`. Status: designed.
- **A creature holds its facing for a telegraphed cast.** When a creature's cast places
  telegraphs, it is turned (SetRotation, before ServerSpellStart) to the yaw they were placed with
  (towards its target when the cast starts, for a script's cast and for a telegraphed attack alike)
  and holds that facing until it stands no more for the cast: no SetRotationFaceUnit or other turn
  in between, then it faces its target again once the cast has gone off and finished
  (ServerSpellFinish) and 250 ms more, but at most 2.5 s after it went off, standing meanwhile;
  a cast that never reports going off is let go 3 s past its cast bar, an instant cast's at once
  (playtest: a turn as the cast bar ended swung the line back onto a player who had left it, right
  as it fired). The client draws a caster-placed row
  (targetTypeFlags 0x1) on the caster each frame, at its position and its current heading
  (0x140546e60 -> 0x14054b1b0 -> 0x1405b42d0, unit +0x12c0), so holding the facing holds the
  telegraph, and model, drawn telegraph and hit test agree. NF: telegraphs placed once at the
  start, "non-player entities will be stood still to cast". Whether retail turned some creatures
  during a cast is not settled. Where: `spell/caster.ex` `start/6` (`{:hold_facing, yaw}`),
  `zone/creature_combat.ex` `hold_facing/2`, `zone/instance.ex` `aim_creature_cast/4`.
  Status: designed (client test: confirmed for the NPE Legionnaires and the Dominion lane's
  turrets, which the instance data spawns as entity type 0).
- **A turret (EntityType 13) is never sent a turn.** No SetRotation or SetRotationFaceUnit, ever.
  The client aims a turret itself (unit +0x135c, set by 0x140467f50 for entity type 13 with its
  model's aim feature): it keeps an aim vector at the turret's target unit and draws the turret's
  telegraphs along it (0x1405b42d0: atan2(-aim.x, -aim.z), clamped round the body by Creature2
  aimYawConstraint), holding it while a telegraph is up (0x14045ae10); once the body has turned,
  the aim is reset to the body's +Z row, which points behind it (0x14046cdc0). The server's
  telegraph faces the target as the cast starts, where the client's aim then is. Playtest: the
  Exile lane's captured turrets (73494, entity type 13) drew their line straight away from the
  player while it hit; the Dominion lane's (entity type 0) did not. Where:
  `zone/creature_combat.ex` `unturned/2`. Status: reference (client code); not enough on its own
  (next entry).
- **WORKAROUND: the NPE Exile Sim-Turrets are sent as entity type 0.** In world 3460 the Exile
  lane's Sim-Turret (Creature2 73494; captured spawns 196 at (-105.66, -864.76, 502.46) and 197 at
  (-112.69, -864.69, 470.82), EntityType 13 in `creature_spawns.json`) is spawned and sent as entity
  type 0, as the instance data already spawns the Dominion lane's twin (74862). Why: as entity
  type 13, even never turned, the client drew its Charging line roughly south, away from the
  player, while the server's line hit the player (in-game reports 71 and 72, player at
  (-128.5, -865.2, 451.1)). The client draws a type-13 unit's telegraph along its turret aim
  (`+0x1360`, 0x1405b42d0), and updates that aim towards its target (`+0x108`, set by
  ServerEntityTargetUnit, which the server sends when the turret takes the player on: 0x1403db7f0)
  only past gates in 0x14046cdc0: its relation `+0x10c` (0x14045a950) not 2, a flag on the target
  clear, not in some states, 0x140466b90, and no telegraph up or crowd control. Unproven theory:
  Friendly To All (faction 219, Faction2 flags 3; 219's own view is Beloved) makes the relation
  friendly (2), so the client never aims the turret. The Dominion twins (type 0) draw along their
  body, which a held cast turns to the target, and playtest showed them drawing correctly. What
  would settle the real cause: the Exile turret's nameplate or target-frame colour for an Exile
  player (green: the relation gate), else whether its line points the same way from two spots in
  front of it (due south: an aim never set; 30 degrees east of south: the body's back row). Where:
  `zone/instance_hooks.ex` `@entity_type_workarounds` (`%{3460 => %{73494 => 0}}`, world id then
  Creature2 id; no other world or creature changes), applied by `Zone.Creatures.load_spawns/2`
  (`entity_types:`). Status: workaround, client test pending; remove it with the real fix.
- **A creature that dies mid-cast ends its casts on the client with CastResult CasterMovement
  (0x22).** ServerSpellInterrupted1 to its viewers, for each cast under way: the client ends every
  telegraph of a spell only for that result (0x14053e1b0), and leaves the others to fill on for
  ServerSpellFinish or nothing. The cast never landed (a dead creature's execution is dropped).
  Where: `zone/instance.ex` `stop_dead_creature_casts/2`. Status: designed (client test).
- **Class pets:** the pet appears 2 m behind its owner, on the owner's
  faction and level; it attacks the owner's hostile creature target with its
  model's auto-attack and otherwise follows within 5 m (stops 2.5 m short);
  its damage counts as the owner's; the same summoning spell again replaces
  its pet; pets go with the owner's death or departure; a SummonPet with a
  duration (Geist 15 s) expires. Where: `zone/pets.ex`,
  `zone/creature_combat.ex` `pet_tick/4` (`@pet_follow_distance`,
  `@pet_follow_stop`). Status: designed, to tune.
- **The pets of one cast take turns to swing, each facing its target:** the k-th of the n pets
  one cast summons (n: the most Proxy rows one spell has that cast the summon; Spectral Swarm 3)
  makes its first swing k/n of its swing interval late, so the three Phantoms no longer start the
  same attack animation on the same tick for their whole life (retest r19, N2: "they animate
  together"). A pet in reach of its target turns to face it (SetRotationFaceUnit, once per
  target), as fighting creatures do; it had kept its spawn heading. A pet arrives facing its
  owner's way (it arrived facing north). No new number: the spread comes from n and the swing
  interval. The tables do not say when retail's Phantoms swung (tiers 2 to 9 summon all three at
  once; tier 1 delays its second by 50 ms). Where: `zone/pets.ex` `swing_phase/2`,
  `zone/creature_combat.ex` `pet_tick/4`. Status: designed.
- **Transference heals its caster** by the damage dealt times dataBits05 (a
  float, 1.0 in the kits), per hit and per DoT tick; only player casters.
  Where: `spell/caster.ex` `transfer_heal/3`. Status: designed.
- **ModifyAbilityCharges:** dataBits00 a Spell4Base, dataBits01 the charges
  added (capped at the maximum). Where: `spell/support_effects.ex`,
  `spell/charges.ex` `add/3`. Status: designed (from the Onslaught rows).
- **An instant CCStateSet** (no duration, no flag 0x2: Interrupt, a grab's
  Pull) interrupts the target's casts when the state interrupts; armor
  blocks it like any interrupting CC. Where: `spell/aura_effects.ex`.
  Status: designed.
- **Innate passives on zone entry:** Class spell4IdInnateAbilityPassive00
  (when its prerequisiteIdInnateAbility is met) is cast right after entry;
  Passive01/02 (the second stance) only through their activation spells.
  Config `:innate_passives` (default true; false in `config/test.exs`).
  Where: `zone/instance.ex` `{:innate_passives, guid}`. Status: designed.
- **Player shields:** full on entry; each hit's ShieldMitigationMax share
  comes off the shield first; once ShieldRebootTime has passed since the last
  hit, ShieldRegenPct of the maximum comes back per ShieldTickTime (the
  UnitProperty2 defaults 2500 ms, 0.25, 500 ms unless items change them).
  The values are the client's; reading "reboot, then regen per tick" is ours
  (NF has no shield regeneration). Creature shields (spawn stat 20) aren't
  modelled. Where: `zone/player_resources.ex` `regen_shield/4`. Status:
  designed, to tune.
- **Volatile Injection casts its Volatility gain (78061)** when it executes:
  the tooltip names effect 204468; no table links it. Where:
  `spell/designed_links.ex`. Status: designed.
- **Effect base value: the client's formula, truncated.** The formula itself
  is the client's (`EffectValue` 0x140565600, checked by the client
  differential: stat part rounded half away from zero, level budget for
  parameter 18, GameFormula 712 cap for non-player casters, heal multiplier
  at least 1). Its float result is truncated, as before; the client's tooltip
  rounds it, and what the live server did isn't known. Where:
  `spell/damage_calculator.ex` `base_damage/3`. Status: guess (rounding).
- **The level budget (parameter type 18) uses the caster's level.** The
  client's tooltip passes `CasterItemLevel` when it has one (item tooltips)
  and the player's level otherwise; casts have no item level here. Where:
  `spell/damage_calculator.ex` `entity_damage/3`. Status: designed.
- **Absorption amount = the formula's part (with variance) + dataBits01
  (a float, exact).** The client's formula reads no dataBits for Absorption;
  237 rows have only dataBits01 ("Grants 1500 Absorb"), 4 have both it and
  parameters, where we add them. Where: `spell/support_effects.ex`,
  `spell/damage_calculator.ex` `absorb_flat/1`. Status: designed (the sum and
  the exact flat part).
- **The client's 16-bit stat part is not reproduced.** The client keeps an
  effect's stat part in a signed 16-bit integer, so values beyond 32,767 wrap
  negative; player stats reach about 5,000, so only extreme creature stats
  could. We keep the full value. Where: `spell/damage_calculator.ex`
  `stat_part/2`. Status: designed (deliberate deviation).
- **Food buffs: crafted food casts its buff when the meal ends.** Eating
  crafted food is a channel (Smoked Cubacon, Item2 18489: Spell4 82357, 6 s,
  a pulse each second after the first proxying the restore spell 82351). Its
  tooltip promises a 30 minute buff after eating and prints that buff's
  tooltip (Spell4 34816, two UnitPropertyModifier rows of 1,800,000 ms), but
  no client table links the two. The link is derived from the tooltip by
  `tools/food_buffs.py` (the rule is in its docstring: 16 channel spells, cast
  by 267 items) into `apps/bezgelor_data/priv/data/designed_food_buffs.json`. The buff
  is cast on the eater when the channel's last pulse executes; a meal stopped
  earlier (cancelled, or interrupted where the spell is Stationary) gives none.
  Basis: derived (the link), designed (the moment: the tooltip says the buff
  comes after eating). Where: `spell/food_buffs.ex`, `spell/designed_links.ex`
  `on_finish/1`. Status: derived, designed.
- **Crowd control in the combat log (CombatLogCCState) carries two values of
  ours.** An entry for a state that goes is sent with removed set and
  CCStateApplyRulesResult 10: the client's enum ends at 9
  (DiminishingReturns_TriggerCap; registered from 0x140753940, and
  NexusForever's CCStateApplyRulesResult agrees), its Lua ignores the result
  of a removal on oneself, and for another unit only 0 would float text. The
  cast data's combat result is 8 (NexusForever lists 0-7; the client's use of
  it in these entries was not found). The other results are the enum's: 0 a
  state that landed, 4 infinite interrupt armor, 5 armor that took a point
  (Target_InterruptArmorReduced), 7 a stacking refusal, 9 the Taunt and Pacify
  cap. The interrupt armor field is 1 on a hit armor blocked (the server takes
  one point per hit; CCStateSet `dataBits03` gives other counts, not read) and
  0 otherwise. Where: `spell/aura_packets.ex` `cc_result/1`, `cc_log/5`;
  `zone/instance.ex` `:interrupt_armor_hit`. Status: designed (10 and 8),
  client (the rest).

## Combat: creatures

- **Corpses never fight (2026-12-02).** Dead bodies spawned as creatures aggroed and fought back (a "Fallen
  Soldier" attacked a player; the Landing Site's Dead Crash Victims hit back and dropped loot). The client
  tables have no "drawn dead" field the server can read; the designers' names have: a corpse word (corpse,
  dead, deceased, remains, carcass, cadaver, body, slain) in the description's name part or in the name
  players see, or "fallen" with a flavor, corpse, prop or quest object label. About 200 spawned creatures.
  One with something to use (an activate spell or text, a quest, a path mission) keeps it and never starts a
  fight (`corpse`); one with nothing to use is a scene prop (never attackable), lowered onto the ground like a
  creature, not sent at its captured height (2026-12-03: so sent, a Dead Crash Victim floated about 1 m up).
  A corpse a quest asks players to kill stays a creature (`Faction.kill_target?/1`). Where:
  `Zone.SceneProps.mark/2`, `row_corpse?/1`, `Zone.CreatureCombat.aggro_target/3`. Status: designed.

- **A humanoid creature swings an attack its model can animate (2026-12-02).** Humanoid NPC models get the
  shared humanoid one-handed sword auto-attack (5960) from the extraction, but many models have no
  animation for it: the Granok Mercenaries (model 7) and the Crash Survivors (models 8, 9) hit players with no
  swing on screen (player report). When the sequence the attack plays (`Store.spell_sequence/2`, for the
  display's model and weapon) has no Hit event in the model (`Store.model_event_ms/3`), the creature takes the
  first shared humanoid attack that has one, in the order 1H Sword 5960, 2H 32867, Pistol 27545, Rifle 2764,
  Unarmed 5649, Claws 2605 (both models above: the 2H attack, Hit at 633 / 634 ms). A family's own attack,
  a model with none of them and an unknown display are left as they were. Where:
  `Zone.CreatureCombat.auto_attacks/2` (`playable_attack/2`). Status: designed.
- **Staged fights: creatures placed squaring off spar while no player is involved (2026-12-02).** The
  Northern Wilds Landing Site's Crash Survivors (11172 / 11173, Friendly To All 219) and the Yeti Snowstalkers
  made for them (51126 "... - Survivor", faction 1208, Beloved towards 219 by Faction2Relationship 2363, so
  neither may hurt the other) stand in 28 pairs 1.4 to 5.8 m apart, each facing the other within a few
  degrees, and stood still. Rule: two spawned creatures that fight (an auto-attack and a difficulty; not an
  object, critter, unit drawn as an object (uiFlags 0xAF), scene prop, corpse, quest-scene creature or
  scripted unit; not one its description names a captive, prisoner, scan target, quest NPC or livestock),
  standing (no patrol path), within 6 m, each facing the other within 35 degrees (a unit faces atan2(dx, dz) =
  yaw + 180 degrees, as the Landing Site pairs and the telegraph code's "ahead" agree), where players may fight
  one and not the other (`Faction.units_hostile?/2`: the yetis, not the survivors at peace with everyone) or
  their factions are hostile to each other; each spars with its nearest such partner, staying put (it doesn't
  wander). While both are idle and alive each swings its auto-attack at the other every 3 to 5 s:
  ServerSpellStart, a ServerSpellGo naming the partner (TargetInfo flags 0x6, the hit reaction) with no effect,
  and ServerSpellFinish a tick later, to the players within 40 m who see both, weapons out once per bout (a
  swing after 6 s without one starts a new bout). Sent to every player in view at first, the Landing Site's
  56 fighters filled the client's sound channels and the music and ambience cut out (player report). No damage,
  threat or combat state; a player engaging either one, or a death, stops it until both are idle again. A survey of every
  zone pairs 180 fighters: the Landing Site's 28 yetis and survivors, Whitevale's prison riot and the
  Gas'N'Guzzle raid, Galeras' "Endless Combat" troopers, Everstar Grove's Bloodbloom Vale defense, Auroria's
  Blackheart rushers, the Grimvault Tract 1.2 battle, Algoroc's miners and brawlers; captors and captives, a
  farmer's roan and quest NPCs in conversation are left out. Where: `BezgelorWorld.Zone.Sparring`,
  `Zone.Creatures` (idle tick), `Zone.Instance` (marking at load). Off by default until the swings have been tried in
  a client; `config :bezgelor_world, :sparring, true`
  turns it on. Status: designed.

- **A creature's threat list is sent to the players who target it** (ServerEntityThreatListUpdate
  0x0909: five unit ids and five values, highest threat first, equal values by unit id). It goes
  on the creature's combat tick (250 ms) when the list or the creature's target differs from the
  last one, at once to a player who selects a creature in combat, and empty when the creature
  evades or dies. The values are the server's own threat numbers, limited to 0 and 2^32 - 1.
  Basis: the client keeps the list only for the player's current target (case 0x1403ed6c1) and
  drops it for any other unit, then raises `TargetThreatListUpdated`; no window of the stock
  interface registers that event, so add-ons show it. NexusForever also sends only to the
  targeting players. Retail's cadence and the scale of its values are not in the client. Where:
  `zone/creature_combat.ex` `sync_threat_list/2`, `show_threat_list/2`, `clear_threat_list/2`.
  Status: designed.
- **A creature fights only a player whose client is shown it, and it can see**
  (test reports 36, 37 and 51, "something invisible is hitting me"). One rule,
  either way between a player and a creature:
  - *In view*: within the view range the client is sent creatures at
    (`BezgelorProtocol.CreatureView`, 200 units) and not kept from that player
    (a visibility gate, a unit the zone hid from them). A creature does not
    aggro on a player it is not in view of and drops one that leaves its view.
  - *Line of sight over the terrain* (the client's heightmaps,
    `BezgelorData.Terrain`): the terrain under the line between the units'
    eyes, 1.5 m above where they stand, may rise at most 0.5 m above it,
    sampled every metre. A unit more than 1 m under the terrain (a cave, a room
    under a hill) or a map without terrain counts as clear: only the terrain is
    known, not buildings, props or water. A creature does not aggro across a
    ridge; in reach without a line it closes in to 1 m (a stationary one stops,
    and gives the target up).
  - *Reach of a targeted hit*: the primary target of a cast between a player
    and a creature hostile to each other is hit only within the spell's Spell4
    range (no range: the view range) plus both hit radii plus 3 m for position
    lag, in view and in line of sight, at each execution. A player's cast
    doesn't land on a creature beyond its range either. Telegraphs are not
    changed.
  - *Line of sight when a hit lands* (bez-iere; owner rule 2026-10-22: "in
    range and not shielded by geometry, you're hit; out of range or fully
    shielded, you're not"): a targeted hit the client times (a swing that
    connects at its model's Hit, a missile in flight) is checked again when it
    lands, from where the attacker and the target stand then, with the same
    eyes, margin, sampling and cave rule. If the terrain covers the line, the
    hit misses: no damage or heal, no combat log, no threat. A player whose
    targeted hit misses this way, at execution or at landing, is sent
    ServerSpellCastResult CastResult 0xA6 (`Caster_Needs_LoS`, Spell4CastResult
    166, shown as "Your target must be within line of sight", text 484592;
    the client shows it through its cast-failure display, 0x1405a5010 ->
    0x1403a12a0), with no client cast id so no pending cast is dropped. A
    creature's miss shows nothing (no combat-log type says "line of sight";
    Deflect would be untrue). For a hit already listed in ServerSpellGo the
    client may still show the number it queued (it times that itself,
    0x1405d77a0), with no health change. The range is not checked again at
    landing. Telegraph hits are not changed.

  Basis: the client knows only the units it was sent; the eye height, margins
  and lag allowance are ours (the client binary's strings include
  `Caster_Needs_LoS`, NexusForever's CastResult 0xA6, but how or whether the
  client tests a line was not read). Where: `BezgelorWorld.Sight`
  (`@eye_height`, `@terrain_margin`, `@under_terrain`, `@step`,
  `@reach_margin`), `Zone.CreatureCombat` (`@los_close_in`),
  `Spell.Caster.primary_reach/4`, `Spell.Caster.targeted_hit?/2` and
  `on_impact/6`, `Zone.Instance.impact_actions/5`. Status: designed (the
  CastResult is the client's own; when it is shown is ours).
- **A melee flyer comes down to its target, and a swing needs level ground** (bez-qycr,
  player report 62: a Mossbeak Shredder "really high in the air" hit the player from above).
  A creature whose attack has a range of 8 m or less swings only while it is within 3 m up or
  down of its target, whatever the 3-D distance says (`CreatureCombat.level?/3`). A flyer
  (`CorpseFall.flyer?/1`, Creature2 flags 0x20 or 0x1000) with such an attack closes in to a
  point beside its target at the target's height (`level_toward/3`), not to the point on the
  3-D line to it, which from a patrol 25 m up is straight above the target. Ranged attacks
  (over 8 m) keep the 3-D reach alone. Basis: the Mossbeak Ragewing (Creature2 30330, text
  "Mossbeak Shredder", a flyer by its flags) has 53 spawns in Woodhaven, 0 to 62 m above the
  terrain under them (median 25 m), and a melee auto-attack (Spell4 6146, range 5 m); the
  report's player stood on the terrain (y -948.1, terrain -948.125). The 8 m and the 3 m are
  ours (a Creature2 row has no movement type, and no table says how high a swing reaches).
  Status: designed.
- **A deflected attack starts the fight:** a creature that is idle,
  patrolling or wandering and deflects a player's attack enters combat
  with that player (threat 100, as a damaging opener). Before, only damage
  engaged it, so a deflected opener left the player out of combat (its
  builder resource decaying). Basis: retail creatures react to any hostile
  action; the tables say nothing. Where: `zone/instance.ex`
  `aura_action/3` (`:avoided`). Status: designed.
- **Creature max health = BaseHealth' + 14 x Stamina'** (#229). `X'` is the
  creature's Creature2OverrideProperties value when it has one (replacing the
  default as it stands, no multipliers), else CreatureLevel[level] x
  Creature2ArcheType x Creature2Difficulty x Creature2Tier. NexusForever's
  default property is BaseHealth' alone. Basis: the Health stat of the retail
  spawn captures (NexusForever world database, final live era: they include
  F2P and Arcterra-era NPCs) matches this for 8,616 of 8,734 captured
  (creature, level) pairs, 8,598 exactly; the old formula matched 60. The
  fitted per-point factor is 14.00 at every level from 1 to 60. It also gives
  the archived Jabbithole (Drop 5) normal health of Stormtalon, Blade-Wind and
  Aethros exactly. No client table holds the 14, so it is a constant. Where:
  `BezgelorWorld.CreatureProperties` (`@health_per_stamina`,
  `@verified_overrides`). Status: reference (fitted from retail captures;
  docs/design/semantic-registry.md, "Creature max health").
- **Only BaseHealth (7) and Stamina (40) take their Creature2OverrideProperties
  value**; the other overridden properties (interrupt armor, move speed,
  recharge times, regen, armor) keep the CreatureLevel x multiplier default
  until each is checked against retail (#240). Where:
  `CreatureProperties` `@verified_overrides`. Status: designed.
- **Chase leads a moving target by 500 ms** (velocity measured between
  position changes, considered still after 400 ms without one). The path is
  renewed when it would be off by 0.5 units, or by 1.5 for a still target.
  Basis: legs to where the target *was* ended before the next 250 ms tick,
  so creatures moved and stopped (2026-10-11 client test). Where:
  `zone/creature_combat.ex` `@lead_ms`, `@still_ms`, `@repath_moving`.
  Status: designed.
- **In reach with no swing due, a creature keeps pace with a moving target**
  at the target's own speed, instead of stopping at the edge of reach.
  Where: `keep_pace/5`. Status: designed.
- **Patrols walk through consecutive waypoints in one path**, up to the next
  pause, and start the next leg on the 250 ms tick, not the 1 s idle tick.
  Basis: one leg per waypoint, each started a tick later, made every
  patrolling creature stop at every waypoint. Where: `BezgelorCore.AI`
  `waypoint_run/3`, `Zone.Creatures.tick` `move_tick`. Status: designed.

- **Idle creatures far from every player sleep (#93):** a creature that is idle,
  patrolling or wandering runs its aggro scan and idle AI only when it is
  within **200 units of a player** (the players' view range, so nothing a
  player can see freezes, and far more than the 15-unit aggro range). The test
  is a grid: cells of 100 units, awake when within 2 cells of a player's cell
  (conservative: 200-250 units). Creatures in combat or evading never sleep. A
  sleeper keeps its state and moves on when a player comes near. Basis:
  Alizar's 24,873 creatures made every idle tick ~40 ms with one player
  (docs/community/test-reports/zone-tick-alizar-2026-10-11.md); retail's
  continents are streamed per area. Where: `zone/creature_activity.ex`
  `@default_range`, `config :bezgelor_world, :creature_activity_range`.
  Status: designed; raise it if something needs idle creatures to act out of sight.
- **Aggro range shrinks with the player's level advantage:** 80/60/40% at
  1/2/3 levels above the creature, none at 4+ (grey, the client's trivial
  con). Retail: "Creatures will now aggro less often if you are of a much
  higher level" (Closed Beta 3), "run through lvl 10 mobs on your level 50"
  (player). Steps designed. Where: `zone/creature_combat.ex` `level_factor/2`.
  Status: designed, to tune.
- **Creatures stand still while casting a spell with a cast time** (a GM's
  `!creature attack` or a script's): `casting_until` for the cast time; the
  next swing waits for it. Cleared on interrupt and evade. Where:
  `zone/creature_combat.ex` `attack/4`. Status: designed (NF: NPCs stand to cast).
- **A creature's pending cast is dropped when it dies or evades** (it used to
  land from a corpse, or on a player it had leashed away from). Where:
  `spell/caster.ex` `execute/5`. Status: designed.
- **Aggro range: 12 units, centre to centre** (along the ground for a flying creature, designed, so height does
  not hide a player under it; contact distance for a creature bigger than that), for hostile
  factions only; a script's own range still adds both hit radii, and a standing creature already fighting keeps a
  reach of at least 15. Reported by a contributor from retail captures, not published or checked by us. Neutral
  creatures only fight back. Basis: period feel; no table. Where:
  `zone/creature_combat.ex` `@aggro_range`. Status: to tune.
- **Quest-scene creatures do not start fights.** A creature whose Creature2
  `prerequisiteIdVisibility` is set (the client shows it only to players who
  meet a prerequisite, usually a quest state) never aggroes on sight; it
  fights back when hit, and a quest can still ask for it. Basis: in Skywatch
  (world 51) a Stormwing Striker (23679, faction 278, hostile to Exile) stands
  at the Holographic Data Transmitter beside the XAS Researcher (23681, same
  gate, quest 4733 "Skywatch Must Hold" not taken) and attacked the tester by
  the Researcher and Supplier Merribell; it is the only creature hostile to
  Exile within 150 m of the hub, and its Creature2 row reads as a display
  (scale 0.55, no aggressive flag 0x4 that its Falkrin neighbours have). The
  server doesn't run quest scenes, so the capture's standing hostile unit has
  no retail behaviour to follow. Where: `zone/creature_combat.ex`
  `scene_creature?/1`, used by `aggro_target/3` (a scripted unit, one with
  script flags, keeps the plain rules). Affects 1,713 captured NPC spawns
  (416 creatures; mostly captives and wounded). Status: guess; retail
  behaviour of the scene unverified (client test: docs/research/2026-10-14-creature-facing-skywatch.md).
- **Scene props are not combatants and keep their captured height.** A
  creature with a visibility prerequisite, all of Creature2 `uiFlags` 0xAF
  (the object archetype's display flags: 6,934 of the 7,599 rows with 0xAF are
  archetype 29; 0x20 hides the nameplate), an archetype other than 29, and
  nothing to use (no activate spell or text, activation flags, interaction
  context, quest given or received, trainer, station, taxi, archive unlock,
  path mission link; not a path mission unit: beacon, holdout unit, scan
  target, datacube, experiment, resource node) is a scene prop: never attackable (so it never aggroes, fights back or takes
  damage) and sent with the explicit state (SetState 0) instead of
  StateDefault, so the client doesn't lower it onto the terrain. Basis: the
  Skywatch Stormwing Striker (23679) has the Holographic Data Transmitter's own
  uiFlags (0xAF; a fighting Stormwing Striker, 23953, has 0), scale 0.55, and
  was captured at the transmitter's x/z 1.6 m above its base, on the projector;
  the client's movement tick lowers a unit only with the Walk state bit 0x100
  (docs/research/2026-10-09-client-error-logs.md), which drew it sunk into the
  device. The faction stays the captured one (278; retail sent it). Matches 9
  creatures, 24 captured spawns (the Striker, Deceased Deadstars, Cartel
  outlaws, Megadroids, a relic, an apparition); none is a kill objective. The
  first version (without the "nothing to use" part) also caught 15 usable
  creatures, 155 spawns: prisoners and corpses that quests activate and a scan
  target (2026-10-14 client report; narrowed the same day). Where: `zone/scene_props.ex`,
  `spell/unit.ex` `attackable?/1`, ServerEntityCreate `keep_height`. Status:
  derived (rule), guess (that retail made them untargetable; the client's
  other uiFlags bits are not traced).
- **Quest NPCs and guessed kill stand-ins do not start fights.** A service NPC
  (it gives or receives quests, or sells) and a designed spawn of role "kill"
  placed by a guess (its objective has no marker: beside the quest giver, or in
  this world in place of a place the world data lacks) never aggro on sight;
  they fight back when hit, and a quest can still ask for them. Basis: no quest
  NPC is hostile to both factions; those hostile to one are the other side's
  own (factions 170 and 171) where both share a place, such as Krag Studrok
  (24654) and Huntress Kezzia (25026) 5 m apart in Whitevale, who attacked the
  other faction on sight (report 628). Captain Thokov (13147), placed in the
  Tremor Ridge settlement because "Finish Him!" (3770) sends the player aboard
  the Skull's Eye (world 930, not run), attacked everyone in the settlement
  (report 609). 23 designed spawns are such stand-ins. Where:
  `zone/creature_combat.ex` `holds_fire?/1`, `designed_spawns.ex` `stand_in`.
  Status: designed.
- **A creature that stands where it was put turns back to its captured
  facing** when it gets home from a fight (blended SetRotation with the
  spawn's rotation after the stop commands) and when it respawns (not
  blended); a patroller or wanderer faces where it walks and is not turned.
  Basis: the retail captures' rotation (yaw first) is sent in
  ServerEntityCreate as NexusForever does; what the client does after its
  SetRotationFaceUnit ends isn't in a table, so the turn back is the
  obvious reading (a creature otherwise keeps facing the last player it
  fought). The blend flag on the way home is a guess. Where:
  `zone/creature_combat.ex` `facing_commands/2`, `creatures.ex` `respawn/2`.
  Status: guess, client test (docs/research/2026-10-14-creature-facing-skywatch.md).
- **An evading creature is immune** (every hit: CombatLogImmune, no damage,
  threat or aura; damage can't pull it back into combat), loses the fight's
  auras and gets its interrupt armor back when it starts to evade, and heals
  to full at home. Retail: "It's based on distance from their starting point,
  you can't keep them on you with damage"; evade clears cooldowns and resets
  health (reference, docs/research/2026-10-11-combat-audit.md). Before, a
  player could re-hit an evading creature and drag it anywhere (its leash
  point moved to wherever combat restarted). Where: `zone/creatures.ex`
  `damage/5`, `evaded/2`; `spell/caster.ex`. Status: reference (behaviour),
  designed (packet).
- **Leash: 40 units** from where combat started; on leash the creature drops
  threat, runs home and heals to full. Where: `@leash_range`. Status: to tune.
- **Threat timeout: 10 s.** A creature drops a player from its threat list once
  nothing has passed between them for 10 s: no swing of its own at the player
  (or scripted cast phase while the player is its target), no hit of its landing
  on the player, and no damage, deflected attack, heal threat or threat aura from
  the player (or the player's pet), and, for the player it is fighting, no progress
  toward them: a creature that has run 1 m or more toward its target since it last
  did (`progress/4`) is getting somewhere, and that counts as an exchange. So a
  creature chasing a player who runs from it, or round it, keeps the player until the
  leash (40 m from where the fight began) or another rule ends the chase, as retail
  creatures chased until they leashed; one that stands on the spot (below a player on
  a ledge more than 3 m above it, rooted, tethered, at its closest with the terrain
  in the way, beside its target with no attack) gives the player up 10 s after the
  last time it got anywhere. Only its target: a player who tagged it while it fights
  someone else still drops off after 10 s. With no one left on the list it evades as on
  leash. A crowd-controlled creature keeps the same list (players gone, dead or
  out of view drop off) instead of freezing it; a timed crowd control stops the
  clock (a Moment of Opportunity's 15 s Disable is the players' window), one with
  no expiry does not. Scripted units (encounters, scripted turrets and adds) have
  no timeout: their scripts run interludes longer than 10 s (a boss gone and
  invulnerable for 14 s) and reset their own fights. Plain world
  objects (mailboxes, bind points, portals, harvest nodes) and objects spawned as
  creatures never enter combat. Basis: the client's UnitEvaded event gives the
  evade reasons Timeout (2), FailedToPath (5) and StealthWanderTimeout (6)
  (LuaDocData), so retail creatures gave up a fight that went nowhere; the length
  is ours. Before, a creature that could not reach its target (a player on a ledge
  more than 3 m above a melee creature, a creature with no attack, one held by a
  crowd control that never ended) or a plain object put in combat (a Standard Relic
  Node, a harvest node whose model has an auto-attack, hit by a cleave) kept the player
  in combat, with no out-of-combat regeneration, for as long as the player stayed
  within the 200 m view range: the levelling bots' 90 s rests gained nothing, for
  hours (warrior and spellslinger Dominion, Exile warrior, 2026-10-24). The first
  version (same day) counted only blows and casts, so a player who ran from a creature
  that had not yet swung shook it off after 10 s, an easier escape than retail's;
  progress toward the target was added for that. The 1 m step and the toward-the-target
  test are ours. Where: `zone/creature_combat.ex` `@threat_timeout_ms`,
  `@progress_step`, `touch/3`, `progress/4`, `held_tick/3`; `zone/creatures.ex`
  `fights?/1`. Status: designed, to tune.
- **Minimum attack interval: 2500 ms**, alternating attacks #1 and #2 (the
  "#2" is found by description). Basis: at the auto-attack's 1.5 s global
  cooldown, swings went missing in the client (2026-10-10 test). Where:
  `@min_attack_interval`. Status: designed.
- **Fallbacks when a creature has no auto-attack spell data:** reach 5.0
  units, interval 2000 ms, run speed 7.0. Where: `@default_attack_interval`,
  `@default_run_speed`, `profile/1`. Status: designed.
- **Chase:** run at Creature2ModelInfo runLand speed; re-path when the target
  moves 1.5 units; stop 0.75 inside reach. Where: `@repath_distance`,
  `@reach_margin`. Status: designed.
- **Creature auto-attack per family** (`creature_auto_attacks.json`): matched
  by family, alias or prefix; humanoids use Spell4 5960; objects get none and
  never fight. A family spell must deal damage (a damage effect with a stat
  parameter): nine families have only old rows whose damage effects carry no
  value, which the client's formula makes 0 (Moodie, Grund, Kurg, Murgh,
  Oghra, Osun, Pell, Protostar, Ikthian Claws; the Darkloam Moodies hit for 0,
  test reports 55 and 56). Those take the shared "(ct)" attack of the weapon
  their spell names (Unarmed 5649, 1H 5960, 2H 32867, Pistols 27545, Rifle
  2764, Claws 2605), else 2605; a boss's own attack is never a family's.
  The invisible model (`Art\NPC\InvisibleMan\InvisibleMan.m3`, 25 models, the
  units that place a spell or a facility) is an object, not a humanoid: no
  auto-attack, so a plain spawn never aggroes or swings (Crimson Isle's
  invisible rock fall unit, Creature2 24552, swung a sword at level 3 players,
  report 682); a scripted one fights as its script says. Where:
  `tools/tbl_extractor/extract_game_data.py` (`HUMANOID_AUTO_ATTACK`,
  `SHARED_WEAPON_AUTO_ATTACKS`, `INVISIBLE_MODEL_ASSETS`); checked by
  `test/combat/creature_attack_damage_test.exs` and
  `test/bezgelor_world/zone/invisible_units_test.exs`. Status: designed.
- **Crowd control on creatures:** Stun, Sleep, Polymorph, Fear, Hold,
  Knockdown, Disable and Subdue stop all action; Root stops movement; Disarm
  and Silence stop attacks. Where: `zone/creature_combat.ex`
  `@cc_incapacitate`, `@cc_root`, `@cc_no_attack`. Status: designed.
- **Combat stance on entering and leaving combat** (StandState and Sheathed)
  as NF's UpdateCombatState does, for creatures only; players are left to the
  client. Status: NF port, pending #62.
- **Creature AI tick: 250 ms** for combat and player regeneration; idle
  movement every 4th tick (1 s). Where: `zone/instance.ex`
  `@creature_tick_ms`, `@idle_ticks`. Status: designed.
- **Idle behaviour:** creatures with no spline stand still (as NF spawns without
  an entity_spline); wandering is opt-in per spawn. When on: radius 10, speed
  2.0, at least 5 s between wanders, a 50% chance per tick once the cooldown
  has passed ("higher chance makes creatures more active for testing").
  Waypoint patrols default to 3.0 u/s (2.0 in the AI's own default). Where:
  `bezgelor_core/ai.ex` `new/2`, `should_wander?/2`; `zone/creatures.ex`
  `patrol_opts/3`. Status: designed, to tune.
- **Auto-spline guess:** a spawn with `auto_spline: true` takes the nearest
  spline within 15 units. Where: `zone/creatures.ex` `find_auto_spline`.
  Status: designed, opt-in.
- **Spawn faction:** Faction1 from the spawn, Faction2 as fallback;
  `:hostile` for creatures built from raw data. Where: `zone/creatures.ex`.
  Status: designed.
- **Creature template fallbacks** (only when a spawn lacks its own): respawn
  60 s, level random within the tier's band (tier 1: 1-10, 2: 10-20, 3: 20-35,
  4: 35-50) only for the 306 Creature2 rows that name no level (below),
  health `(50 + 20 x level)` x tier x difficulty multipliers, damage
  `(5 + level) .. (10 + 2 x level)`, aggro 15 and leash 40 for aggressive AI.
  The real health and level come from CreatureLevel/properties and the
  spawn's level stat; only the respawn time and the unused damage numbers are
  live. Where: `zone/creatures.ex` `build_template_from_data/3`,
  `tier_to_level/1`, `calculate_max_health/3`, `calculate_damage/2`. Status:
  designed placeholders.
- **A spawn without a captured Level stat takes its Creature2 row's level**
  (`minLevel`, or one at random up to `maxLevel` when the row names a range;
  the random pick within the range is ours). Basis: 48,061 of the 48,065
  captured NonPlayer spawns with a Level stat (NexusForever world database,
  final live era) have it within their row's range. Before, the tier band
  gave a captured holdout beacon (no Level stat) a random 1-10, and its
  attackers took it. Where: `creature_properties.ex` `level/1`,
  `zone/creatures.ex` `build_template_from_data/3`. Status: derived (bug fix,
  bez-450).
- **A creature spawned without a faction takes its Creature2 row's `factionId`**
  (a script's wave, an event's units, a holdout's attackers); only with no row
  either does it fall back to the template's. Before, faction 0 became 219
  ("friendly to everyone") at entity creation, so players could not hurt them.
  Basis: the client's own table; NexusForever spawns from Creature2 too. Where:
  `zone/creatures.ex` `creature2_faction/1`. Status: bug fix (found by the
  day-one pace analysis, #129).
- **Between a player (or a player's pet) and a creature, hostility is the
  player's view of the creature's faction, in both directions** (who may hurt
  whom); between creatures, and for a creature's own aggression, NexusForever's
  rule stays. The player's view is the client's own rule, read from the
  decompiled client: `CFactionTable::GetFactionLevel` (0x140787760) counts only
  rows of the unit's own faction or its ancestors towards the other faction or
  its ancestors, else Beloved for its own faction and Neutral for any other;
  the Lua `Unit:GetDispositionTo` (0x140654830) always answers from the
  player's side. Players' factions have rows towards few factions, so "Friendly
  To All" (219) units are neutral to players and can be fought (those no content
  asks to kill are at peace, below), as the New
  Player Experience's Sim-Turrets (73494/74862) and Virtual Eldan Defense
  Construct (73499) and other 219 kill targets ("Exact Change 4.0",
  Silverscale Dreadnaught) were; their own view (Beloved with 165 and 164)
  keeps them from attacking first. NexusForever reads the target's rows first,
  which made them friendly. Applying the player's view to the server's damage
  checks both ways, and keeping NexusForever's rule for creature aggression and
  creature-against-creature, is our choice. The player's reputation comes
  first, as in the client (callback 0x1403cac00: overrides, then the
  reputation list; the target or its nearest ancestor with an amount, on the
  reputation ladder); the zones read it from `Progress.ReputationCache`, which
  each character's tracker keeps current. The client has no default-standing
  table: with no amount it falls back to the rows, so creatures of the "X
  Friendly" local factions (Lopp Friendly 363, Protostar 255, Naturalists 615)
  are neutral to a player with default reputation. A heal still reaches neutral
  units (`SupportEffects.healable?/2` keeps NexusForever's rule). Where:
  `faction.ex` `client_level/3`, `units_hostile?/2`; `progress/reputation_cache.ex`;
  `spell/caster.ex` `can_damage?/2`; `spell/aura_effects.ex`,
  `spell/support_effects.ex`, `zone/pets.ex`, `why/target.ex`. Status:
  reference (client rule), designed (where it applies).
- **Between creatures, a unit's own faction is friendly when no relationship
  row says otherwise** (2026-11-10). NexusForever's `GetDispositionTo` answers
  neutral when neither faction has a row towards the other, even for the same
  faction (its own comment: "client does a few more checks"); the client's
  `CFactionTable::GetFactionLevel` gives Beloved for the unit's own faction.
  With the neutral answer a boss's area spell hurt its own adds: Blade-Wind's
  Electrostatic Pulse hit his Static Wisps and the Thundercall Sentinels, all
  of Stormtalon's Lair's faction 586, which has no row towards itself (found by
  `test/e2e/boss_abilities_15_20_session_test.exs`). Different factions with no
  row stay neutral, as in NexusForever. Where: `faction.ex` `disposition/2`.
  Status: reference (the client's own-faction rule), bug fix.
- **A neutral service NPC can't be fought by players.** A creature the player
  sees as neutral (above) that gives or receives quests (Creature2
  `questIdGiven00..24` / `questIdReceive00..24`) or is a vendor takes no player
  damage and deals none to players; hostile ones still can be fought (a
  Reviled reputation, the other side's quest givers). The client would let the
  player try (it shows them neutral); this keeps quest givers and shopkeepers
  of neutral local factions from being killed by accident. No retail source
  says either way. Where: `faction.ex` `service_npc?/1`; `why/target.ex` says
  so. Status: designed, guess.
- **Local factions start at peace (owner decision, 2026-10-14).** A creature
  the player sees as neutral whose faction (or a parent) is a local faction (its
  own rows are friendly towards the player: Protostar 255, Lopp Friendly 363,
  Naturalists 615, ...) or a reputation faction (`Reputation.reputation_faction?/1`)
  can't be hurt by the player, nor hurt it, while the player has no reputation
  amount with that faction or a parent. A reputation the client shows hostile
  (Shunned or below) makes it fightable, as does any reputation entry. Every
  creature some content asks the player to kill stays fightable: one whose kill
  advances a quest objective (`ObjectiveRules.matches?/3` with a kill), counts
  for a challenge (`Challenge.creature_groups/1`) or a public event's kill
  objective (KillTargetGroup, KillClusterTargetGroup), or that a Soldier holdout
  sends (its waves and bosses). Friendly To All (219) is such a faction too (its
  own rows are Beloved towards 165, the players' parent), so of its 4,119
  spawned creature ids only those kill targets can be fought (2026-10-22,
  report 26: a Medic's Discharge at a yeti hit the Crash Survivor 11172 beside
  it, which fought back; before, every 219 creature could be fought). For 219
  the peace is one way: the player can't hurt such a unit, but its own spells
  still reach the player, since a 219 unit never starts a fight and what it
  casts is scripted (the New Player Experience's mines, environmental traps). The
  kill targets keep the New Player Experience's Sim-Turrets and construct,
  Exact Change 4.0 and the Q5905 Skeledroids fightable. Basis: the owner
  doesn't recall attacking the starting areas' locals ("it must start neutral or
  the equivalent"); the client itself would show them neutral and let a player
  try. Kill objectives checked (2026-10-14, per the quest's faction): without the
  kill-target exemption, three kill targets would have been at peace: Shadeweb
  Queen 7537 (Spider Friendly 539, objective 3381), Derelict Silo Squirg 28124
  (Squirg Friendly 373, objectives 9381/9968), Cortex Prime Whitewater 30896
  (Ikthian Friendly 342, objectives 10438/10442); with it, none changes. Where:
  `faction.ex` `at_peace?/3`, `kill_target?/1`; `why/target.ex` says "at peace
  with you"; `test/combat/aoe_peace_test.exs`. Status: designed (owner decision;
  the 219 part designed 2026-10-22, client check pending: a Crash Survivor's
  nameplate colour and whether the client lets a hostile ability target it).
- **AI turrets (EntityType 13) can be attacked, and never move.** NexusForever's
  AiTurretEntity is not a unit; Quest2 kill objectives name CreationTypeEnum 13
  creatures (objectives 21288/21316, "Interrupt the Sim-Turret ... then destroy
  it") and the Sim-Turret casts an interruptible spell (85469). A turret that
  fights stays where it stands (the `:stationary` script flag). Where:
  `spell/unit.ex` `attackable?/1`; `zone/creature_combat.ex` `fight/3`.
  Status: designed.
- **Creature damage multiplier: 1.0 (no change).** A realm can make its creatures hit
  players harder or softer: `config :bezgelor_world, creature_damage_multiplier: x`, or
  `CREATURE_DAMAGE_MULTIPLIER=2.0` in the environment when the server starts (`config/runtime.exs`;
  ignored under `MIX_ENV=test`). It scales the base damage of a creature's hit on a player or on a
  player's pet (`spell/damage_calculator.ex` `creature_scaled/3`), so armour, crits, glances and the
  shield's share work on the scaled hit; damage over time is scaled the same way. A pet's own hits,
  creature-on-creature hits and scripted fixed-damage effects are not scaled. Not retail: there was no
  such knob before, a creature's damage came from its spells and its level, archetype, difficulty and
  tier multipliers only. Status: designed (basis: a tunable for realm operators; the default changes
  nothing).

- **Opening threat: at least 100, and the pull's own threat is kept.** The
  unit a creature enters combat with has at least 100 threat (an aggro with no
  blow yet); threat it already has, such as the hit that pulled the creature,
  is kept. Before, entering combat replaced the pull's threat with 100, so a
  300 damage opener counted as 100 and a second player's 250 hit took the
  creature; entering combat again (a script's attack) also reset the target's
  earned threat to 100. Basis: the 100 is the existing seed, its value is ours.
  Where: `BezgelorCore.AI` `@opening_threat`, `enter_combat/2`. Status:
  designed.

- **Unscripted creatures cast their abilities, not only their auto-attack.**
  Which spells a creature casts is not in the client tables (Creature2Action
  has no cast action; NexusForever has none either), so the lists are our own
  data, `creature_abilities.json` (ids only, built by
  `tools/ground_truth/creature_abilities.py`). Two sources, by Creature2 id and
  Spell4 id: the spells seen cast in combat in retail packet captures by
  quanticascience (#429: at least 5 casts by at least 2 units; reference on
  their account, not checked against captures of ours), and the ability lists
  of the archived Jabbithole creature pages (reference; with thanks to
  Jabbithole's contributors). Captured spells win: a creature with any casts
  only those (source `ours`, or `both` when a page lists it too, its other page
  spells named in `jabbithole_only`); the page list is used only for a creature
  with no capture (`jabbithole`). `designed` is a hand-written override, where
  an empty list turns abilities off. Summoned pets and Spell4 ids missing from
  the client table are left out. Of a list, the creature leaves out its auto-attacks, spells
  whose description says "Auto-Attack" or "Passive", spells with no
  Spell4Effects rows, and spells another listed spell casts through a Proxy
  effect. Scripted creatures (an encounter block, a script's flags or
  auto-attack setting), pets and creatures with a GM attack override keep
  what they had. The timing is ours:
  - an ability takes the place of a swing that is due, and only within swing
    reach (and within the spell's Spell4 range when it has one, edge to edge);
    the next swing waits for the swing interval or the ability's cast bar,
    whichever is longer; the creature stands for the cast bar
    (`CastMethod.stand_ms/1`), as script casts do;
  - each ability first comes up 4 to 8 s (at random) after the creature first
    reaches its target in a fight;
  - an ability's cooldown is its Spell4 `spellCoolDown`, at least 10 s, plus
    0 to 3 s at random, so a pack does not cast in step;
  - two abilities of one creature are at least 5 s apart; of those that are
    up, the one that has waited longest goes first;
  - an evade or a respawn starts the timers again ("All cooldowns on NPC's
    should now be properly being cleared on evasion", PN-09/29/2015); a player
    joining a fight does not.

  Basis: retail creatures cast telegraphed abilities between their swings
  ("Everytime the creature is going to cast an impactful ability, a red decal
  is placed", CRB_Clynch); the cadence of an ordinary creature's abilities is
  not recorded. Where: `Zone.CreatureAbilityRotation` (`@first_use_min_ms`,
  `@first_use_max_ms`, `@min_cooldown_ms`, `@cooldown_jitter_ms`, `@gap_ms`,
  `@not_ability`), `Zone.CreatureCombat` `use_ability/6`,
  `BezgelorData.CreatureAbilities`. Status: to tune.

  Held back: an ability that would hit as its telegraph appears, or 250 ms or
  less after it, as the server runs it (`unwarned?/1`, `@min_warning_ms`;
  proxied spells followed). There is no time to step out. Most of them wait for
  NpcExecutionDelay (Spell4Effects type 35, the wait between a creature's
  telegraph and its hit, #273), which the spell pipeline does not support; the
  250 ms bound is ours. Telegraph rows the client never draws count too. A
  spell with no telegraph in its chain is not an area to step out of and is
  cast. A multiphase spell's phases run from the start of the cast in this
  server, whatever its cast time, so some with a cast bar are held too.
  **Feature switch:** `CREATURE_ABILITIES=false` when the server starts, or
  `config :bezgelor_world, :creature_abilities, false`, turns the feature off
  (every creature only auto-attacks); off in the test config.
  Status: designed.

## Death, corpses, respawn

- **Respawn by rank when the spawn has the importer's 300 s placeholder**
  (every NF-imported spawn): solo Fodder-Challenger 45-75 s, Superior
  90-150 s, Prime 3-6 min, group ranks 4-6 min, raid ranks 4 h, uniformly
  random. Retail timers were randomised ranges ("4-6 minutes to 30-60
  seconds", "1-2 minutes"; normal mobs about every minute; raid trash 4 h;
  reference, docs/research/2026-10-11-combat-audit.md). Where:
  `zone/respawn.ex`. Status: designed from reference, to tune.
- **Per-creature respawn delays:** a creature listed in
  `apps/bezgelor_data/priv/data/creature_respawns.json` comes back after its own delay instead of its rank's
  range, when its spawn carries the importer's placeholder. Basis: delays reported by a contributor from retail
  packet captures; the captures and the script are not published, so we have not checked them. One delay per
  creature, applied every time (retail used ranges). Where: `zone/respawn.ex` `for_creature/4`. Status: reference
  (on the contributor's account).
- **Creature unit flags** (ServerUnitFlags 0x0889): a living creature listed in `creature_unit_flags.json` is sent
  its two flag words right after its create: the client's `Creature2` columns with the listed bits added or removed.
  Corpses get none. Basis: bits reported by a contributor from retail captures, not published or checked; their
  visible effect is not established. Where: `BezgelorData.UnitFlags`, `CreatureView.packets_for/1`. Status:
  reference (on the contributor's account), not tried in a client.
- **Creature visual effects** (ServerSpellVisualListAdd): a living creature listed in
  `creature_visual_effects.json` is sent its effects right after its create. Corpses get none, and only effects
  with no duration in `VisualEffect` are listed (a timed one would play again each time the creature came into
  view). The server keeps no record of them. Basis: ids reported by a contributor from retail captures, not
  published or checked. Where: `CreatureView.packets_for/1`. Status: reference (on the contributor's account), not
  tried in a client.
- **Creature ambient emotes:** a creature listed in `creature_ambient_emotes.json` that is idle, patrolling or
  wandering with a player near plays one of its emotes (by weight, silent) every `gap_ms`, 75-125 % of it. The first
  comes at a random point of the first gap, and a time overdue by more than a gap is drawn again. Not a scripted or
  busy unit, one under incapacitating crowd control, or a quest scene's. Idle ticks are once a second, so short gaps
  run a little long. Basis: ids, weights and gaps reported by a contributor from retail captures, not published or
  checked; the jitter, the first delay and the exclusions are ours. Where: `BezgelorCore.AmbientEmotes`,
  `Zone.Creatures` `ambient_emote/3`. Status: reference (data, on the contributor's account) and designed
  (schedule); not tried in a client.
- **Corpse despawn:** min(30 s, respawn / 2), so a corpse never visibly stands
  up. Where: `zone/creatures.ex` `@corpse_ms`, `corpse_ms/1`. Status: designed.
- **A dead flyer falls to the terrain straight below it** (#405; retail: dying
  flyers came down; the client never lowers a dead unit itself, and
  NexusForever's OnDeath sends nothing about movement). The landing height is
  the client's own terrain (`BezgelorData.Terrain`, from the map files).
  Where: `zone/corpse_fall.ex`. Status: designed (behaviour reference, the
  rest below guess).
- **Who is a flyer: Creature2 flags 0x20 or 0x1000, not 0x200 (swimmers), not
  archetype 29 (objects).** No table names a movement type; on the captured
  spawns of three maps, non-object creatures with 0x20/0x1000 are more than
  3 m above the terrain in 2,059 of 4,113 spawns, those without in 2,482 of
  37,341; 0x200 is on the swimmers. Ground creatures never fall (a bridge or an
  upper floor isn't in the terrain). Where: `CorpseFall.flyer_row?/1`.
  Status: guess (derived from the capture).
- **Falls only from more than 2 m above the terrain** (less is the client's
  own ground correction with state bit 0x100). Where: `CorpseFall` `@min_drop`.
  Status: derived (client movement tick 0x1405b5070).
- **Fall time sqrt(2h / g), g = 9.8 m/s², at least 250 ms**, as one straight
  path at constant speed; state 0x100 so the client puts it on its terrain at
  the end; the corpse turns to its spawn facing. Where: `CorpseFall`
  `@gravity`, `@min_fall_ms`, `commands/4`. Status: guess (no capture of a
  retail fall).
- **Swimmers stay where they die; objects (nests, crystals) too.** Where:
  `CorpseFall.flyer_row?/1`. Status: guess.
- **Terrain files are generated from the client (`tools/terrain/extract_terrain.py`),
  not committed: `BEZGELOR_TERRAIN_DIR`, default `$XDG_DATA_HOME/bezgelor/terrain`;
  without one, nothing falls** (as before, logged once per map). Where:
  `BezgelorData.Terrain.dir/0`. Status: designed.
- **Respawn re-introduction:** the creature is shown again to players within
  200 units. Where: `zone/instance.ex` `@view_range`. Status: designed.
- **Death cancels the player's casts** (ServerSpellInterrupted1 with
  CastResult CasterCannotBeDead 0x39) and drops queued ones. Before, the
  pending cast stayed in the caster and a queued cast could fire after the
  wake-up. Where: `zone/instance.ex` `cancel_casts_on_death/2`. Status:
  designed.
- **Death: the corpse. A dead player stays in control of its own body, which lies
  as a corpse from its death until it wakes; there is no ghost unit.** A test report,
  2026-10-21: "when I'm dead a zombie stands in my place. I should just be the
  corpse on the ground." NexusForever's `Player.OnDeath` adds a GhostEntity (the
  owner's name, race, sex and gear, at the body) and gives it control; the client
  builds a ghost's model as a player's and never gives it the dead pose, so it
  stood on the corpse (docs/research/2026-10-21-dead-pose.md). How retail drew
  its ghost is not settled. `config :bezgelor_world, :death_ghost, true` brings
  NexusForever's ghost back. Where: `zone/instance.ex` `ghost_unit?/0`. Status:
  user decision, NF deviation.
- **Resurrection (superseded 2026-10-14 by "Death: the dialog" below):** Wake Here
  was free, in place, at 50% health with no cooldown (NF). It keeps the 50% health.
- **Out-of-combat health regeneration: MaxHealth / 200 every 0.25 s tick
  (0.5% per tick, about 2% per second), only while out of combat.** NF's
  `UnitEntity.HandleStatUpdate` heals the same amount but in combat too; we
  stop it in combat because a level 3 Warrior would out-heal a same-level
  creature. Creatures heal fully when they evade instead. "In combat" is being
  on a creature's threat list, which lasts while blows pass between them (the
  threat timeout, Combat: creatures). Where:
  `zone/instance.ex` `regenerate_players/1`. Status: NF deviation (rate from
  NF, in-combat suppression ours). *Corrected from the seed: the 2% is NF's
  formula, not our own, and the combat gate was missing.*
- **Dead players can't teleport** ("You can't teleport while dead."); NF would
  keep them dead across the teleport, here the death record lives in the
  zone being left. Where: `bezgelor_protocol/teleport.ex`. Status: NF deviation.

- **Hazards that leave at the end of a one-way path: the avalanche (Creature2 26621)** (player report, 2026-12-02). At
  the end of its slope it played forever and its sound drowned the zone's. It now leaves there and returns after its
  spawn's respawn time. Only listed creatures do; other units on one-way paths (walkers, quest givers, props) stay.
  Where: `@leaves_at_path_end` in `BezgelorWorld.Zone.Creatures`. Status: designed.

## Death: the dialog, Holo-Crypts and two rule sets (#100, #346)

The flow is the retail one from the client's Death.lua (`GameLib.GetPlayerDeathState`); the
numbers come in two named configurations, `config :bezgelor_world, :death_penalty, :gentle |
:retail` (default `:gentle`, the owner's decision on #100; #346 tracks switching to `:retail`).
`!death mode gentle|retail` switches a running server (GM). Research:
docs/research/2026-10-14-death-and-flavour.md.

- `Countdown before any choice (fDeathPenalty): gentle 5 s; retail 10 s` — gentle: the owner's
  "brief countdown, about 5 s"; retail: the dialog's countdown is certain (Death.lua, string
  135371 "Local resurrection waiting on countdown"), its length was server data and no source
  gives it: 10 s is a guess — `BezgelorWorld.Death.values/1` — gentle: user decision; retail: guess
- `Wake Here cost (monRezCost): gentle 10 copper per level (30 c at level 3, 5 silver at 50);
  retail 4 x level squared copper (36 c at level 3, 1 gold at 50)` — gentle: the owner's "small
  credit cost scaled by level"; retail: the cost is certain (Death.lua, string 135373 "You do not
  have enough money to resurrect here"), the formula was server data: the curve is a guess shaped
  like repair prices — `Death.gentle_cost/1`, `Death.retail_cost/1` — gentle: user decision;
  retail: guess, to tune
- `Wake Here cooldown: gentle 2 min; retail 1 h for a Basic account, 30 min for Signature` —
  gentle: the owner's "short cooldown (about 2 minutes)"; retail: patch notes 09/29/2015 ("Free
  players may use Wake Here again after 1 hour, Signature players may use it after 30 minutes";
  post-Reloaded, the era of our client; the pre-F2P value is unknown) — `Death.values/1`, the tier
  from `Account.Tier.of/1` (retail only) — gentle: user decision; retail: reference
- `The cooldown is saved per character (characters.wake_here_ready_at) and survives logout and zone
  changes` — #100 ("the cooldown, persisted per character") — `Zone.DeathHooks`,
  `CharacterServices.set_wake_here_ready_at/2` — designed
- `Wake Here for service tokens while Wake Here cools down: 10 tokens` — GameFormula 1315 dataint0
  (also what the client shows, monRezServiceTokenCost); offered only during the cooldown, as
  Death.lua shows it and NexusForever allows it — `Death.token_cost/0` — reference
- `Auto-release (fForceRezTimer): gentle 10 min; retail 30 min, to the nearest Holo-Crypt` — the
  timer is in the client ("the time before the player is forced to resurrect at the nearest
  holocrypt", LuaDoc); no source gives its length; it keeps ghosts from idling forever —
  `Death.values/1`, `Zone.DeathHooks.info/3` — guess
- `Health on waking: Wake Here 50%, Holo-Crypt and Exit Instance full, another player's
  resurrection the spell's fraction (25%, the Resurrect effect's dataBits00)` — Wake Here: NF;
  the resurrection: Spell4Effects 0x10 rows of the class spells; Holo-Crypt full: a guess (the walk
  back is the cost) — `Death.values/1`, `Spell.Caster` Resurrect — NF / reference / guess
- `Options by place: open world Wake Here + Holo-Crypt; dungeons, adventures, expeditions and raids
  Holo-Crypt + Exit Instance, no Wake Here; tutorials as the open world; battlegrounds keep their own
  respawn (Wake Here, no countdown or cost)` — the death tutorial (TutorialPage 226, text 439062):
  "If you are in the open world, you can either revive at a nearby holo-crypt or pay a fine to
  revive here"; NexusForever offers Wake Here everywhere — `Death.options/3`, `Death.place/1` —
  derived (open world), guess (instances), NF deviation
- `Wake Here stays in the dialog while it cools down (the button shows the time left)` — Death.lua
  shows the Wake Here frame when bWakeHere is set and disables it while fWakeHereCooldown > 0;
  NexusForever leaves the flag out instead — `Death.options/3` — derived, NF deviation
- `A refused choice sends the dialog again` — Death.lua closes the dialog when a button is pressed,
  so a refusal (countdown, cooldown, money) would leave the player dead without one —
  `Zone.DeathHooks.resurrect/4` — designed
- `Open-world Holo-Crypts: the Holo-Crypt units of the retail spawn capture (Creature2 rows named
  "Holo-Crypt"; two in Auroria), else the Transmat Terminals the faction may use` — retail
  Holo-Crypts stood in the camps (patch notes 2014-07-31: "wake at the Holocrypt in Camp
  Virdian"), which is where the terminals stand; the client data has no Holo-Crypt table —
  `BezgelorWorld.HoloCrypt.open_world/1` — reference (units), guess (terminals)
- `Instance Holo-Crypts: the start; a Holo-Crypt an objective names once it succeeded (Stormtalon's
  Lair 4867 "Enable the Invoker's Holocrypt"); the place of every boss the group defeated` — patch
  notes: Datascape holocrypts unlocked after mini-bosses (2014-07-01), Skullcano's outside
  Mordechai's room (2014-07-31) — `HoloCrypt.instance/2` — derived (named), guess (boss places)
- `Tutorial Holo-Crypts: in a tutorial instance (the New Player Experience) the arrival of each
  stage the player's faction uses (the instance data's tutorial.locations: the cryo start, the
  faction's combat lane, the skyplot, the Solitude of Secrets, the faction's docking bay) is also a
  Holo-Crypt; the nearest wins` — no source says where a retail player woke in the tutorial; with
  only the instance start, a death in the combat simulation sent the player back to the cryo bay
  of Rider's Reef, before the hoverboard course — `HoloCrypt.tutorial_arrivals/2` — guess
- `Another player's resurrection: ClientResurrectRequest casts the requester's class spell
  (Warrior 42839, Engineer 42838, Esper 32935, Medic 30330, Stalker 42840, Spellslinger 39079) at
  its target, within 40 units; the first request stands` — the "Class Res" Spell4 rows;
  NexusForever gives the Esper and the Spellslinger the Medic's spell — `Zone.DeathHooks` —
  reference (spells), designed (reach), NF deviation
- `Tests run with countdown 0, cost 0, cooldown 0 and Wake Here everywhere (config/test.exs
  :death_overrides)` — the hundreds of older tests wake at once; the death tests set the real
  values — `config/test.exs` — designed (tests only)

## Flavour: communicator talking heads and death commentary

- `When each instance line plays (talking_heads.json, 65 triggers in Protogames Academy, Ultimate
  Protogames, Ruins of Kel Voreth, Stormtalon's Lair and Skullcano)` — the client rows say what and
  where (server-started CommunicatorMessages rows of the instance's WorldZones or its Comm Call
  speakers); the moment was in retail's server scripts, so each trigger is read from its line's
  text and the order of the rows; each record says derived (the text names the moment) or guess —
  `tools/talking_heads/build.py`, `BezgelorWorld.Scripts.TalkingHeads` — derived / guess
- `Arrival lines (enter, zone, near) play once per character per instance, to that player; the
  others to every player in the instance` — a briefing is for the one who arrives; a boss's fall
  is for the group — `Scripts.TalkingHeads` — designed
- `near triggers: 30 units of the objective's WorldLocation2, checked every second` — Stormtalon's
  Lair has one WorldZone, so its place lines need a position — `talking_heads.json`,
  `Scripts.TalkingHeads` — guess
- `A faction line goes only to its faction (prerequisites 18 Dominion, 19 Exile, checked by the
  server); a row with any other prerequisite is sent with CheckConditions for the client to judge`
  — the client drops server-started rows whose conditions fail when asked to check —
  `TalkingHeads.packets/2` — designed
- `Ultimate Protogames death commentary: one random line of LocalizedText 656103-656110 to everyone
  in the instance on each death, with Phineas A. Rotostar's portrait (Creature2 65788), 8 s` — the
  bank sits among the show's other commentary banks (656111-656148) and no client table references
  it, so the server sent it; the delivery (ServerStoryTextCommunicator, duration) is a guess —
  `talking_heads.json` — derived (lines), guess (delivery)
- `The Death tutorial (Tutorial 289) after each death outside battlegrounds` — its page (226)
  explains Holo-Crypts and Wake Here; the client shows it once — `Zone.DeathHooks.died/3` —
  designed
- `No server message for the Holo-Crypt voice` — the client plays its own Holo-Crypt voice lines
  (the "Enable Holo-Crypt Voices" option, `sound.holoCryptVOEnable`; text 537262 "[this event will
  play a random line from the Holo-Crypt bank]"); NexusForever sends nothing either —
  `Zone.DeathHooks` — derived, to confirm in the client

## Experience and progression

- **Kill XP** = the XP the player's level needs to reach the next
  (XpPerLevel span) x **1%** x the creature's XpMultiplier (UnitProperty2 131
  through Creature2Difficulty, Tier and ArcheType: Fodder 0.2, Minion 0.3, Grunt
  0.5, Challenger 1.0, Superior 1.75, Prime 3.2) x the level modifier, where the
  modifier follows the client's level-differential bands (creature level minus
  player level): **+10% per level above, up to +4 (140%); -20% per level below
  (-1 80%, -2 60%, -3 40%); nothing at -4 or lower** (the client's "Trivial"
  con, "No XP"). A same-level Challenger gives 12 XP to a level 3 player (1% of
  1,150) and 303 to a level 15 one. Basis: the rank weights are the client's
  XpMultiplier column, which matches a Carbine developer's statement exactly
  (Fodder 20%, Superior +75%, Challenger the baseline; `reddit.com/r/WildStar`
  2k7l9u, 2014); the 1% is two player measurements (a level 15 creature at level
  15: 1.00% of the bar, a level 19 one 1.2%; level 35 Wilderrun: 0.7-1.2%); the
  band edges are the client's (TargetFrame.lua `karConInfo`,
  LevelDifferentialAttribute.tbl); the percentages per level are ours. It
  replaced `base quest XP x 0.2 x clusterContributionValueDifficulty` (24 XP at
  level 3, 0.55% at level 15, and the wrong rank weights: Challenger 0.8,
  Prime 1.8). Where: `kill_experience.ex` `@span_fraction`, `@grey_diff`,
  `@max_diff`, `level_modifier/1`. Status: designed, anchored on two retail
  measurements; the level-3 to 10 values have no retail evidence (client check).
- **Rested XP:** 5% of the current level's span per hour offline, after the
  first 15 minutes, capped at 1.5 levels' worth (the cap is retail: "150% of a
  level", fan wiki). Kills and quests take NF's 50% bonus out of the pool (NF
  gives the kill bonus unconditionally and quests none; the fan wiki says rested
  experience "boosts experience gains on quests and kills" and the Flask of Rest
  XP promises "an extra 50% experience as you adventure": client string 719977).
  Rest areas (cities, housing) aren't distinguished. Where:
  `bezgelor_protocol/rested_xp.ex` `@per_hour`, `@grace_seconds`,
  `@cap_levels`; `quest/experience.ex`. Status: designed.
- **Level cap 50** (XpPerLevel); no signature (subscriber) XP bonus. Where:
  `quest/experience.ex` `@max_level`. Status: NF-default.
- **`!character level N` grants the XP the level needs** instead of setting the
  level directly (NF), so the level-up path runs. Where:
  `handler/client_chat_handler.ex`. Status: NF deviation.
- **Persistence of XP is immediate** (quest log writes go through at once); NF
  saves on a timer. Status: NF deviation.
- **A new character's level is the highest its CharacterCreation `xp`
  reaches** (XpPerLevel MinXpForLevel <= xp); NF takes the first level whose
  minimum is at least the experience. The same for the table's values (0 and
  1710 = level 3); NF's would round any other value up. Where:
  `bezgelor_protocol/handler/character_create_handler.ex` `starting_progress/1`.
  Status: NF deviation (found by the day-one run).
- **A level up casts the level-up effect on the player: Spell4Base 53378 ("Animation, PFX and
  Sounds displayed at level up", tiers 1-49) at tier new level - 1**, so 77398 at level 2 and
  77455 at 50. Each tier is one FullScreenEffect (95) of 5 s, a client look only. The tier rule is
  NexusForever's: its ClientReplayLevelHandler casts 53378 at tier level - 1 when the client's
  `GameLib.ReplayLevelUp` asks to see a level's effect again. NexusForever casts nothing on the
  level up itself (XpManager.GrantLevel), so casting it there is our reading; the older single-tier
  1219 and 53234 (NexusForever's path level-up spell) and 61029 ("30-50") are not used. Why:
  production report 13 (bez-mfde), no animation or sound on level up. Where: `Zone.Instance`
  `level_up_visual/3`. Status: derived (spell and tier, from NexusForever and the spell names);
  designed (cast on the level up).
- **A level up restores health and endurance** (2026-12-04): the server casts Spell4 410 on the
  player, whose two SapVital effects give all of the Health and all of the Endurance maximum. This
  replaces the earlier choice that health kept its fraction of the new maximum. Basis: a
  contributor's report of retail packet captures (a level up casts 410), not published and not
  checked by us. A level up of several levels at once casts it once. Where: `Zone.Instance`
  `leveled_up/3`. Status: reference (reported), not tried in a client.
## Loot

Tables are generated from the client tables (`tools/loot/generate_loot_tables.py`
-> `apps/bezgelor_data/priv/data/loot/`); rates are config
(`config :bezgelor_world, :loot`, any key of `BezgelorWorld.Loot.Config.defaults/0`,
merged per tier), times the realm multipliers set from the portal. Research:
`docs/research/2026-10-11-loot.md`. Every rate below is **designed** (no client
table or NF data has drop rates) and **to tune**.

- **A ranked creature whose Creature2 row names no model (model_info_id 0) is a
  "humanoid" for loot; unranked objects still drop nothing.** Basis: the
  Sanctuary of the Swordmaiden's bosses (Shallaos, Rayna, Selene), Torian, Moldjaw
  and the swordmaiden trash have model_info_id 0, so the family-keyed loot tables
  gave them nothing; the Torine sisters are humanoid. Where: `Loot.Profile`
  (`fallback_family/2`). Status: guess.
- **Credits per kill:** 1.25 x level^2 x Creature2Difficulty
  `clusterContributionValueDifficulty`, +-25%, at least 1 copper (about 9 copper
  for a level 3 Challenger, 1 silver at 10, 25 silver at 50; a level 20 dungeon
  boss ~45 silver). Where: `Loot.Config` `credits_factor`, `credits_exponent`,
  `credits_spread`. Status: designed, to tune (replaces KillLoot's
  2 + level^1.6 x 2 x weight).
- **Rank tiers** from the Creature2Difficulty row: rank = (id-1) rem 6
  (Fodder..Prime), group = (id-1) div 6 (solo, group, raid 20, raid 40) - derived
  from the table's rankValue/groupValue columns. Tiers: minor (solo Fodder,
  Minion), standard (Grunt, Challenger), elite (Superior), prime (solo Prime),
  group_trash, group_elite (group Superior), group_boss (group Prime),
  raid_trash, raid_boss (raid Prime). Where: `Loot.Profile.tier/2`. Status:
  designed.
- **Per-tier chances** (junk / materials / sign / gear [purple, blue, green]):
  minor 40% / 15% / 1% / [-, 0.1%, 1%]; standard 65% / 25% / 2% /
  [0.05%, 0.6%, 4%]; elite 85% (up to 2) / 50% / 6% / [0.4%, 4%, 15%];
  prime 100% / 75% / 15% / [2%, 15%, 40%] x2 rolls; group_trash 70% / 30% / 5% /
  [0.2%, 3%, 8%]; group_elite 90% / 50% / 10% / [1%, 10%, 25%]; group_boss
  100% / 100% (up to 3) / 50% / 2 guaranteed pieces (75% blue, 25% purple) +
  50% green; raid_trash 80% / 40% / 15% / [2% purple, 10% blue]; raid_boss
  3 guaranteed (90% purple, 10% orange). One gear roll falls in at most one
  quality band. Where: `Loot.Config` `@tiers`. Status: designed, to tune.
- **Junk:** the family's grey/white items (Item2 category 94, named after the
  creature) with power level in [level-7, level+2], else the nearest; families
  with none use two-word generic junk of their body type; humanoids use
  insignia/keepsakes/fetishes/papers. Where: `Loot.Config` `junk_band_below`,
  `junk_band_above`; `Loot.Roller.junk_pool/2`. Status: designed.
- **Family of a creature = its model's asset folder** (Creature2ModelInfo
  `Art\Creature\<Family>\...`; NPC/character models are "humanoid"; props drop
  nothing); a junk item belongs to the longest family name it contains, the
  family's own name winning ties over another family's alias. Body type =
  majority of its junk's body-part types (Item2Type 222-252), else name hints
  (bot/mech -> mechanical, root/tree -> plant, elemental -> elemental), else
  beast. Where: `tools/loot/generate_loot_tables.py` `build_families`,
  `FAMILY_ALIASES`. Status: designed.
- **Materials (crafting, for later):** beasts drop leather, pelt, bone or meat;
  birds poultry; bugs bug meat; fish fish (Item2 category 110 tiers): the
  highest tier at or below the level, or 50% a meat named after the family;
  1..material_max of them. Signs (category 177, types 339-345) by the same tier
  rule. Generic food tiers only (Tough/Tender/Choice Meat...), not other
  creatures' named meats. Where: `Loot.Config` `family_meat_chance`;
  generator `GENERIC_FOOD_ADJECTIVES`. Status: designed.
- **No pool holds a retired item (Item2.flags 0x4000)**, junk, materials,
  signs and gear alike; a material kind left with no tier (pelt, bone) is not
  offered, so the material roll picks among the kinds that drop something.
  Basis: the client's `Item:IsDeprecated()` returns that bit (WildStar64.exe
  1.7.8.16042, 0x14041ca70) and NexusForever names it `ItemFlags.Depreciated`;
  804 of the 834 "[DEP]" items carry it; the first runecrafting signs (29316-29607,
  all Item2Type 340, no tooltip, no loot pinata) carry it and the seven later
  signs (78089-78095, each with a loot pinata) do not; each flagged survivalist
  material is used by no crafting schematic and each unflagged one by two or
  more. Where: generator `ITEM_FLAG_DEPRECATED`, `deprecated/1`. Status:
  derived (the flag) / designed (dropping empty kinds).
- **Gear pool = Item2.itemSourceId 77, bind on equip, quality 3-6, not a quest
  reward** (the client's open-world random-drop set: "Bandit's ...",
  "Exceptional ..." blues, "Remarkable ..." purples). Required level within
  [level-3, level], widened by 3 each way when empty. Where: generator
  `build_gear`; `Loot.Config` `gear_level_band`, `gear_widen`. Status:
  derived (pool) / designed (band).
- **Smart loot:** 100% of gear rolls pick from what the looter's class can use
  (Item2Category.itemProficiencyId -> ItemProficiency bit against
  Class.startingItemProficiencies; a random member's class for a group).
  Where: `Loot.Config` `smart_loot`. Status: designed, to tune.
- **Realm multipliers** credits/gear/junk/materials, 0..10, default 1, stored in
  `loot_settings`, set from /admin/loot, audit-logged. A chance times its
  multiplier caps at 1. Where: `Loot.Settings`. Status: designed.
- **Loot is pinatas on the ground** (PinataLoot units, one per drop, scattered
  within 1.5 units of the corpse), shown only to the looting party; Explosion
  0 so the corpse throws them at its death animation's loot event. Lifetime
  180 s, then ServerEntityDestroy and ServerLootRemove. Where: `Loot.Config`
  `pinata_scatter`, `pinata_lifetime_ms`; `Zone.Loot`. Status: designed
  (lifetime and scatter; the pinata model and flow are the client's).
- **A pinata is in view like a creature:** sent to a party member within 200
  units of it, destroyed for that member beyond 220 and sent again (with its
  ServerLootNotify) on coming back; the drop itself stays until taken or
  expired. Basis: the client offers the Vacuum key for every lootable pinata
  unit it has, a cash one at any distance (0x1403a64f0), so a pinata the client
  never lost kept "V - loot" up after the player walked off (bez-6a1);
  NexusForever removes every grid entity out of its vision range. The ranges
  are our creature view's (`CreatureView.view_range/0`, `forget_range/0`).
  Where: `Zone.Loot` `sync_views/1`. Status: designed (the ranges; retail's
  view distance is not known).
- **Pinata switch (diagnostic, 2026-10-12):** `!loot pinatas off` hands each
  drop straight to a party member instead of spawning pinatas (drop *i* to
  member *i* mod party size; credits still split between the members near the
  corpse), with no PinataLoot unit and no ServerLootNotify. Added because the
  real client crashed whenever a pinata appeared (every kill, and any login
  while one was still on the ground). Stored as `loot_settings` key
  `pinatas` (1.0 / 0.0), default on (`config :bezgelor_world, :loot,
  pinatas:`). Where: `Loot.Settings.pinatas?/0`, `Zone.Loot.hand_over/2`.
  Status: temporary, until the crash is fixed.
- **A pinata unit carries its creature's model** (ServerEntityCreate
  DisplayInfo = the LootPinataInfo creature's display group entry, e.g. 26461
  for the copper pinata 19830); until 2026-10-13 it was sent as 0, the leading
  suspect for the client crash on pinatas. Basis: every other unit is sent
  with its display info; the client looks the id up as the unit's model
  (0x14047c210) and the pinata's fly-out physics reads the model. `!loot
  pinata nodisplay` still sends 0 for the comparison. Where: `Zone.Loot`
  `pinata_display/1`. Status: designed, to confirm in the client.
- **Pickup reach 30 units** for clicks and vacuum (the client's vacuum radius,
  GameFormula 326); dead players can't loot. Where: `Loot.Config` `loot_range`.
  Status: client value, applied server-side.
- **Money pinata by amount:** platinum from 100 gold, gold from 1 gold, silver
  from 1 silver, else copper (LootPinataInfo rows 18, 17, 16, 2). Where:
  `BezgelorData.Loot.cash_pinata_creature/1`. Status: designed.
- **Tagging:** creatures with Creature2Difficulty above 6 (group and raid
  ranks; GameFormula 957, the client's IsSoftKill rule) are tagged by the
  first player to hit them (and that player's group): only that party loots.
  Solo-rank creatures are soft kill: every contributor's party rolls its own
  loot. A tag lapses when the creature is out of combat. The client's flag
  and creation-type tag conditions aren't modelled. Where: `Loot.Profile`
  (`soft_kill_max_difficulty`), `Zone.Loot.damaged/3`. Status: derived/designed.
- **Group loot:** credits are free for all and split evenly between members
  within 100 units of the pinata (remainder to the looter); a party is the
  group's members alive, in the instance and within 100 units of the corpse.
  Round robin: one member per drop in turn (counter per group), exclusive for
  60 s then free for all. Need before greed: 60 s to roll; need beats greed,
  then the higher 1-100 roll, ties by a draw; a missed roll or a leaver is a
  pass; all pass -> free for all; Need from a class that can't use the item
  counts as Greed. Master: the group leader assigns to a member within 100
  units; after 120 s or if the master leaves, free for all. Master
  assignments are announced with ServerLootWinner value 0xFFFFFFFF. Where:
  `Loot.Config` `roll_time_ms`, `round_robin_ffa_after_ms`,
  `master_ffa_after_ms`, `group_range`; `Loot.Rules`. Status: designed.
- **A new group's loot rules:** items below green (grey and white) are free for
  all, green and up (threshold 3, ItemQuality Good) need before greed, harvest
  first tagger. The client's meaning (GroupLib.SetLootRules(eNormalRule,
  eThresholdRule, eThresholdQuality, eHarvestRule): the normal rule for items
  under the threshold, the threshold rule at and above it) is from the addons
  (RaidFrameMasterLoot, GroupFrame); the default is not: no retail default is
  in evidence (client, addons, archived pages), and NexusForever's
  Group.Initialise rolls everything, which made a party roll need or greed on
  grey vendor trash (production report 25, bez-uooz). The leader can change
  all four as before. Where: `Group.Core` (new group), `Loot.Rules.rule_for/2`.
  Status: designed (guess).
- **Bags full: the item comes by system mail** ("Loot: your bags were full",
  sender "Loot", default 30-day expiry), sent synchronously from the zone.
  Where: `Zone.Loot` `overflow/4`. Status: designed.
- **Loot items merge into existing stacks** (`Inventory.create`) and send
  ServerItemAdd / ServerItemStackCountUpdate. Status: designed.
- **Recent drops log:** the last 500 hand-outs in memory (ETS), not persisted.
  Where: `Loot.DropLog`, `Loot.Config` `drop_log_size`. Status: designed.
- **Settler hub resource drops:** every item a Settler hub names in
  `PathSettlerHub` `item2IdResource00-02` (27 items over 96 hubs) drops from
  each creature whose archived Jabbithole NPC page lists it, at that page's
  recorded share (count / of, e.g. item 14400 "Salvaged Machine Parts" from
  Elderoot Deathcap 36173 at 342/2845 = 12.0%). Item 14400 is the hub 153-155
  (Everstar Grove) resource. The archive lists 14 of the 27 items; 13 have no
  page (`loot/path.json` `unplaced`) and 3 more are listed only for creatures
  with no world-data spawn. The shares are each item's share of a page's
  recorded drops, not a per-kill rate (see `loot/families.json`). One kill
  can drop several items or none, so the real per-kill chance may be higher or
  lower; we use the share as the chance per kill. A client test should check whether a Settler
  gathers parts fast enough (a tier-0 build needs 5) and tune. Where:
  `tools/loot/generate_loot_tables.py` `build_path_drops`,
  `Loot.Roller.path_resource_drops/2`. Status: reference (which creatures drop
  it) / guess (the rate per kill, to tune).
- **Path resources are not path-gated:** Item2 has no requirement field for a
  player path (14400's row has only family 29 "Path", category 111 and the
  tooltip "Path Settler"), and the archived pages carry no path marker, so the
  drop rolls for every looter. Basis: no `Prerequisite` row references these
  items. Status: derived (absence of evidence).
- **Quest items unchanged:** CollectItem drops still go straight into the bag
  (`PlayerQuests.quest_drops/2`), not as pinatas. Status: designed.
- **Discoveries: uncovering one turns up a chest with loot** (2026-11-29, production report 12, bez-wb66). The
  "Discovery - Tier N - Indicator" units (Creature2 11254, 11255, 11256, 11257; about 250 captured) cast
  "Uncovering Discovery" (Spell4 7105, Tier 2 83956: Activate, PathXpModify under prerequisite 35845 (Explorer), a
  30 s Fluff, and for Tier 2 a DespawnUnit 6 s later); nothing summons a chest, and the chest units (15847-15849,
  18021) have no captured spawn, so retail placed it server-side. Designed (a guess): the Generic Discovery Chest
  (18021) appears at the indicator for 2 minutes and the uncovering player's loot drops at it as a creature's does,
  rolled as a solo Challenger humanoid of the player's level for Tier 1 and a solo Superior for Tiers 2-4; an
  Explorer also gets 100, 200, 300 or 400 path XP by tier (the spell's PathXpModify has no amount the server can
  read); a player uncovers an indicator once while their session lasts (Tiers 1 and 4 do not despawn). Where:
  `Zone.Discoveries` (`profile/2`, `chest_ms/0`, `path_xp/1`), `Zone.Instance.discovery_uncovered/3`; logs
  `[Discovery]`. Status: designed.

## Classes and resources

- **Focus pool: 1000** for Esper, Medic and Spellslinger, regenerating 1.1%
  of the pool per second in and out of combat (UnitProperty2 default 0.011 for
  properties 107/108). Basis: no starting item gives BaseFocusPool and NF seeds
  none; costs at levels 1-6 run 16 to 152. Where:
  `spell/player_properties.ex` `@focus`. Status: designed.
- **Spell Power** (Spellslinger) regenerates **5% of the cap per second** and
  starts full. Basis: NF has no rate (ResourceRegenMultiplier_4 is unseeded).
  Where: `spell/player_properties.ex` `@class` (property 20). Status: designed,
  to tune.
- **Suit Power** (Stalker) regenerates 3.5% per second (NF's seed, property
  19). **Starting full** for Suit Power, Spell Power and Focus is ours; NF has
  no vitals. Where: `spell/vital.ex` `@regenerating`, `initial/1`. Status:
  NF-default (rate), designed (start full).
- **Kinetic Energy, Volatility and Psi Points start at 0 and never
  regenerate**; NF's "Warrior kinetic regen 1.0" seed (property 17) is ignored.
  Where: `spell/vital.ex`. Status: designed.
- **Actuators (Medic) start full and regenerate while out of combat**, one per
  1.5 s, and not at all in combat. Basis: the Medic resource's own text (client
  text 500710) says Actuators "start full and regenerate while out of combat";
  the client and NF give no rate, so 1.5 s per Actuator is ours (the pool is 4,
  about 6 s from empty) and **to tune**. Resource1 (vital 6) is also the other
  classes' builder resource (Kinetic Energy, Volatility, Psi Points), so the
  pool is found through the class's own resource mapping (for the Medic
  `Class.vitalEnumResource01` is Vital Actuator, 18; for the others it is 4, 26
  or 0), not an id table; the other classes still start at 0 and do
  not regenerate. Where: `spell/vital.ex` `@actuator`, `@actuator_regen_ms`,
  `initial/2`, `regen/6`, `actuator_max/2`. Status: designed, to tune.
- **Kinetic Energy drains in and out of combat** (a community contribution):
  1.5 s after the Warrior's last gain, 40 every 250 ms while at 800 or more and
  30 below, times UnitProperty2 117, and not at all under Overdrive. That it
  decays, and that Overdrive stops it, is the client's text; the delay, period
  and step have no source we can check. The zone applies it once a second.
  Where: `zone/player_resources.ex` `kinetic_drain/2`. Status: guess.
- **Resource decay out of combat:** Volatility (Engineer) and Psi Points
  (Esper) drain at 10% of their maximum per second
  once the player has been out of combat (and without gaining any) for 3 s.
  The Medic's Actuators don't. Basis: the client and NF have no rate; the
  Warrior stance passive's -1200 Kinetic Energy (Spell4Effects 108420, gated
  on not having the Stance Dancer AMP 59092) is a stance-switch dump, not a
  decay. Where: `spell/vital.ex` `@decay_delay_ms`, `@decay_rate`,
  `@decaying_classes`. Status: designed, to tune.
- **Pulse Blast casts "Add 15 Volatility" (Spell4 42148)** when its last phase
  executes. The tooltip names it but no table links it. Where:
  `spell/designed_links.ex` `@links`. Status: designed.
- **`!character resource <vital> <amount>`** (GM) edits a class resource. Not
  in NF. Where: `handler/client_chat_handler.ex`. Status: designed.

## Movement: sprint and dash

Evidence for everything here: `docs/research/2026-10-13-sprint-and-dash.md`.

- **Endurance (500) and Dash (200) start full** on every zone entry, in the
  player's ServerEntityCreate (Stats 2 and 9) and the zone's stat updates.
  Maximums are NF's property seeds (ResourceMax_0 9 = 500, ResourceMax_7 38 =
  200); NF also sets the stats to 500 / 200 in `Player.Initialise`. Where:
  `spell/vital.ex` `@regenerating`, `protocol/map_entry.ex` `entity_spawn/3`.
  Status: NF-default.
- **Endurance's base regeneration is a share of the maximum every 100 ms:**
  NF's seed 0.0225 (property 16) of 500 is 11.25 every 100 ms, 112.5 a second
  on the zone's 1 s resource tick, a full sprint meter from empty in about
  4.4 s (five ticks). Basis: retail timing, not client data. Fuzznip timed the
  server's refill at about 44 s from empty and old retail recordings at about
  4.4 s ([PR 447 comment](https://github.com/jrimmer/bezgelor/pull/447#issuecomment-7369133747)).
  Only the seed is read per 100 ms, before aura modifiers: flat modifiers keep
  their per-second effect (Sprint Regeneration I, Spell4 56942, +0.07: 35 a
  second, not about 460 a second as a per-100 ms reading would give), since
  the timing covers the base meter only; percentages scale the whole rate;
  Daze's flat -1.0 still stops it. The refill is faster than a held sprint
  drains a full meter (5 s), as in the recordings. Where: `spell/vital.ex`
  `regen_base/1`, `zone/player_resources.ex` `regen/5`. Status: reference
  (the 4.4 s refill, a community timing of retail recordings); designed (the
  1 s step, and the flat modifiers' per-second reading).
- **Dash regenerates 4.5% of its maximum every half second** (a community
  contribution): 18 per second, one dash back in about 5.5 s, a full bar in
  about 11 s, applied on the zone's 1 s resource tick (18 at once), in and out
  of combat. The number 0.045 is NF's seed (property 39); no client table gives
  its period, and no retail timing of a dash has been found (a 2014 account of
  Suit Power's rate reads the same way, which is indirect). Where:
  `spell/vital.ex` `@regen_period_ms`, `zone/instance.ex`
  `regenerate_resources/1`. Status: NF-default (rate), guess (period).
- **Endurance and Dash stat updates go to the player only** (not the zone):
  only the player's sprint meter shows them, and they change every 250 ms while
  sprinting. Where: `zone/player_resources.ex` `@own_stats`. Status: designed.
- **Out of combat in Sprint mode the server keeps Sprint - Tier 2 (80529,
  +50% move speed, no cost) on the player.** Basis: the client sends no sprint
  request in Sprint mode out of combat (0x1403980a0), raises SprintStateUpdated
  for 80529 only in Run mode (its indicator already shows the sprint in Sprint
  mode), and text 410773 says "Outside of combat, you'll constantly sprint,
  without tiring". Which side applied the speed in retail isn't recorded.
  Where: `zone/mobility.ex` `mode_actions/3`. Status: designed (inference;
  client test).
- **Entering combat removes the free sprint; leaving combat in Sprint mode
  casts it again.** Basis: text 687255 ("In combat, however, you will stop
  sprinting"). A held combat sprint (1316) carries on. Where: `zone/mobility.ex`
  `{:combat, _}`. Status: designed.
- **Sprint and dash are refused while dead or mounted** (riding already
  gives Mount Sprint 80530). Where: `zone/mobility.ex` `decide/4`. Status:
  designed.
- **The server picks the sprint spell by combat state only.** The client also
  uses the combat sprint (1316) out of combat in two match types (a field of
  its match state equal to 3 or 8, 0x1403980d6); those aren't identified, so
  out of combat is always the free sprint. Where: `zone/mobility.ex`. Status:
  designed (open question).
- **Dash and sprint casts are not user-initiated** for the caster: no global
  cooldown (the spells' GlobalCooldownEnum 1 would otherwise start the
  abilities' channel), no dismount. The client enforces the dash's own 250 ms
  cooldown (SpellCoolDown 114). Where: `zone/instance.ex` `run_mobility/3`
  (`cast_for/4`). Status: designed.
- **A UnitPropertyModifier with no value on a ResourceRegenMultiplier stops
  that resource regenerating** (Sprint 1316's effect 1923 on property 16 has
  dataBits02 and 03 zero; the tooltip says "Sprinting disables Endurance
  regeneration"). Where: `zone/mobility.ex` `regen_blocked/1`. Status:
  designed (reading).
- **A resource above a lowered maximum drops to it** when a modifier aura
  lands (a Walatiki carrier's -200 Dash maximum leaves 0 Dash). Resource
  maximums and regeneration use the aura-modified properties. Where:
  `zone/player_resources.ex` `clamp/2`, `effective_properties/1`. Status:
  designed.
- **The movement mode is kept in the session** and given to each zone the
  player enters: the client reports it once, with ClientCombatOptions.
  Where: `handler/movement_speed_update_handler.ex`,
  `handler/world_entry_handler.ex`. Status: designed.

## Quests

- **Quest-state copies of an NPC: a player sees only the copy their quest state shows** (2026-10-21, report 52,
  bez-95d). Creature2 `prerequisiteIdVisibility` names the quest state a unit is for: Artemis Zin of the Levian
  Bay Exo-Lab is 26072 until "The Elder Cube" (8826) and 50949 ("Post Q8826") from then on, whose prerequisite
  19189 is 8826 achieved, completed, or its objective done. A test character that had not taken 8826 saw 50949 beside
  26072, so the client does not hide such a unit by itself (an earlier note, 2026-10-13 player commands, said it
  did). The zone keeps a unit out of a player's view while their quest log does not meet its gate, and brings it
  back when it does (`Zone.VisibilityGates`, `Zone.Instance` `refresh_gates/2`, `CreatureView.enter_world/3`).
  Only gates of quest conditions are applied (QuestState 6, QuestObjective 68, IsObjectiveActive 43, the
  objective progress types 22, 23, 33-36, and nested prerequisites of those); a gate with any other condition
  (a level, a faction, a public event) is not, and its unit stays in view as before. In the levelling worlds
  that is 2,186 captured spawns of 473 creatures and 180 designed spawns of 148. Units spawned after the zone
  loads (scripts) are not gated unless their creature has a spawn at load. Basis: the client table (derived);
  that the server, not the client, hides them is inferred from the report. Open: 26072 has no gate, so once 8826
  is achieved both copies stand there (what retail did with the earlier copy is not
  in the tables). Status: derived; client test: a character sees one Artemis Zin at the Exo-Lab before taking 8826,
  and 50949 appears beside her once it is achieved.

  **Our choice: the Levian Bay gate opens for a player once the Exile Warbot is down** (2026-12-03, production
  reports 304, 532, 739: "After warbot is destroyed, gate does not open"). The gate in front of the Exile transport
  ship of "A Daring Escape" (5866) is Creature2 26859 "Q5866 - Gate - Levian Bay - ACT III", a Platform unit on the
  gate's map prop (ActivePropId 1156734) in the captured world, which the zone never spawned. Retail (read from the
  client, `Zone.Creatures` `@open_state_props`): the row puts AP_State1_Idle (1120) first in its animation priority
  with no prerequisite, WildStar64.exe 0x14046c700 picks it and 0x14046e720 plays it, and the gate model
  (PRP_Fence_ProtostarSpaceGeneric_009.m3) shows AP_State1_Idle after its 1.6 s AP_State0_State1, so the unit is the
  gate open; the map's prop alone is the gate shut. The unit has no visibility prerequisite. Ours: it is shown to a
  player who meets Prerequisite 19516 (any of: 5866 completed, its objective 1 "Use the Navigation Controls" active,
  5866 achieved), a quest-only entry no client table names, so a condition of retail's server; that it gated this
  unit is our reading (`Zone.VisibilityGates` `@designed`). `/c why` near the gate says what opens it. Status:
  designed; that the client draws the unit open and lets players through is read from its code, not yet tried in a
  client.

  **Our choice: where the zone has no copy for the player's step, the copy it has stands in** (2026-10-21,
  bez-95d audit). The audit of the release scope (`test/quest/visibility_gates_audit_test.exs`, 817 quests,
  2,931 spawned givers, targets and receivers of which 325 are gated) found five roles that a gate alone hides
  at the moment the quest needs them, each because the copy the game shows then has no spawn here: Sergeant
  Kormak 21263 (takes in "He's the Brains" 3765 once achieved; 16664 is hidden then), Botsmith Redfield 34936
  ("A Call to Arm" 4294), Sera Melfield 19720 (the copy to follow in "The Focus of Air" 5014), Conservationist
  Caius (his eavesdropping step in "Delivering the Bad News" 5914 names 26119, hidden while the vignette copy
  26997 plays) and Rogum 53295 (the optional tour of "Touring Woodhaven" 9087). A gated-out creature stays in
  view while the player needs it and no other creature of the zone can serve: a receiver of a quest they have
  achieved (unless the communicator takes it in), or a creature an open objective names
  (`VisibilityGates.stand_ins/3`, `Quest.ObjectiveRules.matches?/3`). That is how those units stood before the
  gates were applied; where the zone has the right copy (Artemis Zin) the gate decides as before. Basis: none
  in retail, which had the copies; a stand-in until they are placed (designed spawns at the spawned copy's
  place would be the fuller answer). Status: designed; client test: hand in 3765 to Sergeant Kormak at Tremor
  Ridge, and eavesdrop on Caius in 5914.

  **`/c quest prep` reaches the step a quest's own units are shown at.** A gate is a prerequisite in all but
  name: Arwick Redleaf, the only giver of "Arwick's Revenge" (6310), is shown once 8784 is achieved or
  completed, which neither 6310's quest fields nor its Prerequisite entry name. `Quest.Chain` reads the quest's
  givers, receivers and objective creatures at their moments and, where every unit of one is gated and the
  chain so far shows none, follows the quests the first satisfiable gate asks for (6310, 6311, 7003, 7016 and
  6598 in the release scope). The audit also settled what the gates read: IsObjectiveActive (43) is the
  client's (0x14049f3d0, now established in the semantic registry), and no hidden role is left that a copy
  does not explain. Status: derived.

- **A quest turn-in whose item rewards do not fit the bags is refused with ServerGenericError ItemInventoryFull
  ("Your inventory is full"); the quest stays Achieved and nothing is given, taken or mailed.** From the client:
  it does not check the bags before ClientQuestComplete (`WildStar64.exe` 0x140557000, the turn-in sender, only
  checks a tradeskill reward the character already has), the text exists (GenericError 0x1B, string 0x12020,
  handler 0x1403cc530) and NexusForever refuses a quest accept for pushed items the same way
  (`QuestManager.QuestAdd`). Our choice: that the server also refuses the turn-in (NexusForever's `QuestComplete`
  does not, and no client text says retail mailed a quest reward; its only mailing text is for store items). Fit
  is counted after the pushed quest items are taken back, stacking onto existing stacks first. Where:
  `Zone.PlayerQuests` `turn_in/4`, event `quest.turn_in_refused`. Rewards given outside a turn-in (script rewards,
  gathering starter tools) are still mailed when the bags are full. Status: designed, a guess: what retail did is
  not known (refused, or mailed the reward). Settles it: footage, an archived guide or forum post, or a player who
  remembers. If retail mailed, the alternative is to mail the reward and say "Your bags are full: <item> was sent
  to your mailbox" (bez-8yc).

- **A quest accept whose pushed items, or quest-gated items it supplies, do not fit the bags is refused the same
  way: ServerGenericError ItemInventoryFull, and the quest is not taken.** NexusForever refuses it
  (`QuestManager.QuestAdd`, the TODO in `QuestLog.add`). Accepted anyway, the quest would be missing the item its
  objectives need: in the 2026-10-22 Exile esper run (bot3) quests 4951, 3769, 4743 and 4982 were accepted and their
  items (12635, 6938, 12444, 12689) were absent at the same second. The bags' state at each accept is not in the
  report, so full bags are the cause the test reproduces, not one the run measured. Same fit rule as the turn-in
  (`Zone.PlayerQuests` `accept_run/3`, event `quest.turn_in_refused`). Status: designed, a guess (the refusal is
  NexusForever's behaviour, not footage).

- **Quest starter drops: an item that starts a quest drops from the creature the quest names or an archived
  page sees dropping it, once, while the quest is not taken.** 131 quests have a starter item (Quest2
  `preq_item` whose Item2 `quest2IdActivation` is the quest) and no creature gives them; the item is the
  trophy the quest text describes ("You've recovered a Soul Stone from Gloomstone's pile of rubble"). No
  client table says what drops it, so `tools/quest_starter_drops.py` writes
  `apps/bezgelor_data/priv/data/quest_starter_drops.json`: an archived Jabbithole NPC page's drop list holds the
  item (provenance `reference`, the page in `basis`), else the `$(creature=N)` ids in the quest's text minus its
  givers and receivers (`derived`); the rest are `unplaced` with the reason. A kill of a listed creature gives
  the item (count 1, whatever the creature's rank) when the player has neither the item in the bags nor the
  quest in the log, a Completed quest counting as in the log unless it repeats. Where:
  `zone/player_quests.ex` `quest_drops/2`, `starter_drops/2`; `quest/quest_log.ex` `check_starter/2` accepts
  such a quest while its starter item is held (`ctx.holds_item?`); `BezgelorData.Store.quest_starter_drops/1`.
  Status: designed (to tune: whether retail made every trophy a guaranteed drop the first time). The item drops
  only for a character who can take the quest: its faction, race and class (a Dominion character gets no Exile
  trophy), so a trophy of a quest nobody of that character's kind can take never fills a bag slot for good (bez-f9c).

- **Abandoning a quest takes its quest items back, as completing it does.** The items a quest pushed on accept, the
  ones its CollectItem objectives gathered, its starter item and a supplied activation item leave the bags when the
  quest is abandoned (or was botched and is abandoned), through the same `take_item` events a turn-in uses. Before,
  they stayed in the bags: quest items are never sold or discarded by a careful player while their quest might still
  need them, so an abandoned quest cost bag slots for good, and a full bag now refuses turn-ins (bez-f9c). Basis:
  NexusForever reclaims pushed items on completion only; that nothing is left of a quest that is gone is ours, and
  the audit row C14 ("a quest abandoned or completed removes its pushed and collected items") already said so.
  Where: `quest/quest_log.ex` `abandon/2`. Status: designed.

- **An account currency quest reward (Quest2Reward type 7) is added to the account's balance when the quest is
  turned in, inside the turn-in's database transaction, and told to the client by ServerAccountCurrencyGrant**
  (#384). Retail's amounts are the table's (`objectId` an AccountCurrencyType, `objectAmount` the amount); what is
  ours is when and how: the grant is one of the turn-in's writes, so a failed grant undoes the whole turn-in (the
  quest stays Achieved), and there is no cap, no Signature or Essence bonus (the packet's two bonus fields stay
  0). Basis: the client's QuestLog, Dialog and CommDisplay addons show the reward from the client table and
  nothing from the server, and the grant packet is the one NexusForever's AccountCurrencyManager sends; whether
  retail sent the packet at the turn-in or only at the next sync is not known. Where: `quest/quest_log.ex`
  `reward_entry/2`, `zone/player_quests.ex` `perform/2`, `quest/store.ex` `add_account_currency/4`. Status:
  designed (to confirm in the client: the Omnibits count after "A Claim to Stake").

- **Group finder reward rotations** (`reward_rotations.json`): the listed rotations are played in turn, 1 hour,
  2 hours or a day long by content type (a day turns at 10:00 UTC). Finishing the content's public event pays once
  per character and rotation: base x 7 of the rotation's essence (the base is the type's essence per point times the
  rotation's bonus) and its item. Designed: the base of dungeons and battlegrounds is the expeditions', and every
  player gets the Signature part. The claim is stored (`reward_rotation_claims`) before paying, so a crash in
  between loses that payment rather than paying twice. Without RewardRotationModifier and RewardRotationItem
  nothing is offered. Basis: rotations, durations and amounts reported by a contributor from retail captures, not
  published or checked. Where: `Rewards.Rotations`. Status: reference (on the contributor's account) and designed;
  not tried in a client.

- **A rotation essence quest reward (Quest2Reward type 10, the 86 level 50 dailies and weeklies: `objectId` 0,
  `objectAmount` 24, 40 or 240) pays the amount in the essence of the day, chosen by `rem(quest day, essences)` over
  the distinct AccountCurrencyTypes of the `RewardRotationEssence` rows the character's level allows (15 Crimson,
  16 Cobalt, 17 Viridian, 18 Violet; sorted by id), the quest day turning over at 10:00 UTC, the dailies' reset**
  (#401). The reward has no currency of its own: retail paid what the reward rotation had on offer, and the rotation
  schedule is a server table the client does not have, so which essence is on offer on a day is ours. Everyone gets
  the same essence on the same day and the four take turns. It is paid to the account like type 7 (one of the
  turn-in's writes, ServerAccountCurrencyGrant). Not done: the premium `RotationEssences` reward property (38) that
  multiplies it for Signature accounts. The group finder's rotations (below) do not feed this reward. A character below the rows' level (50) gets
  nothing and the log says so. Where: `rewards/rotation_essence.ex`, `zone/player_quests.ex` `perform/2`,
  `quest/quest_log.ex` `reward_entry/2`. Status: guess (client check: do the dailies pay a different essence on
  consecutive days?).

- **A tradeskill quest reward (Quest2Reward type 5, quest 6380, `objectId` 21 Tailor) teaches the tradeskill for free
  when the turn-in is done, and tells the client by ServerProfessionUpdate, like learning at a trainer** (#401). The
  client's Dialog and CommDisplay addons list the reward by its tradeskill name; whether retail swapped a tradeskill
  out for it is not known. A character with both primary slots taken, or that already has the tradeskill, gets
  nothing (the quest still completes and the log says why): the quest cannot choose which tradeskill to drop. Where:
  `tradeskills.ex` `grant/3`, `zone/player_quests.ex` `perform/2`. Status: designed.

- **EnterArea objectives with neither a marker nor a QuestDirection location are placed by hand** (#400): 3302
  Mojo Moodies (objective 10202) in Deadwind Hollow, 6897 Decontamination (13714) in the Belabog Containment Camp,
  9690 Goldenhand's Cut (18773) at the markers of its twin objective in Anu Ani Village; 8183 (14979), 8185 (15096)
  and 8259 (15016) by the WorldZone the client table names (Observation Exo-Lab XC1, Bloodwater Cavern), completed
  on entering it. Basis: the quests' own text links a WorldLocation2 or, for the three of the Coralus family, the
  client's WorldZone table; the retail trigger volume (TriggerVolume2) is not in the client data. Each record says
  what it rests on (`provenance`, `basis`). The three Coralus quests (14 quests, zone 1480, no giver, no receiver, no
  spawns, a world with no spawn data) cannot be started in any case. 6652, 6656 and 13975 are test or unused rows no
  quest holds and stay unplaced. Where: `designed_quest_areas.json`, `quest/designed_areas.ex`, `quest/info.ex`
  `put_designed_area/1`, `zone/player_quests.ex` `zone_entered/4`. Status: designed, the Coralus three guess (the
  three placed with a marker are hidden and optional: nothing shows in the client).

- **Area objectives** (EnterArea, marker-only ActivateEntity) complete when the
  player is inside a `worldLocationsIdIndicator` WorldLocation2 marker:
  horizontal distance <= max(radius, **15**), vertical <= `maxVerticalDistance`
  or max(radius, **20**) when that is 0. Basis: the real trigger volumes are in
  map files we don't have. Where: `quest/objective_rules.ex` `@min_radius`,
  `@min_height`. Status: designed, ask for client feedback.
- **An ActivateEntity objective whose `data` names no unit is a place, like EnterArea's trigger volume, when it has
  no marker of its own: it is placed at its QuestDirection's first entry and done there** (bez-33ji, 2026-10-23). The
  test (`ObjectiveRules.volume_data?/1`): type 5, no TargetGroup, `data` neither a Creature2 nor a TargetGroup of
  units (types 1, 9, 10, 11). 23 rows of the table; the one placed is "Leave the Recombination Chamber" (Blinding
  Light 6882, objective 12845: `data` 3989, a faction TargetGroup; QuestDirection 133, WorldLocation2 25605 in the
  Bio-Mech AH47 Complex). Rows with a marker of their own are not read as places (the marker can be the unit a
  script used, as the New Player Experience's mine step 21315). Basis: the same reading as the data-less rows
  placed by direction; the retail trigger volume is a server table. Where: `quest/objective_rules.ex`,
  `quest/info.ex` `put_direction/2`. Audit of the family: docs/design/quest-objective-coverage.md. Status: designed.
- **Stand-ins for three ActivateEntity objectives nothing completes, one per audit class** (2026-10-23). Our design
  choice, not retail evidence: retail's server script completed these rows and nothing in the client data says how.
  (1) `sole_step`, "Look to the sky" (They're Back! 3766, objective 4855, the quest's only objective): done when the
  quest is accepted, as a hidden objective nothing drives (bez-8fzv). (2) `follow_up`, "The cure worked!" (The New
  Plague 5618, objective 13062, sequential after "Use I.V. units to cure prisoners"): completes with the step before
  it, as a CompleteEvent with no event does (bez-83i0). Both are limited to the audited row, because the rest of each
  class holds steps the stand-in would hand over for nothing (a puzzle, a taxi ride, a five-player watch party, "Use
  the Content Finder to complete a Prime Expedition"). (3) `store`, "Purchase "Title: Smart Shopper" ... and redeem it
  to your character inventory" (Learning to Shop 10510, objective 21267): taking the item the text quotes from the
  account inventory into the character completes it; the rule reads the text, so it is the whole class (bez-5n9o).
  Basis: the objective texts; the chains need the steps done (3766 opens 3770, 5618 opens 5620). Where:
  `quest/objective_rules.ex` `sole_step_stand_in?/1`, `follow_up_stand_in?/1`, `redeem_matches?/2`; `quest/info.ex`
  `undriven?/1`; `quest/quest_log.ex` `complete_paired_events/3`; `account/items.ex` `take/2`, `zone/player_quests.ex`
  `redeemed/2`. Audit: docs/design/quest-objective-coverage.md. Status: designed stand-in; client check: each quest
  completes in game and the next one is offered.
- **A hidden, required, sequential ActivateEntity objective with `data` and no TargetGroup completes with the step
  before it** (2026-12-03). One row of the whole table has this shape: the second step of Capture the Mercenary
  (5607, objective 8295, `data` 30705), after the fight with the mercenary (8294, TargetGroup 3254 = creature 9794).
  30705 is the Spell4 the mercenary's activation prompt names, tagged with the quest's id, whose one effect (type
  81, RavelSignal, a hypothesis) signals the server's script: retail's script completed the step, and no player
  holds or casts that spell. A Creature2 30705 exists too, an unrelated effect unit, which the designed spawns
  placed at the step's marker; players fought it, and a kill of the unit an ActivateEntity names does not count.
  The generator now places nothing for such a step (`tools/designed_spawns/generate.py` `targets`). On build
  1.1.1, 13 characters held the quest with the fight done and none ever finished it. Basis: the spell and the
  prompt; the script itself is not in the client data. Where: `quest/objective_rules.ex` `hidden_follow_up?/1`;
  `quest/quest_log.ex` `complete_paired_events/3`. Status: designed stand-in; client check: the quest completes
  when the mercenary is defeated, and quest 3163 is offered.
- **An ActivateEntity objective whose text says "Equip the $(item=N)" is done when Item2 N is equipped** (bez-33ji,
  2026-10-24). The test (`ObjectiveRules.equip_item/1`): type 5, `data` 0, no TargetGroup, full or short text
  starting `Equip the $(item=N)`. 14 rows of the table: the second step of the twelve Tradeskill Hub missions
  ("Talk to <hub NPC> to get your Novice's Laser Pickaxe", "Equip the $(item=12631)", "Collect 5 iron chunks";
  Celestion Mining Expedition 9031) and "Equip the Genesis Key" of Attuning the Key (10500, 10501). The equipment is
  read after every inventory operation and when such a quest is accepted (`PlayerQuests.equipment_changed/1`), so a
  tool equipped before the quest counts; once done, the step stays done if the item is taken off. Basis: the
  objective's own text names the item (its only link to it) and the missions' texts say the player equips the tool
  (docs/research/2026-10-12-gathering-tools.md); what retail's script listened for is not in the client data. Where:
  `quest/objective_rules.ex` `equip_item/1`, `zone/player_quests.ex` `equipped/2`, `equipment_changed/1`,
  `zone/instance.ex` (`items_changed`). Audit: docs/design/quest-objective-coverage.md (class `equip`). Status:
  derived from the text; client check: equip the Novice's Laser Pickaxe with Celestion Mining Expedition (9031)
  taken and see the step tick.
- **A quest foe the player's own side cannot fight turns hostile while its kill objective is active**
  (bez-wcfo, 2026-10-23). While a player has a quest of one side (Quest2 `questPlayerFactionEnum` 0 or 1) whose
  kill objective (types 2, 8, 15, 16, 46) is active (Accepted, unfinished, no sequential step before it
  waiting), every live unit in the zone of a creature that objective counts, which the player could not fight
  (`Faction.units_hostile?/2`) and which is no service NPC, takes Faction2 **218** "Hates Player" (its spawn
  definition and entity; ServerEntityFaction to its viewers) and, within **30** units of the player, starts its
  fight with that player. It stays so until it dies and takes its own faction back at its respawn, unless a
  player in the zone still needs it turned. "The Face of Justice" (6591): Pyrius Octavian 51440 ("Q6591 Combat
  Evil Guy - Script Spawned", Faction2 170 "Dominion NPC", Beloved to Dominion players) turns when the
  confrontation (objective 16170) is done. Basis: the creature's own row says it was a script's combat copy and
  the quest asks for the kill; 218 is the client's own hostile faction (its rows: level 0 towards 165, the
  players' parent; no player row names it, so players see it as attackable); the captures show retail spawning
  units on a faction other than their Creature2 row (Air Bursterbot 53057: 218 captured on 170). Which faction
  and moment the retail script used is not known. Of the level 1-15 quests only 6591 is in the levelling scope;
  3012, 3555, 3752 and 3834 (untitled rows) and 3731 (a test quest) have the same shape. A quest for both sides
  is left alone. Where: `quest/foes.ex`, `zone/quest_foes.ex`. Status: designed (client check: Pyrius's name
  turns red after the confrontation and he attacks).
- **EnterZone (17) is done on arrival in the WorldZone its `data` names, never at
  its marker; the marker counts only when `data` names no WorldZone.** NexusForever
  reads `data` as the zone id ("data = ZoneId") and credits it on the zone change, and
  every non-zero `data` of the 199 rows is a WorldZone but one (6389's 967, a row no
  quest uses). 129 of them have their marker
  outside that zone, at the way in: the teleporter in Bloodfire Village for "enter
  the Combat Training Room" (19137, `data` 4820 in world 3406), the taxi kiosk in
  Gallow for "fly to Thayd" (7669, `data` 122), a ship's dock for an expedition. The
  marker rule credited those at the departure (test report 2026-10-21, quest 10037).
  The quest's receiver stands in the destination in the 1-15 cases checked (taxis,
  expeditions, The Path to Celestion, Auroria Deployment), so arriving is needed
  anyway. A player who is already in the zone (or one inside it) when the quest or
  the step comes is credited at the next move: the zone of the last ClientZoneChange
  counts as being there (designed; retail's rule for this case is unknown). Where:
  `quest/objective_rules.ex` `destination_zone/1`, `location_objective?/1`;
  `zone/player_quests.ex` `zone_entered/4`, `moved/3`. Status: derived (the
  reading of `data`) / designed (already there).
- **Trigger volumes from WorldLocation2:** radius <= 1.0 is widened to 3.0.
  Where: `trigger_manager.ex` `@default_radius`. Status: designed.
- **CollectItem drops:** each kill **or activation** of a creature in the
  objective's target group gives 1 quest item while the objective is short.
  Basis: no drop data; some sources can't be killed (the Loftite Crystals of
  "By Leaps and Bounds", faction 219, collected "by jumping through" them;
  activation added after the day-one run). Where: `zone/player_quests.ex`
  `quest_drops/2`, `activated/2`. Status: designed.
- **Collect item drops: a CollectItem objective's quest item also drops from the creatures an archived page
  saw dropping it** (2026-10-24, bez-0pdf). The TargetGroup is not the whole story: the Pure Loftite Fragment
  (6998) of "By Leaps and Bounds" (3777, objective 4859, TargetGroup 7534 = the Loftite Crystal 13120) is 5674
  of the 11551 drops recorded on the archived Jabbithole page of the Shoveljaw Boulderback (2409) and 777 of
  2126 on the Shoveljaw Crusher's (61554). `tools/quest_collect_drops.py` writes
  `apps/bezgelor_data/priv/data/designed_collect_drops.json`: for every CollectItem objective, all levels, whose
  item is a quest item (Item2Family 24; a quest item drops only for its quest, so a recorded drop is that
  quest's), the creatures whose archived NPC page lists the item, or the item page's Dropped-by rows, minus the
  objective's own TargetGroup (provenance `reference`, the page and the share in `basis`). A kill of a listed
  creature gives the item while the objective is short, as a TargetGroup member's does (the rank's count, never
  more than the objective still needs, `drop_count/1`). Today the rule finds one objective, 4859. Basis: the
  pages record shares of player loot, not per-kill rates, so "every kill while short" is our choice, the same
  as for TargetGroup sources. Where: `zone/player_quests.ex` `quest_drops/2`;
  `BezgelorData.Store.collect_drops/1`, `collect_drops_of_quest/1`. Status: designed (to tune: a drop chance
  from the recorded shares; client check: kill a Shoveljaw Boulderback in Tremor Ridge with "By Leaps and
  Bounds" accepted).
- **A quest-gated item nothing supplies is given on accept** (designed): an Item2 whose
  `quest2IdActivationRequired` names a quest, whose ItemSpecial casts a spell when the
  item is used (`spell4IdOnActivate`), and which no table hands the player any other way
  (no quest's `pushed_itemId*`, no Quest2Reward of type Item, no CollectItem or
  ObtainSchematic objective's item). The server gives one on accept, once: a player who
  already has it gets no second one, and completion takes it with the quest's other
  items. Basis: some quest units have no activation of their own, and the only way to use
  them is an item the quest's own text names; 74 such items exist and the tables name no
  source for any of them. "Fiery Vengeance" (4743, level 11) asks to burn three Cartel
  Slaver Shacks (ActivateTargetGroupChecklist 6553, TargetGroup 2187 = 17397/17398/17399,
  no activate spell); its text says to use incendiary grenades, Item2 12444, whose
  ItemSpecial 4363 casts Spell4 26663 with one Activate (type 7) effect on the target -
  the server path for that works (`ItemUseHandler` -> `Caster` -> `PlayerQuests.activated/3`),
  but nothing gave the player the item. How many a quest needs, and whether retail handed
  it out another way, the client tables do not say; one is enough because the quest's
  objectives only need one unit used each, and the item is a clicky with no charges.
  Where: `bezgelor_data/store.ex` `load_quest_activation_items/0` and
  `quest_activation_items/1` (the set is computed once at load), `quest/quest_log.ex`
  `add/2` (`{:supply_item, ...}`) and `complete/5`, `quest/item_rewards.ex`
  `handle/4`. Status: designed.
- **A supplied quest item an Accepted quest is missing is given again once it fits** (designed):
  when the player's bags change (an inventory message, mail, an item used up) and at every
  zone change, each quest-gated item above that an Accepted quest needs and the bags do not
  hold is given, one, if the bags have room; with the bags still full nothing is given and no
  error is sent. Basis: the accept is refused when the item does not fit, but quests taken
  before that refusal, added by a tester command or a script with the bags full, or whose item
  was destroyed had no way to get it, and their objectives could never move: the Exile
  day-one runs of 2026-10-17 to 2026-10-23 found the items of "Weapons of War" (4951, item
  12635), "Up, Up, and Away" (3769, 6938), "Automated Demolition" (4771, 12452), "Fiery
  Vengeance" (4743, 12444), "Following Orders" (4982, 12689) and "Unlikely Heroes" (4944,
  12573) absent after the accept (14 quest_item_missing blockers in the 2026-10-17
  spellslinger run alone), and 3769, 4743, 4982 and 4944 stayed Accepted to the end. None of these quests pushes an item and nothing drops one; the
  items are reusable clickies the quest takes back on completion or abandon, so giving one
  again gives nothing extra. Retail's behaviour for a lost quest item is not known. Where:
  `zone/player_quests.ex` `items_changed/2`, `zone_entered/4`, `resupply/1`. Status: designed.
- **Turn-in takes the collected items** (NF doesn't). Where:
  `quest/quest_log.ex` `complete/5`. Status: NF deviation.
- **CollectItem progress is the bag count** and can fall while the quest is
  active. Status: designed.
- **ActivateEntity counts a unit once per player** (bez-n4e): an activation
  or interaction that credits an ActivateEntity objective spends that unit
  guid for that objective (session state, `info.used_units`, like the path
  missions' checked units); further activations of the same unit credit
  nothing. Basis: "Disarm $m(creature=24251)" ("Mind the Mines, Scrap the
  Scrab" 5593, objective 8247) disarmed the same mine on every press. The
  spent unit is also removed from that player's view (ServerEntityDestroy,
  bez-g3x), so its interaction prompt goes; other players still see it.
  Where: `zone/player_quests.ex` `activated/3`, `interacted/3`,
  `unit_spent?/2`, `zone/instance.ex` `hide_spent_unit/3`. Status: designed
  (bez-n4e, bez-g3x).
- **A unit advances an objective once per player, for every objective type**
  (bez-n4e, widened): an activation or interaction that moves an objective
  records the unit against that objective in the quest (`quest.used_units`,
  saved with the progress in `quests.progress`, so it holds across relog and
  zone change and goes when the quest is completed or abandoned); pressing it
  again credits that objective nothing, while a later objective of the quest
  (Veggie Cannon 2716, four steps on one unit) can still use it. Units are
  told apart by Creature2, spawn position (rounded to 0.1) and the life of the
  spawn (`incarnation`, new at every spawn and respawn). The record carries the
  wall-clock time of the use and holds for the unit's respawn period (default
  5 minutes) from then: a killed unit counts again at once, a used-up one a
  full period after the use (retail: gone for everyone, then back); a server
  restart counts too. Guids are no key (a respawn keeps the guid).
  Path mission activation targets count a unit once per mission the same way.
  Basis: VirtualCollect, the target-group
  checklists, GatherResource and SucceedCSI objectives could be completed by
  pressing one unit N times. Where: `quest/quest_log.ex`
  `objective_update_by_unit/4`, `zone/player_quests.ex` `creature_event/3`.
  Status: designed.
- **A spent unit stays hidden for that player** (bez-g3x, widened): after an
  activation (not a conversation) the unit is destroyed in the player's view
  and the connection keeps it in a hidden set the creature view sync honours,
  only while nothing can use it: no unfinished objective in their log, no open
  path mission target, no quest it gives that they have not taken, and no active
  kill objective that counts it (`Quest.Foes.targets/1`, bez-wcfo: the confrontation
  of 6591 spends Pyrius Octavian 51440 by an activation, and his kill is the next
  step, so he stays in view). It is shown again when that changes (accept, abandon,
  complete) or its next life begins.
  Relog or a
  zone change shows it again until it is pressed. A unit whose checklist bit
  is set in the player's progress is not hidden: the client shows it done by
  itself (below). Nor is a unit that its own script has set casting by the
  activation (an armed Explosive Sim-Mine of the New Player Experience going
  off): its cast plays out in view and the unit despawns itself. Where: `zone/instance.ex`
  `hide_spent_unit/3`, `protocol/creature_view.ex`. Status: designed.
- **Passing through a unit an objective says to move through uses it** (bez-6t8,
  bez-ie6, player report 60): a player whose movement enters the column of a unit with
  no activate spell, no activation prompt and no auto attack
  (`ObjectiveRules.inert_scenery?/1`) is credited as if they had activated it, once per
  unit, when an objective it would advance says in its text to move through it ("jump",
  "move", "go", "run", "fly" or "fall" followed by "through":
  `ObjectiveRules.pass_through_unit?/1`). The client sends nothing for it (report 60's
  minute of jumping holds only ClientEntityCommand packets), so the server checks the
  stretch between two position updates against the column (`Zone.PassThrough`). The
  column is a vertical cylinder about the spawn point: its radius is the unit's hit
  radius (`Spell.Unit.hit_radius/1`: Creature2ModelInfo.hitRadius x Creature2.modelScale, or for a
  creature with no model its display's hitRadius x scale x modelScale: Primal Manifestation 73500 2.0,
  Weave Knot 52989 1.5; before 2026-10-23 these took the 1.0 fallback, the Loftite Crystals' values
  included)
  **plus 2.0 m** (the player's own hit radius, 1.0, and 1.0 m of slack), and it reaches
  **8 m above and below** the spawn point. A step of more than **20 m** in one update is
  a relocation and counts only where it ends. Basis for the column (until 2026-10-22 a
  5 m sphere about the spawn point, which a client on the walkway entered only within
  1.8 and 0.8 m of straight over two of the manifestations, the first never, and none
  in a jump):
  the Primal Manifestations' spawn points lie 4.7 to 5.1 m below the walkway the player
  crosses them on (QuestDirection 2488's markers, WorldLocation2 51698 to 51700, and the
  "[DNT] Arrow" units 75134 stand there, straight above them; report 60 was filed at that
  height), a jump goes higher still, and the stasis-field soldiers float 3 to 6 m above
  the ground. The radius slack, the 8 m and the 20 m are ours. Why credit at all: "Jump
  through stasis fields
  to free the Dominion Soldiers" (8855/8856), "Collect a Loftite Crystal ... by jumping
  through it" (5076), "Jump through flying Whimfibers" (7517), "Jump through Weave
  Knot" (16365) and "Jump through Primal Manifestation" (21294/21307) have no press or
  cast to drive them. The text is the only mark the client tables carry: the objective
  type (ActivateEntity 5, checklist 14), its flags and the targets' Creature2 rows are
  shared with units used in other ways, and the trigger volumes are in the map files.
  Inert units named by other objectives are not credited by proximity: emote targets
  ("Kneel before the Spectre of Despair", 9689), tours and escorts (9898, 6878),
  Simple objects used with an item or vehicle (4771, 6594) and combatants whose model
  has no auto attack. 11 units qualify. Where: `quest/objective_rules.ex`,
  `zone/pass_through.ex`, `zone/instance.ex` `inert_units_credit/4`. Status: designed.
- **Boarding a world vehicle uses it** (bez-c57): a spawn whose Creature2 is a
  Vehicle or Taxi (CreationTypeEnum 3 or 9) with a UnitVehicle that has a seat
  is created as that EntityType with its UnitVehicle, so the client offers to
  board it; ClientVehicleBoard (0x01B0) within its range (its activate spell's,
  else 5 m, and 2 m of slack) seats the player in the seat asked for, or with
  the client's 3 in the first free one (a Vehicle: the client's own order,
  pilot, passenger, gunner; a Taxi: passenger first), and counts as an
  activation of the unit (SucceedCSI 6972 "Get in the Stinger", the tours' "Hop
  on ..." ActivateEntity objectives); the unit stays put. A Taxi with a route
  flies it instead (next entry). In a Taxi without one the
  player's movement control is taken before the seat (ServerMovementControlRemove)
  and the server sets them down after **5 s** (`world_vehicle_ride_ms`); a
  Vehicle's exit (ClientVehicleDisembark) does the same at once: down at the
  vehicle, off the platform, out of the seat, control back, and the vehicle,
  a world unit, stays; it is hidden as a used unit when nothing is left for
  them. The client never sends ClientVehicleDisembark from a Taxi: 0x14039e400,
  which `GameLib.Disembark` (0x1406f73c0) and the actions that leave a vehicle
  call, returns for a vehicle of EntityType 9 (`cmp [unit+0x80], 9` at
  0x14039e45e); `CanDisembarkVehicle` (0x140702890) still offers the exit.
  Every quest vehicle spawned in 1-15 is a Taxi (the Stinger 20169, the Fire
  Suppressor 30875, the Hoverbikes 34026 and 34027, the tour Grinders and Hot
  Rods 69653-69655, 69795, 69796); seated as the Stinger's pilot with their own
  movement, a test character walked off while the client kept its camera on the
  Stinger (2026-10-21). The passenger-first order for a Taxi and the 5 s ride
  are ours (retail's ride flew a route; bez-2m8 found them for these vehicles). Basis: the client's
  activation table (0x140c48150) entry 27 "Vehicle" is set for a vehicle unit
  with a free seat (0x140479560, 0x14047b5c0) and sends 0x01B0 (0x14039e260:
  unit id, seat type 3, seat position 0; pack 0x140089250); it comes before
  "Datacube", "Interact" and "Spell", so a vehicle unit is boarded even when it
  has an activate spell. Sent as a NonPlayer unit, the Exile Stinger (20169: no
  activate spell, no prompt) offered nothing. The seat order for 3, the slack
  and the standing ride of a vehicle without a route are ours. In the 1-15 quests it gives a real
  player a route to 10 objectives that had none (6972; 4668 of 3617; the tours
  9899, 9900, 9903, 9904) and changes the route of 9 more (6673, 6805, 6997,
  7055, 9898) from an activation to boarding. Where: `zone/vehicle_seats.ex`,
  `zone/creatures.ex`, `zone/instance.ex` `seat_on_vehicle/5`, `leave_vehicle/2`,
  `:vehicle_ride_over`. Status: designed, client check pending.
- **A quest vehicle no objective names belongs to its questAnimStateId** (2026-12-04, production report 1009):
  `tools/vehicle_routes/generate.py` takes a Taxi with a passenger seat that no objective names (`data` or
  `$(creature=...)`) as the vehicle of the quest its Creature2 `questAnimStateId` names, at the objective of
  `questAnimObjectiveIndex`, and reads `designed_scenery.json` spawns too. Two vehicles get a route (rule `spline`,
  derived): the Caravan Kurg of "On to Sylvan Glade" (7006, 34531, Spline2 10473 from Hijunga Village to Sylvan Glade,
  943 m, its objective 12987, which the client's own "Embark on the Kurg" spell 56766 advances too) and the Borrowed
  Speeder of "Honey Troubles" (3900, 27086, Spline2 7567 to the Protostar Honeyworks, 852 m, objective 9224 "Use the
  borrowed speeder to travel ..."). The Kurg had no spawn: it stands in `designed_scenery.json` at the position and
  facing of the capture's Caravan Kurg of the same name, model and display (34038, no UnitVehicle, which the client
  offers nothing on), and that unit is retired (`designed_spawn_moves.json`) so one Kurg stands there (designed).
  Unknown: whether retail showed the Taxi only after the dealer's talk. Only these two records were added to
  `vehicle_routes.json`: the committed file predates the 1.1.2 level band, and regenerating it would also add five
  designed (guess) routes and two more derived ones (26359, 53341), which are left for review. Status: derived (routes), designed
  (the swap).
- **Quest vehicles fly a route** (bez-2m8): boarding a Taxi that has a route in
  `vehicle_routes.json` (`BezgelorWorld.VehicleRoutes`) credits the unit as
  boarding does, takes it out of the rider's view (they ride a copy; the world
  vehicle stays for the others), and the rider's connection flies a taxi flight
  (`BezgelorProtocol.TaxiFlight`) in a copy of the vehicle created where it
  stands (its creature and UnitVehicle, the spawn's display and faction, no
  passenger spell): on the spot for the takeoff (`taxi_takeoff_ms`, 2 s), the
  climb to the route's start at `taxi_vertical_speed` (5 u/s), the route at the
  **vehicle's own speed** (the client spline's own node delays kept), then the
  end of the route at its `destination`. **The speed** (derived, bez-2m8): the
  vehicle's model's run speed (Creature2ModelInfo), `runLand` for a route on
  the ground, `runAir` for one in the air (the route's `speed` and `ground`,
  `VehicleRoutes.speed/1`). A route is on the ground when its travelled nodes
  stand a median of at most 3 m above the terrain heights (the Greenbough
  Guardian's 9447 0.3 m, the hoverbikes' and the six tours' 0.0 m; the
  Stinger's 5470 69.6 m and the Fire Suppressor's 9066 61.5 m are in the
  air), which gives the hoverbikes and the tour Grinders and Hot Rods (model
  1913, Mount_DefianceSpeeder.m3) 16 u/s where they flew at 30, the
  Greenbough Guardian (831, the Witch Giant) 10, and the Stinger (3502) and the
  Fire Suppressor (4518) 30, as before. The ground splines need no terrain
  following: their nodes were laid on the ground, through Thayd's streets and
  tunnels the terrain heights do not have (22053 runs up to 476 m under the
  height map), and the vehicle keeps the spline's heights. Still ours: whether
  the client drove a ground vehicle at its run or walk speed (walkLand 3) or
  a scripted speed, and the taxi speed for a route with no `speed` (no
  terrain file for the world, or no model). **The end of
  the route** is not the taxi's (test report on 4767, 2026-10-21: the Stinger
  "touched the landing pad diagonally, waited/froze for a few seconds then
  exploded": it came down still facing along Spline2 5470's last segment, a
  38 m dive onto Tempest Refuge's platform, waited the taxi model's 3.4 s
  landing, then got the taxi's exit, a death state, which on the Stinger's own
  model is its death). The copy is a quest vehicle (`kind: :quest_vehicle`):
  (1) it turns to the route's `destination_yaw`, level, on the way down: a
  blended SetRotation alone, **3 s** before a route that ends on the
  destination ends (`vehicle_route_turn_ms`; the client keeps a unit's
  rotation apart from its position, ServerEntityCommand's command switch
  0x1405b4ab0, so the spline goes on), or as the descent starts when the
  destination is below the route's end (the Fire Suppressor's); (2) at the
  touchdown the goodbye packet and StandState 0, and **0.5 s** later
  (`vehicle_route_set_down_ms`) the rider off the platform, out of the seat,
  movement control back; (3) no death state: the copy stays parked, empty, for
  **3 s** (`vehicle_route_park_ms`), then a plain ServerEntityDestroy. Taxis
  (`Zone.TaxiVehicle`, `kind: :taxi`) keep their landing and exit. No client
  field says how a vehicle leaves: UnitVehicle has seats, postures, takeoff
  and landing sounds (none on these vehicles' rows) and water effects;
  Creature2 has no despawn or exit effect for them. How long the client takes
  to blend the turn, the turn's timing, the beat and the parking are ours. A
  logout mid-ride saves the destination, as a taxi flight does. The 11 vehicles of
  the 1-15 quests all have a client spline (derived, the generator's rule
  `spline`: an unused Spline2 that starts within 30 m of the vehicle and ends
  within 30 m of the quest's receiver, an objective marker or a following
  quest's place): the Stinger 5470 to Tempest Refuge, the Fire Suppressor 9066
  over Emberwood to the Shrine of the Guardian, the Greenbough Guardian 9447 to
  Woodhaven, the Hoverbikes 10208 and 10209 to Wayfarer's Passage's
  destination, the Thayd tours 22053, 22091, 22092 and the Illium tours 22113,
  22114, 22115 (docs/research/2026-10-21-quest-vehicle-routes.md; 22113 is
  Aexa's Tour Hot Rod 69791, placed since bez-yvb at its "Hop on" objective's
  marker, Designed spawns, where the capture saw it). Boarding a vehicle that
  has a route counts the objective the route belongs to, whatever that
  objective's TargetGroup holds (`ObjectiveRules.matches?/3`): Illium's "Hop
  on" (18912) names the Hot Rod in its text while its TargetGroup holds only the
  tour's sights, so boarding counted nothing and the ride after it, sequential,
  could not count either ("nothing happens", 2026-10-22). Derived: the route's
  `objective_id` is the generator's reading of the text. A vehicle with no
  spline would get a designed straight line to its quest's receiver, 20 m above
  the highest terrain within 20 m (`guess` records); none does today. A Taxi
  with no route (the Greenbough Guardian waiting at Woodhaven, 47728) keeps the
  5 s standing ride. Ours, not the client's: flying it at all as a taxi flight
  (the copy, the takeoff and landing StandStates of Mount_Taxi.m3 sent to
  other models, how the copy ends: above), that the model's run speed is the
  speed it was driven at (the Spline2 tables have no speed: frameTime is
  distance), where the rider gets off (the spline's last travelled node,
  brought down onto the units standing below when it hovers more than 3 m above
  them: the Fire Suppressor's ends 8.6 m above the shrine), and that the rider
  rides alone (others see the copy too, and the vehicle stays parked for them).
  What would settle it: a recording of a retail ride (how fast it went, whether
  others saw it leave, where the rider got off), or the client's handling of
  the Spline2Node eventId values these splines carry (5470 has 1, 5-8: the
  Stinger's bombing run?). Where: `tools/vehicle_routes/generate.py`,
  `priv/data/vehicle_routes.json`, `vehicle_routes.ex`, `zone/instance.ex`
  `ride_route/5`, `BezgelorProtocol.Connection` `{:vehicle_route, flight}`,
  `TaxiFlight` (designed path hops, `@turn_ms`), `Zone.TaxiVehicle`
  (`@route_set_down_ms`, `@route_park_ms`). Status: guess.
- **Escorts and tours** (bez-yvb): an objective that asks the player to go with
  a moving unit is done when the unit arrives, and by nothing else. No client
  table says how such an objective is done (the type is ActivateEntity or
  SucceedCSI, the target a TargetGroup or a creature); until bez-ie6 walking
  past the unit credited it, then talking to it. `tools/escort_routes/generate.py`
  finds the 1-15 ones and their routes (`priv/data/escort_routes.json`,
  docs/research/2026-10-22-escort-routes.md): **rides** (9: the tours' "Take
  the first tour of Thayd", the hoverbikes' "Ride to your destination",
  "Travel with the Greenbough Guardian"), done when the quest vehicle's route
  (above) sets its rider down (`Zone.Instance` `ride_over/3`); **escorts** (10)
  and a **watch** (4762, "Wait for a Crimson Siege Tank to detonate antitank
  mines"), whose unit walks a route: an unused client Spline2 from where the
  unit (or its quest's giver, or the earlier objective's unit or marker)
  stands to where the objective goes (derived, 10 of 11: Calidor 9681, the
  Exile Tank 5447, the siege tank 5038, the Pack Kurg 4323, the Exile Field
  Agent 4821, Sera Melfield 6129, the Lifter's escort 9065, the Spatial
  Anomaly 3377, Rogum 17362, Demydra 17712), else a designed straight line
  (a guess: Myyn Longweed's way out of the Arachnotorium, 8816).
  `Scripts.Escorts` walks them, one copy of the unit per player, with the
  creature mover (`{:move_to, ...}` point by point) at the unit's model's
  walkLand times its MoveSpeedMultiplier (derived). Ours: (1) **start**: the
  quest accepted, the objective open, the required objectives before it done
  (5101's escort row is not marked sequential, but the tank is stuck until
  the honey is cleared), and the player within **40 m** of the route's start
  (`escort_start_range`; a watch: within **250 m** of its end,
  `escort_watch_range`); (2) the unit **waits** at its next point while the
  player is more than **25 m** from it (`escort_wait_range`); (3) it
  **fails** and goes when the player is more than **100 m** from it
  (`escort_fail_range`; a watch: leaves 250 m of its end), dies, logs out or
  leaves the zone, or drops the quest, or the unit dies; the objective stays
  open and the escort starts again when the player comes back; (4) at the
  last point the objective is done and the unit stays **3 s**
  (`escort_park_ms`), then goes; (5) the unit is passive (it does not leave
  its route to fight) and keeps its faction, so it can be attacked where its
  faction can; (6) **one unit per player**, each credited for its own: the
  data's escort units are personal copies ("Galeras - 1 - Q5101 - Quest Object
  - Exile Tank - Personal", 20035; "Exile Field Agent - Personal Phase", 52088)
  or quest-state copies of an NPC behind a visibility prerequisite (Rogum's
  "Escort Target" 53295 beside his giver 53147; Demydra's "Escort NPC" 54707,
  shown while objective 3 of 9170 is active), and the giver must stay for the
  others (Calidor gives seven quests); the copy walked is the first of the
  unit and its copies whose visibility prerequisite shows it to the player
  (`Escorts.walker/2`), and the world's units of them leave that player's
  view while it walks (`{:hide_from, ...}`); others see the copy, as they see
  a quest vehicle's; (7) a Spline2 node event beside a unit of a hidden
  objective of the quest uses that unit for the player when the unit reaches
  it (6878's hidden checklist of the five Strange Panels: events 1-5 are each
  6 to 8 m from one). Talking to, activating or killing the unit, or standing
  in the objective's marker ("Follow the Spatial Anomaly", 6165, has a 40 m
  marker where it goes), no longer counts (`ObjectiveRules.matches?/3`,
  `location_objective?/1`). Basis for the walk: Spline2 has no speed; the
  model's walk speed keeps a running player ahead. What would settle it: a
  recording of a retail escort (when it set off, whether it waited, how fast,
  what one player saw of another's), or the client's handling of the node
  events. Where: `tools/escort_routes/generate.py`, `priv/data/escort_routes.json`,
  `escorts.ex`, `scripts/escorts.ex` (`@tick_ms`, `@wait_ms`), `zone/instance.ex`
  `ride_over/3`, `hide_unit_for/3`. The testers' shortcuts take a tester to
  where the escort starts (`TeleportShortcuts`): `/c tp next` (and `quest
  setup ... next`) with an escort open goes to its route's start (a watch: its
  end; a ride: its vehicle), not the objective's marker, which is where the
  escort ends; `/c tp quest` (and `quest setup ... go`) goes to a giver spawn
  that stands for this quest, captured or designed for it, and to one designed
  for another quest only when there is no other: a test's `quest setup 6878
  reset add go` (2026-10-22) landed at the Calidor designed for the hand-in of
  6880, 260 m from the escort's start, and "Calidor's not moving". Status:
  guess (the start, wait, fail and park values; one copy per player), derived
  (the routes, the speeds).
- **A datacube's objectives count when it is pressed** (bez-c57): a unit with a
  `datacubeId` or `datacubeVolumeId` and no activate spell is used with
  ClientActivateUnit like a unit with a prompt (`ObjectiveRules.spell_less?/1`):
  the lore entry and its quest objectives both count. Basis: the client's
  "Datacube" activation (entry 38, offered while the character lacks that
  datacube part: 0x1404a8180) sends ClientActivateUnit for such a unit
  (0x14039d4a0). "Access the Eldan Datacube" (5907, QuestObjective 8884) names
  "DATACUBE: Skeletal Catalyst" (40187, Datacube 230), whose own WorldLocation2
  (48020) is the objective's marker. Where: `quest/objective_rules.ex`,
  `zone/instance.ex` `plain_activation_credit/3`. Status: derived from the
  client.
- **A unit used up by passing through it goes; a freed captive cheers first**
  (bez-jcf, player report 44): a scenery object passed through (Simple entity,
  Faction2 219, nothing to use: `ObjectiveRules.scenery_object?/1`; a Whimfiber, a
  Protective Weave) is hidden for the player at once, as an activated unit is. A
  quest target that is not one but has scenery objects within 1.5 units of its spawn
  is their captive: it plays /cheer (Emotes 28) for the player and 2 s later it and
  those objects (its trap) are hidden for that player; the trap stays hidden as long
  as the captive does. Basis: the Dominion Soldiers 47687/47688 each float 3 to 6 m
  above an Exile Stasis Field projector (47684) inside an Exile Abduction Beam
  (47714, Creature2ActionSet 2259, a hologram column, captured within 0.6 m of the
  soldier), and soldier and beam share the visibility prerequisite 19523 (shown while
  the freeing objective is active), so retail took them away together; the projector
  has none and stays. The client tables hold no freeing script (no spell names the
  soldiers, beams or projectors); "Stasis Field Knockback - Q8855 / 8856" (Spell4
  47712: a ForcedMove away of 20 m over 0.5 s with a 3 m arc on its caster, an impact
  visual and three RavelSignals) belongs to the quest but nothing links it, so it is
  not cast. The cheer, its delay and the 1.5-unit trap radius are our choices. Where:
  `zone/instance.ex` `passed_unit_spent/5`, `captive_freed/4`. Status: designed.
- **A checklist objective's progress is a bitmask on the wire** (reports 20
  and 21, "Lighting the Way" 6780): for QuestObjectiveType 10, 13, 14 and 18
  the client keeps the progress as one bit per unit, the unit's
  QuestChecklistIdx from ServerEntityCreate (WildStar64.exe 1.7.8.16042:
  FUN_1405517a0 picks the types; prerequisite type 94, FUN_14049f5b0 ->
  FUN_140611680, tests `progress & (1 << idx)` on the unit; the display count
  is the number of set bits, objective vtable +0x48 = 0x140575a90). The
  server keeps its count and sends the mask of the units that advanced the
  objective; progress without such a unit (a script, completion with the
  quest) adds bits from 31 down. Two units with the same index still count
  apart (the high-bit fill keeps the client's count right). Where:
  `quest/quest_log.ex` `wire_progress/3`, `zone/player_quests.ex`
  `checklist_shown?/3`. Status: reference (client) for the mask; designed
  for the fill and for units that share an index.
- **Checklist units without a captured index get distinct ones**: where every
  spawn of a checklist objective's units in a world reads index 0 (imported
  zones without the column, e.g. the twelve Signal Flares 26016 of Levian
  Bay; the three Primal Manifestations 73500 of the New Player Experience), the
  zone numbers them 0, 1, 2, ... in spawn id order (255, "none", past 32).
  Where some carry a captured index, a spawn without one (a designed spawn: the
  designed file gives none) takes the lowest bit no other unit of any of its
  objectives holds (the two designed Potential Recruits 18876 of 4944 get 3 and 4 beside
  the captured 0, 1 and 2); captured units that share an index keep it. Which
  unit had which bit in retail is unknown; any distinct numbering behaves the
  same. Where: `quest/checklist_index.ex`, `zone/creatures.ex`
  `world_spawn_defs/1`; checked for levels 1-15 by
  `test/quest/checklist_indices_data_test.exs`. Status: derived.
- **A unit's activation counts when its activate spell succeeds** (not when
  ClientActivateUnitCast arrives): the Activate effect (0x07) of a player's
  spell on a creature credits it, whichever way the spell was cast (the
  activate packet, a ClientSideInteraction, an item). An activation cast also
  credits at its first execution when no Activate row names the unit. Such a
  cast ignores the global cooldown, and a re-press replaces the cast in
  flight. Where: `spell/caster.ex`. Status: designed.
- **A 3-kill objective completes on the third kill** (progress
  `floor(kills x 1000 / count)`, exactly 1000 on the last). NF stops at 999
  per mille. Where: `quest/quest_log.ex`. Status: NF deviation.
- **A quest without objectives is Achieved on accept** (NF: on the next
  objective event). Status: NF deviation.
- **Hidden objectives nothing can drive** (hidden flag, no data, no target
  group, no marker) complete along with the quest's other objectives.
  Status: designed.
- **Kill credit goes to everyone on the threat list** (NF), plus group members
  (see Groups). Status: NF-default.
- **VirtualCollect** advances on activating or killing a creature of its
  TargetGroup; TargetGroup type 11 (a group of groups) is expanded recursively;
  EnterZone also credits a zone's parents. Where: `quest/relations.ex`,
  `quest/objective_rules.ex`. Status: designed (NF caches only type 1).
- **SpellSuccess, QuestAdvanceObjective (spell effect 0x2A, advances by
  `dataBits02`), CompleteQuest** objectives are handled although NF has no
  handlers. Where: `spell/caster.ex`, `quest/objective_rules.ex`. Status:
  designed.
- **Communicator:** server-started calls (Flags & 1) are sent only when they
  deliver a quest, on ClientZoneChange into the row's WorldZone; message-only
  calls are not sent (they would repeat at every zone entry). Where:
  `quest/communicator.ex`. Status: designed.
- **Communicator calls with no WorldZone ring in their quest's zone**
  (2026-12-03, the level 1-15 sweep of quests no player can take). A
  server-started row (Flags & 1) with no `worldZoneId` that delivers a quest
  waited on a script event the client tables do not hold, so it never rang,
  and a quest only it offers could not be taken: a giver waits for the call
  before it offers a Quest2 flag-0x400 quest ("Yeti Extermination" 4536, "The
  Watcher's Way" 6619, "DRED Reckoning" 4952: 14 of levels 1-15), and "Research,
  Interrupted" (5548, flag 0x400 too, the start of Director Kalea's five quests
  in Auroria) has only the communicator-only Director Kalea 25088 for a giver. Such a row rings
  on ClientZoneChange into the delivered quest's Quest2 `worldZoneId`, with the
  row's own conditions (world, faction, level, quest states, prerequisite,
  deliverability) checked as for any call; a quest with no zone, a test
  quest (title starting "["), or a quest without flag 0x400 (its giver offers
  it without a call: 66 rows, e.g. "Deadstar Annihilation" 3780's 2220) gets
  none. At most one server call rings per ClientZoneChange, and none within
  10 s of the last (`:communicator_call_gap_ms`; a call plays 8 to 9.5 s); the
  rest ring at later ones of the stay: the client plays each call as it arrives and the
  Datachron shows only the latest (a row with a delay arrives last), so
  calls sent together hid each other (round 12: entering Algoroc rang 2220,
  2083, 2089 and 2088 at once and only Deadstar Annihilation showed). Basis: the quest's own zone is where
  its story is; when retail's script rang is not known (guess). Where:
  `quest/communicator.ex` `call_zone/1`. Test: `test/quest/zoneless_calls_test.exs`
  fails for any level 1-15 quest only a server call offers that rings nowhere.
  Status: designed.
- **Communicator: each server-started call rings once per stay in a zone
  instance** (a login, a world change, a new instance), not at every
  ClientZoneChange. The client answers a call it plays with
  ClientCommunicatorAction, which makes the quest Mentioned (no longer
  deliverable); one it does not engage on (2099 "Professor Earp", delivering
  4985, rang five times in 45 minutes in the 2026-10-14 log) would ring again at
  every sub-zone change. Basis: the dev log; retail's scripted trigger is not
  known (guess for "once"). Where: `zone/player_quests.ex` (`zone_entered/4`,
  `:rung_calls`). Status: guess; tune if retail rang calls again.
- **Communicator: after an in-world teleport, calls wait until the client reports the zone the server has
  it in, for at most 5 s** (2026-12-02, reports 297, 403, 517, 518). The server places the player at the
  destination and rings the new zone's calls before the client has moved. The client re-checks a call's
  WorldZone when the call arrives and drops it, and the call does not ring again in that stay. "Automated
  Repairs" (5860, call 2596, Security Hub Sigma) was lost this way for 29 of 34 characters on 1.1.0 and
  1.1.1. Held calls go out when ClientZoneChange names the session's zone, or when the 5 s run out (a move
  that does not change the client's zone gets no report). Basis: the production log (the call 3 ms before the
  move, the client's report of 1310 about 200 ms after it); the 5 s is ours. Where:
  `bezgelor_protocol/held_calls.ex`, `teleport.ex` `relocate/2`, `connection.ex`,
  `handler/zone_change_handler.ex`. Status: designed.
- **Communicator: ClientCommunicatorAction packets that arrive before
  ClientEnteredWorld are kept (at most 32 per entry, the last per quest wins)
  and applied to the quest log at the world entry**, in arrival order, and
  sent as ServerQuestStateChange (the client already has its quest list). The client sends them while it
  loads; they used to be dropped ("while not in the world"). Basis: the dev log
  (two per login, 10 ms before ClientEnteredWorld); the cap is ours. Where:
  `quest/early_calls.ex`, `handler/quest_handler.ex`, `zone/player_quests.ex`
  (`load/2`). Status: designed.
- **Communicator: `/c quest prep` counts as heard the calls its skipped steps
  would have rung.** For each quest of the chain, the rows that deliver a quest
  and wait on it are checked against each step: Accepted, each objective done in
  order, Achieved. The player's level, faction, race and class are as they are
  now, and the location is not checked. The quest each row delivers is
  Mentioned (stored, ServerQuestStateChange 5) when the player does not have
  it. Without this, a quest with Quest2 flag 0x400 whose call waits on an
  objective was never offered by its giver: 5960 "Skeech Incursion", call 2624,
  objective 0 of 5959. Basis: the client's call conditions (0x14043d870) and
  giver check (FUN_140552550 bit 9, docs/research/2026-10-10-quest-objectives.md).
  The step order and the use of the current level are ours. Where:
  `quest/communicator.ex` (`in_progress_deliveries/3`), `zone/player_quests.ex`
  (`mention_missed_calls/3`), `zone/quest_commands.ex`. Status: designed
  (a tester command).
- **8944 "Ability Training 101" is Mentioned by a designed call** (an Exile of level 4 or more in Northern Wilds,
  WorldZone 35, who does not have the quest). Its Quest2 flag 0x400 hides it at its giver (the M.A.C. 54658 at
  Settler's Reach) until the client holds it as Mentioned. Retail Mentioned it with a Northern Wilds call
  (Jabbithole: "Started by: Call in Northern Wilds"), and our client has no such row (ID 5109, between 5108 and
  5110, is missing); its three siblings 9018, 9034 and 9166 each have one (5110, 5130, 5417). The server now
  does what that call did: `designed_calls.json` holds the record, with the fields of a CommunicatorMessages row
  modelled on 5417 (WorldZone, level 4, the quest not yet taken, Exile), and the server sends
  ServerQuestStateChange Mentioned and stores it, so a relog's ServerQuestInit carries it. It is checked on zone
  entry, level up and every quest change, and rings once. The quest's own Prerequisite 6232 ("level < 1") is not
  read for a designed call, as a Mentioned quest is taken without it. The zone and the level are a guess, and the
  owner can remove the record at any time (decision 2026-10-21). Basis: the record's `basis`,
  docs/research/2026-10-10-quest-objectives.md, "Flag-0x400 quests that no call delivers". Where:
  `quest/designed_calls.ex`, `zone/player_quests.ex` (`designed_calls/2`), `zone/instance.ex`
  (`update_quests`). Status: guess (8944's zone and level).
- **Flag-0x400 quests that no call delivers are left undelivered: 7016, 3618 and 3664** (in levels 1-15). The
  server sends no Mention for them, so a real client's giver offers none of them. Only a call,
  ServerQuestStateChange or ServerQuestInit sets a quest Mentioned in the client (FUN_1405fbdc0 and its five
  callers), and no client table delivers these three; they have no text in the client and are taken to be cut
  content. Basis: docs/research/2026-10-10-quest-objectives.md, "Flag-0x400 quests that no call delivers".
  Where: nothing is built; `quest/client_activation.ex` models the gate. Status: guess (that they were cut).
- **ServerQuestInit goes out with the login map entry, right after
  ServerPlayerCreate** (NexusForever's place in SendPacketsAfterAddToMap), not
  after ClientEnteredWorld: the client rings communicator calls from the quest
  states it has, and from an empty log it rang calls for completed quests
  (rows 2187, 7423) that then could not be answered. Still login only. Where:
  `map_entry.ex` (`quest_init/2`). Status: NF-default (the earlier port sent it
  later).
- **Quest writes go through immediately** (not on a timer). Status: NF
  deviation (see Experience).
- **Quest sharing:** the offer goes to the sharer's group members in the same
  zone instance (or the named player if ungrouped) who don't have the quest
  active or completed; valid **5 minutes**; accepting needs no giver in sight,
  prerequisites still apply. NF checks shareability and stops at a TODO. Where:
  `group/quest_share.ex` `@offer_ms`. Status: designed.
- **A quest with Quest2 flag 0x10000 can be handed in by communicator**, as well as one with
  flag 0x08 (NexusForever's reading). Basis: the client shows a call that delivers a quest the
  player has Accepted or Achieved only when the quest has flag 0x10000 (0x14043bf30), and that
  call's hand-in sends ClientQuestComplete with the communicator bit (0x140557000: the bit is "a
  call dialog is open"). All 31 such quests have a call whose condition is the quest Achieved ("Contact
  with Thayd" 3673 call 1281, "Tactical Demolitions" 5604 call 4501, "Scientific Method" 6650 call
  3168); only 4 also have flag 0x08. Where: `Quest.Info.call_turn_in?/1`, `Quest.QuestLog`.
  Status: client-derived.
- **Quest view range 200 units** for givers/receivers and interactions. Where:
  `zone/instance.ex` `@quest_view_range`. Status: designed.
- **TargetGroup type 9 is a creature list** (like CreatureIdGroup 1) and
  **type 10 (OtherTargetGroup) a group of groups** (like 11). Basis: 790 of
  type 9's 1,223 members are Creature2 ids and the others name deleted
  creatures; its 51 objective uses name those creatures ("Rescue Trapped
  Aurin", 3665 = Frazzle). NF leaves both unexpanded. Where:
  `quest/relations.ex`. Status: designed (found by the day-one run).
- **A creature that a type 9 TargetGroup lists sends its own id in the entity-create packet's third
  unknown structure** (type 1, 32-bit value 0, 18-bit value the creature id). Basis: the client
  matches a type 9 group against `unit+0x140` (0x1403b4960), which the unit takes from that
  structure's 18-bit value (0x140456960; 0 when the structure is of type 0, which we always sent),
  and offers the talk of a TalkToTargetGroup objective only when that match holds (0x140553110:
  "Rescue Trapped Aurin" of A Fiery Escape, group 3665 = Frazzle 30923, never offered a talk).
  Which value retail sent is in no table or capture we have; the creature's own id is the designed
  reading, because 790 of the 1,223 members of type 9 groups are Creature2 ids and the groups of
  the objectives that use them name those creatures. The 32-bit value stays 0 (the client also
  registers a unit under it, 0x14045ad90). Where: `BezgelorData.UnitNameGroups`,
  `ServerEntityCreate.from_creature/1`. Status: designed (client-derived mechanism; the value is
  a guess).
- **ActivateEntity counts a member of its TargetGroup** whatever `data` names
  (NF matches `data` only). Basis: the client's marker matcher (0x140550c50)
  ignores `data` for ActivateEntity; "By Leaps and Bounds" (5076) names a
  deleted creature in `data`. Where: `quest/objective_rules.ex`. Status:
  client-derived (found by the day-one run).
- **Unknown15 ("kill named creatures") also counts a member of its own
  TargetGroup**, as ActivateEntity does. Basis: in 4 of the 9 objectives of this
  type that have a TargetGroup, `data` is a deleted creature or a "[TEMPLATE]"
  Creature2 row and the group holds the named creatures ("What Must Be Done"
  5922: data 32739, TargetGroup 7097 = Lord Venator 26124); the client's code for
  this type was not read, so this is the designed reading. Where:
  `quest/objective_rules.ex` (the designed-spawn tool and the day-one bot read
  it the same way). Status: designed (found by the Dominion day-one run, #308).
- **Unknown10 with `data` 0 reads its own TargetGroup, and a kill counts as
  well as an activation.** Basis: "Caretaker Showdown" (6972) "Destroy the
  Power Core" is type 10 with data 0 and TargetGroup 4021 = Power Core 33721,
  a creature the player destroys, with no activate spell; the client's code for
  type 10 was not read. Where: `quest/objective_rules.ex`. Status: designed
  (found by the Aurin day-one run, #308).
- **Quest abilities (#92): every unfinished SpellSuccess objective of an
  Accepted quest puts its spell on the quest tracker** with
  ServerQuestSpellShortcut (reason 2, source = the QuestObjective id), and
  takes it off when the objective is done or the quest ends; sequential
  objectives show theirs when those before are done. ClientCastObjectiveAbility
  (the `CastObjectiveAbility` key) casts it, and only if an objective calls for
  it. When the objective's spell is the child of a Proxy effect and no item
  casts the parent, the shortcut is the parent (Moodoo Voodoo: 34610 "Fear
  Fetish Mojo", which proxies 46291 on each target), as the parent has the
  caster's visual and the child's SpellSuccess credits one per target. Basis: for most of these spells no client table says how the player gets
  them (of the 140 SpellSuccess objectives, 93 have no link; 31 are cast by an
  item's ItemSpecial, 5 of them by an item gated to the quest itself, 6 are a
  Proxy child, 6 are in an ActionBarShortcutSet, 4 are a unit's activate spell;
  in the level 1-15 quests 19 of 28 have none:
  docs/research/2026-10-20-quest-ability-links.md), but the client's handler for
  0x0176 (0x1403b9fb0) files the spell under (spell, reason, source), fires
  `AddSpellShortcut`, and the quest tracker draws the "Use quest ability"
  button with that key; reason 1/2 are a quest/objective by the handler's
  lookups. The reason (objective rather than quest) and the moment (while the
  objective is open) are our choice. NF has both messages and no code for
  them. Where: `quest/abilities.ex`, `zone/player_quests.ex`
  (`sync_quest_abilities`), `handler/quest_handler.ex` `CastObjectiveAbility`.
  Status: designed, client check pending (is the button drawn, does the key
  cast?).
- **Quest abilities a zone calls for (bez-c57, bez-tk6): a quest-tagged spell
  nothing grants is the ability of the objective whose marker zone its cast
  prerequisite names; a cast is for the nearest of the objective's units within
  the ring that unit wears, and a press with none in reach is refused.** "Call a
  Greenbough Guardian in Point Firestorm to destroy Firestorm Flingatron
  catapults" (6672, QuestObjective 10392, Unknown10 on the Flingatrons 30840,
  units with nothing to press) gets Spell4 34493 "Call of the Guardian" on the
  tracker while it is open. Basis: retail's text "use a spirit stone near the
  flingatrons. Call forth a Greenbough Guardian to destroy their siege
  equipment" (Jabbithole quest page, 2017); the quest pushes the virtual item
  942 "Spirit Stone" ("Calls a Greenbough guardian to your aid."); 34493 ("Q6672-
  Summoning Witchgiant", a 2 s cast, tooltip "Calls a Greenbough Guardian to
  destroy Dominion Catapults") has a RavelSignal (10742) as its only effect and
  the cast prerequisite 22289 InSubZone 2840 Point Firestorm ("You must be near
  a Catapult in Point Firestorm"), the zone of the objective's marker 23816; no
  item, unit, objective, action bar set or other spell names it. The rule
  (`tools/quest_zone_abilities.py`: tagged with the quest, a player tooltip,
  granted by nothing, RavelSignals only, an InSubZone cast prerequisite on an
  objective's marker zone) finds this one link in all quests.
  - *Reach (derived): 9.95 m.* The client checks only the subzone: 34493
    targets its caster (Spell4TargetMechanics 1, targetType 0 Self; the server
    logs the cast's target as the caster), so its targetMaxRange of 5 m (the
    value of 16,635 Spell4 rows) never measures the distance to a Flingatron.
    Each Flingatron wears a ring while the quest is open (Creature2
    spell4VisualGroupIdAttached 21239 -> Spell4Visual 49510 -> VisualEffect
    45913, PRP_Quest_SymbolicItems_AOIRing_000.m3 at modelScale 0.5, under
    prerequisite 36660); the ring mesh has a radius of 19.9 m (its
    submeshes' bounds in the .m3), so 9.95 m on the ground. The tool writes it
    into `quest_zone_abilities.json` (`radius`). The first version used 25 m,
    the smash's range.
  - *A press out of reach is refused (designed).* The client lets the player
    press anywhere in Point Firestorm; the server refuses a press with no unused
    Flingatron within the ring with CastResult SpellPreRequisites (0x11,
    "Spell prerequisites not met") before the cast bar runs, so a cast that goes
    off always has its Flingatron. Which message retail showed is not known.
  - *The guardian (derived and designed, `BezgelorWorld.Scripts.CallOfTheGuardian`).*
    Creature2 51696 "Q6672 - Stationary Greenbough Guardian" (its name text 473687
    was written with the prerequisite's and the tooltips' texts, 473451 and
    474118-474120; action set 2759 "Attacks random test"), rather than the
    earlier 30831; neither has a spawn. Its smash is Spell4 45917 "Unearthing
    Smash" (Multiphase: SpellPhase 1000, 466, 34 ms; the ground explosion on the
    target is phase 1's, Spell4Visual 13996). Designed: it appears 6 m from the
    Flingatron, square to the player's line to it, facing it; 1 s later it casts
    the smash at the Flingatron; when phase 1 lands (1466 ms) the use counts;
    2 s after that it despawns. Everyone nearby sees it (no world phasing).
  - *The wreck (derived).* The use sets the Flingatron's checklist bit (type 10
    is a checklist objective), and the client draws that Flingatron as
    AP_State1_Idle under prerequisite 11343 (type 94, the unit's own bit; or the
    quest achieved or completed), with the AP_State0_State1 transition
    (ModelSequenceTransition 1). So the wreck stays in view; without the
    script, the use is immediate and a unit the client does not show as done
    goes from view as before.
  Where: `quest/zone_abilities.ex`, `quest/abilities.ex`, `zone/instance.ex`
  (`spell_cast_hooks/4`, `zone_ability_unit/3`, the CastObjectiveAbility
  handler), `scripts/call_of_the_guardian.ex`. Status: designed, client check
  pending (the guardian's model and swing, the wreck's transition, the refusal
  message).
- **A spell cast at the units of SucceedCSI objectives is their quest ability
  (Dominion Reserves 6440, "Create a projection of the Dominion Corporal").**
  QuestObjectives 9915-9917 are SucceedCSI (12) on units with no activate spell
  (a right-click on them sends nothing: `Quest.ClientActivation`), so a player
  can only reach them with Spell4 33665 "Target Projection Creator" (tag
  "Q6440_Create Projection", tooltip, 8 s cooldown, 30 m). Basis: its
  Spell4Base `targetGroupIdCastGroup` is TargetGroup 3243, exactly the
  creatures of the three objectives (29056, 29057, 29058); it sits with the
  probe's Dismount in ActionBarShortcutSet 271, the bar of the probe vehicle
  the player boards (Creature2 29059, Booting up the probe 28231 is the first
  objective). No table puts that bar on the player and the server models no
  vehicle bars, so the spell is put on the quest tracker like the Call of the
  Guardian: the same press, the same reach rule (30 m, the spell's
  `targetMaxRange`), the nearest unused unit counts as activated. The rule is
  in `tools/quest_zone_abilities.py` (second rule); what a cast does beyond
  the credit (the projection clones 29400, 29401) is not modelled. Status:
  designed, client check pending.
- **A spell whose cast group is an ActivateTargetGroup objective's own group is
  its quest ability (Rowsdower at Stake 7000, "Round up some Rowsdowers").**
  QuestObjective 12751 is ActivateTargetGroup (23) on TargetGroup 4015: Rowsdower
  32882 (27 in Tanglewood Grove), the scan rowsdowers 33411 and 45892 (no
  activate spell; the client fights 32882 rather than use it) and the quest's
  Rowsdower 33385, whose use the client offers only to the Dominion
  (prerequisiteIdAnimState 18, BaseFaction Equal 166). Every character holding
  the quest in production is an Exile, and none had finished it. Basis: Spell4
  36312 "Q7000 - Rowsdower Roundup" (tooltip "Round up a rowsdower.", 2 s cast,
  15 m, Activate effect on its target and a Proxy of 46151 "Rowsdower Rounded
  Up"; target prerequisite 12467 "That rowsdower has already been rounded up!")
  has Spell4Base `targetGroupIdCastGroup` 4015 and `worldZoneIdZoneRequired`
  1580 Central Celestion; no table grants it. It goes on the tracker for 12751
  like the abilities above (`tools/quest_zone_abilities.py`, third rule, which
  holds whether or not a member of the group can be pressed: the spell names
  the objective's own group). The cast's Activate effect uses the Rowsdower the
  player targeted (one count per Rowsdower; another cast at it counts nothing);
  only a cast that hit none of the objective's units uses the nearest within
  15 m, so one cast never counts twice (`spell_cast_hooks/4`). The follower
  (46151's script) is not modelled. Characters already holding the quest get the
  ability at their next world entry. Status: designed, client check pending.
- **A spell whose sibling Proxy flies at an objective's units is its quest
  ability (Hearts To Grow 6594, "Kick Ball at ...").** QuestObjectives 10326,
  10259, 10547 and 10549 are ActivateEntity (data 0) on the TargetGroups of the
  Darkwood Festers, the Stormseeker Totem (no activate spell), the Primal Water
  Vessel and the Elder Brood-Mother. Basis: Spell4 34698 "Kick Ball - Q6594"
  (tooltip "Kick the Ball!", only a RavelSignal, granted by no table) and its
  sibling 34445 "Kick Ball Proxy - Q6594" (no tooltip, a missile, 20 m), whose
  Spell4Base `targetGroupIdAoeGroup` 3498 holds those units. 34698 goes on the
  tracker for the four steps (`tools/quest_zone_abilities.py`, fourth rule); a
  cast counts the nearest unit of the open step within the Proxy's 20 m. The
  units are aimed at, not used up (`spends_unit: false`): they stay in the
  player's view, so the Brood-Mother can take the quest in. The lake step
  (10548) is a place (its marker). The ball's flight (the Proxy) is not shown.
  Status: designed, client check pending.
- **Reputation objectives (#94):** an ActivateEntity objective with no data, no
  TargetGroup, count **1000 or more** and flag **0x400** is a reputation
  threshold for the faction the quest rewards reputation with
  (`faction2IdRewardReputation00`); its progress is the character's standing
  with that faction (capped at the count), set when the quest is accepted and
  on every reputation change, and it is no longer a "be at the marker"
  objective. Basis: the three such objectives in the client data (8260 "Gain
  1000 reputation with the Deradune Watch", 15915 "Earn a positive reputation
  in Celestion", 16083 "Raise your Reputation with the Algoroc Accord") have
  those counts and flags and a reward faction that matches their text; the
  count and flag are our reading of the shape. Where: `quest/info.ex`
  `put_reputation_faction`, `zone/player_quests.ex` `reputation_standing/3`,
  `progress/engine.ex` (`:zone_reputation`). Status: designed.
- **CompleteEvent objectives for events the server doesn't run (#95)** are
  stood in for by their map marker: being inside the marker completes the
  objective, as for an area objective. Applies when the PublicEvent has no
  definition in `public_event_definitions.json` and the objective has a
  WorldLocation2 marker (6 of the 7 quests of #95; "Primal Extraction" 6995
  has none and stays blocked). Basis: the events they name are missing from
  PublicEvent.tbl (92, 316), have no objectives (99) or belong to
  housing-dungeon maps (314, 319, 334, 336), while their markers are in
  Algoroc; no data says what happens there. Where:
  `quest/objective_rules.ex` `event_stand_in?/1`. Status: designed stand-in
  until the events exist.
- **A successful public event credits CompleteEvent (25) objectives** (data =
  the event id) of every participant who gets the reward (NF has no event
  system feeding quests). Where: `zone/public_events.ex` (the `:reward` item).
  Status: designed.
- **ClientSideInteraction objectives (type 28, #96)** advance when the player
  activates a unit of the objective's TargetGroup (like ActivateEntity). Basis:
  `data` is a ClientSideInteraction id (217: interactionType 5, 5 taps in 3 s;
  218: hold 8 s; "Rescue Kidnapped Rustics from the cages": TargetGroups 4578
  and 7243 = Marauder Cage 13677 / 20263), but the cage's own activate spell is
  the generic instant activation (Spell4 1817, no CSI), and nothing in the
  client tables says what starts the interaction on the client; counting the
  activation is the simplest reading and is what the objective text asks for.
  Where: `quest/objective_rules.ex` (`@csi_objective`). Status: designed,
  client check pending (does the cage show a CSI window?).

- **An unfinished optional objective doesn't hold back later sequential
  objectives** (NF waits for every earlier objective). Basis: optional means
  skippable, and "Touring Woodhaven" (9087) puts the optional "Join Rogum for a
  tour" (a scripted escort we do not have) ahead of the sequential "Use the
  Taxi Kiosk"; 26 quests up to level 16 have a sequential objective after an
  optional one. NF's own comment says the client "also checks objective flags 1
  and 8" in this function, which we have not decompiled. Where:
  `quest/quest_log.ex` `can_update?/4`. Status: designed (#128), client check
  pending.
- **ClientActivateUnit (press F) on a unit with an activation prompt but no
  activate spell credits its quest and path objectives**, as an activation does; units with an activate
  spell are still credited by ClientActivateUnitCast only (never twice).
  Basis: "Murdered Aurin" (Stitched Together 6623, VirtualCollect) have
  activation text "Collecting" but no spell, so ClientActivateUnitCast can
  never arrive for them; NF credits objectives only on the cast message. Where:
  `zone/instance.ex` `plain_activation_credit/3`, `quest/objective_rules.ex`
  `spell_less?/1`. Status: designed (#127), client check pending (does the
  client send ClientActivateUnit for these?).
- **A CompleteEvent objective with no event to run and no map marker completes
  with the objective before it** ("Primal Extraction" 6995: each "Defend the
  Primal Siphon against Torine" follows its "signal the extraction crew"
  beacon). Basis: events 336 and 337 are missing from PublicEvent.tbl and 338 is a
  Crimelords step; the defence starts where the beacon is signalled. Whether the server "has an event to run" is a
  rule, not a list: the event has a definition and is open-world, or is
  instanced in a world the quest is done in (the worlds of the quest's markers and
  receiver, `quest_worlds`). Event 338 has a definition since the Crimelords of
  Whitevale ("Data Distribution", world 1323, started only by the adventure), the
  quest is done in Algoroc (51), so 338 pairs; of the 151 CompleteEvent objectives
  19 paired before and 20 pair now. Objectives with a marker keep the plain
  "has a definition" test (20 of the 23 would otherwise become walk-to-the-entrance
  stand-ins). Where: `quest/quest_log.ex`
  `complete_paired_events/3`, `quest/objective_rules.ex` `paired_event?/1`.
  Status: designed stand-in (#95), the real defences are not built.

- **The quest log holds at most 40 counted quests** (GameFormula 655; the
  client hard codes 40 without it): the 41st accept is refused. Contracts don't
  count ("Contracts no longer count against the player's maximum active quest
  limit", patch 05/19/2015). The earlier check allowed a 41st (`>`). Where:
  `quest/quest_log.ex` `counted_active/1`, `meets_prerequisites?/3`. Status:
  client value, boundary fixed (client check: is the 40th accepted and the 41st
  refused?).
- **A turn-in is atomic.** The completion record, the experience, the credits and
  the items are written in one database transaction; any failed write or crash
  undoes all of them and the quest stays Achieved, so rewards come exactly once
  (before, the completion was written last, so a crash after the experience
  left the quest turn-in-able again: a second payout). Reputation commands wait
  for the commit. Where: `zone/player_quests.ex` `atomically/3`,
  `quest/db_store.ex` `safely/2`. Status: designed (reliability).
- **Quest Training dummies are credited by their room's script only.** Pressing
  F on or talking to M.A.C. or a Holo-Assailant doesn't heal or taunt it. Where:
  `quest/objective_rules.ex` `@scripted_dummies`. Status: designed.
- **A heal reaches a living creature the caster cannot attack** (M.A.C. in the
  Combat Training Room); before, heals landed on players only. Where:
  `spell/support_effects.ex` `healable?/2`. Status: designed (#103). Its heals over
  time do too: a HoT's ticks on a creature (Mending Probes' 41334 on M.A.C.) are
  applied as an instant heal is (`Creatures.heal/3`); before, the zone ran them
  through the players' heal and dropped them (report 58, 2026-10-22). Where:
  `zone/instance.ex` `run_periodic_auras/2`.

- **A quest is refused while one of its exclusive alternatives is active or
  done** (Quest2 `questIdExclusionPreq0-2`; Accepted, Achieved or Completed
  count, Abandoned does not). Basis: the columns pair alternate versions of one
  chain ("From the Wreckage" 3479 / "Reporting for Duty" 3480), crafting
  trainers by city and daily variants; 136 of the 427 quests the Exile 1-15 path
  offers have one; neither the client Lua nor NexusForever spells the rule, so
  this is the reading that fits the pairs. Where: `quest/quest_log.ex`
  `excluded?/2`. Status: designed (client check: is the alternative offered
  while the first is in the log?).
- **Quest items drop in the creature's XpMultiplier, rounded** (a Superior 2, a
  Prime 3, ordinary ranks 1), never more than the objective still needs. Basis:
  "Tougher enemies now drop additional quest items for faster quest
  progression" (PN-02/03/2015); no drop table exists. Where: `zone/player_quests.ex`
  `drop_count/1`. Status: designed.
- **A quest never waits for content its level cannot enter** (#343): a
  CompleteEvent objective whose defined event has an entry level above the
  quest's level is stood in for by the objective's marker, like an event the
  server does not run. The entry level is the instance's queue level (or the
  first of its portal range) for an event of an adventure, dungeon or arena of a
  world other than the quest's, and the PublicEvent table's minimum level for an
  open-world event. Basis: 22 quests named an instanced event of another world
  with a marker in the open world; their objective texts describe open-world
  tasks at the marker ("Protect the Provisions from enraged wildlife", "HOLDOUT:
  Stolen Supplies"), and 9 of them are 9 to 34 levels below the entry level of
  the instance whose event they name (Recognition of Faith 6, Dark Moodie Magic
  8, Lost In The Woods 9). The 13 at or above the entry level keep waiting for
  the run. Where: `quest/objective_rules.ex` `unserved?/1`, `quest/info.ex`
  (`quest_level`), mirrored in `tools/community/event_quests.py`. Status:
  designed (client check: does a level 6 Dominion character complete Recognition
  of Faith at the marker?).

- **An EnterArea or data-less ActivateEntity objective with no marker of its own is placed by its
  QuestDirection** (#342). `questDirectionId` names a list of QuestDirectionEntry rows, each a
  WorldLocation2 in a WorldZone (zone 0 = anywhere else): the client's direction arrow points at the
  entry of the zone the player is in, so each entry is the next stop from its zone ("Look for
  Researcher Martinus": the lab's depths where he stands, its corridors, the hillside door, the
  hillside). The first entry stands in for the trigger volume like a marker does (radius at least 15,
  see "Area objectives"). Basis: the client's own direction data (332 of the 867 objectives that
  have one have no marker; 35 EnterArea rows and 51 ActivateEntity rows were affected). The first
  entry is the destination in the two directions we could check against the quest text (5693,
  5758); for objectives that have a marker the destination is the first entry as often as the last,
  so the choice is a reading, not a rule. Where: `quest/info.ex` `put_direction/2`. Status: designed,
  reference data (QuestDirection.tbl); client check: Into the Lab Below (5693) and Mitey Infestation
  (5758).
- **A trail** (#344): a SucceedCSI objective with target markers (flag 0x80) and a map marker whose unit
  has no activate spell, no activation prompt and Faction2 219 is done by arriving in the marker,
  because nothing else can reach it. Basis: "Mistclaw's Trail" (32369, ActionSet "Q6584 Mistpaw's
  Ghosty Trail", a looping particle effect), "Invis Soul Sprount Song Trail" (22243) and the Homing
  Signal Emitter (22907) are the five objectives; no table says how retail credited them (a quest
  script, probably). Where: `quest/objective_rules.ex` `trail?/1`. Status: guess (client check: does
  following the mist trail in Ellevar complete "Follow the mist trail" when the marker is reached?).
- **Consecutive sequential steps at one marker are credited together** (#345). A sequential
  objective waits for the one before it and one action completes one step, so "Use Prototype Veggie
  Cannon 2.0, 3.0, 4.0, 5.0 on the Target" (6779: four ActivateEntity steps, one marker) needed the
  player to move four times. Standing in the marker is the whole stand-in, so `moved/3` repeats until
  the log stops changing (at most 8 times). The retail steps were four casts of the quest abilities
  Spell4 34887, 35581, 35582 and 35627, which send a RavelSignal to a script we do not have. Where:
  `zone/player_quests.ex` `moved/5`. Status: guess.
- **ActivateEntity with `data` a TargetGroup** (#345, about 30 rows, "Into the Wild" 8565): the group's units count
  by activation, interaction or kill, like `targetGroupIdRewardPane`. A Creature2 id wins over a
  TargetGroup id of the same number. Basis: the rows' data names a TargetGroup and not a creature
  (8565: group 2815, the A37 Augmentors, TargetGroup column 0). Where: `quest/objective_rules.ex`
  `matches?/3`. Status: designed.
- **A VirtualCollect for a vendor's TargetGroup is a purchase** (#353): buying an item from a vendor in
  the group credits the objective when the item is the virtual item's twin (same Item2Type 170 and the
  same name: Oxian Oil 17861 / virtual item 181; New Lopp Energy Rod 21416 / 288). Basis: Jabbithole's
  vendor page of Vern Virius lists "Oxian Oil, Quest Item, 1c" and the quest under "Objective of
  quests"; the tables do not link the two. Where: `quest/objective_rules.ex` `purchase_matches?/3`,
  `vendor.ex` `item_at/1`. Status: designed.
- **A Narrow Escape is escaped at the Ikthian Transport Controls** (2026-12-03, levelling bot; quest 6641). The
  quest's only required step, "Escape the Diluvian Depths" (11557), has no marker and no direction, and its `data`
  3834 names no unit of Ellevar (read as a TargetGroup it is the wildlife of an Exile quest, spawned only in
  Alizar): it is the cave's way-out volume. Using the Ikthian Transport Controls 31663, the quest's escape disc
  controller and its optional hijack step, counts. Basis: the quest's text sends the player to a transport disc
  to escape. Without it the quest could not be completed and To the City of Illium (9877) never opened. Where:
  `quest/objective_rules.ex` (`@designed_credit_units`). Status: designed.
- **A unit the client ties to a quest step stands in for that step's own units** (2026-12-01, reports 185, 189,
  194, 201, 251, 253). A unit with an activate spell whose Creature2 `questAnimStateId`/`questAnimObjectiveIndex`
  names an ActivateEntity or VirtualCollect objective counts for it when none of the objective's own units has an
  activate spell, or when the objective is a VirtualCollect with no TargetGroup and so names no unit at all
  (2026-12-05: "So, Ye Wanna Be a Pirate" 10587 and 10592, whose Clothesline and Footlocker gave no credit).
  Index 0xFFFFFFFF means the steps its `prerequisiteIdAnimState` requires active. This covers 57 units for 50
  objectives (30 of the units for VirtualCollect steps with no TargetGroup, in 19 quests), among them 10298
  (Aurin Remains 48395/48396) and 12693 (Main Control 51747). Basis:
  client table link (derived). **Our choice:** a kill of the Webwood Cocoon 32512 counts for 12584. No client
  data says so. Where: `quest/objective_rules.ex`, `faction.ex`. Status: designed.
- **A "Defeat" step on its own unit counts that unit's kill** (2026-12-04, reports 358, 536, 919). An
  ActivateEntity step whose `data` is the unit it names, and whose short text begins with "Defeat" or "Challenge
  and Defeat", is done by killing that unit: "The Root of Treachery" (6047) step 9252, Mercenary Arkos 33767 (data
  and TargetGroup 7021, a fighter with no activate spell); also Deathbringer Kala (9618, 9774), Augmented Kevo
  (13670, 13899) and Elder Gorganoth (17908). Other ActivateEntity steps on their own unit (a ride, a scan, a
  conversation) still do not count its kill. Basis: the step's text; no client field marks the step as a fight.
  Where: `quest/objective_rules.ex` `defeat_step?/1`. Status: designed.
- **Marauder pieces dropped as loot** (2026-12-05, 10587 and 10592). The Pantaloons (VirtualCollect 21444 and
  21460, VirtualItem 1227) and the Boots (21458 and 21462, VirtualItem 1228) are steps with no TargetGroup; the
  Clothesline (75495, 75485) and the Footlocker (75358, 75359) stand in for them. **Our choice:** using one of
  these units drops the piece as a loot pinata (LootItemType VirtualItem) for that player alone, and looting it
  completes the step. The use itself counts for nothing, and a piece waiting on the ground is not dropped
  again. Nothing goes in the bags. Basis: recordings of the retail quest (guess); the client tables do not link
  the units to a drop. Where: `quest/objective_rules.ex` (`@looted_objectives`), `zone/loot.ex`
  (`virtual_dropped/4`). Status: designed.
- **"Vigilance" (6604): the brawl is broken up by coming within 5 m of Cadet Catian** (2026-12-02, reports 434,
  444, 619, 620). Objective 11553 is an ActivateEntity over TargetGroup 7574, Catian 31007 alone, whom a live
  client can neither use (no activate spell, prompt or gossip), talk to, nor attack (Dominion NPC 170 is
  Beloved to the Dominion player, Faction2Relationship 770). His row and that of Cadet Eborian 52474, 3 m away,
  are a brawler's (flags 0x40804000, archetype 21, a weapon, CC immunities 511); Defender Velio 31830 calls the
  player over to them (CommunicatorMessages 5142). No client row says how retail ended the brawl, so the
  player's movement that enters a 5 m column about Catian's spawn credits the step, as a pass-through unit's
  does. The radius reaches Velio and Eborian and every spot players reported from. It replaces 1.1.1's talk to
  Velio, which the client does not send while the step is active. Where: `quest/objective_rules.ex`
  `approach_radius/1`, `zone/instance.ex` `index_inert_units/1`. Status: designed, not yet checked in the
  client.
- **The Amenities of Lightreach counts the real amenities** (2026-12-02, reports 219, 423, 616; quest 9165). The
  `data` of "Find the Lightreach Mailbox / Taxi Kiosk / the Transmat Terminal" (16585-16587: 7029, 7030, 7031)
  names no unit of Lightreach Mission, so the steps could not be done. Using the unit each marker stands on counts:
  the Lightreach Mailbox 47108, the Lightreach Taxi Kiosk 33199, and binding at the Transmat Terminal 34955. The
  designed spawns no longer place creatures 7029 and 7031 there (`NOT_UNIT_DATA`). Basis: the markers stand on
  those units; no client data links them. Where: `quest/objective_rules.ex` `@designed_credit_units`,
  `tools/designed_spawns/generate.py`. Status: designed.
- **Steps on units the client offers nothing on are done where they happen** (2026-12-03, the level 1-15 sweep
  of objectives no player can complete; reports 277, 279). The Vigilance design made general. An ActivateEntity
  (5) step whose every unit (`data` when a creature, and its TargetGroup's) has no activate spell, prompt or
  datacube, nothing to board, no gossip, no service (vendor, taxi, bind point, portal, mailbox, harvest or
  collectable unit, tradeskill station or trainer) and that the quest's side cannot fight gets no message from a
  live client; a quest giver or receiver counts as such a unit (Elderoot gives 8784 and its step was reported
  impossible twice). Unless another rule completes it (moving through the unit, an emote, an escort or ride, a
  tutorial unit, a unit's animation, a designed credit, a step that counts expeditions or matches (flag 0x400),
  or a short text that names a creature that is none of its units, a tool to do it with), it is done, for the
  quests up to level 15 (the band the sweep read; above it the shape also holds turret placements, a reputation
  threshold and steps done with a tool named in words, 28 steps, left alone): with no
  TargetGroup and a map marker, by being in the marker (its `data` is a stand-in for the place: "Investigate the
  Ancient Tower" 3667, "Escape the blast" 6901, the three mapjabbit releases of 6963, whose single Radar Dish
  stands far from all three markers); otherwise by the player's movement entering a column about a unit's spawn
  point of radius hit radius + 4 m (5 m at the default hit radius, the Vigilance value) and height the hit
  radius, at least 8 m ("Listen to Elderoot" 8784, a tree of hit radius 75; "Listen to Clanlord Makaza" 3163;
  "Eavesdrop" 5914; "Commune with Watcher Yalesh Sageroot" 6619; "Survive Apprentice Laveka's demonstration"
  5925; "Confront Toric Antevian" 6605; "Kick Ball at the Elder Brood-Mother" 6594, whose ball no unit gives).
  Basis: what retail's server scripts did for these steps is not in the client tables (guess). Where:
  `quest/objective_rules.ex` `offers_nothing?/2`, `inert_step?/2`, `marker_step?/1`, `approach_radius/1`,
  `approach_height/1`; `zone/instance.ex` `index_inert_units/1`. Test: `test/quest/inert_steps_test.exs` fails
  for any step of levels 1-15 of this shape left without a way. Status: designed, not yet checked in the client.
- **Friendly To All units a quest asks you to free or use are not kill targets** (2026-12-01, reports 84, 168). A
  Faction2 219 creature with an activate spell that an ActivateEntity (5) objective names is left out of the quest
  kill targets, whatever other objective names it, and is never turned as a quest foe. Its activation still
  credits. A challenge, public event or holdout can still make it a target. Basis: 139 creatures reviewed. Where:
  `faction.ex` `freed_by_use?/1`, `quest/foes.ex`. Status: designed.
- **Coldburrow Cavern prisoners** (2026-12-01, reports 73, 81, 223; quest 3668, objective 4745): the three top-up
  Imprisoned Survivors stand 1.5 m from captured units (Skeech Scratcher 11910, Xenobite 15728, Xenobite Egg 12836)
  at their height, not on the 12 m ring round marker 8858, whose units players found inside the cave walls. Where:
  `tools/designed_spawns/generate.py` `TOP_UP_SPOTS`. Status: guess until checked in the client.
- **Making Contact attackers** (2026-12-03, quest 6969, objective 12713, the attackers in the chamber). Nothing
  spawned the step's N22 Extractor (Creature2 33184, the only unit of the objective's TargetGroup 3979; in no capture
  and no spawn file), so the Exile story stopped at level 10. Evidence: 12713 is ActivateEntity of the Avatar (data
  33183), count 1, reward pane TargetGroup 3979, QuestDirection 169 = WorldLocation2 25908 (radius 15, between the
  chamber pad and the Avatar); the objective text links WorldLocation2 26629 (radius 35, the chamber). Archived
  Jabbithole data has the extractor only in the Augmentation Chamber, a hostile level 10 minion players killed, an
  objective of this quest. Nothing in the client tables, NexusForever or the archives gives the count, the positions
  or the trigger. Our choices (`Scripts.MakingContact`): **count** 3 (guess); **positions** 6 m from the centre of
  WorldLocation2 25908 at the floor height of the Avatar and the chamber pad (y -1303.3) (guess, anchored on derived
  data); **trigger** a player in the chamber (within 35 m of WorldLocation2 26629) who has met the Avatar (index 3)
  and not done 12713 (index 4) while no extractor is alive there, checked on that objective update, on any zone
  entry and every 3 s (guess; retail's trigger is unknown); they attack the nearest player; **credit** the first
  kill completes the step (the existing rule that a kill of the objective's TargetGroup counts for ActivateEntity;
  retail's count of 1 fits a scripted credit and may have waited for the whole wave); **reset** the live extractors
  leave when no live player is in the chamber, and a new wave comes for the next player at the step there (a relog,
  a death, a trip out, a character already stuck). Status: guess until checked in a client.

## Designed spawns (#102)

Quest creatures that the NexusForever world data (retail captures) doesn't
have: the level 1-30 quests (raised from 15 to 20 on 2026-10-31, to 30 on 2026-11-03: the Exile band 15-20 quests in Galeras, e.g. 4929, 4907, 4508, 4732, 7348, had no spawn for their creatures) of the Exile start and levelling worlds (Northern
Wilds 426, Everstar Grove 990, Alizar 51) and the Dominion ones (Levian Bay
1387, Crimson Isle 870, the Eastern continent 22; each world takes the quests
of its own faction and of both), plus the few creatures of in-scope quests that
stand in other worlds (the capitals and tutorial worlds the sweep reaches). A creature is named when it has no spawn (quest NPCs, objects to use,
monsters to kill, receivers, path mission targets). `tools/designed_spawns/generate.py`
places them from the client tables into
`apps/bezgelor_data/priv/data/designed_spawns.json` (checked in so each
position can be read and edited; `BezgelorWorld.DesignedSpawns` loads it and
`Zone.Creatures` spawns the entries with the captured ones). Re-run the tool
after changing a rule below. Every entry's `label` says which rule gave its
position; the tool's `unplaced` list names the creatures it could not place
and why.

- **The band reaches level 50: Wilderrun, Murkmire, Malgrave and Grimvault are levelling zones** (2026-12-02, player
  reports 618, 622 and 630, Wilderrun level 32-36): `MAX_LEVEL` is 50 (it was 30), and Wilderrun, Murkmire, Malgrave,
  Grimvault, Farside, Arcterra and Star-Comm Basin joined `LEVELLING_ZONES`. Every rule above applies to the new band
  unchanged, so most units come from the client's own markers, receiver locations and directions: 838 entries for 206
  quests and 29 path missions (Murkmire 344, Grimvault 318, Malgrave 85, Wilderrun 58; worlds 1061, 51 and 22), 834
  derived and 4 guesses. Among them: the Turned Dirtpile (28133) and Artemis Zin (27988) of "Lost Lady Zin" (6270), the
  Pixpox Antibodies (47464) of "Makeshift Medic" (8841), and Varonia Cazalon's hologram (28198) of "Trial of Courage"
  (6339), a guess 10 m from the trial (its talk objectives have no marker). The band as first measured made 1,052
  entries, 265 of them guesses, and a review of the guesses found them wrong-world: the Farside and Arcterra quests are
  given at the capitals' spaceports, their places are in worlds the server has no spawns or travel for (1421, 3335,
  2979), and a receiver guessed beside the giver ("Report to Walker's Landing" 8730) then gave the next quest of the
  chain there, so whole storylines, Flamewalkers and Custodians included, stood in Illium and Thayd. Three rules now
  apply above the band as 1.1 placed it (`guess_beside_giver`, `BAND_1_1_LEVEL`): above level 20, no unit is guessed
  beside a giver when its quest has a place of its own in another world (a receiver location, an objective's markers;
  it stands there, or is listed unplaced with the world named); above level 30, an objective with no marker takes its
  QuestDirection's location before any guess, a kill target is never guessed round its giver (a hostile ringed round
  the giver attacks the players who come to it, as Captain Thokov did), and a guess is made only in a world the quest's
  own places or zone are in. A giver the accept-prerequisite rule would put in a world with no spawns is listed
  unplaced. At or below level 30 the 1.1 placements are unchanged but for one: the second receiver of "Return to
  Illium" (8768, 44961), guessed beside its giver in Whitevale under a label that said the quest has no receiver
  location; it has one in Illium, where its receiver stands. The `unplaced` list grows from 47 to 1,416, 955 of them
  Farside, Arcterra and Star-Comm Basin units. Known limits (terrain review, `tools/terrain` heights and zones against
  the captures): about 130 entries stand inside interior areas 50 to 4,087 m below the terrain (Integral Functions Lab,
  Bio-Mech Facility Alpha, the Primal chambers, Fist of Azrion, Widowmaker), where the markers put them, with no
  captured unit near and no teleporter on the server into them yet; a few markers stand well above the terrain with no
  captured floor (Zogg's Slip, 8180 and 8181, 38-148 m; 8168, 54 m; the receiver of 7413 at Scourwind Peak, 273 m, with
  one captured unit at its height); Murkmire has no captured creatures at all, so its quest units stand alone; "Buzzkill"
  (8435), a kill objective with neither marker nor direction, is listed unplaced. Status: designed (the rules), derived
  (positions from the client's markers), guess (four entries), none yet seen in a client.
- **The band reaches level 30, and Whitevale is a levelling zone** (2026-11-03, milestone 2, levels 16-30): the
  quest-level cap is 30 (it was 20), and Whitevale joined the levelling zones (Galeras and Auroria were in
  already). Up to level 20 a quest is placed wherever its giver stands, as before (`UNGATED_LEVEL`); above 20
  only a quest of a levelling zone is, so the level-30 Farside quests (world 1421, not a covered world) do not
  get guessed units beside a giver captured in Auroria. The Dominion half of Whitevale stands in the Exile world
  51, so its Dominion quests are let through there (`WORLD_ZONE_FACTIONS`). This replaces the one-quest list
  `EXTRA_QUESTS` (5357, 5532, 5535, 5539, 5546), now empty: those quests keep their units under the wider rules.
  Every rule below applies unchanged: the objective's marker, its QuestDirection, the receiver location, the
  top-up to count. The bike of 5535 is a Vehicle (Creature2 CreationTypeEnum 3, UnitVehicle 346), boarded as the
  hoverbikes of 6997 are (`Zone.VehicleSeats`); riding it on is not built for it. Open: the Dominion bike 46129
  belongs to 5722 and stands beside the Exile one because the TargetGroup holds both. Status: designed
  (positions), derived (markers).
- **Repeatable quests are left out, but for a named few** (2026-11-04, bez-krfn). Quest2
  `questRepeatPeriodEnum` quests (650 in the band) are not placed by any rule; `PLACED_REPEATABLES` in the
  generator names the exceptions, each with its reason. "Chomping at the Roots" (9257, a Galeras level 20 daily
  of Farmer Fieldstar at the Oakby Farm) is the one: its giver (56681, who takes the hand-in too, with no receiver
  location in Quest2) and its Pumpkin, Radish and Corn objects (56678-56680, five to use) stood in no world, and
  objective 17713 has one marker (WorldLocation2 43838, world 51). The objects take the marker rule and the
  top-up to count; the giver the "first objective marker" rule. All derived from that marker, none guessed.
  Opening the rule to every repeatable quest of the band would add 122 spawns for 42 quests (mostly higher-level
  dailies), none of them reviewed: not done. A creature that is both giver and receiver of a quest and now stands
  is no longer listed `unplaced` as a receiver. Status: designed (positions), derived (marker).
- **Three more quests are placed after the audit for levels 26-30** (2026-11-05, `docs/design/quest-gear-audit-26-30.md`):
  the Whitevale level 26 dailies "Special Delivery" (Exile 5837, Dominion 9105) join `PLACED_REPEATABLES`: objective
  8766 / 16448 (activate, count 10) names no creature, its reward-pane TargetGroup 6286 does (26429, 26667, 26668),
  none had a spawn, and the one marker (WorldLocation2 19297, world 51) places them, with the top-up to count; the
  giver is the receiver, placed at the receiver location. "Straining to be Heard" (8873, Dominion level 28 in Illium)
  joins `EXTRA_QUESTS` for world 22: Illium is a capital, not a levelling zone, so it was never placed above level 20,
  and its receiver 61415 stood nowhere although its objective markers (WorldLocation2 40027) are in world 22. The
  receiver has no location in Quest2, so it stands beside the giver 48664, the generator's existing 'guess' rule (the
  same creature is the receiver of a level 22 Illium quest, which this also places). Status: designed (positions),
  derived (markers), guess (the receiver).
- **The Deathwood Ranch chain is not placed** (2026-11-04, bez-krfn): quests 4626, 4629, 4638-4640, 4645,
  4647-4649, 4651 and 4652 (Mammy and Pappy Yockum 17035/17044, Omah Verris 17036, the Wounded Farmhand 17031 and the
  test creature 17422) have every receiver location and objective marker in World 825,
  `Map\DeathwoodRanchDanaTestMap`, a developer test map the server has no world, terrain or spawn file for; no
  capture saw any of the creatures. The only way to put them in Galeras is to choose a place, which is a guess.
  Open question: where (if anywhere) does Deathwood Ranch stand in Galeras, or is the chain cut from the levelling
  path? The audit keeps naming them (`tools/levelling/quest_gear_audit_known.json`, bez-krfn). Status: open.
- **The unit a teleporter step needs is placed whatever the quest's level** (2026-12-02, `TELEPORTER_UNITS` in
  the generator): a teleporter step that moves nobody fails the coverage test of `objective_teleports.json`, and
  where the step's own unit has a spell that teleports but no spawn, the unit is placed outside the band: on one of
  its objective's QuestDirection locations, named in the table (creature, quest, objective, WorldLocation2) because
  the direction's first entry is the way to the unit, not the unit. The generator checks that the location is one of
  the objective's direction entries and that the unit's activate spell has a Teleport effect, and leaves a captured
  unit alone. One entry: 'Enter the Transport Ship' (42433) of "Solid Gold Gangster" (8173, level 35, Murkmire,
  nothing captured), at WorldLocation2 34087, the entry of 15323's direction for the Main Corridor of Lady Lugwrench
  (zone 2315), 7.2 m from where the inbound ship lands (Spell4 42795, WorldLocation2 34086); its own Spell4 42796
  takes the player back to the loading bay. The rest of the quest stays unplaced (it is above the band). Status:
  designed (which entry), derived (the location and the spell).
- **A creature is missing when it has no spawn in the quest's world.** The
  capture puts some on another continent (Frazzle and Frizz, the Trapped Aurin
  of "A Fiery Escape", are only in world 22). An objective with a marker in
  the world gets its creatures there; one without a marker, or a receiver
  without a receiver location, is only filled (beside the quest giver, a
  labelled guess) when the creature exists nowhere. Status: designed.
- **Receivers stand at the quest's receiver location** (Quest2
  `WorldLocation2IdReceiver`, else an alternate receiver location in the same
  world); with none, **4 units beside the quest giver's spawn**. Basis: the
  client's own pointer to where the turn-in is; the fallback is a guess
  (labelled). Status: designed.
- **One receiver per hand-in** (2026-10-21, report 52, bez-95d). A quest's
  receivers (Creature2 `questIdReceive`) are alternatives: any of them takes the
  hand-in, so one stands at the receiver location: one with no captured spawn
  anywhere (the others stand where the capture saw them), else one whose
  visibility prerequisite names the quest (the copy the client shows for this
  hand-in), else the lowest id. A receiver that only receives is dropped when
  another receiver of the quest, placed by another rule (as its giver), stands
  within **5 units**. "Unlocking Knowledge" (5861) names four Artemis Zins: 26072
  of Levian Bay and the Deradune and Ellevar copies 26199, 26200 and 30240, which
  the capture has in world 22; all four stood at the Levian Bay Exo-Lab, and the
  Deradune and Ellevar quests they give placed three more objects around them.
  Basis: the client table (several receivers per quest); which copy stands is a
  designed rule. Status: designed.
- **Objective targets stand at the objective's map markers** (QuestObjective
  `worldLocationsIdIndicator00-03`, WorldLocation2) in the world of the quest:
  one creature per marker in turn, the objective's count of them (at most
  **12**), or one per creature when it names several; talk targets only one of
  each. Several on one marker stand on a ring of radius **half the marker's
  radius, between 3 and 12 units**. A talk objective without a marker places its
  creature at the **first location of its QuestDirection** in the world (the
  client's arrow for the objective: "Meet with the Augmentation Avatar inside the
  Augmentation Chamber", 6969, 2026-12-02). So does an objective named in the generator's
  `DIRECTION_OBJECTIVES`, reviewed one by one (2026-12-04): "Reload the Identity Module in the
  Identity Core Chamber" (Follow the Data 6970, objective 12794) puts the Identity Module (33948) at
  QuestDirection 171's first location, WorldLocation2 26368 in the chamber, where three production
  reports filed at the step stood (two of them 2 and 5 m from it); guessed round the quest giver it
  stood on the surface 1.37 km away and the step could not be done. The same rule for every
  marker-less activation of levels 1-30 would move ten more 1.1 placements (quests 5694, 6640 (two),
  6641, 9092, 9129, 9143, 3770, 4516 and 5111): not done without a review of each. Any other objective without a marker places its
  creatures **around the quest giver** (ring of 20 units; labelled guess), only
  if the markered objectives of the quest haven't placed them already. Basis:
  the markers are where the quest log draws the objective; nothing says
  exactly where the creatures stood. Status: designed.
- **A character's other copy stands at the step's marker when the copy the capture saw stands far from it**
  (2026-12-04, production reports 1005 and 1006). A talk or activation step on one unit (TalkTo or ActivateEntity,
  count 1) with a map marker in a spawned world, none of whose units (captured live or designed) stands within
  **50 units** (`MARKER_RANGE`) of a marker's area, gets each member of its reward-pane TargetGroup that stands
  nowhere and shares a name with a unit the capture saw, at the first marker. Against All Odds (6605): "Confront
  Toric Antevian" (10314, marker 23470 in the Larallen Highlands) names Toric 30238, captured only at his command
  post in Lightreach Mission, 500 m away; TargetGroup 3547 holds "Toric Antevian 2" (30949), who also gives the next
  quest 6606 and stood nowhere. It is the only unit the rule places. Without the name and count limits it placed 26
  more (loot carriers of 6571 as activation targets among them), not reviewed. Basis: the marker is the client's;
  that the second copy stands there is our reading. Status: designed.
- **Kill targets and objects to use respawn after 60 s; NPCs don't.** The
  same creature is not placed twice within **40 units** (a creature that is
  both a receiver and a talk target). Status: designed.
- **A kill target that hides in another unit stands beside that unit's
  spawns** (2026-10-20, bez-3pc): when a kill objective's
  `targetGroupIdRewardPane` names creatures besides its targets and those have
  captured spawns within the objective's markers, the targets stand **2 units**
  beside them, one per spawn, nearest the first marker first, instead of on the
  marker's ring. Flush the Ambush (6625): "Kill $m(creature=30600) hiding in
  $m(creature=31054)", group 3570 = the Suspicious Bushes, 20 spawns 33 to 66
  units apart in a marker 186 units wide; on the ring the five Bonerazer
  Ambushers stood within 12 units of each other and were fought four at a time,
  which killed the level 8 bots and stopped the objective. Basis: the client's
  quest pane names the bushes as the objective's units; in retail the ambusher
  came out of the bush the grenade hit, which the server does not script.
  Status: designed (the ambushers stand beside the bushes from the start).
- **An activation checklist with no marker stands where its QuestDirection
  leads** (2026-10-21, bez-wla): an activation objective that needs more units
  than exist (a used unit counts once until it respawns) and has no map marker
  in a world the server spawns takes the first location of its QuestDirection
  (`questDirectionId`: the client's direction arrow for the objective; the
  server reads the first entry as "where the objective is" too, `Quest.Info`)
  that lies in a spawned world, and its count of units (at most 12) stand on a
  ring there, apart from the 40 unit rule (the units are meant to be near each
  other). Before, such an objective got one unit beside the quest giver (a
  guess), the others refused by the 40 unit rule. Fragments of the Past (5694):
  six Eldan Datacube Fragments round the Datacube Terminal (QuestDirection 65,
  entry 94, a 70 unit marker), not one beside the giver 260 units away. With
  neither a marker nor a direction, the extra units stand on a ring of 10 units
  round the first captured spawn of the target (labelled guess). Objectives
  whose markers lead into an instance are left to the instance's definition.
  Basis: the direction is the client's own pointer; the ring is ours. Status:
  designed.
- **Faction and level come from Creature2** (`factionId` for both factions;
  the level stat is `maxLevel`, else `minLevel`, else the quest level); display
  id is the first entry of the creature's display group; no outfit. Status:
  designed.
- **The entity type is the one Creature2 `CreationTypeEnum` names** (2026-10-21,
  test report 49): in the 97,188 captured creature and object spawns each
  creation type is one entity type, the same number but for 20
  (SimpleCollidable 32) and 18 (BindPoint 19). A designed spawn takes it when
  it is a unit kind the creature pipeline spawns (NonPlayer 0, CollectableUnit
  8, Simple 10, AiTurret 13, SimpleCollidable 32: 191 Simple, 37
  CollectableUnit, 5 SimpleCollidable); a door, portal, taxi or other kind with
  its own system stays NonPlayer. Until then every designed spawn was NonPlayer,
  objects too: the Skeech Burrows of Skeech Incursion (5960, Creature2 26640,
  Simple, Faction2 219 "Friendly To All", which a player may fight) were hit by
  the player's area attacks on the Skeech beside them, then fought, turned and
  chased, and could no longer be collapsed. A Simple unit cannot be attacked
  (`Spell.Unit.attackable?/1`) and does not wander. Basis: derived (the
  capture's mapping). Status: derived; client check pending for the objects
  (Signal Flares, Radar Dishes, the burrows: do they look right and can they be
  used?).
- **A chain quest whose giver is also its receiver, and has no spawn in the
  world, gets the NPC at the quest's receiver location** (Quest2
  `WorldLocation2IdReceiver`; role `giver`): 25 NPCs in the levelling zones
  (Queen Myala Everstar for "Save the Keepers" and "Mender Bender", Kezrek
  Warbringer and Mondo Zax at Crimson Isle, Daniel Bronson and Kit Brinny in
  Galeras, Agent Marcus and Agent Lex in the Eastern continent). Only quests
  that follow another quest (`preq_quest0`), of level 15 or less, in a
  levelling zone (the tool's `LEVELLING_ZONES`); event, holiday and capital
  quests are left out. Basis: the client's own pointer to where the NPC stands
  when the quest is handed in; the capture never saw the NPC. Status: designed.
- **A Soldier holdout whose beacon the captures lack gets it at the mission's
  location** (PathMission target data: the holdout's WorldLocation2; role
  `beacon`, quest id 0): seven in the worlds above (Levian Bay's 1356, five of
  Alizar and Eastern continent missions). Basis: the mission's own location is
  where the client shows the event; nothing says the beacon stood exactly at
  its centre. Status: designed (guess for the exact spot).
- **Givers, receivers and objective targets the captures lack get the client's
  own pointer** (2026-10-16, the level 1-15 coverage audit): the sweep found
  121 quest creatures and path mission targets no world data spawns. A receiver
  stands at its quest's receiver location (Quest2 `WorldLocation2IdReceiver`,
  else an alternate); a giver at the receiver location of the quest it is given
  after (`preq_quest0`), else its own quest's receiver location when the giver
  is the receiver too, else the first objective's map marker
  (`worldLocationsIdIndicator00-03`); an objective target at that objective's
  markers, spread over the marker's radius when the objective's `count` needs
  several (an ActivateEntity objective's units are its TargetGroup's; one whose
  text names a vehicle, and the ride objective after it with the same
  TargetGroup, has that vehicle alone: "Hop on $(creature=69791) for a tour of
  Illium", 18912, whose TargetGroup holds only the tour's sights. The sights are
  seen from the ride and no table places them; until a client test of
  2026-10-22 all nine stood in a ring round the Hot Rod, and Thayd's ten round
  the Grinder, with quest markers over them and the vehicle hidden among them);
  a path mission target at the mission's own location
  (PathMission `worldLocation2Id00-03`; Assassinate, Demolition, Rescue, SWAT
  and Explorer ActivateChecklist). The audit's zones are covered, the levelling
  zones and the capitals (the tool's `LEVELLING_ZONES` and `CAPITAL_ZONES`).
  Only quests the coverage sweep covers are placed (their own zone, or a
  giver or receiver spawned in one of its zones); the old arkship and other
  worlds the release does not use get a spawn only through such a quest.
  Instances with a spawn file of their own (`instances/*.json`: the Exile
  arkship 1537, the New Player Experience 3460) get none: their file places
  those creatures, and their quests are not listed unplaced.
  Basis: the same pointers the client draws the quest and mission from; the
  capture never saw these creatures. Status: designed. The audit counts fell
  from giver 71 to 15, receiver 29 to 2, target activations 18 to 3, talk 7 to
  0, kill 2 to 1 and path missions 11 to 0. Several spawns on one marker stand
  on a ring 3 to 12 units from its centre (half the marker's radius, clamped to
  that range), so where the marker's radius is under 6 the ring can sit a few
  units outside it; the client radius is a generous hint, and the earlier
  placements did the same. A ring unit stands on the terrain under it when the
  marker stands on the terrain (within 1 m) and the terrain there lies within
  the ring's distance of the marker's height (2026-12-02, `grounded`): the ring
  kept the marker's height, and on a slope that floated a unit out of the
  client's 5 m reach (A Healing Hand 6575: the Injured Radiant Guard 5.3 m up,
  clickable but unusable in a client test) or buried it. A marker off the
  terrain (a building, a bridge, a cave) keeps its ring at its own height.
  Basis: derived (the client's terrain). Status: designed. Guarded by
  `designed_spawns_ground_test.exs`.
- **A giver must stand in the zone its quest's accept prerequisite names**
  (2026-10-17, `:prerequisites` at accept for Levian Bay 10088-10090): some
  quests exist as per-zone copies that exclude each other (Crimson Isle's 10084
  and Levian Bay's 10088-10090 share the giver Scientist Trinix 71137), so a
  giver placed for the copy in one zone leaves the player unable to meet the
  copy's InSubZone condition (Prerequisite type 26, comparison 1 Equal, `value`
  the WorldZone) in the other. When no giver of a quest has a spawn (captured
  or designed) whose area is the prerequisite's zone or inside it (through
  `parent_zone_id`), each giver that lacks one gets a second spawn inside that
  zone, at the first of: the quest's receiver location when the giver is the
  receiver too and that WorldLocation2's `worldZoneId` is inside the zone; the
  receiver location of the quest it follows (`preq_quest0`) when inside; the
  quest's first objective marker inside; with none, the giver is listed under
  `unplaced` (`no place inside zone Z the accept prerequisite names`). The new
  spawn's `area_id` is the WorldLocation2's `worldZoneId`. Basis: the server's
  own InSubZone check (`spell/prerequisite.ex`) reads the unit's WorldZone
  through the parent chain, so that is where the client lets the quest be
  accepted. Status: designed.
- **A receiver is in view at its quest's hand-in** (2026-10-22, report 35 and
  the levels 1-15 placement audit, `test/quest/quest_npc_placement_test.exs`):
  the map's "1" is the quest's receiver location (Quest2
  `WorldLocation2IdReceiver` and the alternate receivers' locations). When no
  receiver of a quest (captured live or designed) stands within **200 m** (the
  range the server sends units in, `CreatureView`) of any of those locations in
  its world, the receiver the location is for (`receiver_for`) gets a second
  spawn at the first one. Not for a quest handed in over the communicator
  (Quest2 flags 0x0008). 12 receivers of 12 quests: the capture saw them at
  another step of their story (Agent Lex 931 m away; 32509's Ellevar hand-ins
  6880 and 6881 at 329 and 344 m) or on the other continent (9153's receiver in Algoroc, its
  hand-in in Northern Wilds). Basis: the quest's own receiver location (derived).
  Status: designed.
- **A receiver the client shows only for this hand-in stands at the receiver location** (2026-11-30, production
  reports 45, 94, 104 and 111, "Waking Elderoot" 6302): the in-view rule above is satisfied by any receiver within
  200 m, but Elderoot (36247) stands 33 m from the quest's marker, which is the espernetic interface itself, and the
  receiver of this hand-in, the Mini Holo Elderoot (72021, visibility prerequisite 38934: 6302 achieved or completed
  and 8784 not yet), had no spawn. When a quest's receiver has a visibility prerequisite that names the quest
  (directly or through the prerequisites it combines) and none of those gated receivers stands within **10 m** of the
  receiver location, one is placed there. Six quests gain one: 6302 (72021), 4696 (17053), 5204 (19262), 5610
  (46873), 10611 (75901), 10613 (75902). The gate hides each until the quest's state shows it
  (`Zone.VisibilityGates`). Where: `tools/designed_spawns/generate.py` (`gate_names_quest`, `GATED_RANGE`),
  `test/bezgelor_world/zone/elderoot_hand_in_test.exs`. Status: derived (the client's own prerequisite), placement
  at the marker designed.
- **A receiver more than 50 m from its receiver location gets a second spawn there** (2026-11-30, production report 158,
  "Blood for Blood" 3170, "Kezzia gone"): the in-view rule above (200 m) left Huntress Kezzia (9611) in the village
  110 m from the map's "1", so a player standing on the marker found nobody. The distance a receiver may stand from
  the marker is now **50 m** (`MARKER_RANGE`); beyond it the receiver the location is for gets a second spawn at the
  marker. Five quests gain one: 3170 (9611), 5621 (7030), 6605 (30343), 6609 (31164) and 4899 (18409). An escort quest
  keeps the 200 m test: 6878's Calidor (32509) is the escorted unit and walks to the hand-in himself, and a standing
  copy 112 m from his route showed two of him (`escort_test`). The 50 m is a choice (the capture's NPC may well have walked there in retail). Where:
  `tools/designed_spawns/generate.py` (`MARKER_RANGE`), `test/bezgelor_world/zone/deradune_quest_npcs_test.exs`.
  Status: designed.
- **A quest with only alternate hand-ins has a receiver at each of them** (2026-12-02, production reports 139 and 305,
  "Getting a Head" 5863): a quest whose own receiver location is 0 (Quest2 `WorldLocation2IdReceiver`) lists up to
  three alternates (`worldLocation2IdAltReceiver00-02`), and the client marks the one whose
  `prerequisiteIdAltReceiver0N` holds. A receiver at one alternate was taken to cover them all, so Analyst Spector
  (47076, captured at 45847, the hand-in before 5868 is done) left 19617 and 19372 (after it) empty; 11 characters held
  5863 with its objectives done and nobody to hand in to. Each alternate in a spawned world with no receiver of the
  quest within 50 m now gets one (`receiver_for`, among the receivers the client shows there); the prerequisites are
  not evaluated, so a player whose marker points elsewhere may see the receiver at the others too. Six spawns: 26084 at
  19617 and 19372 (5863), 27725 at 45293 (6438), 30542 at 24402 (6618), 32532 at 25101 (6893), 22856 at 16490 (5349).
  19372 is 266 m below the terrain, inside the Elder Vault: the vault's captured objects (the Elder Cube Holder and
  Access Panel, the Settler Depot, the Eldan Teleporter) stand at its height, 34 to 57 m away, so it is placed;
  45293 (6438) and 16490 (5349) are underground in the same way (an Elderoot refuge, the XAS research caves).
  Where: `tools/designed_spawns/generate.py` (`place_far_receivers`), `test/quest/receiver_location_test.exs`.
  Status: derived (the client's own locations), not yet seen in a client.
- **An activation whose standing group members cannot be used gets the members that can** (2026-12-02, production
  reports 260, 507, 509 and 661, "Rowsdower at Stake" 7000): an activation objective's TargetGroup can mix the unit
  the player uses with look-alikes that have no activation spell (Creature2 `spell4IdActivate00-03`). Objective 12751
  (TargetGroup 4015) has three captured Rowsdowers (32882, a neutral critter the client fights; 33411 and 45892, a
  Scientist mission's) and the quest's own 33385 (Spell4 35900, "Petting Rowsdower"), which stood nowhere, so the
  objective counted as covered and nobody ever completed it. When every member that stands lacks an activation spell
  and a member with one stands nowhere, the members with one are placed on the objective's markers by the usual
  rules (`usable`); nothing else changes (a version that filtered every objective's targets moved 17 existing
  spawns, among them the Skeech units of 5959 and 5960, and was not used). Six spawns: 33385 on markers 25415, 25416
  and 50240 (7000); Injured Radiant Guards 30616 and 30617 for "A Healing Hand" (6575), whose objective's `data` is
  the guards' activation spell 34519, a number that is also a captured creature's (a Vigilant Treasure Digger), so
  four guards had stood for a count of six; Shatterforce Data Cassette 44723 at 23230 for "Intel Never Dies" (5378, a
  collect whose kill targets drop the item too, so this one is a convenience). Where:
  `tools/designed_spawns/generate.py` (`usable`), `test/quest/designed_spawns_test.exs`. Status: derived (the
  client's activation spells and markers), not yet seen in a client.
- **A kill target with no marker stands at the holder the quest has the player open** (2026-11-30, production report
  167, "Maintaining One's Honor" 3166): the player frees Firewalker Jarrok (9799) from Mercenary Prison Cage 9885
  (a type 12 objective whose `data` is the cage) and then slays him; he has no capture and his objective has no map
  marker, so there was nothing to fight. He is placed at the cage's spawn (the tool's `freed_from_markers`). One quest
  uses the rule. Where: `tools/designed_spawns/generate.py`, `test/bezgelor_world/zone/deradune_quest_npcs_test.exs`.
  Status: designed (guess: no table says where he comes out).
- **An activation objective is topped up to its `count` on its own markers**
  (2026-10-17, the coverage audit's `target_too_few_spawns`): a used unit
  counts once until it respawns, so to have `count` distinct units alive the
  world needs `count` live spawns of the objective's creatures. The capture (and
  the rules above) may leave fewer than `count`; the tool places the missing
  ones on the objective's markers (`worldLocationsIdIndicator00-03`), spread on
  the same 3-to-12-unit ring, up to `count` in all (at most
  **`MAX_SPAWNS_PER_OBJECTIVE`** = 12; a longer count is covered by the 60 s
  respawn). Group members with no spawn yet go first, then members repeat in
  order. A top-up is allowed near a spawn of the same creature (the 1 m check
  still keeps the units apart); the 40 m spacing is for unrelated units. Only
  objectives with a marker are topped up; one without is listed under
  `unplaced` instead of guessing a position. Only the sweep's quests and worlds
  without an instance spawn file. Basis: the markers are where the
  client draws the objective. Status: designed. The audit's
  `target_too_few_spawns: activate` fell from 37 quests to 15 (the rest name no
  marker in a spawned world or are instances the top-up cannot reach).
  **The emptiest marker first** (2026-12-03, production report 829): with
  several markers, the top-up serves first the marker holding the fewest of the
  objective's units (captured or placed, within the marker's radius), then the
  others in the client's order. Before, the markers took top-ups in turn
  whatever stood on them: Risky Riches (7005, "Dig beneath Loose Rocks", 12793,
  count 8) has six captured rocks on three markers and none within 78 m of the
  middle one's centre (WorldLocation2 25432, radius 80); both top-ups went to
  the other two, and a player reported finding three rocks. The rule moves that one unit
  onto 25432's ring and changes no other designed spawn. Where:
  `tools/designed_spawns/generate.py` (`emptiest_first`),
  `test/quest/designed_spawns_test.exs`. Status: designed.
- **A kill objective in an area the capture never saw is topped up to its
  `count` too** (2026-10-21, test report 50): where no captured creature
  (NonPlayer) stands within 40 units of the edge of any of the objective's
  markers, nothing tells us retail's density, so the tool places the
  objective's targets on its markers until `count` of them (at most 12) stand
  there, counting the designed ones already on the markers. Elsewhere the
  capture's own spawns are retail's density and the objective is left alone (a
  kill target respawns and is fought, not used once). Skeech Incursion (5960):
  "Kill Skeech" (9027, count 7, 1000/7 per kill) had only the five Skeech that
  "Collect Eldan Access Key Fragments from Skeech" (5959, 9024) placed on the
  same three markers of Engineering Sublevel Theta, and a test found three of
  them; now seven. Seizing Control (5859, 8787: count 5, the remains of Eldan
  Constructs in Security Hub Sigma) had none in Sigma at all and gets five.
  Status: designed.
- **Creatures with no location of their own are listed unplaced, not guessed**
  (`unplaced` in `designed_spawns.json`, each entry one creature in one role
  with its reason; 25202, 56166 and 75865 appear in two roles, and 24982,
  30903, 50949 and 67944 have a designed spawn in another role or quest). It
  breaks down as: objectives that name no map marker in a spawned world (9799,
  30903, 54707, 57065, 67944); activation objectives needing a top-up with no
  marker either (18876, 25248, 25337); givers of quests with no followed-quest receiver location,
  not their own receiver and no objective marker (11285, 25088, 25202, 25811,
  41336, 53655, 53656, 53715, 53716, 53725, 53726, 53849, 53851, 56166, 75865);
  and receivers with no receiver location (13800, 24982, 25202, 26205, 31271,
  46666, 50949, 56166, 57071, 57078, 71301, 71302). Status: basis none.
- **Placed givers offer their quests**, so the tool repeats until nothing new
  is placed (a placed Safety Avatar offers "A Taste of Augmentation", whose
  receiver is placed in turn). Status: designed.
- **The Combat Training Room's creatures (M.A.C. 70966 and 70967,
  Holo-Assailants 70968, 70975, 71382 and 71386) are not placed in the open
  world**: they belong to the instance (see "Combat Training Room (#103)").
  The Dominion three had been missing from the list, and the tool put them
  around Bloodfire Village's quest giver 70963 (three units, for Support
  Training 10037 and 10073). Status: designed.
- **Two spawns of one creature at one spot are one too many** (2026-10-14,
  the Field Assignment Terminal report): at load `Zone.Creatures` drops a
  designed spawn that lands within 1 m of a spawn of the same creature the
  world makes (captured, or a designed one from the same run), and the later
  of two captures of the same creature and entity type within 5 cm
  (`BezgelorWorld.Zone.SpawnOverlap`), and logs each under `[Spawns]`;
  `test/semantics/spawn_overlap_test.exs` runs the same check over every world
  so the data stays clean. A top-up (above) is the one case a designed spawn
  may stand near a captured or designed spawn of the same creature: only the
  1 m rule applies to it, not the 40 m spacing. Basis: a designed position comes from a quest
  receiver location or map marker and is only good to a metre or so, while 156
  captured pairs 0.5 m apart exist and are separate units, and the four pairs
  at 0 m (tutorial worlds 3404 and 3460) are one unit captured twice
  (identical stats and spline). Radii are ours. Status: designed (1 m and 5 cm
  to tune if a legitimate pair is ever lost). The tool's own check only counts
  live spawns: an object spawn the zone never makes (the Fire Suppressor 30875
  is entity type 9) does not hold a designed one back.
- **No designed unit stands within a metre of any other unit, of whatever
  creature** (2026-10-17): the generator's 1 m rule used to see only the same
  creature, so units of different creatures could share a spot (69 designed
  pairs and 44 designed-on-captured in the committed file, e.g. quests
  7002/7003 in Alizar and 5959/5960 in Levian Bay). `place()` now refuses a
  position within a metre of any unit the world has, the captured live spawns
  of every creature and the designed units of every creature; the 40 m
  same-creature spacing is unchanged. A refusal moves the unit to another place
  on the ring of its own marker or location (`place_on`, one helper every rule
  uses), and a single-point placement offsets onto a small ring around its point
  once the point is taken, so no rule loses its unit to a taken spot. Each retry
  turns by the golden angle (137.5 degrees) from the place before (2026-10-21,
  test report 50: the next of 24 slots stood 2 units from the taken one, so
  two of 5960's Skeech Burrows stood side by side on each of two markers and
  read as one; now 10 and 15 units apart; 35 of 569 units moved). Basis: two
  units in one place is wrong for any pair; a designed position is only good to
  a metre. Status: designed. The file gains one top-up unit (activate 303 to
  304); no quest loses its last designed unit for an objective, and the
  coverage audit is unchanged (ok 746, blocked 53).
- **A unit whose capture has no ActivePropId is sent without a world
  placement** (the Illium Field Assignment Terminal, 44700, whose capture
  predates the column): we cannot know if it stands on a prop of the client's
  world. Basis: none; NexusForever does the same. Status: basis unknown, to
  check with a Dominion character at the Illium terminal.
- **Still blocked after this:** the audit's remaining quests and its 15 quest
  items. Almost none is for want of a spawn any more: the quest item and
  prerequisite gaps, the objectives that name no creature or have no map
  marker, and the handful of givers, receivers and targets left `unplaced`
  above. Status: designed values, tasks tracked in the coverage audit.
- **The Destiny's docking bay screens** (New Player Experience, Dominion; 2026-11-28, test reports
  bez-2mpm, bez-r6kx: "the TV above me here is blank"). The capture has no unit in the Dominion
  docking bay, whose PRP_DestinationScreen props are drawn dark (no unit drives them). Each of the
  eight such props of the bay's dressing (dressing 1, "Arkship_Dominion_Tutorial", of
  STR_Layout_DominionArkship_DockingBay_001: props 2701, 2702, 2704, 2999, 7634, 7635, 8323, 8324)
  gets a Creature2 74908 "Screen" ("NPEU - Screen - Flavor - State3"), created in State3 and bound to
  the prop (ActivePropId prop << 32 | 0x006cc0fc), as the Exile bay's captured wall screens are.
  Basis: the prop positions are the layout's records placed by its PROp record (the same method
  agrees with the Exile bay's twelve captured bindings); the two reported TVs stand 3 to 6 m
  (horizontally) from props 2704 and 8323. Guess: which unit retail put on each (the Dominion
  monitors 74909/74917 and their description consoles have no known place, and the door TV prop
  8190 belongs to another dressing). Where: `tools/research/npe/prop_bindings.py`
  (`designed_units` of `prop_bindings.json`), `BezgelorWorld.PropBindings.designed_spawns/1`.
  Status: designed, client check pending.
- **Deradune's Tanking teleporters stand on the map's pad** (2026-11-29, test report bez-r3f0: the
  lit teleporter of Support Training: Tanking drawn offset from the real one). The two designed
  spawns of Creature2 71103 (quests 10037 and 10069, at the quest marker) stand 0.55 m and 0.38 m from
  the map's PRP_Quest_Teleporter_000 props 0x6b3ab0 and 0x6b3ade, the model the unit is drawn with.
  The zone binds each to its prop (ActivePropId) and puts it at the prop's position and facing, as the
  captured Healing pads 71122 and Algoroc's 71123/71124 stand on theirs. The designed entries keep
  the marker position; the binding (`prop_bindings.json`, a `move_to` entry written by
  `tools/research/npe/prop_bindings.py`) moves the unit. Status: derived from the map, client check
  pending.
- **Docking bay destination texts** (New Player Experience; 2026-11-29, owner request after
  reports bez-0642, bez-xke6: "Read ... Description" did nothing visible). The consoles (Creature2
  74922 Northern Wilds, 74923 Everstar Grove; 74920 Levian Bay and 74921 Crimson Isle exist but are
  not placed) cast 52152, a plain Activate with a 1 s Reading bar, and no client text describes
  the destinations. When the read completes the player is sent the destination's text as a System
  chat line (`BezgelorWorld.Tutorial.activated/5`). The texts are designed (a guess, not retail):
  2 to 3 sentences each, built only from facts of the client's own quest text (Bon Voyage
  10528/10530 and its more-info answers, the Welcome quests 9112, 9113, 9126, 9127 offered at the
  landings), each cited in the entry's `sources`. Where: `apps/bezgelor_data/priv/data/
  designed_destination_texts.json` (one entry per destination: `id`, `creature_id`, `faction`,
  `destination`, `text`, `sources`); edit `text` there, plain text with no markup, and restart the
  world server. Status: designed, owner review pending.
- **A captured unit no player can reach is moved where it can be used** (2026-11-29, production reports 7 and 9,
  bez-in1x). The Ship Controls of "Last Resistance" (Creature2 39962, quest 5594, objective 8366 "Launch the
  Transport Ship", Crimson Isle 870) were captured 6 m above the Megatech Station dock, on the deck of a transport
  ship the world data does not have; their activation reaches 5 m, so the client never offered the click. They now
  stand on the dock at the height two reporting players stood (y -926.6), same x and z. The ship itself is still
  missing. Where: `apps/bezgelor_data/priv/data/designed_spawn_moves.json` (hand-written: the captured spawn by
  creature and position within 5 cm, where it goes, the basis), `DesignedSpawns.apply_moves/2`, applied in
  `Zone.Creatures.world_spawn_defs/1`. Status: designed (a guess at where the deck put them).
- **The same move for the ship controls of Camp Icefury** (2026-11-30, production report 22, bez-ujtb). In "More
  Important Than Revenge" (quest 3963, objective 5201, Northern Wilds 426) the two ship controls (Creature2 27196)
  were captured 6 m above the ground, inside the Dominion Icestalker Cruisers (20990, 20991) that the capture never
  saw. One of them now stands on the ground at the height the reporting player stood, 1.6 m away (y -700.2; the
  client terrain says -700.25). The other stood 6.3 m up at (4518.0, -694.9, -5164.1) and was left at first (nothing
  but the terrain said where the ground is there); on 2026-11-30 a client test on a test server found a control panel floating a few
  metres above the character's head and not clickable, which can only be this one, so it now stands at
  the terrain's height under it (y -701.125). The ships, and the fence door that should lower (16799, no captured
  spawn), are still missing. Rule for further moves (`floating_quest_interactables_test.exs`): a quest unit is moved only when the
  terrain and an independent source (where a player stood, a unit standing beside it, an objective marker that is
  not the unit's own position) agree within 1.5 m; a unit less than 4.5 m above the ground stays, since the
  client's 5 m reach still gets to it. Status: designed (a guess at where the ship put them).
- **Camp Icefury's Dominion ship stands in the camp** (2026-11-30, production reports 47, 53, 58, 59, 85, 89, 141,
  bez-ujtb). The objective says "Activate the ship controls inside one of the Dominion ships"; the client's tables
  name the ships (Creature2 20990 and 20991, "[PH] Icestalker Cruiser - Flavor - Q3963", models
  `PRP_Ship_Imperium_Transport_000/001`, display infos 24401/24402) but the captures never saw them and the area's map
  props have none, so they were server units. The first version stood one beside each of the two controls (13 m
  east); a client test on a test server (2026-11-30) found two ships crowding the screen and read the camp as a
  one-ship landing area. Now ONE ship, 20990 (the `_000` model), stands 20 m east of the midpoint between the two
  control panels (4544.4, -700.7, -5180.1), clear of both; 20991 is not placed. Basis: nothing states where the hull
  stood or how many ships there were (two creature rows, "one of the Dominion ships"), only that the controls were
  6 m above the ground "inside" a ship; one ship and 20 m are the project's reading and a guess.
  The ships stay when the controls are used; the player is carried off by the step's teleport (below), so nobody who
  uses the controls watches a launch. Where: `apps/bezgelor_data/priv/data/designed_scenery.json` (hand-written, the
  generator's entry shape, loaded with `designed_spawns.json` by `DesignedSpawns`). Status: designed, a guess to
  confirm in a client (position, facing and whether the hull hides the controls).
- **Camp Icefury's craft is a small Dominion fighter** (2026-11-30, client tests on build c8f6ce1570: the cruiser is
  "a HUGE model overtaking other level geometry"; on build d891a6b2d the replacement, creature 8398, "the ship's gone").
  Creature 8398's display (22376) points at `Art/Prop/Constructed/Ship/PRP_Ship_DominionDropShip_WhiteGray_000.m3`,
  and that file is not in the client's archive (its textures `PRP_Metal_DominionDropShip_*` are), so the client had
  nothing to draw; the same holds for 8589's display (`PRP_Ship_ImperiumTransportCrash_WhiteGold_000.m3`). The craft is
  now creature 50464, "Imperial Fighter - Wilderrun - 1 - Fort Vigilance Flavor" (display 27843, model
  `PRP_attackship_dominion_000.m3`, 2.1 MB against the cruiser's 7.1 MB; entity kind 10, scenery faction 219, flags
  49 like other flavor objects), which the captures place in Auroria (world 22) so a client does show it. The server
  cannot set a scale (it is sent as 1.0 and the client applies the creature's own, 1.0 here). Position unchanged
  (15 m east of the remaining panel). Which model retail used at the camp is not in the data (the Q3487 and Q3963
  rows are "[PH] Icestalker Cruiser", the huge transports). Status: guess; if it is still too big or shows wrong, the
  other models the archive has are `PRP_Ship_ExileFighter_000.m3` (creature 47590, 0.8) and
  `PRP_Ship_SmugglerCruiser_White_000.m3`, or no ship at all.
- **Captain Thokov no longer stands beside Deadeye Brightland** (2026-11-30, a later client test: arriving at Tremor
  Ridge by the Camp Icefury exit "there's a Captain Thokov in the camp now attacking me"). Quest 3770 "Finish Him!"
  has its kill objective (4869, Thokov 13147) marked in world 930 (the Skull's Eye, an instance the captures never
  saw), so the generator's rule put him "around the quest giver" in the town square, hostile (faction 797, level 8),
  6 m from Brightland and the exit's landing point. `tools/designed_spawns/generate.py` now keeps such a target
  apart (`KILL_APART`): Thokov stands at the Deadstar attack site north of the town (3847.5, -1013.9, -4605.2, where a
  Deceased Deadstar lies), 40 m from Brightland, so the exit's landing and the hand-in are in a quiet square. Status:
  guess (retail's Thokov was aboard his ship; where he stood here is not in the data).
- **Camp Icefury has one set of ship controls** (2026-11-30, a client test on a test server, build 799e2ec464: "please fix the
  duplicate ships and panels"). The capture holds two ship-control units (Creature2 27196, spawns 595 and 596, quest
  checklist indices 0 and 1, 36 m apart); the quest text says "inside one of the Dominion ships". The project reads the
  camp as a one-ship landing area, so the second unit (4530.8, -694.3, -5196.1) is retired
  (`designed_spawn_moves.json`, `"retire": true`, a new option of `DesignedSpawns.apply_moves/3`) and the one ship (20990)
  stands 15 m east of the remaining panel (4518.0, -701.1, -5164.1). Whether retail had two ships with a panel each is
  open: the evidence (two units, "one of") would allow it. Status: designed (the project's reading), not a capture.
- **The Camp Icefury ship controls take the player to Tremor Ridge** (2026-11-30, bez-ujtb). The controls' activate
  spell (32386, "Depart Northern Wilds - Yes/No CSI") has an Activate effect only, as the Celestion portal's, so using
  them completed 3963 and left the player in the Northern Wilds: no step teleport covered objective 5201 ("This also
  stops you leaving the Northern Wilds", report 89). The step now moves the player to WorldLocation2 12354 (Tremor
  Ridge, Algoroc, world 51 zone 23), the place named in the quest's own text, 0.2 m from the quest's receiver, Deadeye
  Brightland (16622). Where: `objective_teleports.json` (objective 5201). Status: derived (the destination), guess (that
  the player lands on the receiver).
- **The Coldburrow Xenobreeder** (2026-12-04). "Off with Her Head!" (3783, Northern Wilds) starts from Xenobreeder's
  Head (item 6954), which the Coldburrow Xenobreeder (Creature2 36884) drops (`quest_starter_drops.json`, from the
  archived Jabbithole item page). Neither the capture nor `tools/designed_spawns/generate.py` places her: the quest has
  no objective and no marker. She now stands at the back of Coldburrow Cavern (zone 597) at (5054.32, -713.39,
  -5770.76), 63 m past the deepest captured skeech and the cave's Xenobite Eggs; the x and z are those read for the
  quest from a walkthrough video of the zone's quests, the height is the cave floor there, and the position was played
  on a NexusForever-based server (she stood on the floor, could be fought, and her head started the quest). Level 6
  (Creature2 maxLevel) and a 60 s respawn, as the generator gives a kill target. Unlike a guessed kill stand-in beside a
  quest giver she does not hold her fire (`"stand_in": false`): she is in her own cave. Where: `designed_scenery.json`.
  Status: guess (the position; that she is in the cave is retail's, from her description and her eggs).

## Wounded quest units

- **A unit there to be healed stands wounded** (2026-12-04, production report 1008, `Zone.WoundedUnits`). A unit
  whose own activate spell (Creature2 `spell4IdActivate00-03`) needs its target below a share of its health (Spell4
  `targetBeginInnateRequirement` 1, Health; eval 8, "below N%": the Repair Bot's repair has 100, the Warrior
  finishers 25) spawns, respawns and returns from an evade at **half that share** of its maximum (100% -> 50%), and a
  heal never takes it above that, so it stays usable by the next player; the heal still credits the player who cast
  it (the activation counts when the spell executes). The client checks the requirement before it sends the cast and
  shows "Target requirements not met" (Spell4CastResult 0x62) itself; the server never sends that result. A Healing
  Hand (6575): the medkit 34519 needs each Injured Radiant Guard (30616, 30617, 30619, 30621) below 100% health, and
  the guards, which no capture saw, stood at full. A spawn with a captured health (stat 0) keeps it: the Illium and
  Wilderrun Radiant Legionnaires and Messhall Bouncers (40611, 40637, 41268, 48893) whose activate spells carry the same
  requirement were captured at the full health of the other units of their kind and level. The requirement comes from
  `Spell4Casting.json` (`extract_game_data.py --only Spell4Casting`); a data directory extracted before it has none, and
  the units stand at full health as before. Status: designed (the share; no capture shows how wounded retail made
  them), reference (the requirement, Spell4.tbl).

## The Dust Stalker (quest 4516, "Boss Xagg's Due")

The Exile quest "Boss Xagg's Due" (Galeras, level 14 to 18) sends the player
into the interior of Boss Xagg's ship: World 1138 (`Map/GalerasBanditBeachShip`,
WorldZone 950). The client tables give the quest, its objectives and their
markers inside the map (WorldLocation2 12400 the entry, 17584 where Boss Xagg
stands, 17585 the bridge controls), the four Creature2 rows and the entry panel's
place in Galeras; they give no link from the panel to the map, no spawn inside
it and no geometry. `apps/bezgelor_data/priv/data/instances/dust-stalker.json`
is the instance (kind micro), `BezgelorWorld.Scripts.DustStalker` its script.

- **Clicking "The Dust Stalker's Access Panel" (16670) takes the player into the
  ship; clicking the exit control panel (23758) takes the player out, to where
  they came in.** Basis: the panel is the only unit of the objective 7633's
  TargetGroup (7627) and has an activate spell (the instant 1817) but no
  InstancePortal row; the exit panel is the unit of the objective 7638 "Get out
  of the ship before it explodes", whose marker is the entry. A quest object
  with an activate spell that the instance data lists as an entrance or exit is
  a door that is clicked (`Zone.PortalPads.clickable_portal?/1`). Status:
  designed (the destination and the exit are read from the quest text).
- **Arriving counts as entering WorldZone 950.** Basis: the map has no zone file
  the server could work the zone out from, as with the Combat Training Room.
  Status: designed.
- **Boss Xagg (16707) stands at marker 17584, the bridge controls (16733) at
  17585, the exit panel 2.5 units beside the arrival.** Basis: the objectives'
  own markers; the exit panel's offset is a guess. No respawn inside the
  instance. Status: derived (Xagg, controls) / guess (exit panel).
- **Not modelled:** the ship's self-destruct countdown after the controls are
  used. Nothing in the client tables gives its length or its effect; the quest
  is completed by the three objectives alone. Status: not done.

## Combat Training Room (#103)

The four level 6 "Support Training" quests (Healing 10043/10072, Tanking
10070/10071) send the player through a teleporter at Tremor Ridge or
Glenview's Bulwark into World 3406 (`Map/CombatRolesTraining`), one room per
role. The map, its WorldZones (4819 Tanking, 4821 Healing), the teleporter
objects (Creature2 71123 Healing, 71124 Tanking; InstancePortal objects in the
world data, next to the M.A.C. quest givers 70962 and 71109) and the training
targets' Creature2 rows are in the client tables and the world database; the
room's contents and behaviour are not (retail ran them in server scripts).
`apps/bezgelor_data/priv/data/instances/combat-training-room.json` is the
instance (kind micro, F4), `BezgelorWorld.Scripts.CombatTrainingRoom` its
script.

- **The teleporters take the player straight in, with no game mode dialog,**
  into a micro instance of the group (or the player alone). Basis: the room
  has no difficulties; the portal rows are type 0 (which opens the dialog for
  dungeons), so the entrance says `"dialog": false`. Arrival is at the room's
  exit marker (WorldLocation2 50337 Healing, 50336 Tanking, from WorldZone
  `worldLocation2IdExit`), chosen by the teleporter used (`for_portal`). Where:
  `instances.ex` (`use_portal`, `located`), `BezgelorData.Instances.start/2`.
  Status: designed (the dialog and the group rule are guesses).
- **Group size 5, no lockout.** Basis: a micro instance's default. Status:
  designed.
- **Four rooms, two per faction.** WorldZones 4819 Tanking and 4821 Healing are
  the Exile rooms (teleporters 71124 and 71123, Algoroc); 4820 Tanking and 4822
  Healing are the Dominion rooms (teleporters 71103, instance portal 232, and
  71122, instance portal 233, in Deradune beside the givers 70963 and 71110;
  the objectives' markers 50568/50569 and 50255 and their QuestDirections lie
  in them). The rooms have the same layout, 688 units apart along z. The
  Dominion Tanking teleporter 71103 has no object spawn in the world database;
  a designed spawn stands at the QuestDirection locations of 10037 and 10069
  (`tools/designed_spawns/generate.py`). Status: designed; the missing teleporter
  is a gap in the captured data.
- **The teleporters, in and out, are walked into** (InstancePortal rows 230-233
  are type 0, 70970 has none: the client offers no click; see "Instanced maps",
  `Zone.PortalPads`). Status: derived.
- **Walk-in pad trigger radius: half its unit's hit radius, around the pad's centre.** Basis: no trigger
  volume is in the client data (the master plan, line 140: "Trigger volumes and navmesh files (neither
  exists in the client)"), so the only size the data gives is the unit's hit radius. The Combat Training
  teleporters (71103, 71122, 71123, 71124) and the room's way out (70970) have no model info; their display
  27559 (30081 for 70970) has hitRadius 2.0 and scale 1.0, so the hit radius is 2.0 and the radius 1.0. Stormtalon's
  Lair portals 23700 and 23701 have model info 3160 (hitRadius 1.0), so their radius is 0.5. One rule for every
  walk-in pad (`PortalPads.radius_of/1`, `Spell.Unit.hit_radius/1`), no margin added to the radius (the re-arm
  margin is separate, `Teleporters.rearm_margin/0`). A test report: the Combat Training pads fired at their
  perimeter, at the old radius 3.0 (the radius of the WorldLocation2 the pads stand on, taken as the trigger
  without evidence). The client's model bounds (PRP_Quest_Teleporter_000.m3) were not decoded, so the edge is
  not checked against the mesh. Where: `PortalPads` `@radius_fraction` (0.5). Status: derived (the hit radius
  from Creature2DisplayInfo) / designed (the half, one fraction for every walk-in pad).
- **Each room holds as many units of an objective's TargetGroup as the
  objective's count** (M.A.C. four, each Holo-Assailant colour three), which is
  what the coverage audit reads an activation count as (one unit per
  activation). The script credits a heal or taunt of any of them. Basis: none
  for retail (the retail scripts are server side); the extra units stand a few
  units from the first, in the objective's WorldLocation2. Status: designed,
  provenance guess on every unit.
- **The tanking dummies are Friendly To All (faction 219), whichever room they stand in.** The
  Holo-Assailants were given their colour's NPC faction (170 or 171), and each of those is Beloved to one
  player faction and hostile to the other (Faction2Relationship 685, 687, 770, 771: 166 -> 171 level 0,
  167 -> 171 level 10). So the Dominion Holo-Assailant 70968 (quests 10037 and 10069, both-faction quests that
  send Exile players to Deradune) could not be hit or taunted by an Exile, and the Algoroc ones 70975 and
  71386 not by a Dominion player. Friendly To All is neutral to both players, and a unit some quest asks the
  player to kill or use is fightable (`Faction.kill_target?/1`, the 2026-10-22 rule). The M.A.C. healing
  targets keep their factions (a heal needs a friendly target). Where: `instances/combat-training-room.json`
  (`faction1`/`faction2` of 70968, 70975, 71382, 71386), `BezgelorWorld.Faction.units_hostile?/2`. Status:
  designed (the dummy's faction is ours; the client's view is the data's).
- **The way out is the teleporter the player arrives on.** The room's own
  structure (`STR_Ship_ShipHand_CombatTraining_001`, its `.1.dgn`) carries the
  teleporter model `PRP_Quest_Teleporter_000.m3` (the display of 70970 and of the
  entrance teleporters), and the arrival is each room's WorldZone
  `worldLocation2IdExit` (50337, 50336, 50338, 50335, radius 3). Creature2 70970
  ("Teleporter to Combat Training Room", no portal row) is its trigger: it stands
  on the arrival point, shown as the invisible man (Creature2DisplayInfo 21780,
  as the housing exit pad), and the player uses it by stepping off and back on
  (it never fires for a player who arrives on it). Report 59 (2026-10-22): with
  70970 drawn 4 units to the side, each room showed a second teleporter "with no
  effect above it", oddly placed. Where: `instances/combat-training-room.json`
  (`exit_portal`, `exit-*` spawns). Status: derived (the place, the model in the
  map) / guess (70970 as the trigger, unseen); where the .dgn places the model
  was not decoded, a test report's "the middle one is where you arrive" places it.
- **M.A.C. (70967) stands 15 units from the Healing arrival, hurt to 25% of
  his health; healed to full (checked each second), everybody within 80 units
  gets the healing objectives (19143, 19174) and he is hurt again.** Basis: the
  objective says "heal M.A.C. to full health" 4 times; nothing says how often
  or how he is hurt. Healing a friendly creature is new (`Creatures.heal/3`,
  the Heal effect on a creature target). Where: `scripts/combat_training_room.ex`
  `Healing`. Status: designed.
- **Holo-Assailants (70975 blue, 71386 red; two of each, level 50 so that
  they outlast the player, passive and stationary) credit the taunt objectives
  (19170/19172, 19307/19308) on a player's first hit or threat, and forget
  their attackers 2.5 s later.** Basis: "Taunt blue Holo-Assailant" 3 times,
  "generate threat on red" 3 times; the credit on any threat (not only a
  Taunt) is a simplification. Positions are the objectives' markers
  (WorldLocation2 50571 and 50572) with two assailants a few units apart.
  Status: designed.
- **Arrival credits EnterZone** (4821 Healing, 4819 Tanking, by the sign of x)
  as well as ClientZoneChange does. Status: designed.
- **Not driven:** the headless day-one bot has no support actions, so it
  stops at these objectives; the quests are playable by hand.
- **The Support Training quests are those with an objective whose map marker
  lies in the map** (no list of quest ids), and arrival credits the WorldZone of
  the map's WorldLocation2 nearest to the player.

- **The Holo-Assailants never hit back** (`{:auto_attack, :self, false}`): a
  level 50 target killed level 8 players who hit it in the first headless
  scenario run. They keep the passive and stationary flags. Basis: none for
  retail (the scripts are server side); the quest asks only to taunt and draw
  attention. Where: `scripts/combat_training_room.ex` `Tanking`. Status: designed,
  client check (should they hurt a little?).
- **The headless bot's support actions** (test support only): the Tanking room
  is done by hitting the dummies until the objective moves (a hit is a taunt
  for the script); the Healing room only by classes whose slotted abilities
  have a Heal effect (Esper, Medic, Spellslinger at level 6). The bot steps onto
  the teleporters, the Dominion rooms' (WorldZones 4820, 4822) too, as a player
  must (it used ClientEntityInteract 0x24 before, which no client sends for them).


## Paths

- **Mission reward:** one fifth of the XP from the current path level to the
  next, at least 25 XP (GameFormula 378). "About five missions per path
  level", chosen so doing most of a zone's missions reaches path level 30
  around the level cap. Where: `path/missions.ex` `reward_xp/2`. Status:
  designed, to tune.
- **Episodes:** every mission of the player's faction in the current episode
  unlocks on arrival in its zone (live unlocked them by proximity or contact);
  the episode is the active path's whose `worldZoneId` is the player's zone or
  a parent. Where: `zone/player_paths.ex`. Status: designed.
- **Checklist missions** count each distinct unit once (one bit per unit
  guid), because some rows name one creature with count 5. Status: designed.
- **Mission progress** (Soldier kills / activations, Explorer checklists) is
  designed from the client's `GetNumCompleted` / `GetNumNeeded` /
  `GetMissionState`; NF has no path missions. Where: `path/missions.ex`.
  Status: designed.
- **Episode reward:** PathReward type 2 items on the last mission; type 1 is
  not understood and is not granted; titles are not granted (no title
  system). Where: `zone/player_paths.ex`. Status: designed.
- **Changing path leaves the old path's abilities in the client's book until
  relog** (no removal packet known). Status: designed gap.
- **Never-activated path age -365 days** in the path packets. Where:
  `bezgelor_protocol/path_packets.ex` `@never_activated_days`. Status: basis
  unknown.

### Path missions (Wave B: holdouts, scans, explorer, settler)

See `docs/research/2026-10-11-path-missions.md`. NF handles none of these
messages; everything below is ours.

- **Needed counts where the client computes them:** a DatacubeDiscovery needs
  the zone's Datacube type-0 rows that some Creature2 holds; flag types
  (Holdout, Door, Cartography, Experimentation) need 1. Basis: client
  `GetNumNeeded` for the rest. Where: `path/missions.ex` `needed_for/1`.
  Status: designed (datacube count to check in client).
- **Holdout attackers:** the Creature2 rows whose designer description is
  tagged `M<mission id>`; a wave is 3 + its index creatures, rising in
  difficulty, the boss in the last wave; the wave count is the event's
  PathSoldierEventWave rows. Where: `tools/tbl_extractor/path_mission_targets.py`,
  `path_mission_targets.json`. Status: derived (creatures), guess (sizes).
  They and the defend units fight at their own Creature2 level, never the
  beacon's (a scripted spawn otherwise takes its owner's): the beacon is a world
  object. Where: `scripts/path_holdout.ex` `own_level/2`. Status: derived
  (bez-450: Levian Bay's level 3-5 holdouts had level 9-10 attackers).
- **Holdout rules:** timed kinds (Timed, TimedDefend, WhackAMoleTimed,
  StopTheThievesTimed) are won by lasting maxEventTime; the others by killing
  every wave (next wave at maxTimeBetweenWaves or 3 s after a clear), failed
  at maxEventTime; Defend kinds fail when every defend unit died; all fail
  when every participant died or left 80 units; Soldiers within 60 units with
  the mission open join at the start, others by activating the beacon.
  WhackAMole, StopTheThieves and TowerDefense run as kill waves. Defaults
  10 s first wave and 30 s between waves when the row has 0. A non-timed
  holdout whose last wave has no attacker (11 of 97 holdouts have no creature
  tagged for any wave) is won when that wave is released and nothing earlier is
  alive; before, nothing could clear it and it failed at maxEventTime. Where:
  `path/holdout.ex`, `scripts/path_holdout.ex`. Status: designed.
- **Holdout result codes** PlayerPathSoldierResult FailTimeOut 1 ... Success 9
  and modes Inactive 0 ... Active 3 are read from the client's Lua enum
  registration (`0x67ac55`, `0x67b1ae`); Success = 9 is inferred from the
  register holding it. Status: derived (Success to confirm in client).
- **Scan targets:** creatures tagged `M<mission id>` that spawn in the
  episode's world, else creatures within 600 units of the mission place whose
  name holds the title's first capitalised word (then the summary's).
  Where: `path_mission_targets.py`. Status: derived / guess per mission
  (labelled in the JSON).
- **Scanning:** with the scanbot (a passive pet that follows) out, the
  player's target is scanned when it is a scan target within the profile's
  maxSeekDistance (30), taking scanTimeMS (3.2 s), then minCooldownTimeMs
  (5 s) cooldown; each unit once per player per session; Scan missions +20%
  per scan (five scans), checklist kinds one bit per scan; the scan buff
  (PathScientistCreatureInfo.spell4IdBuff00) is cast on the player. Live
  needed the path action key, whose message we don't know. Where:
  `path/scientist.ex`, `zone/path_hooks.ex`. Status: designed.
- **Experimentation** completes on the first attempt at the experiment unit
  (pattern rules unknown). Status: designed placeholder.
- **Explorer nodes:** reached within the place's radius + 10 units
  horizontally (+25 vertically), on the client's report or by moving there;
  nodes without a WorldLocation2 radius aren't counted (as the client's area
  cache). Where: `path/explorer.ex`. Status: designed.
- **Cartography:** completed on the client's report, or when the player has
  entered 75% of the episode zone's subzones (bits kept in the flags, which
  the client ignores for this type). Status: designed.
- **Scavenger hunts:** started by activating the start creature; ActivateCreature
  clues solved by activating a unit of the clue, CreatureDrop by killing one,
  Dig by searching within max(activeRadius, 20) of its minimap place. Status:
  designed.
- **Power maps:** one ClientPathExplorerPowerMapProgress = one orb (no server
  check of the orb). **Doors:** complete on activating or killing one of the
  door's targets or activating its surface entrance. Status: designed.
- **Settler resource nodes:** the "<item> - Common Settler Resource" creature
  at each hub's resource map places, or 6 in a 35-unit ring around each depot
  when it has none; one item per activation, back after 60 s; spawned once
  per zone when a Settler enters an episode with hubs. Where:
  `path/settler.ex`, `zone/path_hooks.ex`. Status: designed. Still the only
  source for the 16 hub resource items no world-data spawn drops (see Loot,
  "Settler hub resource drops"); redundant for the 11 the archive places.
- **Settler builds:** a tier's resource costs taken from the bags; it stands
  durationPerBundleMs (300 s when 0) per bundle, rebuilding adds a bundle up to
  maxBundleCount; its spell4IdDisplay is cast on players within 30 units of
  the depot when built and every 30 s while it stands; the build credits the
  builder's hub mission with contributionValue + perTierBonusContributionValue
  x tier and civil service tasks within 15 units of the depot. Improvements
  are zone memory (lost on restart). BuildResult 0 built, 1 refused. Status:
  designed.
- **Settler projects:** project resource creatures (6 per resource, 30-unit
  ring around the builder) give one stack each (up to maxStackCount) and cast
  the carry spell; turning in at the builder credits the mission with the
  stacks and the zone's project, built at `count` stacks. Status: designed.
- **Public safety:** a quest of the Sheriff row completing sets its bit.
  Status: designed (from the table).

### Soldier beacons and SWAT tools (2026-10-14)

See `docs/research/2026-10-14-soldier-beacons-swat.md`.

- **A Soldier mission's beacon starts it.** Using (ClientActivateUnit or
  ClientActivateUnitCast) the beacon of an Assassinate, Demolition, Rescue or
  SWAT mission (Creature2 `pathMissionIdSoldier`) that is open for the Soldier
  sets the mission's started flag (Unlocked to Started), saved and sent
  (ServerPathMissionUpdate), and the beacon speaks the mission's orders
  (ServerPathSoldierTriggerOrdersTextOnUnit, mission + beacon unit); using it
  again resends the state and the orders; a completed mission's beacon does
  nothing. Basis: the client offers the beacon's
  activation (ActivationPrompt_SoldierBeacon) only while the mission is known,
  not complete and not started (`0x140570810`, called from the unit activation
  builder `0x140479560`); so a beacon whose use changes nothing keeps its
  prompt. The orders message's client handler (`0x1406122b0`) accepts only a
  unit whose Creature2 `pathMissionIdSoldier` is the mission and has it say
  PathMission `localizedTextIdSoldierOrders`: a message made for the beacon at
  the start. SWAT missions have no waves (only holdouts, type 0, have
  PathSoldierEvent rows). Where: `zone/path_hooks.ex` `soldier_beacon/6`,
  `zone/player_paths.ex` `start_mission/3`. Status: derived (client); that
  retail sent nothing else at the start is a guess.
- **Nothing counts before the beacon.** Kills of a SWAT or Assassinate target
  and activations of Demolition/Rescue targets count only once the mission was
  started at its beacon (a mission without a beacon counts as before). Basis:
  the first version counted them and started the mission silently; the client
  then took the beacon's activation away (it offers it only for an unstarted
  mission), so a tester who killed a spiderbot first lost the beacon and its
  path marker (client test 2026-10-14). Where: `path/missions.ex`
  `awaits_beacon?/2`, used by `zone/player_paths.ex`. Status: designed.
- **No path log mid-session; tools leave the tracker first.** An admin
  mission reset (`!path mission reset`, the portal) saves the fresh state and
  only takes the mission's tool off the tracker; the client sees the reset at
  its next map entry. Tool removals go out before the mission update or path
  log that causes them (completion, path change, unlock). Basis: the client's
  ServerPathInitialise handler (`0x1404927d0`) deletes the old path object and
  its PathMission objects, which the tracker's tool button still held: the
  reset crashed the client (2026-10-14); the client has no message that
  un-starts a mission, and it clears its spell shortcuts itself on a world
  change (`0x1403ba4a0`, called from the world reset `0x1403b6de0`). Where:
  `zone/player_paths.ex` `reset_mission/2`, `sync_shortcuts/2`,
  `clear_shortcuts/1`. Status: derived (client).
- **A SWAT mission's tool spell:** the Spell4 tagged `M<mission>` in its
  designer description that no other tagged spell casts by proxy, skipping
  NOT USED/DEPRECATED/TEST rows; of several, a Path - Soldier spell
  (Spell4SpellTypes 43) described "base", then the lowest id (M3181: 58012
  "EMP-athizer", which proxies 58009, the EMP). Only SWAT missions use theirs;
  the spells tagged for the other types are effects. Where:
  `tools/tbl_extractor/path_mission_targets.py` (`soldier_missions`),
  `path/missions.ex` `tool_spell/1`. Status: derived (one candidate), guess
  (picked among several; 45 of 181 rows).
- **The tool goes on the path tracker while the mission is started and not
  complete:** ServerQuestSpellShortcut, reason 0, source the mission id (the
  client's PathMission GetSpell, `0x140680ec0`, looks up exactly that), on
  start, again at every world entry, removed on completion or path change; it
  is cast with ClientCastObjectiveAbility, allowed only while it is on the
  tracker. Basis: client handler and GetSpell; which message the tracker's
  TSMBar button sends is a guess (the quest tracker's TSQBar sends 0x009D).
  Where: `zone/player_paths.ex` `mission_shortcuts/1`, `sync_shortcuts/2`;
  `zone/instance.ex` `cast_objective_ability`. Status: derived / guess.
- **Settler fire pits: a Settler lights an exhausted pit** (2026-11-29, production report 8, bez-0v7c). The
  exhausted pits ("Generic Minfrastructure - Settler", Creature2 34127 Gray Rock and 27391 Brown Rock; 62 captured
  in worlds 51, 22, 1061 and 426) cast only Activate (Spell4 1817, "Setting Fire"), and the lit "Fire Pit - Cooking
  Fire" (27394) has no captured spawn, so retail swapped them server-side; the rest of Settler minfrastructure is not
  built. Designed (a guess at the retail rules): only a Settler (active path 1) lights a pit; the lit fire replaces it
  for 10 minutes, then the exhausted pit comes back; while it burns every living player within 10 m gets the client's
  own Settler's Campfire buff "Back in Action" (Spell4 32766, UnitPropertyModifier property 7 x1.03 for an hour)
  when it is lit and every 30 s. Where: `Scripts.SettlerFirePits` (`burn_ms/0`, `pulse_ms/0`, `reach/0`); logs
  `[FirePit]`. Status: designed (duration, reach, buff choice), derived (the units and the buff spell).
- **The Eldan Information Construct of Exo-Lab 71** (2026-12-04). The construct of the Everstar Grove's Exo-Lab 71
  (Creature2 25040, world 990) is named by no mission of the zone, so a scanbot never scanned it. A walkthrough video
  of the zone's Scientist missions shows the scan: the Caretaker reads the lab's progress report in the chat and
  achievements 5459 ("More Information Than You Require") and 5361 ("Information Construct", zone 1414), both type 12
  (scripted), are awarded. A new rule, lore targets (`Path.LoreScans`), lets the scanbot scan a unit no mission names:
  it is marked scannable with a chosen PathScientistCreatureInfo, scanned once per visit, and the unit's own scripts
  hear the scan (`on_activate(player, unit, :scan, ctx)`; map scripts do not, a scan is not a click). The info is
  762, that of "DIAGNOSTICS: Sentient Creations" (mission 3269, "Scan the Eldan Information Constructs", the
  Defile): the client data links none to this unit, and on a NexusForever-based server the client drew the scan icon
  over the construct with 762 and not with infos that have no mission or spell (389, 45, 150). The awards are in
  `Progress.ScriptedAwards.for_scan/2`. The report (`Scripts.EldanInformationConstruct`) is six NPCSay lines of "The
  Caretaker" to the scanning player, the client's texts 611453, 539525, 539527, 539528, 539529 and 539533, with their
  `$(self.visual=N)` gesture tags taken out (the client prints them as text in a chat line) and the gestures not
  played; the pauses are the gestures' lengths (4.667, 1.666, 2.5, 4 s; the first 2 s). Not done: the small green
  Caretaker hologram the video shows over the construct (the client data does not name its creature; Algoroc's
  Caretaker hologram, 23584, is visible only with that zone's objective 4853), and the constructs of the other
  Exo-Labs, each with a report of its own. Status: derived (the texts, the achievements, from the video and the
  client tables), designed (the scan info 762, scanned once per visit, the lines to the scanner only).
  The same construct in the Northern Wilds' Exo-Lab 729 (world 426, 2026-12-04) is a lore target too, with info 762: its
  report is the Stratospire's, 611453 then 460162-460165 (the texts next to the lab's welcome, in their order: no video
  shows it read), paced by their gestures (1.666, 4, 4.667, 2.5 s); the scan awards 5459 and 3363, the Stratospire's archive
  (type 12, zone 590). Status: derived (the texts, the archive), designed (the line order, the info).
- **Explorer Trailblazing flags** (2026-12-04). The red flags of Creature2 47945 ("PathExplorer Trailblazing - x5
  Stackable Runspeed Travel Buff", 1,161 captured spawns in worlds 22, 51, 990 and 1061) did nothing. A walkthrough
  video of the Everstar Grove's Explorer missions: only Explorers see or activate them; running through one gives
  "Explorer Trailblazing" for 10 s (+30% run speed, +15% mount speed, stacking to five, refreshing): Spell4 46279, two
  UnitPropertyModifier rows on the caster (properties 100 and 191). An Explorer (path 3) within 4 units of a flag casts
  46279 on themselves and the flag leaves their view (`Scripts.ExplorerTrailblazing`); a player of another path who
  enters one of those worlds has the flags taken out of view (`Scripts.ExplorerTrailblazingFlags`; the Creature2 row
  has no visibility prerequisite). Our choices: the 4-unit range; a taken flag stays gone while the player is in the
  zone (nothing is stored); the path is read when the player enters the world. Not done: the red arrows toward the
  next flag. Status: designed (range, how long a flag stays taken), derived (the creature, the buff).

## Travel and taxis

- **A teleport within the open world the player is in moves the player in place, behind a
  loading screen, without a world change:** ServerMovementControlRemove, a ServerEntityCommand
  for the player's own unit (state default, move defaults, the facing, the position, none
  blended), ServerLoadingScreen, ServerMovementControl. The player stays in its zone instance;
  the zone is told it arrived (`Zone.Instance.player_relocated/4`: an Eldan Teleporter pad it
  lands on starts disarmed), the other players get the same entity command, the destination is
  saved. Why: ServerChangeWorld (0x1403b6de0) tears down the world-bound state (the unit,
  Ability items, pets, action bar shortcuts) and needs a full map entry and ClientEnteredWorld;
  the Welcome window no longer depends on it (ServerPlayerCreate is sent at login only, below).
  ServerLoadingScreen (handler 0x14043e580) shows the
  loading screen for the current world, at least 1000 ms, without that teardown; NexusForever
  has the message and never sends it, and re-adds the player instead. That retail used it for
  in-world teleports is our reading of the client (nothing else would need it). Applies to
  Recall, `!teleport` in the same world, `!stuck`, the Holo-Crypt, the Eldan Teleporters, the
  taxi's teleport fallback and spell teleports. Where: `BezgelorProtocol.Teleport.in_world?/2`,
  `relocate/2`; `config :bezgelor_world, in_world_teleport: false` restores the full world
  change. Status: designed (client behaviour read from the binary; to confirm in the client).
- **After an in-world teleport the client's movement is ignored until it acknowledges the
  control, at most 5 s.** The client answers ServerMovementControl with 0x0635 carrying its
  ticket (its handler 0x14057a630, the message switch's case at 0x1403ec7c9; NexusForever names it
  Server0635 and ignores it); what it sent before was sent from where it stood, and put the player
  back on the Eldan Teleporter pad it had left, which fired a second time (test report 45, each
  step carried twice). Where: `Teleport.relocate/2` (`:relocating`), `relocate_hold_ms/0` (config
  `:relocate_hold_ms`), `Handler.EntityCommandHandler`, `Handler.MovementControlAckHandler`.
  Status: derived (the acknowledgement) / designed (the 5 s ceiling).
- **A mounted player, instanced worlds and other worlds keep the full world change**
  (ServerChangeWorld, the map entry, ClientEnteredWorld). Why: the mount is its own unit
  that the in-place move would leave behind; instance entry, exit and resets are built on the
  world entry; another world needs the map load. Where:
  `BezgelorProtocol.Teleport.in_world?/2`. Status: designed.
- **ServerPlayerCreate is sent once, at login; a world change's map entry leaves it out**
  (NexusForever sends it on every map entry). Why: the client fires `CharacterCreated` on every
  ServerPlayerCreate (0x1403b5f80), which opened the Welcome window after every world change,
  while retail showed it at login only (a recollection of retail play, not a capture). ServerChangeWorld (0x1403b6de0)
  clears only world-bound state (Ability items, location 4; combat pets; action bar shortcuts)
  and keeps what ServerPlayerCreate sets; the loading screen drops on ServerInstanceSettings
  (0x1403b67e0), and the Ability items come back by ServerItemAdd on every entry. Where:
  `BezgelorProtocol.MapEntry.add_to_map/5` (`player_create: false` from
  `BezgelorProtocol.Teleport`). Status: client rule (from the binary and a recollection of
  retail; to confirm in the client).
- **ServerQuestInit is sent once, at login; a world change's re-entry leaves it out**
  (NexusForever sends it on every map entry). Why: its handler (0x1405fb350) applies every quest
  again and the episodes are recomputed; FloatTextPanel.lua shows "Episode Unlocked" for each one
  that turns Active once its first QuestInit has run, so every world change toasted an episode.
  ServerChangeWorld does not touch the quest log. The quest spell shortcuts still go out at every
  entry (ServerChangeWorld resets the shortcuts). Where: `WorldEntryHandler` `quest_init/2`.
  Status: client rule (to confirm in the client).

- **Taxi flight:** the taxi flies the route's spline at
  **30 u/s** (from the "Generic Speeder - Settler Mini-Taxi - Exile - Speed
  30" creature's name; the tables have no speed). Server position updates once
  a second. Where: `taxi.ex` `@flight_speed`; config
  `taxi_flight_speed`; `bezgelor_protocol/taxi_flight.ex` `@tick_ms`. Status:
  designed (already configurable).
- **Taxi vehicle: Creature2 37280 for every flight (Halon Ring flights: 46580),
  a guess.** The player rides an EntityType 9 (Taxi) unit in its passenger seat
  (VehicleSeatType 1, seat 0) while the server flies the taxi along the hop
  splines. No client table links a TaxiNode or TaxiRoute to a creature; 37280
  is the one taxi creature whose internal name gives it to the whole world
  ("WORLD - Taxi - Taxi Mount - Speeder", CreationTypeEnum 9), and its
  UnitVehicle 335 has no pilot seat, one passenger seat and the taxi greeting
  and goodbye lines as takeoff and landing sounds. 46580 (Halon Ring) and
  48688 (Wilderrun) are the same creature in every field the client uses; 48688
  isn't used (Wilderrun is a zone of world 1061, the data is keyed by world).
  Settler taxis (TaxiNode flags 0x4) use the same vehicle, not the settler
  mini-taxi creatures. The UnitVehicle, display and faction come from the
  creature's own row. Where: `apps/bezgelor_data/priv/data/taxi_vehicles.json`,
  `BezgelorWorld.Taxi.vehicle/1`, `BezgelorWorld.Zone.TaxiVehicle`. Status:
  designed (guess).
- **The taxi passenger gets Spell4 72257 for the ride, removed at the landing**
  ("Taxi Sound Passenger Spell": a lasting Fluff effect whose visual plays the
  random taxi-ride line 8 s after it starts and stops it when it ends; its
  effect aims at the primary target, so the passenger casts it on itself). The
  link from the taxi to the spell is its name. Where: `taxi_vehicles.json`
  `passenger_spell4_id`, `Zone.Instance` `board_taxi_vehicle/3`. Status: designed
  (guess).
- **The taxi's takeoff, landing and exit, and the waits between them.** The
  taxi is created on the ground (StandState State0) and set to State1 once the
  passenger sits (the model's takeoff); as it comes down onto the destination
  pad it is set to State0 (its landing, timed to end at the touchdown: next
  entry), the passenger gets off **3.4 s** later (the model's
  AP_State1_State0 runs 3.33 s), the taxi is killed (its Default_Death, the
  exit) and destroyed **1.3 s** after that (Default_Death runs 1.23 s). The
  sequences and their lengths are the client's (Mount_Taxi.m3); sending them
  at these moments, the death as the exit and the ~70 ms margins are ours.
  Retail's splines mark the takeoff and the landing with Spline2Node eventId
  98 and 99, which the client's spline movement doesn't read; when those
  nodes are reached is not used. Where: `Zone.TaxiVehicle` `@landing_ms`,
  `@vanish_ms`; config `taxi_landing_ms`, `taxi_vanish_ms`. Status: designed
  (to check in the client).
- **The taxi takes off from the pad and lands on it: 2 s on the pad, then
  straight up and down at 5 u/s, a guess.** The taxi is created on the origin
  node's pad (its WorldLocation2, on the ground: a median 0.1 above the
  terrain), stays there **2 s** while its takeoff plays (the model's
  Default_Takeoff runs 2.0 s), then climbs straight up to the height of the
  first spline's start and across to it; at the end it goes across from the
  last spline's end to above the destination pad and straight down onto it.
  Both at **5 u/s** (no speed in the tables; the splines start and end a
  median 8.8 and 8.5 above the pads, so ~2 s, and Gallow -> Tremor Ridge's
  15.7 m drop takes about the landing's 3.3 s). The landing (StandState State0)
  is sent so that it ends as the taxi touches down (at once for a shorter
  descent), the passenger gets off when both are done. Legs (and the across
  part) shorter than **0.5** are left out. Between the hops of a multi-stop
  route a straight path at the flight speed joins one spline's end to the
  next one's start (a median 3.6 apart): the taxi flies through the stop.
  Retail's climb and drop are from a video of the live game; their speed and
  the hold are ours. Where: `bezgelor_protocol/taxi_flight.ex` `@takeoff_ms`,
  `@vertical_speed`, `@min_leg`, `legs/2`; config `taxi_takeoff_ms`,
  `taxi_vertical_speed`; `Zone.TaxiVehicle.landing_waits/1`. Status: designed
  (guess; to check in the client).
- **Boarding a taxi dismounts a mounted player** (the purchase is no longer
  refused as if the player were dead). Where: `handler/taxi_handler.ex`
  `check_free/1`, `Zone.Instance` `board_taxi_vehicle/3`. Status: designed.
- **A player who arrives mid-flight sees the taxi where it was last reported,
  until its next leg starts** (the SetPositionSpline or SetPositionPath of the
  current leg isn't repeated for newcomers). Where: `Zone.TaxiVehicle.introduce/1`. Status:
  designed.
- **Taxi fallbacks:** `config :bezgelor_world, taxi_flight: :spline` flies the
  player's own unit along the splines (the flight before the taxi vehicle);
  `:teleport` teleports to the node at once after charging. Default
  `:vehicle`. Where: `handler/taxi_handler.ex`. Status: designed.
- **While flying** ClientEntityCommand is ignored and teleports refused; logout
  mid-flight lands the player at the destination (the taxi leaves the zone with
  it). Where: `bezgelor_protocol/taxi_flight.ex`. Status: designed.
- **Price: what the client shows**, not `TaxiRoute.price`. Where:
  `handler/taxi_handler.ex`. Status: designed.
- **Taxi vendor range: 30 units** (VendorTooFar). NF has the error code and no
  check. Where: `handler/taxi_handler.ex` `@vendor_range`. Status: designed.
- **Cross-world taxis refused.** Status: designed gap.
- **Rapid Transport:** the price (`monCostRapidTransport`) isn't charged (NF
  has the same TODO); a GCD-blocked cast is queued; facing uses the entry's
  quaternion (NF always yaw 0); the Teleport effect runs after ServerSpellGo.
  Where: `bezgelor_world/handler/rapid_transport_handler.ex`,
  `spell/caster.ex`. Status: NF deviation.
- **Teleport destination bound:** 512 x 128 / 2 units from the origin (NF's map
  grid). Where: `bezgelor_protocol/teleport.ex` `@map_radius`. Status:
  NF-default.
- **ClientZoneChange drives zone bookkeeping** (NF ignores it and reads map
  files): session WorldZone, trigger volumes, EnterZone. Not sent: the "New
  Zone" chat line and zone tutorial. Where: `handler/zone_change_handler.ex`.
  Status: designed.
- **Recall and the Stuck window's three buttons are handled** (`handler/services_handler.ex`, `recall.ex`; see "Services"). Status: designed.

## Travel: Eldan Teleporters and the Exo-Lab doors (#383)

Nothing in NF or the client tables moves a player through an Eldan Teleporter (retail did it on the server,
from a trigger beside the pad); `docs/research/2026-10-14-exo-lab-teleporters.md` has the evidence.
`BezgelorWorld.Teleporters`, `Zone.TeleporterHooks`, `apps/bezgelor_data/priv/data/eldan_teleporters.json`
(`tools/teleporters/generate.py`).

- **A pad is a trigger sphere that fires on stepping into it; no click, no activate spell.** The pads have none
  (Creature2 23442, 39007, 49392: no `spell4IdActivate`), the quests say "step onto the teleporter", and the patch
  notes widened "the trigger volume size for teleporters". Where: `Teleporters.step/3`,
  `Zone.TeleporterHooks.moved/3`. Status: designed, to tune (client test: does stepping on it carry you, and
  does anything need a click?).
- **Trigger radius 4.0 units** (3D distance, so a pad does not fire for a player 190 units above it in the
  hillside). A pad is a few metres across; the retail volume is unknown. Where: `Teleporters` `@default_radius`;
  config `:bezgelor_world, :teleporter_radius`. Status: designed, to tune.
- **Re-arm 2.0 units beyond the radius**, and a player first seen inside a pad (arrival, login) does not fire it:
  a door's two ends are each the other's destination, so a player who arrives on the pad must not be sent
  back. Walking off by radius + margin arms it. Where: `Teleporters` `@default_rearm_margin`; config
  `:teleporter_rearm_margin`. Status: designed.
- **A door whose map marker is more than 6 units from its trigger has a second trigger on the marker** (2026-11-30,
  production report 136, Exo-Lab 78): the outside end of a quest-direction door is the invisible unit within 30 units
  of the quest's marker, and the unit can stand across the pad from the marker (Exo-Lab 78 14 units, Exo-Lab 79 17,
  A37's Security Station 26 and Information Station 20, A37's way out 29; the player in report 136 stood 1.3 units
  from the marker and nothing happened). The quest and the map send the player to the marker, so the marker is a
  trigger too (id `<door>@marker`, same destination, same arming rule); the pairs themselves are unchanged. Where:
  `Teleporters.marker_triggers/0`, `test/teleporters_test.exs`. Status: designed.
- **Arrival on top of the destination pad**, facing as its marker or unit (WorldLocation2 facing, or the captured
  unit's rotation). A captured pad unit stands at the foot of its pad: where an end's map marker stands on its pad
  (within 2 units sideways: 10 ends, the Exo-Lab A37 hall, the Elder Vault's three pads, the Arboretum, Sim Core
  N-12 and Grimvault's two contamination rooms), the marker is 3.9 to 4.7
  units above the unit, and landing on the unit put the player under the Elder Vault's pad (test report 45). So a
  player lands on that marker. Where the unit stands more than 6 units sideways from the end's marker (5 ends: the
  doors of Exo-Lab 78 and 79, of A37's Information Station and Security Station, and A37's inner pad, 14 to 29 units
  off), the unit is not under the marker's pad, and the player lands on the marker too: landing above A37's inner
  unit, 29 units from its marker, put players inside the wall at the end of the hall, and they fell through the
  world (production reports 347 and 537, "Meet Me Inside"). The marker carries the reverse's second trigger
  (`Teleporters.marker_triggers/0`, the same 6-unit gap), so the arrival is disarmed there as on any pad. At any
  other captured pad unit (the six Malgrave and Ellevar pads, which have no marker) the player lands 4.66 units above
  it, the median height of a marker above its unit (the client drops the player onto what is below); at an end that
  is a marker, on it. The trigger stays at the unit (the band of 8 units holds a player on the pad's top). Retail's
  arrival spot is unknown. Where: the `to` end's `arrival`, `tools/teleporters/generate.py` (`ON_PAD`,
  `MARKER_GAP`, the median), `Teleporters` `location/1`. Status: derived (marker) / designed (the median height, the
  6-unit gap).
- **The pad's effects: Spell4 29073 on stepping on, 29569 on landing, the teleport 500 ms after the first.** 29073
  "Exo-Lab - Teleport Out - Fluff Spell" and 29569 "Exo-Lab - Teleport In - Fluff Spell" are the Eldan Teleporter's
  visuals (Spell4Visual groups 4185 and 4358: `Art\FX\Model\Props\Teleporter_Eldan\Teleporter_Eldan_SkinFX_GRN`,
  `..._GeoEmit_GRN`, `..._ReEntry_GRN`, sounds 41025 and 41024; 29073 also sets MoveSpeedMultiplier and
  MountSpeedMultiplier to 0 for 1650 ms). The client's scripted teleports use the pair: 43116 "Return to Entrance?"
  (Grimvault) proxies 29073 and teleports 500 ms later; the Datascape's Fire Room teleports (75962, 75963) proxy both
  around their Teleport effect. That a pad cast them is our reading (the pads have no activate spell). The loading
  screen of an in-world teleport stays. Where: `Teleporters.depart_spell/0`, `arrive_spell/0`, `carry_delay_ms/0`
  (config `:teleporter_depart_spell`, `:teleporter_arrive_spell`, `:teleporter_carry_delay_ms`),
  `Zone.TeleporterHooks`. Status: derived (spells, delay) / designed (their use by the pads).
- **No combat check.** Retail may have refused a teleporter in combat; nothing says so. Status: designed gap.
- **Feature switch:** `config :bezgelor_world, :teleporters, false` turns every pad off. Status: designed.
- **The pairs: three rules, each record says its own provenance** (`docs/design/provenance.md`).
  (1) `quest_direction`, derived: the client's QuestDirection lists a door (WorldLocation2) after the
  entries of the zone it leads into, and that zone's WorldZone exit marker is the pad inside; used for the
  directions of teleporter quests and of lab zones (Exo-Lab, Exo-Site, or a name with the word Lab, such as
  Primal Kinesis Lab 9 of "The Megadroids"). (2) `paired_spawns`, guess: two captured pad units whose
  descriptions differ in one word (Outside / Inside, Entrance / Exit, Top / Bottom, Upper / Lower), one spawn each.
  (3) `twin_spawns`, guess: one pad unit captured twice, one above the other. Consoles, panels and
  doors are never pads. Where: `tools/teleporters/generate.py`. Status: derived / guess.
- **Hand-written pads (`rule` designed), kept by the generator; the Star-Comm Station surface pad into The Elder
  Vault, one way** (2026-12-01, player reports on "Enter the Station" 5868 and "Lost in the Fog" 5865 after 1.1.0).
  The surface pad (captured unit Creature2 47103 under WorldLocation2 19317/19318, Levian Bay world 1387) is the
  client's way into the vault: QuestDirection 151 (5868's completion) lists The Elder Vault and then 19318, and
  fourteen more directions end with 19317/19318 as the way from anywhere else. None of the three rules pairs it,
  because The Elder Vault (zone 1309) is a child zone of Star-Comm Station (1306). The objective move of 1.1.0
  (9206, below) fires once, when the step completes, so a player who did the step on 1.0, or who left the vault,
  could not get back in. The pad (`wl19318-wl20473:in`) carries anyone onto the hub pad's marker (20473), the
  arrival of the Surfskitter Cave door and of the 9206 move. It has no reverse (`one_way` says why): the hub pad
  is already the cave door's inner end, and which outside pad it led back to in retail is not in the data. The
  9206 move stays: it fires at the edge of the step's 15 m area, before the player reaches the pad's sphere. A
  movement update that completes the step and reaches the pad together moves the player once: an objective move
  disarms the pads the player stands in, as an arrival does (`Zone.Instance` `carry_to`).
  Where: `eldan_teleporters.json`, `tools/teleporters/generate.py`, `test/bezgelor_world/zone/enter_the_station_test.exs`.
  Status: derived (the door, the arrival) / designed (one way).
- **A pad end is moved to the captured pad unit within 30 units** (the invisible unit "Generic Invisible Creature -
  Simple", Creature2 21956, or a unit described as a teleporter), because the retail captures put those
  at each Exo-Lab door and a map marker can be 15 units off the pad. Two ends closer than 12 units are not a door;
  worlds outside the open world (instance maps) are left out; a hop between two zones of one lab needs a quest
  that names a teleporter and a pad unit within 30 of the door. Where: `tools/teleporters/generate.py`
  (`SNAP_RANGE`, `MIN_SEPARATION`). Status: designed.
- **"Using the Eldan Teleporter" is done on the far side of the door.** An EnterArea objective placed by its
  QuestDirection (#342: the first entry) at a door marker is moved to the pad inside (`from_marker` -> `to_marker` of
  the pair), so "Enter Exo-Lab 78" (5758, objective 8609) completes by going through the door, not by standing
  near it. The retail trigger volume (`TriggerVolume2`, server data) is not available; the pad inside stands in.
  Where: `Teleporters.beyond/1`, `Quest.Info.put_direction/2`. Status: designed.
- **The day-one harness walks through a door** when a pad lies on the way and the target is on the floor of its
  other end (50 units or more below the pad, within 60 of the other end's height, within 500 sideways), a pad at most
  once per journey. Where: `test/support/day_one/knowledge.ex` `door/4`. Status: designed (test tooling).
- **The Bio-Mech Complex door (quest 6878) is the pad pair of its EnterZone step.** "Enter the Recombination
  Complex" (objective 12604, EnterZone 406) has its map marker 25080 on an "Ellevar Teleporter" pad (Creature2 32630,
  captured as an object) at the excavation, and zone 406's exit marker 25081 stands on another, 107 units below: an
  EnterZone step whose marker and whose zone's exit marker both stand on captured pads is taken through that door
  (rule `enter_zone_pads`, reports 650 and 651). Both ends are the markers; the trigger and the re-arming are the
  pads' (above). Where: `tools/teleporters/generate.py`. Status: designed.
- **Objective teleports: quest steps that move the player where nothing in the client data does** (2026-11-29,
  production reports 7, 9, 16 and 17; bez-8ta3). A "Use the Teleporter" step whose pad has no partner in
  `eldan_teleporters.json`, Ship Controls that launch a ship, a portal whose activate spell is Activate only: the
  retail server moved the player, and nothing in the client data says so. One table, keyed by an objective (the
  move happens when it completes for the player, whatever completed it) or by an exit unit (when the unit's
  activation succeeds, only while the entry's quest is in the log); each entry gives a WorldLocation2 or an
  explicit world, zone, position and yaw, and says how it was derived. The destination's zone is not part of the
  teleport, so the client's zone report credits EnterZone objectives on arrival. The first entries:
  "Enter the Station" 5868 / 9206 to the Elder Vault hub pad's arrival (the one the Surfskitter Cave door uses,
  zone 2599), "Lost in the Fog" 5865 / 9255 to the Surfskitter Cave pad (WorldLocation2 19336, zone 1311, the way
  to Greyshore the objective names; QuestDirection 12's last entry, 19317, is the way into the vault, and landing
  there sent players back in), "Last Resistance" 5594 / 8366 to Deradune (the client's "Teleport to Deradune from
  Skymap", Spell4 39106, WorldLocation2 20092), and the Portal to Celestion (Creature2 32269, quest 6844) to the
  spot in Greenbough Glen (world 51, zone 1558, 883.349 -908.834 -3116.26, yaw -3.0928) chosen by the project: the
  saved position of a test character placed there on a test server (the quest's receiver location 23560, Glenview's
  Bulwark, zone 1569, lay 158 m away in another zone; a designed value with no retail source, not a capture). The move is immediate, with no departure effect. Where:
  `apps/bezgelor_data/priv/data/objective_teleports.json`, `BezgelorWorld.ObjectiveTeleports`,
  `Zone.Instance` (`objective_teleports/4`, `exit_unit_activated/3`); logs `[Teleport]`. Status: derived
  (destinations from client data), designed (that these steps move the player, and when).
- **Objective teleports: the move waits for the client** (2026-12-03, retest r11 F9 and the test server's log): a
  teleport that lands inside a walk-in step's area completes the step on arrival; the step's move followed 30 ms
  later, while the client was still behind the first teleport's loading screen, and its position came back from the
  first arrival. A quest step's move now waits until 2000 ms after an in-world teleport and until the client has
  acknowledged the control given back (at most the 5000 ms hold), and while a world change is loading. 2000 ms is
  designed: the client's ServerLoadingScreen handler (0x14043e580) appears to start a 1000 ms task (not confirmed),
  and no client message says the in-world loading screen is gone. Where: `BezgelorProtocol.Teleport.wait_ms/1`,
  `relocate_settle_ms/0` (`config :bezgelor_world, :relocate_settle_ms`). Status: designed, not yet seen in a client.
- **Objective teleports: the whirlwind of Secrets of the Falkrin (5515)** (2026-11-30, production report 199): "Use the
  whirlwind to get to Mother Falkrin's nest" (8197) is credited at the tower marker (the whirlwind unit 25652 stands
  there and has no activate spell), and carries the player to the next step's marker, the nest (WorldLocation2
  19137, where Mother Falkrin stands, 100 m up). Provenance guess: the landing spot is the marker of the kill step.
  Where: `objective_teleports.json` (hand-written entry), `ObjectiveTeleports`. Status: designed.
- **Objective teleports: the way out of Levian Bay, "A Daring Escape" (5866)** (2026-12-02, production reports 344, 533
  and 567): "Use the Navigation Controls aboard the Exile Transport Ship" (8999) is credited by using the controls
  (Creature2 46980), whose activate spell, "Leave Levian Bay for Ellevar Confirmation" (Spell4 45616), is a yes/no
  with an Activate effect only, so the step completed and the player stayed in Levian Bay. The step now carries the
  player to the arrival of the client's "Teleport to Ellevar from Skymap" (Spell4 39105, WorldLocation2 24957, world
  22, zone 1901 in Western Ellevar, 2.6 m above the terrain), the pair of the Deradune spell "Last Resistance" uses;
  the quest is handed in to Artemis Zin (30240) at Lightreach Mission, 210 m away. Where: `objective_teleports.json`
  (hand-written entry), `ObjectiveTeleports`. Status: derived (the destination), designed (that the step moves the
  player). The gate before the ship (the object "Q5866 - Gate - Levian Bay - ACT III", 26859; reports 304 and 532)
  is not changed by this entry.
- **Transport ships: the capitals' ship terminals** (2026-12-03, a player report). Illium's Whitevale terminal
  (Creature2 67494) is an InstancePortal object whose InstancePortal row (165) is of type 1, so the client offers
  the click, but the row names no map and the unit's activate spells (Spell4 76133 and 76134) have an Activate
  effect only: nothing in the client data moves the player, and the click was refused with GenericError
  InstanceNotFound. One table, `transport_ships.json`, gives such a unit its place in the open world, a
  WorldLocation2 or an explicit world, zone, position and yaw, and says how it was found. 67494 lands on
  WorldLocation2 32543 (world 51, zone 1151, 1779.948 -998.343 -734.381), the arrival of the client's older spell
  for the same trip (Spell4 42153), and Thayd's 67490 on 37803 (world 51, zone 1099), the arrival of Spell4 45066.
  Provenance derived: that the later ship kept the older spell's arrival is an assumption, checked in a client on
  2026-12-03. No level gate. The other ships of the two spaceports follow the same way, each on a marker chosen
  among candidates in a client test: the arrival of an older transportation spell where the client has one (Farside
  36743 and 36742, Grimvault 44957 and 44999), the marker beside the return ship where one stands at the landing
  (Malgrave 40705 and 40707, Blighthaven 49902 and 49901, the Defile 49899 and 49900), a marker in the place a
  quest's text names (Wilderrun 21660 and 21659, Arcterra 49948 for both factions), and a guess for Northern
  Wastes (49748, 49747) and Crimson Badlands (53011, 53009); each entry's `basis` says which. Farside, Northern
  Wastes, Crimson Badlands and Arcterra have no captured units and no ship back, so their eight entries are held
  back (`held_back` in the file, which the server does not read) and those panels stay refused until the zones have
  a way back. The return ships are entries too: those of Malgrave, Grimvault, Blighthaven and the Defile arrive on
  a raised platform of Spaceport Alpha (WorldLocation2 49914) or, for Thayd, in Spaceport Horizon (49939, with
  Wilderrun's). Wilderrun's ship to Illium arrives on the north platform, which has no marker: -3575.2 -862.3
  -538.0, facing as computed from the two platforms that have one (the marker is 13.2 m from the platform's ship
  marker, 7.8 m below it, at the same angle to the ship's heading). The Star-Comm Basin transports (70678, 70681)
  have no entry and stay refused. Where: `BezgelorWorld.TransportShips`, `Instances.portal/1`
  (`direction: :travel`).
- **Objective teleports: the Transits to Palaver Point, "Walk Like a Pirate Day" (10588, 10593)** (2026-12-05, a
  tester's report: the transit was refused with unknown_destination). "Use the Transit to Palaver Point" (21450
  Exile, 21465 Dominion) is an EnterZone (6016, Palaver Point, world 3519 `Map\MordechaiReturns`). The transits
  (Creature2 75392 in Deadstar Ravine, 75404 in Owanee Basin) are instance portals whose InstancePortal row (262,
  type 1) names no world, and whose activate spell (87494, a yes/no) is Activate only, so nothing moved the player.
  Both are exit units for anyone now, landing on WorldLocation2 53094 (Palaver Point, zone 6016, yaw 149.6), 28 m
  from the marker of the next step (53096); the transits' own activate prerequisite (43950) decides who can use
  them. Provenance guess: no client row links the transit to 53094; it is the location the tester reported, and it
  has a facing, as an arrival does (53138 and 53139 are the zone's other faced locations). Tested in the client:
  the Exile transit lands in Palaver Point. Where: `objective_teleports.json` (hand-written entries),
  `ObjectiveTeleports.exit_unit/2`, `Instances.portal_or_exit_unit/1`. The step counts on arrival: world 3519 has
  no zone map and the client reports zone 0 there (retest r21 P3), so the destination's zone (6016) is the zone the
  player arrives in (`BezgelorProtocol.Teleport`, a world change into a world without a zone map). Status:
  designed. The way back (Creature2 75407 "Transit to Algoroc", 75406 "Transit to Deradune") and the units of
  Palaver Point (world 3519 has no spawns) are not part of this entry.
- **Objective teleports: the way back from Celestion to Everstar Grove** (2026-12-01, a player report after 1.1.0,
  world 51 zone 2447). The portal beside the Celestion arrival (Creature2 37049, the same model as the Portal to
  Celestion 32269) casts Spell4 44214, a yes/no whose effects are Activate and a RavelSignal for retail's script, so
  nothing moved the player. It is an exit unit now, with the gate of the way there (quest 6844 in the log, achieved
  or done: whoever can come back can go again, and nobody lands in Everstar Grove without a portal back). It lands
  on WorldLocation2 38678 (world 990, Everstar Passage, zone 2432, 666.234 -956.92 -3300.236, yaw -77.5 degrees from
  its facing), a marker no table uses, 19.2 m out from 32269 and facing 21.5 degrees off straight away from it: the
  mirror of WorldLocation2 24933 and 38008 in Celestion, 23.7 m out from 37049 and 21.7 degrees off, 5.9 m from the
  outbound portal's arrival. Provenance guess: a guess by symmetry with the outbound portal's arrival, not taken
  from retail; a retail recording of the trip would settle it. The plain fallback is the portal's own marker,
  WorldLocation2 24930. Where: `objective_teleports.json` (hand-written entry), `ObjectiveTeleports.exit_unit/2`.
  Status: withdrawn (2026-12-01): in a client test the client crashed
  soon after the move arrived in Everstar Grove. The landing spot loads (a relog there, and a teleport from Celestion
  to 13 m from it, both work); the trip differs from the working Portal to Celestion only in the ServerSpellGo
  of 44214 just before the world change, which lists a RavelSignal (signal 10785; the client's parser accepts the
  packet). Inferred, not confirmed. The entry's destination is null (a known gap), so the portal moves nobody again
  until a client test shows a move that does not crash.
- **Objective teleports: five doors, in and out** (2026-12-02, player reports after 1.1.0 from four
  accounts at levels 14 to 23: the door or ladder does nothing). Each entrance and its exit is an exit unit whose
  activate spell is Activate only. An entrance lands on the client's exit marker of the zone it leads into
  (WorldZone.worldLocation2IdExit), where the zone's own exit unit stands; the exit lands on the marker of the
  quest step at the entrance. The Poxbrew Enclave's Wishing Well ladder (Creature2 24936, quests 5616, 5618, 5619) to
  WorldLocation2 20403 and back by 34097 to 9306; the Malignant Burrow's mound (28137, 6331) to 21421 and back by
  28149 to 21433; the Hycrest Basement Door (25338, 3753) to 20465 and back by 25339 to 18850; Clugg's Panic Room
  (28154, 6315) to 21354 and back by 28158 to 21353; in Algoroc, the Deadrock Prison trap door (37378, "Underground"
  5387) to Professor McManus's Hideout, 29740, and back by the Escape Ladder 37578 to 29509. No quest gate on any of them: the ladder's own prerequisites
  (5616 in the log or done) decide who can use it, the others are plain doors, and an exit for anyone means nobody
  is kept inside. Provenance derived (the markers and units are the client's and the capture's; no table names
  the trip). Where: `objective_teleports.json` (hand-written entries), `ObjectiveTeleports.exit_unit/2`. Status:
  designed.
- **Spatial Anomaly (5684): finished on the ground** (2026-11-30, production reports 26, 114, 126, 182, bez-012g):
  the only step, "Follow the Spatial Anomaly and Try to Catch It" (8476), completes at a marker beside Researcher Zum
  (creature 25378, captured at y -864.3) 75 m above the terrain; no ramp, creature or anomaly in the client data
  leads there (the quest's own buffs, Spell4 51694 and 31091, have no caster). The first design lifted the player
  to that marker; a client test on a test server found no platform and no Zum to hand in to ("the client shows no
  floor"). Designed now, all on the ground: standing within 15 m of WorldLocation2 24644 (the Tier 1 discovery spot
  at the foot of the plateau, where the reporters stood) completes the step (`designed_quest_areas.json`,
  `"also": true`); Zum has a second spawn 3 m east of that spot, on the ground (`GROUND_RECEIVERS` in
  `tools/designed_spawns/generate.py`; the captured spawn stays); `/c tp next` goes to the ground spot
  (`travel_locations`), never to the marker in the air. No lift. Provenance guess. Where: `designed_quest_areas.json`,
  `designed_spawns.json`, `Quest.DesignedAreas`, `Quest.Info`, `TeleportShortcuts`. Status: designed.
- **Objective teleports, generated (2026-11-30, bez-8ta3).** `tools/objective_teleports/generate.py` reads every
  teleporter step (an objective whose text, creature links spelled out, says to use, take, enter, ride, launch, go
  through or activate a teleporter, transporter, portal, teleport pad or transport ship) and keeps the hand-written
  entries. A step is covered by an Eldan teleporter whose pad is within 30 units of the step's places (map markers
  and direction markers, not the direction's "anywhere else" entry), by a moving unit (a Teleport-type activate
  spell or an instance portal; for an EnterZone step a portal counts only into the zone's world) within 30 units,
  by its own unit, or by a hand entry. Since 2026-12-02 a moving unit must also move the player on that step: an
  instance portal counts only when the server knows where it leads (an exit, or a portal an instance's data lists;
  `Instances.portal/1`), and a unit counts only when a player on the step's quest, and no other, is shown it (a
  visibility prerequisite of QuestState conditions, as `Zone.VisibilityGates` applies it). Alpha Sanctum's Mysterious
  Portals (71609, 71610, shown only on "Alpha Sanctum Expedition" and leading nowhere the server knows) stood as the
  mover of the ten Drusera steps (quests 8869-8873, 9084-9090), the Truthbound Exo-Lab's portal 59861 (no
  destination) of "The Ascendant Champion" 8051, and the spaceport transport terminals (no destinations) of "Just
  the Beginning" 21196 and 21198; those thirteen steps are gaps now, and each gap's `unknown` names what stands there
  and why it moves nobody, including a portal the client shows on the quest that has no spawn (the Drusera
  instances' Mysterious Portals 50377/50402, 50431/50439, 50853/50854, 56258/56259, 56260/56261). Status: derived
  (from the client's prerequisites and the server's portal data). Uncovered steps get a generated entry (levels
  1-15 at first; every level since 2026-12-02):
  * "Revealing the Source" 6960 / 13949 ("Use the teleporter to return to Darkwhisper Enclave") to WorldLocation2
    26686, the map marker of the next objective, "Return to Darkwhisper Enclave" (rule `next_enter_zone`). Status:
    derived.
  * "Blinding Light" 6882 / 12812, the Exit Teleporter Panel (Creature2 33443) in the Recombination Chamber, to
    WorldLocation2 25084 in the complex's Level Two, where the next objective's direction ("Leave the Recombination
    Chamber") points from the chamber's zone onward (rule `next_direction`). Status: guess.
  * "The Sunken Temple" 6794 / 11518 ("Enter the Transporter in the Water Temple"): was unknown (the direction points
    at the transporter, WorldLocation2 24445, and the next objectives stay in the same zone at the same height).
    Covered since 2026-12-02 by an Eldan pad pair (Teleporters, rule `twin_quest_pads`, below).
  Skipped on purpose: the two arkship tutorials (worlds 1537, 1634; not offered at character creation) and "Pillar
  Hop" 9527 (Grimvault, its conLevel 1 a placeholder). Since 2026-12-02 the reading and the coverage test span
  every level, and `next_enter_zone` needs the next objective's marker in another world or more than 20 units from
  the step's first place: the 24 uncovered steps above level 15 (once pinned under `above_level_15`) are gaps
  (`to: null`), each a failure of the coverage test until something moves the player, among them "Psychic Rescue in Progress" 16355 and 16477, whose next marker lies 4-5 units from where
  the player already stands, in a zone that does not credit the EnterZone step. Where: `objective_teleports.json`,
  `objective_teleports_coverage_test.exs`. Status: as above.
- **Objective teleports: five more doors, in and out** (2026-12-02). Doors into interiors whose activate spells are
  Activate only, chosen by the shape of the five doors above: each entrance is an exit unit for anyone that lands on
  the client's exit marker of the zone it leads into (WorldZone.worldLocation2IdExit), beside that zone's own exit
  unit, and each exit lands on the marker of the quest step at the entrance (or, where no quest names the door, the
  marker the client's own pairing names). The Slave Den in the Toiling Fields (Creature2 27568, "Breaker of Bonds"
  6188) to WorldLocation2 21293 and back by 28160 to 20987, the marker of 9405 "Investigate the slave den"; the Whitevale Geyser into Flurry's
  Pass (24927, an Explorer door: PathExplorerDoorEntrance 44 pairs it with the inside geyser 24928, PathExplorerDoor
  26's inside zone 1266) to 20737 and back by 24928 to 18684, the entrance row's surface marker; the Spider Burrow into
  Shadow Queen's Den (47690, 8842 and 8853) to 38399 and back by 47691 to 15889's marker 38412; the Thayd lever to
  the Exile War Room, the Secret Ops Center (62142, "Teleport to Exile War Room", Spell4 71917) to 45985 and back by
  62159 ("Teleport FROM Exile War Room", 71918) to 46290, the Pilgrim's Promenade entry of the directions into the
  War Room; and the Dusty Vending Machine of "Painting a Picture" 5373 (22832, "Micro Entrance") into Viscera
  Enclave, 20732, and back by the Enclave Exit 22833 to 7981's marker 16478. Each unit has one spawn, and none is
  housing content. No quest gate. Not adopted: the Fist of Azrion and Widowmaker entry consoles (38466, 46791) do
  not pair with the Department YYZ and 5150 exit consoles (38481, 46797): those lead to the departments' entry
  consoles inside the ships (38482, 46796), and the ships' main decks (WorldZone 2081, 2309) have no captured spawns
  at all, so an entrance would land players in an empty ship with no way out. Provenance derived (markers, units and
  pairings are the client's and the capture's; no table names the trip). Where: `objective_teleports.json`
  (hand-written entries), `ObjectiveTeleports.exit_unit/2`, `Zone.QuestDoorsTest`. Status: designed.
- **Objective teleports: the Abandoned Protostar Tunnel into Prosperity Caverns** (2026-12-03). The same shape as
  the doors above, for "Undermining Operation" 8785 in Ellevar (a player report after 1.1.1: the tunnel did
  nothing). The tunnel (Creature2 47912, "Explorer Door (Alternate)", Activate only) lands on the client's exit
  marker of WorldZone 2519 (WorldLocation2 37695), where the caverns' "Tunnel" (45987) and the quest's giver and
  receiver (45745) stand; the way back, 45987, lands on 47590, the quest's marker 0.7 m from the tunnel and the
  entry its directions give for anywhere outside the caverns. No PathExplorerDoorEntrance row names the alternate
  door, so the `explorer_door` rule does not reach it. 45987 has no activate spell but an activation prompt, so the
  client presses it with ClientActivateUnit; exit units now move the player on that press too, for a unit with no
  activate spell only (a unit with one moves the player on its cast, never twice). No quest gate. Provenance
  derived. Where: `objective_teleports.json` (hand-written entries), `Zone.Instance` (`plain_exit_unit/3`),
  `Zone.ProsperityCavernsTunnelTest`. Status: designed.
- **The capital ships to Whitevale** (2026-12-04, replaces the exit units of 2026-12-03). Illium's ship (Creature2
  67494) and Thayd's (67490) are entries of `transport_ships.json` (see "Transport ships"): WorldLocation2 32543 and
  37803, the arrivals of the client's older spells for the same trips. The 1.1.2 `objective_teleports.json` entries,
  which landed both ships in Prosperity Junction, are removed. Provenance derived. Where: `transport_ships.json`,
  `Zone.WhitevaleShipsTest`. Status: designed.
- **Objective teleports: the Ikthian Expressway's teleporter home** (2026-12-02). "Use the Teleporter to return to
  Nightwatch Enclave" (8003 / 14597) and "... to Mimicry Junction" (8080 / 14599), both credited by walking into
  the teleporter's area (EnterArea 4798 at WorldLocation2 32270; the teleporter, Creature2 40279, has no activate
  spell and no capture), land on the marker of the quest's last step, "Return to Nightwatch Enclave" (32273) or
  "Return to Mimicry Junction" (32272), and arriving credits it: the generator's `next_enter_zone` reading, for a
  next step that is an EnterArea rather than an EnterZone. Provenance derived. Where: `objective_teleports.json`
  (hand-written entries). Status: designed.
- **Teleporter steps closed from client markers and portal units** (2026-12-04). Ten of the steps listed as open
  below have a mover now. None of them has been tried in a client, and none of the places they lead has a captured
  creature or object, so the quest's next step cannot be done there.
  * Pad pairs, rule `way_out_direction` of `tools/teleporters/generate.py`: "Glimmers of Life" 7856 / 14210 and
    "Measuring Life" 7857 / 14381 (WorldLocation2 32430 and 32457, 32435 and 32462, in world 1421; the lower ends stand
    2 to 3 units above the terrain, the upper ends 213 units above it) and "Infiltrator's" and "Intruder's Demise"
    7438 / 13526, 7440 / 13533 (28467 and 28465, world 2997). The step's marker is one pad; the other is the marker a
    direction lists first for the zone the step leads into, for a target outside that zone. Every pair works both ways.
    Provenance guess: no table names the destination.
  * The Drusera micro instances of levels 22, 28 and 34 (quests 8869, 8870, 8872, 8873, 9084, 9085): the client's
    portals (50377 and 50402, 50431 and 50439, 50853 and 50854) stand where each quest's direction points in Thayd and
    Illium, and take the player into worlds 2173, 2189 and 2352 at the exit location of the zone the quest sends them
    into (WorldLocation2 38712, 38927, 39878; `instances/drusera-micro-instances.json`). That the portal arrives on the
    zone's exit location is the reading the Combat Training Room uses; provenance derived. No exit unit is placed: the
    way out is `/c leave`.
  Where: `eldan_teleporters.json`, `instances/`, `designed_spawns.json`. Status: designed.
- **Objective teleports: the steps still without a mover** (2026-12-02, before the entry above). A gap (`to: null`) fails the coverage test
  now; it is not listed as known, and the test prints each gap with the `unknown` reason the file gives. A way in
  without a way back is not written. Closed on 2026-12-02: Psychic Rescue in Progress (9063, 9122), "Solid Gold
  Gangster" 8173, "The Sunken Temple" 6794 (below) and The Megadroids (7768 / 14382, an Eldan pad pair into Primal
  Kinesis Lab 9's entry hall). Besides the thirteen steps whose claimed mover moves nobody (above: the Drusera steps,
  8051, 21196 and 21198), the 13 still open, and what would close each (units to capture in a client):
  * no captured units in the step's world, so neither a unit to key a move on nor a way back: Deadman's Landing
    (6273 / 9621, 6483 / 10025; Halon Ring 1068: the High Stakes teleporter at WorldLocation2 21262 and where it
    lands); On Shaky Ground (6943 / 12646; world 1629: the Teleport Pad Console 33652, and whether the step moves the
    player at all); Infiltrator's and Intruder's Demise (7438 / 13526, 7440 / 13533; world 2997: the Exo-Lab 22
    Teleport Pads 36209 and 36210 and the landing inside); Glimmers of Life and Measuring Life (7856 / 14210, 7857 /
    14381; Farside 1421: the landings are known, the forest ends 32457 and 32462, but the pads back up and the
    step's targets are not captured); Expedition: The Starchaser (8793 / 15771, 8794 / 15773: the transport ships at
    Sovereign's Landing and Touchdown Site Bravo, and the expedition Space Station Venture, WorldZone 2411); The
    Arkship Heist (9501 / 18219, 9502 / 18220; world 3023: the Illium and Secret Ops Center teleporters 62122 and
    62121, the arrival and the way back);
  * a captured world but no unit and no landing: Occasionally, Power Uncorrupts (9068 / 16347: the Harmonious Portal
    59643, where it lands on the Keeper's Sanctuary 76 m up, and the "way down" of the next step); Scorched Wings
    (9229 / 18150: the Nursery Tower teleporter, its landing in Scorchwing's Landing 77 m up, and the way back).
  Status: open.
- **Objective teleports: one exit unit, an entry per quest; Psychic Rescue in Progress** (2026-12-02). An exit unit
  has one entry per quest now (`ObjectiveTeleports` keys them by unit and quest): the entry of a quest in the
  player's log wins, else the unit's entry for anyone (`quest` null); the generator refuses two entries for one unit
  and quest, and claims a step's own unit only when the unit's entry serves the step's quest. "Psychic Rescue in
  Progress" (Grimvault, Dominion 9063, Exile 9122) needed it: one Psionic Portal (Creature2 52961, Spell4 1817,
  Activate only) leads out of the Mind of the Globellum for both, each back to its own side. **The way in** is keyed
  on each faction's Psionic Portal Dynamo (60192 for 9063, 60193 for 9122; Spell4 56247 'Open Portal', a yes/no,
  Activate only): the portal the dynamo opens stands at the next step's marker (41667, 42126; 3.9 and 5.3 m from the
  dynamos) and is not captured, so the dynamo is the only unit there. One activation credits "Activate the dynamo"
  (16355, 16477) and moves the player, only while that quest is in the log, to WorldLocation2 41631: the first marker
  the way out's direction points at inside the Mind (zone 2890), where a captured exit portal stands. The Mind lies
  320 m under the Hollow Trail, so the terrain map cannot show it; 41631 is a zone-2890 marker, and the server takes
  the player into the zone from it (`BezgelorProtocol.WorldZone.interior_at/3`), which credits the EnterZone step
  (16364, 16478). Not chosen: the zone's exit marker (WorldZone 2890 worldLocation2IdExit 42117), which is tagged zone
  2889 (only the client's own zone report would credit the step there) and stands 29 m from the Absolute Terror (D5).
  **The way out**: the portal (all three spawns inside) lands a player on 9063 on its last step's marker 41667 and a
  player on 9122 on 42126, beside the faction's dynamo, and arriving credits the step (16623, 16579; EnterArea 7021);
  anyone else (a player who dropped the quest inside) lands on 41667, the place both quests' last steps point to from
  Blighthaven (their QuestDirection entry for zone 2227), so nobody is kept inside. Provenance derived (the units,
  spells, markers and directions are the client's and the capture's; no table names either trip). Where:
  `objective_teleports.json` (five hand-written entries), `ObjectiveTeleports.exit_unit/3`, `Zone.QuestPortalsTest`.
  Status: designed; not yet tried in a client.
- **Objective teleports: Solid Gold Gangster's transport ship to Lady Lugwrench and back** (2026-12-02). Both
  landings are the client's own spells. "Take the transport ship in the Lugwrench Loading Bay to Lady Lugwrench in
  orbit" (8173 / 15134) is credited by walking into the loading bay (EnterArea 5058 at WorldLocation2 34159) and now
  moves the player to WorldLocation2 34086 in the ship's Main Corridor, where Spell4 42795 'To the Alternator's Ship'
  lands (the activate spell of 'Enter the Transport Ship' 42432, which has no capture and no marker to stand on).
  The way back, "Enter the Transport Ship to leave Lady Lugwrench" (15323), is the unit's own: 'Enter the Transport
  Ship' 42433 has a designed spawn at WorldLocation2 34087 (below, Designed spawns), 7.2 m from that landing, and
  its Spell4 42796 teleports to WorldLocation2 34085 at the loading bay, 5.9 m from 15134's marker. Open: nothing
  else of the quest is captured or placed aboard (The Alternator 42437, the Propaganda Control Station 42439) or at
  the bay (its giver and receiver; Murkmire has no captures), so the quest cannot yet be finished; the teleporter
  steps no longer stop it. Provenance derived. Where: `objective_teleports.json` (a hand-written entry),
  `designed_spawns.json`, `Zone.QuestPortalsTest`. Status: designed; not yet tried in a client.
- **Objective teleports: Explorer doors, one rule from the client's own pairs** (2026-12-02, generator rule
  `explorer_door`). The client's PathExplorerDoorEntrance table (53 rows) pairs a door's surface entrance
  (creature2IdSurface) with the unit inside it (creature2IdMicro), and names the inside zone (its PathExplorerDoor's
  worldZoneIdInsideMicro) and a surface marker (worldLocation2IdSurfaceRevealed). Their activate spells are
  Activate only, so nothing moved the player. The rule writes each pair both ways or not at all: the surface unit
  lands on the inside zone's exit marker (WorldZone worldLocation2IdExit) when it stands within **15 m** of the inside
  unit, else on the marker of the inside zone (or a zone inside it) nearest the inside unit within 15 m; the inside
  unit lands on the row's surface marker, which must stand within **10 m** of the surface unit (rows 38 and 54 name
  the wrong marker, 360-712 m away). Each unit needs one spawn, both in one world, no move of its own, no
  hand-written entry (the hand entry stays) and an activate spell. **Scored** as the earlier strategy audit scored
  door rules (right within 20 m of the hand entry): on the one hand-made pair the table holds, the Whitevale Geyser
  (24927 / 24928, row 44), both directions exact; the way-in half (land beside the other unit of the pair) on all ten
  hand-made door pairs, both directions: 20 of 20 right, 16 exact, the furthest 19.4 m (the Malignant Burrow's
  exit). **Written**: rows 42 (Fortune's Fool, Whitevale: the hull door 24827 into the crashed ship, WorldLocation2
  18454, and back by 24834 to 18870) and 43 (Snow Sprout Farm, Whitevale: 24923 down into Flurry's Pass, 18471, and
  back by 24926 to 18683). **Not written**: 20 rows have no unit pair and 7 lack a spawn of one unit (Halon Ring,
  Farside, the test map 625, Ellevar's Strange Hole); rows 23, 38, 40 and 54 fail the surface-marker check; row 77
  (Harehollow's rock and door switch, 31 m apart) has no surface marker near its rock and row 88 (the Old Loftite
  Mine's rock and door control, 21 m apart) no inside marker near its inside unit: both open a door in place. 17 rows (Hidden Grotto, Nibben's Wine Cellar, the Abandoned Cache,
  Cragshank Passage, the Lost Caverns, Feralplain Monitoring Station, the Groundswell Tunnels, Protostar Deep Storage,
  the Necrohive, Grimhold's Hope, Mad Ernest Vern's Basement, Prosperity Caverns) pass every check but have a unit
  with no activate spell: a client presses such a unit with ClientActivateUnit, which runs no exit unit, and the
  drill's reading of the client offers no click on one; whether the client offers these doors at all is a client
  question, so they are not written. **Who can use them**: the server sends the doors to every player
  (`Zone.VisibilityGates` applies quest gates only, and the units have none) and puts no gate on their use (no
  activation prerequisite on the units; Spell4 1817 has no caster requirement), so anyone can go through. What a
  non-Explorer sees is the client's: the Geyser's and row 43's surface units carry `prerequisiteIdAnimState` 18454
  (the Explorer path, Prerequisite type 52 value 3, or achievement 2861), the animation state the client shows an
  Explorer (the door open or revealed); the inside units carry 1050 (type 39, not read by the server). Whether a
  non-Explorer is offered the click on a door in its other state is not known; a client test with one Explorer and
  one other path settles it. Provenance derived (the table's pairs and markers; no table names the trip). Where:
  `tools/objective_teleports/generate.py` (`explorer_doors`), `objective_teleports.json` (generated entries),
  `Zone.QuestPortalsTest`. Status: designed; not yet tried in a client.
- **The Water Temple's transporter (2026-12-02, rule `twin_quest_pads`).** `tools/teleporters/generate.py`: a
  teleporter unit with exactly two spawns in one world, each standing on a marker the directions of one quest point at
  (within 5 units sideways and 8 in height), is a pad pair between those two places, and the player lands on the other
  pad's marker. Over every captured teleporter unit only one has the shape: the Eldan Teleporter 31897 of "The Sunken
  Temple" (6794, Ellevar), at WorldLocation2 24445, where "Enter the Transporter in the Water Temple" (11518) points,
  and at 24444, where "Return to the main room of the Water Temple" (18471) points: 114 units apart at one height,
  with the quest's force shields (31958) between the rooms and the Augmented Bohemoth to kill 30 units from the far
  pad. Both steps are EnterArea 3826, credited on the pad. The pads are captured as objects (Platform units the zone
  does not spawn), so nothing is drawn there by the server; the pad is its trigger at the unit's place, as for the
  Exo-Lab doors. **The trigger is the pad's own size** (2026-12-03, round 11 case B6: "Pad goes nowhere"). The pad's display
  (Creature2DisplayInfo 26221, `PRP_Floor_Pod_Teleport_002.m3`) has hitRadius 15.0 and the unit modelScale 0.35: 5.25
  units, where every other Eldan door takes the default 4. The mesh is wider still: its bounds (read from the m3 header,
  our reading) are 35.9 by 32.4 units at scale 1.0, about 12.6 by 11.4 at 0.35, its top 1.80 above the unit (the map
  marker on it is 1.79 up). The test's start, 5.8 units west of the middle, was already on the pad, outside the 4-unit
  trigger. The generator writes `radius` for this rule (hitRadius times modelScale, the rule `Spell.Unit.hit_radius/1`
  and the speed pads use), and `Teleporters` reads a record's own radius before the default. Not verified in a
  client: no log line said where the tester stood. A player who comes within 4 units of a pad's trigger without
  entering it now logs `[Teleporter] ... near <pad> at <d> m sideways (radius r) ...: player at (x, y, z), trigger at
  (x, y, z)` (debug), once per approach. Status: guess (no table names the destination; that the trigger's size was
  the cause); not yet tried in a client.
- **Two more Eldan doors (2026-11-30, bez-8ta3).** `tools/teleporters/generate.py`: a door inside a lab also counts
  when another objective of the same quest names the teleporter ("Security Sync" 5992: the security level of
  Exo-Lab A37, pair `wl24937-wl24938`, from the wing's pad to Security Station's exit marker; status: derived, as
  the other `quest_direction` doors). New rule `objective_shaft`: an objective naming a teleporter whose map marker
  stands straight above or below a marker of its own direction (within 5 units sideways, at least 40 apart in
  height) is a shaft between the two ("Precision Strike" 4829 / 8083, "Go through the teleporter to exit Exo-Lab
  14": from the Annihilator Control Room's marker 20384 up to the objective's marker 37190, 153 units above).
  Status: guess.
- **The Camp Viridian pads (2026-12-02, player reports on "Making Contact" 6969 after 1.1.0 and 1.1.1).** Standing on
  the green pad at Camp Viridian did nothing, and the Exile story stopped at level 10. New rule `pad_controller` in
  `tools/teleporters/generate.py`: an EnterZone objective whose map marker stands on a captured unit described
  "Q<quest> - Teleport Pad Controller" leads into the objective's zone; the marker is the pad outside and the zone's
  WorldZone exit marker the pad inside, and a player arrives on the marker at either end. "Making Contact" 12714:
  marker 25326 on Creature2 33001, into the Augmentation Chamber (WorldZone 376), exit marker 26540, 340 units below;
  the chamber's own pad leads back. The same rule pairs the next two quests' pads, "Follow the Data" 6970 (Nanite
  Repository, 378) and "A Taste of Augmentation" 6971 (Essential Reactor Entrance, 1780). The first rule leaves
  them out because the chamber is a child of the camp's zone and the objectives name no teleporter. Status: derived
  (the pad and the exit marker are the client's own; no table names the trip).

- **Lifts: the Arboretum's pit lift (2026-12-01, production reports 142, 143, 148, 231, 233, 328, 330, 331).** The
  pit under Exo-Lab 71 (world 990, floor y -1156, the lab floor y -1119) had no way out: a player who jumped in could
  not leave, and the Stuck window's recall lands about 1,100 units away, outside the lab. Retail had a lift there:
  Creature2 36162, "Everstar Grove - Exolab lift platform elevator", a Platform unit (CreationTypeEnum 11), captured
  parked on the pit floor at -191.3209 -1154.89 -3214.109 with no spline (the NexusForever world data names it "Eldan
  Lift"), and the client's own Spline2 10881 (world 990) starts 0.15 m from that capture, rises 35.2 m to the lab floor
  (y -1119.6) in 3.87 s, and carries the capture's facing to the digit (Spline2 10883 is the same path facing the
  other way). The zone never spawned a Platform unit, so the lift was missing. It is spawned now and moved with one
  SetPositionSpline (mode 0 up, mode 3 down, speed -1: timed by the nodes' frameTime). What no data says is what
  makes the lift move and how long it waits; chosen: it rests at the bottom as captured; a player standing on it, or
  at the landing where it is not, for 1.5 s calls it (a call from the other end brings it to the player); it waits
  4 s after arriving, then carries whoever is aboard to the other end; with nobody aboard it returns to the bottom
  after 15 s, so the pit always has its lift. The reach is 2.5 m horizontally and from 2.5 m below to 3 m above the
  platform's place. A rider's positions arrive relative to the platform (the client's SetPlatform); the server turns
  them into the zone's, by the platform's place plus the offset turned by its yaw (the turn's sign is not read from
  the client; the error is at most the rider's distance from the platform's centre and ends when the player steps
  off). Only this lift is spawned: the world data holds 491 more Platform units (118 kinds, in worlds 22, 51, 426,
  870, 1061, 1387 and 3404), which stay unspawned: nothing here says how each one moves. Where: `designed_lifts.json`, `Zone.Lifts`,
  `EntityCommandHandler`. Provenance guess (the movement), reference and derived (the unit, its place and its path).
  Status: designed; not yet tried in a client.

## Groups

- **Mixed-faction groups are on by default, as a server setting** (2026-12-04). Groups, join requests and PvE
  finder teams may hold both factions (the rules below). It is there because the player population is low, and it
  needs testing: heals, damage and the view from both clients have not all been tried. `config :bezgelor_world,
  matching_cross_faction: false`, or CROSS_FACTION_GROUPS=false at start, turns off all three: an invite or join
  request across factions is refused (WrongFaction, 22) and the group finder keeps teams to one faction. Where:
  `Matching.Rules.cross_faction?/0`. Status: designed.

- **`/roll` is shown to the roller and the whole group, wherever they are.** The server draws
  the number, both ends included (`/roll` 1-100, `/roll max` 1 to max, `/roll min max`), and
  sends ServerRandomRollResponse to the roller and to every online member of the roller's group,
  in any zone or instance, with no distance test. A range with min above max or max above
  1,000,000 is refused and nothing is sent (the client refuses it too). Basis: the client prints
  the line only for its own character or for a member of its current group (it matches realm id
  and character id against its group, with no distance or unit needed); the whole group is the
  plain reading of that, and whether retail's server limited it further (same zone, say) cannot
  be told from the client. NexusForever's draw leaves out max; the client's text "(min-max)"
  suggests both ends. The message counts in the chat rate-limit family (5/s, burst 20; the log
  mode by default). A muted character's roll is not held back. Where:
  `handler/random_roll_handler.ex`, `RateLimit.family/1`. Status: designed.

- **A group may hold members of both factions.** An invite to a player of the other faction is
  sent like any other (NexusForever refuses it with WrongFaction, 22). The server keeps every
  member's own faction: creatures, guards, quests and reputation treat each member as before.
  Each member's client is told that its groupmates of the other faction are of its own faction
  (ServerEntityFaction, sent to that one client), whenever the two are in the same zone
  instance: on joining and each time a member enters a zone. When the membership ends (leave,
  kick, disband) each client is told the real faction again. Basis: the retail game added
  cross-faction grouping in 1.6.2 (2016-11-08, patch notes); how its server made the members
  friendly is not known. The client works out friend and foe from the factions it is told, and
  the Dominion's Faction2Relationship row calls Exile players Reviled (0), so a member shown
  with its real faction would look hostile. The server itself never lets players hurt each
  other outside duels and matches and lets any player heal any player. Not done: the PvP flag
  info's "in a cross-faction group" field. A mixed group can queue for PvE content and not
  for PvP (see "Matching"). Where: `Group.Core.invite/4`, `faction_views/4`. Status: designed; the
  client's display is to be confirmed in the client.

- **Group kill credit:** everyone on the threat list, plus their group
  members in the same zone instance who are alive and within **100 units** of
  the creature, get full kill XP (no split) and quest credit. Loot follows
  the group's loot rules (see Loot). Where: `group/zone_hooks.ex`
  `@credit_range`. Status: designed, to tune.
- **A one-member group disbands** when its only invite is declined or
  expires (NF keeps it). Where: `group/core.ex`. Status: NF deviation.
- **Groups live in memory:** they survive logout (member flagged
  Disconnected) but not a server restart (NF uses a database). Status: NF
  deviation.
- **Only online players can be invited**, by name, case-insensitive. Status:
  designed.
- **Positions are sent on change** and when someone joins or logs in (NF:
  every member every second); housekeeping tick is 1 s. Where:
  `group/manager.ex` `@tick_ms`. Status: NF deviation.
- **Invites last 30 s; group size 5, raid 20** (NF). Where: `group/core.ex`
  `@invite_seconds`, `max_size/1`. Status: NF-default.
- **`ServerGroupMemberFlagsChanged.MemberIndex` is 0**, as in NF ("not sure").
  Status: NF-default, open question.

## Duels

NF has the messages but no duel logic; everything below is designed from the
client (docs/research/2026-10-11-duels.md). Where: `zone/duels.ex` unless
stated.

- **The countdown is 5 s and the out-of-area warning 10 s:** client values
  (GameFormula 896 and 953 dataint0; the client's DuelAccepted and DuelLeftArea
  read the same rows), listed because the server must match them. Where:
  `countdown_ms/0`, `left_area_ms/0`. Status: client table.
- **A challenge expires after 30 s** and is cancelled (result reason 5,
  "Duel canceled."), which closes the prompt: the client's prompt has no
  timeout of its own. Where: `@request_timeout_ms`. Status: designed.
- **Challenge range 40 units** (failure 8, "too far away"), horizontal.
  Where: `@initiate_range`. Status: designed, to tune.
- **The duel area is 50 units (horizontal) around the flag**, planted halfway
  between the two when the challenge is accepted; it applies once the duel
  starts (not during the countdown). Where: `@boundary_radius`. Status:
  designed, to tune.
- **The duel flag** (Creature2 47128 Exile / 47130 Dominion "Duel Flag",
  CreationType 10) is shown as a Simple entity at the area's centre from the
  accept until the end, by the challenger's faction; display info from the
  creature's display group, as other creatures. Where: `zone/duel_hooks.ex`
  `flag_create/3`. Status: designed (retail had a flag; its exact use is
  unknown).
- **1 HP rule:** a blow from the duel opponent that would kill leaves 1 HP
  and wins the duel (reason 0). Any player-on-player hit that lands outside
  an active duel between the two (computed before the duel ended) is dropped.
  Where: `zone/duel_hooks.ex` `health_after_hit/4`. Status: designed (retail
  behaviour, public knowledge).
- **After a duel nothing is restored but the opponent's lasting effects:**
  auras and damage over time the opponent applied are ended at once; health
  is left as it is (the loser at 1 HP) and regenerates out of combat. Where:
  `{:release, ...}` effect. Status: designed.
- **Duellists count as in combat** while the duel is active (no
  out-of-combat regeneration; ServerUnitEnteredCombat to everyone). Where:
  `zone/instance.ex` `update_players_in_combat/1`. Status: designed.
- **Interference:** while duelling, a player is affected only by itself, its
  opponent (and their pets, when pets exist) and creatures. Heals, shields
  and buffs from other players are refused, and a duellist can't heal its
  opponent. Creatures can still attack duellists. Where: `hostile?/2`,
  `interferes?/2`, used by `spell/caster.ex` `can_damage?`/`apply_aura` and
  `spell/support_effects.ex` `healable?/2`. Status: designed.
- **Mount rule:** both duellists are dismounted when the challenge is
  accepted; summoning a mount during the countdown cancels the duel and
  during the duel forfeits it (reason 3). Where: `left/4` cause `:mount`.
  Status: designed.
- **Death from anything but the opponent forfeits** (reason 3: the dead
  player loses). Logging out, teleporting or re-entering during a duel
  forfeits too; before the start, any of these cancels it. Where: `left/4`.
  Status: designed.
- **Sanctuary:** no challenges in a WorldZone whose pvpRules (first non-zero
  up the parent chain, as the client's GetCurrentZonePvpRules) is 3
  (failures 13/14); walking into one forfeits the duel or declines a pending
  challenge, which the client explains with its "...area where dueling isn't
  allowed" lines. Where: `zone/duel_hooks.ex` `sanctuary?/1`. Status:
  designed on client evidence.
- **Same faction only** (failure 9), grouped or not, members of a
  cross-faction group included. Status: designed (the client's menu offers Duel for
  same-faction or grouped targets).
- **Result reasons:** 1 for leaving the area, 2 for ClientDuelForfeit, 3 for
  every other forfeit (logout, teleport, death, mount, sanctuary); the client
  shows 1-3 the same. Status: NF-default (NF's DuelFinishReason comments).
- **Who is told:** challenges and results 0-3 also go to players within 155
  units of either duellist (the local chat range; the client prints "X has
  challenged/defeated Y"); countdown, start, declines (4) and cancels (5) go
  to the duellists only, because the client resets *any* receiver's duel
  state on a cancel. Where: `zone/duel_hooks.ex` `@onlooker_range`. Status:
  designed.
- **Refusal order** (one reason per attempt): dead, invalid target,
  duelling/pending (self, then target), target dead, sanctuary (self, then
  target), faction, in combat (self, then target; creature threat lists),
  range, ignore list, ignoring duels. Status: designed.
- **History:** only duels that reached the countdown are recorded
  (`duel_results`); declined and expired challenges are logged and counted
  in telemetry only. Status: designed.
- **Not wired yet:** failure 11 (ignore list) until the friends and ignore
  port lands; 10 (phases) and 18 (cross-faction groups) have no system.
  Status: designed gap.

## Mounts

- **Dismount when hit by a creature** (stands in for retail's Daze CC; creature
  abilities aren't in any table), with a CombatLogMount "dismounted" entry.
  Where: `zone/instance.ex` `dismount_player(..., dismounted_by_damage: true)`.
  Status: designed.
- **Mount ability items at Ability slots 256 and up**, so class abilities keep
  the lower slots (ours are computed, not stored). Where:
  `bezgelor_protocol/ability_packets.ex` `@mount_slot_base`. Status: designed.
- **Riding speed modifiers last only while mounted.** NF never removes them.
  Where: `zone/mounts.ex` `@riding_spells`, `@mount_speed_multiplier`. Status:
  NF deviation.
- **Unlocked mounts are stored as a character collection** keyed by Spell4 id
  (NF stores them as character spells). Where: `BezgelorDb.Collections`.
  Status: NF deviation.
- **Mount entity stats Health 800, Level 3** are NF's placeholders ("temp").
  Where: `server_entity_create.ex` `mount/1`. Status: NF-default.
- **No riding skill or level requirement, no mount cooldowns, no passengers**;
  `!mount unlock` stands in for item use. Status: designed gap.
- **A Provisionary licence's buff survives logout and world changes, for the time it
  had left.** Summoning a rental mount needs the licence's buff (Prerequisite 36100,
  "has Spell4Group 576"; the licence's text says it lasts two hours), and player auras
  are not otherwise saved. We keep the licence spell and the buff's end time on the
  character (`characters.rental_mount_spell`, `rental_mount_until`) and, on each zone
  entry with time left, cast the buff-only spell (77501, 77505; the Cold-Weather
  licence 80223 itself) limited to that time. The time runs out while offline (wall
  clock). Where: `zone/rental_mount_hooks.ex`. Status: designed.
- **The mount key is a toggle.** A ClientCastSpell with ButtonPressed clear is a
  press, not a release: the client sends 0x009A only from its cast function
  (0x14039a040), and sets the bit there only when the cvar
  spell.useButtonDownForAbilities is off or an action bar button is down
  (+0x6364); its key releases go out as ClientCastSpellContinuous. The mount key
  binding's cast arrives with the bit clear (a server log of 2026-12-02: slot
  256, a new cast id, once per press). Such a press of a mount slot while
  mounted, or within 1 s after a ClientVehicleDisembark, only dismounts: whether
  the client also sends the disembark for the key, and in which order, is not
  known, and either way the player ends on foot. A bit-clear press of a charging
  ChargeRelease spell still releases it (a guard; no client path was found that
  sends one). Where: `zone/instance.ex` `@mount_key_toggle_ms`,
  `mount_key_dismounts?/1`, `handler/cast_spell_handler.ex` `kind/1`. Status:
  designed (the bit: client code read; the 1 s window and the toggle: ours).
## Inventory and vendors

- **Container sizes:** equipped **31**, inventory 16, bank 32; bag slots 17-20,
  bank bags 21-30. NF uses 30 equipped slots, with which EquippedItem 30
  (BankBag9) is out of range, so the tenth bank bag slot cannot be used; 31 brings it in range.
  Where: `inventory.ex` `@default_slots`. Status: NF deviation (equipped 31),
  the rest NF-default.
- **CanMoveItem has no `IsInventoryFull(destination)` check**; an empty
  destination always has room. Status: NF deviation.
- **The displaced item must fit too** when a swap moves it into an Equipped
  slot; bag-for-bag swaps resize by the bag that ends up equipped. Where:
  `inventory.ex`. Status: NF deviation.
- **Purchases check room before charging** (NF charges, then fails and keeps
  the money). Where: `inventory.ex` `create/4`. Status: NF deviation.
- **Sell price is credited once** (NF pays an explicit price twice); **selling
  part of a stack reduces the stack** (NF deletes it all). Where: `vendor.ex`.
  Status: NF deviation.
- **Calculated prices follow the client's ItemInfo constructor** (decompiled
  `0x14040d16f`, `0x14040bee0`, `0x14040bfb0`): an item with no currency in its
  table row is bought for its calculated value and sold for
  `max(1, trunc(value x GameFormula 1026 datafloat0))` credits, where value =
  `max(1, trunc(curve(power level) x quality x multipliers))` in single
  precision and a quality of 0 counts as 1. NF floors without the minimum of 1,
  so thousands of cheap items cost or sold for 0. Where: `vendor.ex`
  `calculated_amount/1`, `buy_price/1`, `sell_price/1`. Status: client rule (NF
  deviation).
- **Sell price follows the client's `Item:GetSellPrice`** (decompiled
  `0x14041bcc0`): per unit and per sell entry, credits are `trunc(amount x the
  vendor's sell multiplier)` in single precision minus the item's repair cost,
  not below 0; other currencies pay their listed amount (no multiplier);
  the total is the unit price times the quantity. NF credited
  `amount x multiplier x quantity` for every currency and ignored damage.
  Where: `vendor.ex` `sale_currency/3`, `durability.ex` `sell_price/4`.
  Status: client rule (NF deviation).
- **Buyback list lives with the connection**, 30 minutes (as NF), checked when
  used, not on a tick; a full inventory on buyback sends ItemInventoryFull
  (NF: ServerGenericError). Where: `vendor.ex` `@buyback_lifetime_ms`. Status:
  NF deviation.
- **Vendors are keyed by creature id**, not NF entity id; stock comes from the
  single published NF vendor, then from the archived retail list (next entries);
  the older generated `npc_vendors.json` only decides which creatures get the
  interaction flag. Where: `vendor.ex`, `entity_vendors.json`. Status: designed.
- **A vendor with an archived retail page sells exactly that list** (Jabbithole,
  2014-2017, with thanks; issue 213); the page's order
  is the window's order and its position the purchase index. Where:
  `tools/vendor_inventory_generator.py`, `vendor_stock.json` (provenance
  reference), `vendor.ex` `stock/1`. Status: reference (era: the pages
  were seen in game versions Drop 4 to live; a vendor whose stock changed with a
  patch may differ from our client's build).
- **A vendor with no archived page sells its filtered generated stock**, labelled
  guess: the generator drops the client rows retail never sold ("Deprecated",
  "DEPRECATED", "zz", "TEST", "[PH]") and the rows with no client price and
  no calculated value, and the basis records that filter, so the shop is
  plausible rather than empty. Where: `tools/vendor_inventory_generator.py`,
  `vendor_stock.json` (provenance guess), `vendor.ex` `stock/1`. Status:
  guess (replaced vendor by vendor as pages are found).
- **Archived stock carries no categories**: the page names none, so the window
  gets no tabs and the client files every item under "General" (the client's
  `Vendor:ArrangeGroups` puts an item with an unknown group there). Where:
  `vendor.ex` `stock/1`. Status: designed (the captured vendor's
  four tabs are the only category data we have).
- **Archived stock is unlimited and priced by the client, not by the archive**:
  the page shows neither counts nor restocks, and its prices are of its era;
  purchases cost what `buy_price/1` says (the item's own Item2 price where it has
  one, else the calculated value). The archived price is kept beside each item as
  `retail_price_copper`. Price multipliers are 1.0 as for the captured vendor.
  Where: `vendor_stock.json`, `vendor.ex`. Status: designed.
- **Prices:** buy `floor(7.5 x PL^2 x quality x multipliers)`, sell x 0.15,
  credits x `ceil(BuyPriceMultiplier)` (NF ItemInfo / GameFormula 1078, 1026).
  Status: NF-default.
- **ServerEntityVisualUpdate on every equipment change** (NF only on a visual
  slot change); visual slots 0-5 and 16. Where: `inventory.ex`
  `@visual_slots`. Status: NF deviation (harmless).
- **ServerItemError.ErrorCode is u32** (NF writes 64 bits). Status: NF
  deviation (the client reads 32).
- **Quest additions don't merge stacks** (callers pass no `max_stack`) and
  send no ServerItemAdd yet. Loot does both (`Inventory.create`, see Loot).
  Status: designed gap.
- **Account currencies (vendor ExtraCost type 3) aren't modelled**; those
  purchases are refused. Status: designed gap.

- **Item use (ClientItemUse, `docs/research/2026-10-16-item-use.md`):** the item is used up
  (a charge or one of the stack, NexusForever `ItemUse`) only when its ItemSpecial's spell starts
  casting; a cast refused for cooldown, costs or the global cooldown consumes nothing and is
  answered with ServerSpellCastResult (the global cooldown refuses rather than queues). A missing
  item or a special without a spell is answered with a refused cast (NF throws). An item with no
  stored charge count has its full `MaxCharges`; `MaxCharges` 0xFFFFFFFF counts as none. Where:
  `handler/item_use_handler.ex`, `Zone.Instance.use_item/4`, `Inventory.use_item/2`. Status: NF
  deviation (consume after the cast starts), guess (charge defaults).

## Bank, durability, repair, bind points and recall

Basis: `docs/research/2026-10-11-services.md`. The client opens the bank,
vendor and bind prompts itself; the server supplies the data and the rules.

- **Free bank bag slots: 2; up to 8 more can be bought; 10 in all.** From the
  tables: RewardPropertyPremiumModifier row 30 (premium system 1, tier 0,
  property 13 BankSlots = 2) and Entitlement 27 (ExtraBankSlots) `maxCount` 8.
  The choice of the free tier as the baseline is ours (subscriber tiers give
  3-9). Where: `bank.ex` `@base_bag_slots`, `@max_bought`. Status: designed
  (values from client tables).
- **Price of the n-th bought bank bag slot: 5 gold x n** (5, 10 ... 40 gold,
  180 gold for all eight), paid in credits. Retail sold the slots through the
  store (`StorefrontLib.BankSlots` / the ExtraBankSlots entitlement); no price
  table exists on the client and we have no storefront until Wave D, so this is
  the stand-in, bought with `!bank buyslot` (any player) and granted from the
  portal. Where: `bank.ex` `@slot_price_step`, `services.ex`
  `buy_bank_slot/1`; config key `:bank_slot_price_step` (copper per step).
  Status: designed, to tune; replaced by the storefront.
- **Bank access: the player must have opened a banker** (interaction 0x42 on a
  creature whose Creature2 `activationFlags` has bit 0) **within 20 units**
  (GameFormula 237, the mailbox range), and every move into or out of the bank,
  or into a bank bag slot, is checked against that on each message (the
  banker may have despawned, the player walked away). The client enforces
  nothing itself. Where: `bank/access.ex`, `interaction.ex`. Status: designed.
- **A bank bag can only be taken out of its slot if the bank still has room for
  the items** (the rule NF applies to inventory bags), and a bank bag slot
  accepts a bag only if the slot is unlocked. Where: `inventory.ex`
  `can_move_one/4`, `bank.ex` `bag_slot_unlocked?/2`. Status: designed.
- **Item durability is a percent of the item's maximum (0-100)**, in
  `inventory_items.durability` (`max_durability` stays 100). The client wants a
  fraction of its own maximum, which it computes from tables we could not fully
  decode, so the server never needs that maximum. Where: `durability.ex`.
  Status: designed.
- **Only Armor and Weapon items (Item2Family 1 and 2) have durability**, as in
  the client (`Item:GetMaxDurability` is 0 for other families). Where:
  `durability.ex` `durable?/1`. Status: client rule.
- **Dying (to a creature or the world, not in a duel) costs every equipped
  durable item 10% of its maximum.** The client only says "Your equipped items
  suffer a minor durability loss" (its combat-log string) and "This will damage
  the durability of all equipment you are carrying" (the free-suicide stuck
  option). Where: `durability.ex` `death_loss/0`
  (`config :bezgelor_world, :durability_death_loss`). Status: designed, to
  tune.
- **Wear from use: a weapon loses 1% per 40 hits it lands; an armor piece loses
  1% per 40 hits its wearer takes, the pieces in turn.** Retail's rate is
  unknown. Where: `durability/wear.ex` `@hits_per_percent`
  (`config :bezgelor_world, :wear_hits_per_percent`). Status: designed, to
  tune.
- **A broken item (0%) stays equipped but gives no stats.** The client only
  alerts (HUD "broken" count). Where: `spell/player_properties.ex`. Status:
  designed.
- **Repair cost = `trunc(0.25 x missing share x value + 0.5)`** in single
  precision, per item, exactly the client's `Item:GetRepairCost` (decompiled
  `0x1403b54a0`): the share 0.25 is GameFormula 559 `datafloat03`; the missing
  share is `(max - current) / max` in the client's points, where `max` is the
  item's power level + GameFormula 559 `dataint01` (20) and `current` is
  `round(max x durability fraction)` (at least 1 unless broken); `value` is the
  item's calculated amount (`Vendor.calculated_amount/1`), which the client keeps
  in its ItemInfo next to the price entries. Our durability percent is a
  fraction of `max`, so a 99% sword can show full points and cost nothing, as in
  the client. Where: `durability.ex` `repair_cost/2`, `max_points/1`,
  `client_points/2`. Status: client formula (decoded; the percent granularity is
  ours).
- **Repair works at every vendor, for equipped items and items in the bags**
  (not the bank), one charge for all items, refused with `VendorNotEnoughCash`
  when short. The client treats every vendor as a repair vendor (`IsRepairVendor`
  tests a unit field the client sets to 1 for every creature it creates). Where:
  `repair.ex`. Status: client rule + designed scope.
- **A repair needs the vendor the connection last opened to be within 20
  units** (the client closes the window itself when the player leaves, but the
  server checks); otherwise `VendorTooFar`. Where: `handler/services_handler.ex`
  `RepairHandler`. Status: designed.
- **A vendor without published stock opens an empty shop** (nothing to buy; sell,
  buyback and repair work) instead of refusing to open. NF's world database
  publishes one vendor only; the client only asks to open real vendors. Where:
  `vendor.ex` `stock/1`. Status: designed (NF deviation: NF refuses).
- **Guild-funded repair (a guild id in ClientRepairItems) is ignored**; no
  guilds yet. Status: designed gap.
- **The admin repair is free** and restores every damaged durable item.
  Where: `repair.ex` `repair_free/1`. Status: designed.
- **A Transmat Terminal is an entity of type BindPoint (19)**, spawned from
  NexusForever's world database like a mailbox (model: the creature id alone,
  no unit stats). 44 spawns, 42 bind points; the others have no known place.
  Where: `zone/creatures.ex`, `bind_point.ex`. Status: NF data.
- **Binding needs the terminal within 20 units and the player's faction to fit
  the bind point** (BindPoint.bindPointFactionEnum: 0 any, 1 Exile, 2 Dominion);
  refusals are System chat lines in our own words ("You are too far from the
  Transmat Terminal.", "You can't bind to that Transmat Terminal.", ...), and so
  are the recall refusals: the client has no known message for them. Where:
  `recall.ex`, `handler/services_handler.ex`. Status: designed.
- **A successful bind is shown as "Recall point set: <name>."** in a Medium
  ServerRealmBroadcast (large text over the player and a Realm chat line), after
  ServerBindPoint and a ServerSpellUpdate of Recall - Transmat (which fires the
  client's `AbilityBookChange`, so the Recall button redraws). The client's own
  ServerBindPoint handler (`0x1403cbb10`) shows nothing; the earlier System chat
  line went unnoticed in the client test (bug report 4). An admin's bind (portal,
  `!bindpoint set`) sends the bind point and the spell update, no floater. Where:
  `handler/services_handler.ex` `BindHandler.success_packets/1`. Status: designed
  (wording ours).
- **Every character knows the recall spells: Spell4Base 7575 (Spell4 8568
  "Recall - Transmat", GameFormula 777), 22919 (38408 "Teleport to house", GF 778)
  and 25520 (41323 "Housing Escape", GF 801), as Ability items at slots 500, 501
  and 502 with ability-book entries.** The client draws and casts its GameCommand
  buttons (the Recall button, Recall: House, the housing bar's Escape) only from
  an Ability item with the spell's Spell4Base (`0x1405c8ec0`, `0x1405c9900`);
  without one the button is empty and does nothing. Retail's grant rule is
  unknown (NexusForever grants none); granting all three always is ours, and the
  client still hides Recall without a bind point and House without a residence.
  Slots 500+ are ours (above mounts 256+ and pets 384+, below the bag's 512).
  Where: `bezgelor_protocol/ability_packets.ex` `system_abilities/0`,
  `handler/cast_spell_handler.ex`. Status: client rule (lookup) + designed (grant,
  slots).
- **A recall arrives at the terminal's arrival spot: the WorldLocation2 row beside it**
  (radius at most 3, 1.5 to 7 m away across the ground, 0.5 to 2 m above the terminal's
  origin; the one nearest 4 m), at that row's position and facing (the terminal's facing when
  the row has the identity quaternion). Why: the terminal's spawn position is the foot of its
  model, about 1 m below its platform, and the client does not lift a teleported player out of
  the ground (`!teleport transmat Skywatch` landed half inside the platform). 30 of the 44
  located terminals have such a row and 5 more one on the terminal itself (WorldLocation2 1731 beside Skywatch's, 1726 beside
  Gallow's), 0.77 to 1.44 m above the terminal, most 4 to 5 m from it; no client table names
  them, so the match is derived from the rows (docs/research/2026-10-14-teleport-arrival-and-welcome.md).
  Used by Recall, `!teleport transmat`, `!stuck`, the Holo-Crypt at a terminal and the housing
  exit. Where: `bind_point.ex` `spot/3`, `@spot_*`. Status: derived.
- **Without a row beside it: 3 units in front of the terminal**, facing the way it faces,
  **1.5 above its origin** (the median row height 1.0 plus 0.5 to drop rather than stick); with
  only a row on the terminal itself (under 1.5 m away), 3 units in front at that row's height
  plus 0.5. In the bind point's world and (since object spawns lost their Area) the zone of the
  nearest creature spawn, or the row's zone. Where: `bind_point.ex` `@arrival_distance`,
  `@platform_lift`, `@spot_margin`, `nearest_zone/3`. Status: designed.
- **Recall is Spell4 49881 (GameFormula 971): 10 second cast, 20 minute cooldown
  (SpellCoolDown 168, shared with the hearthstone spell 8568); the cooldown is
  kept in `characters.recall_ready_at` so a relog doesn't reset it, and applies
  to both spells.** Cast time, cooldown and spell are from the tables; keeping
  the cooldown across logout is ours (the world doesn't save spell cooldowns).
  Where: `recall.ex`. Status: client data; persistence designed.
- **Recall is not blocked in combat and damage doesn't interrupt the cast**
  (only movement does). The spell's prerequisites (37806 / 37809, an
  instance/PvP condition) are not evaluated. Where: `spell/caster.ex`. Status:
  designed gap.
- **Recall to house is a hook** (`config :bezgelor_world,
  :house_destination_fun`); without it the answer is "You don't have a residence
  to recall to." Where: `recall.ex`, `handler/services_handler.ex`. Status: designed gap.
- **The Stuck window's resurrect (`RecallDeath`, ClientStuck action 3) is a 10 second cast of Spell4
  52577, free with a 20 minute cooldown, or of 53455 while that cools down (no cooldown, the death costs
  durability, GameFormula 994); its SupportStuck effect kills the caster where it stands, and the death screen
  offers only Wake at Holo-Crypt (in an instance also Exit Instance): no Wake Here, no service-token Wake Here
  and no other player's resurrection, each of which would leave it where it was stuck. The usual countdown and
  auto-release to a Holo-Crypt apply.** The death screen is the owner's decision (2026-12-05; before it the
  caster was woken at once, though the client's own confirmation says the player will still have to
  resurrect); which buttons it has is designed. The restriction lives with the death in the zone and is not
  saved: a relog ends any death, with full health where the body lay, which for this one is where the player
  already was. Spells, cast time, cooldown and the durability rule are from the tables and the client
  (`Stuck.lua` greys the button out only for the cooldown). The free spell's cooldown is kept in
  `characters.stuck_ready_at` so a relog doesn't reset it (ours, like Recall's). **Refused where `/c stuck`
  is: dead, in combat, in a battleground, in an instance while anyone in it fights; a hit during the cast
  cancels it and spends no cooldown.** The client's own conditions for these spells (Spell4Conditions 19:
  piloting, a vehicle, a taxi) do not block combat; the refusal is the owner's decision (2026-12-01) so
  that it cannot dodge a kill. Where: `zone/unstuck_hooks.ex`, `zone/death_hooks.ex`, `stuck.ex`,
  `recall.ex`, `spell/caster.ex`. Status: client data; fight rule and persistence designed.
- **Binding at a terminal counts as using it for quests** (2026-12-01, report 255): the client sends only the bind
  message, so a successful bind gives activation credit; a refused bind gives none. A player bound at that
  terminal already (before taking the quest, or while the step still waited on the steps before it) gets the
  credit as soon as the step can progress (any change of the quest log, and entering a zone), for single-count
  steps only (2026-12-03, report 701; Touring Woodhaven 9087, Bloodfire Village Amenities 9875). Where:
  `handler/services_handler.ex`, `zone/instance.ex` `bound/4`, `zone/player_quests.ex`
  `credit_bound_terminal/1` and `entered/1`. Status: designed.
- **Admin actions on an online character run inside its connection process**
  (`{:run, from, ref, fun}`), serialised with the player's own item messages and
  with the packets sent at once; an offline character's stored data is edited.
  New portal permissions: `characters.manage_bank`,
  `characters.manage_durability`, `characters.manage_bindpoint` (Admin role).
  Where: `connection.ex`, `services.ex`, `seeds/`. Status: designed.
- **Chat commands:** `!bank`, `!bank buyslot` (anyone), `!bank slots|give`,
  `!durability [set|repair]`, `!bindpoint [set|clear]`, `!recall reset` (GM,
  or everyone with `gm_commands_for_all`). Where: `services/commands.ex`.
  Status: designed.

## Chat and GM commands

- **`gm_commands_for_all: true` in `config/dev.exs`**: every account can run
  every `!` command in development. Without it, **each command form needs its
  own permission** (see "Roles and permissions"), as NF's per-command RBAC
  does; until 2026-10-21 one permission, `characters.teleport`, gated them all.
  Where: `handler/client_chat_handler.ex` `access/2`; `config/dev.exs`.
  Status: designed (prod stays closed by default).
- **Command set beyond NF:** `!character resource`, `!mount unlock|summon|
  dismount`, `!creature attack <spell4Id>` (retargets the targeted creature's
  attack), `!path mission complete|xp|activate|unlock`, `!item add <id>
  [qty]` (ignores level, class and race requirements), `!currency character
  add credits`, `!help`. Where: `handler/client_chat_handler.ex`. Status:
  designed, dev-only in practice.
- **`!character xp`** grants with ExpReason Cheat; **`!character level`** takes
  2-50. Status: NF-default / NF deviation (see Experience).
- **`/c <command>` is how players type commands** (2026-10-14): the client's own `/c` and
  `/cc` console commands send their text as ClientCheat, which runs the same dispatch,
  permissions and replies as a `!` chat line. Basis: decompiled client (`0x14053b4a0`
  registers them, `0x14063fb10` sends 0x03E0); a made-up `/word` is never sent (ChatLog.lua
  `OnChatInputReturn`); NF also routes ClientCheat to its command manager. `!` in chat is
  kept. Where: `handler/client_cheat_handler.ex`, `ClientChatHandler.run_command/3`. Status:
  designed (docs/research/2026-10-14-slash-commands.md).
- **Replies, usage lines and help name the `/c` form** (`/c stuck cancel`, `Usage: /c
  teleport ...`), also when the player typed `!`. Basis: one form to learn, the one that works
  with the chat box closed. Where: every command module's text. Status: designed.
- **`/c` text is trimmed and a leading `!` or `/` dropped** (`/c !stuck` works); **`/c` alone
  lists the player commands**. Basis: forgiving input for players used to `!`. Where:
  `ClientCheatHandler.normalize/1`. Status: designed.
- **No ServerChatAccept for `/c`**: ClientCheat has no ChatMessageId and is not a chat line.
  Basis: the message layout. Where: `ClientCheatHandler`. Status: client-derived.
- **Not a custom channel:** a server-made channel would be spoken to as `/<number>` (the
  client formats Custom's `$1c` command with the ServerChatJoin order), print "joined" at
  every login and need a chat window to view it, so it was not built. Status: designed.
- **The seeded bug reminder notice says `/c bug`** (migration
  `20261023090000_notice_slash_commands.exs`; only when its text is still the seeded one;
  version + 1). Status: designed.
- **Non-command chat:** Say, Yell and Emote reach players within **155 units**
  (NF GlobalChatManager); Zone chat reaches the zone instance; the other
  channels are in "Social" below. Where: `social/zone_hooks.ex`
  `@local_chat_distance`. Status: NF-default.

## Social: friends, ignore, presence, chat channels, /who, moderation

Research and evidence: `docs/research/2026-10-11-social.md`. Tunables are
`config :bezgelor_world, :social, [...]` (`Social.Config`), plus
`:chat_log_retention_days` and `:chat_log_channels`.

- **List limits 100 friends, 100 rivals, 100 ignores, 100 account friends; 10
  invites waiting; invites last 7 days (10080 min); /who 50 results, 10 asks
  per 60 s; 20 custom channels per player.** Where: `Social.Config`. Status:
  NF-default (config).
- **Zone chat is a server-side channel per world instance**, chat id
  `10^12 + world id`, joined on entering a world (the old one left on a world
  change), lines carry the id. NF has no zone chat; main sent chat id 0, which
  the client cannot map to a channel (ChatChannel.tbl: Zone is server side,
  flag 0x80). Scope unchanged: the zone instance. Where: `Social.Chat`
  `zone_chat_id/1`. Status: designed (client decompile).
- **Trade and Nexus are realm-wide** and joined at login; ServerChatZoneChange
  is sent at login and on every zone change so the client names them. Whether
  retail scoped them by zone is unknown. Where: `Social.Chat`. Status:
  NF-default, open question.
- **Offline time is positive days, never exactly 0** (one second for "just
  logged out"); NF sends negative days, which the FriendsList addon shows as
  "1 minute". Where: `Friends.Core.days_offline/2`. Status: NF deviation.
- **A teleport is a presence move, not a logout and login** (same
  connection), so friends see location changes, not flapping. Where:
  `Social.Presence`. Status: designed.
- **Friend invite confirmation:** the inviter gets `RequestSent` (NF is
  silent on success). Where: `Social.Friends`. Status: NF deviation.
- **Ignore semantics:** whispers from an ignored player are dropped and the
  sender gets the normal accept (the list isn't revealed); channel, Trade,
  Nexus, Zone and Say lines are skipped for the ignorer; group invites and
  join requests are declined at once; friend invites are denied with "request
  denied"; the ignorer may still whisper the ignored player. NF has no ignore
  checks. Where: `Social.Whisper`, `Social.Chat.deliver/6`,
  `Social.ZoneHooks.chat/4`, `Group.Core.invite/4` and `request_join/4`,
  `Friends.Core.validate_add/2`. Status: designed.
- **Invite refusals beyond NF** (its validator has TODOs): invitee blocks
  requests (`FriendsBlocked`), ignores strangers (`BlockedForStrangers`; a
  stranger is anyone not on the invitee's friend list). Status: designed.
- **Away/busy auto-response:** a whisper to a player whose presence is away or
  busy with a message set answers the sender with that message (ServerChat
  with the auto-response bit, from the recipient, once per whisper). Presence,
  both messages and the two flags are per account. Where: `Social.Whisper`,
  `Friends.Accounts`. Status: designed.
- **Invisible players look offline** to everyone but their account and their
  friends: whisper fails, not in /who, last-seen in player info, no
  characters in account friends' lists. Status: designed.
- **Whisper limits:** same faction (NF), not yourself, 1-500 characters, 10
  per 5 s. **Channel lines:** 1-500 characters, 15 per 5 s. Where:
  `Social.Config` `:max_text_length`, `:whisper_throttle`, `:chat_throttle`.
  Status: designed, to tune.
- **Custom channel names** 1-32 characters (letters, digits, space, `_ . ' -`),
  passwords 1-32 characters; the target of a kick also receives the action
  line; an owner leaving passes ownership to a moderator, else the lowest
  member id. Where: `Social.Chat.Core`. Status: designed (NF defers to its
  text filter, which has no rules here).
- **/who:** no parameters mean the asker's zone (NF's comment); a truncated
  answer is `Partial`; invisible players are not listed; the level maximum is
  exclusive (NF); a combo takes the first of race, path, class, zone, else
  the name (NF; path 4 = none). Where: `Social.Who`. Status: NF-default plus
  designed, open question.
- **Account friends:** mutual, one row; each side a private note; the
  display name is the nickname (1-32 characters: letters, digits, space,
  `_ . ' -`; unique, case-insensitive) or `Account <id>`, never the email;
  the invite by email reveals nothing but "player not found". Where:
  `Friends.Accounts`. Status: designed.
- **Item links** relay as item ids (NF's own TODO); unresolved links are
  dropped; ServerChatAccept carries no ItemFull yet. Where:
  `Chat.Formats.relay/2`, `Social.Text`. Status: NF-default, gap.
- **No server-side profanity filter:** the client filters (`chat.filter`).
  Status: designed, from the Lua UI.
- **Chat log:** every line of the channel types 4 5 6 7 9 11 18 33 34 is kept
  **7 days** and then pruned hourly; `0` days logs nothing. Written in batches
  every second; 1000 lines are retried if the database is down. Searches
  return at most 500 rows (the console shows 200). Where:
  `Social.Config.chat_log_retention_days/0`, `chat_log_channels/0`,
  `Social.Moderation`. Status: user decision (retention default 7 days,
  configurable), designed (the rest).
- **Mutes:** checked on every chat line (not `!` commands); a refused line
  gets `GMMuted` and a System line at most every 30 s; expiry is checked at
  use and swept every 30 s; an account-wide option. Where: `Social.Moderation`.
  Status: designed.
- **GM whisper:** shown from `"GM <label>"` (default label `Team`, 24
  characters), with the GM bit of ServerChat; players can't reply. Where:
  `Social.Moderation.gm_whisper/4`. Status: designed.
- **Permissions** `chat.view_logs`, `chat.mute`, `chat.whisper`; Moderator and
  Admin roles have all three. Every moderation action and every log search is
  audited. Where: `seeds/permissions.exs`, `seeds/roles.exs`, `Admin.ChatLive`.
  Status: designed.
## Network and session

- **The client's combat options are kept in the session and not used.** ClientCombatOptions
  (0x00D5, 19 bits: casting options 4, hide other players 1, hidden combat log categories 14),
  ClientCombatLogDisableOthers (0x0248) and ClientCombatLogDisables (0x0249) (a uint32 each) are
  read and stored in `session_data[:options]` (key 0 for the casting options, as ClientOptions;
  `:combat_log_disable_others` 0 or 1; `:combat_log_disables`); a message that cannot be read is
  logged as a warning. Nothing is persisted and the server does not filter the combat log by
  them. Basis: the client filters its own combat log (its filter tests its own copy of the
  values) and sends them again after every world change and when they change, so session state is
  enough; whether retail's server also filtered is not known, and sending the log entries anyway
  costs only bandwidth. Where: `handler/options_handler.ex` (`CombatOptions`,
  `CombatLogDisableOthers`, `CombatLogDisables`). Status: designed.
- **Creature visibility: send at 200 units, forget at 220**, re-check after
  moving 8 units or 1 s. Where: `bezgelor_protocol/creature_view.ex`
  `@view_range`, `@forget_range`, `@sync_distance`, `@sync_interval_ms`.
  Status: designed, to tune (retail's view range isn't known).
- **Player position saved at most every 5 s.** Where:
  `handler/movement_handler.ex` `@position_save_interval_ms`. Status:
  designed.
- **Movement speed, zone and message-rate checks:** see "Trust checks" below
  (the old speed limits of `movement_speed_update_handler.ex` checked a field
  that was never a speed and are gone).
- **Character creation limits:** names 3-24 characters, letters first, up to
  100 customisations, 200 bones in [-10, 10]. Where:
  `handler/character_create_handler.ex`. Status: designed (name rules are not
  the client's).
- **A customisation value the race and sex cannot wear becomes the label's lowest
  value.** A value that no enabled CharacterCustomization row of the race and sex (or
  of race 0) names gives no body visual, so the character entered the world without
  the slots it feeds (an Aurin woman sent Skin Color 19, where she has 1 to 10, had
  no face or skin). Such a value is replaced by the lowest value those rows name for
  the label, at creation and, for characters stored before, when the character list
  is built (the row is saved). A label with no rows for the race and sex is kept as
  sent; bones are never changed. Basis: NexusForever refuses the creation instead
  (`CustomisationManager.Validate`, CreateFailed), which tells the player nothing
  about which option to change; how the client comes to send such values (its
  appearance codes are one way in) is not traced. Where:
  `BezgelorProtocol.Customization`. Status: designed, NF deviation.
- **Character slots: 2 plus the BaseCharacterSlots entitlement (12), counted against the
  realm's characters.** A Signature account is sent the entitlement's maxCount (12, so 14
  slots, the client's own maximum: RewardPropertyPremiumModifier rows 117 and 118); a stored
  count is kept when higher. Creation refuses a character beyond the slots
  (CreateFailed_AccountFull). The count is the realm's characters because the client counts
  the realm's character list; whether retail counted slots per realm or per account is not
  known. Where: `character_list_handler.ex` `account_entitlements/2`, `account_slots/1`;
  `character_create_handler.ex`; `characters.ex` `@max_characters` (14). Status: reference
  (14 and the client's count), designed (per realm).
- **Expected client build 16042**; realm id 1, group 21; the realm list is
  always this one realm. Where: `connection.ex`, `handler/realm_auth_handler.ex`.
  Status: NF-default.
- **Zone call timeout 10 s; at most 20-50 zones start concurrently** (4-8+
  cores). Where: `zone/instance.ex` `@call_timeout`; `zone/manager.ex`
  `@max_concurrent_zone_starts`. Status: designed.
- **Tutorial arkship worlds (1634 Gambler's Ruin, 1537 Destiny) are always
  started** even with no spawn data. Where: `zone/manager.ex`
  `@tutorial_worlds`. Status: designed.
- **One instance per zone** for the open world, instance 1. Where:
  `bezgelor_protocol/handler/world_entry_handler.ex`. Status: designed.

## Trust checks: movement, zone, message rates (bez-6kch, bez-rsud, bez-49xy)

Every limit and tolerance lives in one module, `bezgelor_protocol/trust_checks.ex`
(`BezgelorProtocol.TrustChecks`, defaults overridable per key with `config
:bezgelor_protocol, :trust_checks, movement: [...], rate_limit: [...], zone: [...]`).
The client is open and bots speak its messages, so the server checks what a client
claims (plan `docs/plans/2026-10-22-three-instances-and-bots.md`, 4.5 a, b, h).

- **Modes `:off` / `:log` / `:reject`, default `:log` everywhere for now.** `:log`
  records violations and changes nothing (the limits are designed, not measured
  against retail, and the day-one bot moves and sends far faster than a client);
  `:reject` refuses. Where: `TrustChecks` `mode`. Status: designed, to tune; `:reject`
  waits for real-client sessions in `:log` with no violations.
- **Movement: a distance budget per player** that fills at the allowed speed and
  drains by each move's distance (horizontal plus rise; a fall is free), capped at
  `burst_s` 2 s of movement plus `slack_m` 5 m, with `tolerance` 1.25 on the speed.
  Basis: designed; the budget is measured in server time so a lag stall of up to
  2 s costs nothing, and the cap keeps a standing player from banking a teleport.
  Where: `BezgelorCore.MovementBudget`, `BezgelorProtocol.MovementCheck`. Status:
  designed, to tune from `:log` data.
- **Allowed speed: `run_speed` 10 m/s times MoveSpeedMultiplier** (property 100, from
  the zone's aura-modified value: sprint +50% or +65%, speed pads); multipliers below
  `min_speed_multiplier` 1.0 count as 1 (slows are not enforced). Basis: the player's
  base run speed is not in the extracted tables; 10 is Creature2ModelInfo's common
  `runLand` (4,082 of 4,328 models) and a running player is about 7 m/s (guess, see
  the escort entries); sprint's multipliers are Spell4Effects 1316 / 80529 (+0.5,
  +0.65). Status: guess (base), reference (sprint).
- **Mounted: also times `mount_factor` 2 and MountSpeedMultiplier** (property 191:
  the riding spells, 80530 x1.5); **a ghost: times `ghost_factor` 2.** Basis: guess
  (no mount or ghost base speed traced). Status: guess, to tune.
- **A ClientDash allows `dash_m` 15 m beyond the budget.** Basis: guess (the dash
  spells' distances aren't in the extracted Spell4Effects columns). Status: guess.
- **A dash allowance is granted only when the zone starts the dash's cast** (the
  zone's `{:dash_granted}` to the connection; a dead, mounted, bad-direction or
  out-of-energy dash grants nothing), and allowances do not stack: the budget
  is held to the cap plus one `dash_m` (bez-us1o). Basis: designed (a refused
  dash must not move the player). Status: designed.
- **After a change of the controlled unit (death, resurrection, mount) the next
  position within `reanchor_ms` 5 s is taken as is.** Basis: designed (the client
  jumps between the body and the ghost). Status: designed.
- **What the server moves is not checked:** in-world teleports, taxi and vehicle
  routes, world entry and the zone's forced moves (Gate, knockbacks) move the
  connection's copy of the position, which is the check's anchor. Status: designed.
- **`:reject` puts the player back with the in-world teleport's ending**
  (ServerMovementControlRemove, a server entity command with the last good position,
  ServerMovementControl) and ignores its packets until it acknowledges the control
  (0x0635, sent by WildStar64.exe 0x14057a630 before it hands the unit back), at most
  `relocate_hold_ms`. Basis: the client sequence `Teleport.relocate/2` uses (report
  45). Status: designed (not yet tried with the real client for a correction).
- **Violations are logged as the first of a session with its details, then one summary
  per `summary_every_ms` 10 s, and a session total at logout.** Basis: designed; the
  day-one bot breaks the check on nearly every packet. Status: designed.
- **Zone: the map's WorldZone at the position** (`BezgelorData.ZoneMap`,
  NexusForever MapFileCell.GetWorldZoneId on the client's .area files), looked up again
  after the player moves 2 m. Checked against the captured spawns' `area_id`: Eastern
  88.5% in their zone and 6.4% in its parent or child, Western 89.6% and 4.9%,
  NewCentral 91.2% and 5.2% (`tools/terrain/check_zones.py`); and seven points where a real
  client stood, with the zone the log gives for each (stored, reported by the client, or
  a teleport's), all match. Where: `BezgelorProtocol.WorldZone`
  `@probe_distance`. Status: reference (map), designed (2 m).
- **A client report of a child of the map's zone (parentZoneId, any depth) is taken**
  and kept while the player stays within the parent; **a parent of it is taken** until
  the next lookup gives the map's zone back; any other disagreeing report is logged and
  ignored. Basis: the map knows only the terrain's zones, the client also knows
  interiors such as Surfskitter Cave (1311) under Levian Bay's 1304 (designed compromise:
  a client can claim only a zone it is in or a subzone of it). Without a zone map for the
  world, or `zone: [source: :client]`, the client's report is used. Status: designed.
- **Message rates per connection and family `{per second, burst}`: movement {40, 80},
  cast {30, 60}, chat {5, 20}, interaction {15, 40}, other {30, 100}.** Basis: one real
  client's traffic in `logs/dev.log` (2026-10-17 and 2026-10-22, about 7,400 messages):
  the busiest 1 s and 10 s were movement 29 and 79 (ClientEntityCommand about 8 a second
  while moving), cast 11 and 84 (ClientCastSpellContinuous while a key is held),
  interaction 11 and 12, other 16 and 26 (statistics, reward rotations), chat 1 (only
  emotes; the chat limit is designed, the channel throttles in "Social" stay). Limits are
  2-5 times the busiest second. Where: `TrustChecks` `families`,
  `BezgelorProtocol.RateLimit`. Status: designed from measurement, to tune.
- **`:reject`: 200 messages over a limit within 10 s disconnect** (`flood_drops`,
  `flood_window_ms`; disconnect reason `packet_flood`). Basis: designed. Status:
  designed.

## Persistence: the client first, the database after (bez-7pn)

- **Loot, loot credits, supply-satchel materials, experience (character and
  path), path missions and quest progress are written behind:** the zone tells the client once its in-memory
  state has changed and queues the write on the character's writer, one
  process per character that runs that character's writes in order. A slow
  disk (2026-10-20: single writes 0.4-2.6 s, loot 7 s late) then delays the
  database, not the player. NexusForever keeps characters in memory and saves
  them on a timer; ours is per change, in order, with retries. Where:
  `bezgelor_db/write_behind.ex`; callers `Zone.Loot` (`Inventory.commit/2`
  with `write_behind: true`, `BezgelorDb.Inventory.add_currency_behind/3`,
  `SupplySatchel.save/4`), `Quest.DbStore`, `Path.DbStore`. Status:
  designed, NF deviation.
- **What stays synchronous** (confirmed before the next action): trades,
  mail (sending, taking, cash on delivery), the marketplace, vendor buy, sell
  and repair, every spend of currency, crafting and salvage, quest turn-ins
  (one transaction with their rewards), bag moves and splits, the guild bank
  and the guild registration fee. Each first waits for the character's queued
  writes (`WriteBehind.flush/2`), before it opens its transaction, so it sees
  them and a crash never leaves an item or credits in two places
  (`BezgelorWorld.WriteBehind.NoDuplicateTest`). Status: designed.
- **What a crash can lose:** a node crash loses the writes still queued: in
  normal operation the last few hundred milliseconds of a character's loot,
  credits, experience and quest progress; under heavy disk contention more,
  but batching (below) keeps the queue short. A crash of Postgres or the host
  also loses up to about 3 x `wal_writer_delay` (about 0.6 s) of committed
  write-behind work (asynchronous commit, below); never a synchronous write.
  Logout and a zone change wait for the queue first, so a released character
  is fully written; a clean stop writes the whole queue. Status: user decision
  (bez-7pn: a crash may lose the last few hundred ms of these writes and a few
  telemetry events; bez-jio: asynchronous commit for write-behind only).
- **One transaction per batch: up to 50 jobs or 250 ms of work.** A writer
  runs its queued jobs in one `Repo.transaction`, so a slow disk flushes once
  per batch; a failed job rolls the batch back and its jobs run again one at
  a time. 50 and 250 ms keep a batch's transaction (and the locks it holds)
  short while one flush covers a burst of loot. Where: `config :bezgelor_db,
  :write_behind` (`batch_max_jobs`, `batch_max_ms`). Status: designed, to tune
  (bez-jio).
- **Write-behind transactions commit asynchronously** (`SET LOCAL
  synchronous_commit TO OFF`): Postgres confirms before the WAL is on disk.
  Where: `config :bezgelor_db, :write_behind` (`async_commit`, default true;
  `WRITE_BEHIND_ASYNC_COMMIT=off` in a release). Status: user decision
  (bez-jio).
- **A failed write is retried 5 times**, backoff 200 ms doubling to 5 s, then
  dropped and logged as an error (`[:bezgelor_db, :write_behind, :dropped]`).
  Where: `config :bezgelor_db, :write_behind` (`max_attempts`,
  `base_backoff_ms`, `max_backoff_ms`). Status: designed, to tune.
- **An idle writer stops after 30 s; a flush waits at most 15 s** (then logs
  and goes on). Where: `config :bezgelor_db, :write_behind` (`idle_ms`,
  `flush_timeout`). Status: designed.
- **Write-behind can be switched off** (`config :bezgelor_db, :write_behind,
  enabled: false`, or `WRITE_BEHIND=off` in a release): every write is then
  made at once, in the caller, as before. Status: designed.
- **A clean stop may take up to 180 s** (`TimeoutStopSec` in
  `deploy/systemd/bezgelor@.service`): the sum of the worst case of each step
  (`BezgelorWorld.Application.stop_budget/0`, about 150 s; the write-behind
  drain is 30 s of it, `Writer.shutdown_ms/0`), so systemd never kills the VM
  while it writes the queue. A test keeps the unit file above the budget.
  Status: designed (bez-jio).
- **Telemetry (`game_events`, `event_rollups`) is never on a gameplay
  process or in its transaction:** `Bezgelor.Events.emit/2` only sends to the
  stream's buffer (batched every 1 s or 500 events) and bumps ETS counters
  (rollups, written every 10 s); a crash loses at most that much telemetry.
  Where: `bezgelor_events`. Status: designed.

- **Time played is added every 300 s**, at logout and when the connection ends. A stopped server loses at most that
  much of `/played`. A new level restarts "this level" in the update that stores the level. Where:
  `BezgelorProtocol.PlayedTime`, `BezgelorDb.Characters.set_experience/4`. Status: designed.

## Account security: 2-Step Verification (#21)

Design and evidence: `docs/research/2026-10-11-game-2fa.md`. NF has no
2-Step Verification; the wire behaviour (AuthType 5 keypad,
VerifySecondaryAuth, RegisterVerifiedIp, PageVerifiedIps) is from the
decompiled client, the values below are ours.

- **TOTP: RFC 6238 SHA-1, 6 digits, 30 s, one step of drift either way**
  (the code before and after the current one). Why: authenticator-app
  default, what retail used with Google Authenticator; the client's keypad
  takes 6 digits; one step is the RFC's recommended limit. Where:
  `BezgelorCrypto.Totp` `@period`, `@drift_steps`. Status: designed.
- **Replay protection: a code is accepted only for a time step later than the
  last accepted one** (atomic conditional UPDATE on `accounts.totp_last_step`,
  shared by game and portal, also stored at enrolment). Why: RFC 6238 §5.2.
  Where: `BezgelorDb.TwoFactor.verify/3`. Status: designed.
- **Attempt limit: 5 wrong codes lock code entry for 15 minutes, per
  account, game and portal together**; a replayed code counts as wrong;
  while locked no code is checked. Brute force is then about 480
  guesses/day, ~0.14 %/day with 3 valid codes in 10^6, and the password is
  needed first. Where: `BezgelorDb.TwoFactor` `@max_failures`,
  `@lockout_seconds`. Status: designed, to tune.
- **Locked at game login: LoginFinish refused with STS 3023** (client text
  588395 "This account is currently suspended. Please contact Customer
  Support"). Why: the clearest refusal the client's LoginFinish callback can
  show; 3002 ("Invalid account name or password") would send the player
  chasing the password. Where: `BezgelorAuth.Sts.TwoStep` `@error_suspended`.
  Status: designed.
- **Wrong or timed-out code at the keypad: STS 3002** ("Invalid account name
  or password"), the only refusal text the client's VerifySecondaryAuth
  callback has. The client then returns to its login form. Where:
  `TwoStep` `@error_invalid`. Status: designed (client limitation).
- **Keypad must be answered within 5 minutes, on the same STS connection**:
  the passed second factor is bound to that connection's session (the
  client's second LoginFinish carries no token), never to the account or a
  time window. Where: `TwoStep` `@pending_timeout_s`. Status: designed.
- **Trusted IP ("Remember IP Address"): 7 days, the exact client address**
  (as the auth server sees it), renewed when trusted again; at most 20 per
  account (oldest dropped); forgotten on admin reset. Why: retail's own text
  "Remember current IP for 7 days" (en-US 738437); exact-IP binding is the
  narrowest the client allows (no device id in STS). Where:
  `BezgelorDb.TwoFactor` `@trusted_ip_days`, `@max_trusted_ips`. Status:
  designed (7 days from retail text).
- **Backup codes: 10 codes of 10 characters (50 bits), PBKDF2-HMAC-SHA256
  with 20 000 iterations and a per-code salt; web only** (the game keypad
  takes digits). Earlier SHA-256 hashes of 8-character codes are still
  accepted. Where: `BezgelorCrypto.Totp`. Status: designed.
- **New backup codes need a TOTP code, not a backup code.** Where:
  `SettingsLive` `regenerate_backup_codes`. Status: designed.
- **Admin reset: permission `users.reset_2fa` (Admin and Super Admin)**,
  turns 2FA off and forgets trusted IPs; audit action `user.reset_2fa`.
  Where: `seeds/permissions.exs`, `seeds/roles.exs`,
  `admin/user_detail_live.ex`. Status: designed.
- **Production refuses to start without a 32-byte `CLOAK_KEY`**; dev/test
  fall back to a public key. Where: `config/runtime.exs`, `config/config.exs`.
  Status: designed.
- **Realm game token: single use, 120 s lifetime** (issue #105). The realm
  server redeems the token with one conditional UPDATE
  (`email AND game_token AND game_token_issued_at > now - ttl`, clearing
  both columns), so a captured token cannot be replayed, and two connections
  cannot both win. An expired token is cleared as well (`token_expired`); a
  wrong token clears nothing, so a stranger cannot log the real player's
  token out. The client sees `invalid_token` in both cases. Why: retail's STS
  has a `ConsumeGameToken` request next to `RequestGameToken` (decompiled
  STS client strings), i.e. tokens were consumed; NexusForever keeps the token
  until the next login. 120 s covers the client's STS-to-realm hop with room
  for a slow connection; the client asks for a fresh token on each connect.
  Where: `BezgelorDb.Accounts.consume_game_token/3`,
  `config :bezgelor_db, :game_token_ttl_seconds`, migration
  `game_token_issued_at`. Status: designed, to check in the client (reconnects).
- **Signing in needs a verified email (2026-11-29).** An account made by the
  website sign-up cannot sign in until the link in its verification email is
  clicked. Website: refused after the password with a plain message and a
  "Send the verification email again" form (3 per address per hour, the same
  answer for any address). Game login: refused at LoginStart, before the
  password proof, with STS 3320, which the client shows as text 758613 ("The
  email address associated with this NCSOFT account has not yet been
  verified..."); no session key or game token, and the answer does not depend
  on the password. Accounts that existed before were marked verified by the
  migration `grandfather_email_verification`; accounts made with
  `Accounts.create_account/2` (administration, tests, bots) are verified; an
  administrator with `users.reset_password` can mark an account verified
  (audit action `user.verify_email`). Why: against mass account creation;
  3320 is the client's own code for this refusal. Where:
  `BezgelorDb.Accounts.check_email_verified/1`,
  `BezgelorAuth.Sts.Handler.AuthHandler`, `BezgelorPortal.Auth`,
  `BezgelorPortalWeb.LoginLive`. Status: designed.
## Economy

- **Storefront mode toggle** (`config :bezgelor_world, :storefront_mode`),
  defaulting to **paid**, with currency granted by GM command; service tokens
  work the same way. Status: user decision, now implemented (see "Storefront,
  reward tracks and daily login" below).

## Trade (player to player)

`docs/research/2026-10-11-trade.md`. NexusForever has the 13 messages and no
trade. "Rules" is `BezgelorWorld.Trade.Rules`, "Core" the state machine
`BezgelorWorld.Trade.Core`, "Server" the per-pair process
`BezgelorWorld.Trade.Server`. Tunable values are under
`config :bezgelor_world, :trade, key: value`.

- **Lock and accept are the client's one Commit message.** The first Commit
  locks a player's offer, the second player's Commit accepts and runs the
  exchange; a repeated Commit from a locked player takes it back. The client
  has no other message (its button reads "Commit", then "Accept" once the
  partner has committed). Where: `Core.commit/2`. Status: designed from the
  client's Lua and unpack handlers.
- **Any change to either offer unlocks both players.** The client clears both
  commit flags itself on every item and money message; the server also sends
  the two `...UnCommitted` results first so the flags can't disagree. Where:
  `Core.unlock_and/2`. Status: designed.
- **Terminal results carry the Cancelled bit.** The client frees its trade and
  fires `P2PCancelTrade` only when the bit is set (decoded handler), so every
  ending (decline, cancel, range, logout, success) sets it. Who is told: a
  decline goes to the initiator only; a cancel, range, death, combat, zone
  change and timeout to both; a logout to the partner only. Where:
  `Core.cancel/3`, `Core.decline_invite/2`. Status: designed.
- **Result codes for endings**: cancel, death, combat, timeout: PlayerCanceled
  (2); range, zone change, target gone: MissingPlayer (5); logout: PlayerLogOut
  (1); a start refused for the initiator's own state: ErrorInitiating (0,
  the client's error dialog); refused for the target's: TargetNotAllowedToTrade
  (17, "Trading is disabled for that player"); target in another trade:
  TargetBusy (16). The client prints "Trade failed." in system chat for all of
  these except 3, 6 to 9 and 18, and "Trade completed successfully." for 11.
  Where: `Core`, `Server.check_start/3`. Status: designed.
- **An item the server refuses to add gets ErrorAddingItem (14) without the
  Cancelled bit**, so the window stays open (the client shows "Trade failed.").
  Where: `Server.refuse_request/4`. Status: designed.
- **Trade range: invite within 15 m, cancel beyond 25 m, checked every
  second** (and once more at the exchange). The client has a TargetRangeMax
  check of its own but no number in its tables; mail's 20 m
  (GameFormula 237) was the nearest precedent. Where: `Rules` `:invite_range`,
  `:cancel_range`, `:probe_ms`. Status: designed, to tune.
- **An unanswered invite expires after 30 s; an open window with no activity
  closes after 10 minutes.** Where: `:invite_timeout_ms`, `:idle_timeout_ms`.
  Status: designed, to tune.
- **Death, entering combat and leaving the zone (teleport, relog) cancel an
  open trade, and a trade can't start in those states.** The client has
  P2PTradeError_InCombat / _Dead but no server rule is known. Where:
  `Server.failure/2`, `Zone.TradeHooks`. Status: designed.
- **Players of the two factions can't trade** (the client has
  P2PTradeError_TargetFaction). Where: `Server.check_start/3`. Status:
  designed (period knowledge: Exiles and Dominion couldn't trade).
- **A player who has the initiator on their ignore list isn't invited**: the
  initiator gets TargetNotAllowedToTrade. Where: `Server.ignoring?/2`. Status:
  designed.
- **Soulbound items can't be traded**: an item row with `bound` set, or an Item2
  `bind_flags` with bit 0x08 (mask `:bop_mask`). The bits aren't named in any
  table we have; sampling Item2 shows 0x08 on PvP and boss gear (bind on
  pickup) and 0x10 on crafted and bind-on-equip gear, which therefore trades
  until equipping sets `bound` (nothing sets it yet). Where: `Rules.tradable/1`.
  Status: designed, **basis weak: check in the client (see the research doc)**.
- **Soulbound items can't be mailed, auctioned or put in the guild bank** (bez-ckm1):
  the same test as trade (`Trade.Rules.soulbound?/2`): the row's `bound`, or the
  Item2 bind-on-pickup bit 0x08. Basis: the client's own gates refuse anything
  that is not always or account tradeable (Mail.lua 1054/1103, GuildBank.lua
  460) and the auction house lists only items that are not soulbound
  (MarketplaceCommodity.lua 308); bind-on-pickup binds when looted (the
  ServerLootBindOnPickup dialog). Items bound before this rule are caught at
  the check, so the data needs no change. Where: `Mail.Rules.check_send/2`,
  `Marketplace.Rules.auctionable?/1`, `Guild.Bank` deposit. Status: designed,
  with the same basis as trade. Evidence: the archived item pages in the ground-truth
  cache show "Bind on pickup" on all 125 items that have 0x08, and on 5 items whose
  flags are only 0x00 or 0x01, which is unexplained. None of the 130 pages carries
  0x10 (no archived page shows bind on equip). The client names no bit, so the bits
  are not confirmed in the client; the in-game check is still pending. Bind on equip
  (0x10) is not refused here.
- **Quest items can't be traded**: any item a quest pushes (Quest2
  `pushed_itemId*`) or collects (QuestObjective type 4 `data`). Where:
  `Rules.quest_items/0`. Status: designed.
- **Items the tables don't know can't be traded.** Where: `Rules.tradable/1`.
  Status: designed.
- **Limits**: 8 items and 2147483648 credits per player are the client's own
  constants (`knMaxTradeItems`, `knMaxCopperTrade`); not designed, listed so
  the config keys aren't mistaken for tuning. A credit offer is clamped to the
  player's balance (as the client's cash box does). Where: `Rules.max_items/0`,
  `Rules.max_credits/0`, `Server.handle_request/3`. Status: client constants.
- **Offers live in memory, not in the database.** The exchange is one
  transaction at the end, so a restart or crash cancels the trade with nothing
  half done (the `:trade` inventory container stays unused). Where:
  `Trade.Server`, `BezgelorDb.Trades`. Status: designed.
- **Items change owner in place and are never merged into the receiver's
  stacks.** The inventory row keeps its id (the guid both clients know), its
  durability and enchantment, and goes to the receiver's first free bag slots
  (as mail attachments do). Where: `BezgelorDb.Trades.land!/3`. Status:
  designed.
- **Room for the exchange counts the slots a player's own outgoing items
  free**, so a one-for-one swap works with two full bags. Where:
  `BezgelorDb.Trades.placements!/3`. Status: designed.
- **A refused exchange keeps the window open where the players can fix it**,
  with both unlocked: a full bag tells that player ("inventory full") and
  changes nothing; an item that moved, was used or changed size since it was
  offered is dropped from the offer; credits spent since are reset to zero in
  the offer; a clash with another write is retried by pressing Commit again.
  Anything else (a database error) cancels with DbFailed (13). Where:
  `Core.refused/2`. Status: designed.
- **The Add Item wire value is read as the item's guid (its database id)**; a
  value that is no item's id and below 1024 is read as a bag slot, in case the
  client sends its inventory location. Where: `Server.offerable/2`. Status:
  designed, to confirm in the client.
- **Item economy events are per item id and quantity; currency is one net
  event per player** (credits received minus credits given), all with
  source or sink `trade`, the `trade_id` and the counterparty. Where:
  `Server.deliver_exchange/3`. Status: designed.
- **Trade ids** are milliseconds since the epoch times 1024 plus 10 bits of
  counter, so they are unique across restarts and fit a bigint (the event
  stream's subject id). Where: `Trade.trade_id/0`. Status: designed.

## Instances, dungeons and raids

The per-instance choices live in `docs/dungeons/`, `docs/raids/` and
`docs/world-bosses/`, where every fact is labelled reference, derived or
guess. Cross-cutting choices are listed here.

- **Bosses and objective objects spawn on their objective's WorldLocation2
  anchor** (the `worldLocation2Id` of the PublicEventObjective that kills or
  uses them), facing the anchor's yaw. Basis: the anchors sit where the
  objective marker shows; the client has no spawn list. Where:
  `docs/dungeons/*.md`, `priv/data/instances/*.json` (spawns with
  `source: guess`). Status: to tune in the client.
- **Trash pack layout: members evenly spaced on a circle of radius 3-4 units
  (0 for a single mob) around a guessed pack centre**, all facing yaw 0. Basis:
  placeholder until each pack is placed from video. Where: `PACKS` in the
  instance JSON (spawns with a `pack` field). Status: to tune.
- **Instance start position** when no `map_entrance` row exists: a pair of
  coincident, otherwise unreferenced WorldLocation2 rows (NF's two-team
  pattern), else a quest-receiver or "gather" anchor at the start of the map.
  Basis: NF `map_entrance` rows for expeditions point at such anchors. Where:
  `entrances` in the instance JSON. Status: to tune.
- **Yaw convention: WorldLocation2 yaw 180 faces +z.** Basis: the four
  Thundercall Channeler anchors around Blade-Wind (WL28625-28628) all face him
  under this reading. Where: `docs/dungeons/stormtalons-lair.md`; the JSON keeps
  the raw quaternion yaw. Status: to confirm in the client.
- **Interrupt armor: the client's InterruptArmorThreshold value is the number of
  interrupts needed, i.e. the guides' "IA" plus 1** (Stormtalon's Static Wave:
  client 3 normal / 5 veteran, guides 2 / 4). Basis: the one case where both
  are known. Where: encounter `interrupt_armor` notes. Status: to confirm with
  F2 interrupt armor.
- **Source precedence when sources disagree: client tables, then the 2015
  Reloaded patch notes, then the 2014 guides; for thresholds, the normal-mode
  wiki for normal and Dulfy for veteran.** Basis: the client is the last live
  build; Reloaded retuned most dungeons. Where: every dungeon doc. Status:
  designed.
- **Boss ability cadence where no source gives one** (the Spell4 rows have no
  cooldown; the AI schedules them): filler abilities every ~8 s, signature
  abilities every ~20 s, phase abilities only on their trigger. Basis:
  placeholder in line with guide videos' feel. Where: encounter `phases`
  rotations marked guess. Status: to tune per boss.

### Dungeons as built (Stormtalon's Lair first, 2026-10-12)

Research doc `docs/research/2026-10-12-stormtalons-lair.md`; per-boss values
are in `stormtalons-lair.json` (`script` blocks, labelled) and
`docs/dungeons/stormtalons-lair.md`.

- `Instanced content does not respawn: research spawns get respawn_time_ms 0` — retail dungeon trash stayed dead for the run; the template's 300 s placeholder would refill a cleared dungeon — `Zone.InstanceHooks.spawn_def/2` — designed
- `A research spawn without a captured faction takes its Creature2 factionId (and so does a script spawn without one, except doors and portals)` — the research JSON has no capture; without it every dungeon creature fell back to faction 219 (friendly) and could not be attacked — `Zone.InstanceHooks.spawn_def/2`, `Zone.ScriptHooks` spawn, `CreatureProperties.faction/1` — derived (Creature2.factionId)
- `Interrupt armor -1 means it can't be interrupted: every interrupting CC is blocked and no point is spent` — the client's own value for that (Spell4 63627 Storm Shield sets InterruptArmor -1); bosses outside their interrupt windows (Aethros, Stormtalon, Blade-Wind's barrier phase) — `Spell.InterruptArmor.blocks?/1, hit/2` — designed reading of a client value
- `A creature's telegraph whose TelegraphDamage.targetTypeFlags has 0x2 is placed on the spell's target (the target's position when the cast starts; a proxy's at its hit target)` — the flag is 1 on every cone and ring around a boss and 2 on every circle that lands under a player in Stormtalon's Lair (Lightning Strike, Torrent, Lightning Rod); placing them on the caster made those abilities hit the boss's feet — `Spell.Caster.telegraphs/3`, `Zone.ScriptHooks` creature_cast — designed reading (client test)
- `Dungeon medal by the group's medal points (every succeeded objective's medalPointValue): bronze 1500, silver 6000, gold 7600 for Stormtalon's Lair` — the client scores every objective but the thresholds are not in the tables read; bronze = the three bosses, silver adds the 40-minute timer bonus and the base kills, gold adds four optionals or challenges — `public_event_dungeons.json` (145 `thresholds`), `PublicEvent.medal_tier/2` (`medal: :points`) — guess
- `A dungeon's challenges (no deaths, no tornado, ...) succeed at the end unless the map script failed them` (hold_unless_failed, now for any event, not only `medal: bonus`) — they are "don't" objectives with no count — `PublicEvent.finish_out` — designed
- `Optionals revealed progressively at launch are active from the start: the Pell kills (557, 843), the prisoner cages (464), the launch pads (559), the base kills (5343) and every challenge; the miniboss objective opens when Blade-Wind dies` — the order of reveal is not recorded; the walkthrough says the miniboss is revealed after Blade-Wind — `public_event_dungeons.json` (145 `bonus`), `Scripts.StormtalonsLair` — guess
- `Each boss's objective is completed when it dies even if the event's order was skipped (activated, then advanced)` — the event opens bosses in order; without collision a group can reach a later boss first — `Scripts.StormtalonsLair.ensure/2` — designed
- `Stormtalon is not spawned until a player enters the arena volume (WorldLocation2 12736, r25) after Aethros is dead; he appears on the arena floor, not on the perch 8 m above` — reference: he drops from an egg when the summoning starts (objective 540); no terrain on the server for a drop — `Scripts.StormtalonsLair`, `StormtalonsLair.ArenaTrigger` — guess
- `One miniboss per run, picked at random on load; the other and its treasure are despawned` — reference ([SL]) — `Scripts.StormtalonsLair.pick_miniboss/1` — reference (random pick designed)
- `Doors: each boss's door opens when it dies; Aethros's entrance closes while he fights and opens on a wipe or his death` — the door creatures and their objectives are derived, the behaviour a guess — `Scripts.StormtalonsLair` — guess
- `A completed Tempest (Aethros) or Static Wave (Stormtalon) kills every player in range (70-200 m)` — reference: both wipe the group; the spells' own coefficients (2.0 and 4.0) would not at our numbers — `StormtalonsLair.Aethros`, `StormtalonsLair.Stormtalon` (`{:hurt, ..., 10_000_000}`) — reference behaviour, designed means
- `Blade-Wind's Lightning Strike breaks a Channeler's barrier when it lands within 6 m of it (the 5 m circle plus a 1 m margin), 2 s after the cast starts; only phase-2 strikes count for Stormchaser` — derived circle and cast time (TelegraphDamage 1829, Spell4 38751); the margin and the phase rule are guesses — `StormtalonsLair.BladeWind` — guess
- `Static Wisp rings per Channeler death: 2 at 24 m, 5 at 32 m, 1 at 6 m, 1 at 14 m, patrolling at 4/5/2/3 m/s; a touch (3.5 m) casts Jolt 39916 at most every 3 s per player` — counts reference ([BW], [DU]); radii, speeds and the touch cooldown guesses — `StormtalonsLair.BladeWind`, `StormtalonsLair.StaticWisp` — guess
- `Gusts of Aethros: 3, spawned 15 m around him; the group is pushed (no loading screen) to WorldLocation2 28443 when they die, and he channels Tempest where he stands` — count reference ([AE]); the pull target derived (Spell4 45341); his move to the back of the room is not built — `StormtalonsLair.Aethros` — guess
- `Aethros Twisters after the second Tempest: 2, sweeping the rows z 183 and z 246 at 5 m/s; a catch (4 m) casts Twister 39648 at most every 2 s per player` — reference: tornadoes sweep both side walls; lanes, speed and cooldown guesses — `StormtalonsLair.Aethros`, `StormtalonsLair.Twister` — guess
- `Static Wave and Eye of the Storm thresholds on normal: 87% / 61% / 50% (the veteran guide's 87/61 and the wiki's 50%)` — no normal-mode numbers in any source — `stormtalons-lair.json` (stormtalon `phases`) — guess
- `Static Charge: Lightning Storm at the 5th stack, then the stacks reset` — reference ([ST]); counted from the casts' executions — `StormtalonsLair.Stormtalon` — reference
- `Intro rush zealots keep their Creature2 faction 587 (neutral): they don't rush the group on their own` — derived faction; the rush AI is not built (enhancement issue) — `stormtalons-lair.json` — derived (open question)
- `Telegraph shapes Ring (1) and Cross (3) hit: a ring is the band between param00 and param01; a cross is two centred arms param00 wide and param02 long at right angles (full sizes)` — NF hits nothing with them, so Static Wave, Lightning Rod and Thunder Cross hit nobody; Thunder Cross's 34 m cross continued by 10 m tiles centred at 23, 35 and 47 m fits full sizes (a square of NF's reading, ±param00 by ±param02, would be twice that: client check) — `BezgelorCore.Telegraph.inside?/3` — designed reading (client test)
- `A creature keeps pace with its target only while the target moves away; one closing in no longer drags it backwards` — the keep-pace rule (2026-10-11 client test) followed the target's velocity whatever its direction: a tank running in pushed a boss across the room (found with the encounter simulator) — `Zone.CreatureCombat` (`moving_away?/3`) — designed (fix)
- `A multiphase spell's telegraphs belong to phases like its effects (TelegraphDamage.phaseFlags bit = the execution's phase; 0xFFFFFFFF all)` — Static Wave's ten rings close in one per second and Thunder Cross's X grows outwards; without it every ring hit at every step — `Spell.Caster` (execution, `CastMethod.in_phase?/2`) — designed reading of the client table
- `Static Wave starts when Thunder Call executes (39633 proxies 39681); its interrupt window (armor 2 normal / 4 veteran) and its 10.3 s fuse start then; if Thunder Call didn't execute within 2.6 s the wave is cast directly` — derived proxy; the fallback is designed — `StormtalonsLair.Stormtalon` — derived / designed
- `Boss damage scale on normal: 0.08 for Blade-Wind, Stormtalon and both minibosses, 0.05 for Aethros; health 117,600 (Blade-Wind, the reference value), 220,000 (Aethros), 650,000 (Stormtalon), 260,000 (each miniboss); veteran untuned` — the encounter simulator: at 1.0 the client's CreatureLevel x Group Prime damage killed a level-20 group in quest gear within 20-90 s whatever it did (GitHub #169; the 2026-10-13 rerun after the Kraggar level fix for adds found no change). The health values of the other three bosses were raised from the reference (137,300 / 170,500 / 128,375) because the bots have unlimited resources (GitHub #171) and killed them in 0:36-2:28; the new kills (Blade-Wind 2:30, Aethros 3:08-3:13, Stormtalon 3:19-3:55, minibosses 1:08-1:27) sit in the retail guesses (estimated from normal-mode video lengths and descriptions). Revisit all of them when the resource model lands — `stormtalons-lair.json` (`tuning`) — designed (sim-tuned, client test)
- `Thunder Cross every 30 s (first at 15 s), not 20` — with the X growing to 52 m it lands on the group every time it is not interrupted; 30 s leaves the barrier phase readable — `stormtalons-lair.json` (blade_wind) — guess
- `Thundercall Channeler health 24,000 on normal (client formula 59,493, Jabbithole 70,956)` — at 30,000 the Blade-Wind kill took 2:46-3:27 in the simulator, over its retail guess of 2-3 minutes; at 24,000 it takes 2:30 — `StormtalonsLair.Channeler` — designed (sim-tuned)

## Instanced maps (F4) and world entry (F7)

The instance machinery (`BezgelorWorld.Instances`, `Instances.Rules`,
`Instances.Directory`, `Instances.Manager`; docs/research/2026-10-11-instances.md).

- **Instanced world kinds: World.tbl `type` 1 expedition, 6 adventure, 9 raid,
  10 micro (quest micro-instance), 11 dungeon, 3 PvP, 5 residence, 2 community,
  7/8 warplot; everything else is open world.** Basis: NF `MapFactory` makes 1,
  6, 11 content instances, 3 PvP and 2/5 residence instances; 9 (every raid map:
  Genetic Archives, Datascape, Red Moon Terror, ...), 10 (`...MicroInstance`
  maps) and 7/8 (warplot maps) are named in the client's World table but NF
  leaves them plain maps. The instance data's `kind` wins when present. Where:
  `Instances.Rules` `@world_types`. Status: NF deviation (9, 10, 7, 8).
- **Group size when the instance data has none: 5 for expeditions,
  adventures, dungeons and micro-instances; 20 raids; 40 PvP and warplots; 50
  residences and communities.** Basis: WildStar's five-player group content and
  20-player raids (the research's `group_size`); the rest are placeholders
  until matching and housing set them. Where: `Instances.Rules` `@max_players`.
  Status: designed (PvP/housing to tune).
- **Map locks: one instance per group (or per player outside a group), world
  and difficulty; it lasts while the instance does.** Basis: NF keeps a solo
  lock per character and world and leaves the group lock a TODO; WildStar groups
  shared their instance. Where: `Instances.Directory.resolve/3`. Status: NF
  deviation (group locks; locks end with the instance instead of living
  forever in memory).
- **Lockouts: only worlds whose instance data says so (raids, weekly); a
  character is saved when an encounter boss dies while it is inside; saved
  characters can only enter their saved instance (InstanceDifferentSavedInstance
  otherwise), which comes back with its defeated bosses left out.** Basis: the
  raid research ("weekly ... any boss or miniboss kill saves",
  wildstar.fandom.com/wiki/Raid); dungeons, adventures and expeditions had no
  lockout. Where: `Instances.Manager` `{:encounter_defeated, ...}`,
  `BezgelorDb.Instances.save/2`, `Zone.InstanceHooks`. Status: designed on
  reference (NF has no lockouts).
- **Reset time: weekly Wednesday 10:00 UTC, daily 10:00 UTC**
  (`config :bezgelor_world, :instance_reset, weekday: 3, hour: 10`). Basis: the
  research's "weekly, Wednesday 2am PST" (= 10:00 UTC); the daily hour is
  chosen to match. Where: `Instances.Rules.reset_at/2`. Status: reference
  (weekly), designed (daily).
- **An empty instance unloads after 600 s.** Basis: NF `MapConfig.GridUnloadTimer`
  default. Where: `Instances.Rules.empty_unload_ms/0`
  (`:instance_empty_unload_ms`). Status: NF-default.
- **Instance creation limit: 10 per character per hour** (GM commands and the
  portal bypass it). Basis: NF `MapConfig.MaxInstances` and its 60-minute count
  reset; refused with InstanceLimitExceeded (0x6E). Where:
  `Instances.Rules.creation_limit/0`. Status: NF-default.
- **An entry reservation (a player loading into an instance) holds 120 s;**
  it keeps the instance from unloading and counts towards its size. Basis:
  long enough for a slow load screen. Where: `Instances.Rules.reservation_ms/0`.
  Status: designed.
- **Relogging inside an instance puts the player back in it if it still
  runs, the player may still enter it (its owner, or in its group) and the
  logout was less than 30 min ago; otherwise at its return location.** Basis:
  NF puts a relogging player back through its solo lock (or the match lock)
  with no time limit; WildStar removed long-disconnected players from group
  content. Where: `BezgelorWorld.Instances.login_spawn/2`,
  `Rules.relog_grace_ms/0` (`:instance_relog_grace_ms`). Status: designed.
- **Return location: the open-world spot the player entered from; without
  one, the instance data's open-world entrance, then the bind point, then the
  faction's start.** Basis: NF's content maps return to the position captured
  when joining a match and have a TODO (returning null) otherwise. Where:
  `BezgelorWorld.Instances.exit_location/1`, `default_return/2`,
  `character_instance_returns`. Status: NF deviation (fills NF's TODO).
- **Instance start without a start entrance in the data: the world's
  lowest-id WorldLocation2.** Basis: placeholder; every instance with research
  has a start. Where: `BezgelorWorld.Instances` `fallback_entrance/1`. Status:
  guess.
- **Pending removal (left the instance's group): 30 s, then the server
  teleports the player out; rejoining cancels it.** Basis: GameFormula 1123
  dataint0 (30000 ms), the client's own countdown; NF `EnqueuePendingRemoval`;
  the server does the teleport (the client's expiry only closes the window).
  Group membership is checked every second. Where: `Instances.Manager` tick,
  `Directory.group_check/4`. Status: client value; 1 s check designed.
- **Resets (ClientResetInstances / ClientResetSingleInstance): the group
  leader (or a player outside a group) resets the bound instances nobody is
  in or loading into; one ServerInstanceResetResult, success only if every one
  was reset (world id 0 for "all"); refused ones get ServerInstanceResetFailed.**
  Basis: the client's group frame enables "Reset instances" only for the leader
  outside an instance; one `OnInstanceResetResult(bool)` per request. Where:
  `BezgelorWorld.Instances.reset/2`. Status: designed on the client UI.
- **Instance portal types: InstancePortal.instancePortalTypeEnum 0 opens the
  game mode dialog, 1 transports straight in, 2 and 3 lead out.** Basis: the 241
  rows: type 0 are the dungeon/adventure "Enter" portals and Sim Cores, 1 the
  transports and shiphand terminals, 2 the "Out" portals paired with type 0, 3
  "Return to Nexus" / escape exits. Where: `BezgelorWorld.Instances.portal/1`.
  Status: derived (to confirm in the client).
- **A portal of type 0 or 2, or a portal object with no row, is used by walking
  into it (within 3.0 units); the client clicks only types 1 and 3.** The client
  gives a unit its "InstancePortal" activation (entry 0x24 of the activation table
  at 0x140c48150, cursor "Instance", range 6) only when the Creature2's
  `instancePortalId` row has `instancePortalTypeEnum` 1 or 3 (WildStar64.exe
  0x140479d06), so right-click and F send nothing for Stormtalon's Lair In and Out
  (23700, 23701), the Combat Training Room teleporters (71103, 71122, 71123, 71124:
  rows 230-233, type 0) or the room's way out (70970, no row). The server uses such a
  portal when the player steps into it, under the Eldan Teleporters' rule (not for a
  player who arrives on it; again after stepping off), and not while the player's
  quest state hides it (71103 shows only with 10037 or 10069). The radius is half the unit's hit radius
  (see "Walk-in pad trigger radius" under "Instanced maps"; it was 3.0, the WorldLocation2 radius, until 2026-10-23). Test report
  2026-10-21 (10037: "it didn't take me anywhere"). Where: `Zone.PortalPads`
  (config `:portal_pads`), `Connection` `{:use_portal, unit}`.
  Status: derived (no click) / designed (walking in, the radius).
- **A walk-in pad the client shows dim does not take the player in.** Creature2 gives a
  unit up to five animation priorities (`modelSequenceIdAnimationPriority00`-`04`), each
  under a prerequisite (`prerequisiteIdPriority00`-`04`, 0 none); the client copies both
  lists into the unit's creation data (WildStar64.exe 0x140485490, Creature2 +0x274 and
  +0x288) and the unit plays the first sequence whose prerequisite holds. The Combat
  Training Room teleporters play AP_State0_Idle (1118, lit) under their quests'
  prerequisite and AP_State2_Idle (1122, dim) otherwise: 71123 Exile Healing under
  38064 (10043 or 10072 accepted), 71124 Exile Tanking under 38063 (10070 or 10071),
  71122 Dominion Healing under 38062 (10073 or 10074), 71103 Dominion Tanking under 38061
  (10037 or 10069). The rule, for every walk-in pad: a pad with a conditional animation
  priority fires only while the first priority that holds is a conditional one (the client's
  lit look), and only when every such prerequisite is one the server reads from the quest
  log (`Zone.VisibilityGates.quest_gate?/1`; another pad fires as before). The same rule
  makes the Augmentor's Teleporter of the Defile (70314, Initialization Core Y-83) usable
  only once 9960 is completed (1120 under 37335). Test report 2026-10-22 (with 10043 turned
  in, the dim Tanking pad took an Exile Medic in). Where: `Zone.PortalPads` `lit_rule/1`,
  `lit?/2`. Status: derived (the condition is the client's look, read from its own tables);
  that a dim pad does nothing is the project's expectation, not checked against retail. The
  client function that picks the sequence was not located; the reading is the one the
  Flingatron wreck and the Signal Flare (`Scripts.CallOfTheGuardian`,
  `PlayerQuests.checklist_shown?/3`) already rest on.
- **The client's click on a type 1 or 3 portal is not ClientEntityInteract 0x24.**
  The activation's handler (0x14039d4a0) casts the unit's activate spell when it has
  one (the transports to Fragment Zero and the Steady Traveler: 78150, 78151, 30475)
  and otherwise sends ClientActivateUnit (0x00B3); NexusForever names 0x24
  InstancePortal but no client path sends it for a portal. The server still answers
  ClientEntityInteract 0x24 (tests, the bots) and does not yet take either click
  through a portal. A click on a type 1 or 3 portal, with its activate spell (the spell's
  Activate effect, or the client's interaction window answered yes) or without one, sends the
  connection `{:use_portal, unit}`, which runs the same path as 0x24 (`Instances.portal_interact/2`:
  reach, level, dialog). Where: `Zone.PortalPads.activated/6`, `Zone.Instance` (`portal_activated/3`).
  Status: fixed (bez-42c), tested in `portal_pads_test.exs`; not checked against the game client.
- **Portal destinations come from the instance data's entrances
  (`creature_id`, `instance_portal_id`); a portal not in the data is refused
  (InstanceNotFound).** Basis: the client tables don't say where a portal
  leads (server data). Where: `BezgelorData.Instances.portals/0`. Status:
  derived per instance; others open.
- **Portal level check: below InstancePortal.minLevel is refused
  (InstanceWrongLevel); above maxLevel is allowed (rallied down).** Basis: the
  client tooltip's level range and the dialog's rally option. Where:
  `Instances.Rules.level_ok?/2`. Status: designed.
- **Game mode dialog: Normal and Veteran offered (Veteran only for raids);
  prime levels 0..World.primeLevelMax for everyone (prime unlocks aren't
  tracked); ScalingLevel is the instance data's normal creature level.** Basis:
  the client's dialog fields; no prime progression yet. Where:
  `Instances.Rules.game_mode_dialog/4`. Status: designed.
- **WorldForcesLevelScaling is set for veteran runs and rallied normal runs.**
  Basis: the dialog hides the rally toggle and "forces" it for veteran. Where:
  `Instances.Rules.settings/1`. Status: designed (scaling itself not applied
  yet).
- **Instance creatures at the research's levels: `level.normal_creature_level`
  (veteran: `veteran_creature_level`) as the spawn's level stat.** Basis: the
  research's level block. Where: `Zone.InstanceHooks.spawn_defs/2`. Status:
  derived.
- **Evil from the Ether spawns all of the NF capture at once** (its 25 event
  phases aren't imported). Basis: the converter drops `entity_event`. Where:
  `evil-from-the-ether.json` `spawn_source`. Status: designed (phasing later).
- **Open worlds start at boot; instanced worlds only on entry (GitHub #54).**
  Basis: open worlds' world bosses and events live in their zone process;
  instances are per group and short-lived. Where: `Zone.Manager.initialize_zones/0`.
  Status: designed.
- **A world's supervisor stops with its last instance.** Basis: no process left
  behind for worlds nobody is in. Where: `Zone.InstanceSupervisor.stop_instance/2`.
  Status: designed.
- **F7: the player's own ServerEntityCreate carries its BaseHealth (class,
  level, equipment) at full health; the 200 + 50 per level formula is only a
  fallback.** Basis: the zone already set health from PlayerProperties on
  entry. Where: `MapEntry.entity_spawn/3`, `ServerEntityCreate.from_character/2`.
  Status: replaces a placeholder.
- **F7: world entry no longer sends the player's own ServerEntityCreate again**
  (the map entry did). Basis: NF sends it once (`AddVisible(self)` in
  `OnAddToMap`). Where: `WorldEntryHandler`. Status: NF parity (was a
  duplicate).
- **F7: the inbox is sent again on every map entry, without the new-mail
  chime.** Basis: NF `MailManager.SendInitialPackets` on every add-to-map
  (NF sets NewMail every time); ServerChangeWorld resets the client's player
  data. Where: `Mail.Service.login/2`. Status: NF deviation (no repeated
  chime).

## Zone scripting (F3) and encounters

The scripting layer's own choices (`BezgelorWorld.Script`, `Zone.Scripts`,
`Zone.ScriptHooks`, `Script.Encounter`, `Scripts.WorldBoss`); research doc
`docs/research/2026-10-11-scripting.md`.

- `A creature without a captured spawn display (script spawns: holdout waves, adds, event units) shows one Creature2DisplayInfo of its Creature2 display group, picked by weight per spawn; its outfit likewise from its outfit group` — Creature2 names groups (Creature2DisplayGroupEntry, Creature2OutfitGroupEntry), the entity packet carries an info id; NF's PetEntity resolves the group the same way (first entry). Sending the group id drew these creatures as the client's placeholder symbol — `BezgelorData.Store.display_info_for_group/2`, `Zone.Creatures` template — designed (the weighted pick; 11,726 of 12,164 groups have one entry)
- `A script that fails 5 times within 60 s is disabled (timers cancelled) until the scripts are reloaded` — keeps a broken script from flooding the log or retrying every tick; NF only logs each exception — `Zone.Scripts:@quarantine_errors, @quarantine_window_ms` — designed (NF deviation)
- `Actions that cause hooks nest at most 8 deep; deeper hooks are skipped with a warning` — guards against two scripts signalling each other forever — `Zone.ScriptHooks:@max_depth` — designed
- `25 recent errors and 100 recent actions kept per zone instance` — enough for the portal and tests, bounded memory — `Zone.Scripts:@max_errors, @max_log` — designed
- `The encounter format grew for dungeons (all additive): a value written as {"normal": a, "veteran": b} is resolved when the spec is parsed for a creature's difficulty; abilities and phases may be limited to a difficulty; an ability may repeat (burst), only run actions, or put a hazard under every player (all_players); a phase's actions may schedule the next phase (set_phase_after); a boss may name its own Moment of Opportunity spell (moo_spell); trash may silence encounter.* events (events: false)` — dungeon bosses differ by difficulty in spell ids, thresholds, interrupt armor and phase lists, and their fights have timed interludes — `Script.EncounterSpec`, `Script.Encounter` — designed
- `Map scripts' on_add_to_map fires for players and for creatures scripts spawn, not for the zone's static spawns` — a large world has 20,000+ static spawns; creature scripts have their own on_load/on_add_to_map. NF fires it for every grid entity — `Zone.ScriptHooks.zone_loaded/2` — designed (NF deviation)
- `Creature range checks (on_enter_range / on_exit_range) run every creature tick (250 ms), only for scripts that declare range:` — NF checks on grid updates; 250 ms is the zone's AI granularity — `Zone.ScriptHooks.creatures_ticked/4` — designed
- `Combat transitions are seen by comparing a scripted creature's AI state between ticks; combat -> idle within one tick counts as evade then reset` — CreatureCombat evades and arrives home in the same tick when combat ended where it started — `Zone.ScriptHooks.sync_creature/4` — designed
- `on_login fires when the player enters without a pending teleport` — NF Player.OnLogin when PreviousMap is null — `WorldEntryHandler` (`character.login`) — NF-equivalent
- `Zone-entry cinematics are sent right after ServerPlayerEnteredWorld` — NF sends them during loading (OnAddToMap); ours come from the zone, which answers after the connection's world-entry reply. Sending them after the loading screen is the quest-cinematic path the client uses anyway — `Zone.ScriptHooks.play_cinematic/3` — NF deviation, to confirm in the client
- `A cinematic the client never reported finished (ClientCinematicState Ended) is considered over 15 s after its duration` — the queue must not block forever if a client never answers — `Zone.ScriptHooks:@cinematic_grace_ms` — designed
- `A cinematic actor's own keyframes (NF Actor.AddVisibility) are sent after its initial packets` — NF collects them and never sends them (the tutorial hologram never flickers) — `BezgelorWorld.Cinematic.actor_packets/1` — NF deviation
- `Everstar Grove's second camera: spline mode 0, delay 4133` — NF passes 4133 as the mode; its transition is at 4133 ms, so the delay is probably what was intended — `Cinematic.EverstarGroveOnCreate` — NF deviation
- `Cinematic unit and visual effect ids from one counter at 0x40000000, wrapping below 0x80000000` — NF GlobalCinematicManager starts there and never wraps — `BezgelorWorld.Cinematic.next_id/0` — NF-equivalent
- `An intro cinematic can keep world units out of the arriving player's view until it ends (IntroCinematic hide_during:; Levian Bay's landed transport 50576)` — the Levian Bay arrival lands its own transport (actor 50442) while the world's landed copy (a SimpleCollidable, entity type 32) is not covered by the cinematic's hide-all, so it stood there before the landing (production report 21, bez-tdwd; no map prop to bind it to as Everstar's 48242). The unit leaves that player's view when the intro starts and comes back on ClientCinematicState Ended (the new map hook on_cinematic_end), or 49 s after the start (the cinematic's 34 s plus the 15 s grace) if the client never reports it; other players see it as always; leaving the zone drops the hidden set — `Scripts.IntroCinematic`, `Zone.ScriptHooks.cinematic_state/4` — designed, to confirm in a client
- `A creature casting a scripted spell stands, faces its target and doesn't swing for the spell's cast bar` — NF: "non-player entities will be stood still to cast"; our creatures chase, so the script holds them. The cast bar is the client's (`Spell.CastMethod.duration/1`, WildStar64.exe 0x14053d1f0): a channel's channelMaxTime, a Multiphase spell without a cast time its phases, any other spell its cast time; until #293 it was cast time plus channelMaxTime for every spell, which held Gruh'ar 9 s for his 3 s Fatal Shot and 3,562 Spell4 rows of other methods with channel columns likewise. Exception (designed): a Multiphase spell without a cast time does not hold the creature (`CastMethod.stand_ms/1`): its phases are often a whole sequence (Renhakul's Activate Machines 200 s, Kraggar's Tectonic Fracture targeting 24 s, Sulak's Call of the Mutated 2 s), and holding the boss for them stalled the encounters (Sulak's calls came one per 2 s); whether the client lets the caster act meanwhile is not settled — `Zone.ScriptHooks.creature_cast/5`, `CreatureCombat` (`casting_until`) — designed (the stand-still and the Multiphase exception), client (the length)
- `A creature's telegraphs are placed at cast start and sent in ServerSpellStart; they hit at execution where they were placed` — NF Spell.Cast InitialiseTelegraphs for non-players; players' stay at execution — `Spell.Caster.start/5` — NF port
- `An encounter ability whose timer fires while the boss is casting tries again after 500 ms` — abilities compete for the boss; the first free timer wins — `Script.Encounter:@busy_retry_ms` — designed
- `An encounter ability waits (500 ms retries) while crowd control stops the boss acting (Stun, Vulnerability, Disable, ...)` — a Moment of Opportunity is "the NPC is dazed and doesn't cast"; the tutorial turret's Charging needs its caster not under its Moment of Opportunity (Prerequisite 41722), which the server does not check for casts (prerequisiteIdCasterCast has many unhandled condition types) — `Script.Encounter.busy?/1`, `CreatureCombat.incapacitated?/2` — designed
- `An aggressive encounter creature (aggressive: true) aggroes on players whose own view of its faction is not friendly, not only those its faction is hostile to` — the New Player Experience's Sim-Turrets are Friendly To All (219) so that players can fight them, but their Charging is cast at the player (the guide: "use yer interrupt ability to stop their firin' sequence"); which units start fights is not in the data — `CreatureCombat.aggro_target/3` (`:aggressive` script flag) — designed
- `An encounter's passives (passives: [spell4 ids]) are cast on itself when it spawns and again when it is back home after a reset` — an evade strips a creature's auras, and the tutorial turrets' Turret Immune (85474) must come back with it — `Script.Encounter.on_load/1`, `on_reset/1` — designed
- `The Sim-Turrets (73494 Exile lane, 74862 Dominion lane): aggro range 30 m (their Charging telegraph's length), a charge 1 s after aggro and every 10 s (8 s cast, 2 s pause), interrupt armor 0` — no capture of the turrets' cadence or armor; one interrupt per turret matches "Interrupt the Sim-Turret ... then destroy it" — `new-player-experience.json` (`turret_exile_lane`, `turret_dominion_lane`), `tools/research/npe/gen_npe.py` — guess
- `The NPE swordsmen (Virtual Legionnaire 73492 in the Exile lane, Virtual Elite Exile 73473 in the Dominion lane): Rapid Slash (85438) 3 s into the fight and every 12 s, Sonic Blade (85439) 9 s in and every 16 s, no interrupt armor (the zone's generic Moment of Opportunity when an interrupt lands), swinging between casts` — Creature2 lists no spells, armor or Moment of Opportunity for them; the objective "Kill ... using what you learned about your abilities and interrupts" (21317) wants the long casts interruptible; one cast ends before the next begins — `new-player-experience.json` (`legionnaire`, `elite_exile`), `tools/research/npe/gen_npe.py` — guess
- `A stationary creature (one that never moves: a script's stationary flag or an AI turret) disengages beyond its max cast range: the most its abilities reach (each Spell4 max range or telegraph length, the greater, 30 m for the Sim-Turrets' Charging line) or its aggro range, whichever is more, plus hit radii; with no target in range it drops its threat, stops its casts (the cast bar is ended, nothing lands) and leaves combat where it stands, keeping its passives` — retail's leash for fixed turrets and bosses is not in the data; without it a turret that engaged once kept firing at a player 100 m away — `Zone.CreatureCombat.in_cast_range/5`, `Script.EncounterSpec.cast_range/1`, `Telegraph.reach/1` — designed
- `Encounter targets random_player, nearest and farthest search live players within 40 units of the boss` — a typical boss room radius; falls back to its target — `Script.EncounterSpec:@random_player_range` — designed, to tune per encounter
- `Encounter default leash range 60 units (when the spec gives none)` — larger than the 40 of ordinary creatures, about a world boss's anchor radius (Kraggar 44.2) — `Script.EncounterSpec:@default_leash` — designed
- `Damage that crosses several health phases at once enters the deepest one` (100% -> 20% goes straight to phase 4) — a burst shouldn't replay skipped phases' openers — `Script.Encounter.on_damaged/3` — designed
- `The invulnerable script flag refuses damage entirely (no health loss, no threat)` — a boss's shield phase; WildStar shows "Invulnerable" — `Zone.Creatures.damage/5` — designed
- `Creatures spawned by scripts don't respawn and leave the zone once their corpse despawns` — adds and world bosses come back through their scripts, not respawn timers — `Zone.Creatures.spawn_dynamic/2`, `despawn_corpse/2` — designed
- `World boss natural respawn: uniformly 24-48 h after the zone instance starts or after the last kill` — "1-2 days" (official 2015 post); the zone keeps no persistent timer, so a restart starts a new wait — `Scripts.WorldBoss` (`natural_respawn_hours` in world-bosses.json) — designed (reference-based)
- `World boss arrival: the public event starts, then the countdown objective's timer (Kraggar 120 s) before the boss spawns` — PublicEventObjective type 13 "... is reforming!" / "is coming" — `Scripts.WorldBoss` — derived timer, designed sequence
- `A wiped world boss despawns and reforms after the same countdown, at full health` — objective 507 "$(creature) is reforming!" suggests it; retail behaviour unconfirmed — `Script.Encounter` (`despawn_on_reset`), `Scripts.WorldBoss` (`boss_reset`) — guess
- `A wipe (evade) puts an encounter boss back as it spawned: flags (invulnerable, passive off), leash, auto-attacks, interrupt armor, no hold` — an encounter module's shield or Air Shift phase must not survive a wipe — `Script.Encounter.on_evade/1` — designed
- `Encounter tuning applies when the boss spawns: maximum health (BaseHealth sent in ServerEntityPropertiesUpdate) and a damage scale on its damage-dealt multipliers (properties 141-143, read as 140 + damageType)` — the client's CreatureLevel x difficulty health (217,381 for every level-20 Group Prime) is far from the documented boss health; per-difficulty values in the JSON — `Script.Encounter` (`tuning`), `Zone.ScriptHooks` (`set_max_health`, `set_damage_scale`) — designed
- `World supervisor race: starting an instance retries up to 5 times, 20 ms apart, when the world's supervisor stopped between lookup and start` — its registry entry can outlive it briefly; seen when one instance of a world stops and another starts at once — `Zone.InstanceSupervisor.start_instance/3` — designed
- `World boss announcements ("is coming", "has arrived", "has been defeated") are System chat lines to the zone` — the public event UI comes with the public events feature — `Scripts.WorldBoss.announce/1` — designed, placeholder
- `Kraggar's thresholds (75/50/25%), its phase openers (Tectonic Fracture) and ability cadences` — no published cadence; see the script block's basis — `world-bosses.json` (`kraggar.script`) — guess
- `Portal reload and trigger hook need server.reload_data` — both change live zone behaviour; viewing needs server.view_logs — `Admin.ScriptsLive` — designed
- `World phasing ({:world_phase, ...}) is refused with a warning` — phasing comes later (master plan) — `Zone.ScriptHooks` — designed, deferred
- `A creature's cast is completed when its last execution runs (a normal cast's one execution, the last pulse of a channel, the last phase of a Multiphase spell) and nothing interrupted it; its scripts hear it as on_cast_completed(spell4_id, hit, ctx), after that execution's on_spell_hit; an interrupted, cancelled or abandoned cast (the caster died or evaded) never completes. Only creature casters send it` — the client runs a Multiphase spell's first phase (SpellPhase phaseDelay 0) when the cast starts and a channel's pulses one by one, so a spell hit is not the end of the cast (Datascape's Power Surge completed at its first phase and could not be interrupted, #287); the cast bar itself (Spell4 castTime) can end before the last phase (Aethros' Tempest: 30 s bar, last phase at 32 s) and the hook follows the last execution, as the cast stays interruptible until then; NF's ISpellScript has no such hook — `Spell.Caster` (`{:spell_completed, ...}`), `Zone.ScriptHooks.creature_cast_completed/5` — designed
- `Power Surge (Datascape System Daemons) keeps a 5 s safety window: if its cast has neither completed nor been interrupted by then (it never started), the interrupt armor goes back to infinite and the surge is over without effect` — the cast is 3.0 s (SpellPhase rows of Spell4 43011: seven phases 0.5 s apart); the window only cleans up after a cast that never ran — `Scripts.Datascape.SystemDaemons:@surge_window_ms` — guess

## Public events

Open-world public events (`BezgelorWorld.PublicEvent`, `PublicEvent.Definitions`,
`PublicEvent.Rewards`, `Zone.PublicEvents`); research doc
`docs/research/2026-10-11-events-challenges.md`. NexusForever drives only
instanced events from scripts, so how an open-world event starts and who is in
it is designed.

- `How each open-world event starts (proximity, timer, zone entry, script), its anchor, area radius, static units, spawned units, objective order and extra credit` — the client tables give objectives only; per event, labelled derived/guess with its basis — `apps/bezgelor_data/priv/data/public_event_definitions.json` — designed
- `Proximity start: a player within the event radius of the anchor while its static units are alive` — a boss standing in its camp (Dominion Ultrabot, Firestorm Tank, Iron Sentry) — `Zone.PublicEvents.start_if_due/4` — designed
- `Members are the players within the event radius (default the location radius x 2, at least 100 units); they leave beyond 1.25 x the radius (ServerPublicEventLeave, LeftArea)` — NF joins players from scripts only; the margin stops flicker at the edge — `Zone.PublicEvents:@leave_margin`, `Definitions.default_radius/0` — designed
- `Hitting or killing an event unit joins the event from anywhere` — a ranged attacker outside the area still takes part — `Zone.PublicEvents.creature_damaged/5` — designed
- `No minimum level to join` — NF comments out JoinEvent's MinPlayerLevel check — `Zone.PublicEvents.update_members/3` — NF-equivalent
- `Flag 0x10 on a Main objective: its success completes the event; without one, every Main objective without flag 0x04 must succeed` — 0x10 marks the final objective of every starting-zone event (371, 417, 999, 308, 61, 319, 506...); NF counts every Main objective (which never completes Kraggar: its Data Cache objectives are Main) — `PublicEvent.after_status/4` — designed (NF deviation)
- `A Main objective failing fails the event (unless listed in may_fail)` — timed objectives (The Last Resistance) fail the event when they run out — `PublicEvent.after_status/4` — designed
- `TimedWin (13) succeeds when its timer runs out` — "Prepare to repel waves" (30 s) and "Kill as many waves as you can before time runs out" read as survive-the-timer; NF fails every timed objective — `PublicEvent.tick/3` — designed (NF deviation)
- `Optional Script objectives with a failure time and no progress ("complete within 10 minutes") succeed when the event succeeds first` — Pikefall's bonus 214 — `PublicEvent.finish_out/3` — designed
- `Event-unit objectives with count 0 (Exterminate) count their units: dynamic max = units registered` — "Kill all ..." has no table count — `PublicEvent.dynamic_units/3` — designed
- `NF's UpdateObjective(type, objectId) matches objectives of the type OR with the id; here both must match` — NF's `type != t && id != objectId` test advances unrelated objectives — `PublicEvent.kill_matches?/5` — designed (NF deviation)
- `Contribution: 10 per objective credit (the objective's medal points when set), 10 per event unit killed, 1 per percent of an event unit's health dealt` — gives medals by share of the work — `PublicEvent:@credit_points, @kill_points`, `PublicEvent.damaged/5` — designed
- `Medal thresholds bronze 25, silver 50, gold 100 contribution; RewardType Individual (1)` — a solo boss kill earns gold, a share of a group kill bronze or silver — `PublicEvent:@default_thresholds`, definition `thresholds` — designed
- `Rewards by tier as a quest of Quest2Difficulty 2 (no medal), 3 (bronze), 4 (silver), 5 (gold) at the player's level` — reuses the quest formulas (XP and credits) — `PublicEvent.Rewards.for_event/2` — designed
- `Gear from the loot framework: silver 25% a good (3) item, gold a good item with 20% chance of excellent (4)` — open-world drops near the level, usable by the class — `PublicEvent.Rewards:@event_gear` — designed
- `Experience with ExpReason 17 (PublicEvent)` — the client's CodeEnumExpReason order counted from Load = 0, as Cheat 1, KillCreature 2, Quest 3 are — `PublicEvent.Rewards:@exp_reason_public_event` — derived
- `Cooldown after an event ends: 60 s by default (5-10 min for the village, arena and Pikefall events)` — keeps a proximity event from restarting at once — definition `cooldown_ms` — designed
- `An event nobody is in ends quietly after 3 minutes (units despawned)` — open-world events must not run forever; NF finishes an event when its last member leaves — definition `idle_reset_ms` — designed (NF deviation)
- `Timer events: Marauders every 20-30 min (first after 10), Crushing Waves every 30-40 min (first after 15), only with players in the world` — no client data on schedules — definitions 147, 437 — designed
- `Spawned event units for events without spawn data: Megatech Contractors x5 and Mercs x8 (142), Redmoon Marauders x8 (147), Bloodfire Arena waves of Stonetusks (100), the Tidal Lord (437), Demonroot Stumpkins x15 and Rockgnasher Canimids x10 (49)` — creatures named by the objective texts, placed in a circle around the anchor — definitions — guess
- `The Last Resistance (142): the Contractors stand on a 8 m ring and the Mercs on a 12 m ring, both centred 7.4 m east and 4.8 m south of the event anchor; the Warbot is spawned at its captured spot when its step starts if none of its unit stands (spec `if_missing`)` — the first rings (18 m, 24 m round the anchor) put units under the raised deck 25-36 m south-west of the anchor (captured creatures 38727 and 24482 at y -933), out of a player's reach, and the captured Warbot is killed by anyone fighting the first two steps, which left the last one unwinnable; the objectives' failure timers (90 s, 120 s, 120 s) are the client table's — definition 142 `objective_spawns`, `PublicEvent.then_activate/3` — guess (placement; tested only against captured creature positions, not in a client)
- `A Rockgnasher Canimid kill counts 5 towards Pikefall's 60 (50 drills or kills)` — the drills aren't built — definition 49 `credit` — guess
- `Pikefall Expedition's (49) area is a 75 m circle round the kill objectives' WorldLocation2 16309 (radius 72.5), 126 m south of the event's own WorldLocation2 15672, where "Loftite" Pike stands; the spawned Stumpkins and Canimids keep their places and the Stalagmight (47 m from the centre) stays inside` — with the event's location as anchor and a 150 m radius every player at Pike was a member while the event ran, and "Mining Opportunity" (5284, Prerequisite 7127: PublicEvent 49 NotEqual) was refused to everyone (Pike stood 12.6 m from the anchor). No retail source we have says how a player joined Pikefall (the client tables give no area, NexusForever runs no open-world events, the archived pages and patch notes are silent), so this is a Bezgelor choice. A capture, recording or guide showing where players joined the event, or that taking 5284 started it, would replace it — definition 49 `anchor`, `radius`, `spawns` — guess
- `A quest refused to members of an event (Prerequisite type 117, NotEqual) has its giver outside that event's area, beyond the leave distance (1.25 x the radius); one that needs the event (Equal) has its giver inside the join radius` — otherwise a player at the giver can never take the quest while the event runs (5284 above); checked for every quest and every area event the server defines — `public_event/event_prerequisite_givers_test.exs`, `Zone.PublicEvents.area/1` — designed
- `InteractDepot: interacting with the depot creature counts 1 without taking the item` — the depot item flow isn't built — `Zone.PublicEvents.creature_used/5` — designed (simplification)
- `Health-bar objectives (type flag 0x02) send the unit's health as Count and max health as DynamicMax, once a second when changed` — the client draws GetCount/GetRequiredCount as the bar — `PublicEvent.damaged/5`, `PublicEvent.flush/1` — derived (client)
- `Units of a definition are found within 2 x the radius of the anchor; the scan stops once every unit objective has a unit` — bounds the per-second scan of the zone's creatures — `Zone.PublicEvents.tag_static_units/3` — designed
- `Event history and participations are written off the zone process` — a slow database never stalls the zone — `Zone.PublicEvents.record_run/5` — designed
- `Prerequisite types 117 (PublicEvent) and 118 (PublicEventObjective) read the events the player is a member of; an objective of any other event reads status 0` — the client's functions (WildStar64.exe 1.7.8.16042 FUN_1404A0540 and FUN_1404A0590) look the event and objective up in the manager's map, which holds exactly the events the client was sent; "known" is read as "the player is in it" — `Zone.PublicEvents.unit_view/2`, `Spell.Prerequisite`; quest checks (`Instance.quest_ctx/3`), the player's casts and the aura persistence checks (`Instance.spell_unit/3`, since #312) pass the view — designed (client-derived)
- `Prerequisite type 120 (PublicEventTeam): the joined team is the team the server sent the player in ServerPublicEventStart (the participant's team: 1, Public Team, unless the definition maps factions to teams); only active events count` — the client's FUN_1404A0760 compares `value` with the slot its Lua PublicEvent:GetJoinedTeam returns (the established reading is in the semantic registry); that the slot holds the PublicEventTeamId of ServerPublicEventStart is the one message that carries a team (the store was not traced) — `PublicEvent.team_of/2`, `Zone.PublicEvents.unit_view/2` — designed (client-derived), #312
- `Checklist objectives (types 4 and 18) send a bitmask with as many low bits set as entries done` — the client's GetCount returns the number of set bits of the status count for these two types only (objective vtable +0x98), so a plain count of 3 read as 2 entries and 4 as 1; which entries the retail server flagged is unknown, only their number reaches the tracker — `PublicEvent.checklist_mask/1` — derived (client)
- `Exterminate (20) with count 0: Count is the units killed and DynamicMax alive + killed, so the tracker reads "n of m"` — the client's "Remaining N" form (tracker and nameplate reward icon) expects Count to be the units left and DynamicMax 0; both complete the objective; recorded as a known difference in the registry's client differential — `PublicEvent.dynamic_units/3`, `PublicEvent.status_view/1` — designed

- `The generated open-world definitions (public_event_open_world.json): proximity start 100 units or more round the anchor, 5 minutes between runs, the steps in display order with the completes objective last` — the tables give objectives but not how an event starts or is driven; the anchor is the event's, an objective's or its WorldZone's WorldLocation2 (derived), everything else is designed; one record per event with its basis — `tools/research/open_world_events.py` — guess
- `Units of a generated event: the creature an objective's text names (`$(creature=N)`), a name of two or more words in the text, the objective's TargetGroup, or a distinctive word found on creatures captured in or near the area (nearest within 2,500 units, props and captives excluded)` — no retail script survives to say which creatures the units were; the matching is recorded in each record's basis — `tools/research/open_world_events.py` (`resolve_creatures`) — guess
- `Spawned units of a generated event: the count the objective needs (6 for a count-less Exterminate, 3 defended units, at most 40), in a ring of 14 units round the objective's own WorldLocation2 or the anchor, aggressive except defended and activatable ones` — the tables carry counts, not placements — definitions `objective_spawns` — guess
- `A Script objective of a generated event is credited by what its text's first word asks: a kill verb credits kills of the creatures it names, an activate verb activations, a talk verb conversations, a place verb being in its WorldLocation2; a count-less one needs 1` — the retail script that advanced it does not survive; the verb and the TargetGroup in `objectId` are what is left — definitions `credit`, `enter`, `counts` — guess
- `A countdown beside a completing objective ("Defeat Kulgha before ...") is not a step; the failure branch of a chain ("The event has failed, but will restart momentarily") is not one either` — a TimedWin ahead of the completing kill would delay the win by its whole time — definitions `not_required` (`PublicEvent.all_required_done?/1`) — guess
- `An event named after a WorldZone with no area of its own (Hidden Cavern, Beast Den) starts when a player enters the zone and takes every player in it (scope "zone")` — the client table gives only the zone; ClientZoneChange is what a cave's entrance sends — `Zone.PublicEvents.update_members/3`, definition `scope` — guess
- `Pressing the key on a unit with no activate spell counts for events and challenges, as an activation by spell does` — the quest and path credit already did; an event's click objective on such a unit could not be completed — `Zone.Instance.plain_activation_credit/3` — designed
- `An event resting after a run starts again for a player in its area (or zone) whose quest has an unfinished CompleteEvent objective naming it` — a quest must not wait out the 5 minutes another player's run started — `Zone.PublicEvents.quest_waiting?/2`, `QuestLog.waiting_for_event?/2` — designed
- `Events are not generated when the tables give no anchor (no WorldLocation2 on the event, its objectives or its zone), name no creature for a unit objective, or leave a required Script objective without a verb the rules above read` — 46 of the 115 open-world events wait for a script or a design decision (44 need a script, 2 a mechanic); the inventory lists each with its reason — `docs/research/2026-10-14-open-world-events.md` — open

## Challenges

Challenges (`BezgelorWorld.Challenge`, `Zone.PlayerChallenges`); research doc
`docs/research/2026-10-11-events-challenges.md`. NexusForever has none.

- `Time limit 5 minutes for every challenge` — no table column; NF's capture notes on ServerChallengeUpdate: "varies, most commonly 5 minutes" — `Challenge:@duration_ms` — designed (reference)
- `Cooldown 30 minutes after a completion or a failure` — NF's notes: "typically 30 minutes" — `Challenge:@cooldown_ms` — designed (reference)
- `Out of the area: 10 s to come back before the challenge fails` — NF's notes: "typically 10 seconds" — `Challenge:@area_fail_ms` — designed (reference)
- `Unlock on entering the challenge's area (worldZoneIdRestriction, else worldZoneId)` — the log groups by zone; area entry avoids a flood of 28 "Unlocked!" popups per zone — `Challenge.area_index/0` — designed
- `Activate within 30 units (or the location's radius) of worldLocation2IdStartLocation when the challenge has one; else Result AreaRestriction` — the client flashes the start location on that result — `Challenge:@start_radius` — designed
- `Combat challenges with flag 0x20 start on a qualifying kill in their area` — 114 of the 131 rows with 0x20 are Combat — `Challenge.maybe_auto_start/4` — designed (guess)
- `An unlocked challenge starts by itself when the player walks into its start place: worldLocation2IdStartLocation, else worldLocation2IdIndicator, within the location's radius (at least 30 units); on the way in only, never with a refusal (active, another of its type running, cooldown, completion limit); not Combat 0x20 (kill start) nor General with target 0 and no start location (the indicator is its goal)` — players report retail started Arachnicide, Egg Smasher and Pilfering Pearls when they reached the area (reports 686, 687, 706); the client's ChallengeDisplay shows its ChallengeUnlocked tutorial on ChallengeActivate, and the indicator is the circle the log's locate arrow points at — `Challenge.arrived/3`, `Zone.PlayerChallenges.tick/2` — designed (guess)
- `Item (4) and Collect (5) count kills of creatures in targetGroupIdRewardPane, one each` — the virtual items and drops aren't built; the pane lists the creatures that drop them — `Challenge.counts?/2` — designed
- `General (2) with target 0 counts reaching worldLocation2IdIndicator (within its radius, at least 6 units)` — races and vistas ("Reach the top ... before time runs out") — `Challenge:@reach_radius` — designed
- `General (2) with target 0 whose area has challenge NPCs counts touching them instead (Flitterfly Chaser, 410)` — the challenge NPCs are the Creature2 rows whose description reads "CHnnn ... Challenge NPC" (derived from the client data; only 410 has any: 28977 "CH410 - Everstar Butterfly - Challenge NPC", 129 spawns in world 990); tier 6 (ChallengeTier 929) and achievement 3505 "Flitter Flyin'" (type 12, value 6) agree. A catch is coming within 3.5 units (3D) of a flitterfly: it gives the Butterfly Buff (Spell4 50157, refreshed), counts one, starts the unlocked challenge anywhere in its area (no start place needed), steps 3505 (`{:scripted_step, id}`) and hides that flitterfly from the catcher for 5 minutes; reaching the indicator no longer counts — `Scripts.EverstarFlitterfly` (`catch_range/0`, `back_ms/0`, `buff/0`), `Challenge.touch_creatures/1`, `ScriptedAwards.for_touch/1` — designed (range, hide time), derived (the NPCs, buff, tier, achievement) (2026-12-04)
- `Ability (1) counts each executed cast of the target spell` — the target is a Spell4 id (45 of 45 rows) — `Challenge.counts?/2` — designed
- `Time-tiered (0x08): the goal is tier 0 (at least 1); silver and gold need tier 1 and tier 2 ms left` — the client computes Duration - tierGoal - elapsed for these — `Challenge.time_tiers/2` — derived (client)
- `The timer running out with a tier reached completes the challenge with that tier (TimerExpired, then Completed)` — the client's TimerExpired shows "Time Expired: ... Achieved" when CurrentTier > 0 — `Challenge.tick/3` — derived (client)
- `Leaving the world (logout, teleport) ends active challenges with no cooldown or failure` — the timers are zone state; a disconnect shouldn't cost a cooldown — `Challenge.drop_active/1`, `Zone.PlayerChallenges.removed/2` — designed
- `A second challenge of the same type abandons the first (Result TypeAlreadyActive with the old id)` — the client keeps one active slot per type — `Challenge.activate/4` — derived (client)
- `Share: on activation, group members within 60 units with nothing of the type active get the offer (ServerChallengeShared), 30 s to accept` — 30 s from GameFormula 1046; the range is designed — `Zone.PlayerChallenges:@share_range`, `Challenge:@share_timeout_ms` — designed
- `Rewards by tiers as a quest of Quest2Difficulty 2 (bronze), 3 (silver), 4 (gold); gear: silver 25% good, gold 75% good with 10% excellent` — no reward wheel in this client; reward-track points are recorded (GameFormula 1268: 100 per tier) but not yet sent (reward tracks are not built) — `PublicEvent.Rewards.for_challenge/2`, `Challenge.reward_points/1` — designed
- `Achievement type 86 (gold on N challenges) counts the first gold of each challenge` — repeat golds would inflate it — `Challenge.complete/4` (`first_gold?`) — designed

## Mail

Ported from NexusForever `MailManager`; see `docs/research/2026-10-11-mail.md`.
"Rules" is `BezgelorWorld.Mail.Rules`, "Ops" is `BezgelorWorld.Mail`,
"Service" is `BezgelorWorld.Mail.Service`.

- **Mail expires 30 days after it is sent, returned or paid.** NF has the
  constant `ExpiryTime => 30f` and a `// TODO: remove expired mail`; the
  client shows the days left and "Expired" below zero. Mail an admin sends can
  be set to never expire (NoExpiry flag 0x20) or to N days. Where:
  `Rules.expires_at/2`, config `:mail_expiry_days`. Status: NF value, our
  behaviour.
- **What expiry does:** an empty mail is deleted; a player's mail that still
  holds attachments, credits or an unpaid COD goes back to its sender (fresh 30
  days, "Expired: ..." subject, COD dropped); anything else (system mail, mail
  already returned, a sender who was deleted) is deleted with its contents,
  which the mail log keeps so an admin can send them again. Basis: the usual
  convention of MMO mail (WoW, EQ2); not WildStar-verified. Where:
  `Rules.expiry_action/2`, `Mail.Expiry`. Status: designed.
- **Expiry sweep every 5 minutes**, at most 200 mails per sweep, in a task
  (never in the service process); the delivery check for timed mail runs every
  15 s. Where: `Mail.Service` (`@tick_ms`, `@sweep_every`), `Mail.Expiry`
  (`@batch`, `@max_batches`). Status: designed, to tune.
- **Expired mail is no longer sent to clients** (login, pushes), though the
  row stays until the sweep. Where: `BezgelorDb.Mail.list_inbox/2`. Status:
  designed.
- **Postage is GameFormula 860-863** exactly as NF's `CalculateMailCost` (text
  only 50; instant 1000 plus a 16th of each item's sell price; hour 100 plus
  200 per item; day 50 plus 50 per item), the formulas the client's own
  `GetSendCost` reads. The sell share uses the whole stack's sell price (NF:
  per item; its stack handling is unclear). Where: `Rules.postage/2`. Status:
  client table, stack detail designed.
- **Delivery delay from the table:** Hour is `datafloat0` days of GameFormula
  862 (1 hour), Day that of 863 (24 hours); NF hardcodes `> 1 hour` and
  `> 1 day`. Where: `Rules.deliver_at/2`. Status: NF deviation (same values,
  from the client's table).
- **Mailbox reach is GameFormula 237** (`datafloat0` 20 m), the distance the
  client's `MailSystemLib.AtMailbox` uses, like NF; checked against the
  mailbox unit named in the request, the player's session position and the
  mailbox's spawn in the player's zone. Items **and credits** need a mailbox
  (the client UI requires it for both; NF only checks for items). Text-only
  mail needs none. The client names a mailbox in a send only when items are
  attached; a send of credits alone carries unit 0, so it is checked against any
  mailbox within the same reach. Where:
  `Handler.MailHandler.mailbox_in_range?/2` and `any_mailbox_in_range?/1`,
  `Rules.check_send/2`. Status: client rule; credits check is an NF deviation.
- **Send rate limit: 10 mails per 60 s per character** (a relog does not reset
  it), refused with `MailBusy`. NF has none. Where: `Rules.send_limit/0`
  (config `:mail_send_limit`), `Mail.Service.allow_send?/1`. Status: designed,
  to tune.
- **Inbox cap: 200 mails.** Player mail to a full inbox is refused
  (`MailFailedToCreate`); system mail, returns and COD proceeds always arrive.
  Basis: stops one player burying another; the client's own cap is unknown.
  Where: `Rules.max_inbox/0` (config `:mail_max_inbox`). Status: designed, to
  tune.
- **Text limits: subject 128 and body 4096 characters, no control characters
  other than newline and tab, both non-empty** (the client enforces non-empty
  and its own `GetSubjectCharacterLimit`/`GetMessageCharacterLimit`, whose
  values we could not read; ours are generous so the server never rejects what
  the client allows). Error `MailInvalidText`. Where: `Rules.check_text/3`
  (`@max_subject`, `@max_message`). Status: designed.
- **Which items may be mailed:** only items in the bags, not equipped or in the
  bank, not bound (`MailInvalidInventorySlot`, `MailCannotTransferItem`). NF has
  a TODO for tradeability. At most 10 attachments, none twice. Where:
  `Rules.check_items/1`, `Inventory.take_whole/3`. Status: designed.
- **Cross-faction mail is allowed and the Realm field is ignored** (one
  realm), as in NF. Recipients are matched by name, case-insensitively,
  trimmed. Open question whether retail forbade cross-faction mail. Where:
  `Mail.do_send/2`. Status: NF behaviour, to verify.
- **Ignore list hook:** `MailSquelched` when the recipient ignores the sender is
  wired as `blocked?/2` but always false until the friends and ignore port
  lands. Where: `BezgelorWorld.Mail.blocked?/2`. Status: designed
  (placeholder).
- **COD rules (NF deviations):** a COD needs player mail with an attachment
  and no gift credits (NF); the attachments of an unpaid COD cannot be taken
  (`MailInsufficientFunds`; NF does not check, so a modified client could skip
  paying); paying works only on an unpaid COD (NF lets a plain gift be "paid"
  and subtracts the credits); the proceeds reach the seller as an instant mail
  "Cash from: <subject>" from the payer that cannot be returned (NF: returnable,
  so the buyer could be refunded by the seller returning it). Where:
  `Mail.take_attachment/2`, `Mail.pay_cod/2`. Status: NF deviation.
- **Returning:** the sender receives the mail again as sent by whoever returns
  it ("Returned: <subject>", NF keeps the original sender, which makes the
  mail appear to come from the sender themselves), unread, with a fresh expiry;
  a COD becomes a plain return; a gift keeps its credits; not possible after
  anything was taken or paid, for system mail, for a returned mail, or when the
  sender no longer exists. Where: `BezgelorDb.Mail.return_mail/3`,
  `Rules.returnable?/1`. Status: NF deviation.
- **Deleting:** only mail with nothing left to collect (the client only offers
  Delete then; NF does not check). Where: `Rules.can_delete?/1`. Status: NF
  deviation.
- **Attachment indexes stay put while a client holds a mail and are renumbered
  at login.** The client names an attachment by its position in the list it
  was sent, so after a partial take the server must not renumber (NF's
  `RemoveAt` shifts the list, so a client keeping its numbering takes the wrong
  attachment) nor resend the mail. At login (a fresh client) gaps are closed.
  Where: `BezgelorDb.Mail.claim_attachment/2`, `compact_attachment_indexes/1`,
  `Mail.Service`. Status: designed (client behaviour inferred from
  `Mail.lua`; to verify in client).
- **Pushes:** a mail is sent to a connection once; a new-mail notice carries
  NewMail = true (the chime); the login list rings only when something is
  unread (NF always rings, and resends the whole inbox on every change).
  Opening a mailbox sends only mail the connection has not had. Where:
  `Mail.Service`. Status: designed.
- **System mail** (quests, admin rewards): SenderType GM with a synthetic
  identity (`4611686018427387904 + sender row`) that `ClientPlayerInfoRequest`
  resolves to the sender's name, or SenderType Creature with a creature id
  (the client names it from Creature2). Never returnable, cannot be replied to
  (the client allows replies to character mail only), not subject to the
  inbox cap or rate limit. Attachment counts above a stack's size become
  several attachments, at most 10. Where: `Mail.send_system/2`,
  `Handler.PlayerInfoHandler`. Status: designed (the client's handling of a GM
  sender's name is unverified).
- **Quest reward items that do not fit the bags are mailed** from "Quest
  Rewards" instead of being refused (NF refuses, so the item does not reach
  the player). Only `:item` rewards; kill drops still error. Where:
  `Quest.ItemRewards.mail_reward/3`. Status: designed.
- **Mailboxes are spawned** from the NF world database's object spawns (entity
  type 12) through the creature pipeline, as NF's `MailboxEntity`: model =
  creature id only, no unit stats. They stay out of combat and targeting
  rules. Where: `Zone.Creatures.collectables/1`, `ServerEntityCreate`.
  Status: NF behaviour, spawn data captured.
- **Audit log:** every sent, returned, COD-paid, credits-taken,
  attachment-taken, expired and admin-deleted event is a `mail_log` row written
  in the same transaction as the change; rows are kept forever (no pruning).
  Where: `BezgelorDb.Mail.log/1`. Status: designed, to tune when it grows.
- **Admin mail permissions:** `mail.send_system` (credits additionally need
  `economy.grant_currency`, attachments `economy.grant_items`),
  `mail.send_broadcast` (every character; Super Admin only by seed, with a
  confirmation tick), `mail.manage_templates`, `mail.view_log`, `mail.delete`;
  viewing a mailbox is the existing `characters.view_mail`. Admin and Super
  Admin roles are seeded with them; Moderator has none. Where:
  `priv/repo/seeds/permissions.exs`, `roles.exs`. Status: designed.
- **Built-in templates** (welcome gift 10 gold, downtime apology 25 gold,
  event reward 50 gold, bug thanks 5 gold, item replacement and notice with
  none). Amounts are placeholders in the scale of early quest rewards. Where:
  `Mail.Templates`. Status: designed, to tune.
- **Bulk admin send** runs 4 recipients at a time (one transaction each), so
  a failure affects one recipient, and returns a count of sent and failed. Where:
  `Mail.Admin.send_system/3`. Status: designed.

## Guilds

Research: `docs/research/2026-10-11-guilds.md`. Sizes and per-player counts
are NF's and the Lua UI's (guild 40, circle 20 and five per player, war party
30, arena teams 2/3/5, community 20) and are not listed. Costs and levels come
from the client's own GameFormula rows (764, 872, 1044, 1159, 744, 1020, 945).

- **A guild can be disbanded by its leader only when its bank is empty**
  (no items, no credits); otherwise the leader is told "bank not empty". The
  assets would be lost; mailing them is the alternative. Where:
  `Guild.Manager` (the disband `operation/3` clause). Status: designed.
- **A game master disbands any guild from the portal or `!guild disband`, bank
  contents included; they are lost.** Where: `Guild.Core.disband_guild/4`.
  Status: designed.
- **Text rules (the server repeats the client's check): guild, circle and
  community names 3-30 characters, rank names 1-16, bank tab names 1-20 (the
  UI's limit), all letters of any script, digits, space, `'` `-` `.`, no
  leading, trailing or double spaces; member note 0-32, message of the day
  0-200, guild info 0-400, recruitment description 0-200, printable.** NF asks a
  text filter we have no data for; the lengths are NF's column sizes and the UI's
  limits. Where: `Guild.Rules` `@name_range`, `@rank_range`, `@tab_range`,
  `free_text?/2` limits. Status: designed.
- **Guild names are unique per guild type, case-insensitive, among living
  guilds** (a disbanded name is free again). Where: `BezgelorDb.Guilds.get_by_name/2`,
  `Guild.Core` names index. Status: designed.
- **Circles may include members of either faction; all other types are
  faction-locked.** NF: circles and guilds both locked in some paths. Where:
  `Guild.Types.faction_locked?/1`. Status: designed.
- **An invitation lasts 120 seconds** and then expires with a result to the
  invitee; an invitee who ignores the inviter never sees it, and the inviter is
  told "invite sent" all the same.
  Where: `Guild.Core` `@invite_seconds`. Status: designed, to tune.
- **New guild ranks: Leader (index 0) has every permission the type allows,
  unlimited credits and repair; Council (index 1) has NF's set (officer chat,
  member chat, kick, invite, change member rank, vote), full bank rights,
  unlimited credits and repair; Member (index 9) has member chat only, no bank,
  no credits, no repair.** The bank values are not NF's (NF has no bank). Where:
  `Guild.Permissions.default_ranks/4`, `@council`. Status: designed.
- **The lowest rank index is 9; a promotion goes to the next rank that exists
  and never creates a second leader (MakeLeader does that); a demotion from
  the lowest rank is refused.** NF's promote can reach rank 0. Where:
  `Guild.Core` `@lowest_rank`. Status: NF deviation.
- **The permission mask is clamped to the permissions of the guild type
  (`guildTypeEnumFlags`) and bit 0 is never set.** Where:
  `Guild.Permissions.clamp/2`. Status: NF deviation.
- **Bank tabs: one per bank tab perk, up to five, 128 slots each; the tab
  perks are 36, 3, 7, 8 and 9 in that order.** The tab perk ids are the
  `luaName` BankTab1-5 rows of GuildPerk. Where: `Guild.Rules.tab_perks/0`,
  `Guild.Bank` `@slots`. Status: designed (client table).
- **Only guilds (type 1) and war parties have a bank; circles, arena teams and
  communities have none.** Where: `Guild.View.bank_tabs/1`. Status: designed.
- **Bank bits per tab (six bits per tab, tab 0 lowest): withdraw-limit id in
  bits 0-2, visible 8, may deposit 16, authenticator 32 (unused).** From the
  client's `SetBankTabPermissions`. Where: `Guild.Permissions`. Status: designed
  (client RE).
- **Withdraw limits by id 1-8: 0, 1, 2, 5, 10, 25, 50 withdrawals a day, or
  unlimited.** Counted per tab and per member; the UI counts withdrawals, not
  items. Where: `Guild.Permissions` `@withdraw_limits`. Status: designed
  (client RE), to verify.
- **The bank day is the UTC date; yesterday's counters are forgotten at the
  first withdrawal of the new day.** Where: `Guild.Rules.bank_day/1`. Status:
  designed.
- **A bound item cannot be deposited; a stack may be split by the count the
  client sends (0 = all); dropping on the same item merges up to the stack
  limit; dropping on a different item is refused (in the same tab or a move,
  a drop on another item swaps).** Where: `Guild.Bank`. Status: designed.
- **Moving inside the bank needs the deposit bit or a withdraw limit and does
  not count against the daily limit.** Where: `Guild.Bank`. Status: designed.
- **Every deposit and withdrawal of an item or credits is logged (the log
  the bank window shows); moves are not; each log keeps the latest 200
  lines.** The cap is `BezgelorDb.Guilds` `@log_cap`. Status: designed, to tune.
- **Credits in the guild bank are not capped.** NF/the client give no cap.
  Where: `BezgelorDb.Guilds.adjust_money/2`. Status: designed.
- **Repair paid by a guild: the rank's repair limit (a day's total, copper)
  and the bank's credits decide; the player's own purse is not touched;
  the repair is logged under type 2000.** Where: `Guild.Bank.pay_repair/3`.
  Status: designed.
- **Influence: one influence for every 10 experience a member earns, added
  up to the cap (2,500,000, GameFormula 744); a daily bonus pool
  (GameFormula 1020, 200,000) doubles what is earned until it is used up.** The
  client names the daily bonus but not how it fills. Where: `Guild.Manager`
  `influence_for/1` (config `:guild_xp_per_influence`), `Guild.Core.add_influence/4`.
  Status: designed, to tune.
- **Perk purchase: influence cost, the prerequisite perks and achievement
  from GuildPerk must be done; an activatable perk (`activateInfluenceCost`)
  runs for one day.** The day is ours. Where: `Guild.Core` `@perk_days`.
  Status: designed, to tune.
- **Perk effects (the buff spells, XP, loot and repair bonuses) are not
  applied yet; the perk is unlocked and shown only.** Where: `Guild.Core`
  `{:perk_buff, ...}` effect (no consumer). Status: designed gap.
- **A game master unlocks a perk free, ignoring cost and prerequisites
  (`!guild perk`, portal).** Where: `Guild.Core.admin_unlock_perk/5`. Status:
  designed.
- **Taxes are only the flag** (the UI sets and shows it); no tax is taken.
  Where: `Guild.Types.flag(:taxes)`. Status: designed gap.
- **Elections: `NominateOrVote` by a rank with Vote starts a 24-hour vote
  for a member; one at a time; a new one only 7 days after the last ended;
  it passes when more than half of the members with the Vote permission have
  voted for the candidate (the nominator counts); the candidate becomes
  leader.** NF has none. Where: `Guild.Core` `@vote_seconds`,
  `@vote_cooldown_seconds`. Status: designed, to tune.
- **Rename: the leader renames a guild only when the rename flag is set (a GM
  sets it, `!guild forcerename` or the portal), and names are unique per type.**
  Where: `Guild.Core.rename/4`. Status: designed.
- **Recruitment: description, minimum level, demands and the member's
  availability are stored; recruiters are the members with the Invite
  permission; the demand "role" bit is assumed.** The client has no window for
  it. Where: `Guild.Core`. Status: designed, to verify.
- **Holomark change costs 100 influence (GameFormula 945) and needs
  `EditHolomark`; background, foreground and scan-line parts must exist in
  GuildStandardPart.** Where: `Guild.Rules.valid_standard?/1`. Status: designed.
- **Guild chat sends no `ServerChatJoin`; the client knows the channel
  types (15, 16, 17, 29, 30, 47). Officer chat needs `OfficerChat`, main chat
  needs `MemberChat`.** NF: the channel is built on the chat server. Where:
  `Guild.Chat`. Status: designed, to verify in the client.
- **Registrar and banker presence are required (the unit's activation flag
  0x100 or 0x4000000, and 0x8000), switched off by `:guild_registrar_required`
  and `:guild_bank_requires_banker` (tests).** Where:
  `Handler.GuildHandler`. Status: designed.
- **Registering charges the credits in the same transaction that creates the
  guild; a failure takes nothing.** Where: `BezgelorDb.Guilds.create/1`.
  Status: designed.
- **Guild achievements use a second index (flag 4 of the achievement
  table); members' progress events are forwarded to the guild and a completed
  one adds a news line.** Where: `Progress.Achievements`, `Guild.Core`. Status:
  designed.
- **A kicked, departed or disbanded member's nameplate guild falls back to
  another guild they are in.** NF leaves the old one. Where:
  `Guild.Core.remove_member/5` (private; the nameplate fallback). Status: NF deviation.
- **A character that leads a guild cannot be deleted** (the client's
  DeleteFailed_GuildMaster, with the count of guilds led); any other deleted
  character leaves its guilds at once. Where: `Characters.admin_delete_character/1`,
  `Guild.Manager.character_deleted/1`. Status: designed.
- **Arena teams, war parties and communities exist as data only (no PvP
  matches, ratings or plots).** Status: designed gap.
- **GM chat commands `!guild ...` skip the level, fee and registrar and add
  influence, credits and items to the bank.** Where: `Guild.Commands`. Status:
  designed.
- **Admin portal permissions: `guilds.view` (Moderator, Admin), `guilds.manage`
  (disband, rename, force rename, make leader, kick) and `guilds.manage_bank`
  (credits, items, influence, perks) (Admin); every action writes
  `guild.<action>` to the audit log.** Where: `seeds/permissions.exs`,
  `seeds/roles.exs`, `Admin.GuildDetailLive`. Status: designed.

## Housing

Research: `docs/research/2026-10-11-housing.md`. Values the client gives
(GameFormula 1035 owned-decor limit 1000, 1178 placed limit 500,
HousingDecorLimitCategory limits, HousingDecorInfo prices and scale ranges,
residence names 3-24 from the client's text filter, the plug vendor's
ListType 0) and NF's (the residence property 35, "<name>'s House", the
Construction Yard on plot 0, 100 decor per message, the random list of 50)
are not listed.

- **A character owns a residence from level 14**, created at the first map
  entry at that level (or by `!house`, a visit home or an admin action);
  ServerHousingBasics carries its id, which makes the House recall entry and
  the Stuck window's Home button appear. NF creates it on the first teleport
  there and has no level. Basis: period knowledge (housing opened at 14).
  Where: `Housing.min_level/0` (`config :bezgelor_world, :housing_min_level`).
  Status: designed; client check.
- **One zone instance per residence (instance owner `{:residence, id}`),
  joined by visitors, exempt from the instance creation limit, unloaded 600 s
  after it empties** (the F4 timer). Where: `Housing.instance_request/2`,
  `Instances.Directory`. Status: designed (NF: ResidenceInstancedMap).
- **The residence's zone writes each change to the database at once** (NF
  saves dirty fields every 60 s), so a crash loses nothing; a residence zone
  has no creatures, so the writes never delay a tick. Where:
  `Zone.HousingHooks`. Status: designed.
- **Logging in inside a residence world puts the character back in that
  residence if it may still visit it (its instance started again if it had
  unloaded), else in its own residence, at its saved position** (every
  residence has the same layout). NF: the player's own residence. Where:
  `Housing.login_spawn/2`. Status: designed.
- **Privacy: public everyone; neighbours only neighbours and roommates;
  roommates only roommates; private the owner. GMs bypass it.** NF refuses
  Private and has TODOs for the other two. Where: `Housing.Rules.may_visit?/2`.
  Status: designed.
- **When the privacy tightens or a neighbour is evicted, visitors who may no
  longer stay are sent back where they came from (with Visit_Private).** NF
  leaves them. Where: `Zone.HousingHooks.remove_unwelcome/2`. Status: designed.
- **Roommates may place, move, crate, buy and destroy decor and change the
  interior wallpaper; remodel, rename, privacy, flags and plugs are the
  owner's.** Basis: the Lua housing datachron ("Roommates can only modify
  interior & exterior decor"); NF: owner only (roommate TODO). Where:
  `Housing.Rules.may_decorate?/1`, `may_manage?/1`. Status: designed.
- **Decor positions are checked against a box of ±1024 horizontally and
  -4096..4096 vertically around the property origin** (the client sends
  property-relative positions, NF's commented `IsValidPlotForPosition`);
  out of it: Decor_InvalidPosition (20) and the decor's real place is sent
  back. Only rejects garbage; the client does the real placement checks.
  Where: `Housing.Rules.bounds/0`. Status: designed; to tune.
- **A free-placed or landscape decor's scale of 0 is taken as 1.0; scales
  outside HousingDecorInfo minScale..maxScale are refused** (the client's own
  clamp wasn't found); rotations are normalized, a zero quaternion refused.
  Where: `Housing.Rules.validate_placement/3`. Status: designed.
- **Destroying placed decor is allowed** (HousingLib's DestroyDecor sends it);
  NF only destroys crated decor. Where: `Housing.Residence.delete_decor/2`.
  Status: designed (NF deviation).
- **Buying decor charges its HousingDecorInfo cost in its currency, taken in
  the same transaction as the decor is created** (NF has the charge commented
  out); too little: Decor_CannotAfford (21). The UseServiceToken bit is
  ignored. Where: `Zone.HousingHooks.pay/3`. Status: designed.
- **Remodelling charges each changed option's table cost** (HousingDecorInfo
  for roof, entryway, door; HousingWallpaperInfo for wallpaper, sky, music,
  ground; the interior wallpaper slots their HousingDecorInfo cost); NF
  charges nothing. Where: `Housing.Rules.remodel/2`. Status: designed.
- **A house plug's HousingResidenceInfo row is the one whose inside/outside
  WorldLocation2 lies in one of the plug's worlds (`worldIdPlug00..03`)**; the
  client tables have no direct link (no table has a residence-info column).
  Every house with parts gets exactly one row that way, and the names agree
  (Cozy Cassian House 293 -> row 22, default roof PRP_Roof_CassianSmall_A);
  the Starter Tent, the Construction Yard, the Large Granok House and the
  unnamed plot-type-42 plugs have none (ResidenceInfoId 0). NF sends 0 for
  every house. Where: `apps/bezgelor_data/priv/data/housing_residence_plugs.json`
  (`tools/housing/generate_residence_plugs.py`),
  `BezgelorData.Housing.plug_residence_info/1`. Status: derived; client check.
- **ServerHousingResidences sends the row's id and, for roof, entryway, door
  and exterior wallpaper, the player's remodel choice when it fits the house
  (a roof/entryway/door decor of the row's default's hook type) or else the
  row's default; computed when sent, nothing stored** (the columns stay 0 =
  nothing chosen, so residences from before need no migration, a new house
  plug shows its own parts, and a choice made for one house comes back with
  it). The client attaches only non-zero parts and has no default of its own
  (`0x1405abf80`). NF sends the columns as stored (0 for a new residence: a
  house without roof, door or steps). Retail's storage is unknown; the client
  shows the result either way. Where: `Housing.Exterior.parts/1`,
  `Housing.Residence.packet_residence/2`. Status: designed (NF deviation);
  client check.
- **A remodel roof, entryway or door must have the hook type of the house's
  default for that slot** (the client's Remodel lists offer only those,
  `0x140734ec0` / `0x140734fc0` / `0x1407355f0`); a field equal to what the
  house shows now (its default included) changes nothing and costs nothing.
  Without a row (the yard) any decor row is allowed, as NF does. Where:
  `Housing.Exterior.fits?/3`, `Housing.Rules.remodel/2`. Status: designed.
- **When the house plug on plot 0 changes, the residence is sent again ahead
  of the plots** so the client has the new row and parts when the build
  finishes (sent after the plots it would reach a house still building, which
  `0x1405abf80` completes at once). Where: `Zone.HousingHooks.set_plot/6`.
  Status: designed.
- **Interior wallpaper is kept as wallpaper decor (DecorType 3) with its slot
  in a hook_index column NF doesn't have.** Where: `residence_decor.hook_index`,
  `Housing.Residence.set_wallpaper/3`. Status: designed.
- **Plugs: house plugs (HousingPlotType 42-45) only on plot 0 (type 42), any
  other plug only on a plot of its own type; offered on the plug vendor unless
  flagged 0x2; built in HousingBuild's pre-delay plus build times
  (InProgress, then Complete; `config :bezgelor_world, :housing_build_ms` shortens it for tests); a build interrupted by an unload is complete on
  reload; removing plot 0's plug brings the Construction Yard back and crates
  the plot's decor (ServerHousingCrateAllDecorOnPlot). Prices, upkeep, harvest
  nodes and buffs are in the entries below; challenge and expedition plugs
  are still stubs.** NF's SetPlug is a TODO and its plug handler empty. Where:
  `Housing.Rules.plug_fits?/2`, `build_ms/1`, `vendor_plug?/1`,
  `Zone.HousingHooks.plug_request/5`. Status: designed.
- **A plug entity's world is the plug's `worldIdPlug0n` for its facing
  (n = 0..3)**; NF always uses 00. Where: `Zone.HousingHooks.plug_entity/3`.
  Status: designed; client check.
- **Neighbours are mutual**: an accepted invite links both residences, an
  eviction unlinks both. Both players must own a residence and be of the same
  faction; 50 neighbours at most; an invite waits 60 s (Neighbour_RequestTimedOut
  to the inviter after). Permission 2 (Account) only for the owner's own
  characters. NF has no neighbour storage or logic. Where:
  `Housing.Neighbours` (`limit/0`, `invite_timeout_ms/0`), `Housing.Invites`.
  Status: designed.
- **The random residence list carries each owner's character identity**, so
  ClientHousingVisit's identity is always a character's (as
  VisitNeighborResidence's is). NF sends the residence identity. Where:
  `Housing.random_list/1`. Status: designed (NF deviation).
- **Privacy changes, renames, visits and Take me home work from anywhere**
  (NF requires a residence map; the client only offers them there). Where:
  `Housing`. Status: designed.
- **ClientGameCommand's first u32 is taken as the GameCommand id** (0x12
  bind point recall, 0x13 GoToHouse casts Spell4 38408, 0x14 EscapeHouse
  casts 41323) and every message is logged. Which field carries the command
  isn't settled. Where: `Handler.GameCommandHandler`. Status: designed;
  client check.
- **HousingEscape (effect 0x74) takes the caster out to its return location;
  HousingTeleport (0x16) to its residence's entrance.** NF handles neither.
  Where: `Spell.Caster`, `Zone.HousingHooks.escape/2`, `recall/2`.
  Status: designed.
- **BuildState: 4 is a finished plug (the yard, a house, a side plug), 3
  (Starting) is a build under way, 0 an empty plot; NF's `Complete` (1) is never
  sent.** The client's handlers treat 4 as finished and everything else non-zero as
  building (`0x1405a9a00`), and its loading gate (`0x1405b19b0`) accepts only 0, 4
  and 5; a plug left at 1 stayed "building" forever (the main house) and would hold
  the loading screen on the next visit. Rows stored as 1, or mid-build at a
  restart, are rewritten to 4 when the zone loads; a player who arrives mid-build
  is shown the plug at rest. Where: `Housing.Rules` (`build_complete/0`,
  `build_starting/0`, `settled_build_state/2`), `Zone.HousingHooks`,
  `Housing.Residence.packet_plots/3`. Status: reference (decompiled client);
  client check (the house finishes). The build start time is sent as 0.0
  (relative to arrival, in days), the stage as 0: the build countdown restarts
  for anyone who is told; designed.

- **Plug prices are the plug's HousingContributionInfo rows, paid in full at
  placement** (the client shows `tCostRequirements` from the same rows and
  disables Place when it can't be met): a Money row costs
  `contributionPointRequirement` copper credits, a Renown row that much renown
  (CurrencyType 2), an Item row a requirement in points paid with the tier
  counts the client sends in ClientHousingPlugUpdate's 5 x 5 u32 contributions
  (`contributionPointValueTier00..04` points per item of `item2IdTier00..04`),
  taken from the bags first and the supply satchel second; a War Coins row
  (warplot plugs) can't be paid (Plug_PrereqNotMet 32); too little is
  Plug_CannotAfford 34. Designed: **the whole price is taken at placement, not
  contributed over time** (the client has no contribution message for private
  residences; ClientHousingCommunityDonate 0x04F5 is the community one); **an
  item slot sent without counts is paid with the first tier**; **no refund on
  removal**; the GM commands place free; the vendor list's `cost` is the credit
  total. Where: `Housing.Plugs.cost/1`, `charges/2`, `Housing.PlugPayment`,
  `Housing.vendor_list/0`. Status: designed; client check (the cost list and
  the Place button).
- **Upkeep: a plug with `housingUpkeepTypeEnum` 1 and `upkeepTime` N decays N
  days after it was built or repaired** (30 days for the mining, relic and
  thicket plugs; gardens and houses have none). The enum's meaning is not
  named in the client (the Lua branches on Permanent, Decay, StructurePoints,
  Timed, Charged, TimedCharged; value 1 with a time and an upkeep cost is read
  as Decay) and `upkeepTime` is read as days (the Lua formats the plot's
  `GetTimeRemaining` in seconds). The plot's `upkeep_time` in
  ServerHousingPlots is the seconds left (0.0 once decayed, the plot then needs
  repair); a decayed plug's nodes stop; Repair (plug operation 4) is allowed
  only then, costs the plug's upkeep cost
  (`housingContributionInfoIdUpkeepCost00..04`) and starts a new period. A
  finished plug without an expiry (older rows) gets its first period at load.
  `config :bezgelor_world, :housing_upkeep_seconds` overrides the period.
  Where: `Housing.Plugs.upkeep/1`, `Zone.HousingPlugs`, migration
  `20261019090000`. Status: designed; client check (the plot detail panel).
- **Harvest plug nodes: 4 HarvestUnits (6 for gardens) in a ring of 6 m around
  the plot's anchor, of the plug tier's gathering creature** (Mining: Iron to
  Galactium nodes; Relic: Standard to Kinetic relic nodes; Thicket:
  Azure Ash to Grimgrove trees; Garden: Spirovine and Honeywheat alternating;
  Elite = tier 5). The client's plug worlds hold the real nodes and no
  server table has their positions, so the set and the **anchors are designed:
  plot `i`'s anchor is on an arc 14 m in front of the property entrance, one
  every 40 degrees** (`config :bezgelor_world, :housing_plot_anchors` overrides
  one once its real position is known). The nodes use the ordinary harvest
  flow (yields, XP, 3 to 5 min respawn). Where: `Housing.Plugs.node_spawns/4`,
  `anchor/3`, `Zone.HousingPlugs`. Status: designed; client check (where the
  nodes stand relative to the plug).
- **Who may harvest, and the neighbour split.** The owner, roommates and
  neighbours may harvest a residence's nodes, a plain visitor may not; a
  neighbour's yield is divided by the residence's split: harvest 0..4 = owner
  keeps 100/75/50/25/0 %, garden 0..4 the same and **5 = owner only** (the
  HousingRemodel dropdowns). **The owner's part is rounded down per item and
  mailed to the owner** ("Harvest from your plot", system mail), and the
  harvester gets ServerHousingHarvestItemsSentToOwner (0x04FE). Where:
  `Zone.HousingPlugs.permit/3`, `harvested/4`, `Housing.Plugs.split/2`.
  Status: designed (NF: neither exists); client check (the message text).
- **Interior buffs are a rested bonus.** `spell4IdInteriorBuff` (506 decor) names
  15 spells of one RestedXpDecorBonus effect (109, a float 0.2 / 0.4 / 0.6 by
  size, five categories Comfort, Lighting, Aroma, Ambience, Pride). Designed:
  **all placed decor counts (the tables don't say which is inside); a player
  inside the house (position x and z below -10,000, the interiors being at
  about -20,000 to -31,000) has the distinct spells cast on it as lasting
  passives; per category the best counts, the categories add up (at most
  3.0); its rested pool grows at the offline rate (5 % of the level's XP span
  per hour) times 1 + bonus, up to 1.5 levels, checked every 30 s and saved with
  the character** (the client sees the pool at its next login: it has no live
  update). There are no plug buffs: the plug rows' provided and prerequisite
  HousingResource ids are all 0. Where: `Housing.Buffs`, `Zone.HousingBuffs`,
  `BezgelorProtocol.RestedXp.online_gain/3`
  (`config :bezgelor_world, :housing_buff_tick_ms`,
  `:housing_rest_seconds_per_tick`). Status: designed; client check.
- **Usable decor spawns its `creature2IdActiveProp`** (537 creatures, 684
  decor) at the decor's position `{1472 + x, y, 1440 + z}` (the placement
  convention), as a passive creature, and removes it when the decor is crated,
  destroyed or moved (re-spawned at the new position);
  ServerHousingAttachUnitToDecorItem (unit id 32 bits: the client reads 32,
  NF writes 64) tells the client. Display infos are the first display-group
  entry (`tools/housing/generate_props.py`). Where:
  `Zone.HousingProps`, `Housing.Props`. Status: designed; client check.
- **The exit teleporter is Creature2 6153 "Exit Teleporter", activated like any
  unit with the Activate spell (Spell4 1817), standing at WorldLocation2 20537**
  in every residence. Basis: the client table names the creature and its
  activate spell (2 s cast, 5 m); WorldLocation2 20537 is 6 m from the
  arrival point 17419, where the player who reported the pad stood; retail
  server spawns for housing are not in the client data. Using it leaves
  housing by `Instances.exit_instance/2`, the same destination as the housing
  bar's Escape (Spell4 41323, "Return to Teleporter"). Standing on it does
  nothing (retail used the activate spell). Where: `Housing.Exit`,
  `Zone.HousingExit`. Status: designed; client check (the F prompt appears
  at the pad).
- **The pad's unit is invisible** (Creature2DisplayInfo 21780): the pad's model
  is part of the client's map, and the creature's own display is a keg
  (Creature2DisplayGroup 23946). Status: guess; the F prompt and the return
  work in the client (user test, 2026-10-14).
- **The pad refuses a player in combat** with text 61374 ("You cannot use this
  teleporter while you are in combat."), the client's own text for teleporters;
  the housing bar's Escape does not check. Status: designed.
- **The harvest plugs' nodes ring the centre of their plot's WorldSocket rectangle.**
  WorldSocket.tbl read as bounds on a grid of 32 m cells from -32768 puts the
  sky plot's plot 0 at x 1440..1504, z 1408..1472 (centre 1472, 1440, the
  decor placement origin) and the other plots around it (plot 4: x 1440..1472,
  z 1472..1504; plot 5: x 1472..1504, z 1472..1504); the height is the average
  height in eighths of a metre above -2048 (-714.75, the ground). Before, the
  nodes stood on an arc 14 m from the arrival ramp (designed, wrong). A plot
  without a socket row still gets that arc. Where: `Housing.Plugs.anchor/3`,
  `housing_plot_sockets.json` (`tools/housing/generate_plot_sockets.py`).
  Status: derived; client check.
- **The house door is a pair of Activate units the zone spawns from the client's report.**
  The client sends ClientHousingPlaceDecor for the door decor it attached (outside and
  inside, 100 m apart). The zone spawns, at each reported place, Creature2 47115
  "Concealed Door" (Opening) for the outside door and 47118 (Exiting) for the inside one (the
  lower place), each with the generic Activate spell 1817 (2 s, 3 m) and the invisible model
  (21780), passive; using one (ClientActivateUnitCast) moves the player to the other door
  (same instance, the map entry repeats). ClientHousingDoorInteraction (0x052F) does the
  same if a client sends it. Only the residence's current door decor within 250 m of the plot
  origin counts, at most two places; a remodelled door replaces the units. Arriving inside
  faces as the door, arriving outside turns half a circle (HousingResidenceInfo 22's rows).
  **Deviation:** retail's door unit is the decor's active prop, Creature2 72338, attached to
  the decor, with the client's own HousingDoor marker; that did not give the player an F in
  our client (attaching drops the unit's activations; unattached, its click handler found
  no residence), so the door borrows the exit pad's mechanism with a creature whose name fits
  ("Concealed Door"). Basis: the client's report function (`0x1405ae1c0`), the activation table
  (`0x140c48150`, entry 6 HousingDoor, handler `0x14039d730`), the exit pad's F. Where:
  `Housing.Doors`, `Zone.HousingDoors`. Status: designed; client check. The retail marker
  stays an open question (research doc).
- **Leaving housing with no stored place** (the server restarted and the row is
  gone; a character created inside housing): the bind point, else the capital
  of the faction (Thayd, bind point 21, for the Exile; Illium, 56, for the
  Dominion). Retail's return location was not found in the client data; the
  stored place is the one `Instances.track_return/3` saves on entering housing.
  Where: `Housing.Exit.fallback/1`, `Instances.default_return/2`. Status: guess.

## Tradeskills, gathering and crafting

Research: `docs/research/2026-10-11-crafting.md`. Values the client gives
(TradeskillTier XP, relearn costs, the two-primary limit of the trainer UI,
schematic materials and outputs, the grid's variant rule, harvest node
prerequisites, the satchel stack limit 250 of RewardPropertyPremiumModifier
85) are not listed.

- **Relearn cooldown 24 hours after a swap; a character's first swap has
  none.** The client reads the cooldown (seconds) and shows days; no table
  holds its length. Basis: retail accounts (one swap a day; the first switch
  free). Where: `Tradeskills.Rules:@relearn_cooldown_s`. Status: designed; to tune.
- **Dropping a primary tradeskill keeps its XP**; relearning brings it back
  (at its tier's TradeskillTier.relearnCost in a swap). Basis: the relearn
  cost being per tier implies retained progress; retail accounts. Where:
  `Tradeskills.Rules.learn/4`. Status: designed.
- **Every character knows Cooking, Farmer and Runecrafting** (hobby or
  auto-learn flags), granted at world entry; Fishing (hobby, no schematics or
  XP, never released) is not. Where: `Tradeskills.Rules:@granted`. Status:
  designed.
- **XP is capped at the top tier's requiredXp.** Where:
  `Tradeskills.Rules.max_xp/1`. Status: designed.
- **Craft XP is the craftXp of the schematic's own tier** (lower tiers give
  their smaller XP; tier-0 schematics give tier 1's); **harvest XP is the
  node tier's craftXp** (equal to its learn, first-craft and quest XP). No
  decay or first-craft bonus. Where: `Tradeskills.Rules.craft_xp/2`,
  `harvest_xp/2`. Status: designed.
- **Harvest yields** (no client loot data): primary material of the node's
  tradeskill and tier 2-4 always, secondary 25% (1), rare 5% (1); Mining:
  chunk / crystal / gem; Relic Hunter: Omni-Plasm / Eldan part / reclaimed
  relic (tiers 2-5); Survivalist: wood; Farmer: the plant of the node's look
  (its Creature2 display group, one per plant; the twenty groups are a table in
  `Harvest.Yields`), 3-6 for the overgrown nodes (TradeskillHarvestingInfo
  169-188, one per plant; the "Giant Growth" nodes) and 2-4 for the others.
  Basis: TradeskillMaterial categories and order; the plant of each display
  group was matched through the English node and item names (derived: all 60
  plant nodes, 20 plain pairs and 20 overgrown, agree with the node's name).
  No name is read, so the language of the server's text table does not change
  a yield; mushroom nodes (Growthshroom, Harvestshroom, Renewshroom) give
  nothing. Where: `Harvest.Yields`. Status: designed; to tune.
- **A rune item's element is read from its Item2Type id, not its name**
  (352-358 and 419-425 the single elements, 404-418 and 426-441 the fifteen
  combinations, 432 no rune): all 2,264 items of the rune family (1,331 runes
  and 933 that are none) get the same result as from the English type names. Where: `BezgelorData.Runes` `@type_elements`.
  Status: derived (the pairs follow the English type names).
- **A gathered node is gone for everyone and returns after 3-5 minutes**
  (random). Where: `Zone.Harvest:@respawn_ms`. Status: designed; to tune.
- **The gatherer alone owns the yield** (the group HarvestLootRule is not
  applied). Where: `Zone.Loot.harvested/4`. Status: designed.
- **Harvest reach is the service reach** (GameFormula 237, 20 units); no
  harvesting cast or tool (Laser Pickaxe, Relic Blaster, Chainsaw) is
  required. Where: `Zone.Harvest`, `Interaction.range/0`. Status: designed;
  client check (the client may cast its own gather spell).
- **Looted and harvested materials go to the supply satchel first** while
  their slot has room; crafting takes from the satchel first, then the bags.
  Basis: retail behaviour (the satchel fills from gathering). Where:
  `Zone.Loot.to_satchel/4`, `Crafting.Materials.plan/4`. Status: designed.
- **A grid additive lands at a uniformly random point of its radius around
  the estimate.** The client draws the circle; the server owns the cursor.
  Where: `Crafting.Grid.apply_additive/3`. Status: designed; client check.
- **Discoverable variant coordinates**: per character, chosen when the parent
  is first crafted, at a random distance in the `vectorX`..`vectorY` band
  and within 22.5 degrees of `discoverableAngle` (counter-clockwise from +X).
  Where: `Crafting.Grid.discovery_point/2`. Status: designed (angle convention
  and spread are a guess; client check).
- **Hot/cold thresholds**: Hot within 1.0 of the nearest undiscovered
  variant's circle, Warm within 2.5, else Cold; direction 8-way with north
  +Y. Where: `Crafting.Grid:@hot/@warm`. Status: designed; to tune.
- **A grid miss crafts the base schematic** (pass, base output); failXp is
  not used for grid crafts. Where: `Crafting.outcome/4`. Status: designed.
- **Materials and additives are taken when the craft completes**, not when it
  starts; abandoning takes nothing; additives cost no credits (the client's
  AdditiveCost modifier is not sent). Where: `Crafting`. Status: designed.
- **A refused completion ends the client's craft with a fail (no item, no
  XP)**, so its window doesn't wait. Where: `Handler.TradeskillHandler`.
  Status: designed.
- **Runecrafting and universal (Master Craftsman) schematics take any
  crafting station** (no engraving station or Master Craftsman is spawned).
  Where: `Crafting.station_ok?/3`. Status: designed.
- **A talent reset costs the respecCost of the highest talent tier picked**
  (the client asks the server for the cost; the table gives one per tier), in
  Crafting Vouchers (see "Work orders"). Where: `Tradeskills.Rules.reset_talents/2`.
  Status: derived.
- **A talent pick's tier is the one holding the picked bonus**; the
  message's tier number is not trusted. Where:
  `Tradeskills.Rules.pick_talent/2`. Status: designed.
- **Tradeskill achievement rewards go to the tradeskill whose TradeskillTier
  (or Tradeskill) row has the achievement's category.** Where:
  `BezgelorData.Tradeskills.achievement_reward/1`. Status: derived.
- **At most 100 crafts per auto-craft message.** Where:
  `Crafting:@max_count`. Status: designed.
- **Harvest nodes, mailboxes, bind points, portals and crafting stations
  skip the creature AI tick** (no aggro scan). Where:
  `Zone.Creatures.plain_object?/1`. Status: designed (performance).

### Tradeskill bonuses (#115): talents take effect

Research: `docs/research/2026-10-11-crafting.md`, section 8. The bonus rows
(TradeskillBonus) are the client's; what each type does is read from their
tooltips and the client's property use (labelled in
`BezgelorWorld.Tradeskills.Modifiers`). Only the 7 crafting tradeskills have
talents; the tables have none for harvesting (so no harvest talent exists to
apply).

- **Bonuses come from picked talents (active tradeskills only) and the bonus
  rows an achievement grants** (`TradeskillBonus.achievementId`); the 100
  other rows (specialisations of the pre-revamp circuit system) are granted
  by nothing we have. Where: `Modifiers.bonus_ids/2`. Status: derived.
- **Material reductions (type 6) never take a material below 1 per craft.**
  Basis: "reduces requirements by up to 2". Where: `Modifiers.reduce_materials/5`.
  Status: guess.
- **Output multipliers (type 10) round to the nearest whole item and never
  go below the base.** Where: `Modifiers.output_count/4`. Status: guess.
- **Return/free chances (type 11) are one roll per craft and entry; a hit
  frees every material of the entry's type (0: all)**, and the freed items
  are listed in ServerCraftingFinish.materials_returned. Basis: tooltips
  "chance to return ingredients", "reduce omni-plasm costs to zero". Where:
  `Modifiers.free_materials/6`. Status: derived.
- **Additive cost multipliers (type 14, below 1) are applied as the chance
  an additive is kept** (cost 0.9: kept 10% of the time). Basis: additives
  cost no credits here (the client's own cost is a money amount we do not
  charge), so the expected saving is paid in items. Where:
  `Crafting.used_additives/3`. Status: guess.
- **Type 16 reads two ways**: below 1 it narrows the spread of additives on
  the axis (cooking), above 1 it widens the targets on that axis
  (Architect). The rows' tooltips disagree on the direction; the sign of
  value - 1 decides. Where: `Modifiers.additive_spread/3`,
  `target_radius/4`. Status: guess; client check.
- **Grid axes of an additive are its vector's dominant direction** (east 1,
  north 2, west 3, south 4, the client's hit-zone ids). Where:
  `Modifiers.axis/1`. Status: derived.
- **Experience multipliers scale and round to the nearest point.** Where:
  `Modifiers.scale_xp/2`. Status: guess.
- **Maker's marks (type 13), personal stations (4), extra catalysts and
  ingredient access (27, 28) are not applied.** Where: `Modifiers` moduledoc.
  Status: open.

### Circuit crafting (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 9. The arithmetic is
the client's (GameFormula 1229, 1246, 1247, 1253 and the decompiled circuit
code); only the choices below are designed.

- **The server chooses each socket's crafting group at the start of a
  craft**, uniformly among the groups its ItemStat slot allows, without the
  groups the character's talents removed (bonus type 12; kept if that would
  leave none). The client has the field (GlyphData) but no table says how
  they are picked. Where: `Crafting.Circuit.pick_groups/4`. Status: designed.
- **A power core is consumed on every circuit craft, pass or fail**, and a
  failed craft also consumes the materials and gives the schematic's fail
  output and failXp. Basis: the fail output and failXp columns exist; retail
  accounts (a failed circuit craft loses everything). Where:
  `Crafting.circuit_completion/6`. Status: designed.
- **A crafted item takes the power level of its core**: the item message
  carries the core's item id (the client hands it to its stat calculation), and
  the server's stats formulas use the core's power level instead of the item
  row's. Basis: the item message field and the circuit window's core
  selection (reference); the server-side use of the level is derived. Where:
  `ItemProperties.properties/2`, `NetworkItem.circuit_fields/1`. Status:
  derived; client check.
- **A failure is rolled once, against the chance the client displays.**
  Where: `Circuit.fails?/2`. Status: designed.
- **The expected budget the failure ratio divides by is the sum of the slots'
  budget shares (1).** The client's own denominator is a computed field we
  could not trace; the craft logs the ratio, chance and cap so the numbers
  can be compared with the window. Where: `Circuit.evaluate/1`. Status:
  derived; client check.
- **A universal schematic (one-use, tier 0) needs no core and accepts no
  failure chance.** Basis: the client skips the core for `bIsUniversal`
  and clears `bIsValidCraft` for any chance on a one-use schematic. Where:
  `Circuit.evaluate/1`. Status: derived.
- **Microchips do not exist in this client** (CraftingLib marks them
  deprecated); the item message's Microchips array carries the five stat
  multipliers as float32 (the client's item construction defaults missing
  entries to 1.0 and passes the array to its stat calculation). Where:
  `Packets.World.NetworkItem.circuit_fields/1`. Status: derived from the
  decompiled item code; client check (the crafted item's tooltip).
- **No credits are charged for a circuit craft** (the client shows a cost
  field when one exists; no table gives an amount). Where: `Crafting`.
  Status: designed.
- **Maker's marks** (bonus type 13) are stored in the item's circuit data
  (`maker`); no known wire field shows them. Status: open.

### Salvage (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 10. What can be
salvaged (Salvage and SalvageException) and the crit chance
(ItemQuality.salvageCritChance) are the client's; the yield is not.

- **The yield is a material family by item type and a tier by power level**:
  heavy armour, weapons, shields and attachments give ore; medium armour
  leather; light armour cloth; support systems and implants Omni-Plasm; decor
  wood; exceptions follow their type (ore when it has none). Basis: the
  satchel's material categories and the crafting tradeskills that use them
  (Armorer and Weaponsmith ore, Outfitter leather, Tailor cloth). Where:
  `Crafting.Salvage.family/1`. Status: designed.
- **The tier starts at the Weaponsmith's `itemLevelMin` of each tier** (20,
  30, 40, 50), capped at 5 (no sixth-tier materials). Where:
  `Crafting.Salvage.tier_for_level/1`. Status: derived.
- **Counts: primary 1 or 2 (+1 for excellent items and better), secondary
  30% (1), rare 5% (1); a crit doubles every count.** Where:
  `Crafting.Salvage.roll/2`. Status: designed; to tune.
- **Salvaging a stack takes one item; materials go to the satchel while it
  has room, the rest to the bags, and a full bag cancels the whole order.**
  Where: `Crafting.Salvage.salvage/3`. Status: designed.
- **The Salvage button and a loot bag's right-click are read as
  ClientItemUseLootBag (0x015E: ItemLocation, then a 64-bit field taken as the
  item guid).** The name is the message table's; the NexusForeverBots review
  reads it as the Salvage button; the item is taken from the location, or by
  the guid when that slot is empty. `!tradeskill salvage <itemId>` still works.
  Where: `Crafting.Salvage.use_item/2`, `Handler.TradeskillHandler`. Status:
  derived; client check (what the button sends for ordinary gear, and what the
  64-bit field holds).

### Loot bags

No client table says what a loot bag (Item2Type 449, 450 or 451) holds. Only
the bags below have contents. A loot bag with no contents is never salvaged
into crafting materials: it is refused and stays in the bags (Daily Rewards
report: 13 login-day bags, such as 84949 Hefty Sack of Service Tokens and 83615
Nexus Survival Kit, had been salvaged into materials).

- **The two Sacks of Service Tokens (84946 small, 84949 hefty) give service
  tokens on the account (AccountCurrencyType 9): 30 and 140.** The tooltips
  name the token and the size ("a small quantity", "a moderate quantity");
  the amounts are the client's small and moderate service-token bundles
  (AccountItem rows of 30 and 140). The amounts are the owner's call. Where:
  `Crafting.LootBags`, `Crafting.Salvage`. Status: token and size derived,
  amounts designed.
- **Not designed, so refused:** the other loot bags of the login days
  (Satchel and Packet of OmniBits, Plump Purse, Crafting Vouchers, Elder Gem
  Voucher, Renown Certificate, Medal of Glory, Common Dye Bag, Assorted
  Runecrafting Bag, Crafting Material Bag, Housing Decor Bag, Phageform Mount
  Customization, Nexus Survival Kit). Their tooltips name what they hold, but
  no amount or item list is in the client. Owner's call.

- **Protostar's Revolutionary Rucksack 1-10 (80875-80884) each give the next
  rucksack and 25 x the bag's required level squared copper** (225 copper at
  level 3, 6 gold 25 silver at level 50: twenty kills of the bag's level at
  the 1.25 x level^2 kill credits); the tenth gives credits only. A bag above
  the character's level stays shut. Every new character gets the first
  (CharacterCreation), so this is the first loot bag players open (production
  report 3). Where: `Crafting.LootBags`. Status: designed guess; retail
  contents unknown.
- **The first rucksack also gives the two provisional mount licences**
  (Velocirex 49854, Equivar 49979). Basis: the 2016 patch notes say the
  rucksack gives provisional licences at level 3
  (`docs/research/2026-10-28-patch-notes-archive-review.md`, T094); which
  licences and how many is designed. Where: `Crafting.LootBags`. Status:
  derived.

### Runecrafting (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 11. The messages,
the result codes, the slot encoding in the item message (three bits per slot
from bit 7 of RandomGlyphData, the runes in Glyphs), the rune elements (by
Item2Type) and the slots per quality (ItemQuality `defaultRunes`/`maxRunes`)
are the client's. Making a rune is an ordinary auto-craft of the Runecrafting
schematics (their cost in credits is not charged).

- **A drop's default rune slots are drawn at random, once, from the item's
  database id** (never Fusion); fixed-socket items (ItemRuneInstance) keep
  theirs. The client's ItemRuneSlotRandomization table is empty. Where:
  `BezgelorData.Runes.default_slots/2`. Status: designed.
- **Only gear of Good quality and better (armour, weapons) carries rune
  slots** (the table gives 0 maxRunes below). Where: `Runes.gear?/1`. Status:
  derived.
- **Credits: recovering a rune costs power level x the quality's
  runeCostMultiplier x 20 copper, adding a slot x 100 x (slots + 1), rerolling
  an empty slot x 60.** The client computes its own prices natively
  (`GetEngravingInfo`) and shows them; these differ. Destroying a rune and
  installing are free. Where: `Runecrafting.cost/3`. Status: designed; to
  tune; client check.
- **Choosing an element (add slot, reroll) and recovering with the group
  currency cost Service Tokens in the client, which this server does not
  grant: they answer InsufficientFund**; the random choices are served. Where:
  `Runecrafting`. Status: designed.
- **A rune of the same item twice on one item is refused (DuplicateRune);**
  an occupied slot must be cleared first (RuneExists). Basis: the result
  codes exist. Where: `Runecrafting.plan_install/3`. Status: derived.
- **Engraving gear (install, clear, add slot, reroll) needs no station.** The
  client's Runecrafting window disables only rune creation away from an
  engraving station (`IsAtEngravingStation`, Runecrafting.lua); a station check
  here refused installs in Settler's Reach (production report 4). Where:
  `Runecrafting`. Status: derived.
- **"Add rune slot" goes up to the client's own limit, fixed-socket gear
  included.** The limit is the item's rune instance's `socketCountMax` when
  non-zero, else its quality's `maxRunes`, plus one for item flag bit 12
  (`0x1000`; no item in this client has it), at most 8; the add check leaves
  out slots that RandomGlyphData bits 0-2 mark as not counting (sent as 0
  here), unsigned. The server refused every add on fixed-socket gear, while the
  client offered it: the Rune Rundown shoulders (84804-84806, one fixed Life
  socket, instance 139 with `socketCountMax` 0, quality 3 with `maxRunes` 2)
  now take one more slot (production report 5, bez-x8q7). Of 431 fixed-socket
  items, 185 gain an addable slot. Rerolling a fixed socket stays refused.
  Basis: the client's limit function `0x14040efb0` and its add-info check
  (`0x1405a20d0`), read from the disassembly of WildStar64.exe 16042 on
  2026-11-30 (owner decision the same day). Where: `Runes.add_limit/1`,
  `Runes.may_add_slot?/3`, `Runecrafting.add_slot/2`. Status: derived from the
  client's limit function, medium confidence; to be confirmed in a client.
- **A slot index in Clear and Reroll is read as 0-based (1-based when that
  names no valid slot).** The Lua passes 1-based numbers; the native
  conversion is not known. Status: open; client check.
- **Rune set bonuses** (a community contribution). A set's power is the sum of
  the power of its runes installed in worn, unbroken gear; each bonus whose
  required power that reaches adds its offset to the property (from the
  property's default) or multiplies the property by its scalar, scalars
  multiplying each other. A bonus that grants a spell puts it on as a lasting
  passive; many such spells use triggers the server does not handle yet, and
  set debuffs may land on the wearer. Where: `item_properties.ex`
  `set_bonuses/1`, `equipment_refresh.ex` `sync_set_spells/3`. Status: designed
  (how bonuses combine; the tables are the client's).

### Work orders: tradeskill quests (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 12. Work orders are
the 681 Quest2 rows of category 53 (type 5), 567 of them daily; the quest
system already offers (Creature2 givers: the Work Order Boards and officers),
repeats and rewards them. Added: the objective and reward types they need.

- **Reward type 4 is tradeskill XP**: objectId a TradeskillTier (its
  tradeskill gets the XP), objectAmount the XP; reward type 3 with currency 4
  is Crafting Vouchers. Basis: the rows (objectId 34 is Technologist tier 1,
  amounts 100 to 316) and the client text "fill work orders to gain
  experience and crafting vouchers". An inactive tradeskill gets nothing.
  Where: `Quest.QuestLog.reward_entry/1`, `Zone.PlayerQuests`. Status:
  derived.
- **ObtainSchematic (38) counts the schematic's output item in the bags,
  like CollectItem, and the turn-in takes the items.** Basis: the objective
  text "Obtain (schematic) for (NPC)"; the CollectItem rule. Where:
  `Quest.Info.collect_item/1`. Status: derived.
- **CraftSchematic (33) advances on each craft of the schematic (or the
  variant made); LearnTradeskill (37) on learning one.** Where:
  `Tradeskills.QuestHooks`. Status: derived.
- **Objective type 31 (257 objectives, 150 quests, no text) is not driven**:
  those quests cannot progress. Status: open; client check.
- **Resetting talents costs Crafting Vouchers, the tier's respecCost**
  (100 to 12,800), not credits. Basis: the work order text "crafting
  vouchers are used to reset tradeskill talents"; the client takes the
  money type from the cost it computes. Where: `Tradeskills.reset_talents/2`.
  Status: derived; client check (that the reset window shows vouchers).

### Gathering tools and group harvest (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 13. The tools are
the client's items (Item2Types 201, 272, 273, 538; five tiers of power level
10 to 50; the Tool slot, EquippedItem 6) with a gathering spell per tier
(15% damage a pulse to the node for the Novice tool, 25% for the Expert one).

- **Mining, Survivalist and Relic Hunter nodes can be gathered only with a
  matching tool in the Tool slot** (the Multi-Tool matches all three);
  farming needs none. Basis: each tool's activate spell is the "Harvesting"
  spell of its tier, so nothing can be gathered without one; the client has no
  separate rule. Where: `Harvest.Tools.check/2`. Status: derived; client
  check (does the gather work for the user's Tester with a pickaxe, and is
  there a cast bar). Off with `config :bezgelor_world, :require_gathering_tool, false`.
- **A tool gathers nodes up to its tier (power level / 10).** Basis: the five
  tool tiers match the five node tiers (Iron to Galactium); the spells are
  per tier. Where: `Harvest.Tools.tier/1`. Status: designed.
- **Gathering stays instant**: the tools' channel (up to 10 s, a pulse a
  second damaging the node) is not modelled; the node goes at once. Status:
  open (the first client check in the research doc).
- **The tools' own Prerequisites are not enforced when equipping**: they are
  chains of tradeskill rows with Equal comparisons whose meaning is unclear.
  Status: open.
- **A refused gather tells the player why in chat** ("You need a Laser
  Pickaxe equipped...", "...too weak for this node"). Where: `Zone.Harvest`.
  Status: designed.
- **Learning Mining, Survivalist or Relic Hunter grants its Novice tool** (12631
  Laser Pickaxe, 16051 Laser Chainsaw, 17978 Relic Blaster) into the bags,
  unless the character already owns a tool for that tradeskill (any tier or
  the Multi-Tool; equipped, bags or bank). The same grant runs once at world
  entry for every active gathering tradeskill the character knows but has no
  tool for (existing characters). A full bag mails the tool. Basis: retail gave
  the Novice tool not at the trainer but through the tradeskill's first
  mission (the "<Zone> Mining/Survivalist/Relic Hunter Expedition" quests,
  type 5, in the Tradeskill Hub: "Talk to <NPC> to get your Novice's Laser
  Pickaxe", "Equip the ...", then collect 5 ore; the completion text says the
  NPC "gave you a shiny new" tool); this server grants it at learning so
  gathering does not depend on those hub quests being playable. The player
  equips the tool, as in retail. Where: `Harvest.StarterTools`
  (`Tradeskills.learn/3`, `MapEntry.add_to_map/4`). Status: designed; client
  check (learn Mining at a trainer, see the pickaxe in the bags, equip it,
  gather). Off together with the tool rule by `:require_gathering_tool` false.
- **Nodes without TradeskillHarvestingInfo (quest Fallen Trees, farming plants
  of quests) need no tool.** Basis: the tool rule applies to nodes of a
  tradeskill that has tools; the retail quest "Mining Basics" says to
  "harvest ore from iron nodes by attacking it". Where: `Harvest.Tools.check/2`.
  Status: derived.
- **The group harvest rule is applied**: FirstTagger (1, the default) leaves
  the yield to the harvester; RoundRobin (0) shares the drops among the group
  members near the node in turn (the loot round-robin: a drop belongs to its
  turn's member for `round_robin_ffa_after_ms`, then anyone in the party).
  Basis: GroupLib.HarvestLootRule and the loot rules' own definitions. Where:
  `Zone.Loot.harvest_party/4`. Status: designed.

### Tradeskill achievements (#115)

Research: `docs/research/2026-10-11-crafting.md`, section 14. The client has no
table for what an achievement type counts; these are read from the data
(`BezgelorData.AchievementTypes`).

- **76 (crafting counts) and 77 (salvage counts) are counters over the
  checklist's items**: every craft (or salvage) of an item in the checklist
  adds to one counter that completes at `value`; the checklist rows are a
  filter, not bits (rows 2 with value 4 would be impossible as bits). Basis:
  the data (`value` is larger than the number of checklist rows in 23 of the 73
  type 76 achievements and in all 33 of type 77). Where: style
  `:checklist_count`. Status: derived.
- **40 (crafted every piece) is a bit checklist over the Item2 crafted** and
  **44 (learned every schematic) over the schematic ids**, both completing
  with the last bit. Only schematics learned from now on count; ones already
  known do not. Status: derived (44's retroactive count: designed).
- **33 (salvaged N items) counts the items that meet the achievement's
  `prerequisiteIdObjective`**, for the Prerequisite types 133 (Item2Family),
  134 (Item2Category) and 137 (item level = the item's power level, compared
  with the Prerequisite's comparison, 4 = greater). The 23 objective
  prerequisites that use other types (136, 146, 11, 19) never match, so their
  achievements do not advance. Status: derived; the types 136 and 146 are open.
- **Type 7 (a mixed checklist of schematics and quests) stays unreachable**:
  its ids cannot be told apart. Status: open.

## Marketplace: commodity exchange (CX) and auction house (AH)

Research: `docs/research/2026-10-12-marketplace.md` (every rule labelled
reference / derived / guess). NexusForever has the packet models only. Values
the client's tables give are *not* repeated here except where we round or apply
them our own way: the 12% cut (GameFormula 1075), the 2% buy tax with a 500
copper minimum (1130), 7-day orders and auctions (1074), the 200-unit order
limit (1081), the search page size 30 (a client literal) and the three limits
that are the account's reward properties (RewardPropertyPremiumModifier).
"Rules" is `BezgelorWorld.Marketplace.Rules`, "Db" is `BezgelorDb.Marketplace`,
"Ops" is `BezgelorWorld.Marketplace`.

- **CX orders match by price, then time, and trade at the resting order's
  price.** An incoming buy takes the cheapest sells up to its limit, an
  incoming sell the highest buys down to its limit; the rest rests. Basis:
  the usual order-book rule; the client only shows the best 1/10/50 prices.
  Where: `Db.Matching`. Status: designed.
- **Buy Now / Sell Now (`ForceImmediate`) fill whole or are refused**
  (`CannotFillOrder` when nothing fills, `NotEnoughToFillQuantity` when only
  part does); the order's price is a limit. Basis: the Lua result strings
  "no orders found" / "not enough to fill the quantity". Where: `Db.place_order`.
  Status: designed.
- **The buy tax is charged once, when the order is posted, on
  `price x quantity` (on what was actually spent for a Buy Now), and is never
  refunded** (a cancel returns the held credits only). Basis: the UI adds
  `max(total x 2%, 500)` to the cost it shows; nothing says it is returned.
  Where: `Db.place_order`, `Settings.buy_tax/2`. Status: designed.
- **The seller's cut (12%) is rounded down and taken from every sale on both
  exchanges**; it is a sink (`market.fee`, `kind` commodity_cut / auction_cut).
  Where: `Settings.cut/2`. Status: designed (rounding).
- **A player may trade with themselves** on the CX (they pay the cut), so the
  book never holds crossing orders. Basis: simplest rule that keeps the book
  consistent. Where: `Db.place_order`. Status: designed.
- **CX order limits are counted per side** (open buy orders and open sell
  orders each up to the `CommodityOrders` reward property: 3 on a free
  account, more with the entitlements). Basis: the Lua computes
  `nMaxSlots - nBuy` and `nMaxSlots - nSell` separately. Where:
  `Rules.order_limit/2`, `Db.place_order(:order_limit)`. Status: designed
  (reading of the Lua).
- **A CX order is for stackable, non-bag, non-retired items; an AH listing for
  any non-retired item that is not bound** (a bound stack of a commodity is
  skipped when selling). The client lists commodity categories from its own
  tables (`GetCommodityFamilies`), whose predicate we did not decode; this is
  the server's check that an item could be one. Where:
  `Rules.commodity_item?/1`, `Rules.auctionable?/1`. Status: designed.
- **The commodity price statistics are unit-weighted averages of the best 1,
  10 and 50 units per side, rounded to the nearest copper; 0 when the side is
  empty or has fewer units than asked** (it averages what there is). The
  "count" fields are units, not orders. Basis: the tooltip is titled "Top 1 /
  10 / 50" and the Buy Now window labels the third price "Average buy price".
  Where: `Db.Matching.average_best/3`. Status: designed.
- **`ServerCommodityInfoResults.Orders` lists the best 10 price levels per
  side** (one entry per price, summed quantity, order id 0), never individual
  orders (privacy). The shipped addon does not read it. Where: `Db.price_levels`.
  Status: guess.
- **The AH listing fee is 25% of the stack's vendor value, at least 100
  copper, taken at listing and never refunded**, also when the item sells.
  The client's `GetItemAuctionCost` runs GameFormula 1049 (minimum 100,
  factor 0.25) over the item's value; we take it as the fee and charge
  `max(100, 25% x value x quantity)`. Where: `Rules.listing_fee/3`. Status:
  designed (derived from the client's formula; retail's refund rule unknown).
- **A bid must be at least the minimum bid and above the leading bid; there is
  no minimum increment and no anti-sniping extension.** The client lets the
  default bid equal the current bid; the server refuses it (`BidTooLow`).
  Where: `Db.bid`. Status: designed.
- **A bid's credits are taken at once and held by the auction; an outbid
  leader is refunded by mail immediately**; the leader may buy out and then
  pays only the difference. An amount equal to the buyout is a buyout
  (NexusForever's note on `AmountOffered`). Where: `Db.bid`. Status: designed.
- **A listing with a bid cannot be cancelled by its seller** (`AlreadyHasBid`,
  which the Listings window has a message for); staff can, and the leader gets
  the bid back. Where: `Db.cancel_auction`. Status: reference (Lua) for the
  seller rule, designed for staff.
- **An auction that ends with a bid is won by the leader at that bid; one with
  none returns the item to the seller by mail.** Where: `Db.expire_auctions`.
  Status: designed (retail convention).
- **A leading bidder whose character was deleted forfeits**: the item goes
  back to the seller and the bid is destroyed with the character. Where:
  `Db.expire_auctions`. Status: designed.
- **Every payout and refund is mail from the "Commodities Exchange" or
  "Auction House" system sender** (a GM-type mail from a named system sender,
  the existing mail machinery), not returnable, expiring after the mail
  system's 30 days, at most 10 attachments per mail (more items, more mails).
  The client has sender types 4 (CommodityAuction) and 5 (ItemAuction); we use
  type 2 because its sender name already resolves. Where:
  `Db.Marketplace.Mailer`, `Settings:mail_sender_*`. Status: designed; to test
  in the client (does type 4/5 name itself?).
- **Orders and auctions end in the database, by one sweeper process every 30
  s** (at most 100 of each kind per round, 10 rounds per tick); each end is its
  own transaction. Where: `Marketplace.Sweeper` (`:marketplace_sweep_ms`).
  Status: designed, to tune.
- **Search: page size 30 (client literal), results sorted by the current price
  (`MinBid`), buyout (no buyout last), time left, or an item property (the
  item's base properties from `ItemProperties`).** Property and equippable-by
  filters run on up to 2,000 candidates; a rune-slot filter matches nothing
  (our items have no rune slots). The total is uncapped. Where:
  `Rules.search_opts/1`, `Db.search_auctions/1`. Status: designed.
- **`ExpirationTime` of an auction is the seconds left; of a commodity order a
  FILETIME.** The client compares an auction's with GameFormula 1056
  (300 / 1800 / 7200 / 43200 s) for the "Expiring / Short / Long" labels.
  Status: reference (decompile).
- **Every account has the `EconomyParticipation` entitlement (15)** when it
  has no stored count: the CX, AH and CREDD windows refuse guest accounts
  without it, and every account here is a full one. Where:
  `CharacterListHandler`. Status: designed.
- **The exchanges can be switched off at run time** (portal or
  `Marketplace.set_disabled/1`): clients are told (`ServerMarketplaceStatus`),
  new orders, listings and bids are refused, open ones keep expiring; the
  switch is in memory and resets at a restart. Status: designed.
- **A price, minimum bid, buyout or bid above 10^15 copper (a billion
  platinum) is refused** (`OrderTooBig` / `BidTooHigh`), and an order or
  auction id beyond a signed 64-bit integer is "not found": the client sends
  unsigned 64-bit numbers and a column cannot hold them. Where:
  `Db:@max_amount`, `Db:@max_id`. Status: designed.
- **Marketplace events**: credits paid in are `currency.changed` with `sink:
  market`, what comes back by mail is collected as `source: market`; items sold
  or listed are `item.removed` with `sink: market`; fees are `market.fee`.
  Status: designed.

## Admin portal

- **Loot page permissions:** `loot.view` (tables, simulator, recent drops;
  Moderator and up) and `loot.manage` (realm multipliers; Admin and up),
  seeded in `seeds/permissions.exs` and `seeds/roles.exs`. The simulator runs
  in the page's own process, in the background above 20 000 kills (max
  100 000). Where: `admin/loot_live.ex`. Status: designed.
- **Announcements are ServerRealmBroadcast** (NF `!broadcast message`), at
  tier **Medium** (centre screen and chat) unless the admin picks High or
  Low. Each broadcast is encoded once and sent as raw bytes to every
  connection. Where: `BezgelorWorld.Portal.broadcast_system_message/2`.
  Status: NF packet; the default tier is designed.
- **Zone broadcast:** the same packet, sent only to one zone's sessions. NF
  only broadcasts realm-wide. Where: `Portal.broadcast_to_zone/3`. Status:
  designed.
- **Admin item grant: offline characters only**, straight into the bags
  through `BezgelorWorld.Inventory` (reason PlayerRequested, as
  `!item add`). An online character is refused, because its connection owns
  inventory changes. Items for an online character (or credits with a message,
  to a list or everyone) go by system mail instead (`/admin/mail`, see "Mail").
  Where: `Portal.grant_item/3`. Status: designed.
- **Admin currency grant is a database write.** An online player sees it
  only after relogging, because no ServerCombatReward is sent. Where:
  `EconomyLive` and the admin `CharacterDetailLive`. Status: designed, a
  known gap.
- **Zone instance info: 1 s timeout**; an instance that doesn't answer is
  left out of the list. Where: `Portal.list_zone_instances/0`. Status:
  designed.
- **Portal refresh intervals:** Server Operations every 10 s, Zone
  Instances every 5 s. Status: designed.
- **Dropped from the portal** (backed by invented code that never reached
  the game): maintenance mode, MOTD, zone restart, the Events page (public
  events and world bosses), dungeon instances, lockouts, teleport out, mail
  gifts, the guild and tradeskill tabs, and fake analytics counters (CPU now
  shows "n/a"). What each becomes is in
  `docs/research/2026-10-10-portal-audit.md`. Status: dropped (F1).

## Roles and permissions

docs/design/roles-and-permissions.md.

- **Six risk tiers** (`read`, `assist`, `character`, `economy`, `world`,
  `admin`) **and twelve domains**; every permission declares one of each.
  Each permission's tier and domain is our judgement of the harm it can do and
  the part of the game it touches (bans are `admin` in `social`, so moderators
  have them; mounts and costumes are `economy`; guild management is `world`).
  NF's RBAC has flat permission lists per role. Where:
  `BezgelorDb.Authorization.Registry`. Status: designed (owner-approved
  2026-10-21).
- **Roles are rules** over tiers and domains, plus include and exclude keys:
  Player nothing (the Signature entitlement), Moderator `read` everywhere plus
  the `social` domain, Game Master `read`/`assist`/`character`, Senior GM
  adds `economy` and `world`, Admin every tier, Super Admin everything. The
  six built-in roles' rules are fixed in code and reapplied at every boot and
  seed. Where: `BezgelorDb.Authorization.Rules.builtin/0`. Status: designed
  (owner-approved 2026-10-21).
- **Super-admin-only keys**: role management (`admin.manage_roles`,
  `admin.assign_roles`, `roles.*`), `users.impersonate`,
  `economy.rollback_transactions`, `mail.send_broadcast`,
  `server.maintenance_mode`, `server.restart_zones`. Tiers and domains never
  match them, so an Admin cannot make itself a Super Admin. Where: `Registry`
  (`restricted: :super_admin`). Status: designed.
- **Each command form's key**, and a verb's default is its most powerful key
  (a misspelt or new sub-command never needs less). Read-only forms (`list`,
  `info`, the bare verb that shows state) need a `read` key. Where:
  `BezgelorWorld.CommandPermissions`. Status: designed.
- **Each admin page needs its own key** (the one its sidebar link already
  named); any staff key opens the panel. Where: `BezgelorPortalWeb.AdminPages`,
  `Live.Hooks` `:require_admin_page`. Status: designed.
- **Permissions and rules are written at every boot**, not only by the seeds,
  so a new permission reaches its roles without a seed run; a role made by hand
  before rules keeps its list until edited. Where:
  `BezgelorDb.Authorization.Sync`, `config :bezgelor_db,
  sync_permissions_at_boot`. Status: designed.
- **GM command audit:** every privileged command, run or refused, goes to the
  admin audit log (`gm_command.<verb>`, the command line, the permission, the
  outcome), readable by `read` holders; commands let through only by the
  development switch are not audited. Refusals of one verb for one account
  within 60 s of its last refusal row add to that row (a count, the time and
  the last command line) instead of writing new rows, so a player repeating a
  request they may not make writes at most one row per verb a minute; the
  first refusal of each verb is always its own row. Why: every refused request
  from an ordinary player (typed or from the Field Kit) was a row of its own
  and could bury the staff entries. Where:
  `BezgelorDb.Authorization.log_gm_command/2` (`@denied_collapse_s`). Status:
  designed.
- **Default roles may grant tester or staff permissions only on an instance
  labelled `testing` or `staging`.** An allow-list, so every other label
  (`production`, none, `prod`, `live`, a typo) is treated as production and a
  mistake fails closed. Checked at boot (the world server refuses to start)
  and again when a default role's name, rule or permissions change (the change
  is refused). Where: `BezgelorDb.Authorization.DefaultRoles`
  (`@allowed_labels`), `BezgelorWorld.InstanceGuard`, `BezgelorDb.Authorization`.
  Status: designed.

## Player bug reports (`!bug`, the client windows, the br tracker)

Design: `docs/design/bug-reports.md`. Retail's Report a Bug window is a client table
(BugCategory, BugSubcategory) and one message; everything after the message (what is
stored, the conversation, the tracker, the replies) is our design.

- **Rate limit per account:** at least 10 s between two reports and at most 20 in any
  hour, counted from the stored reports (so it holds across restarts and across the
  account's characters). Why: a player may want to report two or three related things in a
  sitting, but a script or a grudge must not flood the tracker; the numbers are a guess at
  a polite human. Where: `config :bezgelor_world, :bug_reports, min_gap_s:, max_per_hour:`
  (defaults in `BezgelorWorld.BugReport.Reports`). Status: designed, to tune.
- **Description limit 500 characters.** The client's own window disables its button above
  500 (`ErrorDialog.lua`), so `!bug` and the DB column use the same. Where:
  `BezgelorDb.Schema.BugReport.max_description/0`. Status: taken from the client.
- **The `!bug` areas:** quest, combat or ability, item or vendor, NPC or creature,
  housing, crafting, PvP or instance, other, in that order, with plain-language labels.
  Why: the project owner's list; the client's ten categories are about art, audio and UI
  too, which a player in a hurry does not need. Where: `BezgelorWorld.BugReport.Categories`.
  Status: user decision.
- **Client subcategory to area:** each of the 38 BugSubcategory rows maps to one of our
  areas (Quest/* to quest, Creature/NPC to npc, Economy/Vendors to item, Economy/Tradeskills
  to crafting, UI/Quest Tracker to quest, UI/Action Bar to combat, everything about art,
  audio, technical issues and the other UI panels to other). Why: so both doors give the
  same labels. Where: `Categories` (`@client`). Status: designed.
- **A bare yes or no is not a description** (`!bug yes`, `ok`,
  `send`, `y`, `no`, `n` at the area, quest, problem, ability or description step): the
  words already kept stay, and the question is asked again with "Nothing is sent yet".
  Other text at those steps still replaces the description. Why: bug report 5 said only
  "yes": the player's `!bug yes` at the ability list had replaced their description, and
  the following answers sent it. Where: `BezgelorWorld.BugReport.Conversation`
  (`keep_text/3`, `confirmation?/1`). Status: designed.
- **No confirm step**: the report is sent as soon as the player's words are in and every
  question is answered; the reply shows the summary with the thanks. Why: the owner's call
  (2026-10-17): the extra `!bug yes` was one step too many, and the description is already the
  player's deliberate act. `!bug cancel` stops at any step before that. Where:
  `BezgelorWorld.BugReport.Conversation` (`submit/1`). Status: designed.
- **Conversation idle time: 10 minutes**, then the half-made report is dropped with a
  note. Why: the state is only in the connection; a quest log lookup an hour later would
  describe a different moment. Where: `BezgelorWorld.BugReport.Conversation` (`@ttl_ms`).
  Status: designed.
- **What the conversation offers:** at most 15 current quests, 8 recent distinct abilities,
  the current target. Why: a chat window shows few lines; a list longer than a screen is
  not read. Where: `Conversation`, `Context.recent_abilities/1`. Status: designed.
- **Context window: the 60 s before the report** for game events and log lines (the
  project owner's figure); 5 minutes for "Unhandled message" warnings, which are rare and
  tell more when older; at most 40 events, 60 log lines, 10 casts. Where:
  `BezgelorWorld.BugReport.Context`, `Activity`. Status: user decision (60 s), designed
  (the rest).
- **Log buffer:** the lines of a character at info and up, all warnings, 5 minutes, 4000
  lines, 300 characters per line, lines tagged `[Chat]` or `[Moderation]` never, e-mail
  and IPv4 addresses replaced. Why: enough to cover the window cheaply (one ETS insert per
  kept line) and nothing private. Where: `BezgelorWorld.BugReport.LogBuffer`. Status:
  designed.
- **Beads carry no names.** The tracker file is committed with the code, which may be
  public, so a bead says "a Warrior, level 3", the report number and the player's own
  words; the character's name is replaced by `<player>` in the text and log lines. Where:
  `BezgelorWorld.BugReport.Bead`. Status: designed (privacy).
- **Bead conventions:** type bug, priority 2, labels `player-report`, `area-*`, `source-*`,
  `quest-<id>`, external reference `bugreport:<id>`. Status mapping: `confirmed` label or
  in progress is confirmed; closed with label `fixed` or a reason starting Fixed/Completed
  is fixed; `wontfix` or "Won't fix" is won't fix; `duplicate` or "Duplicate" is
  duplicate; any other close is closed. A bead comment starting `Reply to player:` is
  appended to the mail. Where: `BezgelorWorld.BugReport.Status`, `Bead`. Status: designed.
- **Sync: every 5 minutes** (first run 15 s after start), a 30 s limit per `br` call,
  off unless `sync_enabled` (on in dev). Why: reports are not urgent; the tracker is a
  local tool. Where: `config :bezgelor_world, :bug_reports, sync_interval_ms:`,
  `BezgelorWorld.BugReport.Syncer`, `Br`. Status: designed.
- **Reply mail:** from "Game Master", no attachments or credits, one mail per decision
  (confirmed, fixed, won't fix, duplicate, closed) and never twice for the same status.
  Why: players should hear back, but a reward per report invites farming. Where:
  `BezgelorWorld.BugReport.Replies`. Status: designed.
- **ClientReportBug field order:** the two 32-bit fields are read as unit first, quest
  second (the Lua call's argument order and the struct offsets); if the quest field is no
  Quest2 id but the unit field is, they are swapped. Why: not yet seen on the wire. Where:
  `BezgelorWorld.Handler.BugReportHandler`. Status: guess, check in the client test.
- **ClientIncidentReport (Report Player):** reason and source numbers follow the order of
  the Lua enum names; the report is logged and put on the event stream, the "ignore this
  player" box is read but not acted on. Where: `BezgelorProtocol.Packets.World.ClientIncidentReport`,
  `BugReportHandler.incident/2`. Status: guess (numbers), designed (no action yet).
- **Staff permissions:** `bugs.view` (list and open reports; opening one is audited,
  `bugs.view_report`) and `bugs.manage` (run the sync, audited, `bugs.sync`). Super Admin
  and Admin hold both. Where: `seeds/permissions.exs`, `seeds/roles.exs`. Status: designed.

## The Field Kit addon (ICComm requests)

Design: `docs/design/field-kit.md`. ICComm is the client's (docs/research/2026-10-22-addon-channel.md);
the channel name, the protocol and every limit below are ours.

- **Channel `BezgelorFieldKit`, Global, one id per player.** Any other name or type is refused
  with `BadName`; nothing is relayed between players. Why: the channel is a private line to the
  server, not a chat. Where: `BezgelorWorld.FieldKit`, `Handler.FieldKitHandler`. Status: designed.
- **Requests: at most 30 in 10 seconds per player**, the rest answered `throttled`. Why: a
  window's clicks never come near it; a script looping on a teleport does. The window is per
  connection and survives the channel being closed and reopened. Where:
  `Handler.FieldKitHandler` (`@max_per_window`, `@window_ms`). Status: designed, to tune.
- **Channel joins: at most 5 in 10 seconds per connection**, the rest ignored; the join reply's
  resends (after 1, 3 and 8 s) are scheduled once per channel while they are pending, not once per
  join. Why: the client joins once per session (a few times with `/reloadui` and a character
  switch); each join started three timers and processes, so a looping client could pile them up.
  Where: `Handler.FieldKitHandler` (`@max_joins_per_window`, `@resend_after_ms`). Status: designed.
- **A request is at most 8 KiB.** Why: the longest real request (a bug report of 500 characters
  with its fields) is under 1 KiB; the client could send 50000 characters. Where:
  `FieldKit.Protocol` (`@max_request_bytes`). Status: designed.
- **Addon timeouts: 8 s for the channel to open, three tries, 12 s per request, 45 s for a
  quest setup.** Why: a join is answered at once by a server that has the Field Kit; a setup
  can wait on a zone and a teleport. Where: `addons/BezgelorFieldKit/Config.lua`. Status:
  designed, to tune.
- **Quest setup order: reset, level, prep, add, travel; a failed step stops the rest; the level
  is only raised; `level` alone is the quest's `preq_level` (at least 1).** Why: the order a
  tester does it by hand; a step after a failed one would test the wrong state. Where:
  `BezgelorWorld.QuestSetup`. Status: designed.
- **A fix counts as deployed when git says the running commit contains the commit the bead's close
  reason names; with no commit, no git or a commit git does not know, when the server started after
  the bead was closed.** Why: the owner wants a player asked to check a fix only once it is in the
  server they play on; the commit is exact where it is known, a restart is the next best sign.
  Where: `BezgelorWorld.BugReport.Deploy`, docs/design/bug-reports.md ("The retest queue"). Status:
  designed.
- **A player's "still broken" note: 1 to 300 characters; staff text for players (Known issue,
  Workaround, GM workaround, Retest): the last such comment, at most 600 characters.** Why: one or
  two sentences, as the 500-character report and the 600-character reply note. Where:
  `BezgelorDb.Schema.BugReport` (`@max_note`), `BugReport.Status.comment/2`. Status: designed.
- **`/c why quest` names at most 4 creatures per step; `known.quests` takes at most 40 quest ids;
  `objective` is 0 to 31.** Why: a chat answer stays a few lines; a quest log holds fewer quests
  than 40; quests have at most six objectives. Where: `BezgelorWorld.Why.Objective`
  (`@max_units`), `FieldKit.Requests` (`@max_known_quests`, `step_index/1`). Status: designed.
- **Add-on errors: the add-on keeps the last 5 it could not send, in the account's saved
  settings, and sends the same error (message and place) once, counting the rest; the server files
  at most 10 distinct ones per connection and 30 new reports per account in any hour (counted from
  the stored reports), outside the player's report limit, and the same one again answers with the
  report already filed. An error at the same place in the same add-on version as an open report
  (received, filed, confirmed) joins it, from any player, keeping up to 10 distinct messages. A
  message is sent cut to 300 characters, a stack to 1500, the step to 80; the server takes 500,
  4000 and 200.** Why: an error in a one-second timer would otherwise send sixty reports a minute;
  five cover a session's distinct faults, and a stack of twenty frames fits in 1500 characters, well
  within the 8 KiB request. Each report becomes a bead at the next sync, so the per-connection limit
  alone let a relogging client file without end, and one fault hit by many players (each a little
  different message) filed one bead each; 30 an hour is well above a real add-on's faults in a
  session, and the place and version name the fault better than its message. Where:
  `addons/BezgelorFieldKit/Errors.lua` (`knKeep`, `knMessage`, `knStack`, `knStep`),
  `BezgelorWorld.BugReport.Reports` (`@max_addon_errors`, `@default_max_addon_errors_per_hour`,
  `config :bezgelor_world, :bug_reports, max_addon_errors_per_hour:`), `BezgelorDb.BugReports`
  (`open_addon_error/3`, `@max_addon_error_messages`), `FieldKit.Requests` (`client.error`).
  Status: designed, to tune.
- **The add-on asks for known issues when the channel opens and when the quest log changes, at
  most every 3 s.** Why: a burst of quest updates (a kill counting for several steps) asks once.
  Where: `addons/BezgelorFieldKit/Tracker.lua` (`OnQuestLogChanged`). Status: designed, to tune.
- **The title logo: the logo upright, no shadow and no animation, in the top-left 256 x 170 of a
  256 x 256 texture with 2 px clear around it; shown 124 x 82 px, centred, 10 px from the window's
  top, with the window 40 px taller (620 x 800) and the tabs and pages 40 px lower.** Why: the
  owner asked for the logo in place of the title words, upright and inside the window, in place of
  the corner badge (which never showed); 82 px keeps the lettering readable, and a texture about
  twice the shown size keeps it sharp at larger UI scales. Where: `tools/field_kit/logo.py`
  (`REGION`, `PAD`), `addons/BezgelorFieldKit/FieldKit.xml` (`Logo`, `Title`, the tabs and pages),
  `FieldKit.lua` (`LayoutTabs`, `LogoInit`), `FieldKitSprites.xml`. Status: designed, to check in
  game.

## Login notices (character select and in game)

Design: `docs/design/login-notices.md`; research: `docs/research/2026-10-13-welcome-window.md`.
The client's Welcome window cannot show server text (its Live Events box lists LiveEvent table
rows with fixed localised text), so the notices use the realm messages at character select and
realm broadcasts in game. Which client surfaces they use is settled by the client; the
numbers and the delivery rules below are ours.

- **Character select shows the titles of the first 3 active notices** (those with "show at
  character select"), one realm message each, in display order. Why: the client's box is at most
  75 pixels high (Character.lua `HelperServerMessages`, about five lines of CRB_Interface10_B),
  so three titles leave room for one that wraps. Where: `BezgelorProtocol.Notices`
  (`@character_select_limit`). Status: guess, to tune in the client test.
- **At most 5 notices in game per login,** in display order. Why: a long list must not flood
  the chat at login. Where: `BezgelorProtocol.Notices` (`@in_world_limit`). Status: designed.
- **In game they arrive 5 s after the login world entry** (not after a teleport's re-entry).
  Why: the addons that show them (ChatLog, FloatTextPanel) load behind the loading screen; a
  broadcast fired before they register would be lost. 5 s is a guess at "after the UI is up".
  Where: `config :bezgelor_world, :notices, delay_ms:` (default in `BezgelorWorld.Notices`).
  Status: guess, to tune in the client test.
- **A chat notice is a tier Low broadcast (chat line); a window notice is tier High (the
  realm broadcast window and a chat line) at every login while it is published.** Why: the
  owner wants the notes seen (2026-10-14; was "once per version"); staff unpublish or demote old
  notices. Where: `BezgelorProtocol.Notices.in_world/2`. Status: designed.
- **In-game text is `Title: body link`.** Why: one line that reads naturally in chat and in the
  window. Where: `BezgelorProtocol.Notices.text/1`. Status: designed.
- **The broadcast window's text is the title, a blank line, each body line, a blank line and
  the link, separated by newlines (`"\n"`).** Why: the window is an MLWindow and a newline
  inside its `<T>` breaks the line (the client's own character select box joins its realm
  messages with `"\n"` inside one `<T>`, Character.lua `HelperServerMessages`); there is no BR
  element (the string "BR" is not in WildStar64.exe), so the earlier `<BR />` was dropped and
  the lines ran together. Whether two newlines show an empty line is for the client test.
  Where: `BezgelorProtocol.Notices.window_text/1`. Status: taken from the client's UI scripts
  (the layout is designed).
- **No `<`, `>` or `&` in a notice.** Why: the client puts the text inside its own markup (the
  character select box with `SetAML`, the broadcast window inside a `<T>` tag), where those
  characters break the line. Where: `BezgelorDb.Schema.Notice`. Status: taken from the client's
  UI scripts.
- **Lengths: title 100, body 1000, link 200 characters; links must start with http:// or
  https://.** Why: a title is one character select line; the body is a paragraph; all fit the
  client's wide strings (oracle-tested at the maximum). Where: `BezgelorDb.Schema.Notice`.
  Status: designed.
- **Edits reach the next login; nobody online is sent anything.** Why: the portal's existing
  announcement (Server Operations, Broadcast) is the tool for "tell everyone now". Where:
  `BezgelorPortalWeb.Admin.NoticesLive`. Status: designed.
- **Managing notices needs `events.broadcast_message`,** the existing announcement permission,
  rather than a new one. Why: notices are announcements, and existing roles get the page without
  re-running the seeds. Where: the portal router (`:admin_notices`). Status: designed.
- **No LiveEvent is lit in the Welcome window's Live Events box.** Why: all 27 rows the box can
  show are retail events with fixed text (Double XP, Shade's Eve, store sales, Signature gifts),
  none of which runs here; lighting one would tell players something untrue. The box shows the
  client's own "no events" text. Where: nothing sends ServerPublicEventTriggerUiUpdates for a
  type-16 public event. Status: designed.
- **Seeded notices:** a draft "Release notes (draft)" window notice (placeholder text, never
  shown until staff write it and publish), "Found a bug? Type !bug in chat" and "Be excellent to
  each other" (chat lines, published). Why: the project owner's request; the release notes text
  is the coordinator's to write. Where: migration `20261020120000_create_notices.exs`. Status:
  user decision.

## Player commands for everyone (`!remember`, `!stuck`, `!why`, `!progress`)

Design: `docs/design/player-commands.md`. None of these has a retail counterpart: WildStar's
chat had no such commands (its own help for a stuck player is the client's Stuck window, which
recalls to the bind point). Everything here is our design, for players and for the data work.

- **`!remember` rate limit:** at least 20 s between two memories and at most 10 in any hour
  per account, counted from the stored rows (so it holds across restarts and characters).
  Why: a veteran in a good mood types several memories in a row, which is the point; a script
  or a grudge must not flood the review queue. Where: `config :bezgelor_world, :memories,
  min_gap_s:, max_per_hour:` (defaults in `BezgelorWorld.Memory.Records`). Status: designed,
  to tune.
- **Memory text limit 500 characters.** The same as a bug report's description, which is the
  client's own text box limit; an over-long text is refused with its length, never silently
  cut. Where: `BezgelorDb.Schema.PlayerMemory.max_text/0`. Status: taken from the client.
- **A picked quest stays 10 minutes** (`!remember quest`, then a number), is used by the next
  memory and forgotten. Why: it lives only in the connection, and a quest picked an hour ago
  is not what the player means now. Where: `BezgelorWorld.Memory.Conversation` (`@ttl_ms`).
  Status: designed.
- **The nearest boss of a memory:** in an instance the nearest boss or miniboss spawn of the
  instance data, whatever the distance; in the open world only one within 300 units; a target
  that is an encounter's creature always counts. Why: the memory is usually about the fight the
  player stands in or looks at, and a boss across the zone is not it. Where:
  `BezgelorWorld.Memory.Encounters`. Status: designed, to tune.
- **A memory is a lead, never a fact.** It is stored `new`, grouped and flagged for a person to
  look at, and changes no data. The events carry its length, never its text. Where:
  `BezgelorWorld.Memory.Records`, `Memory.Triage`. Status: user decision.
- **`!stuck` waits 10 seconds standing still**, cancelled by moving or taking damage. Why: long
  enough that it is not a free teleport in a fight, short enough that a trapped player does not
  give up; the user asked for about 10 s. Where: `BezgelorWorld.Stuck.wait_ms/0`,
  `config :bezgelor_world, :stuck, wait_ms:`. Status: user decision (about 10 s), designed.
- **`!stuck` cooldown 5 minutes**, from the move, not from the request, so a cancelled wait
  costs nothing. Kept in an ETS table, not persisted: a server restart clears it. Where:
  `BezgelorWorld.Stuck.cooldown_ms/0`, `Stuck.Cooldowns`. Status: user decision (about 5 min),
  designed.
- **"Moved" is more than 1.5 units from where the player asked.** A player wedged in geometry is
  often pushed back and forth by the client's physics; any change at all would cancel the very
  wait they need. Where: `BezgelorWorld.Stuck.move_tolerance/0`. Status: designed, to tune.
- **`!stuck` is refused** when dead, already waiting, in combat, in an instance while anyone in it
  is in combat (so it is not a way out of a mechanic or a wipe), and in a battleground. Where:
  `BezgelorWorld.Stuck.check_start/1`. Status: user decision (combat and instance fights),
  designed (battlegrounds: a match is one long fight and its start points are team-owned).
- **Where `!stuck` takes the player (Holo-Crypts since 2026-10-14):** the open world: the nearest
  Holo-Crypt of the same world (`HoloCrypt.open_world/1`: the Holo-Crypt units, else the Transmat
  Terminals the player's faction may use; see "Death"), else the bind point, else the zone's entry (the
  nearest start location of the game in that world, else the world's first WorldLocation2, else
  the faction's starting zone). An instance: its start, before the bind point. Why: the user
  asked for "the nearest graveyard or resurrection point"; WildStar's client data has no
  graveyard or resurrection-point table (death wakes the player where they fell, NexusForever's
  rule, which Bezgelor keeps), so the Transmat Terminals, the only fixed safe places in the data,
  stand in; in an instance a bind point would take the player out of the dungeon and away from
  the group. Where: `BezgelorWorld.Stuck.destination/1`. Status: designed (deviates from the
  order the user listed, for instances), to tune.
- **At an instance's start, `/c stuck` leads out of the instance** (2026-12-02, reports 399, 600,
  606: three players locked inside the Fragment Zero expedition): in an instance a player may leave
  (`Instances.Rules.leavable?/1`: not a battleground, warplot or tutorial), a player within
  **15 units** of the start, or in an instance with no start, goes to their return location
  (`Instances.exit_instance/2`), as the exit portal does. The Stuck window's resurrect runs the same
  flow. Why: the start was the last stop of the chain, so a player at a start that is itself the
  trap (an expedition whose steps cannot be done) had no way out; 15 units is about the size of an
  arrival platform. Where: `BezgelorWorld.Stuck.destination/1`, `instance_exit_radius/0`,
  `Zone.CommandHooks`. Status: designed, to tune.
- **`/c leave` leaves the instance at once**, for everyone: to the return location, refused only
  outside an instance, while dead (the death window's "exit instance" applies), in battlegrounds and
  warplots (a match has its own leave) and in the tutorials. Not refused in combat: leaving ends the
  fight for the one who leaves, as the exit portal does. Why: a way out that works whatever state
  the instance's script is in; the client's own leave controls belong to the group finder and are
  absent for a group that came in through a door. Where: `BezgelorWorld.Instances.Leave`. Status:
  designed.
- **`player.unstuck` records both ends of every move** (world, zone, position), so places that
  trap players show up in the data as map bugs. Where: `BezgelorWorld.Zone.CommandHooks`.
  Status: user decision.
- **`!why` "nearby":** the quests offered by creatures within 120 units of the player, for the
  list shown without a target; at most 6 quests in a list, 5 candidates when a name is
  ambiguous. Quests closed for good by faction, race or class are left out of that list (they
  answer when asked by name or from their giver). Why: a capital city has hundreds of quests of
  the other faction; a list nobody can read helps nobody. Where: `BezgelorWorld.Why`
  (`@nearby_range`, `@max_list`). Status: designed, to tune.
- **`!why` invents no rule.** A quest is judged by `QuestLog.accept/3`'s own checks and the
  Prerequisite.tbl evaluator (`Spell.Prerequisite`); when the server refuses and no check
  explains it, the answer is "a condition we don't fully understand yet", with the client's own
  failure wording in quotes when the semantic registry has it. Abilities: learned, on the action
  bar, cooldown. Items: the level, class, race and faction columns of
  `Marketplace.Rules.equippable_by?/5`. A unit's activation prerequisites
  (`prerequisiteIdActivateSpell00..03`) are explained although the server does not enforce them
  (the client does). Where: `BezgelorWorld.Why.*`. Status: designed from the registry.
- **`!progress` shows at most 3 guesses of a creature**, then "and N more", and one line for the
  place. The fidelity levels and their one-line meanings are those of
  `docs/community/fidelity-map.md`; the guesses are the `guess` labelled records under the
  creature in the instance data, the designed quest spawns and the vendors whose stock is our
  own choice. Why: the player asked in chat, not in a report. Where: `BezgelorWorld.Guess`,
  `tools/provenance/guess_index.py`, `BezgelorData.Guesses`. Status: designed.

## Codebase scope (F1 cleanup)

- **Handler registrations must use an opcode the client has.** An unknown
  one is skipped with a `[Handlers]` warning rather than crashing boot.
  Where: `BezgelorWorld.HandlerRegistration`. Status: designed.
- **AchievementHandler kept:** the login achievement list, and the checker
  the achievement triggers will feed. Achievement title grants are logged
  and skipped until titles are ported. Status: kept or stubbed.
- **Kept, though not sent yet:** oracle-tested NF packets ServerPathMission*,
  ServerPathRefresh, ServerFlightPathAdd and Clear, ServerBuybackItems,
  ServerSpellFinish, ServerRewardPropertySet and ClientVehicleDisembark.
  Status: kept.
- **Invented instance data removed:** `instances.json`, `instance_bosses.json`,
  `instance_spawns.json`, `world_bosses.json` and `encounters/*.json` (made-up
  creature ids, e.g. Experiment X-89 as 60001 instead of 49198) and their
  Store loaders, indexes and accessors. The research data in
  `priv/data/instances/` replaces them. Status: dropped.
- **Other BezgelorData tables for removed systems kept** (tradeskills, public
  events, event spawn points and loot tables, Mythic+ affixes, PvP, housing,
  loot and harvest tables, resource spawns; the invented `titles.json` and
  `factions.json` were deleted with the progression port): cheap to load; trim each
  family when its feature is rebuilt. Status: kept.
- **HarvestNodeManager dropped:** its nodes never became zone entities or
  reached a client. The resource spawn data stays for the gathering port.
  Status: dropped.
- **49 invented tables dropped** (all empty) by
  `20261011000000_drop_invented_system_tables`; `down/0` recreates them from
  a schema dump. `accounts.active_title_id` and the `events.*` and
  `instances.*` permission seeds are kept. Status: dropped or kept (F1).

## Achievements, titles and reputation

Research and evidence: `docs/research/2026-10-11-progression.md`. The
progress system is `BezgelorWorld.Progress` (event feed, engine, tracker).

- **Achievement criteria types:** the client has no table of what each
  `achievementTypeId` counts, so the 83 types were classified from their
  descriptions and the ids in their checklist rows. 16 are implemented, 67
  are not reachable yet (script ids, tradeskills, PvP, guilds, housing,
  instances); each unreachable one has a reason in `AchievementTypes`.
  NexusForever names only 1, 2, 3, 53 and 80. Where: `BezgelorData.AchievementTypes`.
  Status: designed (from the data; re-check as systems land).
- **Achievement points 10 / 25 / 50** for `achievementPointEnum` 1 / 2 / 3.
  NexusForever's value; the old repo code used 5 / 10 / 25 (invented, dropped).
  Where: `AchievementTypes.points_for_enum/1`. Status: NF-default.
- **Checklist completion needs `value` rows when `2 <= value <= rows`, else
  all rows.** NexusForever completes only on all rows, which does not fit
  "find and complete 15 quests" with 27 rows (type 45); `value` 0 or 1
  goes with "complete each ..." in the data. The client's own progress text may
  differ; check the Algoroc "Quest Finder" display. Where:
  `Progress.Achievements.needed/1`. Status: NF deviation, to tune.
- **Achievement-level prerequisites apply to checklists too** (the faction
  filter on almost every achievement). NexusForever checks them only for
  non-checklist achievements. Where: `Progress.Achievements.advance/6`.
  Status: NF deviation.
- **Prerequisites the achievement tables use that NexusForever lacks or the
  spell code lacked:** 250 BaseFaction (Dominion 166 / Exile 167), 52 Path,
  7 AchievementState, 288 PurchasedTitle, 109 WorldRequirement (compares the
  entry's first world only). Other unhandled types fail the prerequisite
  (143 Difficulty, 193, 203, 290), so those achievements never progress.
  Where: `Spell.Prerequisite`. Status: designed (109 basis unknown beyond the
  data).
- **Kill credit by TargetGroup:** types 1 and 9 list Creature2 ids, 12 Creature2
  `unitRaceId`s, 3 `factionId`s (including descendant factions), 10 and 11
  other groups. NexusForever has none of this (it names TargetGroup type 9 and
  12 "unknown"). Where: `Progress.Targets`. Status: designed.
- **Taxi nodes count as visited when a flight over them is bought** (origin
  and destination). Node unlocking is not modelled (`Taxi.unlocked_nodes/1`
  returns `[]`), and the "unlocked all kiosks" achievement needs it. Where:
  `TaxiHandler.purchase/2`. Status: designed.
- **Emote achievements read the emote id and the targeted creature** from
  ClientEmote. Where: `EmoteHandler`. Status: designed (alt = Emotes id, from
  the data).
- **Quest objectives are credited by emotes** (bez-sm6l, player report 61: /shout at a Tempest
  Refuge Citizen did nothing; bez-596). A ClientEmote aimed at a creature advances every
  objective of an accepted quest whose text names that emote and that names the creature as an
  activation would (`ObjectiveRules.emote_matches?/4`). The emote is read from the text: a
  "/command" in the full or short text ("Perform a /kneel before the ...", "Bribe the ...
  (/makeitrain)"), or a text that starts "<command> at|before|toward(s) ..." ("Shout at ...");
  the command is an Emotes `universalCommand00/01` ("shout" is Emotes 237, which the client sent
  in the report's log). The QuestObjective row says nothing of it (7562: ActivateEntity, `data`
  28755 a Prerequisite, TargetGroup 7619 = the citizens 21039, 21041, 21053). This finds 17
  objectives (quests 5207, 9689, 10640 and the Fate's Landing repeats), and no objective
  without an emote in its text. A unit counts once per player and objective, as an activation
  does. The unit is the one aimed at when it is within **20 m** of the player; with no target
  the nearest creature within 20 m that the emote would count for. The 20 m and the
  nearest-unit reading for an untargeted emote are ours: the client's range for an emote is not
  in its tables. Where: `EmoteHandler`, `Zone.Instance` `entity_emote/4`, `Zone.PlayerQuests`
  `emoted/5`. Status: designed.
- **Item rewards:** none exist. Achievement.tbl has a title (`characterTitleId`)
  and points only; TradeskillAchievementReward gives schematics and talent
  points to tradeskill achievements (unreachable). Status: nothing to design.
- **Realm First** announcements (ServerRealmFirstAchievement) go to everyone
  when the first completer of a type 116 achievement finishes it. The packet
  has no player-vs-guild rule beyond the flag. Where: `Progress.Effects`.
  Status: designed (no type 116 achievement is reachable yet; GM grants only).
- **Title activation:** a title the player owns and has not lost; choosing the
  active one again does nothing (NexusForever). Where: `Progress.Titles.set_active/2`.
  Status: NF-default.
- **Timed titles count down once a minute while online**, and a title that
  reaches 0 is revoked. NexusForever updates per tick; the client counts the
  same value itself. Where: `Progress.Tracker` `@title_tick_ms`. Status: designed.
- **A revoked title can be granted again** and restarts its lifetime.
  Where: `Progress.Titles.add/2`. Status: NF-default.
- **Quest reputation:** the Quest2 columns `faction2IdRewardReputation00/01`
  give `rewardReputationOverride0N`, or with none
  `Quest2Difficulty.repRewardMultiplier x XpPerLevel[conLevel].baseRepRewardPerLevel`
  (as quest XP uses `xpMultiplier x baseQuestXpPerLevel`). Quest2Reward type 2
  rows (objectId faction, objectAmount) are added; a row beats a column for
  the same faction. NexusForever skips both. Where: `Quest.Info.reward_reputations/1`.
  Status: designed (the default formula is by analogy with XP; the columns
  exist in the table).
- **Kill reputation:** killing a creature of faction C gives `+5` reputation
  with each window faction F (tracked, not a header, under a window tab) that
  a Faction2Relationship row says C treats as an enemy (level Reviled or
  Hated, on C or an ancestor), unless the player's base faction is hostile to
  F. Kills stop adding at `4000` (Accepted). Nothing takes reputation away.
  NexusForever has no sources at all. Where: `Progress.Reputation`
  (`kill_gains/2`, config `:kill_reputation, amount:/cap:`). Status: designed,
  to tune.
- **Reputation levels use the client's ladder** (read from the client:
  Neutral between -2000 and 2000, then 2000 / 4000 / 8000 / 16000 / 32000 up to
  Beloved, mirrored below). NexusForever's negative half is one step off.
  Where: `Progress.Reputation.level/1`. Status: NF deviation (client rule).
- **Reputation bounds -42000 .. 42000:** the client has no cap; Beloved's bar
  needs a maximum. Where: `Progress.Reputation` `@max_amount`. Status:
  designed, to tune.
- **Reputation with the player's own base faction and with factions the
  client does not track** (Faction2 flag bit 0, or no name) is not stored or
  sent: the client ignores those updates. Where: `Progress.Engine`. Status:
  client rule.
- **Reputation does not yet change what creatures do** (dispositions, vendor
  discounts). `BezgelorWorld.Faction` still ignores it. Status: open.

## Abilities: action sets, tiers, AMPs, stance

Evidence and checklist: `docs/research/2026-10-11-amps.md`. The numbers the
client computes itself (tier points per level, tier costs and levels, AMP power,
the respec price, LAS slot levels) are read from its tables and decompiled code
and are *not* listed here.

- **The second action set opens at level 10; the third and fourth open only
  through an UnlockActionBar effect (the "Class - Action Set N Unlock"
  spells) or the portal.** The client has no level for action sets (the
  count comes from the `Unlocked` flag the server sends in each ServerActionSet);
  10 is the level the client's level-up notices open Ability Tiering and the
  AMP system at. NexusForever sends all four open. Where:
  `BezgelorData.Abilities` `@spec_levels`. Status: designed, to tune (NF
  deviation).
- **Switching action sets has a 5 s cooldown** (`:spec_switch_cooldown_ms`),
  reported to the client as `SpecError.InCombat` (the nearest text it has;
  the log says `:cooldown`). The client's own gate is a spell ("Class - Update
  Action Set", Spell4 63684, applied while changes are applied) that we do not
  cast. Where: `Ability.Loadout.switch_spec/3`. Status: designed, to tune.
- **Edits, switches and respecs are refused while dead or in combat** (the
  client's builder refuses them itself with the same results: dead 0x1B, in
  combat 0x1E). Status: client rule.
- **Tier requests the rules refuse for level or points answer
  `SpellActionSetPrereqFalse` (0x0E); a tier for an ability not on the set or
  past its last tier answers `BadSpellInActionSet` (0x12).** The client has no
  code for "not enough tier points" (it checks the points before it sends).
  Where: `Ability.Loadout.tiers/5`. Status: designed.
- **LAS slot prerequisites of type 177 with comparison 4 read as "level at
  least N"** (NexusForever's enum would make 4 "greater than"; the client's
  level-up notices list the 4th slot at level 4 and the prerequisite says 4).
  Slots 8 (gadget) and 9 (path) are treated as open; 10 and 11 (level 100)
  never. Where: `BezgelorData.Abilities.slot_unlocks/0`. Status: client data;
  the reading of comparison 4 is now confirmed by the client's comparison
  helper (FUN_1404a2090: 4 is "at least"; semantic registry). Reading type 177
  outside the evaluator is a registered special case (#221).
- **Stances open by `Class.prerequisiteIdInnateAbility0N`** evaluated by the
  existing prerequisite code (Warrior, Engineer, Stalker: level above 6 for the
  second stance, above 10 for the Stalker's third). The client's level-up
  notices say 10 and 15; the two disagree and the prerequisite is kept. A
  chosen stance the character can't use falls back to the first for its
  passive. Where: `Ability.Loadout.stances/2`. Status: designed, check in client.
- **The stance passive (`spell4IdInnateAbilityPassive0N`) is the lasting spell
  of the chosen stance**; the "Activate" button spells are not touched.
  Switching removes the old passive's aura and casts the new one. NexusForever
  casts none. Where: `Zone.SpecHooks.aura_spells/3`. Status: designed.
- **AMPs are applied as the player's own lasting passives**: each AMP's
  `spell4IdAugment` is cast by the player (not user initiated) on entry and
  whenever the active set's AMPs or the active set change; unallocation and
  switching remove the aura. AMPs with no augment spell (129) have no server
  effect. Where: `Zone.SpecHooks.reconcile/7`, `Zone.Instance.apply_spec_auras/4`.
  Status: designed.
- **A ClientCommitAmpSpec list replaces the active set's AMPs; AMPs left out
  are respecced at the Full price for the power removed** (the level factor
  times that power). The client sends it only for the ability vendor's "Respec
  AMPs" (an empty list) and shows no price there. The vendor's level 6 minimum
  is the client's and is not enforced. Where: `Ability.Loadout.commit_amps/3`.
  Status: designed, to tune.
- **ClientRequestActionSetChanges adds AMPs; it never removes them** (as NF).
  AMPs removed any other way go through ClientRespecAmps with its price.
  Status: NF-default.
- **Inlaid AMPs (those with an unlock item, 19 rows) must be unlocked first**
  (UnlockInlaidAugment effects, `ServerUnlockedAmps`); the client's Lua names
  the same state "Unavailable". Other AMPs need no unlock. The 12 "Tim test
  aug" rows (class 16) belong to no class. Where: `BezgelorData.Amps`. Status:
  designed from the Lua.
- **A category's second tier needs 3 power on its first-tier AMPs, the third
  11 on the first two** (EldanAugmentationCategory `tier2CostAmount00` /
  `tier3CostAmount00`, read as the addon does); the three mixed categories
  (4 to 6) use their own power, as their table rows say, although the addon's
  comment suggests otherwise. Where: `BezgelorData.Amps.highest_tier_unlocked/2`.
  Status: client data, interpretation designed, check in client.
- **Bonus ability tier points and AMP power** (on top of the level's) are stored
  per character and default to 0; GiveAbilityPointsToPlayer effects add tier
  points, the portal sets both. NexusForever fixes the total at 42; the table
  gives 1 per level from 10 (41 at level 50) and Spell4 67478 gives the
  42nd. Where: `character_ability_state`. Status: designed.
- **Item, macro and game-command shortcuts** (ClientNonSpellActionSetChanges)
  are kept per action set in slots 12 to 47. Items must exist, game commands be
  one of the client's GameCommandType values (the unused 7, 0x16, 0x18, 0x19
  excluded), macros pass, spellbook shortcuts and every other type are refused
  with a log line. NexusForever throws NotImplemented on the unknown types.
  Where: `Ability.Loadout.set_shortcut/5`. Status: NF deviation.
- **ServerActionSet's result is 1 for Ok** (it was written as 0, which made the
  client fire ActionSetError at every login); item shortcuts are sent with the
  Ability location as NexusForever does (its TODO doubts it). Status: NF
  deviation (client rule), check in client.
- **Every change is saved at once** (an idempotent upsert of the whole state
  in one transaction), so the login packets, which read the database, always
  match the zone. A failed save is logged and the zone keeps its state. Where:
  `Ability.Persistence`. Status: designed.
- **The portal's ability tools need `characters.modify_abilities`**; admin
  resets and grants are audited as `character.ability_*`. Status: designed.
## Account layer, costumes, dyes and pets

Research: `docs/research/2026-10-11-appearance.md`. Numbers decoded from the
client (GameFormula rows, the dye cost routine) are **client rules**, not listed
as choices; only what we picked is here.

- **Mounts and vanity pets are per character, not per account.** The client has
  no account-level mount or pet list (its account lists are costume items, dyes
  and entitlements) and the account item text says a mount is claimed by the
  character that "hasn't already learned" it. Where: `BezgelorDb.Collections`
  (the invented `account_collections` table is dropped). Status: client rule.
- **No account currency cap; every currency in AccountCurrencyType.tbl can be
  granted**, including the promotion token (13) that NF hides. Where:
  `Account.Currencies`. Status: NF deviation.
- **Currency balances are bigint** (max 9.22e18), changes are atomic with a
  transaction row (who, why). Where: `BezgelorDb.AccountCurrencies`. Status:
  designed.
- **Account tier is Signature when the account has `account.signature`, else
  Basic.** Selects the reward-property rows. Where: `Account.Tier`. Status:
  designed (existing rule, now shared).
- **Reward properties are sent at world entry in full** (costume slots, bank
  slots, rested XP rates, trading, auction, ...), from the Hybrid premium
  system rows. Where: `Account.Rewards`, `Account.Login`. Status: NF-default.
- **An account starts with no dyes** (the client's table has no default set).
  Where: `Account.Unlocks`. Status: designed.
- **Dye prerequisites (2 of 422 ramps) are not checked** when learning a dye.
  Where: `Account.Unlocks.known_ramp_ids/1`. Status: designed gap.
- **Account item prerequisites are checked only when every condition is one we
  can judge** (level, race, class, Spell4Base known, nested prerequisites); the
  rest (types 246, 190, 275...) trust the client's own gate on the Take button.
  Where: `Account.Items.evaluable?/2`. Status: designed, to revisit when those
  prerequisite types are decoded.
- **A full bag refuses an account item with GenericFail and keeps it**; NF has
  no account items. Where: `Account.Items`. Status: designed.
- **Gifting and returning account items are refused** (NoGifting, CannotReturn).
  Status: designed gap.
- **Unlocking a costume item costs 75 copper per `powerLevel`** (client formula
  GameFormula 1204 x a level-like Item2 field; the field is not confirmed) and
  does not consume or bind the item. Where: `Appearance.CostumeRules.unlock_cost/1`.
  Status: designed, to tune.
- **Forgetting a costume item is refused while one of the character's own costumes
  uses it** (ItemInUse); other characters' costumes are not checked. Where:
  `Appearance.Costumes`. Status: designed.
- **A costume piece must fit its slot** (UnusableItem otherwise): NF has this as a
  TODO and accepts anything unlocked. Where: `Appearance.Costumes`. Status: NF
  deviation. Class and race restrictions of the item are not checked.
- **Mannequin costumes are refused** (UnknownMannequinError): NF throws. They
  belong to housing. Status: designed gap.
- **The costume swap cooldown (15 s) is enforced per session and a refused change
  keeps the stored costume**; the client has already switched by then and gets no
  message to revert. Where: `Handler.CostumeHandler.Set`. Status: designed.
- **Dyes on an empty costume slot colour the equipped gear in that slot** (NF
  drops them); the client's editor prices them this way. Where:
  `BezgelorProtocol.Appearance.apply_costume/2`. Status: NF deviation.
- **A hidden slot (visibility bit clear) hides the gear even if the costume slot is
  empty**, as NF. A costume piece is shown even where no gear is equipped (NF only
  replaces equipped slots). Status: NF deviation (shown pieces).
- **Dye data packs to 0 when no channel is dyed** (NF always sets the top bit).
  Where: `BezgelorProtocol.Appearance.pack_dye_data/1`. Status: NF deviation,
  to verify in the client (the flag's meaning is unknown).
- **A flair with a prerequisite (3 of 336) unlocks anyway**, and only real unlock
  bit indexes (1-375) are sent (NF also sets bit 0). Where: `Appearance.Pets`.
  Status: NF deviation.
- **Pet names: 1-24 characters of letters, digits, spaces, apostrophes and
  hyphens.** NF uses the text filter (not ported). Where:
  `Appearance.Pets` `@max_name`. Status: designed.
- **Flair slot against flair type is not checked** (NF doesn't; the numeric flair
  type mapping is unconfirmed). Status: designed gap.
- **The summon button toggles: asking for the pet that is out dismisses it.** The
  VanityPets window's Dismiss button sends the same message as Summon; NF has no
  dismissal. Where: `Zone.AppearanceHooks.request/3`. Status: designed (client
  flow).
- **Vanity pet follow: 3 m beside the owner, re-evaluated once a second when 5 m or
  more away (NF's constants), walking a straight line at 9 m/s, placed beside the
  owner if more than 60 m away.** NF uses its navmesh follow movement. Where:
  `Zone.VanityPets` `@speed` (config `:vanity_pet_speed`), `@teleport_distance`.
  Status: designed, to tune.
- **A pet summoned before a teleport is summoned again in the new map**; it does
  not survive a relog or logout (NF the same). Where: `Connection` `{:vanity_pet, _}`,
  `WorldEntryHandler`. Status: NF-default.
- **Vanity pet entity stats Health 800, Level 3, Sheathed 0** are NF's
  placeholders. Where: `ServerEntityCreate.vanity_pet/1`. Status: NF-default.
- **GM commands grant account currency, account items, entitlements, costume
  items, dyes and pets** (`!account`, `!costume`, `!dye`, `!pet`) to the invoker;
  they are open to every player when `gm_commands_for_all` is on. Status: user
  decision (master plan decision 3) for the currency.

## Storefront, reward tracks and daily login

Research: `docs/research/2026-10-12-storefront.md` (each item there is labelled
reference, derived or guess). The client has **no offers, no prices and no reward
rules**; everything below is ours.

**Storefront mode**

- **`:storefront_mode` is `:paid` by default; `:free` shows every price as 0 and
  grants purchases.** In `:paid` mode the premium currencies (Protobucks 11, NCoin 7)
  and service tokens exist only by GM grant (`!currency account add`, the portal's
  account page). In `:free` mode costume dye saves with service tokens are free too.
  Purchases are recorded in both modes (with the list price); they earn Cosmic
  Reward Points on the list price in both. Where: `Storefront.Mode`, config key
  `storefront_mode` (env `STOREFRONT_MODE=free`). Status: user decision (the toggle),
  designed (what free means).
- **Two premium currencies are offered at the same price (Protobucks and NCoin).**
  The client decides which one is "premium" in C++ (`AccountItemLib.GetPremiumCurrency`);
  both exist in AccountCurrencyType.tbl. The alternative currency is Omnibits (6).
  Where: `Storefront.premium_currencies/0`, config `storefront_premium_currencies`.
  Status: designed (to confirm in the client).

**Catalog and prices**

- **One offer (and one offer group) per AccountItem that a store would sell**,
  its id the AccountItem id. Not sold: items only a reward track or the daily login
  hands out (about 100), the premium currencies themselves, CREDD, instant events,
  tester and internal entitlements. Where: `Storefront.Catalog`. Status: designed.
- **The top-level categories carry parent id 26 on the wire** (kept as 0 in the
  catalog). The client's `StorefrontLib.GetCategoryTree` lists only categories whose
  parent is 26 (51 when the client runs as a PTR, `GetIsPTR`), and the store window
  shows "catalog unavailable" when that list is empty (`0x1404eae60`; Storefront.lua
  `BuildNavigation`). Category 26 itself is not sent. The featured page reads category
  76 (77 on a PTR; GameFormula 1320), which now lists the Featured Items offers (see
  "Featured Items" below; #134). Why: bug report 3,
  the store opened with that error. Where: `Storefront.catalog_packets/0`,
  `Storefront.Catalog.root_category_id/0`, config `storefront_root_category` (51 for a
  PTR client). Status: client rule (decoded); the live client assumed.
- **Categories**: the client's ids where `StoreLink.tbl` gives them (Mounts 31,
  Pets 78, Dyes 39), the rest ours (Mount Flair 32, Style 40, Costume Pieces 41,
  Costume Kits 42, Titles 43, Disguises 44, Housing 50-53, Account 60-62, Fun and
  Utility 70); an offer's kind comes from its Item2 type id. Where:
  `Storefront.Catalog` (`@categories`, `@type_kinds`). Status: designed.
- **Beginner Basics (category 80, the first tab) holds Title: Smart Shopper (AccountItem 875)
  for 1 Omnibit and 1 premium coin.** Learning to Shop (10510, objective 21267) has the player
  buy it "with your OmniBit from the Beginner Basics section of the In-Game Store"; priced as any
  title it cost 800 Omnibits (production report 6, bez-y95j). The only Omnibit quest reward in
  the client data is 1 Omnibit from A Claim to Stake (10525 Exile, 10526 Dominion, level 2), so a
  character reaches Learning to Shop with exactly 1. Only that offer is in the category: no quest
  names another. Its premium price of 1 also makes it the Featured Items title (the cheapest).
  Where: `Storefront.Pricing.beginner_basics/0`, `Storefront.Catalog` (`@beginner_basics`).
  Status: derived (the 1 Omnibit price and the category name, from the quest text and rewards);
  designed (category id 80, the premium price of 1).
- **Learning to Shop gives the account its first OmniBit when it never had one.** A character
  that starts on the planet skips the arkship, so never gets A Claim to Stake's OmniBit, yet is
  offered Learning to Shop at level 3 and cannot buy the title (production 2026-12-03: 134 of
  the 245 accounts holding 10510 had never had an OmniBit). When a character has 10510 accepted
  (on accept, and at world entry for those already holding it) and its account has no OmniBit
  transaction ever, the account gets 1 OmniBit (reason `learning_to_shop`); never twice, never to
  an account that earned one. Where: `Storefront.LearningToShop`,
  `BezgelorDb.AccountCurrencies.add_first/5`. Status: designed (owner decision pending).
- **Featured Items (category 76, the client's home page): one cheapest active offer of each
  of ten kinds** (mount, pet, dye bag, costume kit, toy, title, mount flair, boost, costume
  piece, dye, in that page order; the lowest premium price, then the lowest id), plus on the
  testing server the two lowest-id joke offers while the joke switch is on. At most twelve.
  The client reads the page with `GetOfferGroupsForCategory(76, {}, 0)`, so the category is
  sent in the categories message (the client attaches a group to a category only when the
  category is there) and each page offer names `{76, position}` next to its own category.
  The category keeps parent 0 on the wire, not the root 26, so the navigation tree never lists
  it as a second tab. Why: the page showed nothing (its category had no offers; the client's
  own Featured button shows the home page). Where: `Storefront.Featured`,
  `Storefront.catalog_packets/0`, `Storefront.Catalog.wire_parent_id/1`. Status: designed
  (selection); client rule decoded (`docs/research/2026-10-12-storefront.md`, "Featured
  Items"); live client not yet checked.
- **Featured Items selection: cheapest by the current premium price**, so a staff price
  change can move an offer on or off the page; an offer switched off is never on it.
  Status: designed.
- **Base premium price by kind**: mount 18, mount flair 4, pet 8, costume piece 3,
  weapon 4, costume kit 9, dye 2, dye bag 5, title 4, house 30, remodel 6, FABkit 8,
  decor 2, decor bag 6, disguise 5, toy 6, boost 10, bag 5, lockbox key 2, other 4.
  Where: `Storefront.Pricing` (`@base`). Status: designed, to tune.
- **Quality factor** for mounts, pets, costume pieces and kits, decor, houses, dyes
  and titles: quality 1-3 x1, 4 x1.5, 5 x2, 6 x3, 7+ x4, rounded up. Where:
  `Storefront.Pricing`. Status: designed, to tune.
- **Omnibit price = 100 x the premium price.** Where: `Pricing.omnibits_per_premium/0`.
  Status: designed, to tune.
- **Entitlements sold** (character, costume, auction, commodity, decor, bank,
  display slots, Chua Warrior, Aurin Engineer, satchel, shared realm bank) at unit
  prices (character slot 8, costume slot 6, bank slot 3, race/class unlock 15, ...)
  times the count the account item grants; **currency bundles sold** (realm transfer
  12, rename 6, fortune coin 1, boost token 25, service tokens 0.1 each). Where:
  `Pricing` (`@entitlement_unit`, `@currency_unit`). Status: designed, to tune.
- **Preview model**: an offer's `StoreDisplayInfo` is the row whose name text equals
  the item's name (about 990 of the offers match). Where: `Catalog.display_infos/0`.
  Status: derived.
- **Offers end 14 days after the catalog is sent.** The client erases an offer whose
  end time (the offer's u64 and a currency entry's last u64) is not in the future, so
  0 empties the store; the timer that does it holds at most 24.8 days. One value for
  the whole catalog. Where: `Storefront.offer_expiry/0`, config
  `storefront_offer_lifetime_days` (env `STOREFRONT_OFFER_LIFETIME_DAYS`, cut to 24;
  0 sends 0 to reproduce the empty store). Status: designed (the client's rule is
  decoded; 14 is our choice, an offer list is gone from a client that stays up longer
  until the next catalog request).
- **New offers carry no display flags** (New, Recommended, Popular, Limited time);
  staff can set them per offer. Status: designed.

**Purchases**

- **The price the client sends must equal the current price** (within 0.5), for one
  item or for the quantity; otherwise InvalidPrice. Quantity 1 to 10. Where:
  `Storefront.purchase/2`. Status: designed.
- **A purchase puts the account item in the account inventory** (the character takes
  it, `Account.Items`); a gift goes to the recipient account's pending items, for
  another account's character only, items only (not entitlements or currency).
  Status: designed (the UI's "Open inventory" button implies it).
- **Cosmic Reward Points: 2 per premium coin of the list price** (Omnibit purchases
  count their premium list price). Retail's rate was 2 per NCoin spent (third-party
  report). Where: `Storefront.loyalty_per_premium/0`, config
  `storefront_loyalty_per_premium`. Status: reference (rate), designed (Omnibits,
  free mode).
- **A failed purchase sends only the failed result**; a free purchase still sends
  the currency grant (balance unchanged), because the UI waits for it. Status: designed.
- **Purchases work at the character list** (no character: nothing is bound).
  Status: designed.
- **Wire names inferred**, not known: 0x098A is the store error (5 bits), 0x098C the
  purchase result, 0x098E the history, 0x082E the history request; the error values
  follow the order of the client's Lua error table (IneligibleGiftRecipient = 17).
  Status: designed (inferred from the unpack shapes and Lua events; client test).
- **Purchase history: the last 100 purchases.** Status: designed.
- **Staff changes** (offer off, prices, flags) are rows in `store_offer_settings`;
  GM `!store ...` commands and the portal write them and the audit log. Status: designed.
- **The price check compares the float32 the client saw.** Prices travel as float32
  (`ServerStoreOffers`), so above 2^24 (16,777,216) the client sends back a rounded
  number; the check accepts the price as sent or as float32. Only the joke offers'
  Omnibit prices are that large. Where: `Storefront.purchase/2`. Status: designed.

**Joke store (testing only)**

- **A top-level category "Play to Win" of 12 joke offers**, shown only when
  `config :bezgelor_world, :storefront_jokes` is true (env `STOREFRONT_JOKES=1`;
  default off) **and** the node is not production (instance label `production`, or no
  label in a release build: the switch is refused with one warning). Names and flavour
  text are ours and obviously jokes (Unfair Advantage, Never Die, Raid as One, Pay to
  Skip, Bigger Numbers, Loot Magnet, Instant Gratification, Whale Pass, Win Button,
  Cooldown Remover, Premium Oxygen, Skill Issue Fix); the client shows the names as we
  send them (literal wide strings in `ServerStoreCategories` and `ServerStoreOffers`,
  Storefront.lua shows `strName` and `strVariantDescription` as received). Where:
  `Storefront.Jokes`. Status: joke, testing only.
- **Each grants one real, harmless AccountItem through the normal purchase**: a dye bag,
  three titles, two toys, a rename token, a boost token, a banking terminal, service
  tokens or Fortune Coins. Every description ends "Includes: <the real item's name>."
  No new game effect. Not giftable; no Cosmic Reward Points (2 per coin of a joke price
  would fill every Cosmic Rewards tier). Status: joke, testing only.
- **Prices 4,999 to 99,999 premium coins**, at most five digits so they fit the store's text
  area (Unfair Advantage 14,999; Never Die 29,999; Raid as One 39,999; Pay to Skip 4,999;
  Bigger Numbers 9,999; Loot Magnet 7,499; Instant Gratification 49,999; Whale Pass 99,999;
  Win Button 77,777; Cooldown Remover 25,000; Premium Oxygen 12,345; Skill Issue Fix 6,666).
  **Omnibits 10 times the premium price** (`Pricing.joke_alternative/1`; the real offers keep
  100 times), so the largest is 999,990 (six digits). Same mechanism as the designed prices
  (`Pricing.joke/1`): staff can override them on the portal, and free mode shows them as 0.
  All below 2^24, exact in float32. Where: `Storefront.Pricing` (`@joke`). Status: joke, testing
  only.
- **`/c store coins` default** (10,000,000 Protobucks when no amount is given; the limit is
  unchanged) buys the dearest joke, Whale Pass at 99,999, 100 times over. The Omnibit prices are
  not topped up by this command. Status: designed, testing only.
- **Ids**: offers 900,001 to 900,999 are reserved for jokes (real offers carry their
  AccountItem id, at most 32,767); the category is 900 (a purchase sends its category in
  14 bits). Where: `Storefront.Jokes`. Status: designed.
- **`/c store coins [amount]`** adds the store's first premium currency (Protobucks) to
  the caller's own account, 10,000,000 at most per call (the default; see the joke prices above); a tester form
  (`tester.tools`), audited like the others, also the Field Kit op `store.coins`. It
  answers only on a node that is not production. Where: `Storefront.Commands`. Status:
  designed, testing only.

**Reward tracks**

- **The eight Cosmic Rewards tiers are derived from the account's Cosmic Reward
  Points** (account currency 8): each tier takes its last cost in points, the first
  tier that is not full is active, and the last tier takes the overflow. The tiers
  chain by `rewardTrackIdParent` (reference). Where: `Rewards.TrackRules`. Status:
  designed.
- **A character is offered one row per cost**: of several rows at a cost, those
  whose prerequisite is met (class prerequisites are evaluated; unknown types are
  trusted), then one picked by a hash of (character, track, cost). The offered rows
  are what `RewardTrackRewardsIds` lists. Status: designed (the table does not say
  how alternatives are picked).
- **A claim takes one choice of the row** (the client sends the choice index): an
  Item2 into the bags, an AccountItem into the account inventory, plus the row's
  credits. `Unlocked` in the track messages is the mask of costs reached. Status:
  designed.
- **Challenge track points: 100 per medal tier of a completed challenge**, on the
  track the challenge names. Where: `Rewards.Tracks.points_per_tier/0`. Status:
  designed, to tune.
- **Contract tracks (PvP, PvE) and the currency track (4) have no point source**;
  GMs can add points. **Reward rotations are always empty.** Status: designed (see
  the follow-up issues).
- **`ChooseTrack` activates a non-Loyalty track exclusively within its type.**
  Status: designed.

**Daily login**

- **A login day is a UTC calendar day on which any character of the account enters
  the world, counted once; missing a day does not reset the total.** The streak is
  kept but earns nothing. Where: `Rewards.DailyLogin`, `BezgelorDb.DailyLogins`.
  Status: designed.
- **Rewards are claimed, not given; one claim hands over every waiting day (up to
  day 365) to the account inventory.** No rewards past day 365 (no wrap). Status:
  designed.
- **The lockbox key status is always Disabled (5).** Status: designed.
- **`ServerDailyLoginUpdate` field order**: total, streak, rewards available,
  (milestone days, 0), milliseconds to the next UTC midnight. The streak and the
  rewards-available positions are guessed. Status: designed (client test).

**2-Step Verification reward (#119)**

- **The entitlement and title mirror the account's 2FA state at every world entry,
  both ways**: on grants entitlement 9 (count 1) and title 294; off revokes both.
  A GM-granted entitlement 9 on an account without 2FA is revoked at the next entry.
  Where: `Account.TwoStepReward`. Status: designed.
- **The buff (spell 70391) is cast on the player when it enters a zone, from any
  held entitlement with `spell4IdPersistentBuff`; its XP part (+5%) multiplies kill,
  quest and event XP, not GM grants.** The Prestige and Renown parts (+5%) and the PvP
  XP property are not applied. Where: `Zone.EntitlementHooks`,
  `Account.EntitlementEffects`, `Zone.PlayerQuests.grant_xp/3`. Status: designed.

## Observability (F9)

- **Alert rules: zone tick p95 above 125 ms, a zone silent for 5 s, more than 5
  script errors per minute** — the tick budget is 250 ms, so 125 ms leaves
  headroom before ticks queue; five seconds is twenty missed ticks; a script
  that fails repeatedly is disabled by `Zone.Scripts`, so a few per minute is
  already a pattern — `BezgelorWorld.Telemetry.Alerts` (`config :bezgelor_world,
  :alerts`) — designed.
- **Alert rules for saving player progress: a lag over 5 s (the oldest queued
  write, or the p95 lag of the last 5 minutes), and any dropped write, kept up
  for 10 minutes** — normal lag is a few hundred milliseconds, and 5 s is where
  players would notice a rollback after a crash; a dropped write is lost player
  progress, and 10 minutes outlasts the one-minute health check —
  `BezgelorWorld.Telemetry.Alerts` (`write_behind_lag_ms`,
  `write_behind_drop_window_ms`) — designed (bez-jio).
- **Tick statistics over the last 256 ticks per zone (about 64 s); history of
  360 samples taken every 5 s (30 minutes), 120 shown** — enough to see a spike
  and its aftermath without memory growth — `Telemetry.Store`
  (`:metrics_sample_ms`) — designed.
- **1 packet in 64 is timed, every packet counted** — a distribution without
  per-packet cost — `BezgelorProtocol.PacketStats` — designed.
- **Per-packet debug logging is off by default in development**
  (`log_levels: [packets: :info]`) — the file log takes debug and filled with
  packet lines — `config/dev.exs`, `Telemetry.LogLevels` — designed.
- **Log level changes from the portal last until restart and are audited**
  (`logging.set_level`) — permanent defaults belong in config, reviewed in
  code — `LoggingLive` — designed.
- **`/health` answers 503 only when the database or an enabled listener is down;
  an alert or a stalled zone is `degraded` with 200** — a restart rule on
  `degraded` would loop on a busy but working server — `BezgelorApi.Health` —
  designed.
- **Metrics permissions: `server.view_metrics` (metrics, LiveDashboard, alerts) and
  `server.set_log_levels` (changing levels); Admin role gets view only** —
  LiveDashboard exposes process and ETS internals — `seeds/permissions.exs`,
  `seeds/roles.exs` — designed.
## Lore, exploration and tutorials

Research: `docs/research/2026-10-11-exploration.md`. (Cinematics are the scripting layer's: see its section.)

- **A plain activation (ClientActivateUnit) of a datacube sets the whole word
  only for a plain datacube (Datacube type 0); a tale or journal object
  without an activate spell sets its checklist bit.** NexusForever's
  `OnActivate` stores `int.MaxValue` for anything and its `AddDatacube`
  throws when the character already has the datacube. The client ignores a
  datacube's progress, but a tale counts bits against `unlockCount` and a
  volume against its entries. Where: `Lore.Datacubes.pickup/4`. Status: NF
  deviation.
- **Datacube pickup range 40 units** (the activate spell's range is 5; the
  server's position lags the client's and the request travels). Where:
  `Zone.LoreHooks` `@pickup_range`. Status: designed, to tune.
- **A datacube pickup counts for achievements as an interaction:** every
  activation of a creature publishes `{:activate, creature_id, ...}`, which
  drives Achievement types 15 (a scripted object), 16 (lore journals, a
  checklist of creature ids) and 82 (Secret Stash). The ids in those
  achievements are Creature2 ids (checked: 25461.. are Auroria's datacube
  creatures); the types had no driver. Where: `Progress.Engine.probes/1`,
  `BezgelorData.AchievementTypes`. Status: designed (basis: the data).
- **Zone map hex groups reveal when the player is within one hex of any of the
  group's hexes, checked every 10 units moved.** NexusForever's rule and rate
  limit, kept. Where: `Lore.ZoneMap.explore/3`, `Zone.LoreHooks` `@step`.
  Status: NF-default.
- **ServerZoneMap carries `ceil(hexes / 8)` bytes and says so.** NexusForever
  writes `size / 8` as the count but the whole buffer, which disagrees by a
  byte when the grid size is not a multiple of 8. Where:
  `Packets.World.Lore.ZoneMap`, `Lore.ZoneMap.bitmap/2`. Status: NF deviation
  (client layout).
- **Archive entries unlock when any one of their rules is met** (rule 0 an
  achievement, 1 a path mission, 2 a quest; an entry with several ids or rule
  rows opens on any). The rule kinds come from matching every row's ids to
  the tables; "any" is a guess (the ids of one rule look like the same quest
  for each faction or the steps of a chain). Where: `Lore.Archive.on_event/3`.
  Status: designed, basis partly unknown.
- **The article bit (bit 31) is set with an article's first entry.** The
  client raises `GalacticArchiveArticleAdded` when it becomes set. Where:
  `Lore.Archive.unlock/2`. Status: designed (client rule).
- **ClientGalacticArchiveViewed marks the whole article viewed; the server
  echoes the article.** The client's `SetViewed` takes an article id only.
  Where: `Lore.Archive.view/2`. Status: designed.
- **ClientGalacticArchiveUnlock is refused and logged.** No Lua function of
  the client sends it; the server unlocks by rules. Where:
  `Handler.LoreHandler.ArchiveUnlock`. Status: designed.
- **Archive titles: an entry's `characterTitleIdReward` on unlock, an
  article's on its last entry.** Where: `Lore.Archive`. Status: designed
  (basis: the client's `GetCompletionTitle`).
- **Zone welcome tutorials are matched to zones by name.** NexusForever's
  World database `tutorial` table (Type 29, TriggerId = zone id) is not in
  its repository. The 59 category 29 tutorials are titled "Welcome to <zone>";
  every WorldZone of that exact name triggers it, a "(Dominion)" / "(Exile)"
  suffix limits the faction. Where: `tools/tbl_extractor` `transform_zone_tutorials`,
  `zone_tutorials.json`. Status: designed (basis: Tutorial.tbl, WorldZone names).
- **The server sends a zone tutorial once per character** (`character_tutorials`);
  NexusForever sends on every entry. The client already keeps what was viewed.
  Where: `Lore.Tutorials.zone_due/4`. Status: NF deviation.
- **Zone completion quests are counted approximately** (Quest2.worldZoneId in
  the zone, the faction's or none, against episode + task goals together):
  how the client splits episode and task quests is in no table. Datacubes,
  tales and journals are exact. Status: designed; the client computes its own.
- **Zone completion percent is the mean of the goals' shares, exploration a
  goal of 100.** Only the portal and GM command show it. Where:
  `Lore.ZoneCompletion.percent/2`. Status: designed.

## New player experience and tutorials (NPE)

Research: `docs/research/2026-10-11-npe.md`. Data: `apps/bezgelor_data/priv/data/instances/new-player-experience.json`
(generated by `tools/research/npe/gen_npe.py`; every spawn and location labelled there).

- **The NPE (world 3460) is a `tutorial` instanced map: one instance per
  player, grouped or not, made again at login when it has gone.** World 3460
  has World.tbl flag 0x1 like the shiphand maps; every scripted step (spawns,
  the construct, despawns) must be the player's own. Where:
  `Instances.Rules` (`:tutorial`, max 1), `Instances.enter/3` (no group),
  `Instances.login_spawn/2` (`tutorial_login`). Status: designed (NF runs it
  as a shared open map).
- **Quests with no Creature2 giver are pushed by the server; quests with no
  receiver are completed by it once Achieved.** Navigating Nexus (10513/10521,
  10527/10532), "accept the quest from the guide" (10529/10533) and The Face
  of the Enemy (10518/10524): none has a giver, a receiver or a communicator
  row. Pushed: the first on the first arrival, each next on the previous's
  completion; re-checked on every arrival (relog, crash). Where:
  `BezgelorWorld.Tutorial` (`pushed_chain/0`, `server_completed/0`,
  `resume/3`). Status: designed (basis: the Quest2/Creature2 tables).
- **"Accept the Quest from Dorian Walker / Artemis Zin" (10529/10533, SucceedCSI
  on the guide) completes when the player comes within 6 units of the guide,
  checked each zone tick.** The client can't talk to the guide at that step:
  every quest the guide gives or receives in Creature2 waits on later quests,
  the guide has no activate spell, and a SucceedCSI objective gives a unit
  nothing to use, so a right-click sends nothing (report 32;
  `Quest.ClientActivation` cites the client functions). 6 units is the
  client's own dialog range (activation type 0x25). A ClientEntityInteract on
  the guide (bots, tests) still counts. Where: `Tutorial.guide/4`,
  `Scripts.TutorialMap.update/2`, `Tutorial.activated/5`. Status: designed
  (retail's trigger is not known; no capture).
- **A projector ("Right-click the X Projector to continue to <zone>")
  teleports the player into that zone, only once the quest's objectives before
  that EnterZone step are done, and credits the EnterZone objective at once.**
  Arrival points are WorldLocation2 rows chosen per sub-zone (labelled guesses
  in the JSON). Where: `Tutorial.projector/5`. Status: designed.
- **Use range of projectors and terminals (and of a talk to the guide): 15 units.** Where:
  `Tutorial` `@use_range`. Status: designed.
- **The combat projector's cinematic (NF `NoviceTutorialCombatProjector`)
  plays for Exiles when the second Navigating Nexus completes; Dominion players
  get none.** NF has only the Exile capture and never plays it. Where:
  `Tutorial.completed/5`. Status: designed.
- **A Primal Manifestation credits the "Jump through" objective when the
  player's movement goes through its column, as every pass-through unit does
  (Quests, "Passing through a unit ..."); each credit casts its Primal Power
  buff, obj0/1/2 in the order passed.** The client sends nothing for touching
  a unit without an activate spell. Until 2026-10-22 the script checked a 4
  unit sphere about the spawn point each 250 ms tick, which a client on the
  walkway 4.7 to 5.1 m above it never entered (player report 60). Where:
  `Zone.PassThrough`, `Tutorial.objective_changed/6`. Status: designed.
- **The Virtual Eldan Defense Construct spawns when the player reaches its
  platform (objective 21295/21308)** and again on a later visit while the kill
  is not done. Where: `Tutorial.objective_changed/6`, `arrival/4`. Status:
  designed (the quest text orders it).
- **The construct's abilities (Plasma Sweep, Ionic Discharge, Vortex
  Grenades: the "(NPE Boss) Protector Bot" Spell4 rows) on 12 / 16 / 20 s
  timers.** Where: the JSON encounter `construct` script. Status: guess.
- **The final "kill three" groups (Virtual Legionnaire / Virtual Elite Exile)
  and the whole Dominion lane are spawned by the map script** at the
  WorldLocation2 anchors listed in the JSON; Daguns take the Exile beasts'
  spread moved to the Dominion objective area. Status: guess (no capture).
- **The sim-mine objectives whose data is wrong in Quest2 (21318 data 5968;
  the Dominion 21314/21315) are credited when the matching mine is
  activated.** Where: the JSON `objectives.mines`. Status: designed.
- **The barrier (73610) between the movement circles and the jump platform
  is removed when the first Navigating Nexus completes.** Status: guess.
- **A Departures Terminal takes the player to NF's veteran start beside Bon
  Voyage's receiver in the chosen zone, once the briefing objective is done;
  Bon Voyage is turned in there.** Where: `Tutorial.departure/5`, JSON
  `destinations`. Status: designed (basis: Bon Voyage's receivers and NF
  character_create).

- **Tutorial popups and scripted communicator calls of the NPE are sent by
  the server at the step whose objective text they teach** (movement and
  camera on the first quest, jump on the second, action set and class
  resource on the combat quest, telegraphs and dash after the beasts,
  moments of opportunity before the turrets, interrupt armor before the last
  group, housing, store, innate ability, map). The client raises none of them
  (its 52 tutorial-manager call sites); the step matching is by title. Class
  tutorials are all sent; the client shows the class's by its prerequisite.
  Where: the JSON `tutorial.prompts`, `Tutorial.prompts/3`. Status: designed.
- **ClientSideInteraction activate spells (castMethod 5, 1,011 Creature2
  rows) are cast by the player on ClientActivateUnitCast (ServerSpellStart
  opens the client's window); the activation counts only when the client
  answers success; a window not started within 120 s fails the cast, and a
  started one fails 2 s after its ClientSideInteraction row's `duration` (120 s
  when the row has none, or is a Memory one).** The activation used to count at
  the right-click. The answers are the client's (docs/research/2026-10-11-npe.md,
  section 11): 3 started, 1 success, 0 failure, 2 cancelled before the start;
  until 2026-10-20 the server took NF's reading (2 = success) and ended the
  cast on 3. Designed: the 120 s before the start (the client keeps no limit
  there) and for rows without one; the 2 s grace after the row's limit
  (latency; the client fails the window itself at the limit); a cancel ends the
  cast with SpellCancelled, a failure with ClientSideInteractionFail.
  `config :bezgelor_world, :client_side_interactions, false` restores the old
  behaviour. Where: `Zone.ClientSideInteractions`,
  `Caster.client_side_interaction/6`. Status: designed (codes and limits from
  the decompile), to verify in the client.
- **Character creation: disabled CharacterCreation rows (every Arkship row)
  are refused (CreateFailed); a row's account currency cost (Level 50: one
  Character Boost Token, type 13) is reserved before the character is written
  and refunded if writing fails; the row's xp gives the level (XpPerLevel).**
  NF checks only the token. Where: `BezgelorProtocol.CreationStart`. Status:
  designed.
- **Veteran starts by race (NF's character_create): Exile Human/Granok
  Northern Wilds, Aurin/Mordesh Everstar Grove; Dominion Cassian/Mechari
  Levian Bay, Draken/Chua Crimson Isle. Demo rows (1, 2) start like
  Veteran; an Arkship row (only reachable with a modified client) starts the
  Novice tutorial.** Where: `BezgelorCore.Zone.starting_location/3`. Status:
  designed (the 1.5.1 rule that offered Veteran only to accounts that had
  finished the Novice tutorial is not applied: every enabled row is offered).
- **ServerCharacterList carries every enabled CharacterCreation row as
  `EnabledCharacterCreationIds`** (NF sends none). Where:
  `CreationStart.enabled_ids/0`, `CharacterListHandler`. Status: designed
  (basis: the client's IsCharacterCreationStartAllowed reads that set).
- **ServerCharacterCreate's Result is 6 bits (the client's unpack); NF writes
  3, which truncated every failure code above 7.** Status: NF deviation.

- **The Exile arkship (world 1537, the 2015 Reloaded Gambler's Ruin) is a
  `tutorial` instanced map whose 57 spawns are placed on the map's own
  WorldLocation2 anchors** (no capture exists): givers and receivers on their
  quest's receiver location, enemies on circles inside their objective's
  area, objects on their objective markers. Data:
  `apps/bezgelor_data/priv/data/instances/exile-arkship.json`
  (`tools/research/npe/gen_arkship.py`, every spawn labelled). Status: guess
  (docs/dungeons/exile-arkship.md).
- **The arkship's tram and teleporters move the player when their "Ride the
  tram" / "Take the teleporter" EnterArea objective completes**, to the next
  deck's arrival anchor; the Cryo Awakening Protocol's completion wakes the
  character in the Cryogenics Bay. No Spell4 Teleport effect points into the
  map, so they were server scripts. Where: `Tutorial.Arkship`
  (`objective_teleports`, `quest_teleports`). Status: designed (arrival
  anchors guessed).
- **Green Thumb's escort: reaching a planter delivers every veggie rescued so
  far.** Escorts (followers) are not built. Where: `Tutorial.Arkship.escort/5`.
  Status: designed.
- **The arkship is entered with `!instance enter 1537` (or the portal's
  instance tools); character creation offers no Arkship start**, as the final
  client's CharacterCreation table disables every Arkship row. Status:
  designed.

## Event stream (F12)

Design and user decisions: `docs/plans/2026-10-11-event-stream.md`; notes,
taxonomy and measurements: `docs/research/2026-10-11-event-stream.md`.

- **Tier-1 events and per-minute rollups kept forever; debug rows 14 days; raw
  IPs 30 days, their salted hash forever; chat text never** — the user's
  decisions 1-5 — `config :bezgelor_events, debug_retention_days:, raw_ip_days:`,
  `Bezgelor.Events.Retention` — user decision.
- **One taxonomy: an event's type is `<feature>.<event>` and its `:telemetry`
  name `[:bezgelor, feature, event]`; F9's overlapping names moved onto it**
  (`social.login` → `session.world_entered`, `social.chat_line` →
  `chat.message`, `spell.cast_request` → `combat.cast`, `combat.damage` →
  `combat.damage_dealt`, `script.encounter.*` → `encounter.*`, the
  `public_event.finished` event-level counter → `public_event.ended`) — F9's
  convention already was feature.event, so most names carry over unchanged —
  `Bezgelor.Events.Taxonomy` — designed.
- **Buffer: write every 1 s or 500 events; past 50 000 queued, drop and count;
  a failed batch is lost (counted), not retried** — the design's numbers (1 s,
  500); 50 000 events is about 25 MB of messages, a minute of a very busy
  server; retrying would queue without bound — `config :bezgelor_events,
  :buffer` — designed.
- **Rollup counters are updated in the emitting process with
  `:ets.update_counter/4`; gauges (performance samples) through the rollup
  process; ended minutes flushed every 10 s, upserted (counts and sums added,
  min/max kept)** — no message per hit; a straggler or a second node adds to
  its minute — `Bezgelor.Events.Rollups`, `:rollup_flush_ms` — designed.
- **Combat rollup scopes: character, zone instance and global; fields: count
  (casts) and amount (damage dealt, taken, healing)** — the dashboards and the
  player's combat summary need the three; overkill excluded from dealt —
  `Taxonomy` `:rollup` opts — designed.
- **Monthly partitions created 2 months ahead (hourly check), plus a default
  partition whose stray rows move into a month's partition when it is
  created** — a partition always exists weeks before it is needed; a clock
  far off never fails an insert — `Bezgelor.Events.Partitions`,
  `:partition_months_ahead` — designed.
- **Debug toggles expire after 24 h by default (portal and GM may choose);
  persisted in `event_debug_targets`** — a forgotten global toggle writes about
  1 800 position rows per player-hour — `Bezgelor.Events.Debug`,
  `:debug_default_hours` — designed.
- **Debug position sample at most every 2 s while moving, from the movement
  handler (connection process); every cast and hit; every client message** —
  the task's example rate; enough to retrace a path, a tenth of the movement
  packet rate — `BezgelorProtocol.Handler.MovementHandler`,
  `BezgelorProtocol.PacketEvents` — designed.
- **IP hash: HMAC-SHA256(salt, address) truncated to 16 bytes (32 hex); salt
  from `EVENTS_IP_SALT`, else generated once into `event_settings`** — salted
  so a hash cannot be reversed by enumerating IPv4; stable so storms can be
  followed across months — `Bezgelor.Events.Ip` — designed.
- **Unknown-account logins carry a salted hash of the email, not the email** —
  login-storm detection needs a key; the email itself is personal data —
  `AuthHandler` — designed.
- **Actor and location are filled from the emitting process's
  `Logger.metadata` when not given (`character_id`, `conn_id`, F9's `zone_id`
  as `world_id`, `instance_id`); an explicit `nil` is kept** — zone and
  connection processes already carry them; keeps each emit a one-liner —
  `Bezgelor.Events.emit/2` — designed.
- **`packet.unhandled` once per opcode per connection** — a client repeating an
  ignored message must not become a row per packet — `PacketEvents` — designed.
- **A kill is one `combat.kill` row: the killer is the actor, every credited
  character (threat list and group sharers) a participant; Progress fans it out
  as `{:kill, ...}` to each** — one row per outcome, as the design asks, and
  the player view's "kills I took part in" — `Zone.EventHooks.killed/4`,
  `Progress.Feed` — designed.
- **Title and reputation rewards stay direct commands to the tracker; the
  tracker's results are the stream events (`title.granted`,
  `reputation.changed`)** — a reward is an instruction, not an observation;
  emitting both would double every grant — `Progress.Feed`, `PlayerQuests`,
  `PlayerPaths` — designed.
- **Loot sent by mail (bags full) counts as `item.acquired` with `source: loot`
  when the mail is taken, not when it is sent** — that is when the player has
  it; achievements count it then — `Mail.take_attachment/2` — NF deviation
  (NF has no overflow mail).
- **Currency events are emitted by the callers that know the reason; item
  events by `Inventory.commit/2` from the difference of loaded and saved
  counts (moves emit nothing); inside a transaction the caller emits after it
  commits** — no database function knows why — `BezgelorWorld.EconomyEvents`
  — designed.
- **Gross abuse detectors (`{threshold, window}`): logins per account 10/5 min,
  per IP hash 20/5 min, connections per IP hash 30/1 min (a login is three),
  character create+delete per account 10/60 min, player mail per character
  30/10 min, chat lines per character 60/1 min; alerts only, nothing blocked**
  — well above a real player (a relog loop or a family behind one NAT stays
  under), low enough to show a script — `BezgelorWorld.Telemetry.Abuse`
  (`config :bezgelor_world, :abuse`) — to tune.
- **Stream health alerts: any drop or lost batch since the last check is
  critical** — the stream is the record; losing rows is never routine —
  `Telemetry.Alerts` `:events_dropped`, `:events_lost` — designed.
- **Permissions `stream.view` (explorer, timeline, dashboards, abuse),
  `stream.export` (CSV, audited), `stream.debug` (toggles, audited); the Admin
  role gets view** — exports and debug recording widen what is collected or
  leaves the server — `seeds/permissions.exs`, `seeds/roles.exs` — designed.
- **Staff CSV export: at most 100 000 rows, IP hashes included, raw IPs never;
  spreadsheet formulas neutralised** — an investigation can match hashes; raw
  addresses stay in the database — `EventStreamExportController`,
  `Query.csv_field/1` — designed.
- **Player view privacy: only events of the account's characters (actor or
  participant) and the account's character-less events, player-visible types
  only (never moderation, abuse alerts, audit entries, system events, failed
  logins); metadata only; other players by character name only; never IPs,
  IP hashes, email hashes, connection ids or account ids** — the user's rules
  for the player dashboard — `Bezgelor.Events.PlayerView`, Taxonomy
  `:visibility` — user decision.
- **Players are not shown their own raw login IPs, even within the 30 days** —
  the raw address is kept for staff investigations; a shared portal session or
  account would expose it; login times already answer "was that me?" —
  `PlayerView` — designed.
- **Data keys ending in `_character_id` are character references (shown to
  players as names); keys ending in `_account_id` are never shown** — one
  convention lets the player view present any event type safely —
  `Bezgelor.Events.Event`, `PlayerView` — designed.
## Matching (group finder) and expeditions

The group finder (`BezgelorWorld.Matching.*`, docs/research/2026-10-11-matching.md)
and the two expeditions built on it. NexusForever (NF) stops at queues,
role checks, proposals and leaving; everything below is ours unless it says NF.

- **A team starts short-handed after the oldest request has waited 45 s, with
  at least a minimum size: 1 for expeditions and world stories, 2 for
  adventures, the full team for dungeons.** Basis: the client only has team
  sizes; the research says expeditions "scaled from 1 to 5 players"; a private
  server rarely has five people queuing at once. Where:
  `Matching.Rules.fill_timeout_ms/0` (`:matching_fill_timeout_ms`, `:never`
  to switch off), `min_team_size/2`. Status: to tune.
- **A request that asks not to find others (QueueFlags SoloMatch 0x80, the
  Shiphand "Don't find others" box) is matched alone and at once, a whole
  group included.** Basis: NF `InstantQueue`. Where: `Matching.Matcher`. Status:
  NF-default.
- **PvE teams may hold both factions; PvP teams are of one** (NF: single
  faction for adventures and open arenas only). A group of both factions can
  queue for PvE content and solo requests of either faction are put in one
  team; for a battleground or an arena a mixed group is refused
  (CannotQueueCrossFaction, 50). Basis: groups may hold both factions (see
  "Groups": each member's client is told its groupmates of the other faction
  are of its own); the retail game added cross-faction grouping in 1.6.2. A
  battleground's two teams are the factions and an arena's are built of one
  faction each, and a team's temporary faction would clash with the group's.
  Where: `Rules.single_faction?/1` (`:matching_cross_faction` false makes PvE
  single-faction again), `Core.validate/3`. Status: NF deviation; a mixed run
  is to be confirmed in the client.
- **Roles (one tank, one healer, three damage dealers) are enforced for
  dungeons and adventures and their prime and scaled-prime variants** (NF: the
  two base types). Basis: same content. Where: `Rules.composition_enforced?/1`.
  Status: NF deviation. NF's recursive role search is replaced by an exhaustive
  assignment (`Roles.enforce/2`), same answer.
- **A random queue's pool is the available maps of the type whose game type
  admits every member's level, normal or veteran as asked.** NF puts every map
  of the type in, which fails its own level check. Where: `Data.random_pool/3`.
  Status: NF deviation.
- **A proposal's silent members are treated as declined when it expires**
  (NF leaves them queued and the same proposal re-forms forever). Where:
  `Core.tick/2`. Status: NF deviation.
- **A group request must come from the group's leader; any member leaving
  the queue removes the whole group request; a player who logs out removes
  the request.** Basis: the client offers group queuing to the leader (Lua
  `MatchMaker`), NF never checked. Where: `Matching.queue/3`,
  `Core.leave_queue/4`, `Core.player_offline/3`. Status: designed.
- **A solo request while in a group is allowed; when it matches, the player
  leaves its old group for the match's.** Where: `Group.Core.form_group/3`.
  Status: designed.
- **A match's group is the largest existing group made up only of matched
  players, else a new one led by the party leader; it is not an open-world
  group (it must not disband at two members inside the instance).** Basis: NF
  only links a match to an existing group. Where: `Group.Core.form_group/3`.
  Status: designed.
- **Every match gets a fresh instance** bound to its group, even if the group
  still has one of the world (`fresh` in `Instances.Directory.resolve/3`).
  Basis: a finished expedition must not be re-entered by the next queue.
  Status: designed.
- **Members are teleported in the moment the team is formed (NF), retried
  every 5 s for 2 minutes if they can't be (dead, loading, on a taxi); the
  client's Transfer-into-match button works at any time.** Where:
  `Rules.teleport_retry_ms/0`, `teleport_give_up_ms/0`. Status: designed.
- **A finished match closes after GameFormula 656 (300 s, NF's figure); an
  unfinished one nobody has been in for 11 minutes closes (the instance
  unloads at 10).** Where: `Rules.close_after_finish_ms/0`, `Match`
  `@idle_close_ms`. Status: NF-default / designed.
- **Role check and proposal wait 30 s; the wait shown before any sample is 10
  minutes; 10 samples are averaged.** NF's values. Where: `Rules`.
- **Votes to kick: any member of a match of at least 3 who is in the
  instance, one vote at a time, 30 s, more than half of the others must say
  yes; the initiator counts as yes; the target is not asked; the initiator
  waits 5 minutes after a vote, the match 60 s; a kicked player can't queue for
  15 minutes (0 disables); the kick leaves the group too.** Basis: the client
  has the messages and result codes, no rules. Where: `Rules.vote_ms/0`,
  `kick_*`. Status: to tune.
- **Votes to disband (the client's surrender messages, PvE): more than half
  of the members, 30 s, 5-minute personal cooldown. PvP surrender waits for
  PvP matches.** Where: `Match.initiate_disband/3`. Status: designed.
- **Replacements: a member asks for roles (0 = any); waiting requests of the
  same faction that share the map, are not on anyone's ignore list, fit the
  roles and are not "don't find others" are offered the place with
  ServerMatchingMatchInProgressReady; accepting adds them to the group and
  sends them in.** Where: `Match.fill_vacancies/3`. Status: designed.
- **The ignore list is enforced in team building** (NF TODO); the **rating
  hook** (`rating_ok?`) accepts everyone for PvE. Where: `Matcher`. Status:
  designed.
- **The random-queue bonus (MatchingRandomReward) is paid on every completed
  random run, with the table's `...LevelScale` values to characters below
  level 50.** Basis: the table doesn't say what the columns mean; the real
  game paid a daily first, which needs the reward rotations. Where:
  `Matching.Rewards`. Status: to tune.
- **Queue penalty for declining: none (0); the hook exists.** Where:
  `Rules.decline_penalty_ms/0`. Status: designed.
- **Maps the server can't run are refused with UnableToQueue: no instance data
  with a start position, or PvP.** Basis: NF refuses worlds without a map
  entrance. Where: `Data.available?/1`. Status: NF-default.
- **Queues, role checks, proposals and matches live in memory and are not
  persisted; a restart is announced to the queued players instead.** The choice
  between the two (issue #117): a persisted queue is wrong for a queue. A restart
  disconnects every player, a request holds the live connection, roles and group
  of a player who has to be online to be matched, a persisted entry would offer
  a proposal to nobody (30 s of waiting for the others), and the instances of
  running matches are gone anyway. Retail also dropped a queue on logout. So
  when the world application is asked to stop (`prep_stop/1`, before the
  connections close) or an operator presses "Announce restart to the queue" in
  the admin portal, every queued player (also in a role check or a proposal) is
  taken out of the queue the usual way (the client's "removed by the server"
  result) and sent a centre-screen notice (ServerRealmBroadcast) to queue again;
  the members of a running match are told it ends with the server. A crash or a
  kill gives no notice: the players are disconnected and the queue is gone. Where:
  `Matching.Manager.announce_restart/0`, `Matching.Core.restart_notice/2`,
  `Application.prep_stop/1`, `Portal.matching_announce_restart/0`
  (`matching.announce_restart` in the audit log). Status: designed.
- **The restart notice is the realm broadcast's medium tier and its texts are
  ours ("The server is restarting. Your place in the group finder queue is not
  kept: queue again when it is back."); the world server waits 500 ms after
  announcing so the packets leave before the sockets close.** Where:
  `Matching.Messages.restart_notice/1`, `Application.announce_restart_to_queues/0`.
  Status: designed.
- **Before a group's role check the client is sent QueueStatus 3 (the asker) or 4
  (the others) with the match type as ReadyMatchType, because
  ClientMatchingRoleCheckResponse echoes it.** Status: designed (check in the client).

Expeditions (`Scripts.Expedition`, `public_event_expeditions.json`,
`tools/research/expedition_definitions.py`, `expedition_phases.py`):

- **An expedition's public event takes every player in the instance as a
  member, not those near an anchor (`scope: instance`).** NF joins on
  add-to-map. Where: `Zone.PublicEvents.update_members/3`. Status: NF-default.
- **A gather objective with no count wants every member in its area** (the
  0x80 percent bar); an objective with no count can be given one (`counts`);
  a script objective can be completed by standing in its WorldLocation2 area
  (`enter`). Basis: the tables leave these to the retail scripts. Where:
  `PublicEvent.tick/3`. Status: designed.
- **The order of both events is read from the objective texts, the
  WorldLocation2 coordinates and the NF phases; which creature completes
  which objective comes from the target groups; each phase begins when the
  objective that leads into its room becomes active (`phase_on`).** Where:
  `public_event_expeditions.json`. Status: designed (labelled per entry).
- **Evil from the Ether's 236 NF entities are spawned phase by phase from the
  instance data; its Platform (type 11) is left out (no entity model); doors
  spawn open; the lasers are decoration.** Status: designed.
- **The medal of an expedition is bronze for finishing, silver for at least
  half of the bonus objectives, gold for all (`medal: bonus`); a timed bonus
  holds if the event finishes in time; "don't get hit" / "defend" hold unless
  failed; Evil from the Ether's "don't get hit" is lost by a player hit by an
  Etheric Burst (81986, veteran 82773, the exploding portals) after the bridge
  phase begins, or by a player dying after it begins.** Basis: the client's
  dungeon-medals window lists the Optional and Challenge objectives as passed or
  failed; the portal burst is the spell the medal names (Spell4 81986). Where:
  `PublicEvent.medal_tier/2`, `Scripts.EvilFromTheEther` (`on_creature_spell`).
  Status: designed (the death rule stays; a death is a hit).
- **Phase 16 teleports the group to WorldLocation2 50343 (the upper deck),
  phase 25 back to the start (50210); Drive Schematics (71821) drop where
  Katja stood.** Status: designed.
- **Outpost M-13: creature positions are placed around the objectives'
  WorldLocation2 anchors (NF has none), except the eight raiders outside the
  mine and the ten dead miners, which stand on WorldLocation2 rows of world
  1319 that no objective uses (see "Boss encounters" below); creature level 14,
  the Exit Panel moves the group to WorldLocation2 33042, the "Novaburn
  Leader" is a Plunderer, 30 hive creatures stand along the mine between two
  anchors, the mining-charge medal (4696) is not offered (no objects).**
  Status: designed (guess labels in the data).

### Boss encounters (Evil from the Ether, Outpost M-13)

The five bosses' scripts are data (`encounters[].script` of
`evil-from-the-ether.json` and `outpost-m-13.json`, written by
`tools/research/expedition_encounters.py`, run by `Script.Encounter`); every
phase and ability carries a label (derived / reference / guess) and a basis in
the JSON. What the client tables hold: the Spell4 rows whose developer
description names the encounter, their cooldowns, cast times, damage
multipliers and telegraphs, the texts of Creature2ActionText, and the
transformation of Katja. What they do not: Creature2 links to no spell, so
**which spells a boss used, in which order, and at which health are ours.**

- **Kondovich has one phase and one ability, Security Sweep (Spell4 87229, a
  9 s whirlwind with a 10 m telegraph around him): first cast 9 s after the
  pull, then every 20 s (the spell's 10 s cooldown plus the 9 s whirlwind,
  rounded), cast on himself.** Basis: the tables hold nothing else for the
  Security Chief; the spell is named for a Security Guard and he is the only
  Security creature in the map (that he casts it is a guess). Where:
  `evil-from-the-ether.json` kondovich. Status: designed (to tune).
- **Katja Zarkhov: two phases, the second at 50% health ("turned ravenous"
  with the client's text 690850 and Spell4 81706, Scale x1.4); phase 1 Etheric
  Burst every 14 s (first at 8 s); phase 2 Etheric Burst every 9 s and
  Ravenous Burst (82855: a 15 m circle, knockback, 5 s knockdown) every 25 s
  (first at 6 s); leash 80 m.** Basis: the two spells and the transformation
  are tabled; the threshold and the cadences are not. Where: katja. Status:
  designed (to tune).
- **An Etheric Burst comes from a portal (Creature2 71132, faction 218, level
  23) spawned on the chosen player's position, passive, stationary and
  invulnerable, which casts the spell on itself and is despawned 3.3 s later
  (the 2.5 s cast and a margin).** Basis: a spell's telegraph is placed where
  its caster stands, and the retail hazards exploded on the players' feet (the
  "exploding etheric portals" of the medal objective 4942); the table names a
  positional-AoE helper creature (4064) that the server does not model. Where:
  `Script.Encounter` (`hazard`), `EncounterSpec`. Status: designed.
- **The Insane Crew Chief has no ability: it fights with the default creature
  AI, with its Creature2ActionText 1103 lines and the encounter events.** Basis:
  no Spell4 row names the Zarkhov crew and no Mordesh engineer kit exists in the
  tables. Where: crew_chief. Status: designed.
- **"Ransacker" Rorgh uses the old "[Juggernaut] Grund" kit (the D4-7 rows, for
  a difficulty 5 creature): Sunder Armor (first 4 s, then its 15 s cooldown),
  Crushing Blow (9 s, 30 s), Bash (16 s, 30 s); from 50% health also Grab at
  the player furthest away (6 s, 30 s) and Sweeping Strike (12 s, 25 s);
  leash 50 m.** Basis: Rorgh is a Grund with a two-handed sword ("Boss - 2H
  Sword") and that is the kit for it; nothing links the creature to the spells.
  The Spell4 "W1319 - Encounter Scaling Buff" (34359: health x2.25, assault and
  support power x4) is not applied: what it was applied to is not in the tables.
  Where: rorgh. Status: designed (to tune; the kit is a guess).
- **The Hive Queen uses the old "[Brawler] Skug Queen" kit (D4-7 rows): Belly
  Flop (first 8 s, 20 s cooldown), Toxic Spew (14 s, 30 s); from 66% health
  Toxic Sludge (10 s, 45 s) and three Infected Miners (Creature2 23500, faction
  513, level 14, attacking); from 33% Royal Flop (12 s, 40 s) and three more
  miners; the miners go when she resets or dies; leash 60 m.** Basis: her
  model is the Skug Queen; the miners are what the mine's Hive Pods grow into
  (Spell4 30225). Thirds and cadences are guesses. Where: hive_queen. Status:
  designed (to tune).
- **No expedition boss has an enrage.** Basis: no source gives a time limit
  (the 20 minute medal is the clock). The format supports one (`enrage`). Where:
  `EncounterSpec`. Status: designed.
- **Bosses always speak the lines of their Creature2ActionText (one of the
  four at random on the pull and on death), where the table gives a 40% or 50%
  chance (Rorgh: 100%); kill lines are not said.** Where: the `on_aggro` and
  `on_death` of the scripts; `Script.Actions` (text lists). Status: designed.
- **The veteran creature rows (Kondovich 71288, Katja 71039, Crew Chief 71472,
  Hive Queen 69078) are bound to the same script; the veteran Etheric Burst
  (Spell4 82773) is not swapped in.** Basis: the Prime expeditions are not
  built. Where: `EncounterSpec.load_instance_encounters/0`. Status: designed.
- **The `encounter.phase`, `.enrage`, `.reset` and `.defeated` events carry
  the boss (`name`, `creature_id`), where (`world_id`, `instance_id`) and the
  fight (`phase`, `health_pct`, `fight_ms`, `players`; the phase event also
  `from_phase`).** Where: `Script.Encounter.emit/3`. Status: designed.
- **Outpost M-13's spawns carry the Creature2 faction (Novaburn Corsair 448,
  Plunderer 395, Rorgh 383, hive 513/514/245, crew and miners 466).** Basis: a
  spawn with no faction stands neutral (219) and the pirates did not fight;
  NF has no spawns for this map. Where: `expedition_definitions.py`
  (`M13_FACTIONS`). Status: designed (derived from the table).
- **Outpost M-13's eight raiders stand on WorldLocation2 17257-17260 and
  17313-17316 (two waves of four around the anchor of 4697, 4733, 4734) and its
  ten dead miners on 17261-17268, 17129 and 49828; the rows are in the
  world's table, named by no objective.** Basis: eight and ten are the
  numbers of the objectives, the raiders' rows lie within 30 m of their anchor,
  the miners' rows have varied facings like corpses; that these rows are those
  creatures' places is a guess, the positions are the table's. Replaces a ring
  around the anchor. Where: `expedition_definitions.py` (`CAMP_POINTS`,
  `MINER_POINTS`). Status: designed (to check in the client).
- **Outpost M-13 has four open-world doors: Creature2 36642 and 51805 in
  Algoroc (Exile), 23765 and 51752 in Auroria (Dominion), InstancePortal 29 and
  15, levels 12-16.** Basis: found by listing the Creature2 rows that name W1319;
  the units stand in the static spawn data. No exit portal is placed: its
  Creature2 rows (23596, 23611, 36660) are in no capture. Where:
  `outpost-m-13.json` entrances. Status: designed (derived from the tables).

## Ruins of Kel Voreth (dungeon, Level 1 and 2)

Data and scripts: `ruins-of-kel-voreth.json` (written by
`tools/research/kel_voreth.py`), `public_event_dungeons.json`,
`Scripts.RuinsOfKelVoreth`, `Script.Encounter`. Research:
`docs/research/2026-10-12-kel-voreth.md`. The same rule as the expeditions
holds: the client tables name a boss's spells ("e444 - Grond - ..."), their
casts, cooldowns, telegraphs and coefficients; the guides ([KVW], [DU]) give the
rotation and phases; **the cadence, first casts, geometry and the way a
mechanic is built are ours.** Every phase, ability and spawn in the JSON carries
its own label and basis.

- **Medals by points, like the other dungeons (`medal: "points"`): thresholds
  bronze 4250, silver 6750, gold 8350.** Basis: derived points (the objectives'
  medalPointValue: bosses 3 x 500, optionals 6 x 375 + Gurka 500, timer bonus
  2500, challenges 4 x 400 that can be built); the thresholds are the 2014 launch
  rule in points (guess; [DU], [KVW]): bronze = every boss and optional, silver =
  bronze + the 40-minute timer bonus, gold = silver + the four challenges. The
  late clear with every challenge is only bronze. Where:
  `public_event_dungeons.json` (event 161), `PublicEvent.medal_tier/2`. Status:
  designed (to tune with the client's medal window).
- **Challenges hold unless a script fails them; failing one is final and an
  `encounter.mechanic` event (`challenge N`, failed).** Basis: designed (the
  retail scripts are server side). 845: any player death (no points in the
  table, kept for the "deathless" achievement); 847: a Phase Blast (36864) hit a
  player; 975: a player clamped by a Bone Cage; 976: a Homing Barrage (39342) hit
  a player while Drokk is engaged; 977: a Sphere of Primal Fire reaches Trogun.
  Where: `Scripts.RuinsOfKelVoreth` (`on_creature_spell`). Status: designed.
- **Objectives 846 (Osun elimination), 457, 869 (no points) and 5344 are not
  part of the medals; the Comm Call briefing (1695) completes on entry.** Basis:
  guess (no evidence what the medal window asked of them; the hologram NPCs
  47082/47083 are not spawned). Status: designed.
- **The timer bonus (3202) is earned when Trogun falls within 40 minutes of the
  zone loading; the end of the run completes his objective and the event.**
  Basis: derived (objective 3202 text, "within 40 minutes"); the clock starts at
  the load of the instance, not at the first pull (designed, as in Stormtalon's
  Lair). The map script emits `instance.completed` per player.
- **Tuning (`tuning` of each boss): no health override, so the creature formula
  gives the final build's health (normal at level 25: Grond 341,284, Gurka 170,642,
  Drokk 213,178, Trogun 248,048; veteran: 1,149,409, 925,904, 1,396,409,
  1,346,409); damage scale 0.08 on normal, veteran untuned.** Basis: health
  derived from the final build's tables (the corrected formula, #229/#230); the
  guide's veteran numbers ([DU], July 2014: 1M, 626k, 1.2M, 1.2M) and Jabbithole's
  Drop 5 pages are an older era (Drokk's and Trogun's level-20 override rows are
  50,000 above those pages). Until 2026-10-12 the tuning held the guide's numbers
  and 15% of them on normal (guess). The 0.08 is the same finding as Stormtalon's
  Lair (GitHub #169: creature damage at group bosses is far too high). Where: JSON
  `tuning`; `tools/research/kel_voreth.py`. Status: derived (health), designed
  (damage scale; Level 3 would tune it with the simulator).
- **Optional kill objectives can reach their counts: the research's packs were
  fewer than the objective counts (447: 5, 448: 11, 450: 18), so the instance
  has more of them (ring points in each objective's area).** Basis: derived
  counts (PublicEventObjective), guess places. Where: `kv-extra-*` spawns.
- **Objects of the optional objectives (6 forges, 10 supplies, 6 data
  storages, 5 phase monitors, 4 monitoring stations) stand on rings in their
  objectives' areas.** Basis: derived creatures and areas (TargetGroup,
  WorldLocation2 r160), guess places. Where: `kv-obj-*` spawns.
- **Grond is spawned by the event's phase 1, when objective 445 (the three
  Blood Pit packs: two Gladiators and a Necromancer) succeeds.** Basis:
  reference ("kill 3 packs, then Grond enters", [KVW]); derived (445 counts 3).
- **Bone Cages: eight, on a 38 m ring in the arena, while Grond is engaged; a
  player or Bloodsucker Flea within 2.5 m is clamped (Bone Clamp 40784, Stun
  3.5 s) and the cage is spent for 25 s; after the veteran enrage they stay
  spent.** Basis: reference (cages root players and fleas, respawn over time,
  stop respawning at the soft enrage: [KVW]); derived spells (60618 -> 40784);
  guess ring, reach, respawn and the 7 minute enrage. The 2 s telegraphed cast of
  60618 is not used (the clamp is applied at contact). Where: map script.
- **Grond (derived spells, reference rotation, guess cadence):** Buck every
  22 s, Thrash every 26 s, Headbutt 34 s; Scratch Itch every 56 s with three
  fleas (four on veteran) that each fixate a random player for 30 s; veteran
  Bellow every 52 s; normal Mutilate (random player, 14 s) below 40% with his
  "murderous frenzy" cry; veteran Mutilate every 60 s with no phase; veteran
  4 interrupt armor; the enrage casts Blood Frenzy (38051). Bloodburst (the
  veteran fleas that are not caged split) is not built (issue).
- **Gurka (optional): Deadly Defilement is a hazard creature (56572, an
  invisible unit) put under each player, five times 2 s apart, every 32 s; the
  guides' "Afflicted Ground" is Afflicted Soil (44303 / 63506: 17 circles) -
  the spell is not named "Afflicted Ground" in the tables; Blinding Dark every
  40 s (veteran only below 30%); interrupt armor 2 / 4.** Basis: derived spells,
  reference rotation, guess the mapping and cadence. Where: JSON gurka.
- **Drokk: interrupt armor 2 (derived: spell 39292); his Moment of
  Opportunity is his own spell 39290 (Vulnerability 7 s) through `moo_spell`.
  "He vanishes" at 80% / 83% is modelled as 14 s invulnerable and standing
  still while three Bombshell Constructs detonate (Detonate 39303, 16 m); the
  chase phases at 40% / 63% / 25% are 50 s interludes (invulnerable) with three
  Destructo Constructs fixating a random player, re-targeted every 15 s by
  Reorient; Enslave drops everyone at the room's edge (WL27958) with three
  Enslavement Units, killing one frees the group.** Basis: reference phases,
  derived spells, guess durations, points (unassigned anchors of his room) and
  the interludes. The veteran's room-wide shockwave (phase 6) has no spell in
  the tables and is not built. Where: JSON drokk, `RuinsOfKelVoreth.*Construct`.
- **Homing Barrage (Deplete Silo's missile): four circles on random players,
  1.5 s apart, every 26 s, cast by a hazard creature on the player.** Basis:
  derived spell 39342 (3 m circle), guess count and cadence; the telegraph is
  placed at the caster, so the caster stands where the missile falls.
- **Trogun: invulnerable and standing for the 17.6 s Exanite Weapon cast at
  the start and in the forge phase (20 s) at 60% (normal) / 50% (veteran);
  Volcanic Strike every 16 s (veteran 11 s, spell 63106); Inferno every 22 s;
  Forgemaster's Call every 46 s sends six Spheres of Primal Fire from six floor
  anchors; a player within 2.5 m catches one (Essence of Primal Fire 58770), one
  that reaches Trogun stacks it on him (challenge 977).** Basis: reference
  phases ([KVW] 60%, [DU] 50%), derived spells, guess cadence, lanes (unassigned
  anchors of his floor), sphere speed (7 m/s) and the forge interlude's length.
  The spheres appear when the cast starts, not at its end.
- **Trash: each kit's abilities are the "Trash - ..." spells named in the
  guides, cast on a guessed cadence; interrupt armor from the guides (2 for
  Gladiators, Augmentor, Beastmaster and Blinded Slaver; 3 Necromancer and
  Darkwitch; 4 Protector).** Basis: derived spells, reference armor, guess
  cadence. A trash script emits no `encounter.*` events (`events: false`).
- **Doors: the Act 2 gate (32779) is closed until Grond is down; the Drokk door
  (34155) stands open and closes behind the group while Drokk is engaged; the
  forcefield (54221) opens when he is down. The Blood Pit gate (32777) is not
  spawned.** Basis: guess (the geometry is unknown; the group drops into the
  pit). Where: map script, `doors`.
- **Phase Blast (the exo-lab defenses): every 25 s a blast is aimed at a
  random player within 60 m of a blaster until the five Eldan Phase Monitors
  (459) are disabled; it is the 20 s Phase Blast 36864 cast by a hazard
  creature on the player.** Basis: derived spell (4 m circle, 20 s), reference
  ("slow sweeping lasers" disabled at monitors, [KVW]), guess cadence, range,
  and the five blasters on a ring.
- **No lockout, no saved progress.** Basis: reference (dungeons had none).
  A group's instance closes 10 minutes after it empties (`Instances.Rules`).
- **Loot: bosses are Group Prime (`group_boss` tier), Gurka Group Superior
  (`group_elite`); no dungeon-specific tables exist in the client.** Basis:
  F5's designed rates (see Loot). Status: designed.

## Skullcano (dungeon, Level 1 and 2)

Data and scripts: `skullcano.json` (written by `tools/research/skullcano.py`),
`public_event_dungeons.json` (event 148), `Scripts.Skullcano` and
`Scripts.Skullcano.*`, `Script.Encounter`. Research:
`docs/research/2026-10-12-skullcano.md`, `docs/dungeons/skullcano.md`. The rule
is the one of Kel Voreth: the client tables name a boss's spells ("e321 -
Tugga - ...", "e322 - Thunderfoot - ...", "e323 - Bosun Octog - ...", "e324 -
Mordechai - ..."), their casts, telegraphs and coefficients; the walkthrough
([SCW]) gives the phases and the mechanics; **the cadence, first casts,
geometry and the way a mechanic is built are ours.** Every phase, ability and
spawn carries its own label and basis.

- **Medals by points (`medal: "points"`): thresholds bronze 6300, silver 8800,
  gold 10600, the same on both paths.** Basis: derived points (bosses 3 x 500;
  optionals Tugga 500, Gruh'ar 500, six of 300 and Kill Enemies 2000 = 4800;
  timer bonus 2500; challenges 300 each: 841, 941-944 and the path's own
  838 / 839 = 1800; 840 has no points); the chasm's (337, 839) and the cavern's
  (338, 838) objectives are worth the same, so the thresholds do not depend on
  the branch. The launch rule is guess ([SCW]): bronze = every boss and optional,
  silver = bronze + the 45-minute bonus, gold = silver + the challenges. Where:
  `public_event_dungeons.json`. Status: designed (to tune with the medal window).
- **The branch (339 Molten Chasm / 340 Molten Cavern) is chosen at random when
  Thunderfoot dies; `!script signal branch_chasm|branch_cavern` forces it.** Basis:
  guess (the research does not know whether retail chose by the group or at
  random; the two Branch Doors are objectives 339 and 340). Where:
  `Scripts.Skullcano`. Status: designed.
- **The path's creatures are the event's phase 1 (chasm) or 2 (cavern), spawned
  when 339 / 340 succeed; the other path's creatures never exist.** Basis: designed
  (saves the zone from an unreachable area's creatures). Where: `phase_on` of
  event 148, `Skullcano.Event`.
- **Challenges hold unless a script fails them (failing one is final and an
  `encounter.mechanic` event, `challenge N`, failed).** 840: a player death; 838:
  a death while the cavern's gauntlet runs; 839: a Dark Fireball (31067 / 39422)
  that hit a player; 941: Tugga ate a piece of meat, or he was not killed
  (optional boss); 942: a Seismic Tremor hit a player who was not in the air; 943:
  Octog died with fewer than ten Broken Armor; 944: a player was blinded by the
  overcharge, or an overload did not blind Mordechai; 841: the objective's own
  600 s timer (derived failureTimeMs) started when Mordechai is pulled, passed
  by his death. Objectives 820, 362, 372, 376, 364, 1989 and 5179 (no points)
  are not built. Basis: derived objectives, designed scripts. Status: designed.
- **The timer bonus (3203) is earned when Mordechai falls within 45 minutes of
  the zone loading** (derived: the objective's text; the clock starts at the load,
  as in Stormtalon's Lair and Kel Voreth). His death completes his objective and
  the event; `instance.completed` is emitted per player.
- **Kill Enemies (5345, 19, 2000 points): every trash kill counts.** Basis:
  designed (the table's target group is a Soulfrost Canister of a later live event,
  as in Stormtalon's Lair). A Redmoon Jailor's death frees its three prisoners:
  three credits of 336 (13 wanted; five Jailor packs stand). Where: map script.
- **Tuning (`tuning` of each boss): no health override, so the creature formula
  gives the final build's health (normal at level 35: Tugga 376,569, Thunderfoot
  355,709, Octog 327,049, Mordechai 354,679, Gruh'ar 244,019; veteran 1,109,099,
  1,776,409, 1,234,259, 1,218,409, 593,754; the Magma Totem 31,000 / 48,900);
  damage scale 0.08 on normal, veteran untuned.** Basis: health derived from the
  final build's tables (the corrected formula, #229/#230), which gives the wiki's
  launch figures for Thunderfoot, Octog and Mordechai ([WF]: 355,700, 327,000,
  354,700); Tugga's 349,600 and Jabbithole's Drop 5 veteran pages are an older era.
  Until 2026-10-12 normal held the wiki's figures and veteran three times them
  (guess). The 0.08 is the same finding as Stormtalon's
  Lair and Kel Voreth (GitHub #169; not re-measured at level 35: the simulator
  has no Skullcano strategy yet). Hazard units that stand for a boss's attack (Octog's pod and ink, Mordechai's
  Molten Gold, grenades and beams) carry the boss's scale (`hazard.damage_scale`, opt-in).
  Trash and adds keep the client's numbers (as in Kel Voreth). Where: JSON `tuning`.
- **Tugga: Into the Stew roots the victim for the spell's 20 s when the 1.5 s cast
  completes (an interrupt that gets through stops it); the quick-time break is not
  built. Feeding Frenzy at 75%: interrupt armor 0, +1 per interrupt that gets through
  (back to 0 after 20 s). Devour Flesh is cast only when meat is on the floor and
  eats the nearest piece when its 2 s cast completes, not if an interrupt got through
  (the heal is the spell's own; a piece a player used first is not his). Both casts act on
  the pipeline's completion (`on_cast_completed`, #293), not on fixed timers 0.1 s longer. A player who uses a piece gets Feeling... full? (80371).
  Four pieces per Meat Wave, two totems (three in the frenzy), 25,000 health each
  (reference).** Basis: derived spells and texts, reference mechanics, guess the
  numbers and cadence. Where: `Skullcano.Tugga`, `Skullcano.Meat`.
- **Thunderfoot: a Thunder Pound (16 m in front of him) or a Pulverize (15 m round its
  player) that reaches a Colossal Mushroom destroys it and gives him the Moment
  of Opportunity (31147, 5 s Vulnerability) and a 5 s stand-still; two mushrooms at
  the pull, one more every 40 s on normal, none on veteran; a mushroom left alone
  ruptures after 32 s (Antigen Rupture 36386). A player counts as in the air for a
  Seismic Tremor when their height is 0.8 m above where they stood when the
  attack began; the spell still hits everyone. Enraging Fury every 44 s (28 s below
  50%), the spores in the second half, three Moodies on veteran.** Basis: derived
  spells, reference mechanics, guess the geometry, heights and numbers (the jump is
  a question for the client). Where: `Skullcano.Thunderfoot`.
- **Octog: he has no interrupt armor except 1 while he casts Shred, which always
  follows Hookshot 2.2 s later on the player pulled, until the 2.5 s Multiphase cast
  completes (`on_cast_completed`; the 5.6 s window of the guides' "cast + 3 s channel"
  is not what the client runs, #293; a 4.5 s safety net closes it if the cast never
  started: designed); Radio Dispatch's pod falls on a
  player (a hazard unit) and Razooki lands there 4 s later; three Monkey Mines every
  22 s below 70% (every 30 s on veteran in the first phase); a mine he stands in
  stacks Broken Armor (63273). The Ink Shield (every 95 s below 70%) makes him
  untouchable until its three Squirgs (four on veteran) are dead or 45 s have passed;
  breaking it gives the Moment of Opportunity (83306).** Basis: derived spells,
  reference mechanics, guess the shield's rule (the table's 41503 is an aura a script
  cannot take off a creature), cadence and counts. Where: `Skullcano.Octog`,
  `Skullcano.Squirg`, `Skullcano.MonkeyMine`.
- **Quartermaster Gruh'ar: 3 interrupt armor (reference); veteran Fatal Shot kills
  its target when its 3 s cast completes unless an interrupt got through.** Fatal
  Shot (63677) is a Normal cast with channel columns, which the client does not read
  (it builds channel data only for Channeled spells, WildStar64.exe 0x14055eb0a), so
  the guides' "3 s cast, then a channel" is a 3 s window (#293; it was 9.3 s, the last
  6.3 s of it impossible to interrupt). A 5 s safety net forgets a shot whose cast
  never started (designed). Basis: reference, client, derived spell, guess cadence.
  Where: `Skullcano.Gruhar`.
- **Mordechai: three laser phases (at the pull, 75%, 45%) of 30, 24 and 20 s, each
  followed by a boss phase; a Molten Torrent cross (39391, veteran 63328) from an
  invisible unit on the Terraformer every 2.0, 1.6 and 1.2 s, each turned 22.5 degrees
  from the last (the direction alternates) and gone after 5.5 s; the lava pit (6 m)
  kills; Molten Gold falls on two players every 9 s. The overcharge (every 42 s in the boss
  phases): a warning, 6 s later whoever looks within 80 degrees of the Terraformer is blinded
  (63397), a tenth of everyone's health is lost, and if he looks at it he is blinded
  and stands still 5 s. The Terraformer stands at the unassigned anchor WL26951 (128 m
  radius) as the arena's centre.** Basis: derived spells, texts and the Moment of
  Opportunity, reference mechanics, guess the geometry (the client has no rotating
  telegraph), thresholds, durations and the facing test (the client's yaw
  convention is assumed). Where: `Skullcano.Mordechai`.
- **The Molten Cavern: Kaskalak walks a route of the lava tube's unassigned anchors
  (the order is a guess) at 3.5 m/s when a player is within 30 m, waits otherwise, starts
  when one comes within 15 m; a player more than 10 m from him gains heat and, after 4 s,
  loses 6% of their health a second (Molten Heat, whose own coefficient is 0).
  Vents and cave-ins are creatures with their spells; the arrival finishes 328.** Basis:
  derived places and spells, reference mechanics, guess the numbers. Where: `Scripts.Skullcano`.
- **The Molten Chasm: Laveka's Dark Fireballs fall on players' feet from a unit (two, 1.2 s
  apart, every 7 s); the fissures, totems and Flame Walls (sweeping 40 m back and forth)
  are creatures with their spells; the far end is the anchor WL40969, reaching it within 25 m
  finishes 329; a Primal Fire Essence within 4 m is gathered (the jump is not read).**
  Basis: derived spells and places, guess the geometry. Where: `Scripts.Skullcano`, `Skullcano.Essence`,
  `Skullcano.FlameWall`.
- **Doors: the Branch Doors (24695, 24694) and Mordechai's door (32943, 20 m east of his
  anchor) stand closed; the chosen path's opens when Thunderfoot dies, Mordechai's when
  Octog does.** Basis: guess (the geometry is unknown). Where: map script, `doors`.
- **Entry and exit: the Whitevale boat 32444 (InstancePortal 28), the exit portal 40772
  behind Mordechai and the boat 32419 at the landing; no lockout.** Basis: derived
  portals, guess the exit places. Veteran creatures use the veteran Creature2 rows.
- **Trash: each kit's abilities are the "Trash - ..." spells named in the walkthrough, cast
  on a guessed cadence; interrupt armor from it (Doomcaller, Jailor, Necromancer 2; the
  rest 1; Wrestler none). Packs stand on the route between derived anchors and in the
  areas of the optional objectives (five Jailor packs, enough Redmoon in the Entrenchment
  and around that 334 can reach 35).** Basis: derived spells, reference armor, guess
  the places and cadence.

## Sanctuary of the Swordmaiden (dungeon, Level 1 and 2)

Data and scripts: `sanctuary-of-the-swordmaiden.json` (written by
`tools/research/sanctuary.py`), `public_event_dungeons.json` (events 166 and
202), `Scripts.SanctuaryOfTheSwordmaiden` (+ `..._bosses.ex`), `Script.Encounter`.
Research: `docs/research/2026-10-12-sanctuary.md`,
`docs/dungeons/sanctuary-of-the-swordmaiden.md`. The same rule as Kel Voreth: the
client tables name a boss's spells and their casts, cooldowns, telegraphs and
coefficients; the guides ([W] wildstaronline-archive, [RL] Reloaded patch notes) give
the rotation and phases; **the cadence, first casts, health, geometry and the way a
mechanic is built are ours.** Every phase, ability and spawn carries its own
`provenance` and `basis`.

- **Boss health: the creature formula, no health override** (normal at level 40:
  Shallaos 527,747, Ondu 1,097,747, Skash 582,747, Rayna 536,907, Selene 468,037,
  minibosses 248,873-458,083; veteran 771,519, 2,776,409, 1,836,409, 1,516,409,
  999,659, minibosses 517,704-1,043,204). Basis: derived from the final build's
  tables (the corrected formula, #229/#230). Jabbithole's Drop 5 veteran pages
  (Ravager 916 k, Ondu 2.43 M, Rayna 1.33 M) are an older era; Rayna's two Molten
  Waves at "about 900k and 520k" [W] fit her final-build 1.52 M. Until 2026-10-12
  the tuning held guesses (veteran 0.6-1.6 M, normal 15% of it). Where: the
  `tuning` of each encounter; `tools/research/sanctuary.py`. Status: derived.
- **Normal damage scale 0.08 on bosses, minibosses and trash.** Basis: GitHub #169,
  as in Stormtalon's Lair and Kel Voreth (the client's CreatureLevel x Group Prime
  damage kills a level-appropriate group in seconds); trash gets it too (Kel Voreth
  left trash untuned). Status: guess, until #169 has a root fix.
- **Soft enrage after 15 minutes (normal) / 10 (veteran): +50% over the tuned
  damage (0.12 / 1.5 as an absolute scale).** Basis: guess (no guide names an
  enrage here; the soft one keeps no fight endless). Where: `enrage` of each
  boss, the `damage_scale` action of `EncounterSpec`. Status: guess.
- **Medals by points: bronze 7400, silver 9600, gold 12000.** Basis: derived
  points (bosses 5 x 400, 18 optionals x 300, timer bonus 2200 for 60 minutes,
  eight challenges x 300; 1506 Deathless has no points); the thresholds are the
  launch rule in points (guess; [W]): bronze = every boss and optional, silver =
  bronze + the timer bonus, gold = silver + the eight challenges with points. The
  eight challenges (2400) outweigh the timer bonus (2200), so a late clear with
  every challenge is silver. Not built: 1503 (the Totem of Flame spell is unknown),
  5346 (Kill Enemies, 2000), 628 and 5180 (no points). Status: designed.
- **The flow is the launch layout: Shallaos, then the three wings in any order,
  the relics, the Spiritual Revival, Selene.** Basis: [W]; [RL] left one wing out
  of a run (not built, GitHub issue). The four relics (Blood from Shallaos, Body
  from Ondu, Spirit from Skash, Mind from Rayna) drop where their boss falls and are
  collected by activating them; three are needed (derived, objective 481 count 3),
  so one is spare. The holder takes three activations (482). Which relic goes
  with which wing is a guess (open question 3 of the dungeon doc). Status: designed.
- **Teleporter pads (71112 Skash, 71113 Ondu, 71114 Rayna) appear 6 m from a wing
  boss's relic and take the player to WL32019 in the hub.** Basis: [RL] (a
  teleporter spawns next to the Echo after each wing boss); the creatures and the
  hub anchor are derived, the wing-to-pad mapping and the direction are guesses.
- **Spiritual Revival: four waves, one every 50 s, each with a totem that
  charges when the next begins; a wave still alive when its totem finishes hurts
  the Echo by 8% of her health per enemy (she cannot die, she is left with 1);
  each cleared wave buffs the group (Prowess, Luck, Benevolence, Tenacity); with
  four totems charged and wave 4 down the ritual ends and Selene arrives.**
  Basis: waves and buffs [W] and derived (Spell4 54578..54583 / 81636..81639);
  the 50 s, the damage, the no-death rule and that normal uses the smaller
  81636..81639 rows (veteran 54578..) are guesses. The spawn places are the unassigned
  anchors WL22786..22789. Challenge 2212 is lost by any damage to the Echo.
- **Shallaos: the shrine phases (75/50/25%) last 31 s; Sonic Barrier at 2 s, three
  Reverberation waves from the shrines at 7, 14, 21 s, an Echo at 25 s; an Echo
  not interrupted detonates every chime with Dissonant Chord 2.7 s later.**
  Basis: spells derived, the sequence [W]; the times and the shrine places
  (WL32398..32410) are guesses. Chimes roam a ring of 16 m around the arena,
  Resonance has a 6 s cooldown per chime, and 25 stacks lose challenge 2383.
- **Ondu's root phases at 66% and 33%: Creeping Blight (25 s) roots every player
  but one random one (the "Radiating" player with Blight Shield 42656); six Blight
  Bombs walk in from WL34247, one every 4 s, and explode on the first player within
  3 m or when they reach him.** Basis: spells derived, the phase [W]; the bomb
  behaviour, the count and the entrance are ours. Veteran totems stand at three
  anchors by the pedestals; killing a totem stops its ability.
- **Rayna's Molten Waves at 64%, 37% (and 30% veteran): she is immune, casts the
  32 s wave; the geysers then take everyone to 10% health (a script, the spell's
  own damage is small); then three wall variants of 20 s each (four on the
  veteran finale) sweep.** Basis: spells derived, "unavoidable, about 10%" and
  the walls [W]; the percentages stand for "900k / 520k" of a guessed pool, the
  order of the variants is a guess, the safe-spot markers (80442..80446) are not
  cast. Lava pools: one player on normal, three on veteran (reference).
- **Selene's phases: Ripple (100), Shadow Meld at 80 and 40 (30 s, immune, dark),
  the Effigy phase after each (28 s, uninterruptible Ripple, two Effigies on normal,
  three on veteran), Shade Prison from 55, Blackout from 20.** Basis: the five
  phases [W], [RL]; the thresholds, durations and her interrupt armor (2 / 3) are
  guesses. In the dark two light zones (6 m, moving every 10 s; one in the Blackout
  phase) are safe and a player outside loses 2% of their health every 2 s (the
  Creeping Shadows spell has no damage of its own); the Blackout is cast around
  her (ring 8-160 m: the safe zone is next to her) instead of around a light.
- **Skash: the rotation Wrath, Heartseeker, Swarm, Siphon repeats every 80 s
  (8, 22, 42, 62 s); eggs hatch a Gaze of the Moldwood after 12 s; the veteran
  Corrupting Revolver is used below 30% every 40 s.** Basis: the rotation [W]; the
  times, four Swarmlings, three eggs and the Revolver's use are guesses. His
  prisoner (52539) stands at WL32477 while he is engaged; challenge 1504 is
  activated by his engagement (its 1200 s limit is the objective's own).
- **Soul Spores (objective 497): activating one destroys the nearest Moldwood
  Gorger within 60 m.** Basis: the objective text (derived); the spells (pick up,
  throw 80450, explosion 80475) are not modelled. Maulers (627) count by their
  kill alone: the decoy splorg is not required (GitHub issue).
- **Kill credit of the cluster objectives (501, 502, 503, 505, 630, 641) names its
  creatures; 505 "Free the Spirits" also counts the Torine sisters (bosses and
  minibosses) and the Revival's holdout copies.** Basis: the cluster target
  groups (types 9 and 11) hold no creature ids we can read; the lists are
  derived from the objective texts and the creature names. Status: designed.
- **A fall from the hub (y below -815 within 140 m of WL32019) loses 2211; a
  "Lights Out!" that ends with no Darkness Effigy killed or interrupted loses
  2387; the first pulse of Plague Splatter (42424 / 63324) hitting loses 2385, a
  Heartseeker hit (42149 / 42151) 2386, a Molten Wave hit 2384.** Basis: the
  challenge texts (derived); the way each is detected is ours. Status: designed.
- **Entrance and exit.** Entrance portal 52411 in Wilderrun (derived, NF world
  capture); the exit portal 41148 stands next to Selene's spot WL22128 (guess);
  the start is 60 units south of the Approach's anchor (guess, as in the first
  research pass). The Torine Route Door (39856) is not spawned: its place is unknown.
- **Approach, wing and hub trash placement: clusters on the line from the start
  to Shallaos and rings in each objective's area.** Basis: guess; the counts are
  derived (each optional objective's count is reachable).

## Protogames Academy (dungeon, Level 1 and 2)

Data and scripts: `protogames-academy.json` (written by `tools/research/protogames_academy.py`),
`public_event_dungeons.json` (event 667), `Scripts.ProtogamesAcademy` and
`Scripts.ProtogamesAcademy.*`, `Script.Encounter`. Research:
`docs/research/2026-10-12-protogames-academy.md`, `docs/dungeons/protogames-academy.md`. The rule
is the one of the other dungeons: the client tables name a boss's spells ("e4342 - Invulnotron - ...",
"e4496 - Gromka - ...", "e4495 - Iruki - ...", "e4497 - Seek-N-Slaughter - ...", "e4498 - Icebox Mk. 2 -
...", "e4499 - Super-Invulnotron - ...", "e4346 - Room 3 - ..."), their casts, telegraphs and interrupt
armor; the wsguides walkthrough ([WG], unfinished after boss 4) and the patch notes give the mechanics;
archived Jabbithole creature pages give every boss's health; **the cadence, first casts, geometry and the
way a mechanic is built are ours.** Every phase, ability and spawn carries its own label and basis. Sources: [WG] https://wsguides.wordpress.com/eine-seite/dungeon-guides/protogames-academy-level-10/; [P0303], [P0929], [P0330] the patch notes of 2015-03-03, 2015-09-29 and 2016-03-30 (`wildstar.fandom.com/wiki/Patch_MM/DD/YYYY`).

- **Boss health (normal): 49,350 / 65,690 / 65,690 / 105,000 / 105,000 / 110,000 / 130,690.** Basis:
  reference (archived Jabbithole creature pages, snapshot 2015-04-17, level 10 Group Prime; the walkthrough's
  "110k" for Wrathbone is a copy of the Super-Invulnotron line). Where: `tuning` of each encounter. Status:
  reference.
- **Veteran health is 8 times normal.** Basis: guess (no veteran figure was found; the same ratio as Stormtalon's
  Lair on the same archive, 135,345 at level 20 and 1,115,109 at level 50). Status: guess, to tune.
- **Normal damage scale 0.08.** Basis: GitHub #169 (the client's CreatureLevel x Group Prime damage kills a
  level-appropriate group within seconds); veteran untuned. Hazard units that stand for a boss's attack carry the
  same scale (`hazard.damage_scale`). Status: designed.
- **Kit health: Fire Totem 40,000 (invulnerable), Bomb-O-Tron 5,000, Frost Machine 40,000, Melee Mech 3,500,
  Botherbot 6,000, Energized Generator 12,000, Flameling 2,500; veteran 8 to 12 times.** Basis: guess (no figure
  found; sized so that a group kills the bomb inside its 20 s fuse). Where: `trash` of the data. Status: guess.
- **Shield and Destroy (Invulnotron, Gromka, Iruki): the shield makes the boss untouchable, 3 / 3 / 2 points of
  interrupt armor open for the cast, the interrupt that gets through cancels the cast (the Moment of
  Opportunity of the data).** Basis: derived (Shielded 76103 / 76202 / 76301: interrupt armor 3 / 3 / 2 and
  damage taken 0; MoO 76107 10 s, 76204 and 76303 5 s) and reference ([WG], [P0330]: 4 interrupts since 2016-03-30).
  The shield is a script flag, not the table's aura (the script cannot take an aura off a creature). Where:
  `Scripts.ProtogamesAcademy.Cycle`. Status: designed.
- **A completed Shield and Destroy hurts every player by 60% (Invulnotron), 70% (Gromka, Iruki) of their health the first
  time and kills the second time; the boss casts again 5 s (Iruki 6 s) later.** Basis: guess ([WG]: "wipes the
  group"; [P0330]: Invulnotron "will give players more than one chance before eliminating them"). Where:
  `extra.cycle.fail_share`. Status: guess.
- **Invulnotron: the first cast 4 s after the pull and 4 s after a phase begins; a cycle per quarter of health
  (100, 75, 50, 25%) with the knockdown, tether, subdue and basic variants in that order.** Basis: reference for the order
  and effects ([WG]), guess for the thresholds. Status: guess.
- **The tether (76110) is put on every player when the second cast begins and released 4 s later; the disarm
  (76112) when the third begins, released after 5 s.** Basis: reference ([WG]: "at the beginning of the second
  cast ... pushed back and tethered", then disarmed); the client's "destroy your tether" and "collect your weapon"
  actions are not modelled, so the length is a guess. Where: `extra.cycle.variants`. Status: guess.
- **Gromka: three stages at 100, 66 and 33% (totems; waves from the opposite end; both), each with a Shield and Destroy;
  she dashes at 120 m/s between the two Teleport anchors (a creature cannot use the Teleport effect); the totems
  are aimed at a random player every 6 s (14 s in the last stage, standing for "no longer rotate"), as a burst of
  four Flamethrowers 0.8 s apart; the Flame Waves are two units that start 40 m to either side of the room's axis
  and walk to the mirror point in 10 s, casting the field every 0.5 s.** Basis: reference for the stages ([WG],
  [P0303], [P0929]), derived for the anchors and spells, guess for the rest (the width of the room is in no table).
  Where: `Scripts.ProtogamesAcademy.Gromka`, `.FlameWave`. Status: guess.
- **Iruki: a Shield and Destroy per phase (100, 75, 50, 25%), then 4 s after the interrupt Annihilate: a Donut Anchor
  38 m away (a different direction each phase) casts the ring telegraph (19, 16, 13, 10 s: the four donut casts) around a
  10 m bubble; whoever is outside it when the cast ends loses all health; Meteor Fire is held back meanwhile.**
  Basis: derived (the donut spells, the ring 10-135 m, the generator 68957 / anchor 67690), reference ([WG]:
  "wiping everyone outside the bubble", "just follow the line from boss to safe bubble"), guess (distance, directions, 25%
  steps). Where: `Scripts.ProtogamesAcademy.Iruki`. Status: guess.
- **Meteor Fire: a unit on every player casts the 6 m circle (5 s cast; the retail circle follows the player for the first
  fill).** Basis: derived (76268-76278), guess (cadence 20 s; no following telegraph in the client). Status: guess.
- **Seek-N-Slaughter: interrupt armor 2 only while Barrage is cast (8.2 s, veteran 5.4 s); Bomb-O-Tron explodes after its
  own 20 s Explosion cast unless killed.** Basis: reference ([WG]: "interrupt armor 2", "only interruptable during
  Barrage"), derived (Explosion 76342). Status: designed.
- **Icebox Mk. 2: interrupt armor 2 throughout, a Frost Machine at the pull (a second below 50%), Melee Mech probes
  (two per wave) that detonate after 25 s; the machine re-aims every 14 s instead of spinning.** Basis: derived (spells,
  creatures), reference (the objective texts and challenges 4518, 4934), guess (everything else; [WG] has no text for him).
  Status: guess.
- **Super-Invulnotron: shielded from the first wave; each wave brings an Energized Generator and three Botherbots; destroying the
  generator shatters the shield (the Moment of Opportunity 77002 for 10 s); the next wave 14 s later.** Basis: derived (the
  spells 77001, 77002, 77139, 78985, the "3 Bots" waves), guess (how they fit together: no source describes the fight). Where:
  `Scripts.ProtogamesAcademy.SuperInvulnotron`, `.Generator`. Status: guess.
- **Wrathbone: transitions at 66% (Elemental Swarm, 33 s) and 33% (Meteor Storm, 30 s; veteran Elemental Storm), untouchable
  while they last, he runs to where he spawned; the swarm (6 Flamelings, veteran 10) ends with the last Flameling and the
  survivors detonate; the last phase at 12% is Inevitable Destruction (an 18 s cast, a bomb on every player, Growing Weary
  after).** Basis: derived (the spells and creatures), reference ([P0929]: the leap to the middle after each transition),
  guess (thresholds, counts, bombs). Where: `Scripts.ProtogamesAcademy.Wrathbone`, `.Flameling`. Status: guess.
- **Ground and Pound: interrupt armor 2 (veteran 5) only during the channel (30 s, veteran 15 s).** Basis: derived (Spell4
  81837 "Ground and Pound IA"). Status: designed.
- **Magma Shards: eight units at 4 m/s outward for 6 s, a 2 m circle every 1.5 s (the retail units moved along eight angles
  for 10 s).** Basis: derived (77004-77031), guess (speed, length). Where: `Scripts.ProtogamesAcademy.Shrapnel`. Status: guess.
- **The gauntlet: seven bosses one at a time; 20 s after a boss falls the group is put at the next assessment's gather volume
  (Gromka's room, the first room again for Iruki, the Seminar, the Review Zone) and the boss appears 6 s later; bosses 5 and
  6 follow 20 s after the one before without a transfer.** Basis: derived (the gather volumes WL48843, 48842, 48846, 48850 of
  objectives 4493, 4492, 4491, 4345), guess (the teleporters of objectives 4500 / 4501 are not captured, the times are ours).
  Where: `Scripts.ProtogamesAcademy`, `routes.transfers`. Status: designed.
- **Medals by points: bronze 4000 (every boss), silver 6500 (+ the 23-minute bonus 4960), gold 10000 (+ Immortal, no deaths).**
  Basis: derived points (bosses 500 + 500 + 750 + 500 + 500 + 750 + 500, Immortal 3500, timer bonus 2500, the veteran-only
  challenges 500 each); the thresholds are guess (the launch rule of Skullcano). Where: `public_event_dungeons.json`. Status:
  designed (to tune with the medal window).
- **The seven veteran-only challenges (4930-4936) are failed at the start on normal; on veteran the four whose mechanics are not
  built (4930-4933) are, so that no points are given for them.** Basis: designed (the event holds a challenge unless a script
  fails it). Status: designed.
- **Challenge failures: a death (4436, 5156); a completed Shield and Destroy (4437); a player hit by Flamethrower or Flame Wave
  (4438), Meteor Fire (4439), Magma Rock or Magma Shard (4487), a Bomb-O-Tron explosion (4517), the Frost Machine (4518), a
  Botherbot (4519); more than six Melee Mechs at once (4934).** Basis: derived (the challenge texts name the spells); 4437 stands
  for "incapacitated longer than 5 s" because the tether and the disarm are timed by the script. Status: designed.

## Ultimate Protogames (dungeon, Level 1 and 2)

Data and scripts: `ultimate-protogames.json` (written by `tools/research/ultimate_protogames.py`; `routes.rooms`,
`script` blocks, `trash` kits), `public_event_dungeons.json` (event 594), `Scripts.UltimateProtogames` and
`Scripts.UltimateProtogames.*`, `Script.Encounter`. Research: `docs/research/2026-10-12-ultimate-protogames.md`,
`docs/dungeons/ultimate-protogames.md`. The client tables name every spell ("e2680 - Vending Machine - ...", "Slimy Feast - ...",
"e2675 - Hut-Hut - ...", "e2674 - ...", "e2678 - Sneaky Prison - ...", "e2673 - Crate Destruction - ...", "Squirg - ...",
"e2676 - Tank ...", "e2677 - Super Smash - ...", "[UP] Critter - ..."), its cast, telegraph and interrupt armor, and every
objective (text, count, failure time); archived Jabbithole pages give the level 50 health and the ability names. No guide
or walkthrough survives, so **the order, cadence and thresholds of every fight, every wave, and the score are ours.**
Sources: [D4] the Drop 4 patch notes (2015-02-03, the Wayback copy of the forum post), the patch notes of 2015-03-03 and 2015-09-29.

- **Boss health (one difficulty): Hut-Hut 2,400,000; Bev-O-Rage 2,538,856; Slimy Feast 2,500,014; Elemental Master
  1,302,657; Warden 830,314; Mondo's Monstrosity 1,369,030; Bubbles 1,430,014; Incinerator 1,000,000; Ruffles 3,420,014;
  red tank 1,563,977; light marauder 62,700.** Basis: reference (archived Jabbithole pages, Drop 4 and 5, level 50, Group;
  fact store). The Gatekeeper's 900,000 and every wave/kit health (70,000 a wave unit, 12,000 a critter, 3,000 a crate,
  4,000 a food unit) are guesses. Where: `tuning`. Status: reference / guess (untuned: Level 3, #250).
- **Damage scale 0.08.** Basis: #169. Status: designed.
- **Soft enrage after 10 minutes (damage scale x3) on every boss.** Basis: guess (no source; the longest optional time of a
  room is Chronophobia's 10 minutes). Where: `enrage`. Status: guess.
- **The run: rooms 2, 4, 6 are Bev-O-Rage, Slimy Feast and Hut-Hut; rooms 1, 3, 5 are three distinct draws from the seven
  built event rooms; Proto-Plunge is not drawn.** Basis: reference for "6 rooms, 1/3/5 random" and "randomly selected event
  rooms" ([D4]), derived for the three boss slots ("Boss 1/2/3 Medal Holder", 4660-4662), reference for Hut-Hut being the
  final boss; the assignment is a guess. Where: `routes.order`, `Scripts.UltimateProtogames.plan/1`. Status: guess.
- **Between rooms: the group is put at the next start 20 s after a boss room is done (6 s after an event room), the room
  begins 6 s later; the turnstile objectives 3271-3275 count the transfers.** Basis: guess (the teleporters are not
  captured; the same as the Academy). Where: `routes.transfer`. Status: guess.
- **A room that fails (the Derby's 180 s, the marauders' 300 s) does not end the run; it gives no points.** Basis: guess.
  Status: guess.
- **A wipe: the group is put back at the room's start 15 s after the last player died.** Basis: reference for the rule
  (2015-03-03: "Players now respawn inside of the starter ring upon a wipe"), guess for 15 s. Where: `@regroup_ms`. Status: guess.
- **Medal points: room 1000, boss room 1500, optional 500, challenge 250; bronze 6500, silver 10000, gold 14000.** Basis:
  guess (every `medalPointValue` of event 594 is 0; [D4]: optionals add bonus points, challenges are point multipliers,
  written here as a flat bonus; the six rooms are 7500). Where: `points` and `thresholds` of event 594, the new `points`
  field of `PublicEvent.Definitions` (`PublicEvent.new/3` gives the objectives these points). Status: guess.
- **Objectives with a failure time are activated only when the script decides them.** Basis: designed (the event's own
  clock wins a TimedWin objective when it runs out, which is the opposite of "defeat him in under five minutes").
  Where: `rule.timed`, `activate_main`. Status: designed.
- **Objectives the rooms do not build are failed when the room begins, so that they give no points.** Basis: designed (the
  same rule as the other dungeons). Where: `kind: "unbuilt"` rules. Status: designed.
- **Interrupt armor casts (`extra.armored`): Carbonated Destruction armor 0, Gastric Rupture armor 0, Devour 1, Burrowed Pursuit 1,
  Shield 0, Pulverize 1, Squirg Onslaught 0; a cast that completes costs everyone 50% (Carbonated Destruction) or 70%
  (Gastric Rupture) of their health.** Basis: derived for the armor ("InterruptArmor=0" in the spells; the others are guesses)
  and the Moments of Opportunity (79329, 72392, 72820, 76675), guess for the punishments. Where: `extra.armored`. Status: guess.
- **Bev-O-Rage: Carbonated Destruction every 60 s (40 s at 25%), three interrupts are the 75 coins of "Make It Rain" (25 each);
  the Anti-Theft shield is not cast; Reboot at 50%.** Basis: guess (the shield is a 75 s cast the script cannot end). Status: guess.
- **Slimy Feast: food every 24 / 18 / 14 s by phase, one in five a bomb, eaten 9 s after it lands unless destroyed, buffs 40 s,
  Gastric Rupture 1.5 s after a bomb.** Basis: guess (the objectives name the rules: 30 s without food, ten in a row, a bomb,
  all three buffs). Where: `extra.food`. Status: guess.
- **Hut-Hut: a charge every 45 s (32 s in the last phase), the absorb shield is 3.5% of his health to break in 35 s
  (Fumble), else he scores and dances 5 s.** Basis: derived (the spells: shield 35 s, Butterfingers, Touchdown Vulnerability
  15 s, Celebration Dance 5 s), guess (the shield's size and the replacement of the football by damage). Where: `extra.charge`. Status: guess.
- **The Elemental Master: eight forms of 22 s (fire, water, air, earth, twice), every form below 20%.** Basis: guess. Status: guess.
- **Bubbles: Pulverize pounds fifteen times, one a second on random players; the Ink Shield at 66% and 33% with four
  squirglings, 40 s at most.** Basis: derived (15 pounds: objective 3200; Pulverize's spells), reference (the Ink Shield exists:
  2015-09-29), guess (the rest). Where: `extra.pounds`, `extra.ink`. Status: guess.
- **Waves: Elemental Hospital five waves, each 6 s after the one before is down; Lost and Found 4 x 20 crates (80, derived), the big
  crate releases Mondo's Monstrosity; Squirgnasium six waves 35 s apart, Bubbles with the fourth; Derby three tanks; Pest Control
  waves every 12 s for 180 s, Ruffles with the seventh; Phineas waves every 9 s, 100 kills in 300 s (a kick is a kill).**
  Basis: derived for the counts and times in the objective rows, guess for the rest. Where: `routes.rooms[].waves`. Status: guess.
- **Fuse creatures (Squirg Bomber 4 s, Explosive Splorg 5 s, special teams 24 s).** Basis: guess. Where: `extra.fuse`. Status: guess.

## Crimelords of Whitevale (adventure, Level 1 and 2)

Data and scripts: `crimelords-of-whitevale.json` (written by `tools/research/crimelords.py` and its modules; `encounters`, `trash`,
`spawns`, `adventure`), `public_event_dungeons.json` (events 146 and the 41 sub-events), `Scripts.CrimelordsOfWhitevale`
(map script), `.Event` (one script per running event), `.Flow` (the rounds as pure functions), `Script.Encounter`. Research:
`docs/research/2026-10-13-crimelords-of-whitevale.md`, `docs/dungeons/crimelords-of-whitevale.md`. The client tables give the 43 events,
their 244 objectives (text, count, failure time, flags), the votes 24, 28-38 and every spell ("... - Whitevale Adventure", "PE<n> - ...");
archived Jabbithole pages give the level 40 and 50 health and the ability lists of every boss and gang creature. No walkthrough with
numbers survives (the one wiki page the research doc cites is not in the Wayback Machine), so **the order inside a fight, the
cadences, the thresholds and the rule that picks the next event are ours.** [WOA] is the research doc's wiki page, [JH] Jabbithole.

- **Boss health: the archived pages (Goonbot 202,720 / 398,260; Cap'n Barugh 257,920 / 422,760; Captain Onghr 339,080 / 507,260;
  Overbot 471,010 / 1,013,314; Haggar 217,000 / 430,500; Bad Cop Skarn 252,462 / 544,869; the Krogg lieutenants 205,600-245,600 /
  403,260-498,680; the contractors 203,500-223,500 / 403,400-419,000; Kozrek 208,500 / 423,000; "Ma" Thrasher 433,800; "Pa" Thrasher
  135,840 / 284,252; the deserters 134,670-140,560 / 284,252-331,852; the Hackerbot 109,620 / 205,000).** Basis: reference (Jabbithole,
  Drop 4 and 5, snapshots 2015-2022, in the basis of every boss; where a page pools several rows the highest figure is the boss's
  own). Tragg has no veteran page: 1.9 times the normal 266,270 (guess; the ratio of the bosses whose both pages exist). Where:
  `tuning`. Status: reference / guess (untuned: Level 3). Issue #230 compares these with the formula.
- **Damage scale 0.08 on normal, veteran untouched.** Basis: #169 (the other dungeons). Status: designed.
- **Cadences: the first cast of an ability 5-14 s after the pull, repeating every 14-30 s, in the order of the archived list.** Basis:
  guess (no source gives a cooldown; the spells' own cast, channel and cooldown are respected: the repeat is never shorter than the
  cast plus 6 s or the spell's cooldown plus 4 s). Where: `abilities[]`. Status: guess.
- **Interrupt armor: Onghr, Barugh, Tragg, Haggar, Skarn 1; Overbot 2; the rest 0.** Basis: guess (Overbot's Short Circuit is a
  Moment of Opportunity spell; no armor count is published). Where: `interrupt_armor`. Status: guess.
- **Phases: Barugh's trooper waves at 75 / 50 / 25% (three troopers, four on veteran); Skarn's K-9 hound at 70 and 35%; Tragg faster
  grenades below 50%; Onghr's mines and (veteran) Ion Blaster below 50%.** Basis: reference for the existence of the waves and of the
  hound ([WOA] "waves of troopers"; Creature2 68153 is part of PE292), guess for the numbers. Where: `phases`. Status: guess.
- **Flash Bang (Spell4 77207) is cast with the rest of Skarn's kit running: the spell row says a 60 s channel, which cannot be how it
  played.** Basis: derived (the row), guess (the reading); Electrocute and Pulse Blast are `while_casting`. Status: guess.
- **Captain Onghr's mine is a unit on a player that casts Detonate (Spell4 41716, 10 s cast, 5 m) and the veteran boarding party is
  two pirates every 45 s.** Basis: reference ("tether mines", "veteran add waves", [WOA]), derived (the spell), guess (cadence,
  count). Status: guess.
- **The Blazing Sword chase and the veteran laser of Cap'n Barugh, the Power Surge shield-break of Overbot, Kozrek's antidote and
  stealth, the gates between the contractors' rooms are not built.** Basis: reference / derived for what they are; filed as
  enhancements. Status: open.
- **A sub-event is a chain of steps: the objectives of a step are active together; when all have succeeded the next step's are
  activated and its creatures arrive. The last step won ends the event.** Basis: designed (the tables give objectives, not their
  order; the order is the texts' and [WOA]'s). Where: `adventure.events`, `Scripts.CrimelordsOfWhitevale.Event`. Status: designed.
- **An objective with the completes-the-event flag (0x10) that is not the last step of its chain does not end the event: the
  definition lists it under `no_complete`.** Basis: designed (the five War in the Streets events 281-285 flag every objective this way, which read literally
  ends them at the first kill; whether retail meant "any one of these" or something else cannot be told from the tables). Where:
  `PublicEvent.completes?/2`, `Definitions` field `no_complete`. Status: designed; the open question is in the client-test issue.
- **Objectives with a count of 0 that are not gathers (type 6) need one credit (`counts` 1).** Basis: designed (the engine
  never succeeds a count-less objective by counting). Status: designed.
- **Which creature credits which objective, and how many are spawned: the objective texts and the creature table's `PE<n>`
  descriptions; the places are the objectives' WorldLocation2 anchors or points on rings around one (districts: three points
  90-110 m from the Null Point).** Basis: derived for the creatures and anchors, guess for the places. Where: `crimelords_events.py`,
  `spawns[]`. Status: guess.
- **Carrying (crates, bikes, bot parts, loot) is not built: activating the thing counts as delivering it.** Basis: designed
  (the carry states are client Spell4 rows with no server rule). Status: designed.
- **Percent objectives (Arson 90) count nine things (a crate or a barrel alight is a ninth).** Basis: designed. Status: designed.
- **Galixio's four lieutenants must die within 360 s of the talk.** Basis: reference (objective 1386's failure time 360000, the
  text "Kill all four Lieutenants"); the timer runs from the step that brings them. Where: `adventure.events.289.deadline_ms`. Status: reference.
- **A sub-event of the same id never repeats (an interlude or a pool event comes once).** Basis: designed. Status: designed.
- **The flow: Retaliation (vote 24, nobody voting: the Redmoon line); six rounds, three of them the chosen gang's vengeance steps and
  three of the other categories, a category at most twice; the vengeance step is forced when the rounds left equal the steps left;
  each round is a "What's Next?" vote (28-33) of a random pair of the categories that are still possible; an alliance asks which gang
  (34-37) and plays that gang's next of three events; Criminal Enterprise and War in the Streets draw an unplayed event; the war variant
  is the chosen gang's.** Basis: reference for the gold route (Redmoon blackmail, Rollers alliance and curfew, a random Criminal
  Enterprise, Rollers gang war, jailbreak, the Void's Fury, clubhouse; [WOA]), derived for the votes and their options
  (PublicEventVote), guess for the rule. Where: `adventure` (`rounds`, `next_votes`, `alliance_votes`), `Flow`. Status: guess.
- **Alliances: Rocktown Rollers 350 -> 298 -> 299, Sons of Ravok 300 -> 301 -> 302, Geargrinders 338 -> 339 -> 340.** Basis: derived from the
  spell names ("Rocktown 2", "Rocktown 3", "Ravok 3", "Geargrinders Loyalty 1-3") and the creatures of each event; the order inside
  a gang follows the loyalty numbers where they exist, guess otherwise. Status: guess.
- **Interludes: Protect Your Reputation (309) after a Criminal Enterprise, Return to the Null Point (313, the curfew) after a Rollers
  alliance, a Hostage Rescue (308, 320 or 321, one location of three) after the fourth round, Defend the Null Point! (151) before the
  finale.** Basis: reference for the curfew after the Rollers ([WOA]; Spell4 53532 "Breaking Curfew" belongs to PE313), guess for the
  others. Where: `adventure.interludes`. Status: guess.
- **A sub-event that fails (a deadline, a failure time) still counts as the round; the group is not asked again.** Basis: designed
  (so that the adventure cannot stall). The finale, if it fails, starts again. Status: designed.
- **Mounting the Hoverbikes (309) is counted at the start; reaching Thermock (269) is being at the anchor.** Basis: designed (no bike
  server rule). Status: designed.
- **The finale of the chosen gang (367 Protostar, 368 Redmoon, 369 Darkspur) after "Return to the Clubhouse"; its onslaught is 1483, its
  boss 1484.** Basis: derived (PE367-369 are "Loose Ends"; Overbot, Cap'n Barugh and Haggar are their bosses), guess for which
  objective is the onslaught. Status: guess.
- **Medals: the three unnamed initial objectives 5225-5227 are bronze (holds unless the adventure is lost), silver (unless an hour
  passes) and gold (unless somebody dies), 1000 points each, thresholds 1000 / 2000 / 3000.** Basis: reference for the criteria (the
  achievements "under 60 minutes" and "no team deaths", category 82; [WOA] "medals combine deaths, completion time and notoriety"),
  guess that these objectives are the medals; notoriety is not built. Where: event 146's `points`, `hold_unless_failed`, `thresholds`.
  Status: guess.
- **The start is the Blood Scions Clubhouse (WorldLocation2 32286); the instance is entered with `!instance enter 1323` or the Sim Core
  51915 in Wilderrun.** Basis: derived (anchor, portal), guess (that the retail run began there). Status: guess.
- **The city's base population: three packs of three of each gang near its scouting anchor, eight citizens at the Null Point.**
  Basis: guess. Status: guess.

## The Hycrest Insurrection (adventure, Level 1 and 2)

Data and scripts: `hycrest-insurrection.json` (written by `tools/research/hycrest_insurrection.py`; `routes.stages`, `routes.votes`,
`routes.branches`, `routes.medals`, `script` blocks, `trash` kits), `public_event_dungeons.json` (events 418-434 and 445),
`Scripts.HycrestInsurrection` (the director), `...Stage` (the stage triggers as data), `...Mine`, `...Crowd`, `Script.Encounter`.
Research: `docs/research/2026-10-13-hycrest-insurrection.md`, `docs/dungeons/hycrest-insurrection.md`. The client tables give every
event, objective (text, count, failure time, anchor, flags: initial and "completes the event", which fix the order of each stage), the five
votes, the creatures tagged with their stage and the encounter spells. The 2014 guides (GameSkinny, Wildstar Life, elijaa.org) give the
branches, the stage contents and the medal times; archived Jabbithole pages give health and abilities. **Which stage 3 follows which
choices outside four pairs, every position, every cadence, the escort and march speeds and the medal rule are ours.**

- **Creature health: the corrected formula, no tuning.** Basis: it equals the archived Jabbithole figure for every creature checked
  (Arsenax 58,900; Rhadman 108,900; Feraakh 61,020; Groo and Twilo Pim 60,383; Field Intelligence Agent 28,076; Suppressionbot Mk. II
  63,569; Ambusher 18,780; Guardbot 17,030; Responsebot 42,883) (reference + derived). The props the stages use have at most 31,380
  health at level 15 (no override of billions). Where: `CreatureProperties`. Status: reference.
- **Damage scale 0.08 on the bosses and the Responsebot (Group Prime and Superior at level 15).** Basis: #169, the same finding as the
  dungeons. Where: `tuning`. Status: designed (untuned: Level 3).
- **Soft enrage after eight minutes (damage scale 0.24, three times the normal) on Arsenax, Rhadman and the Suppressionbot.** Basis:
  guess, no source gives one. Where: `enrage`. Status: guess.
- **Ability cadences of every boss and kit** (first cast and interval in seconds, jitter 1 s; ground telegraphs on random players are
  cast by an invisible caster, `hazard`). Basis: the spell rows give casts, telegraphs and cooldowns (derived); the ability lists are
  archived Jabbithole (reference); cadences are guesses. Where: `script.encounter.abilities`. Status: guess.
- **The branch: stage 3 for the pairs (Farmer's Daughter, Keymaster) = Breach of Protocol, (Science of Revenge, Keymaster) and (Farmer's
  Daughter, Jailbreak) = The Thresher Initiative, (Science of Revenge, Jailbreak) = Midnight Counterstrike; the other five pairs draw one of the
  three.** Basis: reference for the four pairs (GameSkinny, 2014: "some outcomes may be missing"), Elijaa and Wildstar Life call the third task random.
  The vote after stage 3 and the finale after stage 4 follow PublicEventVote 47/48/49 (derived) and GameSkinny. Where:
  `routes.branches`; `Application` env `:hycrest_third` fixes the draw. Status: reference / guess.
- **Nobody votes: the first option wins (the first mission); the intro vote (54) defaults to "Stay Put"; the vote lasts the table's 45 s.**
  Basis: the engine's rule for votes; the default is ours. Where: `ask/3`, `on_add_to_map/2`. Status: guess.
- **Vote 54 "Bypass Intro" belongs to the Hycrest intro (event 418), and is asked of the first player to arrive.** Basis: the tables tie it to no
  event; it follows the Hycrest votes. Where: `Scripts.HycrestInsurrection`. Status: guess.
- **The medal: 5000 points for winning, +2500 if within 30 minutes (silver), +2500 more if within 25 minutes and no wipe (gold); a death costs no points.**
  Basis: reference for the times and the wipe rule (elijaa.org; Wildstar Life gives 30 and 35 minutes; InstancePortal 96's expected time is 30 minutes);
  the carriers are the three hidden Main objectives (5237-5239) of event 419 and the points are ours (every medalPointValue is 0). The clocks start
  when the intro is over. Where: `public_event_dungeons.json` event 419, `routes.medals`. Status: guess.
- **Every stage and regroup event pays the top reward tier to any contribution (thresholds 1 / 1 / 1).** Basis: Wildstar Life, "blue gear at each
  regroup"; our reward tier 3 is the open-world gear roll, not a fixed blue. Where: events 420-434. Status: guess.
- **The rally point after each stage**: where the stage's own last objective names one (Great Escape and Midnight Counterstrike: the barn, Keymaster:
  the tavern, Jailbreak, Raid Warning, The Underground: Arcwulff Farm, Clearance: the Bell Farmhouse) or the nearest (Farmer's Daughter: Arcwulff,
  Science of Revenge: Sinnatus's Barn, Leveling the Field: Bell, Breach and Thresher: Arcwulff). Basis: derived anchors, guess for the assignment.
  Where: `routes.stages[].rally`. Status: guess.
- **Pauses: the first vote 4 s after the adventure begins, the next step 3 s after a regroup, a failed stage starts again after 8 s.** Basis: guess.
  Where: `Scripts.HycrestInsurrection`. Status: guess.
- **A failed stage event (All Aboard's explosives not planted within 180 s) starts again from its beginning.** Basis: guess (retail unknown).
- **Positions: an anchor of the client (WorldLocation2) plus an offset or ring, or the middle of two anchors.** Basis: derived anchors, guess offsets.
  Where: `routes.stages[].triggers[].do[]`. The captured positions of the archived Jabbithole pages (a single map point each) agree with the
  anchors they sit by (the Field Intelligence Agent at WL13106, the ICI agents at the basement, the Vanguards by the church).
- **Counts and sizes: twelve Shield Parts on a ring of 55 m round WL13115 (ten are needed, one carried at a time); six fleeing farmers scanned;
  three wave members per Intelligence Recovery Agent leader; four Guardbots then five then six in All Aboard's waves; three ambushers per family
  on the road and at the barn; seven weapon parts for five; three land mines along the run home.** Basis: guess. Where: stage data.
- **Walkers: the families 3.4 m/s, the freed farmers 3.2 m/s, Lysion 3.6 m/s; each waits while no player is within 30-40 m.** Basis: guess (a
  running player is about 7 m/s). Where: `walk` verbs.
- **The stabilizers: four activations of different units within the objective's own 11 s failure time kill the blimp; the client's rapid-tap minigame is
  not required.** Basis: derived (1758: count 4, failure 11,000 ms), guess for counting it in the script. The jetpack puts the player 24 m above the
  platform's anchor (a push). Status: guess.
- **The Underground: the cellar door sends the group to the tunnel anchor WL13112, the datadisk lies at the end (WL38835), the bunker door brings them back; two
  Falling Rocks (46833) fall on random players every 6 s (+0-1.5 s) within 160 m while they are below; two collapsing mines.** Basis: derived
  anchors (WorldZone 2605-2607 "Sinnatus's Armory"); the rest guess.
- **Leveling the Field's granaries are the silos and the farmhouse of the Raid Warning skiffs.** Basis: the objective text "in the nearby granaries"
  and the zone names; guess.
- **Arsenax Severus (ambush) leaves at 20% health and also dies if killed; his objective counts him gone or down; the end boss does not leave and
  turns hostile after the 21 s speech.** Basis: GameSkinny says "until he leaves" and Wildstar Life "kill"; the table's TimedWin 2177 is 21 s. Status: guess.
- **Major Rhadman's seals (48823, 48844, 48846) are laid by him on random players every 21 s.** Basis: the spells are "Major Rhadmina - T5" rows and the Seal
  creatures exist (derived); that the boss lays them is guess. The citizens' help is 1.5% of his health per citizen incited (guess).
- **The Suppressionbot Mk. II: Suppressionbots and the Forcefield Lever at 66% and 33%; pulling the lever hurts it by 4% and destroys the Suppressionbots.**
  Basis: the spells and units exist (T5 Mercy, derived); their use is guess ("defeat mobs that appear during the fight").
- **Hide in Crowds: within 10 m of a Hycrest Citizen a player has "Hide Players - Hycrest Citizen"; while every living player does, the Watchman, Vanguards,
  Trooper and Enforcer do not notice the group.** Basis: derived (the tooltip, the "Hide in Crowds" tags) and reference (Wildstar Life's tip); the rule
  is guess. Where: `Scripts.HycrestInsurrection.Crowd`.
- **The exit: Creature2 36869 "Exit Simulation" (entity type 14, the Kel Voreth portal display 22237) beside the start and, after the finale, 6 m east of Arcwulff Farm.**
  Basis: derived creature, guess positions and display (as the other dungeons).
- **The medal clocks, deaths and wipes: a wipe is the last living player dying; a death fails the deathless carrier (5239), a wipe the gold carrier (5238).**
  Basis: guess. Where: `on_unit_death/3`.
- **Public event definitions may give an objective a WorldLocation2 (`locations`).** Basis: objective 1962 ("Go into the Basement") has no anchor in the table
  but is a gather objective; the basement (WL38797) is its area (guess). Where: `PublicEvent.new/3`.

## The Malgrave Trail (adventure, Level 1 and 2)

Data and scripts: `malgrave-trail.json` (written by `tools/research/malgrave.py` and its modules; `encounters`, `trash`, `spawns`, `adventure`),
`public_event_dungeons.json` (events 53 and the 33 sub-events), `Scripts.MalgraveTrail` (map script), `.Event` (one script per running event),
`.Caravan` and `.Route` (pure functions), `Scripts.AdventureChain` (the chain of a sub-event, shared with the Crimelords of Whitevale),
`Script.Encounter`. Research: `docs/research/2026-10-13-malgrave-trail.md`, `docs/dungeons/malgrave-trail.md`. The client tables give the 34
events, their 100 objectives, the votes 2 to 23 and 55, every spell ("... - Malgrave Adventure"), and in the creature rows' descriptions the
**setpiece of each creature** ("Water Hole Trail - Explorer 1 to Explorer 2", "Settler 3 to Scientist 4" for the taxis): the Paths' trails of
five stages. Archived Jabbithole pages give the level 45 and 50 health and the ability lists of the bosses and 62 creatures. No numbers for the
caravan survive (the guide page is not in the Wayback Machine, the research doc's summary of it is all there is), so **the destination graph
(which vote follows which destination), every rate of the caravan, the road events' timing and every reward are ours.**
[WOA] is the research doc's wiki page, [WF] the medals page, [RL] the Reloaded patch notes (cached), [JH] Jabbithole.

- **Boss health: the archived pages (Gurk and Murk 1,137,139 / 1,663,332; Elemental Horror 464,517 / 616,528; Blisterbone Dreglord 521,809 /
  764,752; Ob'mar 1,336,090 / 1,663,332; Skywing Stormmother 352,010 / 515,898; Sunfeather Eviscerator 531,161 / 661,240).** Basis: reference
  (Jabbithole, Drop 5, snapshots 2016-2017; where a page pools two rows the higher figure is used: Ob'mar's 1,137,139 to 1,336,090, the Horror's
  veteran 505,314 to 616,528). Where: `tuning`. Status: reference (untuned: Level 3). The fact store agrees for Gurk, the Horror and the Dreglord.
- **One Creature2 row for both difficulties.** Basis: derived (no veteran rows exist for the adventure's bosses and kits; the veteran pages
  are the same creature at level 50). So an encounter binds once and the veteran difference is its `tuning`; veteran-only abilities that
  the veteran page adds are not played. Where: `creature_id: {normal}`. Status: designed (#283).
- **Damage scale 0.08 on normal, veteran untouched.** Basis: #169 (the other dungeons). Status: designed.
- **Cadences: the first cast of an ability 5 to 12 s after the pull, repeating every 14 to 30 s, in the order of the archived list.** Basis:
  guess (no source gives a cooldown; the spells' own cast, channel and cooldown are respected). Where: `abilities[]`. Status: guess.
- **Gurk and Murk: Grund Smash (Gurk) and Reckless Charge (Murk) are cast though the archived page does not list them; when one dies the other
  mourns (Spell4 39529) and is Confused with Rage (39382, vulnerable for 10 s), cast by the map script.** Basis: derived (the spells carry
  "Murk & Gurk - Malgrave Adventures" and "Mourning"), reference ([WOA]: "no special skills other than telegraphs"), guess (which brother
  casts which). Where: `encounters[]`, `adventure.boss_links`. Status: guess.
- **The Elemental Horror splits at 50 percent into itself and three Minor Horrors that fight on their own; Stormcallers answer the
  Stormmother at 60 and 30 percent; the Dreglord's and Ob'mar's second rotations come below half.** Basis: reference ([WOA]: four
  taunt-immune copies whose damage carries over; the carrying over is not built), guess (thresholds and counts). Where: `phases`. Status: guess (#283).
- **Interrupt armor: Gurk, Murk, Ob'mar, the Horror 2; the Dreglord, Stormmother, Eviscerator 1.** Basis: guess (no armor count is published). Status: guess.
- **A sub-event is a chain of steps (the Crimelords of Whitevale's rule, `Scripts.AdventureChain`): the objectives of a step are active
  together, the next step's creatures arrive when it is done, the last step won ends the event, a deadline loses it.** Basis: designed (the
  tables give objectives, not their order; the order is the texts' and [WOA]'s). An objective with the completes-the-event flag that is not
  in the last step does not end the event (`no_complete`: Bonebreaker Village 39, Exodus 175). Status: designed.
- **A TimedWin objective that must be waited for is kept as in the table (Rusty's 240 s twice, Greenleaf's 180 s, Skywing Outpost's 346 s);
  where its timer is the pressure rather than the win (Nelly's executions, 240 s; Skywing Outpost's storm, 346 s) the event's deadline loses
  the event at that time.** Basis: designed (the engine wins a TimedWin at its time). Where: `deadline_ms`. Status: designed.
- **Which units credit which objective: Caravan Members and Braithwait (both rows) for the talk-to steps; the Caravan Members for the survivors;
  the creatures of the setpiece named in the objective text for kills and activations.** Basis: derived (Creature2 descriptions and the
  texts), guess where a row is missing (the Blisterbone Torchers of Sandyhive are Raiders, the Gorgeflies are Desert Drones, the pirates of
  the wrecked ship are the Intro Sequence Runts). Where: `credit`, `counts`. Status: guess.
- **The graph between the destinations.** Each Path has a trail of five stages: Explorer (Granite Lake, Rusty's Scrapyard, Brokenhorn Valley,
  Bonebreaker Village, Sunstorm Village), Settler (Braithwait Ranch, Sunfeather Nesting Grounds, Area 77, Skywing Outpost, Skywing Village),
  Scientist (Greenleaf Ridge, Winged Fury Crest, Sandyhive, Seaview Plateau, Clunk's Scrap-O-Teria), Soldier (Nelly's, Dusthaven, Rumbling
  Fields, Blisterbone Staging Grounds, Uboshwa). The options of the 19 "Choose Your Path" votes join stage n to stage n+1 (or n+2 by the
  teleporter, n+1 by the taxis); the vote that follows each destination is the one whose options are its successors and whose order the
  water hole trails and the texts agree with. The documented easy route is a path (Greenleaf Ridge, Winged Fury Crest, Sandyhive, Seaview
  Plateau, Uboshwa). Basis: derived (votes, setpiece names, taxis), guess (the assignment of vote to destination, hence every edge). Where:
  `adventure.nodes`, `adventure.votes`. Status: guess (#285).
- **A vote nobody casts takes the unvisited option nearest the end; a vote for a destination already visited takes another.** Basis:
  designed (the client's vote default is a choice index; the nearest-to-the-end is the one that keeps the caravan moving). Where:
  `Route.default_choice/3`. Status: designed.
- **Resources: 30 members and 3 kurg; food, water and kurg feed capped at 100 (Settlers raise the cap by 5 each, doubled by Reloaded to 10), 20 of
  each at the start and 2 of each for every one of the 15 supplies loaded in the intro (50 of each); eaten at 2 food, 3 water and 1.5 feed a
  minute for 30 members (half at a camp, in proportion to the members left).** Basis: reference (resources, caps, Settler bonus doubled:
  [WOA], [RL]), guess (every number). Where: `adventure.caravan`. Status: guess (#285).
- **Fatigue 0 to 100: +4 a minute on the road (half while the caravan is halted at an event), twice that while a resource is out, -10 a minute at a camp
  times 1.5 (Reloaded); a member dies every 45 s while food or water is out or fatigue is 100; no kurg feed slows the caravan to 75 percent.**
  Basis: reference ([WOA]: "when they run out fatigue rises and members die"; [RL]: fatigue sped up while camping), derived (Spell4 27679
  Out of Kurg Feed Move Speed Decrease: MoveSpeed 0.75), guess (every rate). Where: `caravan.fatigue`, `death_every_s`. Status: guess.
- **The Paths of the group: each Soldier cuts attack losses by 8 percent (times the Reloaded 1.15), each Scientist every loss by 6 percent, each
  Settler adds 5 (10) to the cap, each Explorer cuts fatigue by 12 percent and adds 3 percent to the speed; never below a quarter of a loss.**
  Basis: reference ([WOA]: the four buffs), guess (sizes). Where: `caravan.paths`. Status: guess (#282).
- **The caravan walks at 5 units a second times 1.1 (Reloaded +10 percent); a leg takes distance over speed.** Basis: reference ([RL]), guess
  (the base speed). Where: `speed_units_per_s`. Status: guess.
- **Camps: offered after a destination's event when fatigue is 40 or more ("Camp Here?" vote 20), at least 60 s, "Break Camp?" (vote 21) offered
  after that and every 90 s; half the camps have a fire (event 239).** Basis: derived (the votes, 50 s), reference ("camp once" on the easy route,
  [WOA]), guess (the numbers). Where: `adventure.camp`. Status: guess.
- **Road events: up to two on a leg, each 45 percent, between a fifth and four fifths of the way; weights 4, 3, 2, 2, 2, 2, 2, 2 for Ambushed!, Chompacabra
  Attack!, Supply Thief!, Lost Caravan Member, Gorgefly Swarm, Flux Outbreak, Hunting and Dropped Supplies; Hunting is three times as likely when food
  is under 30, Dropped Supplies when water is.** Basis: reference (the event page lists them), guess (the rest). Where: `adventure.road`. Status: guess.
- **What an event gives or costs: gathered resources (Braithwait Ranch 25 of hay, water and meat; Greenleaf Ridge 3.5 water a thump; Sunfeather 3 food and 3
  water a take; Rusty's 8 water a collector; the Exodus supplies 2 of each), success rewards (10 to 20 of a resource) and failure costs (a member to three,
  or 10 to 15 of a resource).** Basis: guess (the objective texts say what is gathered, no number is published). Where: `events.<id>.gain / on_success /
  on_failure`. Status: guess (#285).
- **Area 77: finding the thief halves the Protostar ship's price (10 of each, vote 9) against 25 (vote 22); a caravan that cannot pay is offered no ship
  (vote 55). The teleporter at Winged Fury Crest repaired in time is good (vote 12: 20 members to Seaview Plateau), too late rough (vote 13: 25 to Rumbling
  Fields, 15 to Seaview Plateau); members above the cap are left behind.** Basis: derived (the vote texts), guess (what decides which of the votes).
  Where: `Route.vote_after/3`, `votes.<id>.cost / caps`. Status: guess.
- **Ships: the Protostar ship leaves 30 s after the event begins (Reloaded; derived: failure time 30 s); the abandoned ship and the Marauder ship wait
  90 s; everyone near the ship's volume (45 units) goes with the caravan, the rest walk. The teleporter takes 20 s.** Basis: reference ([RL]), derived (the
  volumes), guess (the 90 s, the 45 units, the 20 s). Where: `legs`. Status: guess.
- **The last stops: Uboshwa's Marauder ship takes the caravan to Fort Westwatch; Sunstorm Village, Skywing Village and Clunk's walk there.** Basis: reference
  ([RL]: "directly from Uboshwa to Fort Westwatch"), guess (the walk). Status: guess.
- **Medals: the three unnamed initial objectives of event 53 (5222-5224) are bronze, silver and gold; they hold unless 0, fewer than 20, fewer than 30 members are
  left; 1000 points each against thresholds 1000, 2000, 3000.** Basis: reference ([WF]: bronze 1 settler, silver 20, gold all 30), derived (the objectives'
  flags), guess (that they are the medals; the points). Status: guess.
- **An event nobody can finish is lost after 25 minutes (10 for a road event), and the caravan goes on; no boss has an enrage.** Basis: designed
  (so that a group that has left or a creature that is stuck does not hold the run; no source gives an enrage for any boss of the trail). Where:
  `adventure.event_timeout_ms`, `events.<id>.timeout_ms`. Status: designed.
- **Two Exit Simulation portals (Creature2 36869), beside the start in Thirsty Creek and in Fort Westwatch.** Basis: derived (the exit every adventure
  shares), guess (the places). Where: `entrances`, `spawns`. Status: guess.
- **Caravan Master Braithwait says how the caravan stands at each stop and when a resource runs under 20.** Basis: designed (the client's resource bar, action
  bar 310, is not built; chat is the way the group learns). Status: designed.
- **Not built (filed): Path-gated actions, carrying, virtual items (#282); mechanics beyond the ability lists (#283); the Abandoned Mine, stills,
  hellfire flowers, veteran food, the resource bar, the rookie challenge (5187), achievements, a walking caravan (#284).** Status: open.

## The Siege of Tempest Refuge (adventure, Level 1 and 2)

Data and scripts: `siege-of-tempest-refuge.json` (written by `tools/research/siege.py` and its modules; `encounters`, `trash`, `spawns`, `adventure`),
`public_event_dungeons.json` (events 173, 174, the 20 divisions 57-76, 78, 83, 84, 90, 91 and 204), `Scripts.SiegeOfTempestRefuge` (map script),
`.Event` (one script per running division, on `Scripts.AdventureChain`), `.Troops`, `.Morale` and `.Defence` (pure functions), `.Training` (the level-up
spells), `Script.Encounter` and `HycrestInsurrection.Mine` (mines and traps). Research: `docs/research/2026-10-13-siege-of-tempest-refuge.md`,
`docs/dungeons/siege-of-tempest-refuge.md`. The client tables give the 28 events with their objectives, the 26 bosses and 40 other creatures with their
descriptions, and every spell ("... - Galeras Adventure"). Archived Jabbithole pages (115 fetched for this work into `$XDG_DATA_HOME/bezgelor/re/ground-truth-cache`,
never committed; `tools/research/siege_jh.py` keeps the facts and the citation) give the level 30 and 50 health and the ability lists. [ML] is the
mmorpg-life guide, [GS] GameSkinny, [JH] Jabbithole. **Where the flags are, how big a wave is, how the troopers fight and every number of the defence
are ours: no source publishes them (the doc's open questions 1 to 3).**

- **The side is the first player's faction: an Exile group is attacked by the Dominion (events 173, divisions 57-66, debriefing 90, bridge 83), a
  Dominion group by the Exile (174, 67-76, 91, 84).** Basis: derived (the texts of objectives 564 / 565 "Defeat waves of Dominion / Exile attackers"
  and of the divisions' "Kill Dominion Rocket Troopers"; the table's `parentPublicEventId` is the other way round and the texts win). Where:
  `adventure.sides`. Status: derived.
- **Five rounds, five of the side's ten divisions at random, none twice.** Basis: reference ([ML]: five of ten per run; objective 564 counts 5). Where:
  `adventure.rounds`, `pick_rounds/2`. Status: reference.
- **A division is four waves and a boss in the order of the objective ids: Exterminate waves and the two 30 s "Avoid" windows (artillery barrage, land
  mines), then the objective of the division's boss; the objectives 4468-4471 (added after launch) come with the first wave; "Survive Waves of
  Enemies" (count 4) counts the four waves.** Basis: derived (ids, counts, texts, failure times), designed (the order of the steps: ids ascend with the
  texts' order in every division). Where: `adventure.events`, `AdventureChain`. Status: designed.
- **Wave sizes: six Rocket Troopers, Riflemen, Specialists or Shocktroopers, four Saboteurs or Snipers, one Assault Tank with two Enforcers, one Hellfire
  Tank with two Riflemen, one Bunker Buster with two Bomb Guardians (credited: "the Bunker Buster and its Bomb Guardians"); a wave comes down the three
  lanes in turn, deterministic per event and step; the boss through the middle lane; a Bunker Buster down the north or south lane.** Basis: reference
  ([ML], [GS]: the middle lane for the boss, the unit types), guess (every size and the lane order). Where: `SIZES`, `ESCORT`, `lane_pattern` in
  `siege_events.py`. Status: guess (#297).
- **Lanes, flags and places.** The three entrances are the three groups of three WorldLocation2 anchors in "Western Siege" (4122: 38160-38162,
  38163-38165, 38166-38168), the fallback's two the groups in "Eastern Siege" (4127: 38233-38235, 38236-38238); the generator is 16199; the
  second generator is QuestDirectionEntry 3691 (48744, r 8, in Skywatch); the flags are 32 m from the generator toward each entrance; the troopers
  stand on the five anchors beside the generator (44031-44035; at Skywatch 44036-44040); the start is Kit Brinny's place (49783); the bridge is 15788. The
  names North, Mid and South follow the order of the anchors in z. Basis: derived (the anchors, their zones, the generators), guess (that the groups
  are entrances and what the five anchors are; the flags). Where: `adventure.places`. Status: guess (#297).
- **The attackers are spawned with faction 170 (Dominion) or 171 (Exile), hostile to the defenders' players (Faction2Relationship: 170 hostile to 167
  Exile players, 171 to 166); the creature rows carry 171 on both sides, which is friendly to the Exile.** Basis: derived (Faction2Relationship 686,
  687, 685, 771). Where: `spawns[].faction1`, `ATTACK_FACTION`. Status: derived.
- **Boss health: the archived pages (Drop 5, 2016): Warbots and Berserkers 422,570 / 933,400; Tanks 271,050 / 1,191,950; Esper bosses 371,600 /
  751,920; Elementalists 397,610 / 823,200; Stalkers 388,780 / 895,000; Engineers 400,460 / 925,430; Spellslingers 423,800 / 851,070; Sonic bosses
  244,400 / 764,500; the A-team members 155,910 to 167,940 / 516,020 to 531,800.** The Exile bosses' own pages pool the two levels (a low and a high
  health) or were archived once; their counterparts' single pages are used (the Warbots, Berserkers and Tanks agree to the digit). The guides' figures
  ([ML]: Vizrek 264k, Aria 153k, Vermilius 250k, Moko 212k, Razios 243k, Decimus 265k) are earlier and lower; they are in the delta as
  disagreements. Basis: reference (Jabbithole), guess (a veteran figure where none exists: none needed). Where: `tuning`. Status: reference (untuned:
  Level 3, #298).
- **Damage scale 0.08 on normal for the bosses, veteran untouched; the trash kits keep their damage.** Basis: #169 (the other dungeons). Status: designed.
- **Trash health: the archived pages' figures at both difficulties (Rocket Trooper 62,320 / 85,980; Rifleman 29,072 / 67,730; Sniper 32,456 / 53,040; Saboteur
  30,676 / 52,306; Specialist 69,780 / 129,300; Shocktrooper 48,940 / 93,490; Enforcer 63,220; Assault and Hellfire Tank 140,860 / 286,180; Bunker Buster 388,230 /
  884,800; Bomb Guardian 29,072 / 67,730; the probes, tunnellers, turrets and bots from their own pages), the Dominion page for both sides.** The formula
  gives these rows far less (a Dominion Enforcer 11,015 against 63,220: the ground-truth reconciliation lists them), so `tuning` states the retail figure.
  The Exile pages pool the two levels or were archived once; the Dominion pages hold the same figures one level each. Basis: reference (Jabbithole, Drop 5).
  Where: `trash[].script.encounter.tuning`. Status: reference (untuned: Level 3, #298).
- **Cadences: the first cast of an ability 5 to 12 s after the pull, repeating every 14 to 30 s, in the order of the archived list; interrupt armor 2 for
  the Warbots, 1 for the Esper, Berserker, Stalker, Engineer, Spellslinger and Sonic bosses, none for the Elementalists, Tanks and the A-team.** Basis:
  guess (no source gives a cooldown or an armor count; the spells' own cast, channel and cooldown are respected). Where: `abilities[]`. Status: guess.
- **Abilities the archived lists lack and the client's spell rows give: the Warbot's Exterminate (a 5.75 s tracking laser, the "VFX Proxy" row is the cast)
  and Missile Swarm; the Esper's Face in the Crowd (three projections, Creature2 22288 / 22289, a tenth of her health) and Shadow Quake; the Elementalist's
  Flame Shield and Living Fireball; the Stalker's Shadow Blink, Shadow Mine (a mine that blasts after 6 s) and, veteran, shadow traps; the Engineer's
  Construct Turret, Overcharge (the cast only: the boost is not applied, #296) and the Uplink bots; the Tank's Assault Probes (veteran); the Sonic
  boss's Sound Tunnel and Sound Blast (veteran); the Medic's medpacks.** Basis: derived (Spell4 rows and their descriptions, Creature2 rows), guess
  (that the boss uses it, counts and cadences). Where: `encounters[]`. Status: guess (#296).
- **The A-team: when one falls, the others get Enraged In Memoriam (Spell4 52873, damage x1.25).** Basis: derived (the spell), guess (that it is the
  reaction to a death). Where: `adventure.ateam`, the map script's `boss_down`. Status: guess.
- **The attackers' behaviour (`adventure.behaviour`, `combat`): infantry march to the flag of their lane and stop at their weapon's range (24 m
  rifles and rockets, 34 m snipers, 3 m melee); tanks do too and then shell the generator (0.45 percent a tick Assault, 0.40 Hellfire); infantry hit
  the generator at 0.05 to 0.06 percent a tick when no defender is in reach; bosses 0.8; damage a second 220 to 300 for infantry, 420 to 520 tanks, 1100
  bosses, 520 minibosses, times 1.5 on veteran; a tick is 2 s; they walk at 5.5 m/s (saboteurs 15 percent faster); a Bunker Buster takes 75 s from
  its entrance; an attacker that stopped is sent on again after 6 s.** Basis: reference ([ML]: tanks rush the generator, saboteurs plant bombs, Busters
  destroy the generator on arrival), guess (every number). Where: `siege.py` `behaviours()`. Status: guess (#297, #298).
- **A Bunker Buster within 12 m of the generator destroys it; a Saboteur within 14 m plants one bomb (Creature2 22105, whose Time Bomb 29218 is a 10 s
  cast) that costs 6 percent when it goes off and nothing when a player activates it first; a Saboteur within 24 m of a turret disables it for 30 s
  (Sabotaged! 44807).** Basis: reference ([ML]), derived (the spells and their times), guess (the ranges and the 6 percent). Where: `saboteur`,
  `combat`. Status: guess.
- **Troopers: five Tempest Refuge Grunts (Creature2 30725 / 45995 Exile, 30738 / 45997 Dominion; 9,535 health, the archived page), 300 damage a
  second; the tree is Grunt, Vanguard / Commando / Grenadier, then Engineer or Shock Troop / Sniper or Demolitionist / Pyro or Medic with health
  x1.15 and x1.6 (the spells' property 42) and damage x1.5 to 3.0; reach 6 m melee, 22 to 44 m ranged; a Medic heals the others 8 percent a tick.**
  Basis: derived (the tree and the spells 34372-34395), reference ([ML]: the classes), guess (damage, reach, the multipliers other than health).
  Where: `adventure.troops`. Status: guess (#297).
- **Troopers are commanded by activating them and sent to a flag (a Rally Point, Creature2 30713 / 30714) by activating the flag; the flag alone sends the
  next one; five deployed completes Position Your Troops. In the regroup a trooper's activation levels it up along the default path (Vanguard then
  Engineer, Commando then Sniper, Grenadier then Pyro), or the training spell the player casts (34332-34342) chooses; the dead are replaced by Grunts and
  every survivor is healed.** Basis: derived (objectives 685, 1515, 173; the spells), guess (the interaction: how the client delivers a command is not
  known). Where: `Scripts.SiegeOfTempestRefuge`. Status: guess (#297).
- **Turrets: two Defense Turrets (Creature2 30746 Exile, 21633 Dominion) at each flag, 520 damage a tick to the nearest attacker within 42 m.** Basis:
  derived (the creatures, Turret Blast 29412), guess (the numbers and the places). Where: `adventure.turrets`, `combat`. Status: guess.
- **Generator integrity: 100 points (objective 1701 / 1702); gold lost at 90 percent or less (veteran 95), silver lost when the first generator falls,
  bronze for completion; the second generator at Skywatch starts at 100 and its fall loses the adventure.** Basis: reference ([ML], [GS]: 90, 1 and
  completion; the forum thread: veteran 95, unconfirmed), guess (the second generator's rules, that gold is lost for good at the first drop under the
  threshold: nothing repairs). Where: `adventure.generator`. Status: reference / guess.
- **Medals: the three unnamed initial objectives 5231-5233 (174: 5234-5236) are bronze, silver and gold; each holds unless failed; 1000 points each,
  thresholds 1000 / 2000 / 3000.** Basis: derived (flags 0x2000205, no text), guess (that they are the medals, as the other adventures'). Where:
  `public_event_dungeons.json` events 173 and 174. Status: guess.
- **"Avoid the Artillery Barrage": two Artillery Strikes (Spell4 29023, circle r10) on random players every 1.8 s for the 30 s window; "Avoid Land Mines":
  two Land Mines (Creature2 21736, Detonate 72802) near random players every 3 s, eight at most. A timed window with a table count of 0 gets 1 so that
  a script (the GM's skip) can end it early.** Basis: derived (the spells, the 30 s), guess (rates; whether being hit fails the objective, which is not
  built). Where: `adventure.hazards`, `counts`. Status: guess.
- **Morale starts at 100, drains 0.04 a second (Exhausted after about 42 minutes) and 4 points a death; Weary, Haggard and Exhausted at 60, 30 and 0 with the
  effects of the difficulty (Spell4 53269-53271 normal, 53261-53263 veteran).** Basis: reference ([ML]: thresholds and effects), derived (the spells),
  guess (drain and cost). Where: `adventure.morale`. Status: guess.
- **A player back on their feet after a death gets Combat Fatigue (Spell4 44992-44994: Stun 8 / 16 / 24 s by the number of deaths) and Second Wind
  (63704, 63706, 63707); "no resurrection during boss fights" is not enforced.** Basis: reference ([ML]), derived (the spells), guess (the
  application: the client's rez limiter is not known). Where: `adventure.fatigue`. Status: guess (#296).
- **The finale: "Fall back to the Generator" (20 s) with one Artillery Strike every 2 s, "Hold out against the Assault" (25 s) with three every 1.2 s, two attack
  ships overhead (Creature2 22163 / 21495); nothing is lost by standing elsewhere.** Basis: derived (the objectives and times), reference ([ML], [GS]: an
  airstrike), guess (rates, no penalty). Where: `adventure.finale`. Status: guess.
- **The debriefing is a chain: talk to Kit Brinny (Lieutenant Feraakh), report to the commander at the generator, listen for 34 s.** Basis: derived
  (objectives 1513 / 216 / 2203 and 1514 / 217 / 2202; the 34 s completes the event), guess (the order). Where: `adventure.debrief`. Status: guess.
- **If the generator falls the group crosses the bridge (83 / 84, all members in the volume, with a barrage), the troopers keep their classes, the
  interrupted division starts again at Skywatch against the same waves from the east; bronze at best.** Basis: reference ([ML]: Skywatch, bronze),
  derived (events 83 / 84, the second generator's anchor), guess (the restart and the waves from the east). Where: `crossed/2`. Status: guess (#297).
- **Expected completion 35 minutes.** Basis: guess (no guide gives a time). Where: `expected_completion_minutes`. Status: guess.
## War of the Wilds (adventure, Level 1 and 2)

Data and scripts: `war-of-the-wilds.json` (written by `tools/research/wotw.py` and its modules; `encounters`, `units` (the champions), `trash`, `spawns`, `adventure`),
`public_event_dungeons.json` (events 158, 165, 170, 171, 175, 176), `Scripts.WarOfTheWilds` (map script), `.Event` (the intro), `.Boss`, `.Champion`, `.Spells`, `.Control`,
`.Army`, `.Strategy` (pure functions), `Scripts.AdventureChain` (the intro's chain, shared), `Script.Encounter`. Research: `docs/research/2026-10-13-war-of-the-wilds.md`,
`docs/dungeons/war-of-the-wilds.md`. The client tables give the six events and 43 objectives, every creature (control points, totems, huts, shrines, units, champions, bosses)
and spell, the Prerequisite rows behind the Chieftain's Dark Energy, and **the client's own HUD addon** (`UI/AdventureNorthernWilds`: an army level, two totem counts, three
upgrade lines for each side, kills against deaths). Archived Jabbithole pages give the health and ability lists of the bosses, the Chieftain, the Giant Totems, 20 champions
and the units. [AW] is the archive wiki, [TTH] Ten Ton Hammer's guide, [OC] OwnedCore's veteran guide with the 2014-06-17 notes, [JH] Jabbithole. **Where the 13 control points are,
how big an army is, what raises the level and how the sides fight are ours.**

- **The state is the HUD's: an army level 0 to 10, two totem counts, three shrine lines with an upgrade 0 to 2 for each side, kills and deaths.** Basis: derived (the addon's
  events NWADV_UpdateLevel / UpdateProgress / SkeechBases / MoodieBases / MeleeShrine / MagicShrine / HunterShrine / KillDeathRatio, LuaEvent.tbl 64-72 and 87). Where:
  `adventure.lua`, `Scripts.WarOfTheWilds.hud/3`. Status: derived.
- **The Chieftain's Dark Energy is scaled 1, 0.95, 0.8, 0.65, 0.5, 0.35 for the army levels 0, 1-2, 3-4, 5-6, 7-8, 9-10 (on top of the 0.08 damage scale of normal, veteran 1.0).**
  Basis: derived (Spell4 31711's seven damage effects gated by prerequisites 29760-29766, whose leaves 29728-29747 are one pair per level; the Queen's 70999 has the
  same steps in pairs), [AW]/[TTH] ("each totem you get decreases the damage the Shaman does"). Where: `control.dark_energy`, `Control.dark_energy/2`. Status: derived (that the
  counter is the level and not the count of totems is a reading: the leaves run 1 to 10).
- **What raises the level: 40 points a capture, 0.1 a second for every control point held, 80 for a shrine, 15 for a champion kill, 1 for five Moodies; 100 points a level, ten levels.**
  Basis: guess (the HUD shows a level and a progress; nothing says how it grows; 13 points held reach level 10 in about 13 minutes of holding). Where: `control.points`.
  Status: guess (#314).
- **The Skeech grow 6 percent in health and damage a level; the Moodies 3 percent a control point held.** Basis: guess ([AW]: "the more totems, the bigger the army"). Where:
  `army.level_bonus`, `unit_dps/3`. Status: guess (#314).
- **The 13 control points are laid along a route between the derived anchors; the first is WorldLocation2 20336 (the intro's retake point), the first seven start neutral (Energy
  Nodes), the last six start Moodie (Moodie Totems); all but the first have a Moodie Guardian and two minions.** Basis: [TTH] (13 totems, the snake from the north, 1-6 with enemies
  beside them), [OC] (the guardians at 4, 5 and 6 are left alone to keep neutral nodes for "Capture 3 Energy Nodes"; "flag 9" is the crossroads), derived (the anchors); the places
  and the split are guesses. Where: `adventure.places.totems`. Status: guess (#313).
- **A control point with a live guard cannot be taken; a Skeech Guardian (the basic minion with the aura 54646) stands at one the group takes.** Basis: [TTH] ("kill the enemies next
  to the totems and secure them"), derived (the Guardian auras 54646 / 54647, the Capture Control Point spell's target prerequisite 17505). Where: `capture/4`. Status: guess.
- **Capture is the creature's own activation (Building Skeech Totem 31568: 3 s cast and 3 s channel; veteran 54657, 9 s cast); the node's creature row is its state (Energy Node 25429
  / 52464, Moodie Totem 26292, Skeech Totem 26291).** Basis: derived (Creature2 spell4IdActivate00 / 01, the disguise spells 54820 / 31775 do the same on the retail server). Status: derived.
- **Squads of 2 spawn every 40 s at each control point a side holds, every 30 s at the base and the lair; the armies are capped at 8 + 2 a point held (34 Skeech, 28 Moodie at most);
  they walk at 5.5 units a second to the front and fight there.** Basis: guess. Where: `army`. Status: guess (#314).
- **The exchange of blows (every 2 s, damage a second 330 / 420 / 560 by tier, ranges 9 to 26, a Queen of 900 at 50 and a Chieftain of 700 at 60, champions 640 at 20; veteran units hit
  and are 2.8 times as strong).** Basis: guess (health is the archived pages' (reference); the creature AI fights players, not creatures, so the fight is scripted, as the Siege's defence).
  Where: `army`, `Army.exchange/2`. Status: guess (#314).
- **Moodies that stand 12 s at a Skeech control point or an open shrine, with no Skeech unit or player within 16 m, take it (a neutral point after 24 s); a Moodie point's guards come back after 90 s if nobody is near.**
  Basis: guess ([AW]: "get some totems and get back some from the Moodies"; [OC]: the enemy champions cap the shrine). Where: `army.recapture`, `army.guard`. Status: guess.
- **The Skeech army marches on the Giant Moodie Totem only when the group holds all 13 points; players can attack it at any time.** Basis: guess ([AW]: "the big army of Skeech
  literally destroys ... the big Totem"; the Shaman one-shots anyone early). Status: guess.
- **Promotions: a hut (Warrior 26704 -> Warrior, Shaman 26706 -> Shaman, Hunter 26705 -> Hunter) turns a basic Skeech soldier near the player into the tier-2 unit for 5 promotion points; a
  second activation, once the line's shrine is held, turns a tier-2 unit of the line into the tier-3 variant picked at the shrine (1: Tribeguard, Frost Shaman, Packmaster; 2: Berserker, Blood
  Shaman, Skug Herder) for 10; tier 2 up to 6 and tier 3 up to 4 units plus one per point held (the second halved).** Basis: derived (the Promote spells 31725-31733 carry RavelSignal -5 and
  -10 on a counter; the huts and the "Upgrade Selector" rows 26110-26115, 26739), guess (the income: 10 to start, +5 a capture, +3 a champion kill; the caps; huts instead of action bars).
  Where: `control.promotion`, `promote/6`. Status: guess (#314, #317).
- **A tier-3 Skeech unit is the tier-2 creature row with its Disguise aura (31674-31679); its normal health is the veteran page's scaled by the basic minion's 19,432 / 55,129.** Basis:
  derived (the disguise spells), reference (veteran pages), guess (the scale). Where: `adventure.units`. Status: guess.
- **The shrines: the spider's (north, WorldLocation2 37997) is the Hunt line (Creature2 26318), the giant's (middle, 37995) Battle (26317), the crystal guardian's (south, 37996) Magic (26319).**
  Basis: derived (the three anchors; TargetGroup 2895 lists the three shrine rows; the zone names), [TTH] (north, middle, south), guess (which line is which). Status: guess (#313).
- **A shrine stands where its boss fell; the group takes it by activating (3 s, Spell4 1817), which sets the line's upgrade to 1, +80 points; activating again toggles to 2; a champion at it for
  12 s with nobody within 21 m takes it (the Moodies' upgrade 1).** Basis: derived (the HUD's 0-2 per side and line), [OC] (an enemy champion capturing the shrine), guess (the toggle for the action
  bar's choice, the timing). Where: `claim_shrine/4`, `shrines_tick/6`. Status: guess (#314).
- **The shrine bosses rotate three abilities, one of which (Devastation, Call of Darkness, Maelstrom) is the interrupt: interrupt armor 1; each has four neutral guards (two Yeti Snowstalkers, two
  Rootbrutes); Call of Darkness brings two adds when it starts and six more when it is cast to the end.** Basis: [AW] (rotation of three, one interrupted; "the more time you let him cast, the
  more adds"), derived (the spells' casts and ten summon effects), guess (armor, guards, the counts). Where: `encounters[]`, `.Boss`. Status: guess (#316).
- **Boss and champion health: the archived pages' (Hoarfrost 255,850 / 1,176,680; Corrupter 242,850 / 1,118,140; Glaciax 264,520 / 1,176,680; Chieftain 115,114 / 331,184; Giant Totems 285,761 /
  825,002; champions about 32,000 to 42,000 / 100,000 to 120,000); damage scale 0.08 on normal, veteran untuned.** Basis: reference (Jabbithole, Drop 4 and 5, 2015-2017; where a veteran page
  pools two rows the high end is the Totem's), #169 / #230. An Exile-named champion whose veteran page was not archived (Adora, Raizar) uses its Dominion-named counterpart's. Status: reference.
- **Five champions: the Warrior and the Medic always, a second healer (the CC Esper or the Healer Spellslinger), two more at random; Dominion-named for an Exile group, Exile-named for a Dominion one.**
  Basis: [AW] ("always Flint or Panzera and at least two that heal, generally the Esper and the Medic"), derived (Faction2Relationship: NPC 170 hostile to Exile players, 171 to Dominion players).
  Where: `champions`, `pick_team/3`. Status: reference / guess (the medic as the always-present healer).
- **Champions roam as a group to an open shrine or the control point they do not hold that is nearest their lair (a neutral one is claimed, a Skeech one taken back), stay where they take something, and come back 60 s after they fall; the Medic heals the weakest champion
  within 30 m for 7 percent of its health every 4 s, the Healer Spellslinger 5 (scripted); interrupt armor 2; every champion casts Request Assistance (Spell4 32069, 5 s, 45 s cooldown) and the others
  run to the pad at 16 units a second.** Basis: [AW] ("every enemy champion can be interrupted, but they have IA"; Request Assistance must be interrupted), derived (the spell), guess (the rest).
  Where: `champions`, `champions_tick/3`, `.Champion`. Status: guess (#315).
- **A champion kill counts for the group when a player killed it or a player is within 45 m of where it fell (a tag); it is +1 on the K:D, +15 points, +3 promotion points.** Basis: reference (the
  2014-06-17 notes: "at least one player tagger, no longer the killing blow", [OC]). Where: `tagged?/3`. Status: reference / guess.
- **The strategy objectives come after 10 captures and after 15 (5 and 10 on veteran), or ten minutes after the last, whichever first; one of seven, never twice, "Capture 3 Energy Nodes" and
  "Capture an Ancient Shrine" only as the first; at most two.** Basis: [AW] (5 and 10 totems, 10 and 15 on normal), [OC] (10 minutes, never repeating, the two only first), the notes of 2014-06-17
  (shortened timing; "Don't Die" succeeds when the Giant Totem falls). Where: `adventure.strategy`, `Strategy`. Status: guess (the two sources cannot both be final).
- **"Kill the targeted champion": one live champion is marked and the commander (Breza or Rakaar, who stay at the Skeech base after the intro) names it; "Kill champions" counts tagged champion kills.**
  Basis: [OC] ("a yellow skull on the minimap" is not built), derived (the objectives). Where: `strategy_setup/3`, `champion_credit/3`. Status: guess.
- **The medals: bronze for completing; silver for champion kills >= the team's deaths + 5, all 13 points held and 1 optional; gold the same with 2; the carriers are objectives 5228-5230 (bronze, silver, gold),
  each worth 1000 points against thresholds 1000 / 2000 / 3000.** Basis: [OC] (exact numbers, posters agree), [AW] words bronze as "5 more player kills than the enemy and more totems than the enemy",
  derived (the three unnamed initial objectives with flags 0x2000205), guess (that they are the medals, in that order). Where: `adventure.medals`, `Strategy.medal_tiers/2`. Status: reference / guess.
- **The intro is the objectives in id order (meet the professor, kill 3 rootbrutes, build, observe, kill 2 Moodies, follow, retake, kill the warrior, meet the commander, the 41 s briefing); the
  professor stands twice (in the cave and outside) and the one in the cave goes when the group has followed.** Basis: derived (the texts, the anchors and flags), guess (the order is the story's
  reading, the counts of the rootbrutes). Where: `adventure.events`. Status: guess.
- **Request Assistance (a player): a pad at their feet, "Assist Your Ally!" for 25 s, answered by Assist Ally (a push beside the caster), cooldown 45 s per player.** Basis: derived (Spell4 31967 /
  31962, event 165, objective 443), guess (the push stands in for the pad's teleport). Where: `request_assist/3`. Status: guess (#317: no action bar).
- **No loot table of its own: the bosses drop their group-boss tier.** Basis: derived (`Loot.Profile`), the Catalog data would settle it (#217). Status: guess.

## The Bay of Betrayal (adventure, Level 1 and 2)

Data and scripts: `bay-of-betrayal.json` (written by `tools/research/bay.py` and its modules; `encounters`, `units` (the twenty acolytes), `trash`, `spawns`, `adventure`),
`public_event_dungeons.json` (events 672-676 and 695), `Scripts.BayOfBetrayal` (map script), `.Event`, `.Calidor`, `.Canimid`, `.Technopathy`, `.Rivals`, `.Corridor` (pure),
`Scripts.AdventureChain` (the five sub-events, shared), `Script.Encounter`. Research: `docs/research/2026-10-13-bay-of-betrayal.md`, `docs/dungeons/bay-of-betrayal.md`. The client
tables give the six events and 36 objectives, every creature and spell of every mechanic, the QuestDirection rows (the geography in order) and the interactables' activation spells;
archived Jabbithole pages give Calidor's, nine acolytes' and the stage creatures' health and ability lists. [DD] is the official Deep Dive, [QT] Queue Times' PTR walkthrough (the rooms
in order, every mechanic), [JH] Jabbithole. **Where each pack stands, how big a wave is, how a charge is held, who the teams are and every medal rule are ours.**

- **The way through the map is the client's anchors in the order of the QuestDirection rows 2376-2381 (the shore and forest, the den, Star-Comm Station and the canimid tunnel, Sublevel
  Theta, the Elder Vault, Security Hub Sigma); the group arrives at WorldLocation2 49003.** Basis: derived (the rows list each objective's waypoints from the target back to the start). What
  stands between the anchors is ours. Where: `adventure.places`, `bay_events.py`. Status: derived / guess (#337).
- **Which room belongs to which sub-event: the first hallway and room are the Trial of Will; the second hallway, the hall and the tunnel the Trial of Cunning; Theta, the vault's security
  room and the race to Sigma the Trial of Endurance, the gauntlet being the Charging Station (695).** Basis: derived (each objective's quest direction), [QT] (the order of the rooms). Status: guess (#337).
- **The intro is ordered kill the attackers (Exterminate 4564, the one initial objective), talk to the Herald (4357), the 30 s speech (4563); three Augmented Darkclaws attack him.** Basis:
  [QT] ("Kill the mob attacking Herald Anku'mar to start up the event, and talk to him to begin after his little spiel"), derived (the flags). Where: `bay_events.e672`. Status: reference / guess (the three).
- **Trial of Will: the race to the cave (the group stands in the mouth, WorldLocation2 49582), the Grand Evocator, his 28 s speech, three waves in the den (6, 9, 11 Setpiece 1 creatures, 3.5 s
  between).** Basis: derived (objectives 4362, 4363, 4672 and 4364 count 3, the quest directions, the Setpiece 1 rows), [QT] ("an AoE heavy room"), guess (the sizes and the pause). Where:
  `adventure.waves`. Status: guess.
- **Technopathy is the stand-in: a player drains an Eldan Pylon or Battery by activating it and waiting 5 s within 18 m (Spell4 76096: a 5 s channel, range 15), is full for 20 s, and the charge runs out over
  60 s (76190); spending is an activation at once (76099 is a 5 s channel, range 45); each end stuns for 2 s (76100 "Overcharged", 76105 "Exhausted") and the charge's aura is 79388.** Basis: derived (the
  rows), [QT] ("your charge will diminish over time if you do not use it"), guess (the activation for the action bar, the instant spend). Where: `adventure.technopathy`, `Technopathy`. Status: guess (#336).
- **A spend lasts as long as the charge would have (up to 80 s), and takes the whole charge.** Basis: [QT] ("a third person will need to re-control the first thumper just before the first person's Charge dies").
  Status: guess.
- **Unstable Node: 3 s after the spend (Spell4 76218's cast), everything in 10 m takes its share: mobs their whole health (a boss 4 percent), players their whole health.** Basis: derived (Unstable
  Explosion 76218: 3 s cast, circle r10), [QT] ("one-shot anybody, including a tank (unless they have a defensive cooldown running); the most effective way to kill mobs"). Status: guess (#336).
- **Inactive Construct: for 25 s it hurts what is hostile within 14 m, 5 percent of a mob's health every 1.5 s (a boss 0.4); Fauna Subjugator: the mobs within 40 m stand still for 12 s;
  Vulnerability Analyzer: for 20 s the mobs in 10 m get Exposed Weakness (77704) every 3 s.** Basis: derived (76253, 76227, 76225 / 77704), [QT] (a patrolling robot, a tether that aggroes, an elongated
  Moment of Opportunity), guess (the numbers). Status: guess (#336).
- **A controlled augmented creature takes the group's side for the charge (at most 30 s) and hurts what is hostile within 12 m, 4 percent every 1.5 s (a boss 0.4).** Basis: derived (Communing on a
  creature is a FactionSet, 79242 / 79433; Expend Target 79098), [DD] ("you can also use it to enforce your own will on creatures augmented with Eldan technology"), [QT] (burning them yielded better
  results), guess (the numbers). Status: guess (#336).
- **Team Alpha stands at Seaspine Point (WorldLocation2 48641) for 45 s once the Trial of Will ends; Team Beta on the balcony (the centre of the six anchors 48608-48613, 37.7 higher than the hall) for 45 s once
  the canimids dig; a team nobody engaged moves on and is still racing.** Basis: derived (objective 4629's 45 s; the balcony's height), [QT] ("run upstairs and kill the second team"), guess (the
  places, that Beta has no objective of its own). Where: `adventure.rivals`. Status: guess (#338).
- **Twenty acolytes in four teams of five (tank, healer, three damage); two are drawn, never the same.** Basis: derived (the Creature2 descriptions name the class and role of each), [QT] (one run had Shan
  Barkheart as Team Alpha's healer and Lia Zalkadec as Team Beta's), guess (the grouping). Where: `bay_kits.ROSTER`, `Rivals.draw/1`. Status: guess (#338).
- **The group's best earlier medal tailors the rivals: tier 1 (none or bronze), 2 (silver), 3 (gold); their health 1.0, 1.15, 1.3; Calidor's Fractured Symmetry uses its tier's rows.** Basis: [DD]
  ("based on the medals achieved here by your group previously, the acolytes racing against you will adjust their difficulty"), derived (the three tiers of Spell4 78263 / 79402 / 79403), guess (the
  percentages, that it is the best of the group). Where: `rivals.tailoring`, `Rivals.tier/1`. Status: guess (#338).
- **Killed teams make Calidor stronger: 10 percent more health and 8 percent more damage for each.** Basis: [QT] ("killing teams gets you more time ... however it makes the final boss stronger"); the
  numbers are ours. Where: `calidor.stronger`. Status: guess.
- **The race: when the gauntlet starts and a team is still racing, "Stop your Competitors" runs its 240 s; the teleporter wins it; the clock losing it loses the adventure.** Basis: derived (4638's
  240 s), [QT] ("you can take the third hallway slower, assuming you've beaten the other two teams, as it is no longer a race against time"). Where: `watched("charge")`. Status: guess.
- **The canimids' battery holds two charges, regains one every 45 s, and floods three random quadrants every 20 s while it holds any (a 4 s warning, 16 s of damage; one quadrant is safe).** Basis:
  derived (the Discharge rows 77785, 77810-77812), [QT] ("the battery will fill up three quadrants ... Once the battery has been drained, this will stop"; "the battery regenerates so slowly"), guess (the
  capacity, the 45 s, the 20 s). Where: `adventure.canimids`. Status: guess.
- **Varmintron and Gopherzoid stop at 12 percent (invulnerable, Susceptible cast); when both are low the group has 10 s to control both (a charge each); one alone for 10 s recuperates; a missed window
  recuperates both (15 s, to 40 percent); both controlled at once dig for 5 s, the objective is done and the tunnel opens.** Basis: [QT] (burn down both simultaneously, then mind-control both
  simultaneously; "you get the group warning that they're able to be controlled"), derived (Susceptible 77378: 10 s, Recuperating 77295: 15 s, Digging Tunnel 77266: 5 s), guess (12, 40). Where:
  `.Canimid`, `adventure.canimids`. Status: guess.
- **Thumpers and red floors: a corridor's strips fall every 3.2 s (a 1 s warning, Spell4 78094 then the Defense Grid strip 77722) until every machine of it is controlled; two thumper sets, three floors.**
  Basis: derived (Defense Grid, Defense Plate and Thumping rows), [QT] (the thumper hallway; the vault's red floors "much the same as the thumper hallway"), guess (the cadence and where). Where:
  `adventure.corridors`, `Corridor`. Status: guess (#336).
- **The security room: three panels (Disable Security 77819, range 3) to open the Charging Station; the receptacle pulls the player to the first panel; the force field goes with the third.** Basis: derived
  (activation spells), [QT] ("tether balls at the top of the room that you use to jump to the first panel"; "go up the hallway and turn off the last panels"). Status: guess.
- **The gauntlet: two Security Sentinels and an Augmented Stalker every 9 s while fewer than seven stand; a Sentinel leaves a Battery Pack; five packs of 20 fill the panel's 100; a player carries up to 5.**
  Basis: derived (objectives 4433 and 4440, the Battery Pack row), [QT] ("a gauntlet ... more come out constantly"), guess (the numbers). Where: `adventure.gauntlet`. Status: guess.
- **Calidor's Point of Division: his interrupt armor is 6 for the 6.25 s cast and infinite otherwise.** Basis: [QT] ("you'll need six interrupts for a specific spell"), derived (the cast).
  Where: `.Calidor`. Status: reference / guess.
- **Fractured Symmetry: six beats over the cast (the cast less 0.75 s, shared), three 16 m strikes in the middle and then two on the sides, 12 m out.** Basis: [QT] ("run towards the side ramps for three
  beats, then back in for three beats"), derived (the strike 16 x 16, the casts), guess (the beat length, the 12 m). Status: guess.
- **Siphoning Power at 75, 50 and 25 percent: the four batteries are made whole and each heals half a percent of his health a second for 20 s, behind a shield of 5 percent of his health (damage is
  refunded until it is gone); a drained battery is gone; the blast at the end takes 90 percent of every player's health with four batteries left, less with fewer.** Basis: [QT] ("send your designated
  folks to drain them ... burn through the shield he gets while he casts"), derived (78141: 20 s cast; the five Terminus Blast rows 79529-79532 and 78230 of coefficients 0.12, 0.25, 0.5, 0.75, 2.0,
  taken as the five states by batteries left), guess (the shares, the thresholds). Where: `calidor.siphon`, `calidor.blast`. Status: guess (#335).
- **The battery places of the arena: the corners of a 40 x 28 box round the midpoint of WorldLocation2 48409 (his start) and 49323 (his Teleport target).** Basis: [QT] ("four batteries around the outside of
  the room"), derived (the two anchors), guess. Status: guess.
- **Overclock (Buffering, Spell4 78675: AssaultRating 1.25) at 25 percent.** Basis: derived (the spell); the threshold is ours. Status: guess.
- **Medals: bronze for completing; silver with a rival team killed and no wipe; gold with both killed and no wipe; the carriers are objectives 5243-5245, each worth 1000 points against thresholds 1000 / 2000 / 3000.**
  Basis: derived (three unnamed initial objectives, flags 0x2000205), [DD] ("gold medalist players can earn very high-end gadgets"); the rules are ours (no source states a threshold). Where: `adventure.medals`,
  `Rivals.lost_medals/2`. Status: guess (#338).
- **No loot table of its own: the bosses drop their group-boss tier.** Basis: derived (`Loot.Profile`), the Catalog data would settle it (#217). Status: guess.
- **The adventure has one difficulty: the same ids, health and tuning at both (the client queues only "Veteran: Bay of Betrayal"); damage is untuned on veteran and uses the usual 0.08 scale on normal.** Basis:
  derived (MatchingGameMap 86; every creature row level 50), #169 / #230. Status: guess.
- **Health: Calidor 1,175,000, the acolytes with a page their page's figure, the stage creatures their page's (veteran, Drop 5); the rest is the creature table's formula.** Basis: reference (Jabbithole,
  Drop 5, 2016-2021), derived. Status: reference.

## Shiphands (Fragment Zero, Infestation, Rage Logic, Space Madness, Deep Space Exploration, The Gauntlet: Level 1; Space Madness 1+; Fragment Zero and Infestation: Level 2)

Data and scripts: `fragment-zero.json`, `infestation.json`, `rage-logic.json`, `space-madness.json`, `deep-space-exploration.json`, `the-gauntlet.json` (written by `tools/research/shiphand_*.py`
from `shiphand_common.py`, `shiphand_kits.py` and `shiphand_jh.py`; `spawns`, `encounters`, `trash`, `shiphand`), `public_event_expeditions.json` (events 95, 213, 214, 390, 446, 447, 680),
`Scripts.Shiphand` (the shared map and event scripts), one two-line module per mission. Research: `docs/research/2026-10-13-shiphands.md`. The client tables give each event's objectives with
their texts, flags, counts, target groups and anchors, every creature (the descriptions name the world and the event) and every spell; archived Jabbithole pages (event pages and 516 NPC pages) give
who is involved, levels, health and the bosses' and many trash creatures' ability lists. **No retail spawn list survives (NexusForever has only the map entrance): where each pack stands,
how the steps are ordered where the tables do not say, every wave size and cadence and every medal rule are ours.**

- **Creatures stand on the client's anchors: an objective's WorldLocation2, or the unreferenced rows near it, in rings of 3 to 12 m; the packs, their sizes and the assignment of an anchor to a pack
  are guesses.** Basis: derived (the anchors), guess (what stands where). Where: `tools/research/shiphand_<mission>.py`, the `spawns` of each document (every spawn has a basis). Status: guess.
- **A shiphand has one public event, run as a sequence: each step's objectives activate when the step before has succeeded; creatures arrive in the phase of the step that needs them
  (`phase_on`).** Basis: the retail events are driven by the server; NF drives them by script. Where: `public_event_expeditions.json`. Status: guess (the order is read from the objective texts, the
  QuestDirection rows, the zone ids and the geography; each definition's basis says how).
- **Fragment Zero's wings in order: the Incubation Complex (Xenobyte: three prototypes, Crewmate Jo), the Biomatics Chamber (Gronyx: Project "Matron", Crewmate Syrus, three panels), the
  Life-Overseer's Creche (Pell: the Life-Overseer, Captain Hugo), then the way back.** Basis: derived (the zone ids 4625, 4627-4631, 4633-4635 in order; objective 4430 names Hugo, the last search), guess
  (that the retail order was fixed). Where: `shiphand_fragment_zero.py`. Status: guess.
- **Infestation: vents and boarding together, the six hull breaches (with the optional rescue), the Lumbering Parasites, the medical supplies, the medical bay, the attack on it, the Cyclopean Parasite.**
  Basis: derived (the anchors run from the Blue Sparrow through the Cargo Dock, Cargo Bay, Medical Hallway to the Medical Bay), guess (the order of the first steps). Status: guess.
- **Infestation's "Defeat the attack on medbay" (4698) is a veteran objective (its target group holds only the veteran Lashing Fiend, Creature2 69871): the normal mission uses a Lashing Terror
  (53820) as the fiend, with the Terror's abilities and low-end health.** Basis: derived (the rows), reference (the Reloaded notes say the veteran holdout boss always spawns). Status: guess.
- **Rage Logic's two events: the map script starts 213 (choose a vehicle) on load; its success starts 214 and takes the group to WorldLocation2 24756; the teleporter takes it to 49650 when 790 succeeds.**
  Basis: derived (the two events, their areas and anchors). Where: `rage-logic.json` `shiphand`. Status: guess. The speeders are not vehicles with weapons (choosing one is activating its unit).
- **Space Madness (Level 1+): the lab's four waves (objective 1662, the last the lab event boss Exact Change 3.0) and the air scrubbers' six (2115: a fire, electric or shadow theme drawn at random when
  they start, the theme's boss in the sixth) come one after the other: a wave 4 s after the one before is dead, each counted when cleared.** Basis: derived (the creature rows "Lab Wave 3 ...", "Lab Event Boss",
  "Fire / Electric / Shadow Wave 2 to 6 BOSS"; the objectives count 4 and 6), reference (the Shiphand Missions page: some have random elements). Wave 1 of each theme and the lab's waves 1 and 2 are
  ours. Where: `space-madness.json` `shiphand.holdouts`. Status: guess.
- **Deep Space Exploration: the ship is shown in three positions (right side up, on end, upside down) and the Steel Serpent; the group is teleported between the four places as the steps begin
  (39183, 39172, 39178, 39512).** Basis: derived (the anchors and the creature descriptions "Vertical Ship", "Upsidedown Ship", the transition spells), guess (the order and the teleports). Status: guess.
- **The Gauntlet: a run is the Proving Ground, the Swarm Pit, the Chamber of Choices, Faction Friction and the Main Event's three rounds (the Goon Squad, Slice and Dice, the Shock King), then the
  Safe Zone; both factions' trios stand in Faction Friction; "Brick" Braggor is an announcer on normal and not built as the veteran final boss.** Basis: derived (the objectives and creatures; the
  retail run chose among more arenas and fights), reference (the 2014-07-31 notes: players are teleported to the start of the gauntlet). Status: guess.
- **Bosses and trash use the ability lists of their archived Jabbithole pages; the casts are ours: in the order the page lists them, the first at 5 s and the next 4.5 s later (trash: 3 s and 3.5 s), each
  repeating every max(cooldown, 4.5 s x count + 6 s) (trash: 3.5 s x count + 4 s), at most 40 s; auto-attacks and proxies are not rotation spells; a ground-targeted spell ("GTAE", a positional AoE) is cast by an
  invisible unit placed on a random player, a circle on the caster ("PBAE") on the boss, the rest at its target.** Basis: reference (the lists), derived (the spells), guess (the cadence). Where:
  `shiphand_kits.py`. Status: guess.
- **Boss health is the archived page's (the high end of its range; the low end when the page pools the veteran row, which the veteran page's value shows); the damage scale of a normal boss is the dungeons'
  0.08; veteran is untuned.** Basis: reference (health), the dungeons' rule (damage; #169, #230). Where: each encounter's `tuning`. Status: reference (health) / guess (scale).
- **The gold medal needs every optional objective the mission builds and its timer (18 to 50 minutes: the retail "within the time remaining for a chance to receive a Gold medal"); the veteran-only
  objectives and those that need vehicles, minigames or hazards the server does not run are not built, so not asked.** Basis: derived (the objectives and their timers), guess (which are built; the
  medal tiers are the expeditions' rule). Where: each definition's `bonus`. Status: guess.
- **A script, talk or activation objective whose table count is 0 completes with one credit (`counts`).** Basis: the client reads a count of 0 as "no count". Where: each definition. Status: designed.
- **Fragment Zero (Level 2): every player who joins gets Fragment Zero Low Gravity (Spell4 77905) and Fragment Zero Space Helmet (78215); the Skeech ambush roots the group for 6 s (76786)
  when the ambush phase begins; a smashed Xenobite egg lets a Hatchling (69134) out which attacks; the surface refills with a pack of three Skeech every 25 s while fewer than twelve of the refill stand,
  until the hordes objective (4416) is done; Captain Hugo runs from the Creche's door over the surface to the ship at 7 m/s, waits when no player is within 45 m, and Escape Skeech meet him at the
  four anchors on the way.** Basis: derived (the spells, their tooltips, the creature rows and descriptions), guess (the numbers and the path). Where: `fragment-zero.json` `shiphand`. Status: guess.
- **Infestation (Level 2): open vents contaminate (Bio Contamination, Spell4 42376) whoever stands within 12 m of one, every 3 s, until all three are closed; the medical bay is attacked by Lashing Horrors and
  Shredders in packs of three every 14 s while fewer than nine of the attackers stand, until the fiend is dead.** Basis: derived (the spells), guess (range, interval, cap, pack). Where: `infestation.json`
  `shiphand`. Status: guess.
- **Shiphands have no lockout and scale with the group by the engine's existing rules.** Basis: reference (the Shiphand Missions wiki page: "repeatable", "scale depending on how many players"). Status: reference.
- **Rewards are the public events' (XP, credits and a gear item by medal tier, `PublicEvent.Rewards`); no shiphand reward table is known.** Basis: none survives. Status: guess (inherited).

## Battlegrounds (Walatiki Temple, Halls of the Bloodsworn)

Rated and unrated battlegrounds in the group finder (`Matching.Pvp`,
`BezgelorWorld.Pvp.*`, `Zone.PvpHooks`, `Scripts.WalatikiTemple`,
`Scripts.HallsOfTheBloodsworn`;
docs/research/2026-10-12-battlegrounds.md). Each entry names its source:
**derived** (a client table or the client's Lua says it), **reference** (the
public record, a 2014 guide) or **guess**. NF means NexusForever.

### Teams and the queue

- **Teams are the two factions: Dominion is Red, Exile is Blue; a GM match puts
  its players on the teams in turn, whatever their faction.** Basis: derived
  from the stolen-mask carrier spells (the thief of the Red totem's mask carries
  "Exile Moodie Mask Carrier" 1490, of the Blue totem's "Dominion..." 1488);
  NF assigns colours at random. Where: `Pvp.Rules.faction_team_for_player/1`,
  `Core.force_match/5`. Status: designed.
- **Members get the temporary faction of their team (Faction2 391 Red, 392
  Blue; mutually Reviled in `Faction2Relationship`) on entering the map, sent
  to everyone with ServerEntityFaction.** Basis: derived; same as NF
  (`Match.MatchEnter`). Where: `Zone.PvpHooks.entered/3`. Status: NF-default.
- **A battleground needs a full team of each faction (10 for Walatiki); after
  the oldest request has waited 3 minutes it starts with at least 5 per side,
  the larger side trimmed (newest requests first) to the smaller.** Basis:
  guess; the retail rule is not on record; a small server needs a way to start.
  Where: `Pvp.Rules.fill_timeout_ms/0` (`:pvp_fill_timeout_ms`), `min_per_side/0`
  (`:pvp_min_per_side`), `Matching.Matcher.try_pvp/4`. Status: to tune.
- **"Don't find others" does nothing in a battleground; there is no group, the
  match's instance belongs to the match (`{:match, id}`) and players keep their
  own groups.** Basis: designed (NF forms a team group). Where:
  `Matching.Manager.make_instance/2`. Status: designed.
- **Rated battlegrounds (match type 5), arenas and warplots are not offered**
  (UnableToQueue). Basis: no ratings or maps yet. Where: `Rules.pvp_built?/1`.
  Status: designed (leftover issue).

### The match

- **Preparation: nobody can hurt anybody (no gate; the players can walk where
  they like). Its length, the match length and the respawn wave come from the
  game type** (Walatiki 90 s, 30 min, 30 s; the Halls 60 s, 10 min, 20 s).
  Basis: derived (`MatchingGameType` `preparationTimeMS`, `matchTimeMS`,
  `matchingRulesData00` of rules WaveRespawn). Where: `Pvp.Rules.prep_ms/1`,
  `match_ms/1`, `wave_ms/1` (config `:pvp_prep_ms`, `:pvp_match_ms`,
  `:pvp_wave_ms` override), `Zone.PvpHooks.hit_allowed?/3`. Status: derived;
  the missing gate is a guess.
- **The match waits 10 s for everyone to arrive before the preparation
  (earlier if all are in).** Basis: NF `PvpMatch.SetState`. Where:
  `Pvp.Rules.entry_wait_ms/0`. Status: NF-default.
- **At the time limit the map script names the winner (more masks wins, equal
  is a draw); if it does not answer within 10 s the match is a draw.** Basis:
  NF always declares a draw at the time limit; a team ahead should win. Where:
  `Scripts.WalatikiTemple.on_pvp_match_state/2`, `Matching.Pvp.tick/3`. Status:
  NF deviation.
- **A side with nobody left in the match loses at once; a side with nobody
  inside for 60 s (all disconnected) forfeits.** Basis: designed; NF has
  neither. Where: `Matching.Pvp.left/5`, `forfeit_check/3`,
  `Pvp.Rules.forfeit_grace_ms/0`. Status: to tune.
- **Deserters: a player who leaves a match under way (Leave button, exit,
  leaving the group) cannot queue for battlegrounds for 15 minutes and is shown
  the time (ServerMatchingPenaltyUpdated). A logout or crash is not desertion
  (the place is kept).** Basis: guess (nothing on record for WildStar; WoW's
  Deserter debuff is the usual shape). Where: `Pvp.Rules.deserter_ms/0`
  (`:pvp_deserter_ms`), `Matching.Pvp.left/5`. Status: to tune.
- **No vote to kick, replacements or surrender in a battleground.** Basis: the
  client's scoreboard Lua shows a Surrender button only for warplots; kicks and
  backfill would unbalance a faction match. Where: `Matching.Match`. Status:
  designed.
- **The result is announced after the scoreboard: the zone ends the map's
  public event (PublicEventEnd), reports the stats, then the finder sends
  MatchPvpFinished and MatchFinished and pays.** Basis: derived from
  `PublicEventStats.lua` (`OnPVPMatchFinished` returns when the scoreboard is
  closed). NF sends the result first. If the zone does not report within 10 s
  the result is announced anyway. Where: `Matching.Pvp.finish/5`, `report/4`,
  `tick/3`. Status: NF deviation.
- **Preparation `TimeElapsed` in PvpStateInitial / PvpStateUpdated is the time
  since the state began.** Basis: guess (NF sends a value derived from its timer
  that reads as the remaining time). Where: `Matching.Pvp.elapsed/2`. Status:
  to tune (client test).

### Deaths and respawn

- **The dead wait for the next wave (every 30 s in Walatiki) and come back at
  their team's start with full health; the client's Death window closes itself
  for wave respawn matches. Anyone still dead when the match ends is revived
  at once.** Basis: derived (`Death.lua` closes the dialog for `WaveRespawn`;
  the interval is the table's); the full health and the start are guesses.
  Where: `Zone.PvpHooks.wave/2`, `Zone.Instance` (`revive/4`). Status: derived,
  guess for health.
- **Assists: the players of the killer's team who damaged the victim in the 10
  seconds before its death.** Basis: guess. Where: `Pvp.Rules.assist_window_ms/0`.
  Status: to tune.
- **The death notice (kill board) goes to the members of the match only; the
  reason is "killed by a player" or "other".** Basis: derived layout
  (ServerMatchingPvpKillNotification); the audience is a guess. Where:
  `Zone.PvpHooks.died/4`. Status: designed.

### Walatiki Temple: capture the mask

- **First to 5 masks wins.** Basis: derived (objectives 775 and 776, "Collect
  Five Moodie Masks", event 217). Where: `Pvp.Rules.mask/0` (`:pvp_mask`).
  Status: derived.
- **Activating a mask or totem is instant on the server (the client plays the 3
  second cast and the 5 unit range; the server allows 5 plus 3 units of drift);
  it is not interrupted by damage.** Basis: derived (Creature2
  `activateSpellCastTime` 3000, range 5; the public record says a telegraph
  interrupts it, not built). Where: `Scripts.WalatikiTemple.on_activate/4`.
  Status: designed (leftover issue).
- **Neutral Moodie Masks: one at a time (the tracker has one neutral icon), the
  first when the gates open, the next 120 s after one is placed, at the four
  WorldLocation2 circles around the centre in turn; a dropped neutral mask goes
  back to a spawn point after 60 s.** Basis: reference ("one of four locations
  around the bridge and bowl", "every couple of minutes"); the return timer and
  one-at-a-time are guesses. Where: `Pvp.Rules.mask/0`, `Pvp.Mask`. Status: to tune.
- **Stealing: an enemy player activates the totem of the other team while its
  mask is at home. A dropped stolen mask goes back to its totem after 30 s; its
  owner's team sends it home at once by activating it; the thief's team can take
  it up again.** Basis: reference (steal at the mask stand; the carrier drops
  the mask on death) and the tracker's events (`FlagRecovered`,
  `FlagStolenDroppedCollected`); the 30 s is a guess. Where: `Pvp.Mask`.
  Status: to tune.
- **A mask can be placed (neutral or stolen) at the team's own totem whether or
  not the team's own mask is at home.** Basis: guess (retail unknown). Where:
  `Pvp.Mask.socket/4`. Status: to tune.
- **A carrier gets the carrier spell (39857 neutral, 1488 or 1490 stolen: Sprint
  and Dash disabled) and loses it on placing, dying, leaving the zone.** Basis:
  derived (`PublicEventObjectiveGatherResource` 6 and 7). The public record also
  says carriers move slower; the spell tables do not show it. Where:
  `Scripts.WalatikiTemple`. Status: derived.
- **Totem and mask positions: the base centres (WorldLocation2 25090 at z=-40 and
  25091 at z=294 for the totems), team starts behind them (7190, 7191); Red
  at the south base, Blue at the north.** Basis: guess (the map is symmetric
  about z=127; the table does not label its WorldLocation2 rows). Where:
  `priv/data/instances/walatiki-temple.json`. Status: guess (client test).
- **Totems and masks are invulnerable, passive and stationary objects.** Basis:
  designed. Where: `Scripts.WalatikiTemple`. Status: designed.
- **Stats: Masks Placed (custom stat 0) and Masks Stolen (custom stat 1) for
  the scoreboard; the kill streak stat is the best streak of the match.** Basis:
  derived (`PublicEventCustomStat` texts); the streak rule is a guess. Where:
  `Zone.PvpHooks`. Status: designed.
- **The map's public event 217 starts when the match is set up, every player of
  the instance joins the team of their temporary faction (391 to team 6, 392 to
  team 7), it pays no public event reward and does not idle out for an hour.**
  Basis: derived teams; the rest designed. Where: `public_event_pvp.json`,
  `Zone.PublicEvents`. Status: designed.

### Halls of the Bloodsworn: Hold the Line

`Pvp.Hold` (pure rules), `Scripts.HallsOfTheBloodsworn`, instance data
`halls-of-the-bloodsworn.json`, events 877 and 876 (`public_event_pvp.json`);
the values are `Pvp.Rules.hold/0` (config `:pvp_hold` overrides each).

- **Which game: the Reloaded Hold the Line (three control points that give
  victory points to the team with more players on them, ejector panels, best of
  three rounds), not the older attack-and-defend (three phases of three
  points; the attackers must take them, the team that does it quickest wins).**
  Basis: derived. The client's own description of the map (text 742596,
  "Occupy the Control Points to gain Victory Points. Activate the Ejector Panels
  to blast your enemies off the Control Point and gain a burst of Victory Points.
  The first team to win two rounds wins the match!"), the objectives 5161-5164 and
  5170-5172 (Center, East, West Control Point; Red and Blue Team Points), the
  creatures 73161 "Control Point" and 73162 "Ejector Panel" and the ejector spells
  84055 and 84056 describe it. The older rules survive only as deprecated
  strings (text 98884, "The blue team must capture 3 control points while the red
  team must defend for 10 minutes") and in unused Lua (`PvP_HTL_TimeToBeat`).
  Where: `Pvp.Hold`. Status: derived (the old version is a leftover issue).
- **Rounds: the first team with two rounds wins; at most three are played; a drawn
  round counts for nobody.** Basis: derived (the description above; the round
  objectives 5173, 5174, 5203 "Rounds 1, 2, 3"). Where: `Pvp.Rules.hold/0`
  (`rounds_to_win`, `max_rounds`). Status: derived.
- **A round is won by the first team to 1000 victory points.** Basis: derived
  (objectives 5170 and 5171, victory pool, count 1000). Level on the same tick: the
  team with more points, then more control points, else the round is drawn. Where:
  `Pvp.Hold.round_leader/1`. Status: derived; the tie-break is a guess.
- **Every control point a team owns gives it 3 victory points a second.** Basis:
  guess (the tables give none): a team holding all three wins a round in about
  111 s, one holding two against one in about 250 s, so a best of three fits the
  game type's 10 minutes. Where: `Rules.hold/0` (`point_rate`). Status: to tune.
- **Owning a point: the team with strictly more living players on it (within 10
  units in the plane and 8 above or below its floor); a tie, or nobody, changes
  nothing; it is decided once a second.** Basis: the rule is derived (text 742164,
  "The team with more people on the Control Point owns it"); the radius, living
  players only, the tie and the one second step are guesses. A point is neutral
  until captured; every round starts with all three neutral. Where:
  `Pvp.Hold.tick/3`, `Scripts.HallsOfTheBloodsworn.presence/3`. Status: guess for
  the details.
- **Time: the first round follows the game type's preparation (60 s, objective
  5157). Between rounds there are 30 s (objectives 5159 and 5175, count 30000):
  10 s in which the winner is shown and nobody can be hurt (a truce), then the
  sides swap and everybody is sent to their start for a 20 s preparation (the
  objectives' `failureTimeMs` 20000); the next round starts after it.** Basis: the
  30 s and the 20 s are derived, the split into 10 s and 20 s is the difference
  (guess). Where: `Rules.hold/0` (`round_end_ms`, `between_prep_ms`). Status:
  derived, guess for the split.
- **The sides swap every round: the first team starts at the north end of the hall
  (Start A) in rounds 1 and 3, at the south end in round 2.** Basis: guess; the
  tables only say "Rounds 1/2/3" and the old rules had the teams swap roles.
  Everybody is sent to the new start (a teleport within the instance: the client
  reloads the map, as for a respawn wave), the dead come back with full health, and
  later respawn waves use the new starts. Where: `Pvp.Hold.side/2`,
  `Zone.PvpHooks.set_start/3`, `regroup/2`. Status: guess (client test).
- **Ejector panels: one next to each point, used by a player with the 3 second
  cast at range 5; the enemy players on the point are thrown just outside it (4
  units beyond its radius, directly away from its centre) and the team gets 20
  victory points for each; the panel is ready 30 s into a round and again 60 s
  after each use, and says so ("The Central Ejector Panel has initialized!"). Using
  one with no enemy on the point gets nothing and uses it up. Any player may use
  any panel.** Basis: the cast and the range are derived (Creature2 73162); the
  spell throws enemies 30 m away from the caster (Spell4 84056, ForcedMove away) but
  the server does not know the hall's walls, so it puts them just off the point;
  the burst per enemy, the two timers and the open use are guesses. Where:
  `Pvp.Hold.fire_panel/5`, `Scripts.HallsOfTheBloodsworn.fire/5`. Status: to tune.
- **At the time limit (the game type's 10 minutes, which also cover the breaks) the
  team with more rounds wins, then the one with more victory points over the whole
  match, else it is a draw.** Basis: guess (NF always declares a draw). Where:
  `Pvp.Hold.expire/1`. Status: NF deviation.
- **Scoreboard and rewards: every player on a point when their team captures it
  gets one "Secondary Control Points Captured" (the event's custom stat 0, the
  `objectives` stat), which pays 10 Prestige like a mask. The kill, death, damage and
  healing columns are the shared ones.** Basis: the stat's name is derived; that it
  counts every capture (the name says "secondary") and the credit to everyone present
  are guesses. Where: `Scripts.HallsOfTheBloodsworn`. Status: to tune.
- **The tracker: LuaEvents `PvP_HTL_PrepPhase` (75, true when a preparation begins,
  false when a round does) and `PVP_BG_HALLS_ROUND_WINNER` (106, the round and the
  winning team 6 or 7, 0 for a draw); the victory points are the counts of objectives
  5170 and 5171, set (not added) and reset every round; a round's winner is the
  owning team of 5173, 5174 or 5203 (status data type 2, the team), which is what
  the tracker's round dots read.** Basis: derived from `MatchTracker.lua` and
  `LuaEvent.tbl`; the meaning of 106's arguments is a guess (the Lua reads the
  objectives instead). Not sent: `PvP_HTL_TimeToBeat` (62; the Lua registers a handler
  it does not define), `PvP_HTL_Respawn` (63; its hint arrow is never set),
  `PvP_HTL_CaptureModifier` (74; only stored) and `PVP_BG_HALLS_R2_WINNER`/`R3_WINNER`
  (107, 108; no handler). Where: `Scripts.HallsOfTheBloodsworn`,
  `PublicEvent.set_count/4`, `set_owner/4`. Status: derived, guess for 106.
- **Chat lines: "The Red Team has won the round!" and "The Red Team has activated
  the Central Ejector Panel!" (the client's texts 744598/9, 750611-21) and "The
  Central Ejector Panel has initialized!" (744600-2) go to everyone in the match as
  system chat.** Basis: guess; the table has the texts and nothing says how retail
  delivered them. Where: `Scripts.HallsOfTheBloodsworn`. Status: designed.
- **Public events 877 (Hold the Line) and 876 (its sub event) start with the
  preparation and take every player of the instance; 877's players join the team of
  their temporary faction; neither pays a public event reward.** Basis: derived
  teams, designed otherwise. Where: `public_event_pvp.json`. Status: designed.
- **Nobody can be hurt between rounds (a truce) and all rounds' objects are
  invulnerable.** Basis: guess. Where: `Zone.PvpHooks.set_truce/2`. Status: designed.
- **Positions: the starts at the two ends of the hall (WorldLocation2 51426 at
  z=1305 and 51431 at z=600, facing the middle), the control points in the middle
  of the hall (the centre on its axis, East and West 79 units either side, the
  offset of WorldLocation2 52751 and 52752), radius 10, the ejector panels 10 units
  from each point.** Basis: guess; the table does not label its WorldLocation2 rows
  (the rows 52751 and 52752 themselves are not symmetric between the two ends, so
  they are not used as they are). Where:
  `priv/data/instances/halls-of-the-bloodsworn.json`. Status: guess (the first thing
  to check in the client).

### Rewards, PvP Power and Defense

- **Reward: Prestige 100 for a win, 60 for a draw, 40 for a loss, plus 2 per
  kill, 1 per assist and 10 per objective (a mask placed, a control point
  captured); experience and credits as a quest
  of difficulty 4 (win) or 3 at the player's level.** Basis: guess; the tables
  name the reward rotation content (38 to 40) but give no figures, and retail
  values are not on record. Prestige is currency 5 (cap 12000 in `CurrencyType`).
  Where: `Pvp.Rules.rewards/1`, `Pvp.Rewards`. Status: to tune.
- **PvP Power (UnitProperty2 48) multiplies damage and healing between players
  of a running match and PvP Defense (49) divides damage: each 1000 rating is
  +10% at level 50 (scaled by 50/level), capped at 50%; healing gets Power only.**
  Basis: guess (the client has no formula; the public record says Power later
  affected healing). Where: `Pvp.Rules.power_factor/3`, `Pvp.Combat`. Status:
  to tune.
- **The reward goes to whoever is in the match at the end; a deserter gets none.**
  Basis: designed. Where: `Matching.Pvp.announce/4`. Status: designed.

### Testing

- **`!matching force <mapId> [fast] [name ...]`: starts a match with the named
  online characters (the caller first); `fast` shortens the preparation to 10 s,
  the match to 10 minutes and the wave to 10 s.** Basis: designed for testing
  with few players. Where: `Matching.Commands`. Status: designed.

## World bosses: Kraggar (Level 3)

`BezgelorWorld.Scripts.Kraggar` and the `kraggar` block of `world-bosses.json`; research doc
`docs/research/2026-10-12-kraggar.md`.

- `Damage scale 0.35 on every hit (properties 141-143 times 0.35, and the raid-wide pulses the script deals)` — the 2026-10-12 20-bot group (level 50, purple gear) killed him in 6:32 with 6 deaths at 0.4; at 1.0 it dies in under 3 minutes, at 0.25 nobody dies; the real client formula matches retail at level 50 (Torrent about 20k), so this stands in for what the bots lack (shields, tiered abilities, defensive cooldowns, call-outs). The 2026-10-15 rerun at 0.4 — with the corrected health formula (+18%, #254) and the bots' 1 m hit radius (93fcd042) — wiped the 20 twice (31 deaths), so the scale came down to 0.35, about the 0.85 health ratio of the old kill with margin; confirmed the same day: 20 bots with 4 joining mid-fight killed him in 456.6 s with 0 deaths and 0 wipes — `world-bosses.json` (`kraggar.script.encounter.tuning`) — guess, to tune in the client
- `Health: the creature formula's 16,781,287 (14,264,587 before the Stamina term of 2026-10-12), no tuning` — 20 bots deal about 40,000 damage a second together; at 14.3 M the kill took 5-7 minutes, at 16.8 M it should take about 18% longer (confirmed by the 2026-10-15 rerun: no kill in 585 s at 0.4); retail health is unpublished — `world-bosses.json` — derived, guess for the target
- `Leash 100 (the generic encounter default is 60)` — a group dodging fields and telegraphs drew him 50-80 m from his spawn and the generic 60 reset him at 12% health; the event area is 44.2 m — `world-bosses.json` — guess
- `Interrupt armor: infinite normally, 3 while an earthquake is cast, 5 while Boulder Collapse is cast` — the client gave these two casts their own Moment of Opportunity spells (83016, 83048), so they are interruptible; the numbers are not published — `Scripts.Kraggar:@quake_armor, @collapse_armor` — guess
- `An interrupted earthquake or Collapse gives his Moment of Opportunity spell (83016 for 5 s, 83048 for 4 s), on top of the combat rules' generic one` — the client's spells name them "MoO - Earthquake" and "MoO - Collapse" — `Scripts.Kraggar.moment/3` — derived
- `An earthquake that completes shakes every player within 30 m once a second for its channel (7, 8, 9 or 10 s), 1.2 x assault power a pulse, armor applied` — the pipeline would hit nobody for a telegraph-less spell cast on himself (#182); coefficient, range and channel are the spell's — `Scripts.Kraggar.quake_pulse/2` — designed delivery, derived values
- `A completed Boulder Collapse hits every player in the zone with Rending Tremor, 3.5 x assault power, armor applied` — the Collapse proxies the spell (range 200) with no telegraph (#182) — `Scripts.Kraggar.completed/3` — designed delivery, derived values
- `Seized Earth: a field of 4 m for 45 s where each Rock Toss lands, ticking 2.0 x assault power every 0.5 s on players inside, armor applied; an invisible creature (26762, "Kraggar Cloud", level 50) casts the spell once for the telegraph and the first hit` — the spell's Damage row has a tick time but the pipeline evaluates telegraphs once (#182); the snare after the first cast is not applied — `Scripts.Kraggar.field_start/2, field_tick/2` — designed delivery, derived values
- `Scripted spawns take a level: a world boss the level in its `creatures` row (Kraggar 50), an add its owner's level, unless the spawn names one` — without a captured Level stat the template placeholder gave a random level 1-50 for tiers above 4 (Kraggar spawned at level 11) — `Script.EncounterSpec.world_boss/3`, `Zone.ScriptHooks.owner_level/2` — designed (bug fix)
- `A world boss's `script.module` runs the fight instead of the generic runner` — as for dungeon encounters — `Script.Registry.boss_binding/2` — designed

## World bosses: Level 2 (Metal Maw, Metal Maw Prime, Scorchwing, Dreamspore)

`BezgelorWorld.Scripts.MetalMaw`, `.MetalMawPrime`, `.Scorchwing`, `.Dreamspore`, `.BossKit` and the four script blocks of
`world-bosses.json` (written by `tools/research/wb_scripts.py`); research doc
`docs/research/2026-10-13-world-bosses-level-2.md`. The spells, cast times, telegraphs, coefficients and creatures are
derived from the client's tables; **cadences and thresholds are guesses** (no guide, post or video description gives
one); what is below is what we chose.

- `Damage scale 0.35 for all four, health untouched (16,781,287; Scorchwing 15,633,211)` — Kraggar is the same creature class (Raid Prime, tier 6; Scorchwing tier 5, level 50); his simulator tuning went from 0.4 (2026-10-12) to 0.35 (2026-10-15 rerun: corrected health formula, bots' 1 m hit radius) and these follow; the official 2015 post says bosses are balanced for 20; these four are not simulated (#278) — `world-bosses.json` (`<slug>.script.encounter.tuning`) — guess, to tune in the client
- `Their adds hit at 0.35 too (drones, pods, guardians, the vegetable)` — so that an add is tuned like the boss's own attack (which went from 0.4 to 0.35 on 2026-10-15) — `Scripts.*:@add_scale` — guess
- `Leash 100 for all four` — as Kraggar's: a group dodging lines and fields draws a boss far from its anchor — `world-bosses.json` — guess
- `Every ability's first cast and repeat (Metal Maw: Thrust Blitz 25/45 s, Foot Stomp 15/40 s, Plasma Beam 30/55 s, Release Drones 45/75 s, Reckless Bombardment 70/100 s; Metal Maw Prime: 25/45, 18/40, 32/55, 40/80, 55/90, 45/100, 75/120 s; Scorchwing: 8/18, 14/35, 24/50, 38/60, 55/100 s; Dreamspore: 10/24, 20/45, 32/40, 40/60, 28/55 s)` — none is published — `world-bosses.json` — guess
- `Metal Maw has one phase and no enrage; Dreamspore and Scorchwing no health phases; Metal Maw Prime has System Upgrade at 60% and 30%` — none is documented — `world-bosses.json` — guess
- `Public event areas are 150 m circles round the boss's WorldLocation2 (radius 1 to 50), and the countdown objective may fail` — the client tables give no area; the cache sits 70 to 90 m from the boss — `public_event_definitions.json` (150, 177, 855, 590) — guess
- `A WorldBoss signal is for one boss of a world: data.boss, else the boss nearest the GM, else the first by slug` — two bosses share Western and Eastern; the GM command carries the position — `Scripts.WorldBoss.mine?/2`, `Script.Commands` — designed
- `The arrival countdown is the type 13 objective with a timer under an hour; activated with a maximum of 1` — Scorchwing's and Dreamspore's have a count of 0 in the table — `Script.EncounterSpec.world_boss/3`, `Scripts.WorldBoss` — designed (bug fix)
- `Zone damage: power x assault power (support power for magic) x the school's damage-dealt multiplier, minus the player's armor, no variance, no crits; a tick is the Spell4Effect's tickTime where the row has one` — the pipeline evaluates a telegraph once; the ground zones of the tables last longer (Kraggar's rule, shared) — `Scripts.BossKit` — designed delivery, derived values
- `A zone's aura (a DoT, a debuff) is cast on a player again at most every 9 s (Plasma Burns), 25 s (Allergic Reaction), 14 s (medicinal spores)` — so that standing in it does not stack the spell — `Scripts.BossKit.tick_zone/3` — designed
- `Metal Maw's burning line lasts 12 s from the end of the 1.5 s cast, ticks every 1.9 s and is cast a second time 3.2 s after the first at a random player` — Laser Move's Fluff (12 s), the beam aura's tick (1900 ms) and the Reloaded note "casts twice in a row" — `Scripts.MetalMaw` — derived durations, guess gaps
- `Foot Stomp's left hand follows the right (the boss is busy for its 2.0 s cast and 3.8 s channel); the grenades come 5.6 s after the right stomp (after the left)` — the order is a guess from the Reloaded note — `Scripts.MetalMaw:after_cast(@stomp_rh)` — guess
- `Release Drones: three Defender Drones left at 1.0 s and three right at 4.8 s into the cast, at the spell's small circles; they live 10 s after the last wave` — the telegraph timings and offsets are the spell's; one timer for all — `Scripts.MetalMaw` — derived, designed (one timer)
- `Reckless Bombardment / Barrage: the boss is invulnerable from the start of the cast until the Crash has landed (3.1 s after the 15.5 s of missiles)` — reference for Metal Maw Prime ("untargetable when he flies up to fire lasers"); the same for Metal Maw from the identical spells — `Scripts.MetalMaw`, `.MetalMawPrime` — reference, designed delivery
- `A barrage missile hurts 1.0 x assault power in 4 m, half a second after its circle` — the missile rows carry no Damage; the Metal Maw's is 1.0 — `Scripts.MetalMawPrime:@missile_hit_power` — guess
- `Tri-Plasma Beam: three lines for 27 s after the casts, 4.0 x assault power a second, a quarter turn every 10 s` — Damage tick 1000 on a 30 s spell; the three forcedmove proxies are 90 degree sweeps; the cadence of the sweeps is ours — `Scripts.MetalMawPrime` — derived values, guess (turning)
- `Genetic Transfiguration: the players it hits get Deconstruction (82984), he gets Reconstruction (82985)` — the rows are named Debuff Proxy and Buff Proxy — `Scripts.MetalMawPrime:on_timer(:transfig)` — guess
- `Discombobulate: players 15 to 70 m away are put 8 m from him at once; 6.0 x assault power tech within 15 m when the 4 s cast has run` — the pull row is a ring 15 to 70 m; the damage row's tick is not documented — `Scripts.MetalMawPrime` — designed delivery
- `Repair Drones repair him 1% of his health every 5 s each, for 120 s; two Destructo Drones for 3 s from the Point Blank beam` — the drones' own spell is not in the tables; the summon durations are the spells' — `Scripts.MetalMawPrime` — guess
- `System Upgrade is cast at 60% and 30% of Metal Maw Prime's health` — the spell (Scale and +50% to property 142) has no stated trigger — `world-bosses.json` — guess
- `Scorchwing: Fixated 120 s, then the egg (Hatching and Molten together) 60 s, repeating; the first egg at 120 s` — the spells chain Hatching (60 s) -> Fixated (120 s) -> Molten (60 s) -> Interrupt -> Hatching; the patch notes of 2014-09-11 name the Hatching and Molten phases — `Scripts.Scorchwing` — derived durations, guess reading
- `The egg: she holds still and casts nothing, stays damageable; one Vulcarrion Shaman and one Blazer; the Shaman tends her 0.5% of her health per 2 s while it lives; four Burning Cinders fields (6 m, 60 s, 3.0 x assault power per 0.75 s) and, 25 s in, four Flickering Flames (4 m, 30 s, 1.8 per 0.75 s), at random places 6 to 30 m from her` — the spells give sizes, durations and coefficients, not the counts, places or the Shaman's effect — `Scripts.Scorchwing` — guess
- `Flaming Path: 3.75 x assault power every 0.5 s for 20 s, from 3.5 s after the cast; Wind Buffet's ring of fire 50 to 75 m for 20 s after its 20 s cast, 1.8 per 0.5 s` — the spells' own numbers; the timing relative to the casts is ours — `Scripts.Scorchwing` — derived values, designed timing
- `Dreamspore: a pod that is killed, or has lived 20 s, releases spores where it stood; half poisonous, half medicinal; six pods in the offsets of the spell's six circles, 2.2 s after the cast` — Release Spores is a Proxy Random Exclusive; what makes a pod release is unknown — `Scripts.Dreamspore` — guess
- `Poisonous spores: a 4 s build-up, then 4.5 x support power every 0.5 s for 11 s in 10 m; medicinal spores: the spell's buff rows as an aura on whoever stands in them` — the spell's rows and the telegraph's times (4000 to 15000 ms) — `Scripts.Dreamspore` — derived values, designed delivery
- `Pollen Cloud: two clouds (a burst of two, 3 s apart), 5 m for 30 s, Allergic Reaction refreshed every 25 s` — the spell's circle, duration and debuff; the count is ours — `world-bosses.json`, `Scripts.Dreamspore` — guess
- `Psychotropic Spores: the vegetable arrives 5 s after the cast, is fixated on the victim for 30 s, dashes at 6 s, swings Carrot Crush at 12 s, which hurts the victim and anyone within 6 m for 5.0 x assault power after its 9.1 s cast` — the telegraph shape of Carrot Crush is unknown to the server (#276) — `Scripts.Dreamspore` — guess

## World bosses: Level 2 (Gargantua, Grendelus, King Honeygrave, Mechathorn; Doomthorn retired)

`BezgelorWorld.Scripts.Gargantua`, `.Grendelus`, `.KingHoneygrave`, `.Mechathorn` and the four script blocks of
`world-bosses.json` (written by `tools/research/wb_scripts.py`, the same generator as the first four); research doc
`docs/research/2026-10-13-world-bosses-level-2b.md`. The spells, cast times, telegraphs, coefficients and creatures are
derived from the client's tables; **cadences and thresholds are guesses** (no guide, post or video description gives
one); the Jabbithole kit lists (Drop 5, before the final tables) and the Gaiscioch strategy lines are the reference.

- `Damage scale 0.35 for all four, health untouched (16,781,287; King Honeygrave 14,264,586)` — the same creature class as Kraggar (Raid Prime, tier 6, level 50); his simulator tuning went from 0.4 (2026-10-12) to 0.35 (2026-10-15 rerun) and these follow; the official 2015 post says bosses are balanced for 20; these four are not simulated (#278) — `world-bosses.json` (`<slug>.script.encounter.tuning`) — guess, to tune in the client
- `Their adds hit at 0.35 too (the bomb, probes, swarms, SubUnits, generators)` — so that an add is tuned like the boss's own attack (which went from 0.4 to 0.35 on 2026-10-15) — `Scripts.*:@add_scale` — guess
- `Leash 100 for all four` — as Kraggar's — `world-bosses.json` — guess
- `Every ability's first cast and repeat (Gargantua: Neutralize 12/20 s, Upheaval 25/35, Forlorn Rage 30/45, Languid Spores 20/50, Contaminated Containment 45/120; Grendelus: Infuse Ground 8/22, Augmentation Bomb 20/45, Summon Probe 30/60, Empower Tower 50/90; King Honeygrave: Stinger Flurry 10/22, Honey Blast 18/40, Stir the Swarm 25/30, Wandering Swarms 35/60, Encircling Swarm 60/75; Mechathorn: Seismic Disturbance 20/50, Asteroid Smash 14/28, Deploy Field Generator 24/45, Reverse Polarity 40/100, Emergency Beacon 55/90)` — none is published — `world-bosses.json` — guess
- `One health phase and no enrage for all four` — none is documented — `world-bosses.json` — guess
- `Public event areas are 150 m circles round the boss's WorldLocation2, and the arrival wait (countdown 5039, 5028, 5006; Mechathorn's plates 2654) may fail` — the client tables give no area — `public_event_definitions.json` (852, 593, 372, 586) — guess
- `A signal that names no boss goes to the world's default boss: Kraggar (Eastern, with Metal Maw Prime and Grendelus), Dreamspore (Western, with Metal Maw and King Honeygrave), Scorchwing (Blighthaven's, with Gargantua)` — keeps the earlier behaviour (the first by slug) now that a world holds three; `world_boss.default_in_world` in the data — `Scripts.WorldBoss.mine?/2`, `Script.EncounterSpec.world_boss/3` — designed
- `Gargantua's bubble: a Containment Vein 30 m from him toward a player, a 23 m circle round it for 30 s, 1.0 x support power (magic) every 2 s and Lethargic on whoever stands in it` — the spells give the 30 s cast, the 23 m circle, the 2 s tick and the 30 m distance (posAoe 30); toward a player is ours — `Scripts.Gargantua` — derived values, designed place
- `The Vein casts Euthanize (27 s); if it lives when the cast ends everyone within 23 m is killed` — the table's Euthanize has a signal and a despawn and no damage; "kill the centre of his bubble" (Gaiscioch) needs a cost for not doing it — `Scripts.Gargantua` — guess
- `Lethargic (no duration in the tables, removed in retail by a dash) wears off 10 s after a player last stood in the bubble` — the server has no dash — `Scripts.Gargantua:@lethargic_ms` — guess
- `Languid Spores: the 10 x 45 m line burns for 30 s from the end of its 3 s cast, 1.0 x support power every second` — the spell's duration, shape and Damage tick — `Scripts.Gargantua` — derived values, designed delivery
- `Isolation: the Isolation Barrier unit stands where the victim was 2 s after the cast, for 7.1 s` — the tracking circle's 2 s and the aura's 7.1 s — `Scripts.Gargantua` — derived
- `Grendelus: Infuse Ground pools last the spell's 180 s, tick 1.0 x assault power a second, at most six at a time (the seventh takes the oldest down)` — the cap is ours — `Scripts.Grendelus:@max_pools` — derived values, designed cap
- `Augmentation Bomb: set down where the player stood after the 1.55 s cast; unstopped, it explodes after the 15 s cast, 4.0 x assault power physical within 30 m; killing it stops it` — the explosion row has no telegraph; "interrupt his bomb immediately" (Gaiscioch) read as stopping it — `Scripts.Grendelus` — guess
- `Four Grendelus Probes for 30 s, each lasering a different player with Scorching Beam` — the spell's four summons, duration and channel — `Scripts.Grendelus` — derived, designed targeting
- `The Empowered Eldan Tower stands 25 m from Grendelus toward a random player; Energy Overload: 5 s of warning, 40 s of the circle and nine arcs, 1.0 x assault power tech a second` — the spell's shapes and times; the tower's place is ours (no capture of Exo-Site N22) — `Scripts.Grendelus` — derived values, guess place
- `King Honeygrave's heal phases at 75, 50 and 25% of his health: invulnerable, three Buzzbing Hives (39458) round him, each mends 0.25% of his health every 2 s, the phase ends with the last hive or after 60 s` — "he goes invulnerable to heal; kill the healing hives" (Gaiscioch); the thresholds, the count, the rate and the 60 s (Blinding Swarm's duration) are ours — `Scripts.KingHoneygrave` — guess
- `Stir the Swarm: three raid-wide pulses of Sting of the Swarm, 3 s apart, 1.0 x support power (magic)` — the Proxy row ticks every 3 s without an end — `Scripts.KingHoneygrave` — derived value, guess count
- `Wandering Swarms: one every 2 s for the 10 s channel, near a random player, 15 s each` — the spell's pulse, channel and summon duration — `Scripts.KingHoneygrave` — derived
- `Mechathorn's pressure plates: six plates on a 25 m ring round the anchor, 2.5 m to count as standing on one; with a player on each the arrival wait is over at once` — objective 2654 (type 5, count 6, "stand on all 6 pressure plates to bypass") and 5015 ("wait for the defense system to reactivate") make them a way to skip the wait; no capture of Farside survives — `world_boss.plates` in `world-bosses.json`, `Scripts.WorldBoss` — guess
- `Field Generators make Compression Fields and Inversion Fields in turn, 15 m for 30 s from 2 s after the cast; the aura is applied when a player enters and removed when he leaves` — the spells' radius, durations and 2 s NpcExecutionDelay; the auras last 30 s in the tables, longer than a player stays; which generator makes which is ours — `Scripts.Mechathorn` — derived values, designed delivery
- `Emergency Beacon: four Protocol SubUnits after the 16 s cast, each casts Explosion on itself 5 s later and is gone 3.3 s after` — the spells give the cast, the summon and Explosion's 3 s; the fuse is ours — `Scripts.Mechathorn` — guess
- `Singularity follows Reverse Polarity 5.5 s after it starts` — Reverse Polarity's cast is 5 s — `Scripts.Mechathorn` — guess gap
- `Doomthorn the Ancient is not a fight: the corpse (Creature2 45570) stands at the captured position and nothing else` — retired by the Reloaded patch; the final client holds the corpse only, no event 591 — creature spawn data — reference, derived

## World bosses: Level 2 (King Plush, Zoetic, Tower-Engineer Renhakul, Sulak the Xenophage)

`BezgelorWorld.Scripts.KingPlush`, `.Zoetic`, `.Renhakul`, `.Sulak` and the four script blocks of `world-bosses.json`
(written by `tools/research/wb_scripts.py`, the same generator as the other eight); research doc
`docs/research/2026-10-13-world-bosses-level-2c.md`. The spells, cast times, telegraphs, coefficients, cooldowns and
creatures are derived from the client's tables; **cadences, thresholds and how the pieces of a kit fit are guesses**
(no guide, post or video description gives one for any of the four; for Sulak and Renhakul no description of the
fight survives at all).

- `Damage scale 0.35 for all four, health untouched (16,781,287 for King Plush and Zoetic, 13,215,140 for Renhakul, 9,659,956 for Sulak)` — the same creature class as Kraggar (Raid Prime, level 50); his simulator tuning went from 0.4 (2026-10-12) to 0.35 (2026-10-15 rerun) and these follow; the official 2015 post says bosses are balanced for 20; these four are not simulated (#278) — `world-bosses.json` (`<slug>.script.encounter.tuning`) — guess, to tune in the client
- `Their adds hit at 0.4 too (Mossy Guardians, Engineered and Amplified Elementals, the crew and the captain)` — so that an add is tuned like the boss's own attack — `Scripts.*:@add_scale` — guess
- `Leash 100, one health phase and no enrage for all four` — as Kraggar's; none is documented — `world-bosses.json` — guess
- `Every ability's first cast and repeat (King Plush: Whirlwind Uppercut 10/20 s, Foul Weather 15/40 s in bursts of three 5 s apart, Windbreak 30/75 s, King Crusher 50/90 s; Zoetic: Flash Flood 20/55 s, Raging Storms 45/100 s, Thunderclap 25/40 s, Conduction 12/30 s, Rampant Growth 27/30 s; Renhakul: Icy Headwinds 15/35 s, Multiple Flash Freeze first at 25 s; Sulak: Triple Leap Stomp 15/40 s, Corruption Eruption 25/50 s, Sustained Life Drain 40/70 s, Call of the Mutated 20/60 s)` — no source gives a cadence — `world-bosses.json` — guess
- `Renhakul's repeats of Multiple Flash Freeze (45 s) and Icy Veins (30 s), and the 9 s of a new elemental` — the spells' own cooldowns (Spell4.spellCoolDown) — `world-bosses.json`, `Scripts.Renhakul` — derived
- `Public event areas are 150 m circles round the boss's WorldLocation2, and the arrival wait (countdown 5036, 5029, 5144, 5257) may fail; Renhakul's countdown is his own five minutes` — the client tables give no area; objective 5144 is 300,000 ms — `public_event_definitions.json` (491, 847, 870, 641), `lifecycle` in `wb_scripts.py` — guess area, derived countdown
- `Renhakul's kill objective (5120) is of type 1 ("Kill ...") rather than 0 ("Defeat ..."): the world boss loader takes either` — the table — `Script.EncounterSpec.world_boss/3` — derived
- `Western holds four bosses (default Dreamspore) and Eastern four (default Kraggar)` — a signal that names no boss keeps going to the first one the earlier batches chose; `data.boss` or a GM's position name another — `world_boss.default_in_world`, `Scripts.WorldBoss.mine?/2` — designed
- `A creature script can opt in to delayed Proxy effects (`delay_proxies` in its script flags); only King Plush does (players' casts always delay them, see "A player's Proxy waits out its delayTime")` — the tables give Windbreak's Proxy to Moment of Opportunity a delay of 15 s; the pipeline cast every Proxy at once, which made the Vulnerable window and the Foul Wind come at the start of the wind; other modules (Scorchwing's Fixated, 120 s) sequence such chains themselves and would be cast twice — `Spell.Caster` (`{:delayed_cast, ms, request}`), `Spell.Unit.from_creature/1`, `Zone.Instance` — designed
- `King Crusher: when its 14 s bar runs out everyone its spell did not hit takes 5.0 x assault power (physical); nobody jumps over it` — "jump before his air attack lands" (Gaiscioch) read as King Crusher; the server cannot tell a jump (#274); the coefficient is ours (every Damage row of his kit reads 1.0) — `Scripts.KingPlush` — guess
- `Windbreak's chain runs on the tables' timeline: the wind at once for 15 s, Vulnerable (82488) and A Foul Wind Blows 15 s later` — Spell4Effects delays 15,000 ms on the Proxy to Moment of Opportunity; cone 60 m, 300 degrees (the 60 degrees behind him are out of it), fart cone behind him — `Spell.Caster` with `delay_proxies` — derived
- `Foul Weather: three strikes five seconds apart, each from a hazard unit under a random player` — Lightning Base ticks every 5000 ms; the count is ours — `world-bosses.json` — derived tick, guess count
- `Zoetic: Thunderclap hits everyone its spell did not for 2.0 x support power (magic) when its 3.5 s bar runs out` — the Damage row has no telegraph; the coefficient is ours — `Scripts.Zoetic` — guess
- `Zoetic: Raging Storms sets a Tornado (59000) down near a random player every 5 s for the 30 s (six), each a 4 m circle of 1.0 x support power a second for 10 s` — Tornado Aura's circle, damage and the 10 s DespawnUnit delay; every 5 s and near a player are ours — `Scripts.Zoetic` — derived values, guess delivery
- `Zoetic: Conduction (a Conductive Basin under the player after the 4 s cast: stun 4 s, burns every second, 10 s) and Rampant Growth (three 5.5 x 15 m strips 120 degrees apart after the 4 s cast, magic damage every 2 s for 10 s)` — the spells' casts, shapes, durations and ticks; that they alternate as the two forms of Nature's Fury (82755 ticks every 5 s and signals) is ours — `Scripts.Zoetic`, `world-bosses.json` — derived values, guess alternation
- `Zoetic: Mossy Guardians, two at 40 s and two more every 120 s, at most four; each casts Natural Might on him once per channel (125 s)` — Natural Might's 6.5 s cast and 120 s channel; the guardians' numbers and times are ours — `Scripts.Zoetic` — guess
- `Renhakul's machine cycle: at 60 s and then every 150 s the Power Crystal (71814) appears 20 m from him and a Glacial Wall (immune) stands for 93 s; an Engineered Elemental forms every 9 s (at most six); after 60 s of charge the elementals are amplified (70584); the crystal's death ends the wall, clears the elementals and opens his Moment of Opportunity (Vulnerable, 15 s)` — the tooltips ("Channeling magic into the Condensation Matrix causing Engineered Elementals to form periodically", "converted into augmented elementals", "Immune to all damage"), the 93 s, 60 s, 9 s and 15 s of the spells and the texts "begins feeding power to the Tower-Engineer's machines!"; the cycle's start, length and the crystal ending the wall are ours — `Scripts.Renhakul` — derived values, guess cycle
- `Icy Veins (8.5 s cast, every 30 s while an elemental lives): when the bar runs out he drains one elemental and heals 4% of his health` — "The Tower-Engineer is healing by draining the life from an elemental!"; the 4% is ours; the table's Transference has no number we can read — `Scripts.Renhakul` — guess
- `Flash Freeze's Ice Sheets: three, under random players, 1.2 s after the cast, 60 s, Ice Encrusted (10 s) on whoever stands in one, at most six` — the spells' circle, delay and duration; the count, the cap and the target choice are ours — `Scripts.Renhakul` — derived values, guess count
- `Sulak's crew: two Xenophage Bursters and two Binders at each Call of the Mutated, at most eight, a Mutant Bloom every 16 s and a Binding every 24 s at a player` — Call of the Mutated's Proxies change the nearby crew's faction and aggro; no capture of the wreck survives, so the module brings them — `Scripts.Sulak` — guess
- `Sulak's Corruption Eruption: a 5 m blast of technology damage under every player 1.5 s after the eruption (a hazard unit on each)` — the 40 m circle (84156) proxies the 5 m, 1.5 s damage row (84157) — `world-bosses.json`, `Scripts.Sulak` — derived values, guess timing
- `The Mutated Ship Captain emerges at 50% of Sulak's health, his crew hits 50% harder while he lives, he rises once, 6 s after he is killed, with half his health` — "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks inflict more damage!"; Mutagenic Resurrection's 6 s cast; the threshold, the 50%, the single rise and the health are ours — `Scripts.Sulak` — guess
- `All four have a fight in the final game's tables: King Plush (10 Spell4 rows), Zoetic (46), Renhakul (25), Sulak (19)` — the Doomthorn check of the previous batch applied to each; nothing is retired — data tests in `king_plush_test.exs`, `zoetic_test.exs`, `renhakul_test.exs`, `sulak_test.exs` — derived

## Genetic Archives (raid, Levels 1-3)

Data and scripts: `genetic-archives.json` (written by
`tools/research/genetic_archives.py`), `public_event_dungeons.json` (event
159), `Scripts.GeneticArchives` and `Scripts.GeneticArchives.*`. Research:
`docs/raids/genetic-archives.md`; build notes:
`docs/research/2026-10-12-genetic-archives.md`. As for the dungeons, the client
tables give the spells, creatures, objectives and anchors; the guides and
RaidCore give phases and the few published timers; **cadences, thresholds the
guides don't give, prop and trash positions and how a mechanic is built are
ours**, labelled in the JSON.

- `Start at WorldLocation2 24083 (-463.5, -93.4, 240.2)` — the lowest id of world 1462 (NexusForever's map_entrance rows point at one of the lowest ids of their world), unreferenced, on the Act 1 spine south of every room — `genetic-archives.json` entrances — guess (client check)
- `Act 1 -> Act 2: the Fetid Miscreation's death brings the Teleporter Unit (59792) at its anchor; a player within 4 m is moved to WorldLocation2 36754 (2793.5, -337.0, 87.2)` — the guides say the Fetid unlocks the second floor; no client table links the acts; the unit has no activate spell, so the trigger is its range — `Scripts.GeneticArchives`, `.Teleporter` — designed
- `The Ohmna seal: Ohmna is invulnerable and passive until the four Malfunctioning minibosses are dead` — reference (the guides); how it is enforced is ours — `Scripts.GeneticArchives` — designed
- `Event 159: sequence Fetid (2433) -> the four Malfunctioning (2388-2391) -> Ohmna (415); every other boss, miniboss, room and challenge a bonus objective; no medal` — the guides' order; raids had no medals — `public_event_dungeons.json` — designed
- `Challenges are held by the map script and advanced when their boss dies unless failed; Immortal fails on any death while its boss is engaged; Phasedancer (2602) and Cut the Red Wire (2603) always hold` — the retail scripts are server side; the phase realm and the destructobots' 5 s are not tracked — `Scripts.GeneticArchives` — designed
- `The raid's one difficulty: tuning under both "normal" and "veteran"` — the game mode dialog offers raids as veteran only — `genetic-archives.json` tuning — designed
- `Boss health = the wiki's x 0.45 (Prototypes 3,825,775 each, Phage Maw 8,258,275, Ohmna 11,025,000), Kuralak x 0.35 (10,150,603: at 13M the simulated raid met her eggs before the kill), X-89 x 0.25 (5,792,504); the Convergence's four bosses 2,500,000 each (see below); minibosses 3,000,000; damage scale 0.1, X-89 0.06, the Convergence's bosses 0.05 (their persistent cones, Piercing Vision and Essence Rot, killed the simulated raid at 0.1)` — the simulated raid deals about 0.4 of a launch raid's damage while the raid's timers (X-89's floor, Kuralak's eggs, the Prototypes' berserk) are retail; at the wiki's health X-89 took ~11.5 minutes and the floor ran out first, at 7,000,000 the raid ran out of floor at ~300 s with 12 % left. Damage 0.08 left the bosses harmless at level 50, 0.15 killed most of the raid in two minutes (#169); X-89's frontal casts follow whoever he last cast at and hit the raid often — `genetic-archives.json` tuning, `tools/research/genetic_archives.py` — designed (simulator)
- `The Phageborn Convergence's four bosses of the week 2,500,000 each (the wiki's 10,000,000 x 0.45 is 4,500,000): killed in 6:13 with no deaths` — at 4,500,000 each the raid did not kill one boss in nine minutes (Equalize and the midphases undo damage, and the Leader's cones killed 16); with the bots stepping out of the cones' channels (Essence Rot 30 s, Piercing Vision 55 s) and the health at 0.556 of that, the council falls — `genetic-archives.json` units (`tools/research/genetic_archives.py` `SIM_TUNED`), `test/encounter_sim/genetic_archives_sim_test.exs` (`SIM_MEMBER_HEALTH`) — designed (simulated, #331)
- `Dreadphage Ohmna 11,025,000 stays untuned: the 20-bot raid did not kill her at 7,000,000, 5,000,000 or 3,000,000` — it left her at 32, 27 (or 14) and 22 % with 8 to 19 deaths: the raid dies of her Body Slams, Torrents and the Maws before the health matters, so the lever is the bots' play of the cores and leeches, not her health (#212) — `genetic-archives.json` tuning — to tune
- `X-89's floor: 61 hexagonal platforms (circumradius 11, 19.05 m apart, four rings) around the encounter anchor` — one platform is Superheated Vapor Dispersion's footprint (47469: 19.05 x 11 square + two 120-degree r11 cones = a hexagon, derived); four rings fill the radius-80 arena (guess) — `GeneticArchives.ExperimentX89.hexes/1` — guess (client check: the real platforms are map props)
- `A player on no standing platform at two floor checks 1 s apart falls (killed); a Strain Bomb carrier doesn't` — the server has no floor geometry, one stride over a gap is allowed — `ExperimentX89` — designed
- `Shattering Shockwave destroys the farthest platform its 85 m x 24 m line touches; Corruption Globule (5 s) the platform under its target; Strain Bomb (10 s, every 4th on the tank) every platform within 30 m of its carrier, 40 % health to players within 50 m, the carrier put back on the nearest platform` — reference mechanics; 30 m is our reading of "about 10 hexes"; 47286 has no telegraph to deliver its damage — `ExperimentX89` — guess / designed
- `X-89 cadences: Shout 30 s, Spew 25 s, Shockwave 12 s, Globule 15 s, Strain Bomb 40 s, Vapor 20 s; Mighty Leap when the tank is more than 30 m away` — no published timers — `genetic-archives.json`, `ExperimentX89` — guess
- `Kuralak: six outer pillars on a 45 m ring; inner pillars cast Tainted Ventilation every 20 s in phase 1; phase 2 at 70 %; interrupt armor 1 while she hides, 0 for DNA Siphon's channel, infinite otherwise` — RaidCore warns at 74 %; outer pillar positions unknown — `GeneticArchives.Kuralak` — guess
- `Kuralak's eggs: Cultivate incubates 1, 2, 4, 8 players (not her two highest threats: an incubated tank left her nobody to fight and she reset in the simulator); each cocoon (100,000 health) casts Putrid Discharge 10 s after it appears, timed 6 s by the script; interrupted or killed: the player is free; completed: the player dies and everyone loses 15 % health; the fifth Cultivate (16) kills the raid` — reference (doubling, 16 = wipe); the cocoon's cast and the delay are ours — `Kuralak`, `PulsatingCocoon` — designed
- `Prototypes: the Commander is the encounter's unit; the other bots are spawned on WorldLocation2 40130, 44680, 44681; each has its own health; at 3 % a bot shuts down and the four die together when all are down` — the wiki's 8,501,722 read as "each" (shared health is open question 6); dying together saves the lockout once — `GeneticArchives.PhagetechPrototypes` — guess / designed
- `Prototypes openers: Gravitational Singularity (150,000 health) on a random player (fails Event Horizon if it lives 15 s); ten Catalyst Nodes 8-20 m around the Fabricator that cast 2.5 s after appearing (Catalytic Combustion 10 % health to everyone for a node nobody stands in); the Augmentor's phase realm not built (ChangePhase)` — reference mechanics, our numbers — `PhagetechPrototypes.Bot`, `CatalystNode` — designed
- `Phage Maw's pull: 3 generators 120 degrees apart at 25 m and 18 batteries on a 40 m ring; walking onto a battery (3 m) picks it up, walking to a generator (6 m) puts it in` — the retail throw is an action-bar spell (ActionBarSet) — `GeneticArchives.PhageMaw`, `PlasmaStorageTank`, `PlasmaShieldGenerator` — designed
- `Phage Maw: bombs 150,000 health; at 104 s each bomb left hurts everyone by 10 % of health; air phase 45 s with a rocket every 3 s; the shield carrier is a healer (else anyone but the tank); Crater kills everyone more than 8.6 m from them` — RaidCore's wave timers (20/49/78/104 s); our damage and pick — `PhageMaw` — designed
- `Convergence: the roster leaves out one of the five by the ISO week; bosses on an 18 m ring; a midphase not solved costs everyone 30 % health; Vratorg's midphase is solved by 5 % of his health; Impending Demise steps every 15 s and outside the safe radius costs 20 % health every 2 s; a Proximity Mine every 8 s` — reference timers (87 s, 60 s, 29.5 s, Equalize 31.5/37 s); the rest ours — `GeneticArchives.PhagebornConvergence`, `ConvergenceMember` — designed
- `Ohmna: adds' health: leeches and tentacles 200,000, Genetic Mutations 150,000, Ravenous Maws 1,000,000; a leech every 25 s drains its core 1 a second (an untended core lasts 100 s); a drained core multiplies her damage by 1.25; submerges at 85 % and 65 % for 25 s, each Genetic Mutation that reaches her heals 2 %; tentacles every 20 s from 50 %; Maws at 17 %; the final phase at 8 %` — reference phases and leech cadence; the numbers are ours — `GeneticArchives.DreadphageOhmna` — guess / designed
- `Trash: twelve packs placed on 4 m rings between the encounter anchors; event rooms' units on rings around their anchors` — no capture of the raid exists — `genetic-archives.json` spawns — guess
- `Exit portal 54969 at WorldLocation2 46459 when Ohmna dies` — no spawn of it exists — `Scripts.GeneticArchives` — guess

## Datascape (raid, Levels 1-3)

Data and scripts: `datascape.json` (written by `tools/research/datascape.py`),
`public_event_dungeons.json` (event 157), `Scripts.Datascape` and
`Scripts.Datascape.*`. Research: `docs/raids/datascape.md`; build notes:
`docs/research/2026-10-13-datascape.md`. As for the Genetic Archives, the client
tables give the spells, creatures, objectives and anchors; the guides, RaidCore and
the wiki give phases and the few published timers; **cadences, thresholds the
sources don't give, the geometry of rooms the tables don't place and how a
mechanic is built are ours**, labelled in the JSON.

- `Start at WorldLocation2 47472 (-44.1, -227.2, -54.2)` — the destination of the client's own "Teleport to Halls of the Infinite Mind" progression teleporter (Spell4 75090), on the System Daemons' floor (y -227); that the raid starts there is ours — `datascape.json` entrances — guess (client check)
- `Getting around: the System Daemons' death brings a Teleporter (65631) to their room (leads to the Oculus at (618, -205, -330)) and a Teleportation Console (65632) beside it; the console sends whoever activates it to the next destination of the progression teleporters (the nine WorldLocation2 of Spell4 75061-75090 and, once a branch room is cleared, the three vortices); a Teleporter at each destination brings the player back` — the client's menu is an action bar (ActionBarSet), which is not built; the Oculus arrival and the vortices' arrival points are ours — `Scripts.Datascape`, `.Teleporter` — designed (client check)
- `The weekly pairs: a seeded permutation of Air, Fire and Logic over Alpha (Megalith), Beta (Hydroflux) and Delta (Visceralus), seeded by the lockout week (the next weekly reset's date in weeks)` — the guides: Earth, Water and Life fixed, each with Fire, Air or Logic, weekly; the seed makes every instance of a week agree; a permutation is our reading of "9 combinations, three at a time" — `Datascape.roster/1` — designed
- `Avatus is sealed (invulnerable, passive) until the third pair is dead; the datacores (objectives 386, 2048, 2049) are retrieved with each pair and placed (398) with the third` — the guides' order (Daemons, three pairs, Avatus) and the client's objectives; the datacore pick-up is not a player action here — `Scripts.Datascape`, `public_event_dungeons.json` — designed
- `Event 157: sequence Daemons (385) -> the three pairs (395-397) -> the datacores placed (398) -> Avatus (399); every other boss, miniboss, room and challenge a bonus objective; no medal` — the guides' order; raids had no medals — `public_event_dungeons.json` — designed
- `Limbo and the pairs have no creature that saves them: the map script saves "limbo_infomatrix" when the last Keeper of Sands is dead and "pair_alpha / beta / delta" when both guardians of a vortex are dead` — a lockout per kill, and one creature of three or two dying must not save it alone — `Scripts.Datascape`, `datascape.json` (`saved_by`) — designed
- `Challenges are held by the map script and advanced when their boss dies unless failed; Immortal fails on any death while its boss is engaged; Treading Carefully, Reduced Row Echelon, Deep Impact, Cloud Computing, Heat Transfer, Escaping the Crystalline, Annihilation Averted, Fire Dancer, Combinatorial Genomics, Seismic Stomper, Timed Out and The Final Showdown are held without being tracked` — the retail scripts are server side; the mechanics they watch (platform loss, matrices, fall deaths, stacks, orbs, fissures) are not built — `Scripts.Datascape`, `Avatus` — designed
- `The Best Defense (2516, a pool of 18 towers) is filled at the end when held; Havok in Limbo (2521, a pool of 9) counts antlion kills` — their objective type is a pool; whether the client reads a full pool as won is not confirmed — `Datascape`, `Avatus` — designed (client check)
- `The raid's one difficulty: tuning under both "normal" and "veteran"` — the game mode dialog offers raids as veteran only — `datascape.json` tuning — designed
- `Boss health = the retail health (Jabbithole archived, applied to est_max_health; Avatus 72,000,016, which the corrected creature formula also gives) or the client-table formula, x 0.45; damage scale 0.1; trash at the client formula; except Gloomclaw 7,000,000 (0.741 of 9,450,006) and the Maelstrom Authority 4,500,000 (0.353 of 12,757,500), which the encounter simulator set` — the Genetic Archives' 0.45 and 0.1 (a 20-bot level-50 raid deals about 0.4 of a launch raid's damage; 0.08 left Genetic Archives bosses harmless, 0.15 killed most of the raid) for the bosses nobody has killed in a simulation — `datascape.json` tuning, `tools/research/datascape.py` (`SIM_TUNED`) — to tune (Gloomclaw, Maelstrom: designed, simulated)
- `Gloomclaw 7,000,000: killed in 7:53 with no deaths` — his burrows pace the fight: each shield threshold sends him under for a wave of up to a minute (6 burrows), so the health barely moves the time (8,000,000 took 8:18 and 8:45) — `test/encounter_sim/datascape_sim_test.exs` — designed (simulated, #331)
- `The Maelstrom Authority 4,500,000: killed in 5:27 with 6 deaths; her leash is 700 m (was 200)` — each Shatter takes the boss and the raid 100 m on to the next platform and the leash is measured from the pull spot, so the second Shatter reset the fight at about 2:45 every time; six platforms span 500 m. The Shatters are the clock: a seventh would kill the raid at 7:33, the weather stations' Accelerate Weather is not stopped by the bots and the Typhoons take the raid down from about 4:30, so the kill has to come before — `datascape.json` (`leash_range`, tuning), `tools/research/datascape.py` — designed (simulated, #331)
- `The System Daemons, the Volatility Lattice and Avatus are not tuned: the bot raid did not kill them at any health tried` — the Daemons at 5,000,000 each cost no deaths and were still at 93 % after ten minutes, the Lattice is won by Exit Power, not by health, and wiped at 41 s (the bots do not stop Null and Void's four Circuit Breakers in the 10 s), Avatus at 12,000,000 wiped at 3:36 with 85 % left (the Obliteration Beam and the cannons hit it most); each needs more of the bots' play, not a number (#331); the Limbo Infomatrix and the elemental pairs were not simulated — `datascape.json` tuning — to tune
- `Minibosses' health = their retail/formula x 0.45; cadences 6-30 s` — no published cooldowns — `datascape.json` — guess
- `System Daemons: they pull each other in; a Daemon 5 % below the other is healed to 4 % below it every 2 s (System Restore); closer than 65 m the raid takes 3 % of its health every 2 s (Synchronized)` — the spells (43002, 43338/43339) and the 62-67 m of the guides exist, the numbers are ours — `Datascape.SystemDaemons` — designed
- `System Daemons start 66.7 m apart on the pillar line (N1 (133.2, -225.9, -207.7) and S1 (133.2, -225.9, -141.0), RaidCore); the other pillars of a set stand every 10 m` — N1 and S1 are RaidCore's; the rest is ours — `SystemDaemons.pillar_positions/1` — guess
- `Disconnect: first 41 s, then 60 s (85 s after an enhancement phase); the tank goes to the lower generator room (87, -336, 211); add waves at 15 s and 50 s; back after 70 s; Memory Wipe on return` — RaidCore's timers and the derived core anchor; the wave size (2) and the 70 s are ours — `SystemDaemons` — guess
- `Power Surge: interruptible during its 3 s cast only, each Daemon every 40 s (first 20 s and 30 s); completed (the cast ran to its last phase, `on_cast_completed`; the spell is Multiphase and hits from its first phase, so the hit cannot mark completion) +10 % Firewall, interrupted Overload on the top threat; a Black IC every 30 s that lives 25 s +3 %; 100 % kills the raid` — the spells and the Firewall meter are derived; the cadences and the increments are ours — `SystemDaemons` — guess
- `Enhancement sequences at 70 % and 30 %: 1,500,000-health pillars (3 then 4 a side), +1 stack of 4 % damage every 5 s (max 20), a pillar's Meltdown removes 5, a Laser every 15 s, 75 s timeout (30 % of the raid's health) ` — the spells and the phases are reference/derived; the numbers are ours — `SystemDaemons` — guess
- `Maelstrom Authority: six platforms 100 m apart along +x from the anchor; Shatter at 3 s and every 75 s; whoever is within 75 m of the old platform is moved to the new one (Sky Hook emulated); a seventh Shatter kills the raid; weather cycle 60 s, Activate Weather Cycle at 10 s, stations at 25 s and 13 s into each cycle, Accelerate Weather +20 % on the bar, Typhoon at 30/60/90 % hurting five players 35 %` — the 105 platform anchors are not classified; RaidCore's timers; the rest ours — `Datascape.MaelstromAuthority`, `.WeatherStation` — guess
- `Limbo Infomatrix: three Keepers of Sands on a 25 m ring; Exhaust at 30 s then 60 s with Desiccate (interrupt or the raid dies); a wave of two antlions every 45 s from 20 s (600,000 health); a worm every 90 s from 60 s swallowing five for 30 s (wall 800,000 health); Dehydration +1 a second, -15 per antlion, 640 kills the raid` — the research gives the spells and the 640; the cadences and numbers are ours — `Datascape.LimboInfomatrix` — guess
- `Gloomclaw: burrow at each shield threshold for a wave of 7-12 creatures (700,000 health each) for up to 60 s; sections 105 m apart along z; Rupture completed hurts the raid 35 % and adds 20 % to the corruption clock; the clock fills in 108 s and restarts when he surfaces; each wave repairs the essences 20 %; interrupt armor 8` — the thresholds, Rupture's timers and armor and the clock are RaidCore's; the waves' composition and sizes, the section spacing and the rest ours — `Datascape.Gloomclaw` — guess
- `Volatility Lattice: Exit Power +1 per 4 s, +4 per Null and Void solved; four 200,000-health Circuit Breakers on a 22 m ring switched off (activated or killed) within 10 s; Data Devourers (300,000 health) every 10-68 s walking to one of 12 cubes on a 12 m ring and eating it after 6 s + 10 s; Format C:\ at 40 and 80 %, three Logic Walls, Obliterate costs those more than 7 m from a wall 60 %` — the 100 points, the 576 s enrage, the spells and the timers are RaidCore's; the gain, the geometry, the walls' effect are ours — `Datascape.VolatilityLattice` — guess
- `Elemental Guardians: within 30 m of its partner a guardian heals back 90 % of the damage it takes; Life pairs share one health percent; Avatus incoming at the pairs' published times (480 s where none is), the wipe 34 s later by the pair's Obliteration` — the 90 % (patch 05/19/2015), the shared pool, the times and the 34 s are published; "close" = 30 m and Obliteration as the enrage cast are ours — `Datascape.ElementalGuardian` — guess
- `The guardians' kits: each (element, partner) has the spells of the pair table with its published timers, the rest on a guessed cadence; the pairs' own mechanics (Ragnarok's floor, tombs, Defragment, thorns, bombs) are the spells' only` — a spell cast through the pipeline does what its table says; the scripted parts are not built — `datascape.json` — guess
- `Avatus: grids 21 s then 112 / 112 / 81 s by main phase; Hands (phase 1) or Cannons (2, 3) 22 s into a phase for 93 / 93 / 64 s; portals at 75 and 50 % with 90 s, two color-room bosses (1,200,000 health) standing around him, the raid -40 % when time runs out, Tactical Strike lost after 135 s; Final Showdown at 25 % with the Caretaker, Clashing Forces and two cannons every 23 s` — RaidCore and the guides give the timers and thresholds; the color rooms as bosses in the arena, their health, the 90 s and the loss are ours (the arenas are not placed) — `Datascape.Avatus`, `.ColorRoom` — guess
- `Trash: thirteen packs on 4 m rings near the rooms' anchors; the Escher room's minibosses and skeledroids at WorldLocation2 19752; the three Oculus probes at three anchors` — no capture of the raid exists — `datascape.json` spawns — guess
- `Exit portal 65316 beside the memory core when Avatus dies` — no spawn of it exists — `Scripts.Datascape` — guess

## Redmoon Terror (raid, Levels 1-3)

Data and scripts: `redmoon-terror.json` (written by `tools/research/redmoon_terror.py`),
`public_event_dungeons.json` (event 705), `Scripts.RedmoonTerror` and
`Scripts.RedmoonTerror.*`. Research: `docs/raids/redmoon-terror.md`; build notes:
`docs/research/2026-10-13-redmoon-terror.md`. As for the Genetic Archives and the Datascape, the client tables
give the spells, creatures, objectives and anchors; RaidCore (commit 48173d4, read in full), the wiki and the
patch notes give phases and the published timers; **cadences, thresholds the sources don't give, the
geometry of places the tables don't anchor and how a mechanic is built are ours**, labelled in the JSON.

- `Start on the deck at WorldLocation2 52907 (51.9, 732.1, -298.8)` — the destination of Spell4 87008 "Back to the Deck" ("Returns you to the deck of the Redmoon Terror") and the place of the test objective 5221; that the raid starts there is ours — `redmoon-terror.json` entrances — guess (client check)
- `Getting around: a Teleportation Console (75655) at the start and in the hub; it sends whoever activates it to the next destination he has unlocked (the hub; the Shredder after Lockjaw; the Bowels after Swabbie; the Main Engineering Core after the Robomination; the Crew Quarters and Mordechai's Airlock after the Engineers; the Bridge after Mordechai; the Navigation Core after Star-Eater; the Medbay and Laveka after the Starmap); a Teleport Panel (75656) at each destination, stepped on within 4 m, brings the player back to the hub` — the client's progression teleporters (Spell4 87891-87896) are the destinations of Robomination, Engineers, Mordechai, Star-Eater, Starmap and the Hub; the Shredder, Crew Quarters, Medbay and Laveka are the "PTR ONLY" test teleports' destinations; the unlock rule and the console's cycling are ours — `Scripts.RedmoonTerror`, `.ReturnPanel` — designed (client check)
- `Chief Warden Lockjaw cannot be hurt until ten creatures of the Brig (Wardens, Brawlers, Booty Pillagers, Resuscitators) are dead` — the objectives say "Fight your way through the Brig" (10 kills) then "Defeat Chief Warden Lockjaw to escape the Brig", and Lockjaw's own spell is "Shielded" (Invuln/Aggro Immune); the seal is the Genetic Archives' Ohmna seal — `Scripts.RedmoonTerror` — designed
- `Event 705: sequence Lockjaw (4590) -> Swabbie (4558) -> the Robomination (4549) -> the Engineers (4550) -> Mordechai (4554) -> the seven turrets (4555) -> Star-Eater (4556) -> the Starmap (4620) -> Laveka (4621); every miniboss, progress step (a 5 m trigger volume) and challenge a bonus objective; Laveka's completes-the-event flag is overridden (`no_complete`) so the map script ends the event after the challenges; no medal` — the public record's order (the wiki, RaidCore); raids had no medals — `public_event_dungeons.json` — designed
- `The Navigation Core (a holo panel) starts the simulation when a player activates it: Alpha Cassus appears at the panel's place and the three planets on rings of 20, 40 and 60 m` — the panel's Spell4 85595 "Engage Simulation" despawns it and the objectives say "Find the Navigation Core" then "Defeat the Navigation Core simulation"; the planets' places are ours (RaidCore gives their orbit bands 16-23, 36-44 and 53-65 m) — `Scripts.RedmoonTerror`, `.Starmap` — guess
- `The raid's one difficulty: tuning under both "normal" and "veteran"` — the game mode dialog offers raids as veteran only — `redmoon-terror.json` tuning — designed
- `Boss health, set by the encounter simulator so that the 20-bot raid kills each boss in five to eight minutes: Swabbie Ski'Li 15,000,000, the Robomination 6,000,000, each of the two Engineers 10,000,000, Mordechai Redmoon 5,000,000, Star-Eater the Voracious 11,000,000, Alpha Cassus (the Starmap) 8,000,000, Laveka 7,000,000; damage scale 0.1; the minibosses and the trash stay at the client-table formula x 0.45` — the formula x 0.45 (there is no archived retail value for the raid) is 19,647,000, 36,000,000, 17,100,000, 33,750,000, 56,700,000, 67,500,000 and 72,000,000: more than ten minutes of fighting for a raid that deals 20,000 to 60,000 damage a second to a boss that can be hurt (Mordechai at the formula was at 65 % after nine minutes; the first estimate, that all seven were "several times too strong", was too much for Swabbie, who needed 0.76 of it). The ratios to the formula x 0.45 are 0.763, 0.167, 0.585, 0.148, 0.194, 0.119 and 0.097 — `redmoon-terror.json` tuning, `tools/research/redmoon_terror.py` (`SIM_TUNED`), `test/encounter_sim/redmoon_terror_sim_test.exs` — designed (simulator-tuned, #331)
- `Swabbie Ski'Li 15,000,000: killed in 6:58 with no deaths through the first leg's two saws and the second leg's; the raid follows him along the bridge and, at each warning, takes the nearest edge of the safe lane (one that is off the bridge is not hit by a saw)` — 10,000,000 was killed in 4:12; the third leg's saws come at 8 minutes — `test/encounter_sim/redmoon_terror_sim_test.exs`, `EncounterSim.Strategies.RedmoonTerror` — designed (simulated)
- `The Robomination 6,000,000, and its Flailing Arm, Cannon Arm and Scanning Eye at the same ratio to the formula x 0.45 (247,500, 217,500 and 690,000 instead of 1,485,000, 1,305,000 and 4,140,000): killed in 5:35 with no deaths through both mazes` — the arms and the Eye are what the raid has to kill to finish the fight (the Cannon Arms' Decomposition killed the simulated raid, and a maze ends when the Eye falls); at the formula the Eye never fell and the maze ran its 60 seconds. The Crush (Spell4 75120, 500,000 damage at 0.1, a one-hit kill of a level-50 player) and the Incineration Laser are the boss's lethal mechanics: the raid spreads out, steps out of a Crush at once, keeps out of the laser's channel and kills the arms first — `redmoon-terror.json` tuning, `tools/research/redmoon_terror.py` — designed (simulated)
- `Each Engineer 10,000,000: killed in 6:03 with no deaths` — the two are fought one after the other (the lowest first), so a kill needs twice that; the Engineers jump from platform to platform every 40 s, and at 12,000,000 each the fight reset at 7:47 with the second still up — `redmoon-terror.json` tuning — designed (simulated)
- `Mordechai Redmoon 5,000,000 (was 4,500,000, a 4:58 kill): killed in 5:55 with no deaths through four airlocks` — with the bots stepping to a spot clear of every telegraph (below) the same raid kills 4,500,000 in 4:38; the target is five to ten minutes (the challenge asks for four; the bots are not a good raid) — `redmoon-terror.json` tuning, `test/encounter_sim/redmoon_terror_sim_test.exs` — designed (simulated)
- `Star-Eater 11,000,000: killed in 7:47 with no deaths through the Supernovas` — 14,000,000 took 7:45 and 9:35 on two runs (the spread between runs of one boss is about a quarter), 8,000,000 took 3:59 — `redmoon-terror.json` tuning — designed (simulated)
- `Alpha Cassus (the Starmap) 8,000,000: killed in 6:36 with no deaths` — a bot starts the simulation at the Navigation Core before the pull; the sun takes about 20,000 a second — `redmoon-terror.json` tuning — designed (simulated)
- `Laveka 7,000,000: killed in 5:35 with no deaths through the three barriers` — 5,000,000 took 4:47, 8,000,000 at the first strategies was still at 25 % after 8 minutes — `redmoon-terror.json` tuning — designed (simulated)
- `Minibosses' health = formula x 0.45; cadences 6-31 s` — no published cooldowns except the Torpedo Bay's 21 s then 42 s (RaidCore) — `redmoon-terror.json` — guess
- `The assignment of a trash kit to a creature is by the role in the spell's developer text (Grund, Eeklu, Oghra, Razortail, Slimesucker, Medibot, Deckthumper ...) matched to the creature's name; cadences 4-26 s` — Creature2 links to no spell — `redmoon-terror.json` trash — guess
- `Challenges are held by the map script and advanced when their boss dies unless failed (the Robomination's arms, Engine Heat, Mordechai's four minutes, the Supernova, the impacts); earned ones (20 Risen, 25 Apparitions) when the feat is done; Immortal fails on any death while its boss is engaged` — the retail scripts are server side; the tables give the texts and ids — `Scripts.RedmoonTerror` — designed
- `Swabbie Ski'Li walks the bridge from (-20.05, 597.66, -809.43) to (-20.50, 597.89, -973.21) in 150 s a leg (1.1 m/s) and back; a wave at 11, 45 and 66 % of a leg (10, 9 and 11 Risen); at a leg's end two saws, 5 s after a chat warning naming the safe lane (west -42..-28, middle -28..-14, east -14..0); whoever is in another lane dies` — the ends, the wave percentages and the lane edges are RaidCore's (Shredder.lua); the speed, the compositions, the 5 s warning and "dies" (Clean Sweep is not cast: its square covers the bridge) are ours — `RedmoonTerror.Swabbie` — guess
- `Scrubber Bubbles: when the cast completes the Risen within 5 m of its target are killed (launched into the Shredder); twenty at once earn challenge 5348` — the challenge's text ("launching 20 Risen with Scrubber Bubbles within 3 seconds") and the spell's circle (r5); which Risen a cast takes is ours — `RedmoonTerror.Swabbie` — guess
- `The Robomination: Crush every 17.5 s (first 7.5 s) from a Trash Compactor unit on a player; laser 18.5 s then 42.5 s; belch 15.6 s then 31.75 s; Cannon and Flailing Arm every 45 s` — RaidCore's timers; the compactor-as-caster and the arms' pairing are ours — `redmoon-terror.json` — reference/guess
- `The maze (75 and 50 %): invulnerable boss, a Scanning Eye (formula x 0.45) at the north edge of the compactor grid, a crush on a random player every 4 s, over when the Eye is dead or after 60 s` — the Scanning Eye, "sinks into the trash" and the crushing compactors exist; the rule is ours — `RedmoonTerror.Robomination` — guess
- `Engineers: four platforms (three WorldLocation2 anchors 51418-51420 and a fourth 44 m from the first, ours), each with a core (formula x 0.45) starting at 30 %; the Warrior starts on the first and the Engineer on the third; a Rocket Jump to the next platform every 40 s; Rev Up heals the core on the platform 1.5 % every 3 s` — RaidCore: the start platforms, "cores start at about 30 % and are critical at 15 %", the Rocket Jump; the 40 s and the heal are ours — `RedmoonTerror.Engineers` — guess
- `Engine Heat (a 600-point meter): every 3 s + 0.6 points a second x (the cores' mean health / 30), twice as fast while a core is under 15 %; 360 points loses challenge 5350; 600 is a meltdown that kills the raid` — the client says "Engine Heat increases over time based on the health of the engine cores" and the challenge says 60 %; the rule is ours — `RedmoonTerror.Engineers` — guess
- `The Supercharger (Spell4 84153) is cast by the surviving Engineer, which then hits twice as hard` — the spell exists ("Shared - Supercharger"); its use is ours — `RedmoonTerror.Engineers` — guess
- `Mordechai's airlocks (85, 60, 35, 10 %): 20 s; four Airlock Anchors at RaidCore's positions; a Hurtling Junk on a random player every 5 s; at the end whoever is more than 4 m from every anchor is killed; the boss cannot be hurt meanwhile and then goes on; Kinetic Discharge 22 s then 27 s from an orb unit on a player` — the thresholds, the positions, the timers and the lines are RaidCore's; the length, the 4 m (the anchors' Safe Zone circle r4) and the kill are ours — `RedmoonTerror.Mordechai` — guess
- `Star-Eater: Chaos Orbs at 85 % and every 80 s then 85 s, as many as the time (at most six), staying 30 s and going with a Chaos Nova that hurts a quarter of the health of anyone within 15 m of an orb` — RaidCore: "%d orbs spawning", 80 and 85 s; the stay and the nova's damage are ours — `RedmoonTerror.StarEater` — guess
- `Star-Eater's Supernova (65, 35, 5 %): 25 s cast; invulnerable behind an Astral Shield of four stacks; four Astral Shards on a 14 m ring, one stack off for each touched within 2.5 m; with none left he is vulnerable and his interrupt armor 0; an interrupt ends it; completed at 25 s it kills the raid; an interrupt after 18 s loses challenge 5352` — RaidCore: the thresholds, the 25 s wipe, "Astral Shield: immune to damage" with stacks; the shards, their number and the touch are our reading — `RedmoonTerror.StarEater` — guess
- `Star-Eater stands at WorldLocation2 53159 (-4.3, 351.2, 493.3); seven turrets on a 38 m ring around it` — no objective anchor: 53159 is on the floor of the test teleport's landing (51547) 100 m on; objective 4555 asks for seven — `redmoon-terror.json` spawns — guess
- `Starmap: a Rogue Asteroid on the 84 m ring every 26 s and a World Ender from 52 s every 78 s fly at the sun at 6 and 3.5 m/s; one within 8 m hits it (Deep Impact), loses challenge 5353; Catastrophic Solar Event at 75, 45 and 12 % takes a planet (Vulpes Nix, Cassus, Aldinari)` — RaidCore: the intervals, the ring and the thresholds; the speeds, the hit radius and the order of the planets are ours — `RedmoonTerror.Starmap` — guess
- `Laveka's barriers (75, 50, 25 %): invulnerable, 25 Tortured Apparitions on a 14 m ring, over when they are all dead or after 45 s; 25 killed within 15 s earn challenge 5354` — RaidCore: the thresholds and Barrier of Souls; 25 and 15 s are the challenge's; the ring, 45 s and "from the barrier" are ours — `RedmoonTerror.Laveka` — guess
- `Getaway Ship (75507): one beside the start from the beginning and one by Laveka's room when she dies` — the internal name says "Entrance - Zone Out"; no spawn exists — `Scripts.RedmoonTerror` — guess

## Initialization Core Y-83 (raid, Levels 1-3)

Data and scripts: `initialization-core-y83.json` (written by `tools/research/initialization_core_y83.py`),
`public_event_dungeons.json` (event 595), `Scripts.InitializationCoreY83` and `Scripts.InitializationCoreY83.*`.
Research: `docs/raids/initialization-core-y83.md`; build notes: `docs/research/2026-10-14-initialization-core-y83.md`.
As for the Redmoon Terror, the client tables give the spells, creatures, objectives and anchors; RaidCore (commit 48173d4),
the archived wiki, Jabbithole and the patch notes give the published timers and facts; **cadences, thresholds the sources
don't give, the geometry of places the tables don't anchor and how a mechanic is built are ours**, labelled in the JSON.

- `Start in the External Access Chamber at WorldLocation2 45914 (1269.3, -762.69, 1372.2); an Exit Panel (70392) 6 m from it and one in the boss room after the kill` — the first room of the raid by the zone anchors; the panel's creature and portal 203 are the client's, its places are ours — `initialization-core-y83.json` entrances, `Scripts.InitializationCoreY83` — guess (client check)
- `Event 595: sequence {Freebots 4633, Control Panels 2681} -> the Quarantine Door 2682 -> the Operants 2683; Immortal (2684) and Evolutionary Revolutions (4636) bonus objectives; "Challenge 2" (4637) never advanced; the Operants' completes-the-event flag is overridden (`no_complete`) so the map script ends the event after the challenges; no medal` — the objectives and texts are the client's; the order follows the public record; 4637 has no text or mechanic in the tables; raids had no medals — `public_event_dungeons.json` — designed
- `Six Control Panels alternate sides of the Central Access Corridor, each activated once; six unlock the Quarantine Door; the door opens when activated (the client's cast, 2 s, is instant)` — objective 2681 asks for six of target group 12539 (Creature2 68824); their places and the instant door are ours — `Scripts.InitializationCoreY83` — guess
- `Four packs in the corridor (Freebots, Drillbots, Infested Corpses) on 4 m rings; the kits are the Spell4 rows of the role, assigned by the abilities Jabbithole lists for the creature; cadences 5-24 s` — no capture; objective 4633 asks for four Freebots — `initialization-core-y83.json` trash — guess
- `Health: the Operants 2,400,000 each, damage scale 0.1; every creature nobody simulated (trash, the Sternum Buster) at the client formula x 0.45 x 0.356` — the retail value is 14,963,560 (Jabbithole; 23.9M in hard mode); at the Genetic Archives' 0.45 (6,733,602 each) the bot raid (about 19,000 damage a second) would need about 15 minutes of damage alone, besides the Transmissions; the simulation killed the three in 8:17 at 2,400,000, and the ratio to the formula x 0.45 (0.356) is applied to the rest; the Redmoon finding (#331) is the same — `initialization-core-y83.json` tuning, `test/encounter_sim/initialization_core_y83_sim_test.exs` — designed (Operants simulated; trash to tune)
- `The three Operants are three units of Creature2 50472 at LUI-BossMods' positions, facing the middle of the room; they see the raid from 120 m so all three are in the fight at the pull; the map script advances 2683 when the third dies` — the positions are the addons' live ones; the aggro range and the counting are ours — `Scripts.InitializationCoreY83`, `.Operants` — guess
- `The compromised Operant takes a quarter more damage (a second hit of 25 % of every player hit)` — Compromised Circuitry (Spell4 48735) sets the damage-taken multipliers (properties 159-161) to 1.25; the zone has no such stat, so the module adds the hit (the Disguise is not built) — `Scripts.InitializationCoreY83.Operants` — designed
- `The compromise starts on the north Operant and moves north, west, east, at 60 % then at 20 %; each switch is a Transmission by the Operant that reached the threshold (five in all); when the last reaches 20 % the burn begins (all three hit 1.5 times as hard, Nanostrain cleared)` — RaidCore's header: "switch boss occur at 60% and 20% of health", handled per unit; whether the health is per Operant, what the others do at a switch and the burn are our reading — `Scripts.InitializationCoreY83.Controller` — guess (footage, #350)
- `Transmission: 12 s; the Operant can't be hurt; the raid is placed 2.5 m from it; rings of three cones (the client's rows; the first Transmission uses the rings at 6-10 and 19-24 m, later ones all five) turn 15 degrees a second, each ring the other way, and burn 5 % of maximum health every 0.5 s; Expulsion (circle r40) takes 45 % of whoever is within 40 m; Strain Incubation and Nanostrain are cleared` — Spell4 71356 (12 s cast, stuns the caster), Group Pull 71468, the Fallout casts 75194 / 75195 and proxies, Expulsion 71355 and the patch notes (Compromised Circuits purged, one maze at a time, Strain Incubation cleared with a Sternum Buster) are the client's and the record's; the spin speed, the damage and the pull radius are ours (the zone cannot turn a telegraph, so the script's cones are not drawn turning) — `Scripts.InitializationCoreY83.Controller` — guess (client check, #347)
- `Radiation Bath: first at 27 s, then every 26 s +-1 s, 40 s after a Transmission, on a player no Operant is attacking; opens 5 s after the cast for 10 s; the circle (r3.8) hurts 3 % of maximum health a second and clears Strain Incubation, the three cones (6-15 m, 45 degrees) clear it` — the timers are RaidCore's, the shapes the client's (Spell4 71164, 71188), "Protect Tank Fluff" and the patch note ("the cones are beneficial"); the damage and the 5 s / 10 s are ours — `Scripts.InitializationCoreY83.Controller` — guess
- `Strain Incubation: the players Strain Injection hits burst after 40 s for 20 % of maximum health and a Sternum Buster comes out; a bath or a Transmission removes it first and the Buster comes out` — Spell4 49303 (40 s DoT, then Chest Burst 48608), RaidCore and the patch note of 06/02/2015; the damage is ours — `Scripts.InitializationCoreY83.Controller` — guess
- `Digitize breaks the Operant's own link (a Circuit Breaker, 61597, 28 m from it towards the middle of the room) when the beam (rect, Spell4 48699) covers it at the end of the cast, and clears its Nanostrain stacks; the link returns after 20 s` — "tanks aim the beam into the links" (the guides); that the links are the Circuit Breakers, their number and place, and the return are ours — `.Operants`, `.Controller` — guess (client check, #348)
- `Nanostrain Infusion: a stack every 6 s on each Operant, +3 % of its damage a stack, cleared by a broken link, a Transmission and the start of the burn; 15 stacks corrupt a Purifier` — Spell4 50075 (+3 % per stack on avoid-reduce and armor-ignore), RaidCore (15 stacks, the datachron); the rate and the use as damage are ours — `.Operants` — guess
- `A corrupted Purifier starts a System Reboot (Spell4 80412, 20 s cast) that wipes the raid unless the stacks are gone at its end` — the spell's name and cast time and the datachron lines ("A Prime Purifier has been corrupted!", "INITIATING DECONTAMINATION SEQUENCE") are the record's; what they do is ours (a guide says the Operants should be at 1-3 % when it starts) — `.Controller` — guess
- `Hard enrage: the same System Reboot 15 minutes after the pull` — no source gives an enrage; the developers said the raid takes under 30 minutes — `.Controller` — guess
- `Hard mode (the Organic Incinerator panel armed before the pull): health x 1.6, damage x 1.2 on the Operants, and Evolutionary Revolutions on the kill` — Disintegration Resistant Coating (Spell4 79895: max health x 1.6, damage dealt +20 %) and the patch notes; the beam is not built — `.Operants`, `Scripts.InitializationCoreY83` — designed
- `The simulated raid: damage on the compromised Operant, behind it; the two tanks 8 m in front of the other two towards the middle of the room, on the line to their links; in a Transmission every bot runs along a bearing that stays in the gaps of the rings (worked out once from the rings' rows)` — the guides' roles; a competent group's habits — `EncounterSim.Strategies.InitializationCoreY83` — designed
- `Kill target for the published run: 10 minutes` — the developers' "boss in a box, under 30 minutes" for the whole raid; the bots are not players — `test/encounter_sim/initialization_core_y83_sim_test.exs` — designed

## Encounter simulator

`BezgelorWorld.EncounterSim` (Wave E Level 3 tooling); research doc
`docs/research/2026-10-12-stormtalons-lair.md`.

- `The group: Warrior tank, Medic healer, Stalker, Spellslinger and Engineer damage dealers at the instance's creature level` — one of each kind of role and range; the group finder's 1/1/3 — `EncounterSim.default_group/0` — designed
- `Bots wear one level (level-2..level) green (else blue) item per armor slot of the class's armor type (light 1-6, medium 8-13, heavy 15-20) and a weapon of its type, lowest item id` — the quest gear a level-appropriate player wears — `EncounterSim.Kit.gear/2` — designed
- `Bots have unlimited resources, act every 400 ms, run at 7 m/s, wait 2 s after the tank engages, step out of a telegraph with chance 0.7 when its cast gives 0.5 s or more, heal below 95%, interrupt whatever they attack when its interrupt armor isn't infinite` — a competent pick-up group's habits; resources unlimited so output is paced by cooldowns and cast times — `EncounterSim.Bot` — designed
- `A wipe: the boss resets (up to 20 s), the bots wake at full health at their start; up to 3 pulls of 10 minutes` — `EncounterSim.run/1` — designed
- `Kill targets for the published Stormtalon's Lair run: Blade-Wind 5 min, Aethros and Stormtalon 6 min, minibosses 4 min` — retail normal kills took 1.5-4 minutes (a guess, estimated from normal-mode video lengths and descriptions; nobody timed them); the bots are not players — `test/encounter_sim/stormtalons_lair_sim_test.exs` — designed

- `A raid of 20: 2 tanks, 5 healers, 13 damage dealers (`Raid.composition(20, healers: 5)`), in dungeon gear` — the Genetic Archives guides' make-up (2 tanks, 4-5 healers; the world-boss rule gives 3 healers); attunement runs through the veteran dungeons, so dungeon gear — `EncounterSim.Raid.composition/2`, `test/encounter_sim/genetic_archives_sim_test.exs` — designed
- `A raid sees adds within 130 m of the boss (dungeons 70 m)` — Ohmna's power cores stand 85 m from her — `EncounterSim` — designed
- `Genetic Archives strategy: X-89's tank holds the outer ring (64-77 m out), the raid stands behind the boss seen from the tank (melee 5 m, ranged 12-18 m), every move and dodge follows standing platforms; the Globule's target stands 9 m from the farthest edge platform's centre towards its neighbour, the bomb carrier runs 118 m out; X-89's frontal casts are dodged at 0.95, lethal casts (Outbreak, Crater) always` — the guides ("the main tank kites the boss along the edge", "the raid stacks behind the boss", "the target jumps off"); the line of Shockwave then points out of the arena and the Shout pushes the raid inwards — `EncounterSim.Strategies.GeneticArchives` — designed
- `Redmoon Terror strategy (Mordechai): in an airlock every bot stands 1 m from an anchor, bot k at anchor k mod 4 (five to an anchor), and holds there until it closes; the rest is the default` — RaidCore: "get to the anchors" is the airlock mechanic; the allocation is ours — `EncounterSim.Strategies.RedmoonTerror` — designed
- `Kill target for the Redmoon Terror run: Mordechai within 5 minutes` — the challenge asks for under 4 minutes of a good raid; the bots are weaker than that (they killed him in 4:58) — `test/encounter_sim/redmoon_terror_sim_test.exs` — designed
- `Kill targets for the Genetic Archives run: within 10 minutes (Prototypes 585 s, the berserk; Ohmna 12 minutes)` — the enrages where the guides give one — `test/encounter_sim/genetic_archives_sim_test.exs` — designed
- `Kill targets for the published Stormtalon's Lair run: Blade-Wind 5 min, Aethros and Stormtalon 6 min, minibosses 4 min` — retail normal kills took 1.5-4 minutes; the bots are not players — `test/encounter_sim/stormtalons_lair_sim_test.exs` — designed
- `Raid groups (EncounterSim.Raid): 1 tank, 2 from 15 players; one healer per 8 players (at least 1); the rest damage; classes rotate (tanks Warrior and Stalker, healers Medic, Esper and Spellslinger, damage Stalker, Spellslinger, Engineer, Esper, Warrior); a group of 5 is the dungeon group` — scales the official "balanced for 20: 1-2 tanks, 2-3 healers, the rest damage" (reference: the 2015 world boss post) to any size — `EncounterSim.Raid.composition/1` — designed (reference-based)
- `Late joiners: bots entering the zone N seconds after the pull, every fifth a healer, the rest damage; they leave on a wipe and enter again on the next pull` — a world boss is joined mid-fight; the zone's `enter/4` is the same call a login makes — `EncounterSim.Raid.joiners/1`, `EncounterSim.maybe_join/2` — designed
- `Gear tiers: quest (green/blue, lowest id; the dungeon default), dungeon (purple, highest item power per slot; a Warrior at 50 has 46,000 health and 10,000 armor), raid (orange). A world boss run uses dungeon` — world bosses were done with veteran-dungeon gear at 50; quality ids 4 and 5 are Excellent and Superb — `EncounterSim.Kit.gear/3` — designed
- `Raid start spots: columns of ten, 2 m apart, 3 m between columns, 28 m from the boss; in the fight a raid of more than 8 takes nine arc slots 0.3 rad apart on the boss's back half and a further ring (1.5 m melee, 2 m ranged) for every nine` — keeps twenty bots off one spot and out of his front cone — `EncounterSim.start_for/2`, `Strategy.default_position/2` — designed
- `A boss's persistent ground zones (its script state's hazards) are red circles for the bots: they step out of them (the same 0.7 chance per zone) and keep out` — the client draws them for their whole life; players avoid them — `EncounterSim.ground_hazards/1` — designed
- `A world boss is summoned through its map script (`summon` signal) in a zone of its own with no instance data; the arrival countdown is shortened to 3 s` — the 120 s wait is not the fight; the synthetic world id keeps runs apart from the real zone's spawns — `EncounterSim.run/1` (`:world_boss`, `:arrival_ms`) — designed
- `The published Kraggar run: sizes 10, 20 and 30, the 20 with 7 late joiners (4 at 90 s, 3 at 200 s), one pull of up to 585 s each, purple dungeon gear` — a run is one invocation of at most 10 minutes; the sizes show how the boss scales with the group — `test/encounter_sim/kraggar_sim_test.exs` — designed
- `Kill target for Kraggar: 20 bots kill him within 10 minutes with most of the group alive; 5-15 minutes is the range guessed for a world boss balanced for 20` — no published kill time — `test/encounter_sim/kraggar_sim_test.exs` — guess

- `Kill targets for the raids' published runs (#331): within ten minutes, aimed at five to eight, with no wipe and few deaths; Mordechai within five minutes was the first run's target and is now within ten` — the user's rule for the raid bosses; no retail kill time is published and none has been timed; the bots are not players — `test/encounter_sim/*_sim_test.exs` — designed
- `Bots judge a telegraph by the zone's hit radius: standing within 1 m of its edge counts as inside, and a dodge goes to a spot 1.6 m clear of every telegraph (the first of 4, 5, 7, 10, 13 and 16 m away in eight directions)` — the zone counts a unit whose body (hit radius 1 m, half of it added to the edge) touches a telegraph as hit; the bots' earlier margin of 0.25 m left them 0.3 m outside a Crush's edge, where the zone still hit them: a Crush killed whoever had just stepped out of it — `EncounterSim.Bot` (`@hit_radius`, `@clear_radius`) — designed
- `A strategy can have its bots step out of a channelled beam and keep out of it ("dodge_channels?"): a cast with no cast time and a long channel (the Robomination's Incineration Laser 10 s, the Convergence's Essence Rot 30 s and Piercing Vision 55 s, Ohmna's Genetic Torrent 12 s, the Datascape's Lightning Rod and Obliteration Beam); off by default` — such a beam is on the ground for its whole length and a player leaves it; the bots' rule "a cast with less than 0.5 s leaves no time to react" skipped it and left them in it — `Strategy.dodge_channels?/1`, `EncounterSim.snapshot/3` (`channel_ms`) — designed
- `A strategy can send its bots to their spot through a telegraph that is about to land (Swabbie's raid walking to the safe lane through a Risen's cone) and can keep them from interrupting meanwhile` — the saw kills, the cone hurts — `Strategy.through_telegraphs?/2`, `RedmoonTerror.interrupt_target/2` — designed
- `Redmoon Terror strategies: Swabbie's raid takes the nearest edge of the safe lane at the warning and holds there; the Robomination's raid spreads (melee on a ring of 6.4 m, ranged 14 m, healers 24 m), remembers the laser's cast telegraph for the 12.5 s of the beam, kills the Flailing Arms then the Cannon Arms (the damage dealers) and in a maze the Scanning Eye, the spread centred on the Eye; a bot activates the Navigation Core before the Starmap pull` — a competent group's habits for lethal mechanics (RaidCore: "spread out", "get out of the laser"); the allocation is ours — `EncounterSim.Strategies.RedmoonTerror` — designed
- `Datascape strategy: the raid steps out of channelled beams; before Avatus the six guardians are killed (the seal); the Daemons are split by index (each tank and half the raid on its own Daemon, a squad of four for the Black ICs), the Lattice's Devourers and Circuit Breakers are assigned` — the guides' roles; the Daemons, the Lattice and Avatus are not killed by it yet (#331) — `EncounterSim.Strategies.Datascape` — designed
- `A pull that ends without a kill is not recovered when it was the last one` — nothing to wait for; the wait after a wipe timed out on a busy zone and aborted a report — `EncounterSim.attempt_loop/3` — designed

## Logging, testing and tooling

- **The headless client oracle-checks each received batch in parallel**
  (one emulator process per packet). Status: designed.
- **`docs/protocol_deviations.md`** lists where we differ from NF on the wire
  (for example 4-bit versus 64-bit enums); those are differences from NF's models, not designed
  values, and are not repeated here.

## Arenas (the Slaughterdome)

The client's first arena, an open team deathmatch with a respawn pool
(`Matching.Matcher.try_arena`, `Pvp.Deathmatch`, `Zone.PvpHooks`,
`Scripts.TheSlaughterdome`; docs/research/2026-10-12-slaughterdome.md). It runs on
the battleground machinery above. Sources are labelled **derived**,
**reference** or **guess** as there.

- **The arena is a team deathmatch, not a PvE event.** Basis: derived. The
  client's tables (MatchingGameMap 46-48 and 61-63 are world 1535 in the open
  arena match type 6, rules DeathmatchPool), its Lua (MatchTracker.lua and
  death.lua read each team's lives) and NF's script all say so. Where: the
  instance data `the-slaughterdome.json`. Status: confirmed by the client tables.
- **Pool figures: 4, 6 and 10 respawns for 2v2, 3v3 and 5v5.** Basis: derived
  (`matchingRulesData01`; the map text says "Each Arena team has 4 respawns").
  Where: `Matching.Data` (`pool`). Status: derived.
- **A respawn takes one from the team's pool when the player comes back, not when it
  dies.** Basis: reference ("each time a team member respawns the shared pool
  decreases by one"); NF subtracts but never calls it. Where:
  `Pvp.Deathmatch.respawn/2`. Status: designed.
- **A dead player is brought back after 5 s (the delay), or at once with Wake Here;
  with an empty pool it stays dead.** Basis: the delay is `matchingRulesData00`
  (5 000) by analogy with the wave interval in the same column (guess); Wake Here
  is what the client's Death window offers while the team has lives
  (death.lua), and it shows "No respawns left" with none; the 5 s is
  the unknown of the three. Where: `Pvp.Rules.respawn_ms/1`, `PvpHooks.respawn/4`.
  Status: to tune (confirm in the client how long the Death window waits).
- **The team out of respawns and out of living players loses at once; two teams
  never lose together (deaths are one at a time).** Basis: the map text ("reducing
  the enemy team's respawns to zero and defeating any living opponents"). A member
  who left the match, or is away (logged out, mid-teleport), counts as alive
  unless the finder reports the member gone for good. Where:
  `Pvp.Deathmatch.eliminated?/2`, `Matching.Pvp.left/5`. Status: designed.
- **At the time limit the team with more respawns plus living players wins; level
  is a draw.** Basis: guess (NF always draws; the tables give no rule). Where:
  `Pvp.Deathmatch.expire/1`. Status: guess.
- **A dead member who logs out and in is alive again, taking a respawn if there is
  one (a free comeback if not, logged as a warning).** Basis: guess; the server
  cannot restore the ghost state of a character that reconnects. Where:
  `PvpHooks.arena_entered/2`. Status: to tune (#190).
- **Teams are built from whole queue requests (solo players and groups) of one
  faction each; the two teams may be of either faction.** Basis: the client lets a
  solo player queue for an open arena (MatchMaker.lua, only rated arenas need an
  arena team); one faction per team is the finder's rule for all content
  (`Rules.single_faction?/1`, NF has it for open arenas); NF picks the sides
  at random. Where: `Matcher.try_arena/4`. Status: designed.
- **A short arena match starts after the PvP fill timeout (3 minutes) with at least
  half the team size on each side (1 of 2, 2 of 3, 3 of 5), the larger side
  trimmed to the smaller.** Basis: guess; small servers stay playable. Where:
  `Pvp.Rules.arena_min_per_side/1`. Status: to tune.
- **Rated arenas (match type 3) are not built.** Basis: they need arena teams
  (guilds of type ArenaTeam) and ratings (issue #123 covers the ratings). Where:
  `Matching.Rules.pvp_built?/1`. Status: designed.
- **Arena reward: Prestige 60 for a win, 40 for a draw, 20 for a loss, +3 per kill,
  +1 per assist; halved below half the match; experience as a battleground's.**
  Basis: guess; MatchingRandomReward has all-zero rows for the arena match types.
  Where: `Pvp.Rules.arena_rewards/1`. Status: to tune.
- **The forcefield doors close in front of the team starts and open when the fight
  begins; door 35296 is team 0's and 35295 team 1's.** Basis: the doors and their
  places are reference (NF's retail capture); which belongs to which team and
  that they open with the fight are guesses (NF's script opens them in its Fight
  phase). Where: `Scripts.TheSlaughterdome`, the instance data `doors`. Status:
  guess (confirm in the client).
- **The starts face the middle (yaw 0 and 180).** Basis: guess; the table rows
  (WorldLocation2 23498 and 23499) face away from the arena. Where: the instance
  data `entrances`. Status: guess.
- **Using `fast` in `!matching force` on an arena gives each team 2 respawns, 3 s
  apart, a 10 s preparation and a 10 minute match.** Basis: a test aid. Where:
  `Matching.Commands`. Status: designed.
- **Event 205's two objectives ("Defeat the Enemy Team") are done for the winner
  at the end; the sub event's "Prepare for Battle" is done when the fight begins.**
  Basis: guess from the objective names and NF's sub event script. Where:
  `Scripts.TheSlaughterdome`. Status: guess.
- **A battleground's dead are brought back where they fell at the end (they used to be
  teleported to their start).** Basis: the teleport reloads the map; the rewards paid
  a moment later found a dead loser in transit and were lost. Where:
  `PvpHooks.message/3` (`{:finish, ...}`), `{:pvp_revive, guid}`. Status: designed.

## Provenance and the WildStar delta

Convention in `docs/design/provenance.md`; report `docs/community/wildstar-delta.md`.

- **A record that mixes classes is a guess if any part is a guess, else the
  first class named; a behaviour with a stated reason but no retail source
  ("designed") is a guess.** Basis: the report measures distance from retail,
  not the quality of the reasoning. Where: `tools/provenance/canon.py`
  `classify`. Status: designed.
- **Only a guess must carry a `basis`; a phase or ability inherits the
  enclosing record's basis or `source` citation.** Basis: reference records
  cite their source in many places already; a guess without reasoning is the
  one thing the check must refuse. Where: `BezgelorData.Provenance`. Status:
  designed.
- **Whole-file classifications in `priv/provenance.json`**: the loot pools, vendor
  stock and `npc_vendors.json` are guess (retail lists are not in the client);
  `dungeon_waypoints.json`, `patrol_paths.json`, `warplot_plugs.json`
  and `mythic_affixes.json` are guess (hand-written, no source);
  the NexusForever imports are reference; `housing_props.json` is derived.
  Basis: read from the generators and the data. Where:
  `apps/bezgelor_data/priv/provenance.json`. Status: designed, correct any
  that retail evidence settles.
- **Entries of this register with status guess, basis unknown or to tune are
  listed in the delta document as "chosen in code".** Basis: those statuses say
  nothing retail supports the value. Where: `tools/provenance/report.py`.
  Status: designed.

## Speed pads

Hoverboard speed pads and holorings (bez-wb7). The pads are ordinary captured creatures with no activate
spell, and the client has no touch/collide message, so the server detects the crossing, as retail did for the
Eldan Teleporters (`docs/research/2026-10-14-exo-lab-teleporters.md`). Where:
`apps/bezgelor_data/priv/data/speed_pads.json`, `BezgelorWorld.Zone.SpeedPads`,
`Zone.Instance` (`speed_pad_cast/3`); tests `test/bezgelor_world/zone/speed_pads_test.exs` and
`speed_pads_zone_test.exs`.

- **The New Player Experience pads' boost lasts 3000 ms, not the client's 1000 ms (a guess).** Spell4 85424's
  MountSpeedMultiplier row (effect 224499) says 1000 ms, but the pads stand 31 to 56 m from the nearest holoring and a
  playtest found the boost gone before the ring. 3000 ms is the same spell's companion effect (82501) and the other
  pads' boost (82500); `apps/bezgelor_data/priv/data/spell_effect_overrides.json`, merged over the client row by
  `BezgelorData.Store.get_spell4_effects/1`.
- **The pad -> boost pairs are designed data, provenance derived.** Six pads: 73461 "Extra Booster - NPEU -
  Part 1 - Coralus" x31 -> 85424 "Extra Gas - NPEU - Part 1 - Coralus"; 71695 / 72038 / 72039 "HA15 - Hoverboard
  Speed Boost (Single / Double / Triple) - Platform" -> 82500 "HA15 - Big Speed Boost - Via Speed Boost
  Platforms"; 75868 "Q10611 - Hoverboard Speed Boost (Double) - Platform - Lifty Mount" -> 88618 "Lifty
  Q10611/Q10613 - Big Speed Boost - Via Speed Boost Platforms"; the holoring 73416 -> 85483 "Power Boost Tier
  Proxy". Each record's basis is the shared tag in the pad's and the spell's names ("NPEU - Part 1 - Coralus",
  "HA15 ... MLB13", "Q10611 ... Lifty"), and each boost's MountSpeedMultiplier modifier is one the pad creature
  itself could never use (it has no activate spell). Direction arrows (72051 "Hoverboard Race Direction Arrow",
  x29 in the NPE, x3 in Deradune) are not pads and are not in the file. Where:
  `apps/bezgelor_data/priv/data/speed_pads.json`. Status: derived.
- **The Loftite Crystals of the Loftite Cliffs give a player on foot the cliffs' jump buff for 10 s (a guess)**
  (2026-12-02, reports 543, 553; Troublesome Tremors, 4541, asks the player to scale the cliffs). Creature2 13120
  "Loftite Crystal - Tremor Ridge - q3777" (56 spawns in Algoroc, no activate spell; quest 3777 collects one "by
  jumping through it") -> Spell4 29931 "loftite aura - algoroc tract 1 - loftite cliffs jump buff", JumpHeight
  (property 129, default 2.5) x8.0. The pair is read from the shared place name, so provenance guess. The record
  says `on_foot: true`: these pads fire for a player who is not mounted (the hoverboard pads still need a mount).
  The buff's row (effect 53368) has no duration and flags 0x2, which would last until removed, and nothing
  removes it; 10000 ms is the other Algoroc Loftite jump boost's (27641, effect 47929), set in
  `spell_effect_overrides.json`. The trigger is 2 m round the spawn point, twice the crystal model's hitRadius
  (1265, 1.0), since the player's position is the feet. Not built: the crystal breaking and disappearing, and the
  quest item of 3777 (6998) a crossing should give. Where: `speed_pads.json`, `SpeedPads.moved/5`. Status:
  guess, to check in a client.
- **Celestion's Jumpshrooms give a player on foot their jump spell** (2026-12-02, reports 302, 370): Creature2
  37703 "Jumpshroom - Celestion - Tract 1, Tract 2, Tract 3 - KMS" -> Spell4 40649 "Jumpshroom Spell - Celestion -
  Tract 1, Tract 2, Tract 3 - KMS" (the shared tag: derived), GravityMultiplier x0.5 and MoveSpeedMultiplier x2.0
  for 7000 ms, `on_foot: true`. **The trigger is on the cap** (2026-12-03, round 11 case D2: no effect on the
  cap): the mushroom's mesh (display 26872, `PRP_Mushroom_JumpShroom_000.m3`, scale 1.0) is a cap about 6 m across
  (bounds -2.94 to 3.08 by -2.99 to 3.05) whose top is 2.90 m above the spawn point, so a player standing on it is
  2.9 to 4.2 m from the spawn point and the first trigger (2.5 m round the spawn point) could never fire for one. The
  sphere is now centred 2.9 m up, on the cap's top, with a radius of 3.2 m, just over the cap's half width: anywhere
  on the cap is inside, a player on the ground beside the stem is not. The bounds are read from the m3 header
  (offset 0x4B0, min and max); that reading is ours, checked on the Water Temple's pad
  (`PRP_Floor_Pod_Teleport_002.m3` at scale 0.35: its top 1.80 m above the pad unit, its map marker 1.79). The near-miss
  log line now names the player's position and the trigger's centre, so a failure in a client can be placed. Where:
  `speed_pads.json`. Status: derived (pair), guess (trigger).
- **A pad fires when a mounted player's movement segment passes within its radius, not only when the movement
  ends on it.** A boosted board crosses a 2 m pad in about 0.1 s, so a point test would miss most crossings.
  The pad's radius is its model hit radius times its model scale (Creature2ModelInfo.hitRadius x
  Creature2.modelScale, the same rule as `Spell.Unit.hit_radius/1`, which a creature with no model takes from
  its display: 73461 is display hitRadius 1.0 x scale 2.0). Where: `SpeedPads.crossed/3`, `SpeedPads.radius/1`. Status: designed (the crossing
  test), derived (the radius).
- **A holoring fires on a rider who flies through the ring: a sphere of radius 8.8 m centred on the spawn
  point, not the generic 1 m of its model.** The holoring creature (73416) names model 3344 (hitRadius 1.0, a
  dust-devil effect) at scale 1.0, but its spawns show display 31528,
  `Art/Prop/Constructed/Quest/PRP_Quest_Puzzle_Upright_000.m3` at scale 5.0 (Creature2DisplayInfo hitRadius
  9.0). The model's vertices form an upright ring centred on the model origin (x and y, which is up, -1.764
  to +1.764; z, its thickness, -0.358 to +0.039; every vertex 1.271 to 1.764 from the axis), so at scale 5.0
  the hole is 6.4 m in radius and the outer edge 8.8 m, and the centre is the spawn point. A playtest of
  2026-10-19 logged four pad crossings and no ring crossing although the rider flew through the rings. The
  record's `trigger` (`radius`, `center_height`) in `speed_pads.json` carries it, with the model evidence in
  its basis; a pad without one keeps the model rule. A sphere is enough: the rings stand 60 m or more apart.
  Where: `SpeedPads.radius/1`, `SpeedPads.center_height/1`. Status: derived (from the model's bounds; the
  outer edge rather than the hole is our choice).
- **A near miss is logged.** A mounted rider whose segment passes within 3 times a pad's radius without firing
  it logs `[SpeedPad] <guid> near miss <creature> at <distance> m (radius <r>)` at debug level, once per the
  pad's cooldown per player, so a client test can tune a radius from the log. Where:
  `SpeedPads.near_misses/3`, `SpeedPads.moved/5`. Status: designed.
- **The pad's spell is cast by the rider on itself, not by the pad.** The boosts' rows target the caster
  (targetFlags 1: 82500, 88618, the holoring's tiers) or the caster as primary target (targetFlags 2: 85424), so
  the rider is the caster; the cast goes through the ordinary path (no global cooldown, no dismount, since it
  is not user initiated) and its MountSpeedMultiplier modifier lands as an aura the client sees as the usual
  property update. A cast that names its own caster as the primary target lets targetFlags 2 rows land on it
  (`Spell.Caster.select_targets/4`). Where: `SpeedPads.moved/5`, `Zone.Instance.speed_pad_cast/3`. Status:
  designed.
- **A pad fires at most once per the boost's own duration per player, at least 1 s.** The cooldown is the
  longest Spell4Effects duration of the pad's spell (85424 1 s, 82500 3 s, 88618 5 s), so stopping on a pad
  doesn't get a cast per movement packet while a fast crossing still casts once. The holoring's tier proxy has
  no duration of its own: its 1 s floor lets a rider who crosses it again after the tiers' 6 s raise the tier,
  as the spell data's prerequisites intend. Where: `SpeedPads.cooldown/1`. Status: designed.
- **Only mounted players are boosted.** The pads are a mount course; an unmounted player crossing one gets
  nothing (the boost's MountSpeedMultiplier would not move it anyway). Where: `SpeedPads.moved/5`. Status:
  designed.

- **The Explorer trail markers buff an Explorer who runs through them (2026-12-02).** 47945 Trailblazing (1,161
  spawns), 49872 Skyblazing (250), 60274 Cloudblazing (27) and the Grimvault special node 54101 have no activate
  spell; each casts the Spell4 of its own internal name (47945 -> 46279, MoveSpeedMultiplier and
  MountSpeedMultiplier for 10 s; Skyblazing 47899 adds jump height, gravity and a safe fall). They fire for a
  player whose active path is Explorer (`path` "explorer"): the markers' internal names carry the Explorer
  path's tag, though the spells carry no path requirement of their own.
  Where: `speed_pads.json`, `SpeedPads.moved/6`. Status: derived (pairs), designed (Explorer only, touch).

- **The Speed Boost critters boost the player who touches them, then leave for their respawn time (2026-12-02).**
  Creature2 62476 (the small burning figures running about the Northern Wilds Landing Site, Levian Bay and
  Blighthaven: 84 spawns on patrol paths) ran about doing nothing: retail gave each its aura (Spell4 72260,
  castMethod Aura, never ending), a Proxy of the boost (72259: MoveSpeedMultiplier x2.0 for 5000 ms) on one unit
  per execution, and nothing in the client tables links the creature to that aura (its
  target prerequisite 37876 is missing from this client's table too). The critter's record (`on_foot`, `moving`,
  `despawn`) fires for any player, mounted or not, whose movement passes within its radius (display hitRadius
  1.0 x modelScale 2.0) of where the critter is now, casts 72259 on that player and despawns the critter, as its
  own despawn spell (72261, DespawnUnit on the caster) does; it comes back after its spawn's respawn time
  (300 s). Where: `speed_pads.json`, `SpeedPads.moved/6`, `Zone.Instance` (`apply_state_action/3`). Status:
  derived (critter, spells, boost), designed (touch, one player per critter, the despawn).

- **Feature switch:** `config :bezgelor_world, :speed_pads, false` turns every pad off. Status: designed.
- **A server outside dev and test refuses to start with `gm_commands_for_all` on.** Everyone being an
  administrator is a development convenience; a public server with it on is a mistake, so the boot stops with an
  error naming the setting. `BEZGELOR_ALLOW_GM_FOR_ALL=1` allows it for a private test server and logs a warning
  at every boot; dev logs one warning, so a server started with the dev config by mistake shows it. Where:
  `BezgelorWorld.GmGuard`, called from `BezgelorWorld.Application`. Status: designed.

- **The combat step's final group is topped up while the step is open.** The three Virtual Legionnaires
  (Exile, objective 21290) or Virtual Elite Exiles (Dominion, 21317) are spawned once on entering the
  instance; one that dies before the step counts used to stay dead, leaving the quest at 2/3 (player
  reports 92, 125, 146). The tutorial script now spawns the missing ones again at the group's spawn
  points once they have been missing 3 s while the combat quest is accepted and the kill is not done.
  Where: `Tutorial.refill/4`, `Scripts.TutorialMap.update/2`. Status: designed.

## Holotable

- **A position's map level comes from the nearest client location, within 100 m, heights counted twice.** The
  client's hex groups name no level on most instance maps, and the terrain's zone ids cannot tell a cave from the
  ground above it. A `WorldLocation2` has a height and a world zone. 100 m and the doubled height are our choice:
  on Skullcano they put each cave's spawns on the cave's map, and about 4% of instance spawns get no level. Where:
  `designed_holotable.json` (`level_radius_m`, `level_vertical_weight`), `BezgelorData.InstanceMaps`. Status:
  designed.
- **A placement borrows its height from within 30 m, and a borrow over 10 m is flagged.** The known positions are
  what the instance places and the client's world locations. Between neighbouring client locations, a height
  borrowed from within 30 m is within 3 m of the truth about three times in four. Where: `height_radius_m`,
  `height_check_m`, `BezgelorData.Holotable.height_near/3`. Status: designed, to tune.
- **A placement agrees with the server's within 10 m, flat.** Where: `match_radius_m`,
  `BezgelorData.Holotable.summary/2`. Status: designed.
- **Change file limits:** 1,000 changes, 256 KiB, 500 characters a note, 200 a title, 20 videos. Where: `limits`.
  Status: designed.

- **Scripted achievements** (2026-11-30, production reports 47, 53, 58, 59, 85, 89, 141, bez-ujtb). The Camp Icefury
  ship controls (Creature2 27196) carry `prerequisiteIdAnimState` 12979 = achievement 1296 ("Warbot Wrangler: You
  defeated the Dominion Ultrabot in Northern Wilds", Achievement type 12, a scripted one nothing in the event stream
  completes) AND not in the Depart interaction (Prerequisite type 170, the interaction 266). No character could ever
  have 1296, so the client's own check of the controls never passed (the test server's characters have neither 1296
  nor the Celestion portal's 1724; the portal's prerequisite 11752 also accepts "objective 6844 active", the
  controls' 12979 is an AND). `Progress.ScriptedAwards` awards 1296 when the Warbot guarding the ships (creature 12526,
  the kill of quest 3487) dies, when 3487 is handed in, and when 3963 is accepted (a GM `quest add`, a character that
  did 3487 before). Status: derived for which events award it (achievement text, quest data); that this check is
  what stopped the click is inferred, not proven in a client (a GM test: `/c achievement grant 1296`).
  2026-12-03, Crimson Isle (production reports 7, 9, 38, 40, 48, 50, 56, 154, 200, 473, 486, 488, 521, 693, 699): the
  Ship Controls of "Last Resistance" (Creature2 39962, quest 5594 step 8366) carry `prerequisiteIdAnimState` 10053 =
  achievement 1730 ("That's One Mega Tech!: You destroyed the giant Megatech Warbot in Crimson Isle", type 12).
  `ScriptedAwards` awards it when the Megatech Warbot (creature 31792, the kill of 5594's step 8249) dies, and to a
  character whose log shows 8249 done at its next quest or zone change (likewise 1296 to one holding 3963). The client
  rule, from WildStar64.exe: 0x14046c4d0 sets the unit's state from the AnimState prerequisite (2 pass, 1 fail);
  0x140479560 adds no activation at 1, and for uiFlags 0x80 none of the activate spell unless 2. Production evidence:
  all 43 characters who used the Camp Icefury or Levian Bay controls (achievements 1296, 1523) held the achievement
  before their first use; no character holds 1730 and the Crimson Isle controls were never used. Status: derived (the
  awarding events from the achievement text and quest data); the gate is read from the client and matches production,
  not yet seen in a client (GM test: `/c achievement grant 1730` beside the controls).

- **Camp Icefury fence** (2026-12-01, production reports 22, 36, 58, 59, 145, 308, bez-ujtb). The Barrier Control
  Panel (Creature2 12653, activate spell 1817 "Deactivating Fence") did nothing because nothing joined it to the
  Icefury Fence Door (16799, an invisible door unit, entity type 4). The door IS in the captured data (4488.4, -701.5,
  -5188.6, `ActivePropId` 870542, 6.4 m from the panel); the zone loader skipped every door, so no unit stood in place
  of the client's own world prop and the prop kept its closed state. The client draws a unit that carries an
  `ActivePropId` in place of that prop (`ServerEntityCreate` WorldPlacement), and NexusForever's `DoorEntity` starts
  closed (StandState State0) and opens with State1. `Zone.Creatures` now spawns this one door (the list
  `@scripted_doors`; other doors stay unspawned because nothing opens them) and `Scripts.CampIcefuryBarrier` opens it
  when the panel is used. Our choices: that the panel opens it (read from the unit names, the cast text "Deactivating
  Fence" and the quest text "disable the barrier around those ships"; no retail capture of the click), and that it
  stays open 10 minutes (`open_ms/0`), renewed by every use, then closes. Status: designed; that State1 lets the
  client through is derived from NexusForever's door entity and not tried in a client.
  The panel's other face (a tester, in a client test: "the barrier control panel on this side of the fence isn't
  selectable, just the one on the opposite side"): the client map has the panel as two props back to back on the fence
  line, 1121016 and 866696 (both PRP_ControlPanel_Imperium_Base_Monitor_000, 9 cm apart, facing opposite ways); the
  capture's one unit of 12653 is bound to 1121016, so 866696 stayed a bare prop that cannot be selected. A second
  unit of 12653 stands exactly on 866696, bound to it (`designed_scenery.json`, `active_prop_id`), its rotation the
  prop's quaternion in the convention that turns 1121016's into the captured unit's rotation (fitted to 1e-4); and
  `Zone.SpawnOverlap` no longer counts two spawns bound to different props as one place. Status: derived from the
  client map; that retail had a unit on that face too is inferred (the capture saw one), not tried in a client.

- **Landing Site drop pods** (2026-12-03, a community contribution). `Scripts.LandingSiteDropPods` lands a Granok NPC
  Drop Pod (Creature2 13747) and its decal (14126) on each of four spots by the Landing Site camp in Northern Wilds every
  68.3 s; the pod's StandState goes 3 (State0) then 0 (Stand) at 3.85 s, a Granok Mercenary (11467, its own faction
  171) appears in it at 4 s, steps down at 7 s and runs at 10 m/s along its spot's spline (Spline2 3360 to 3363, world
  426) and the camp's (2818) until it goes at 28 s; the pod goes at 25.7 s, the decal at 30 s; the spots start 0, 9.4,
  10.9 and 12.2 s into the cycle. From the data: the splines (Spline2 rows of world 426 that start where each step
  down ends), the run speed and the camp spline (the captured mercenary's patrol, `entity_splines.json`), the spots
  of the first two pods and decals and the second spot's mercenary (captured spawns 477, 478, 493, 494, 102), and the
  four spots (the pod door objects 13867, about 4 m above each pod). Not from any published source: the cycle, every
  timing, the StandStates, the last two pods' positions, the yaws and the step-down paths, given by the contributor as
  retail's. The capture's copies of these units at the Landing Site (four mercenaries, two pods, two decals, all within
  65 m of the camp's own pod, which stays) are removed once at load, so the landing is the only source of them. Not
  done: the pods' falling visual effect (no creature visual effects on main) and the pod doors (map props whose door
  units the zone does not spawn). Status: guess for the timings and StandStates; that the pod is closed in State0 and
  open in Stand is not tried in a client.

- **Grimveil cage doors** (2026-12-01, player reports on Information Extraction 6660). The two Cage Doors of the
  Moodie pen in Grimveil Enclave (Creature2 31974, CreationTypeEnum 4 Door, activate spell 116 with one Activate effect,
  3 m, activation prompt text 283692) are in the captured data as object spawns of entity type 4 bound to the props 1337397 and
  1337398; the zone loader skipped every door, so the client kept its closed props and there was nothing to open.
  `Zone.Creatures` now spawns these two doors shut (`@scripted_doors`) and `Scripts.GrimveilCageDoors` opens a door
  when its own activation succeeds (StandState State1, as NexusForever's `DoorEntity`). Our choice: it stays open
  10 minutes (`open_ms/0`), renewed by every use, then shuts, and opens again the same way. Status: designed; that the
  door's own activation opens it is read from its Creature2 row, and that State1 lets the client through is derived
  from NexusForever's door entity, not tried in a client.
- **The Blighted Tunnel puzzle** (2026-12-04). The Scientist puzzle of the Everstar Grove's Blighted Tunnel (world
  990, area 1416): three Exo-Lab Security Panels (Creature2 52888-52890, activate spell 1817), the Outer and Inner
  Eldan Security Panels (59084, 59085, activate spell 49876 "Opening Door") and the Barkblight Scientist Door (59086,
  entity type 4). All are in the captured data and nothing used them. From the client data: a panel is drawn lit
  for a player under Spell4 27233 / 27234 / 27235 (priority prerequisites 5685-5687); the panels are active for a
  Scientist (path 2) who has achievement 5282 and not 5269 (prerequisite 28979); the outer panel is active for a
  player who has 5269 or all three lit (28980). A walkthrough video of the zone's Scientist missions shows the
  Scientist scan the outer panel to start the puzzle, light the three panels with one use of the center one, and go
  through the door. Our choices: a panel switches itself and its neighbours, from all three dark (a guess that makes
  the center panel the one-use solution); three lit award 5269 "Scientific Theory" (type 12) and stay lit; a
  Scientist within 10 units of the outer panel is awarded 5282, the puzzle started (`Scripts.BlightedTunnelControl`,
  `start_range/0`), in place of the scan; using either security panel opens the door, which shuts after 15 s, the
  length of "Opening Door" (`Scripts.BlightedTunnelPuzzle`, `open_ms/0`). The lit panels are kept per player while
  they are in the zone. Status: designed (the rule, the start range, the open time), derived (the units, the
  spells, the achievements and their conditions).
- **Exo-Lab 729** (2026-12-04). The Northern Wilds' Exo-Lab 729 for a Scientist, in three parts, after a walkthrough
  video of the zone's Scientist missions and the client data.
  The Ancient Tower's three Tower Control Panels (Creature2 11181, 11188, 11189) are lore targets (`Path.LoreScans`,
  scan info 506, a raw scan with no buff, loot or mission: a NexusForever-based server marked them with it and the
  client showed the scan icon); each scan ticks a row of 3362 "Tower Control Panels" (three checklist rows that no table
  ties to an object; `{:scripted_bit, id, bit}`) and the Scientist Scanbot (115679) says its hint (460149-460151) in the
  chat. Our choices: which hint and row go with which console (the centre one, 11181, first), and the line sent with no
  unit id. `Scripts.AncientTowerConsoles`.
  The lab's entrance (11276, a door with no activation spell and no prerequisite) opens when a player who has 3362
  comes within 15 units, and shuts 40 s after the latest opening (`Scripts.ExoLab729Entrance`). That the consoles unlock
  it is a reading of their hints (texts 460149-460151, the lock of a portal outside the tower);
  the video does not show it open; range and time are our choices.
  The puzzle: the three panels (18662, 18669, 18670), not in the capture, stand on the lab's crystal consoles (props
  929294-929296, `designed_scenery.json`); the rule is the Blighted Tunnel's (`Scripts.PanelPuzzle`); a Scientist
  without 1249 who enters the lab (WorldZone 729) sees the middle panel lit, as the video does, and from there middle,
  right, left, middle lights all three, as on the video's run; three lit award 1249 "Scientific Theory"; either
  security panel (18677, 18678) opens the Scientist door (18671), which shuts after 15 s (`Scripts.ExoLab729Puzzle`).
  Status: designed (the hint order, the entrance's condition, range and time, the first state shown on entering),
  derived (the units, props, spells, achievements and texts).
- **Dawngrazer stampede** (2026-12-04). A herd of Mysthoof Dawngrazers (Creature2 36165) runs along a path of the
  Everstar Grove's Mystwood Forest; a player it runs over gets achievement 3500 "Hoofing It" (type 12). From the client
  data: the runner's aura Spell4 33658 (60 s, +0.5 move speed, so 12 units/s, with the knockdown 33659 as a proxy every
  1.5 s and the camera shake 34052 every 2.5 s); the knockdown's area has no range (a collision) and its Ravel signal
  17998 goes to players without 3500; the client's splines 8004, 8005, 8006, 10831, 10832 (from the grazing herd to the
  north east) and 13732-13734 (through the pass by Tender Choshi, where a walkthrough video of the zone's achievements
  says a stampede is sure to pass), used by nothing else. Our choices: each group of lanes is one herd's run (the data
  links no lane to the creature); 15 and 9 runners, one every 350 ms, spread over the lanes; a run 15-45 s after the
  zone loads, then every 75-135 s, only while a player is within 100 units of a point of the path (else checked again
  every 10 s); runners are new units that despawn at the end of their lane, passive and taking no damage; a player within 2.5 units
  horizontally (centres) and 4 units vertically of a runner has been run over, checked at most every 4 s per player.
  Where: `Scripts.DawngrazerStampede`. The knockdown's effects take telegraph targets and the spell has neither
  telegraph nor AoE constraints, so the aura's proxy reaches no one; the runner that runs a player over casts 33659 at
  them instead (a creature's spell with no telegraph hits its primary target). Status: designed (the herds, timings, watch range,
  collision), derived (the lanes, the spells, the speed, the achievement).

## Arrival grace

- **Arrival grace: 5000 ms** (2026-12-03, retest r11 A5: the client crashed once on arriving in Megatech Station as
  "The Last Resistance" started 0.4 s after ClientEnteredWorld and its five Contractors attacked while the loading
  screen was still showing). For 5000 ms after a world entry or an in-world teleport a player starts no proximity or
  zone public event, and no creature picks it as a new foe on its own. A mitigation: no crash file exists and the same
  start did not crash at a later login, so the cause is not proven. 5000 ms is designed; no client message says the
  loading screen is gone. Where: `BezgelorWorld.Zone.Arrival` (`config :bezgelor_world, :arrival_grace_ms`). Status:
  designed.
