defmodule BezgelorWorld.Spell.Caster do
  @moduledoc """
  One unit's casting state and the cast lifecycle, as pure functions.

  Mirrors NexusForever `Spell` (Cast -> CheckCast -> SpellStart -> after CastTime
  Execute -> cooldown + SpellGo) and the cooldown parts of `SpellManager`. The
  zone instance owns a `Caster` per player and performs the returned actions:

    * `{:to_caster, opcode, payload}` - send to the casting player
    * `{:to_all, opcode, payload}` - send to every player in the zone (including the caster)
    * `{:to_others, opcode, payload}` - send to every player but the caster (the
      ServerSpellStart beside the caster's own ServerSpellConfirmCast)
    * `{:schedule, delay_ms, cast_id}` - call `execute/5` for `cast_id` after the delay
    * `{:schedule_finish, delay_ms, cast_id}` - call `finish_due/4` for `cast_id` after the
      delay (ServerSpellFinish once the cast's effects, auras and proxied casts are done)
    * `{:damage, target_guid, amount, source}` - take `amount` health from a unit (a
      creature, or a player hit by a creature); the zone applies it and tells
      whoever sees it (health update, death). `source` is the hit's spell
      (`%{spell4_id, root_spell4_id}`, the root 0 when not known), which procs
      that name spells check (`Spell.Procs`); `{:dealt_crit, attacker, victim,
      source}`, `{:avoided, victim, attacker, source}` and `{:glanced, victim,
      attacker, source}` carry it too
    * `{:schedule_queued, delay_ms, channel}` - call `cast_queued/4` for that
      global cooldown channel after the delay
    * `{:schedule_threshold, delay_ms, spell4_id}` - call `threshold_expired/4` after the delay
    * `{:apply_aura, target_guid, aura}` - a lasting effect (crowd control,
      property modifier, fluff) lands on a unit for `aura.duration` ms
    * `{:spell_success, spell4_id, target_guids}` - the spell executed, hitting
      those units (besides the caster): quest SpellSuccess objectives
    * `{:actuators_spent, spell4_id}` - a player executed a spell that paid an Actuator cost
    * `{:spell_completed, spell4_id, target_guids}` - a creature's cast ran to its end
      (its last execution just ran: a single cast, the last channel pulse, the last
      multiphase phase) and was not interrupted; `target_guids` are the units that last
      execution hit. Sent after the `:spell_success` of that execution, only for
      creature casters (encounter scripts: `on_cast_completed`)
    * `{:unit_activated, player_guid, unit_guid}` - an Activate effect (0x07) of a
      player's spell hit a creature: the activation succeeded, so it counts (quest,
      path and activity objectives, scripts, lore). Once per activation cast: a cast
      started by ClientActivateUnitCast (`activate_unit` in the request) whose spell has
      Activate row naming the unit emits it at the cast's first execution instead.
    * `{:set_busy, guid, busy?, duration_ms}` / `{:despawn_unit, guid, delay_ms}` - a SetBusy
      (0x6B) or DespawnUnit (0x61) effect hit a creature (`Spell.UnitEffects`)
    * `{:quest_advance_by_unit, target_guid, quest_id, objective_index, amount, unit_guid}` -
      `:quest_advance_step` of an activation cast (below) that hits the player: the step
      counts the activated unit once, as the activation's own credit does
    * `{:quest_advance_step, target_guid, quest_id, objective_index, amount}` - a
      QuestAdvanceObjective effect (0x2A) hit a unit: that player's quest objective at
      that index of the quest advances
    * `{:summon_mount, player_guid, effect}` - a SummonMount effect: the zone
      summons the player's mount (`BezgelorWorld.Zone.Mounts`), after ServerSpellGo
    * `{:give_schematic, player_guid, schematic_id}` - a GiveSchematic effect:
      the player learns a TradeskillSchematic2 (BezgelorWorld.Tradeskills).
    * `{:unlock_mount, player_guid, spell4_id}` - an UnlockMount effect: the
      mount spell joins the player's spells
    * `{:spec_grant, player_guid, grant}` - an UnlockActionBar (0x14),
      GiveAbilityPointsToPlayer (0x4E), UnlockInlaidAugment (0x7F) or
      GiveAugmentPowerToPlayer (0x80) effect: `grant` is `{:unlock_spec, n}`,
      `{:tier_points, n}`, `{:unlock_amp, id}` or `{:amp_power, n}`.
    * `{:appearance_effect, player_guid, kind, id}` - LearnDyeColor, UnlockPetFlair,
      UnlockVanityPet or SummonVanityPet (`:learn_dye | :unlock_pet_flair |
      :unlock_vanity_pet | :summon_vanity_pet`): `BezgelorWorld.Zone.AppearanceHooks`
    * `{:title_grant, player_guid, title_id}` - a TitleGrant effect (0x42,
      dataBits00 the CharacterTitle): the title joins the player's titles
    * `{:schedule_recharge, delay_ms, spell4_base_id, recharge_ref}` - call `recharge/4`
      after the delay if this is still the current timer
    * `{:modify_vital, guid, vital, delta}` - change a player's class resource
    * `{:heal, guid, amount}` - restore a player's health
    * `{:consume_absorb, guid, amount}` - damage the absorb shield took. Two
      ordered amounts are sent when the primary strike and Multi-Hit use different pools.
    * `{:forced_move, guid, position}` - move a unit (Gate's blink)
    * `{:carry_unit, guid, launch, flight}` - fly a held player along `launch` (`Spell.LaunchLanding`) (the XAS cannon's launch,
      inside the `{:impact, ...}` of its ForcedMove row, so at the row's delayTime)
    * `{:teleport_unit, guid, position}` - a Teleport moves a creature within its zone
    * `{:delayed_cast, delay_ms, request}` - call `cast/4` with `request` after the
      delay: a Proxy effect with its own delayTime (Leap's landing hit 700 ms after
      the jump), for players and for creatures that opt in (`delay_proxies`)
    * `{:impact, delay_ms, target_guid, actions, blocked}` - a hit the client times by the
      spell's missile or the caster's animation (`BezgelorWorld.Spell.HitTiming`): perform
      `actions` (the damage or heal, its combat log, the threat) after the delay, when the
      missile reaches `target_guid` or the swing connects, and only if that unit is still there
      and alive. `{:resolve_hit, guid, hit}` in `actions` settles damage against the target's
      current defenses and health on arrival and reports the result. `blocked` is nil or, for
      a targeted hit (`targeted_hit?/2`), what to perform when terrain covers the line at impact
      (`BezgelorWorld.Sight.clear?/3`): the player caster's Caster_Needs_LoS result
    * `{:spawn_field_unit, field}` / `{:despawn_field_unit, guid}` - a ground-targeted cast's
      invisible unit at its point (`BezgelorWorld.Spell.FieldUnit`): create it before the
      cast's ServerSpellStart goes out (it is the cast's primary target), remove it when the
      cast ends
    * `{:summon_trap, owner_guid, trap}` - a SummonTrap effect (`BezgelorWorld.Spell.Traps`):
      the zone places the trap unit and casts its spell for the owner when a foe comes near
    * `{:summon_creature, owner_guid, summon}` - a SummonCreature effect (`BezgelorWorld.Spell.Summons`):
      the zone puts the creatures for the owner until the row's duration runs out

  Threshold (multi-tap) spells, castMethod 6 with a `thresholdTime` and
  Spell4Thresholds rows (e.g. Relentless Strikes 32078 -> 32079 -> 32080): the
  first press casts the spell and opens a window (ServerSpellThresholdStart);
  each further press inside it casts the next row's spell (parented to the
  first) and advances it (ServerSpellThresholdUpdate); after the last row, or
  when the window expires, it closes (ServerSpellThresholdClear with
  ProcessCooldown) and the first spell's cooldown starts. NexusForever has the
  packets but no logic; the flow follows the client's handlers (see
  docs/research/2026-10-10-spell-thresholds.md).

  A player cast blocked only by the global cooldown is queued (one slot per
  global cooldown channel, the latest press wins) and cast when the global
  cooldown ends, instead of being rejected. The client expects this: it sends casts its own check reports as
  Queued (CastResult 0x13D). NexusForever rejects them (SpellGlobalCooldown), which the
  client shows as "You can't do that yet". A held key is pressed again by the zone
  (`Zone.Instance`, `:held_cast`): the client sends only the key going down and coming
  up.

  All times are monotonic milliseconds supplied by the caller.

  Execution (NexusForever `Spell.Execute`): place the telegraphs, select targets
  (the caster, the primary target, units inside each telegraph), run each
  Spell4Effects row on the targets its TargetFlags select, then send the combat
  logs and ServerSpellGo with the per-target effect results. Handled effects:
  Damage (8) and Proxy (26, the target casts another spell; only the caster can
  cast so far). Other effect types are skipped, as NexusForever skips effects it
  has no handler for.

  Cast methods beyond Normal and RapidTap (see `BezgelorWorld.Spell.CastMethod`):
  Channeled casts execute once per pulse and Multiphase casts once per phase
  (each with its ServerSpellGo, Multiphase ones with the phase index and the
  effects of that phase), then send ServerSpellFinish. ChargeRelease spells
  (Charged Shot) open a threshold window on the press whose stage advances
  with time (Spell4Thresholds thresholdDuration, ServerSpellThresholdUpdate);
  the release (`release/4`) or the window's end casts the stage's spell.

  Costs: Spell4 innate costs (`Vital.costs/1`) are checked when the cast starts
  and spent when it executes (each pulse of a channel; the phases of a
  multiphase cast that its SpellPhase rows mark, or its first phase that runs an
  effect when none is marked, `CastMethod.cost_phases/1`); an EMM cost spends extra and picks the
  effects (Mind Burst). A ChargeRelease stage's Spell4Thresholds row also
  carries vital costs (`Vital.threshold_costs/1`), checked when the press
  opens the window and spent as each stage is reached. Ability charges
  (`BezgelorWorld.Spell.Charges`) are used when a player starts the cast.
  Heal, Absorption, ForcedMove, ProxyRandomExclusive, ModifySpellCooldown and
  Fluff effects are in `BezgelorWorld.Spell.SupportEffects`.

  Not yet modelled: PressHold, auras (buffs, DoTs, HoTs, crowd control),
  cast prerequisites.
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketWriter, Teleport}
  alias BezgelorWorld.Zone.HealThreat
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.{ClientSideInteractions, Pets, SpecHooks}

  alias BezgelorWorld.Spell.{
    AoeTargets,
    AuraEffects,
    CastMethod,
    Charges,
    CooldownModifier,
    DamageCalculator,
    DefaultAttack,
    DesignedLinks,
    EffectCoverage,
    FieldUnit,
    ForcedAction,
    HitTiming,
    LinearProxy,
    Missile,
    PersonalSpellModifiers,
    Prerequisite,
    Summons,
    SupportEffects,
    TelegraphRows,
    Tether,
    Traps,
    Unit,
    UnitEffects,
    Vital
  }

  require Logger

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerSpellCastResult,
    ServerSpellConfirmCast,
    ServerSpellCooldownStart,
    ServerSpellFinish,
    ServerSpellGo,
    ServerSpellInterrupted1,
    ServerSpellMissed,
    ServerSpellThresholdClear,
    ServerSpellThresholdStart,
    ServerSpellThresholdUpdate,
    ServerSpellStart
  }

  # A creature's self-cast with no telegraph and no point takes its AoE targets round the creature
  # only for these spells (round_caster/2): Blade-Wind's Shock 40599 (Static Field's proxy).
  @round_caster_spells [40_599]

  # CastResult (NexusForever Game.Static/Spell/CastResult.cs)
  @cast_result_spell_unknown 0x04
  @cast_result_spell_cancelled 0x06
  @cast_result_spell_already_casting 0x0D
  @cast_result_spell_global_cooldown 0x0E
  @cast_result_spell_cooldown 0x0F
  # Spell4CastResult.tbl: Prereq_CasterCast and Prereq_TargetCast.
  @cast_result_prereq_caster_cast 0x97
  @cast_result_prereq_target_cast 0x119
  # CasterMovement is 0x22 (WildStar64.exe 0x14053e1b0 removes all of a spell's telegraphs
  # for this result only; 0x16 is ItemBad in the client's and NexusForever's lists).
  @cast_result_caster_movement 0x22
  # TargetUnknown (NexusForever CastResult 0x5A): the unit the cast names is not in the world.
  @cast_result_target_unknown 0x5A
  @cast_result_spell_no_charges 0xB6
  # Caster_Needs_LoS (Spell4CastResult 166, NexusForever CasterNeedsLoS): the client shows
  # "Your target must be within line of sight" (Spell4CastResult localizedTextIdDisplayText
  # 484592) through its cast-failure display (0x1405a5010 -> 0x1403a12a0).
  @cast_result_caster_needs_los 0xA6
  # CastResult ClientSideInteractionFail (NexusForever CastResult 0x92)
  @cast_result_csi_fail 0x92
  # Spell4Base castMethod ClientSideInteraction: the cast waits for the
  # client's ClientSpellClientSideInteraction. Designed: a window that has not
  # started (no answer 3; the client keeps no time limit before its start) fails
  # after this long, as does a started one whose row has no time limit
  # (`ClientSideInteractions.time_limit/1`).
  @client_side_interaction 5
  @csi_open_limit_ms 120_000

  # SpellEffectTargetFlags
  @target_caster 0x01
  @target_primary 0x02
  @target_telegraph 0x04

  # SpellEffectType
  @effect_vital_modifier 0x01
  @effect_sap_vital 0x1E
  @effect_damage 0x08
  # Heal (Spell.SupportEffects): a cast's damage or heal effect that selected no target is logged.
  @effect_heal 0x0A
  @effect_transference 0x05
  @effect_proxy 0x1A
  # ProxyLinearAE: a spell cast at points along a line (Spell.LinearProxy).
  @effect_proxy_linear_ae 0x13
  # DistributedDamage: a Damage its targets share (`dispatch_effect/6`).
  @effect_distributed_damage 0x21
  # Effect types the client logs from a spell result (factory 0x140718120).
  @client_hit_results [0x08, 0x0C, 0x21, 0x8A]
  # Resurrect (NexusForever HandleEffectResurrect): the dead player it hits is
  # offered a resurrection by the caster; dataBits00 is the health fraction as
  # a float (0.25 for the class resurrection spells 30330, 42838-42840).
  @effect_resurrect 0x10
  @effect_quest_advance_objective 0x2A
  # Activate: on every activate spell of a unit (Spell4IdActivate00..03 of
  # Creature2: 8,194 of 8,658 spells have the row, always on the primary target,
  # targetFlags 2). When the spell succeeds on the unit, the unit was used.
  @effect_activate 0x07
  @incendiary_grenade_activate 43_805
  # Spell4Visual 6562 attaches VisualEffect 9280 to the shack for 2 seconds.
  @incendiary_grenade_visual_ms 2_000
  @effect_pet_cast_spell 0x6F
  @effect_teleport 0x41
  @effect_rapid_transport 0x8B
  @effect_npc_force_ai_movement 117
  # HousingTeleport (NexusForever SpellEffectType 0x16, no handler): Recall -
  # House (Spell4 49882 / 38408) takes the caster to its residence.
  @effect_housing_teleport 0x16
  # HousingEscape (0x74, no handler in NexusForever): EscapeHouse (Spell4 41323,
  # the housing bar's Escape) takes the caster out of the residence.
  @effect_housing_escape 0x74
  # SupportStuck (130): the unstuck kills its caster; dataBits00 (a float) is 1.0 for the free one.
  @effect_support_stuck 130
  @effect_modify_spell_cooldown 0x49
  @effect_summon_mount 0x24
  # SummonVehicle (SpellEffectType 6): dataBits00 Creature2, dataBits01 UnitVehicle, the same
  # layout as SummonMount. A quest unit's activate spell uses it for its ride (Storm the Gates,
  # 4670: the Mark IX Rocket Bike, activate spell 39310, Creature2 22404 on UnitVehicle 317).
  @effect_summon_vehicle 0x06
  @effect_unlock_mount 0x7D
  # GiveSchematic (NexusForever SpellEffectType 0x26): dataBits00 the TradeskillSchematic2
  @effect_give_schematic 0x26
  @effect_title_grant 0x42
  # AchievementAdvance: dataBits00 is the Achievement, dataBits01 the progress
  # (0 in two rows: one step); the player it hits advances it (Progress.Engine).
  @effect_achievement_advance 0x5C
  # GiveItemToPlayer: dataBits00 is the Item2, dataBits01 the count (at least one).
  @effect_give_item_to_player 0x2B
  # AddSpell: the player it hits learns Spell4 dataBits00 (the Riding Licenses' Riding Skill
  # passives); Disembark: the player it hits leaves its mount.
  @effect_add_spell 0x39
  @effect_disembark 0x84

  # PathXpModify: the player it hits gains dataBits00 path experience.
  @effect_path_xp_modify 0x5D
  # Limited Action Set progress: UnlockActionBar (dataBits00 the action set; the
  # "Class - Action Set N Unlock" spells), GiveAbilityPointsToPlayer (dataBits00
  # tier points), UnlockInlaidAugment (dataBits00 the AMP), GiveAugmentPowerToPlayer
  # (dataBits00 AMP power; the AMP Power Upgrade items' Spell4 67476).
  @effect_unlock_action_bar 0x14
  @effect_give_ability_points 0x4E
  @effect_unlock_inlaid_augment 0x7F
  @effect_give_augment_power 0x80
  # Appearance effects (BezgelorWorld.Zone.AppearanceHooks): dyes, pet flair, vanity pets.
  @effect_learn_dye_color 0x6E
  @effect_unlock_pet_flair 0x7B
  @effect_unlock_vanity_pet 0x88
  @effect_summon_vanity_pet 0x89
  @appearance_effects %{
    @effect_learn_dye_color => :learn_dye,
    @effect_unlock_pet_flair => :unlock_pet_flair,
    @effect_unlock_vanity_pet => :unlock_vanity_pet,
    @effect_summon_vanity_pet => :summon_vanity_pet
  }

  # Tier 8 Shield Surge's heal, after its capacity proxy (Spell4Effects).
  @shield_surge_heal_effect 208_359

  # CombatResult
  @combat_result_avoid 0
  @combat_result_critical 1
  @combat_result_hit 2

  # Units are searched this far beyond a telegraph's own radius (hit radii and
  # the 3D distance used by the creature search).
  @search_margin 20.0

  # Times are monotonic ms, which are usually negative on the BEAM: "no cooldown"
  # is nil / absent, never 0.
  defstruct global_cooldowns: %{},
            cooldowns: %{},
            shared_cooldowns: %{},
            shared_cooldown_resets: %{},
            pending: %{},
            queued: %{},
            thresholds: %{},
            charges: %{},
            finishing: %{},
            activated: [],
            cooldown_links: %{}

  @type t :: %__MODULE__{
          global_cooldowns: %{channel() => integer()},
          cooldowns: %{non_neg_integer() => integer()},
          shared_cooldowns: %{pos_integer() => {pos_integer(), integer()}},
          shared_cooldown_resets: %{pos_integer() => integer()},
          pending: %{pos_integer() => map()},
          queued: %{channel() => request()},
          thresholds: %{non_neg_integer() => map()},
          charges: %{non_neg_integer() => map()},
          finishing: %{pos_integer() => finishing()},
          activated: [{pos_integer(), non_neg_integer()}],
          cooldown_links: %{non_neg_integer() => non_neg_integer()}
        }

  @typedoc """
  A single cast whose last execution ran (or that opened a threshold window) and that
  hasn't had its ServerSpellFinish yet: `due` once its effects have run their course and
  its auras are gone, `held` while a threshold window it opened is open, `children` the
  casts it proxied that haven't finished, `impact_results` results that still need the cast
  on the client, `parent` the cast that proxied it, `aura_targets` units it put auras on.
  """
  @type finishing :: %{
          required(:due) => boolean(),
          required(:held) => boolean(),
          required(:children) => non_neg_integer(),
          optional(:impact_results) => non_neg_integer(),
          required(:parent) => pos_integer() | nil,
          optional(:aura_targets) => [non_neg_integer()]
        }

  @typedoc """
  A movement for `moved/3`: the time (monotonic ms) and where the caster stood before
  and after it.
  """
  @type motion :: {integer(), {number(), number(), number()}, {number(), number(), number()}}

  @typedoc "A global cooldown channel (GlobalCooldownEnum)."
  @type channel :: non_neg_integer()

  @type request :: %{
          required(:spell4_base_id) => non_neg_integer(),
          optional(:tier) => pos_integer(),
          optional(:target_id) => non_neg_integer(),
          optional(:client_cast_id) => non_neg_integer(),
          optional(:confirm_cast) => boolean(),
          optional(:spell4_id) => non_neg_integer(),
          optional(:periodic_origin) => boolean(),
          optional(:default_attack) => non_neg_integer() | nil,
          optional(:check_caster_state) => boolean(),
          optional(:refuse_on_global_cooldown) => boolean(),
          optional(:ground_position) => {number(), number(), number()},
          optional(:place_field_unit) => boolean(),
          optional(:origin_unit) => %{
            guid: non_neg_integer(),
            position: {number(), number(), number()}
          },
          optional(:proxy_point) => %{position: {number(), number(), number()}, yaw: number()}
        }

  @typedoc "The spell of a hit: the Spell4 whose effect landed and the cast its chain began with (0: not known)."
  @type source :: %{spell4_id: non_neg_integer(), root_spell4_id: non_neg_integer()}

  @type action ::
          {:to_caster, atom(), binary()}
          | {:to_all, atom(), binary()}
          | {:to_others, atom(), binary()}
          | {:schedule, non_neg_integer(), pos_integer()}
          | {:schedule_finish, non_neg_integer(), pos_integer()}
          | {:hold_facing, float()}
          | {:damage, non_neg_integer(), non_neg_integer(), source()}
          | {:node_refused, non_neg_integer(), non_neg_integer(), atom()}
          | {:modify_vital, non_neg_integer(), non_neg_integer(), integer()}
          | {:sap_vital, non_neg_integer(), non_neg_integer(), float()}
          | {:schedule_queued, non_neg_integer(), channel()}
          | {:schedule_threshold, non_neg_integer(), non_neg_integer()}
          | {:drop_held_cast, non_neg_integer()}
          | {:spell_success, non_neg_integer(), [non_neg_integer()]}
          | {:actuators_spent, non_neg_integer()}
          | {:spell_completed, non_neg_integer(), [non_neg_integer()]}
          | {:quest_advance_step, non_neg_integer(), non_neg_integer(), non_neg_integer(),
             pos_integer()}
          | {:quest_advance_by_unit, non_neg_integer(), non_neg_integer(), non_neg_integer(),
             pos_integer(), non_neg_integer()}
          | {:unit_activated, non_neg_integer(), non_neg_integer()}
          | {:unit_activated, non_neg_integer(), non_neg_integer(), pos_integer()}
          | {:set_busy, non_neg_integer(), boolean(), non_neg_integer()}
          | {:despawn_unit, non_neg_integer(), non_neg_integer()}
          | {:fuel_tank_blast, non_neg_integer()}
          | {:title_grant, non_neg_integer(), non_neg_integer()}
          | {:appearance_effect, non_neg_integer(), atom(), non_neg_integer()}
          | {:schedule_recharge, non_neg_integer(), non_neg_integer(), reference()}
          | {:heal, non_neg_integer(), non_neg_integer()}
          | {:dealt_multi_heal, non_neg_integer(), non_neg_integer(), source()}
          | {:consume_absorb, non_neg_integer(), non_neg_integer() | [pos_integer()]}
          | {:forced_move, non_neg_integer(), tuple()}
          | {:carry_unit, non_neg_integer(), map(), map()}
          | {:teleport_unit, non_neg_integer(), tuple()}
          | {:delayed_cast, non_neg_integer(), map()}
          | {:impact, pos_integer(), non_neg_integer(), [tuple()], [tuple()] | nil}
          | {:spawn_field_unit, FieldUnit.t()}
          | {:despawn_field_unit, non_neg_integer()}
          | {:summon_trap, non_neg_integer(), map()}
          | {:summon_creature, non_neg_integer(), map()}
          | {:item_used, map()}
          | {:progression_item_used, map(), term(), map()}

  @typedoc """
  How execution sees the world: `units_near.(position, radius)` returns candidate
  units (`BezgelorWorld.Spell.Unit` maps) and `unit.(guid)` one unit or nil.
  `units_near_where.(position, radius, keep?)`, when given, is `units_near` filtered by
  `keep?`, which reads only a unit's `guid`, `position`, `hit_radius` and `field_unit?`.
  `random` (C# `Random.Next` semantics) and `effect_id` let tests fix the
  damage rolls and effect ids.
  """
  @type world :: %{
          optional(:units_near) => (tuple(), float() -> [map()]),
          optional(:units_near_where) => (tuple(), float(), (map() -> boolean()) -> [map()]),
          optional(:nearest_where) => (tuple(), float(), (map() -> boolean()) -> map() | nil),
          optional(:unit) => (non_neg_integer() -> map() | nil),
          optional(:random) => (integer(), integer() -> integer()),
          optional(:effect_id) => (-> non_neg_integer())
        }

  @doc "New, idle caster."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc """
  A caster with spell cooldowns carried over from another zone instance
  (`%{spell4_id => remaining_ms}`): NexusForever's SpellManager belongs to the
  player, so cooldowns survive a teleport.
  """
  @spec with_cooldowns(t(), %{non_neg_integer() => non_neg_integer()}, integer()) :: t()
  def with_cooldowns(%__MODULE__{} = caster, remaining, now) do
    cooldowns = for {id, ms} <- remaining, ms > 0, into: caster.cooldowns, do: {id, now + ms}
    %{caster | cooldowns: cooldowns}
  end

  @doc "Spell cooldowns still running at `now`: `%{spell4_id => remaining_ms}`."
  @spec remaining_cooldowns(t(), integer()) :: %{non_neg_integer() => pos_integer()}
  def remaining_cooldowns(%__MODULE__{cooldowns: cooldowns}, now) do
    for {id, until} <- cooldowns, until > now, into: %{}, do: {id, until - now}
  end

  @doc "Shared cooldowns still running at now, by group with their source Spell4 and remaining ms."
  @spec remaining_shared_cooldowns(t(), integer()) :: %{pos_integer() => {pos_integer(), pos_integer()}}
  def remaining_shared_cooldowns(%__MODULE__{shared_cooldowns: cooldowns}, now) do
    for {id, {source, until}} <- cooldowns, until > now, into: %{}, do: {id, {source, until - now}}
  end

  @doc "Restore shared cooldowns carried over from another map."
  @spec with_shared_cooldowns(t(), %{pos_integer() => {pos_integer(), non_neg_integer()}}, integer()) ::
          t()
  def with_shared_cooldowns(%__MODULE__{} = caster, remaining, now) do
    cooldowns =
      for {id, {source, ms}} <- remaining, ms > 0, into: caster.shared_cooldowns,
          do: {id, {source, now + ms}}

    %{caster | shared_cooldowns: cooldowns}
  end

  @doc "Is a cast for the item use `key` (`%{guid: item guid, ...}`) still waiting to execute?"
  @spec item_use_pending?(t(), term()) :: boolean()
  def item_use_pending?(%__MODULE__{pending: pending}, key) do
    Enum.any?(pending, fn {_id, cast} -> match?(%{guid: ^key}, Map.get(cast, :item_use)) end)
  end

  @doc "CastResult codes used by this module."
  def cast_results do
    %{
      spell_unknown: @cast_result_spell_unknown,
      spell_cancelled: @cast_result_spell_cancelled,
      spell_already_casting: @cast_result_spell_already_casting,
      spell_global_cooldown: @cast_result_spell_global_cooldown,
      spell_cooldown: @cast_result_spell_cooldown,
      caster_movement: @cast_result_caster_movement,
      spell_no_charges: @cast_result_spell_no_charges
    }
  end

  @doc """
  Start casting. `unit` is the caster's entity (guid, position, rotation).
  `world` supplies a lookup for a spell's explicit target.
  Returns the new state and the actions to perform.
  """
  @spec cast(t(), request(), map(), integer(), world()) :: {t(), [action()]}
  def cast(%__MODULE__{} = caster, request, unit, now, world \\ %{}) do
    tier = Map.get(request, :tier, 1)
    client_cast_id = Map.get(request, :client_cast_id, 0)

    with {:ok, pressed} <- fetch_spell4(request, tier),
         {:ok, spell4} <- mechanic_alternate(pressed, unit, request),
         request = with_pressed(request, pressed, spell4),
         :ok <- check_held_charge(caster, spell4, request, now),
         {:ok, spell4, cast_request, threshold} <- threshold_step(caster, spell4, request, now),
         spell4 = apply_barrier_bonus(spell4, cast_request, unit),
         :ok <- check_threshold_costs(threshold, unit),
         :ok <- check_not_casting(caster, spell4, cast_request, threshold, now),
         :ok <- check_cast(caster, spell4, cast_request, unit, now, world) do
      cast_request =
        Map.put(cast_request, :confirm_cast, confirm_cast?(cast_request, pressed, spell4))

      {caster, cancel_actions} =
        if not user_initiated?(cast_request) and is_integer(Map.get(cast_request, :activate_unit)),
          do: cancel_pending_activation(caster, cast_request.activate_unit, unit),
          else: {caster, []}

      {caster, channel_actions} = end_channels(caster, spell4, cast_request, unit)

      cast_id = next_cast_id()
      {caster, actions} = start(caster, spell4, cast_request, unit, now, cast_id)
      {caster, charge_actions} = use_charge(caster, spell4, cast_request, now)

      threshold =
        case threshold do
          {:open_charge, s, rows} -> {:open_charge, s, rows, cast_request}
          {:open, s, rows} -> {:open, s, rows, cast_request}
          _ -> threshold
        end

      {caster, threshold_actions} = advance_threshold(caster, threshold, cast_id, unit, now)

      {caster,
       cancel_actions ++ channel_actions ++ actions ++ charge_actions ++ threshold_actions}
    else
      # A press while a ChargeRelease spell charges (a quick second tap, or the
      # zone's repeat of a held key): it keeps charging, and a release just
      # before it is called off.
      {:ignore, spell4_id} ->
        resume_charge(caster, spell4_id, unit, now)

      # A press of a spell the player is still casting (a double-tap of its key):
      # the cast goes on. The client's object for the press, if it made one, is
      # dropped by the refusal; a press with no client id (ClientCastSpellContinuous,
      # or the zone's repeat of a held key) is ignored without a word.
      {:already_casting, spell4_id} when client_cast_id > 0 ->
        result = cast_result(client_cast_id, spell4_id, @cast_result_spell_already_casting)
        release_parents(caster, [request], [result])

      {:already_casting, spell4_id} ->
        log_refused(unit, request, "already casting spell4 #{spell4_id}")
        {caster, []}

      # A press of another ability while a ChargeRelease spell is held (`check_held_charge/4`):
      # refused like a press mid-cast; a held key's resend (no client id) is dropped without a word.
      {:charging, spell4_id} when client_cast_id > 0 ->
        result = cast_result(client_cast_id, spell4_id, @cast_result_spell_already_casting)
        release_parents(caster, [request], [result])

      {:charging, spell4_id} ->
        log_refused(unit, request, "charging another spell, refused spell4 #{spell4_id}")
        {caster, []}

      :error ->
        log_refused(unit, request, "unknown spell")

        release_parents(caster, [request], [
          cast_result(client_cast_id, 0, @cast_result_spell_unknown)
        ])

      # An item use is refused on the global cooldown, not queued: the item is
      # consumed when the cast executes (BezgelorWorld.ItemUse).
      {:error, @cast_result_spell_global_cooldown, channel} ->
        log_refused(unit, request, "global cooldown (channel #{inspect(channel)})")

        if Map.get(request, :refuse_on_global_cooldown, false) do
          spell4_id = Map.get(request, :spell4_id, 0)

          release_parents(caster, [request], [
            cast_result(client_cast_id, spell4_id, @cast_result_spell_global_cooldown)
          ])
        else
          queue(caster, channel, request, now)
        end

      {:error, result, spell4_id} ->
        log_refused(
          unit,
          request,
          "CastResult 0x#{Integer.to_string(result, 16)} for spell4 #{spell4_id}"
        )

        release_parents(caster, [request], [cast_result(client_cast_id, spell4_id, result)])
    end
  end

  # A creature's own cast (a script's, its Moment of Opportunity proxy, a self cast)
  # that is refused or dropped says why at debug, since nothing else shows it.
  defp log_refused(%{type: :creature} = unit, request, why) do
    Logger.debug(
      "[Cast] creature #{Map.get(unit, :guid)} cast of #{inspect(Map.get(request, :spell4_id) || Map.get(request, :spell4_base_id))} refused: #{why}"
    )
  end

  defp log_refused(_unit, _request, _why), do: :ok

  @doc """
  A threshold spell's window may have expired: close it (ServerSpellThresholdClear)
  and start the spell's cooldown. Ignored if it was closed or reopened since.
  """
  @spec threshold_expired(t(), non_neg_integer(), integer()) :: {t(), [action()]}
  def threshold_expired(%__MODULE__{} = caster, spell4_id, now),
    do: threshold_expired(caster, spell4_id, nil, now)

  @doc """
  A threshold timer fired (`{:schedule_threshold, ...}`). A RapidTap window
  that expired closes. A ChargeRelease window advances to the stages it has
  reached (ServerSpellThresholdUpdate) and, at its end, is released at its
  current stage as if the key were let go (`unit` is the caster; without it
  the window just closes).
  """
  @spec threshold_expired(t(), non_neg_integer(), map() | nil, integer()) :: {t(), [action()]}
  def threshold_expired(%__MODULE__{} = caster, spell4_id, unit, now) do
    case Map.get(caster.thresholds, spell4_id) do
      %{kind: :charge, expires_at: expires_at} = open when expires_at <= now ->
        if unit,
          do: fire_charge(caster, open, unit, now),
          else: close_threshold(caster, open, now)

      %{kind: :charge, release_at: release_at} = open when is_integer(release_at) ->
        # The grace allows a re-press to resume charging, not a stage to advance after key-up.
        cond do
          now < release_at -> {caster, []}
          unit -> fire_charge(caster, open, unit, now)
          true -> close_threshold(caster, open, now)
        end

      %{kind: :charge} = open ->
        charge_tick(caster, open, unit, now)

      %{expires_at: expires_at} = open when expires_at <= now ->
        close_threshold(caster, open, now, unit)

      _ ->
        {caster, []}
    end
  end

  @release_grace 200

  @doc """
  The player let go of an ability's key (a cast packet with ButtonPressed
  false). A charging ChargeRelease spell of that Spell4Base fires at its
  last announced stage `@release_grace` ms later, unless a press of it comes first;
  anything else ignores it (NexusForever ignores releases). The base is the
  one the press named (the action bar's, which a Spell Surge alternate does
  not change), falling back to the cast spell's own base.

  The grace is a guard: a press of the spell that comes within it (a quick
  second tap) calls the release off and the spell keeps charging. The zone's
  repeats of a held key (`Zone.Instance`, `:held_cast`) stop at the release.
  """
  @spec release(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def release(%__MODULE__{} = caster, spell4_base_id, _unit, now) do
    case charge_of(caster, spell4_base_id) do
      {_id, %{release_at: release_at}} when is_integer(release_at) ->
        {caster, []}

      {id, open} ->
        open = Map.put(open, :release_at, now + @release_grace)

        {%{caster | thresholds: Map.put(caster.thresholds, id, open)},
         [{:schedule_threshold, @release_grace, id}]}

      nil ->
        {caster, []}
    end
  end

  @doc "Whether a ChargeRelease spell pressed with that Spell4Base is charging."
  @spec charging?(t(), non_neg_integer()) :: boolean()
  def charging?(%__MODULE__{} = caster, spell4_base_id),
    do: charge_of(caster, spell4_base_id) != nil

  defp charge_of(caster, spell4_base_id) do
    Enum.find(caster.thresholds, fn {_id, open} ->
      Map.get(open, :kind) == :charge and charge_base(open) == spell4_base_id
    end)
  end

  # The Spell4Base a charge was pressed with (the bar's): a Spell Surge
  # alternate has a base of its own, but the release names the pressed one.
  defp charge_base(open) do
    Map.get(open, :base_spell4_id) || Map.get(open.spell4, :base_spell_id)
  end

  # A cast that is the pressed spell's class-mechanic alternate (a Spell Surge version) remembers the spell
  # the press named: the action bar shows that one, so its cooldown is the one the client has to be told.
  defp with_pressed(request, %{id: id}, %{id: id}), do: request

  defp with_pressed(request, %{id: pressed_id}, _alternate),
    do: Map.put(request, :pressed_spell4_id, pressed_id)

  defp resume_charge(caster, spell4_id, unit, now) do
    case Map.get(caster.thresholds, spell4_id) do
      %{kind: :charge, release_at: release_at, expires_at: expires_at} = open
      when is_integer(release_at) and now < release_at and now < expires_at ->
        open = %{open | release_at: nil}
        caster = %{caster | thresholds: Map.put(caster.thresholds, spell4_id, open)}
        # A stage timer may have been ignored during key-up. Check it before another release.
        charge_tick(caster, open, unit, now)

      _ ->
        {caster, []}
    end
  end

  @doc """
  The held key of `spell4_base_id` came up: forget the casts its repeats
  (`held_resend`, see `Zone.Instance`) queued behind a global cooldown. A queued
  press of the player's own stays.
  """
  @spec drop_held_resends(t(), non_neg_integer()) :: t()
  def drop_held_resends(%__MODULE__{} = caster, spell4_base_id) do
    queued =
      Map.reject(caster.queued, fn {_channel, request} ->
        Map.get(request, :held_resend) == true and
          Map.get(request, :spell4_base_id) == spell4_base_id
      end)

    %{caster | queued: queued}
  end

  @doc """
  Should the repeat of the held key of `spell4_base_id` wait (`Zone.Instance`,
  `:held_cast`)? It does while a press of the player's own is queued behind a global
  cooldown, or while the bar of a cast of another ability is still running (a cast
  that is no proxy or threshold step of another: `root_spell4_id` 0): a repeat would
  take the queued press's place, or start a cast that cuts the other one short. The
  held ability's own cast is left to `cast/4`, which knows its taps and charges.
  """
  @spec held_repeat_waits?(t(), non_neg_integer(), integer()) :: boolean()
  def held_repeat_waits?(%__MODULE__{} = caster, spell4_base_id, now) do
    Enum.any?(caster.queued, fn {_channel, request} -> Map.get(request, :held_resend) != true end) or
      Enum.any?(caster.pending, fn {_id, cast} ->
        Map.get(cast.spell4, :base_spell_id) != spell4_base_id and
          Map.get(cast, :root_spell4_id, 0) == 0 and
          Map.get(cast, :started_at, now) + CastMethod.duration(cast.spell4) > now
      end)
  end

  @effect_spell_force_remove 0x50

  @doc """
  Is the pressed spell (`spell4_base_id` at its `tier`, or `spell4_id`) a toggle, one
  press turning it on and the next one off? The zone does not repeat a toggle's held key
  (`Zone.Instance`, `:held_cast`): a repeat after the cooldown would turn it off again.

  No table names toggles; they are told by their rows (designed): every row but a
  SpellForceRemove runs under a prerequisite, and a row under a caster prerequisite
  removes, itself or through the spell it proxies, what the rows under another caster
  prerequisite put on: the spell's own Spell4Base, a spell they proxy, or a spell group
  of one. Among the player abilities that is Augmented Blade and Power Link (Warrior,
  the Spell4Base and its proxy "Spell Remove"), Spell Surge (Spellslinger, group 615,
  its buff) and the three Stealths (Stalker, "Stealth - Cancel" takes "Stealth - On"),
  at every tier. A spell that also does something unconditionally (Smackdown's counter,
  Quick Draw's refresh) is no toggle.
  """
  @spec toggle?(request()) :: boolean()
  def toggle?(request) do
    case fetch_spell4(request, Map.get(request, :tier, 1)) do
      {:ok, spell4} -> toggle_rows?(spell4, Store.get_spell4_effects(spell4.id))
      :error -> false
    end
  end

  defp toggle_rows?(spell4, rows) do
    Enum.all?(rows, &(effect_type(&1) == @effect_spell_force_remove or gated?(&1))) and
      Enum.any?(rows, fn row ->
        p = caster_prerequisite(row)

        p > 0 and
          (turns_off?(row, spell4, rows, p) or
             (effect_type(row) == @effect_proxy and
                Enum.any?(
                  Store.get_spell4_effects(Map.get(row, :dataBits00, 0)),
                  &turns_off?(&1, spell4, rows, p)
                )))
      end)
  end

  # A SpellForceRemove row under caster prerequisite `p` that takes what the rows under
  # another caster prerequisite put on (dataBits00 1 a group, 2 a Spell4, 3 a Spell4Base).
  defp turns_off?(row, spell4, rows, p) do
    on = Enum.filter(rows, &(caster_prerequisite(&1) not in [0, p]))
    off = Enum.filter(rows, &(caster_prerequisite(&1) == p))
    put_on = MapSet.difference(MapSet.new([spell4.id | proxied(on)]), MapSet.new(proxied(off)))
    object = Map.get(row, :dataBits01, 0)

    effect_type(row) == @effect_spell_force_remove and on != [] and
      case Map.get(row, :dataBits00, 0) do
        3 -> object == Map.get(spell4, :base_spell_id)
        2 -> object in put_on
        1 -> Enum.any?(put_on, &(object in Store.get_spell4_groups(&1)))
        _ -> false
      end
  end

  defp proxied(rows),
    do: for(row <- rows, effect_type(row) == @effect_proxy, do: Map.get(row, :dataBits00, 0))

  defp effect_type(row), do: Map.get(row, :effectType, 0)
  defp caster_prerequisite(row), do: Map.get(row, :prerequisiteIdCasterApply, 0) || 0

  defp gated?(row),
    do: caster_prerequisite(row) > 0 or (Map.get(row, :prerequisiteIdTargetApply, 0) || 0) > 0

  @doc "An ability charge's recharge timer fired (`{:schedule_recharge, ...}`)."
  @spec recharge(t(), non_neg_integer(), integer(), map() | nil) :: {t(), [action()]}
  def recharge(%__MODULE__{} = caster, base, now, tiers \\ nil) do
    with %{spell4_id: last} <- Map.get(caster.charges, base),
         {{:ok, spell4}, publish?} <- charge_recharge_spell(base, last, tiers) do
      {charges, actions} = Charges.recharge(caster.charges, spell4, now, publish?)
      {%{caster | charges: charges}, actions}
    else
      _ -> {caster, []}
    end
  end

  @doc "Restore pools carried through a map change before sending their entry counts."
  @spec resume_charges(t(), map(), map(), integer()) :: {t(), [action()]}
  def resume_charges(%__MODULE__{} = caster, charges, tiers, now) do
    {charges, actions} =
      Enum.reduce(charges, {charges, []}, fn {base, %{spell4_id: last}}, {charges, actions} ->
        case charge_recharge_spell(base, last, tiers) do
          {{:ok, spell4}, _} ->
            {charges, timer} = Charges.resume(charges, spell4, now)
            {charges, timer ++ actions}

          {:error, _} ->
            {Map.delete(charges, base), actions}
        end
      end)

    {%{caster | charges: charges}, actions}
  end

  defp charge_recharge_spell(_base, last, nil), do: {Store.get(:spells, last), true}

  defp charge_recharge_spell(base, last, tiers) do
    with {:ok, spell4} <- charge_rank(base, tiers),
         true <- Charges.max(spell4) > 0 do
      {{:ok, spell4}, true}
    else
      _ -> {Store.get(:spells, last), false}
    end
  end

  defp charge_rank(base, tiers), do: Store.get_spell4_for_tier(base, Map.get(tiers, base, 1))

  @doc "Apply a reward spell's unconditional self charge effects without starting a cast."
  @spec apply_charge_reward(t(), non_neg_integer(), map()) :: {t(), [action()]}
  def apply_charge_reward(%__MODULE__{} = caster, spell4_id, tiers) do
    mods =
      for %{targetFlags: 1} = effect <- Store.get_spell4_effects(spell4_id),
          not gated?(effect),
          mod = SupportEffects.charge_modifier(effect) do
        EffectCoverage.record(effect)
        mod
      end

    modify_charges(caster, mods, tiers)
  end

  defp modify_charges(caster, mods, tiers) do
    Enum.reduce(mods, {caster, []}, fn {:modify_charges, base, delta}, {caster, acc} ->
      case charge_rank(base, tiers) do
        {:ok, spell4} ->
          {charges, actions} = Charges.add(caster.charges, spell4, delta)
          {%{caster | charges: charges}, acc ++ actions}

        :error ->
          {caster, acc}
      end
    end)
  end

  @doc "Charges left on an ability (its maximum when unused, 0 without charges)."
  @spec charges_left(t(), map()) :: non_neg_integer()
  def charges_left(%__MODULE__{charges: charges}, spell4), do: Charges.count(charges, spell4)

  @doc """
  The global cooldown `channel` a queued cast was waiting for has ended: cast it
  (it's queued again if the global cooldown was extended meanwhile).
  """
  @spec cast_queued(t(), channel(), map(), integer(), world()) :: {t(), [action()]}
  def cast_queued(%__MODULE__{} = caster, channel, unit, now, world \\ %{}) do
    case Map.pop(caster.queued, channel) do
      {nil, _} ->
        {caster, []}

      {request, queued} ->
        caster = %{caster | queued: queued}

        # The attack may have changed cooldown channels. Don't let an old
        # default-attack press replace an ability queued on the new channel.
        if stale_default_attack?(request, unit),
          do: {caster, []},
          else: cast(caster, request, unit, now, world)
    end
  end

  defp stale_default_attack?(%{default_attack: normal, spell4_id: selected}, unit),
    do: DefaultAttack.for_cast(normal, unit) != selected

  defp stale_default_attack?(_request, _unit), do: false

  @doc "When global cooldown `channel` ends (nil if it isn't running)."
  @spec global_cooldown_until(t(), channel()) :: integer() | nil
  def global_cooldown_until(%__MODULE__{} = caster, channel \\ 0),
    do: Map.get(caster.global_cooldowns, channel)

  # -- thresholds ----------------------------------------------------------------

  # What a press of `spell4` casts: with its threshold window open, the next
  # Spell4Thresholds row's spell (parented to it); otherwise the spell itself,
  # opening a window if it's a threshold spell. Returns the threshold step to
  # apply once the cast starts.
  defp threshold_step(caster, spell4, request, now) do
    case Map.get(caster.thresholds, spell4.id) do
      %{kind: :charge} ->
        {:ignore, spell4.id}

      %{expires_at: expires_at, index: index, rows: rows} = open when expires_at > now ->
        row = Enum.at(rows, index)

        case Store.get(:spells, row.spell4IdToCast) do
          {:ok, next} ->
            tap =
              Map.merge(request, %{
                spell4_id: next.id,
                parent_spell4_id: spell4.id,
                root_spell4_id: spell4.id
              })

            {:ok, next, tap, {:advance, open}}

          :error ->
            :error
        end

      _ ->
        case thresholds(spell4) do
          [] ->
            {:ok, spell4, request, nil}

          rows ->
            if CastMethod.of(spell4) == CastMethod.charge_release(),
              do: {:ok, spell4, request, {:open_charge, spell4, rows}},
              else: {:ok, spell4, request, {:open, spell4, rows}}
        end
    end
  end

  defp thresholds(%{threshold_time: time} = spell4) when is_integer(time) and time > 0,
    do: Store.get_spell4_thresholds(spell4.id)

  defp thresholds(_spell4), do: []

  # A ChargeRelease press spends its first stage's Spell4Thresholds costs, so it
  # can't open a window it can't pay for (an innate cost's refusal).
  defp check_threshold_costs({:open_charge, spell4, [row | _]}, unit) do
    case Vital.check_costs(unit, threshold_costs(row, unit)) do
      :ok -> :ok
      {:error, vital} -> {:error, Vital.cast_result(vital, Map.get(unit, :class)), spell4.id}
    end
  end

  defp check_threshold_costs(_threshold, _unit), do: :ok

  defp threshold_costs(row, unit), do: row |> Vital.threshold_costs() |> Vital.scale_costs(unit)

  defp threshold_debits(unit, costs) do
    for %{vital: vital, amount: amount} <- costs,
        amount > 0,
        do: {:modify_vital, unit.guid, vital, -amount}
  end

  defp advance_threshold(caster, nil, _cast_id, _unit, _now), do: {caster, []}

  # ChargeRelease (Charged Shot 34718: stages after 0, 1000 and 1400 ms more,
  # 8200 ms at most): the window opens at stage 0 and a timer runs for each
  # later stage and for its end. The client counts the rows as its stages for
  # castMethod 7 and restarts its stage timer on each Update (0x1403bea90).
  defp advance_threshold(caster, {:open_charge, spell4, rows, request}, cast_id, unit, now) do
    open = %{
      kind: :charge,
      spell4: spell4,
      rows: rows,
      index: 0,
      opened_at: now,
      expires_at: now + spell4.threshold_time,
      request: Map.take(request, [:target_id, :client_cast_id]),
      base_spell4_id: Map.get(request, :spell4_base_id),
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      ability_cooldown?: ability_cooldown?(request),
      cast_id: cast_id,
      caster_guid: Map.get(unit, :guid)
    }

    caster = hold(caster, cast_id)

    cost_actions = threshold_debits(unit, threshold_costs(hd(rows), unit))

    next_stage =
      case stage_at(open, 1) do
        nil -> []
        at -> [{:schedule_threshold, at - now, spell4.id}]
      end

    {%{caster | thresholds: Map.put(caster.thresholds, spell4.id, open)},
     cost_actions ++
       [
         {:to_caster, :server_spell_threshold_start,
          encode(%ServerSpellThresholdStart{
            spell4_id: spell4.id,
            root_spell4_id: spell4.id,
            server_unique_id: cast_id
          })}
       ] ++ next_stage ++ [{:schedule_threshold, spell4.threshold_time, spell4.id}]}
  end

  defp advance_threshold(caster, {:open, spell4, rows, request}, cast_id, unit, now) do
    open = %{
      kind: :tap,
      spell4: spell4,
      request: request,
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      ability_cooldown?: ability_cooldown?(request),
      rows: rows,
      index: 0,
      expires_at: now + spell4.threshold_time,
      cast_id: cast_id,
      caster_guid: Map.get(unit, :guid)
    }

    caster = hold(caster, cast_id)

    {%{caster | thresholds: Map.put(caster.thresholds, spell4.id, open)},
     [
       {:to_caster, :server_spell_threshold_start,
        encode(%ServerSpellThresholdStart{
          spell4_id: spell4.id,
          root_spell4_id: spell4.id,
          server_unique_id: cast_id
        })},
       {:schedule_threshold, spell4.threshold_time, spell4.id}
     ]}
  end

  # The client shows threshold `index + 1` (stage 2 after the first tap).
  defp advance_threshold(caster, {:advance, open}, _cast_id, unit, now) do
    index = open.index + 1

    update =
      {:to_caster, :server_spell_threshold_update,
       encode(%ServerSpellThresholdUpdate{spell4_id: open.spell4.id, current_threshold: index})}

    if index >= length(open.rows) do
      {caster, clear} = close_threshold(caster, open, now, unit)
      {caster, [update | clear]}
    else
      open = %{open | index: index}
      {%{caster | thresholds: Map.put(caster.thresholds, open.spell4.id, open)}, [update]}
    end
  end

  # When a ChargeRelease window reaches stage `index`: each row's
  # thresholdDuration is the time from the previous stage (nil past the last).
  defp stage_at(%{rows: rows, opened_at: opened_at}, index) do
    if index < length(rows) do
      opened_at +
        (rows
         |> Enum.take(index + 1)
         |> Enum.map(&(Map.get(&1, :thresholdDuration, 0) || 0))
         |> Enum.sum())
    end
  end

  # Advance a charging window to the stages it has reached by `now`
  # (ServerSpellThresholdUpdate with the stage index; the client shows index + 1).
  # Each reached stage must be paid before the next one is considered.
  defp charge_tick(caster, _open, nil, _now), do: {caster, []}

  defp charge_tick(caster, open, unit, now) do
    {index, _unit, debits} =
      open.rows
      |> Enum.drop(open.index + 1)
      |> Enum.reduce_while({open.index, unit, []}, fn row, {index, unit, debits} = acc ->
        costs = threshold_costs(row, unit)

        if stage_at(open, index + 1) <= now and Vital.check_costs(unit, costs) == :ok do
          actions = threshold_debits(unit, costs)
          unit = Enum.reduce(actions, unit, &project_threshold_debit/2)
          {:cont, {index + 1, unit, Enum.reverse(actions, debits)}}
        else
          {:halt, acc}
        end
      end)

    if index == open.index do
      {caster, []}
    else
      open = %{open | index: index}

      # Do not repeatedly schedule a past-due stage we couldn't pay for.
      next =
        case stage_at(open, index + 1) do
          at when is_integer(at) and at > now -> [{:schedule_threshold, at - now, open.spell4.id}]
          _ -> []
        end

      {%{caster | thresholds: Map.put(caster.thresholds, open.spell4.id, open)},
       Enum.reverse(debits) ++
         [
           {:to_caster, :server_spell_threshold_update,
            encode(%ServerSpellThresholdUpdate{
              spell4_id: open.spell4.id,
              current_threshold: index
            })}
         ] ++ next}
    end
  end

  # The zone applies the actual debits after this call returns. Account for
  # them in any other due stage checks within this same call.
  defp project_threshold_debit({:modify_vital, _, vital, delta}, unit) do
    vitals = Map.get(unit, :vitals, %{})
    properties = Map.get(unit, :properties) || %{}

    case Vital.modify(vitals, properties, vital, delta, Map.get(unit, :class)) do
      {:changed, vitals, _, _} -> Map.put(unit, :vitals, vitals)
      :unchanged -> unit
    end
  end

  # Release only the stage already paid for and shown on the cast bar.
  # The stage spell is parented to the root and has no global cooldown of its own.
  defp fire_charge(caster, open, unit, now) do
    row = Enum.at(open.rows, open.index)

    # Closed first, so the stage cast isn't taken for another press.
    {caster, close_actions} = close_threshold(caster, open, now, unit)

    request =
      Map.merge(open.request, %{
        spell4_id: row.spell4IdToCast,
        parent_spell4_id: open.spell4.id,
        root_spell4_id: open.spell4.id,
        ignore_global_cooldown: true
      })

    {caster, cast_actions} = cast(caster, request, unit, now)
    {caster, cast_actions ++ close_actions}
  end

  # Close a window: ThresholdClear (ProcessCooldown) and the spell's cooldown,
  # which threshold spells start here rather than on their first execution.
  # The root cast's own auras last while the window is open: Charged Shot's
  # until-removed Fluff on the caster (34718, flag 0x2, no duration) would
  # otherwise hold its Finish for good, and the client stays in the charge
  # pose until the Finish (which ends the buffs its ServerSpellGo listed).
  defp close_threshold(caster, open, now, unit \\ nil) do
    {caster, clear} = clear_threshold(caster, open, now, unit)
    {caster, finish} = release_hold(caster, Map.get(open, :cast_id))
    auras = window_auras(caster, open)
    check = if auras == [], do: [], else: [{:schedule_finish, 0, open.cast_id}]
    {caster, clear ++ auras ++ check ++ finish}
  end

  defp clear_threshold(caster, open, now, unit) do
    spell4 = open.spell4
    caster = %{caster | thresholds: Map.delete(caster.thresholds, spell4.id)}

    clear =
      {:to_caster, :server_spell_threshold_clear,
       encode(%ServerSpellThresholdClear{spell4_id: spell4.id, process_cooldown: true})}

    {caster, cooldown_actions} =
      start_cooldown(caster, spell4, now, unit, open, :after_threshold_clear)

    {caster, [clear | cooldown_actions]}
  end

  # The root's auras on its caster last only while its window is open.
  defp window_auras(caster, %{cast_id: cast_id, caster_guid: guid})
       when is_integer(cast_id) and is_integer(guid) do
    case Map.get(caster.finishing, cast_id) do
      %{aura_targets: [_ | _]} ->
        [{:remove_auras, guid, {:cast_id, cast_id}, :removed, []}]

      _ ->
        []
    end
  end

  defp window_auras(_caster, _open), do: []

  # The spell's own cooldown, scaled by the caster's CooldownReductionModifier (UnitProperty2 136,
  # default 1.0: a multiplier on the cooldown time; the 18 AMPs that carry it add -0.05 per rank).
  # This applies to personal and eligible shared cooldowns, not global cooldowns or charge
  # recharge. A cooldown scaled to zero starts none. Without a unit, use the table value.
  @property_cooldown_reduction 136

  defp start_cooldown(
         caster,
         spell4,
         now,
         unit,
         %{ability_cooldown?: ability_cooldown?, pressed_spell4_id: pressed_id},
         packet_timing
       ) do
    factor = if unit, do: Vital.property_factor(unit, @property_cooldown_reduction), else: 1.0
    cooldown = round((Map.get(spell4, :cooldown) || 0) * factor)

    # Selector 3 matches the source Spell4 of both timer types, not the timer key.
    groups =
      if ability_cooldown? or map_size(caster.shared_cooldown_resets) > 0,
        do: Store.get_spell4_cooldown_ids(spell4.id),
        else: []

    reset? = Enum.any?(groups, &active?(caster.shared_cooldown_resets[&1], now))
    modifiers = if reset?, do: [], else: CooldownModifier.active_for(unit, spell4.id, now)
    personal = CooldownModifier.starting_time(cooldown, modifiers)

    {caster, actions} =
      if personal > 0 and not reset? do
        wire_ms =
          cooldown_packet_time(packet_timing, caster.cooldowns[spell4.id], now, cooldown, personal)

        # The action bar shows a surged spell's pressed id. Mirror the personal
        # cooldown there and keep the link for subsequent cooldown modifiers.
        {cooldowns, links, actions} =
          if is_integer(pressed_id) and pressed_id != spell4.id do
            pressed_base =
              if CooldownModifier.active_for(unit, pressed_id, now) == modifiers,
                do: cooldown,
                else: personal

            pressed_ms =
              cooldown_packet_time(packet_timing, caster.cooldowns[pressed_id], now, pressed_base, personal)

            {Map.put(caster.cooldowns, pressed_id, now + personal),
             Map.put(caster.cooldown_links, spell4.id, pressed_id), [cooldown_action(pressed_id, pressed_ms)]}
          else
            {caster.cooldowns, Map.delete(caster.cooldown_links, spell4.id), []}
          end

        {%{caster | cooldowns: Map.put(cooldowns, spell4.id, now + personal), cooldown_links: links},
         [cooldown_action(spell4.id, wire_ms) | actions]}
      else
        {caster, []}
      end

    if ability_cooldown? and not reset? do
      uses_reduction = Store.get_spell4_aura(spell4.id)[:sharedCooldownUsesReduction]

      {shared, packets} =
        for id <- groups,
            base_ms = shared_cooldown_time(id, cooldown, factor, uses_reduction),
            ms = CooldownModifier.starting_time(base_ms, modifiers),
            ms > 0,
            reduce: {caster.shared_cooldowns, []} do
          {shared, packets} ->
            {_, until} = Map.get(shared, id, {nil, nil})
            wire_ms = cooldown_packet_time(packet_timing, until, now, base_ms, ms)

            {Map.put(shared, id, {spell4.id, now + ms}),
             [cooldown_action(spell4.id, wire_ms, id) | packets]}
        end

      {%{caster | shared_cooldowns: shared}, actions ++ Enum.reverse(packets)}
    else
      {caster, actions}
    end
  end

  # Build 16042 (0x14046b2d0): only spells tagged 1, 2 or 7 scale
  # the shared duration or fall back to the personal timer for a zero row.
  # Legacy rows without the flag retain their personal-only cooldown behavior.
  defp shared_cooldown_time(id, personal, factor, uses_reduction) do
    case {Store.get_spell_cooldown_time(id), uses_reduction} do
      {0, true} -> personal
      {ms, true} when is_integer(ms) -> trunc(ms * factor)
      {ms, false} when is_integer(ms) -> ms
      _ -> 0
    end
  end

  # Build 16042's CooldownStart handler (0x14046a3d0) applies lasting modifiers
  # when creating a timer, so send the base duration for a fresh pre-Go start.
  # Running timers take the authoritative duration without applying the aura
  # again. ThresholdClear predicts its timers before we send their updates.
  defp cooldown_packet_time(:before_go, until, now, base_ms, ms),
    do: if(active?(until, now), do: ms, else: base_ms)

  defp cooldown_packet_time(:after_threshold_clear, _until, _now, _base_ms, ms), do: ms

  defp cooldown_action(spell4_id, ms, shared_id \\ nil) do
    {:to_caster, :server_spell_cooldown_start,
     encode(%ServerSpellCooldownStart{
       spell4_id: spell4_id,
       shared_cooldown_id: shared_id,
       time_remaining_ms: ms
     })}
  end

  # Queue a cast blocked by global cooldown `channel`. Only the first queued
  # cast schedules the wake-up; later presses replace the request.
  defp queue(caster, channel, request, now) do
    actions =
      if Map.has_key?(caster.queued, channel),
        do: [],
        else: [
          {:schedule_queued, max((caster.global_cooldowns[channel] || now) - now, 0), channel}
        ]

    {%{caster | queued: Map.put(caster.queued, channel, request)}, actions}
  end

  @doc """
  Run the next execution of a pending cast (its cast time, pulse or phase
  came). `unit` is the caster (a `BezgelorWorld.Spell.Unit` map, or at least
  guid, position and rotation); `world` supplies the units it can hit.

  A single execution ends the cast. A channel pulse or a multiphase phase
  schedules the next one; the last sends ServerSpellFinish. A pulse whose
  cost the caster can't pay ends the cast (ServerSpellInterrupted1 with the
  vital's CastResult).
  """
  @spec execute(t(), pos_integer(), map(), integer(), world()) :: {t(), [action()]}
  def execute(%__MODULE__{} = caster, cast_id, unit, now, world \\ %{}) do
    case Map.get(caster.pending, cast_id) do
      # Cancelled or already executed.
      nil ->
        {caster, []}

      # A client-side interaction nobody answered by its time limit: it fails. (The
      # open window's timer, when the client's start answer moved the limit, changes nothing.)
      %{csi: :waiting} = cast ->
        if now >= Map.get(cast, :csi_deadline, 0) do
          log_ended(unit, cast_id, cast, "its client-side interaction got no answer in time")

          drop(
            caster,
            cast_id,
            cast,
            ended_early(cast_id, @cast_result_csi_fail, Map.get(unit, :guid))
          )
        else
          {caster, []}
        end

      # A creature that died or gave up the fight (evading) while casting:
      # the cast goes with it, rather than landing from a corpse or on a
      # player it has leashed away from.
      cast ->
        if Map.get(unit, :type) == :creature and
             (Map.get(unit, :alive?) == false or Map.get(unit, :evading?) == true),
           do: drop(caster, cast_id, cast, []),
           else: execute_step(caster, cast_id, cast, unit, now, world)
    end
  end

  # A cast that ends without running to its end (failed, cancelled, interrupted, its
  # creature gone): out of the pending casts, and no longer keeping the cast that
  # proxied it from its ServerSpellFinish.
  defp drop(caster, cast_id, cast, actions) do
    {caster, release} =
      release_child(
        %{caster | pending: Map.delete(caster.pending, cast_id)},
        Map.get(cast, :parent_cast_id)
      )

    {caster, actions ++ release ++ field_unit_gone(cast)}
  end

  # A cast that placed its own field unit (Spell.FieldUnit) takes it away when it ends: at its
  # ServerSpellFinish, or when it ends without running to its end. (`entry` is a cast or its
  # `finishing` entry.)
  defp field_unit_gone(%{owns_field_unit: true, field_unit: %{guid: guid}}),
    do: [{:despawn_field_unit, guid}]

  defp field_unit_gone(%{field_unit: guid}) when is_integer(guid),
    do: [{:despawn_field_unit, guid}]

  defp field_unit_gone(_entry), do: []

  defp owned_field_unit(%{owns_field_unit: true, field_unit: %{guid: guid}}), do: guid
  defp owned_field_unit(_cast), do: nil

  # A player's press of a spell (Spell4Base) whose cast bar is still running
  # doesn't cast it again, and never cancels the cast under way: a cast can't
  # interrupt itself (bez-ykw, and the owner's double-tapped Telekinetic Strike
  # and hoverboard summon). The client refuses such a press itself with
  # SpellAlreadyCasting (WildStar64.exe 0x1403afb10: while the caster's current
  # cast has more time left than the queue window, else Queued), so a press
  # that reaches us mid-cast is refused the same way. Checked before the global
  # cooldown, which the cast started: a press queued behind it would replay
  # later and cast the spell a second time.
  #
  # Once the bar has run (an instant cast at once; a cast waiting only for its
  # effect delay) the client counts the cast as done, and so does this check:
  # the press goes on to the usual checks (the auto-attack's held-button
  # resends queue behind its own global cooldown channel) and the earlier cast
  # still lands.
  #
  # Not for the cast methods whose presses belong to the cast
  # (`CastMethod.repress_belongs_to_cast?/1`: RapidTap's next tap, ChargeRelease's
  # held key), a press that threshold_step/4 turned into a threshold step, or
  # casts the player didn't start (proxies, procs, activations).
  defp check_not_casting(caster, spell4, request, threshold, now) do
    base = Map.get(spell4, :base_spell_id)

    casting? =
      user_initiated?(request) and is_nil(threshold) and is_integer(base) and
        not CastMethod.repress_belongs_to_cast?(spell4) and
        Enum.any?(caster.pending, fn {_id, cast} ->
          Map.get(cast.spell4, :base_spell_id) == base and
            Map.get(cast, :started_at, now) + CastMethod.duration(cast.spell4) > now
        end)

    if casting?, do: {:already_casting, spell4.id}, else: :ok
  end

  # Check the original press before turning it into a threshold step. Item uses,
  # generated casts and a released charge's parented stage are not new presses.
  defp check_held_charge(caster, spell4, request, now) do
    pressed_base = Map.get(request, :spell4_base_id) || Map.get(spell4, :base_spell_id)

    if user_initiated?(request) and Map.get(request, :parent_spell4_id, 0) in [0, nil] and
         is_nil(Map.get(request, :item_use)) do
      another_held? =
        Enum.any?(caster.thresholds, fn {_id, open} ->
          open.kind == :charge and charge_base(open) != pressed_base and
            is_nil(Map.get(open, :release_at)) and open.expires_at > now
        end)

      if another_held? do
        {:charging, spell4.id}
      else
        # The held key belongs to the root it opened, even if a rank or Spell
        # Surge change would now resolve it to a different Spell4.
        case charge_of(caster, pressed_base) do
          {id, _open} -> {:ignore, id}
          nil -> :ok
        end
      end
    else
      :ok
    end
  end

  # A new activation replaces the activation cast still in flight (or CSI window open),
  # whatever its unit: one press can't count twice, a unit's effects (a summoned mount)
  # can't run twice, and clicking five survivors doesn't start five casts that all finish.
  defp cancel_pending_activation(%__MODULE__{pending: pending} = caster, _unit_id, unit) do
    {cancelled, kept} =
      Enum.split_with(pending, fn {_id, cast} ->
        # (An instant cast only waits for its own scheduling: a click right after it is
        # another click, not a replacement.)
        is_integer(Map.get(cast, :activate_unit)) and
          (cast.spell4.cast_time > 0 or Map.get(cast, :csi) == :waiting)
      end)

    for {id, cast} <- cancelled, do: log_ended(unit, id, cast, "a new activation replaced it")

    actions =
      Enum.flat_map(cancelled, fn {id, _cast} ->
        ended_early(id, @cast_result_spell_cancelled, Map.get(unit, :guid))
      end)

    {%{caster | pending: Map.new(kept)}, actions}
  end

  @doc """
  The client answered a ClientSideInteraction cast (castMethod 5:
  ClientSpellClientSideInteraction after the yes/no or minigame window that
  ServerSpellStart opened, client 0x14053dd00; `answer` is
  `BezgelorWorld.Zone.ClientSideInteractions.answer/1`'s):

    * `:started` (3): the interaction is under way and its result follows. The
      cast keeps waiting, now within the interaction's own time limit
      (`ClientSideInteractions.time_limit/1`: the row's duration and a grace),
      or the designed open-window limit when the row has none;
    * `:succeeded` (1): the cast executes (ServerSpellGo, its effects; for a
      unit's activate spell its Activate effect makes the activation count,
      `{:unit_activated, player, unit}`);
    * `:failed` (0): it ends with ServerSpellInterrupted1 (ClientSideInteractionFail);
    * `:cancelled` (2, before it started): it ends with ServerSpellInterrupted1
      (SpellCancelled: our choice of result; the client has closed its window).
  """
  @spec client_side_interaction(
          t(),
          pos_integer(),
          ClientSideInteractions.answer(),
          map(),
          integer(),
          world()
        ) :: {t(), [action()]}
  def client_side_interaction(%__MODULE__{} = caster, cast_id, answer, unit, now, world \\ %{}) do
    case {Map.get(caster.pending, cast_id), answer} do
      # The client starts an interaction once (0x140779a70).
      {%{csi: :waiting, csi_started_at: _}, :started} ->
        {caster, []}

      {%{csi: :waiting} = cast, :started} ->
        limit = ClientSideInteractions.time_limit(cast.spell4) || @csi_open_limit_ms
        cast = Map.merge(cast, %{csi_started_at: now, csi_deadline: now + limit})

        Logger.debug(
          "[Cast] #{player_guid(unit)} cast #{cast_id} (spell4 #{cast.spell4.id}): its client-side " <>
            "interaction started, the result is due within #{limit} ms"
        )

        {%{caster | pending: Map.put(caster.pending, cast_id, cast)},
         [{:schedule, limit, cast_id}]}

      {%{csi: :waiting} = cast, :succeeded} ->
        cast = %{cast | csi: :done}
        caster = %{caster | pending: Map.put(caster.pending, cast_id, cast)}
        execute_step(caster, cast_id, cast, unit, now, world)

      {%{csi: :waiting} = cast, :cancelled} ->
        log_ended(
          unit,
          cast_id,
          cast,
          "its client-side interaction was cancelled before it started"
        )

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_spell_cancelled, Map.get(unit, :guid))
        )

      {%{csi: :waiting} = cast, :failed} ->
        log_ended(unit, cast_id, cast, "its client-side interaction failed")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_csi_fail, Map.get(unit, :guid))
        )

      _ ->
        {caster, []}
    end
  end

  defp execute_step(caster, cast_id, cast, unit, now, world) do
    spell4 = cast.spell4
    steps = Map.get(cast, :steps, [%{at: 0, phase: -1}])
    index = Map.get(cast, :step, 0)
    step = Enum.at(steps, index)
    last? = index >= length(steps) - 1 and not repeats?(cast)

    cond do
      index == 0 and target_gone?(cast, unit, world) ->
        log_ended(unit, cast_id, cast, "its target #{cast.target_id} is gone")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_target_unknown, Map.get(unit, :guid))
        )

      index == 0 and Map.get(cast, :user_initiated) == true and
          Pets.bot_summon_blocked?(unit, spell4.id) ->
        # Another summon took the last slot after both casts started.
        drop(
          caster,
          cast_id,
          cast,
          ended_early(cast_id, @cast_result_prereq_caster_cast, unit.guid)
        )

      true ->
        execute_paid_step(
          caster,
          cast_id,
          cast,
          unit,
          now,
          world,
          spell4,
          steps,
          index,
          step,
          last?
        )
    end
  end

  # A cast whose last execution runs again every `repeat_ms` (`start/6`).
  defp repeats?(%{repeat_ms: ms}) when is_integer(ms) and ms > 0, do: true
  defp repeats?(_cast), do: false

  # A held cast's Go (`repeat_ms`). With `quiet_repeats` an execution after the first that strikes nobody sends none: each
  # Go is a new execution on the client, which starts the spell's visuals on the caster again, and a Botherbot's Smashy,
  # held on every 250 ms, restarted four times a second (guess: that this is what kept its spin from showing as it ran;
  # Scripts.ProtogamesAcademy.Botherbot). An execution that strikes someone still sends its Go, for its hits.
  defp go_packet(%{quiet_repeats: true, went: true}, [], _go), do: []
  defp go_packet(_cast, _hit, go), do: [{:to_all, :server_spell_go, go}]

  # The unit the cast was aimed at is no longer in the world (it despawned, left or was removed
  # while the cast went off): the cast fails with TargetUnknown and none of its effects run, not
  # even those aimed at the caster (a quest item's QuestAdvanceObjective on the player counted a
  # Dominion Analyst the railgun had already despawned, Q3769). Without a world lookup (pure
  # tests) the target is taken as there.
  # (A cast's field unit is never gone while the cast runs: Spell.FieldUnit.)
  defp target_gone?(%{field_unit: %{guid: id}, target_id: id}, _unit, _world), do: false

  defp target_gone?(cast, unit, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit) do
      lookup.(id) == nil
    else
      _ -> false
    end
  end

  defp execute_paid_step(
         caster,
         cast_id,
         cast,
         unit,
         now,
         world,
         spell4,
         steps,
         index,
         step,
         last?
       ) do
    case pay(cast, step, unit) do
      {:error, vital} ->
        log_ended(unit, cast_id, cast, "the caster can't pay vital #{vital}")

        drop(
          caster,
          cast_id,
          cast,
          ended_early(
            cast_id,
            Vital.cast_result(vital, Map.get(unit, :class)),
            Map.get(unit, :guid)
          )
        )

      {:ok, cost_actions, emm} ->
        pending =
          if last?,
            do: Map.delete(caster.pending, cast_id),
            else:
              Map.put(
                caster.pending,
                cast_id,
                %{cast | step: min(index + 1, length(steps) - 1)} |> Map.put(:went, true)
              )

        caster = %{caster | pending: pending}

        # Threshold spells start their cooldown when their window closes;
        # others on their first execution.
        {caster, cooldown_actions} =
          if index == 0 and thresholds(spell4) == [],
            do: start_cooldown(caster, spell4, now, unit, cast, :before_go),
            else: {caster, []}

        # Player telegraphs are placed at execution, at the caster's current
        # position and facing (NexusForever SelectTargets -> InitialiseTelegraphs);
        # a creature's were placed when its cast started.
        # A repeating cast's are placed again at each execution, where its caster now faces: a Fire Totem turns
        # while it holds its cone on (`repeat_ms`).
        telegraphs =
          cond do
            repeats?(cast) ->
              telegraphs(spell4, placed_unit(unit, cast), Map.get(cast, :ground_position))

            origin = Map.get(cast, :pre_move_origin) ->
              pre_move_telegraphs(spell4, unit, origin, Map.get(cast, :ground_position))

            true ->
              Map.get(cast, :telegraphs) ||
                telegraphs(spell4, placed_unit(unit, cast), Map.get(cast, :ground_position))
          end

        # A multiphase spell's telegraphs, like its effects, belong to phases
        # (TelegraphDamage.phaseFlags: Static Wave's ring closing in a step per
        # second, Thunder Cross's X growing outwards).
        telegraphs =
          Enum.filter(telegraphs, &CastMethod.in_phase?(&1.telegraph_damage, step.phase))

        {targets, missed} = select_targets(cast, unit, telegraphs, world, step.phase)

        # False Retreat's Return takes the caster's own marker (Spell.DesignedLinks).
        {targets, marker} = with_marker(targets, spell4, cast, unit, world)

        if Map.get(cast, :telegraphs) && Map.get(unit, :type) == :creature,
          do: log_telegraph_hit(unit, cast_id, cast, telegraphs, targets, world)

        log_zero_targets(spell4, unit, targets, step.phase, emm, {telegraphs, world})

        # A player whose execution strikes a hostile unit is in combat from that hit on
        # (`strikes?/5`), and so are the casts it sets off, whenever they execute.
        engaged? =
          Map.get(cast, :engaged, false) or strikes?(unit, spell4, targets, step.phase, emm)

        unit = if engaged?, do: Map.put(unit, :in_combat?, true), else: unit

        # ... and the cast's later executions too (Pulse Blast's last hit reaches 13 m, its
        # first 29 m).
        caster =
          if engaged? and not last?,
            do: update_in(caster.pending[cast_id], &Map.put(&1, :engaged, true)),
            else: caster

        params = %{
          taxi_node: Map.get(cast, :taxi_node),
          visual_only: Map.get(cast, :visual_only, false),
          phase: step.phase,
          emm: emm,
          root_spell4_id: root_spell4_id(cast, spell4),
          periodic_origin: Map.get(cast, :periodic_origin, false),
          lethal_crit_group: Map.get(cast, :lethal_crit_group),
          announce_cast_id: if(Map.get(cast, :kind, :single) == :single, do: cast_id),
          go_shift: Map.get(cast, :go_shift, 0),
          aura_duration_ms: Map.get(cast, :aura_duration_ms),
          ground_position: Map.get(cast, :ground_position)
        }

        {targets, effect_actions, proxies} = execute_effects(spell4, unit, targets, world, params)
        proxies = proxies ++ ground_proxies(spell4, cast, targets, unit, params)
        proxies = at_marker(proxies, marker)

        effect_actions =
          Enum.map(effect_actions, fn
            {:apply_aura, target, aura} ->
              {:apply_aura, target,
               aura
               |> Map.put(:cast_id, cast_id)
               # Whether the client keeps the cast while the aura lasts (`periodic_tick/3`).
               |> Map.put(:single_cast, Map.get(cast, :kind, :single) == :single)
               |> Tether.anchored(Map.get(cast, :origin_unit))
               # An unscripted creature's ability: the anchor unit its Tether names is placed (Zone.TetherAnchors).
               |> Tether.to_place(Map.get(cast, :place_tether_anchor, false))
               |> with_subdue_at(Map.get(cast, :subdue_at))}

            # The cast a pet came from (its root, through the proxies): Spectral Swarm's
            # three Proxy rows each cast the summon, and those pets stand together
            # (Zone.Pets.summon/3).
            {:summon_pet, owner, spec} ->
              {:summon_pet, owner,
               Map.put(spec, :cast_root, Map.get(cast, :activate_root) || cast_id)}

            action ->
              action
          end)

        effect_actions =
          effect_actions
          |> activation_actions(cast, spell4, unit, index)
          |> couple_fuel_tank_activation(spell4)

        {caster, effect_actions} = dedupe_activations(caster, cast_id, cast, effect_actions)

        {item_actions, effect_actions} =
          item_execution(cast, spell4, unit.guid, index, last?, effect_actions)

        # ModifySpellCooldown effects change the caster's own cooldowns. The
        # client applies the effect itself when ServerSpellGo lists it
        # (Spell.CooldownModifier), so the new cooldowns are sent after the Go:
        # sent before, the client would apply a reduction twice.
        {cooldown_mods, effect_actions} =
          Enum.split_with(effect_actions, fn
            {:modify_cooldown, _, _, _, _} -> true
            {:lasting_cooldown_modifier, _, _} -> true
            _ -> false
          end)

        carried = Map.get(cast, :restore_cooldown_auras, %{})
        {caster, before_restore, cooldown_changes} =
          modify_cooldowns(caster, cooldown_mods, carried, now)

        caster =
          if cooldown_mods == [],
            do: caster,
            else: remember_shared_cooldown_resets(caster, unit.guid, targets, now)

        # ModifyAbilityCharges effects change the caster's own charges.
        {charge_mods, effect_actions} =
          Enum.split_with(effect_actions, &match?({:modify_charges, _, _}, &1))

        {caster, charge_actions} =
          modify_charges(caster, charge_mods, Map.get(unit, :ability_tiers, %{}))

        modify_actions = charge_actions

        # Teleports go after ServerSpellGo: NexusForever's TeleportTo only
        # queues the map change, which happens after the cast has finished;
        # so does a summoned mount (added to the map at its next update).
        {teleports, effect_actions} =
          Enum.split_with(effect_actions, fn
            {tag, _, _} when tag in [:teleport, :summon_mount] -> true
            {:recall, _} -> true
            {:house_recall, _} -> true
            {:housing_escape, _} -> true
            _ -> false
          end)

        # Spells the tables don't link but the ability's tooltip does
        # (Spell.DesignedLinks: Pulse Blast's Volatility), at the last execution.
        designed =
          if last?, do: Enum.map(DesignedLinks.on_finish(spell4), &%{spell4_id: &1}), else: []

        # Barrier's proc row 228564 calls this self-removal spell on the next Crisis Wave.
        # Dispatch it for the successful modified cast only, not for a refused press.
        designed =
          if last? and Map.get(spell4, :barrier_bonus, false),
            do: [%{spell4_id: 87_439} | designed],
            else: designed

        # ... and Pounce with no foe in reach (DesignedLinks.unaimed/2, behind a switch).
        designed = designed ++ Enum.map(DesignedLinks.unaimed(spell4, proxies), &%{spell4_id: &1})

        # A single cast's last execution keeps its ServerSpellFinish until the casts it
        # proxies have finished (`schedule_finish/6`): they carry its cast id.
        tracked? = last? and Map.get(cast, :kind, :single) == :single
        parent = if tracked?, do: %{parent_cast_id: cast_id}, else: %{}

        # The builder a pacing default attack casts holds the attack's channel
        # (`paces_builder?/2`).
        parent =
          case Map.get(cast, :paces_channel) do
            nil -> parent
            channel -> Map.put(parent, :holds_channel, channel)
          end

        # Proxy effects: the caster casts the proxied spell with the target resolved
        # by the effect, which runs through the same loop (not
        # user-initiated, parented to this spell).
        {caster, proxy_actions, children} =
          (proxies ++ designed)
          # An Illusion's Removal that a later cast of Illusionary Blades has overtaken.
          |> Enum.reject(
            &BezgelorWorld.Spell.Illusion.early_removal?(Map.get(&1, :spell4_id), unit, now)
          )
          |> Enum.reduce({caster, [], 0}, fn proxied, {caster, acc, children} ->
            # A player's early Go (`go_shift`): the proxy still goes off when it did. The later
            # points of a ProxyLinearAE line (`spread_ms`) wait for any caster.
            own = Map.get(proxied, :proxy_delay_ms, 0) + Map.get(cast, :go_shift, 0)
            delay = if(delays_proxies?(unit), do: own, else: 0) + Map.get(proxied, :spread_ms, 0)

            request =
              proxied
              |> Map.drop([:proxy_effect_id, :proxy_delay_ms, :spread_ms])
              |> Map.merge(%{
                user_initiated: false,
                parent_spell4_id: spell4.id,
                root_spell4_id: root_spell4_id(cast, spell4),
                activate_root: Map.get(cast, :activate_root) || cast_id
              })
              |> Map.merge(parent)
              |> Map.put(:restore_cooldown_auras, carried)
              # The units a script's cast spares, its proxies spare too (Iruki's Meteor Fire field: 76271 proxies 76278,
              # whose periodic 76532 would otherwise go with whoever stood in it).
              |> Map.merge(
                if(Map.get(cast, :spared, []) != [], do: %{spared: cast.spared}, else: %{})
              )
              |> Map.merge(
                if(Map.get(cast, :keep_aura_open, false), do: %{keep_aura_open: true}, else: %{})
              )
              |> with_target_position(unit, world)
              |> with_ground_position(cast, unit)
              |> with_drawn_telegraphs(cast, unit)
              |> with_origin_unit(cast)
              |> with_pre_move_origin(spell4, unit, delay)
              |> then(
                &if(params.periodic_origin, do: Map.put(&1, :periodic_origin, true), else: &1)
              )
              |> Map.put(:lethal_crit_group, params.lethal_crit_group)
              |> then(&if(engaged?, do: Map.put(&1, :engaged, true), else: &1))

            if delay > 0 do
              {caster, acc ++ [{:delayed_cast, delay, request}], children + 1}
            else
              {caster, actions} = cast(caster, request, unit, now)
              started = if Enum.any?(actions, &match?({:schedule, _, _}, &1)), do: 1, else: 0
              {caster, acc ++ actions, children + started}
            end
          end)

        go =
          encode(%ServerSpellGo{
            server_unique_id: cast_id,
            primary_destination: Map.get(cast, :ground_position) || unit.position,
            target_infos:
              target_infos(
                targets,
                spell4,
                unit.guid,
                Map.get(cast, :go_shift, 0),
                Map.get(cast, :target_visuals, true)
              ),
            initial_positions: [initial_position(unit)],
            telegraph_positions: go_telegraph_positions(telegraphs, cast, unit),
            phase: step.phase
          })

        # (A ground cast's field unit is its point, not a unit it hit: Spell.FieldUnit.)
        hit =
          for t <- targets,
              t.unit.guid != unit.guid,
              not FieldUnit.field_unit?(t.unit),
              uniq: true,
              do: t.unit.guid

        # Create Projection (33665) only signals the quest script. Its Go-stage
        # hologram visuals (group 5493) are caster-bound. Keep the lifecycle and
        # quest credit, but show the hologram on the copy instead.
        go_actions = if spell4.id == 33_665, do: [], else: go_packet(cast, hit, go)

        {caster, next} =
          cond do
            not last? and index >= length(steps) - 1 ->
              {caster, [{:schedule, cast.repeat_ms, cast_id}]}

            not last? ->
              {caster, [{:schedule, max(Enum.at(steps, index + 1).at - step.at, 0), cast_id}]}

            Map.get(cast, :kind, :single) != :single ->
              {caster, release} = release_child(caster, Map.get(cast, :parent_cast_id))
              {caster, [finish_packet(cast_id) | release] ++ field_unit_gone(cast)}

            true ->
              schedule_finish(caster, cast_id, cast, spell4, effect_actions, children)
          end

        # Queue the capacity proxy before arming the heal that depends on it.
        {shield_heals, effect_actions} = Enum.split_with(effect_actions, &shield_heal_impact?/1)

        {caster,
         cost_actions ++
           actuator_spend_action(unit, spell4, cost_actions) ++
           item_actions ++
           cooldown_actions ++
           modify_actions ++
           effect_actions ++
           before_restore ++
           go_actions ++
           deflected(targets, cast_id) ++
           out_of_sight(missed, unit, root_spell4_id(cast, spell4)) ++
           cooldown_changes ++
           [{:spell_success, spell4.id, hit}] ++
           completed_action(last?, unit, spell4, hit) ++
           teleports ++ proxy_actions ++ shield_heals ++ next}
    end
  end

  # Items are used up at execution, not at cast start. A one-step item whose
  # only effect is a self-grant of ability progression must do both writes
  # together. Even a spell that produced no grant must not consume it.
  defp item_execution(%{item_use: use} = cast, spell4, guid, 0, last?, actions) when is_map(use) do
    case last? && Store.get_spell4_effects(spell4.id) do
      [%{effectType: type, targetFlags: @target_caster}]
      when type in [
             @effect_unlock_action_bar,
             @effect_unlock_inlaid_augment,
             @effect_give_ability_points,
             @effect_give_augment_power
           ] ->
        {grants, actions} = Enum.split_with(actions, &match?({:spec_grant, ^guid, _}, &1))

        grant =
          case grants do
            [{:spec_grant, ^guid, grant}] -> grant
            _ -> nil
          end

        request = %{spell4_id: spell4.id, client_cast_id: cast.client_cast_id}
        {[{:progression_item_used, use, grant, request}], actions}

      _ ->
        {[{:item_used, use}], actions}
    end
  end

  defp item_execution(_cast, _spell4, _guid, _index, _last?, actions), do: {[], actions}

  # The cast of a unit's activate spell (ClientActivateUnitCast, `activate_unit`): the
  # activation counts when the spell executes, not when the client asked. The quest steps
  # it takes count the unit once (`:quest_advance_by_unit`); a spell with no Activate
  # effect row (464 of the 8,658) credits the unit at its first execution instead.
  defp activation_actions(actions, %{activate_unit: unit_id}, _spell4, unit, index)
       when is_integer(unit_id) and unit_id > 0 do
    actions =
      Enum.map(actions, fn
        {:quest_advance_step, target, quest_id, objective, amount} when target == unit.guid ->
          {:quest_advance_by_unit, target, quest_id, objective, amount, unit_id}

        action ->
          action
      end)

    # The Activate row did not name the unit: the spell has none (464 of 8,658), or it
    # targets "yourself or an ally" (169; the unit named by the client is not the
    # spell's target then, `select_targets/4`).
    if index == 0 and not Enum.any?(actions, &(activation_target(&1) == unit_id)),
      do: actions ++ [{:unit_activated, unit.guid, unit_id}],
      else: actions
  end

  # A quest-gated item (Item2 quest2IdActivationRequired) used on a unit, the way "Use the Roll Call
  # Sheet to muster recruits" (4944, objective 7038) has the player use the item on each recruit: the
  # item's spell often has no Activate row (27237 of Item2 12573 has only a RavelSignal), so nothing
  # would ever say the unit was used. The item stands in for the unit's own activation: the unit is
  # credited at the cast's first execution, once, unless the spell's Activate row already named it.
  defp activation_actions(
         actions,
         %{item_use: %{item_id: item_id}, target_id: unit_id},
         %{id: spell4_id},
         unit,
         index
       )
       when is_integer(item_id) and is_integer(unit_id) and unit_id > 0 do
    actions = item_advances_by_unit(actions, spell4_id, item_id, unit.guid, unit_id)

    if index == 0 and Map.get(unit, :type) == :player and
         Store.item_quest_activation_required(item_id) > 0 and
         not Enum.any?(actions, &(activation_target(&1) == unit_id)),
       do: actions ++ [{:unit_activated, unit.guid, unit_id}],
       else: actions
  end

  defp activation_actions(actions, _cast, _spell4, _unit, _index), do: actions

  # A tank's proxy action owns its activation credit. If two arming casts finish
  # during the fuse, only the one the zone accepted may credit the shared tank.
  defp couple_fuel_tank_activation(actions, %{id: 34_728}) do
    case Enum.find(actions, &match?({:fuel_tank_blast, _}, &1)) do
      {:fuel_tank_blast, tank} -> Enum.reject(actions, &match?({:unit_activated, _, ^tank}, &1))
      nil -> actions
    end
  end

  defp couple_fuel_tank_activation(actions, _spell4), do: actions

  # The Loftite Railgun and Targeting Laser also advance their own objective
  # directly. Key that credit to the target, just like ordinary unit activation,
  # so both paths can run without counting that unit twice.
  defp item_advances_by_unit(actions, spell4_id, item_id, caster_guid, unit_id) do
    case item_advance_quest(spell4_id, item_id) do
      nil ->
        actions

      quest_id ->
        Enum.map(actions, fn
          {:quest_advance_step, ^caster_guid, ^quest_id, index, amount} ->
            {:quest_advance_by_unit, caster_guid, quest_id, index, amount, unit_id}

          action ->
            action
        end)
    end
  end

  # Reverse Polarity Beam (12635) shares 24501 but relies on generic activation.
  # The Railgun's separate credit for 3785 is not part of its own activation.
  defp item_advance_quest(24_501, item_id) when item_id in [6938, 12_639], do: 3769
  defp item_advance_quest(27_724, 12_689), do: 4982
  defp item_advance_quest(_spell4_id, _item_id), do: nil

  # One cast credits a unit once: the casts a spell proxies (`activate_root`) and a
  # channel's or multiphase cast's later executions repeat the Activate row (15 spells
  # have it only in a proxied child while the parent falls back; 78980 has it in both).
  @activated_kept 64

  defp dedupe_activations(caster, cast_id, cast, actions) do
    root = Map.get(cast, :activate_root) || cast_id

    {kept, activated} =
      Enum.reduce(actions, {[], caster.activated}, fn action, {acc, seen} ->
        case activation_target(action) do
          nil ->
            {[action | acc], seen}

          unit ->
            if {root, unit} in seen,
              do: {acc, seen},
              else: {[action | acc], [{root, unit} | seen]}
        end
      end)

    {%{caster | activated: Enum.take(activated, @activated_kept)}, Enum.reverse(kept)}
  end

  defp activation_target({:unit_activated, _player, unit}), do: unit
  defp activation_target({:unit_activated, _player, unit, _hide_delay}), do: unit
  defp activation_target(_action), do: nil

  # -- ServerSpellFinish (#392) -------------------------------------------------------

  # The client drops a spell object only on ServerSpellFinish (0x1403ee438 -> 0x14053e1b0
  # reason 8 -> 0x140561ad0), ServerSpellInterrupted, the last target's
  # ServerSpellBuffRemove, a failed ServerSpellCastResult or the caster's removal; it never
  # times one out. A Finish ends the spell on the client: reason 8 detaches its visual
  # effects without stopping them (0x14053ff40; only other reasons stop them, 0x14053fd20),
  # ends its flagged telegraphs and drops every target entry, and with them the buffs its
  # ServerSpellGo listed (the same 0x1407177b0 that ServerSpellBuffRemove runs per unit).
  # So a single cast gets its Finish after its last execution once its effects have run their
  # course (`finish_hold/1`), none of its auras is left on any unit, no threshold window it
  # opened is still open and the casts its Proxy effects started have finished (a precaution:
  # Leap's press, 0x4000000, keeps the caster's movement-controller flag set while it lasts,
  # 0x14053dd00 / 0x14053ff40, so the chain ends together after the landing). Channels and
  # multiphase casts keep theirs at their last execution.

  # Effects longer than this (ForcedMove dataBits03 reaches 180,000,000 ms in the tables)
  # don't keep a cast open; an aura of the cast still does (`finish_due/4`).
  @max_finish_hold 60_000
  # Re-check a cast's auras this long after the latest of them should have run out, and
  # this often while one lasts until removed.
  @aura_margin 100
  @aura_recheck_ms 30_000

  @doc """
  How long after its last execution a single cast's effects run (ms): the longest
  Spell4Effects delayTime + durationTime of its rows (for ForcedMove, delayTime + the move's
  time, dataBits03: Leap's jump 500 ms; its landing Proxy's delayTime 700 ms; for a row that
  lands as an aura only its delayTime, as `finish_due/4` waits for the aura), less the delay
  the execution already waited, at most #{@max_finish_hold} ms. 0 for an instant hit.
  """
  @spec finish_hold(map()) :: non_neg_integer()
  def finish_hold(spell4) do
    longest =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.map(&effect_span/1)
      |> Enum.max(fn -> 0 end)

    (longest - effect_delay(spell4)) |> max(0) |> min(@max_finish_hold)
  end

  @effect_forced_move 0x03

  defp effect_span(effect) do
    delay = Map.get(effect, :delayTime) || 0

    # A row that lands as an aura (crowd control, a buff, a DoT) is waited for through the
    # aura itself (`finish_due/4`), so a Knockdown the target resisted doesn't hold the cast.
    duration =
      if aura_row?(effect) or Map.get(effect, :effectType) in [Traps.type() | UnitEffects.types()],
        do: 0,
        else: Map.get(effect, :durationTime) || 0

    move =
      if Map.get(effect, :effectType) == @effect_forced_move,
        do: Map.get(effect, :dataBits03) || 0,
        else: 0

    delay + max(duration, move)
  end

  defp aura_row?(effect) do
    AuraEffects.handles?(effect) or
      (Map.get(effect, :effectType) in [@effect_damage, @effect_transference] and
         (Map.get(effect, :tickTime) || 0) > 0)
  end

  defp schedule_finish(caster, cast_id, cast, spell4, effect_actions, children) do
    aura_targets = for {:apply_aura, target, _aura} <- effect_actions, uniq: true, do: target

    impact_results =
      Enum.sum(
        for {:impact, _, _, landed, _} <- effect_actions, do: length(impact_result_ids(landed))
      )

    entry =
      caster.finishing
      |> Map.get(cast_id, new_finishing())
      |> Map.merge(%{
        due: false,
        aura_targets: aura_targets,
        children: children,
        impact_results: impact_results,
        parent: Map.get(cast, :parent_cast_id),
        field_unit: owned_field_unit(cast)
      })

    # A missile still in flight or a swing still on its way (Spell.HitTiming) holds the cast until
    # it lands.
    hold =
      Enum.max(
        [
          min(finish_hold(spell4) + Map.get(cast, :go_shift, 0), @max_finish_hold)
          | for({:impact, ms, _, _, _} <- effect_actions, do: min(ms, @max_finish_hold))
        ] ++ open_aura_hold(cast, spell4)
      )

    {%{caster | finishing: Map.put(caster.finishing, cast_id, entry)},
     [{:schedule_finish, hold, cast_id}]}
  end

  defp new_finishing, do: %{due: false, held: false, children: 0, parent: nil}

  # A cast asked to stay open for its aura's time (`keep_aura_open`): an Aura-method spell with a duration holds its
  # Finish that long, whoever holds its aura (none, when its script spares everyone).
  @cast_method_aura 10

  defp open_aura_hold(%{keep_aura_open: true}, spell4) do
    duration = Map.get(spell4, :duration) || 0

    if CastMethod.of(spell4) == @cast_method_aura and duration > 0 and duration < 0xFFFF_FFFF,
      do: [min(duration, @max_finish_hold)],
      else: []
  end

  defp open_aura_hold(_cast, _spell4), do: []

  @doc """
  A cast's `{:schedule_finish, ...}` timer fired. `auras_left.(guids)` says whether those
  units still hold an aura of this cast (the zone looks them up by the caster's guid and
  the cast id): `:none`, `{:until, monotonic_ms}` (the latest expiry) or `:indefinite`.
  With none left the cast is due: ServerSpellFinish to everyone, unless a threshold window
  it opened is still open (then when the window closes). Otherwise the timer is set again
  for when the auras should be gone.
  """
  @spec finish_due(
          t(),
          pos_integer(),
          ([non_neg_integer()] -> :none | {:until, integer()} | :indefinite),
          integer()
        ) ::
          {t(), [action()]}
  def finish_due(%__MODULE__{} = caster, cast_id, auras_left, now) do
    case Map.get(caster.finishing, cast_id) do
      %{aura_targets: targets} = entry ->
        case if(targets == [], do: :none, else: auras_left.(targets)) do
          :none -> finish_if_released(caster, cast_id, %{entry | due: true})
          {:until, at} -> {caster, [{:schedule_finish, max(at - now, 0) + @aura_margin, cast_id}]}
          :indefinite -> {caster, [{:schedule_finish, @aura_recheck_ms, cast_id}]}
        end

      _ ->
        {caster, []}
    end
  end

  @doc "Casts waiting for their ServerSpellFinish (cast id => state), for diagnostics and tests."
  @spec finishing(t()) :: %{pos_integer() => finishing()}
  def finishing(%__MODULE__{finishing: finishing}), do: finishing

  @doc false
  def impact_result_ids(actions) do
    for {kind, _, %{announce_cast_id: id}} <- actions,
        kind in [:resolve_hit, :resolve_health_heal],
        is_integer(id),
        do: id
  end

  @doc false
  def finish_impact_result(caster, cast_id) do
    case caster.finishing[cast_id] do
      %{impact_results: n} = entry when n > 0 ->
        finish_if_released(caster, cast_id, %{entry | impact_results: n - 1})

      _ ->
        {caster, []}
    end
  end

  # The client must retain the cast until its last impact result has been sent.
  defp finish_if_released(caster, cast_id, %{due: true, held: false, children: 0} = entry)
       when not is_map_key(entry, :impact_results) or :erlang.map_get(:impact_results, entry) == 0 do
    caster = %{caster | finishing: Map.delete(caster.finishing, cast_id)}
    {caster, release} = release_child(caster, Map.get(entry, :parent))
    {caster, [finish_packet(cast_id) | release] ++ field_unit_gone(entry)}
  end

  defp finish_if_released(caster, cast_id, entry),
    do: {%{caster | finishing: Map.put(caster.finishing, cast_id, entry)}, []}

  # A cast proxied by `parent` (a single cast's last execution) finished or was dropped.
  defp release_child(caster, nil), do: {caster, []}

  defp release_child(caster, parent) do
    case Map.get(caster.finishing, parent) do
      %{children: n} = entry ->
        finish_if_released(caster, parent, %{entry | children: max(n - 1, 0)})

      _ ->
        {caster, []}
    end
  end

  # A threshold window opened by `cast_id` (ServerSpellThresholdStart names the cast): the
  # cast stays until the window closes.
  defp hold(caster, cast_id) do
    entry = caster.finishing |> Map.get(cast_id, new_finishing()) |> Map.put(:held, true)
    %{caster | finishing: Map.put(caster.finishing, cast_id, entry)}
  end

  # The window closed: a cast that was due finishes now; one still running or waiting for
  # its auras goes on without the hold; one that never ran (cancelled) is forgotten.
  defp release_hold(caster, nil), do: {caster, []}

  defp release_hold(caster, cast_id) do
    case Map.get(caster.finishing, cast_id) do
      %{due: true} = entry ->
        finish_if_released(caster, cast_id, %{entry | held: false})

      # (a cast still running or waiting for its auras or proxies goes on)
      %{} = entry when is_map_key(entry, :aura_targets) or is_map_key(caster.pending, cast_id) ->
        {%{caster | finishing: Map.put(caster.finishing, cast_id, %{entry | held: false})}, []}

      _ ->
        {%{caster | finishing: Map.delete(caster.finishing, cast_id)}, []}
    end
  end

  defp finish_packet(cast_id),
    do: {:to_all, :server_spell_finish, encode(%ServerSpellFinish{server_unique_id: cast_id})}

  # A creature's cast ran to its end: its last execution (the one cast time, the last
  # channel pulse or the last multiphase phase) has run and nothing is pending. Scripts
  # hear it as `on_cast_completed`; a cast that was interrupted, cancelled or dropped
  # (the caster died or evaded) never gets here. Players' casts have no such listener.
  defp completed_action(true, %{type: :creature}, spell4, hit),
    do: [{:spell_completed, spell4.id, hit}]

  defp completed_action(_last?, _unit, _spell4, _hit), do: []

  # Fissure's next-spender refund needs a paid Actuator cost (client vital 18),
  # not a generated spell in the same group or an execution that did not pay.
  # Dispatch at payment, before the paid hit can end a duel and clear combat.
  @actuator_vital 18
  defp actuator_spend_action(%{type: :player}, spell4, costs) do
    if Enum.any?(costs, &match?({:modify_vital, _, @actuator_vital, _}, &1)),
      do: [{:actuators_spent, spell4.id}],
      else: []
  end

  defp actuator_spend_action(_unit, _spell4, _costs), do: []

  # What an execution costs: a single execution pays the spell's innate costs;
  # each channel pulse pays them again ("per tick", the client's channel cost
  # tooltip); a multiphase cast pays them in the phases its SpellPhase rows mark
  # (`CastMethod.cost_phases/1`: Runic Healing's four heals, 16 Focus each), or
  # once, in its first phase that runs an effect, when no phase is marked
  # (Bolt Caster's three bolts, 25 Volatility a cast). Returns the vital changes
  # and the EMM extra spent (nil without an EMM cost).
  defp pay(cast, step, unit) do
    costs =
      if BezgelorWorld.Spell.RunicHealing.tier_eight?(cast.spell4),
        do: cast_costs(cast.spell4, unit),
        else: Map.get(cast, :costs, [])

    cond do
      costs == [] ->
        {:ok, [], nil}

      Map.get(cast, :kind, :single) == :multiphase and not pays_in_phase?(cast, step.phase) ->
        {:ok, [], nil}

      true ->
        case Vital.check_costs(unit, costs) do
          :ok ->
            {spent, emm} = Vital.spend(unit, costs)

            {:ok,
             for(
               {vital, amount} <- spent,
               amount > 0,
               do: {:modify_vital, unit.guid, vital, -amount}
             ), emm}

          {:error, vital} ->
            {:error, vital}
        end
    end
  end

  @fluff 0x11

  defp pays_in_phase?(cast, phase) do
    case CastMethod.cost_phases(cast.spell4) do
      :first ->
        first =
          cast
          |> Map.get(:steps, [])
          |> Enum.map(& &1.phase)
          |> Enum.find(&phase_has_effects?(cast.spell4, &1))

        phase == first

      phases ->
        phase in phases
    end
  end

  defp phase_has_effects?(spell4, phase) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.any?(&(Map.get(&1, :effectType, 0) != @fluff and CastMethod.in_phase?(&1, phase)))
  end

  @doc """
  ModifySpellCooldown on a unit other than the caster (`{:modify_cooldown_of, ...}` from
  `Spell.SupportEffects`): the unit's own running cooldowns change, as the caster's do for its own
  rows. Returns the caster and the ServerSpellCooldownStart packets for its client.
  """
  @spec modify_cooldown(t(), {integer(), integer(), integer(), float()}, integer()) :: {t(), list()}
  def modify_cooldown(%__MODULE__{} = caster, {selector, id, mode, value}, now) do
    {caster, before, after_go} =
      modify_cooldowns(caster, [{:modify_cooldown, selector, id, mode, value}], %{}, now)

    {caster, before ++ after_go}
  end

  # Finite ModifySpellCooldown resets to zero belong to the caster, not the
  # tap window. Keep the longest surviving reset when their lifetimes overlap.
  defp remember_shared_cooldown_resets(caster, guid, targets, now) do
    active = Map.filter(caster.shared_cooldown_resets, fn {_group, until} -> until > now end)

    resets =
      for %{unit: %{guid: ^guid}, effects: effects} <- targets,
          %{entry: %{effectType: 73, dataBits01: group, durationTime: duration} = row} <- effects,
          CooldownModifier.timed_shared_reset?(row),
          reduce: active do
        resets ->
          until = now + duration
          Map.update(resets, group, until, &max(&1, until))
      end

    %{caster | shared_cooldown_resets: resets}
  end

  # ModifySpellCooldown (SupportEffects, Spell.CooldownModifier): each of the
  # caster's running cooldowns the selector matches, whatever tier it was
  # cast at, gets the mode's new remaining time.
  defp modify_cooldowns(caster, mods, carried, now) do
    Enum.reduce(mods, {caster, [], []}, fn action, {caster, before, after_go} ->
      {{:modify_cooldown, selector, id, mode, value}, restoring?} =
        cooldown_application(action, carried, now)

      # SpellGo installs the aura on the client and may reapply the immediate
      # modifier there. Re-send the server's unchanged times after that Go.
      remaining = fn until ->
        if restoring?, do: until - now, else: CooldownModifier.remaining(mode, until - now, value)
      end

      changes =
        for {spell4_id, until} <- Enum.sort(caster.cooldowns),
            until > now,
            CooldownModifier.matches?(selector, id, spell4_id),
            do: {spell4_id, remaining.(until)}

      # A surged spell's pressed spell (started with it, see start_cooldown/6) follows its changes.
      changed = MapSet.new(changes, &elem(&1, 0))

      linked =
        for {spell4_id, remaining} <- changes,
            pressed = Map.get(caster.cooldown_links, spell4_id),
            pressed != nil,
            not MapSet.member?(changed, pressed),
            active?(caster.cooldowns[pressed], now),
            do: {pressed, remaining}

      changes = changes ++ Enum.uniq_by(linked, &elem(&1, 0))

      cooldowns =
        Enum.reduce(changes, caster.cooldowns, fn
          {spell4_id, 0}, cooldowns -> Map.delete(cooldowns, spell4_id)
          {spell4_id, remaining}, cooldowns -> Map.put(cooldowns, spell4_id, now + remaining)
        end)

      # The client matches every running timer's source Spell4, including a
      # shared timer's source (0x14046b96a), rather than using its group key.
      {shared, shared_changes} =
        for {group, {source, until}} <- Enum.sort(caster.shared_cooldowns),
            until > now,
            CooldownModifier.matches?(selector, id, source),
            new_ms = remaining.(until),
            reduce: {caster.shared_cooldowns, []} do
          {shared, changes} ->
            shared =
              if new_ms == 0,
                do: Map.delete(shared, group),
                else: Map.put(shared, group, {source, now + new_ms})

            {shared, [{source, new_ms, group} | changes]}
        end

      updates =
        Enum.map(changes, fn {spell4_id, ms} -> {spell4_id, ms, nil} end) ++
          Enum.reverse(shared_changes)

      # A live client timer accepts the absolute post-Go update. If Go would
      # zero it, the update instead creates a timer and applies the aura again.
      # Give reductions headroom before Go so that correction remains absolute.
      protection =
        for {spell4_id, ms, group} <- updates,
            restoring?,
            input = CooldownModifier.restoration_input(mode, ms, value),
            input > ms,
            do: cooldown_action(spell4_id, input, group)

      packets = for {spell4_id, ms, group} <- updates, do: cooldown_action(spell4_id, ms, group)
      {%{caster | cooldowns: cooldowns, shared_cooldowns: shared},
       before ++ protection, after_go ++ packets}
    end)
  end

  defp cooldown_application({:lasting_cooldown_modifier, key, modifier}, carried, now) do
    restoring? =
      case Map.fetch(carried, key) do
        {:ok, expiry} -> is_nil(expiry) or expiry > now
        :error -> false
      end

    {modifier, restoring?}
  end

  defp cooldown_application(modifier, _carried, _now), do: {modifier, false}

  @doc """
  The caster moved. Only a cast whose spell is interrupted by movement (Spell4
  propertyFlags 0x200, the client's Spell:IsMovingInterrupted) is cancelled, with
  ServerSpellInterrupted1 CasterMovement: a single cast still in its cast time,
  or a channel or multiphase cast. That is the client's own label: its tooltip
  calls such a spell "Stationary" and every other spell with a cast time
  "Mobile" (ToolTips.lua, "Mobility"), so a Mobile cast goes on while the caster
  moves (bez-i8x, the owner's decision; NexusForever cancels every cast with a
  cast time). A unit's activate spell follows its own flag (the unit's Creature2
  overrides carry no movement rule); a ClientSideInteraction window keeps its
  own rules (the client fails it).

  With `motion` (`{now, from, to}`), a Stationary cast is kept through movement
  in its first `stationary_grace_ms/0` and through drift within
  `stationary_drift_m/0` (horizontal) of where the caster stood when the grace
  ended: a press made while running goes off (bez-vzd). Without `motion` any
  movement cancels it.
  """
  @spec moved(t(), non_neg_integer() | nil, motion() | nil) :: {t(), [action()]}
  def moved(%__MODULE__{} = caster, guid \\ nil, motion \\ nil) do
    {cancelled, kept} =
      caster.pending
      |> Enum.map(fn {id, cast} ->
        if interrupted_by_movement?(cast),
          do: grace_moved(id, cast, motion),
          else: {:keep, id, cast}
      end)
      |> Enum.split_with(&(elem(&1, 0) == :cancel))

    cancelled = for {_, id, cast} <- cancelled, do: {id, cast}
    kept = for {_, id, cast} <- kept, do: {id, cast}

    for {id, cast} <- cancelled,
        do:
          log_ended(
            guid,
            id,
            cast,
            "the caster moved and the spell is interrupted by movement (propertyFlags 0x200)"
          )

    actions =
      Enum.flat_map(cancelled, fn {id, _cast} ->
        ended_early(id, @cast_result_caster_movement, guid)
      end)

    release_parents(
      %{caster | pending: Map.new(kept)},
      Enum.map(cancelled, &elem(&1, 1)),
      actions
    )
  end

  # Which pending casts movement interrupts: those whose spell has propertyFlags 0x200
  # ("Stationary"), a single cast only while it is still in its cast time (the wait for an
  # instant's effect delay is not a cast bar). A unit's activate spell (its cast time may be
  # the unit's) reads the spell's flag: the client's per-unit record (0x140561040) has the
  # cast time, text, ranges and visual group, no movement rule. A ClientSideInteraction
  # window still open waits for the client's answer, which fails it when the player strays.
  defp interrupted_by_movement?(cast) do
    cond do
      Map.get(cast, :csi) == :waiting -> false
      not CastMethod.moving_interrupted?(cast.spell4) -> false
      Map.get(cast, :kind, :single) == :single -> cast.spell4.cast_time > 0
      true -> true
    end
  end

  # A Stationary cast pressed while running goes off (bez-vzd, the owner's call): movement
  # in the first `stationary_grace_ms` of the cast doesn't cancel it (the run the player was
  # in and its stopping), nor does drift that keeps the caster within `stationary_drift_m`
  # (horizontally) of where it stood when the grace ended. Without `motion` (no clock or
  # positions) any movement cancels, as before.
  defp grace_moved(id, cast, nil), do: {:cancel, id, cast}

  defp grace_moved(id, cast, {now, from, to}) do
    if now - Map.get(cast, :started_at, now) < stationary_grace_ms() do
      {:keep, id, cast}
    else
      # Positions are known per movement packet: where the caster stood until this one is
      # where it stood when the grace ended, the first time a packet arrives past it.
      anchor = Map.get(cast, :stood_at) || from

      if horizontal_distance(anchor, to) <= stationary_drift_m(),
        do: {:keep, id, Map.put(cast, :stood_at, anchor)},
        else: {:cancel, id, cast}
    end
  end

  defp horizontal_distance({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

  @stationary_grace_ms 1_000
  @stationary_drift_m 1.0

  @doc "Ms after a Stationary (0x40) cast starts during which movement doesn't cancel it."
  @spec stationary_grace_ms() :: non_neg_integer()
  def stationary_grace_ms,
    do: Application.get_env(:bezgelor_world, :stationary_cast_grace_ms, @stationary_grace_ms)

  @doc "Horizontal metres a Stationary (0x40) cast's caster may drift after the grace."
  @spec stationary_drift_m() :: number()
  def stationary_drift_m,
    do: Application.get_env(:bezgelor_world, :stationary_cast_drift_m, @stationary_drift_m)

  # Casts that were cancelled no longer keep the casts that proxied them.
  defp release_parents(caster, casts, actions) do
    Enum.reduce(casts, {caster, actions}, fn cast, {caster, acc} ->
      {caster, release} = release_child(caster, Map.get(cast, :parent_cast_id))
      {caster, acc ++ release ++ field_unit_gone(cast)}
    end)
  end

  @doc """
  The player cancelled a cast (ClientSpellStopCast): NexusForever
  `UnitEntity.CancelSpellCast` cancels it with SpellCancelled. A ChargeRelease
  window can still be cancelled after its root cast has executed.
  """
  @spec stop(t(), non_neg_integer(), non_neg_integer() | nil) :: {t(), [action()]}
  def stop(%__MODULE__{} = caster, cast_id, guid \\ nil),
    do: stop(caster, cast_id, %{guid: guid}, System.monotonic_time(:millisecond))

  @doc false
  @spec stop(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def stop(%__MODULE__{} = caster, cast_id, unit, now) do
    {caster, close} =
      cancel_charges(caster, unit, now, @cast_result_spell_cancelled, &(&1.cast_id == cast_id))

    {caster, actions} = stop_pending(caster, cast_id, unit.guid)
    {caster, actions ++ close}
  end

  defp stop_pending(caster, cast_id, guid) do
    case Map.pop(caster.pending, cast_id) do
      {nil, _} ->
        {caster, []}

      {cast, pending} ->
        log_ended(guid, cast_id, cast, "the client cancelled it (ClientSpellStopCast)")

        release_parents(
          %{caster | pending: pending},
          [cast],
          ended_early(cast_id, @cast_result_spell_cancelled, guid)
        )
    end
  end

  @doc """
  An interrupting crowd control landed or the caster died: pending casts and
  active ChargeRelease windows are cancelled.
  """
  @spec interrupt(t(), non_neg_integer(), non_neg_integer() | nil) :: {t(), [action()]}
  def interrupt(%__MODULE__{} = caster, cast_result, guid \\ nil),
    do: interrupt(caster, cast_result, %{guid: guid}, System.monotonic_time(:millisecond))

  @doc false
  @spec interrupt(t(), non_neg_integer(), map(), integer()) :: {t(), [action()]}
  def interrupt(%__MODULE__{} = caster, cast_result, unit, now) do
    {caster, close} = cancel_charges(caster, unit, now, cast_result, fn _open -> true end)
    {caster, actions} = interrupt_pending(caster, cast_result, unit.guid)
    {caster, actions ++ close}
  end

  defp interrupt_pending(%__MODULE__{pending: pending} = caster, cast_result, guid) do
    why = "interrupted (CastResult 0x#{Integer.to_string(cast_result, 16)})"
    for {id, cast} <- pending, do: log_ended(guid, id, cast, why)

    actions = Enum.flat_map(pending, fn {id, _cast} -> ended_early(id, cast_result, guid) end)
    release_parents(%{caster | pending: %{}}, Map.values(pending), actions)
  end

  @doc """
  An interrupting crowd control landed on a creature: the casts it has under way (a cast
  bar or a channel, `CastMethod.duration/1` above 0) are interrupted as by `interrupt/3`;
  instant casts that only wait for their execution go on, since there is nothing left to
  interrupt. Returns the casts stopped (`%{cast_id => cast}`) as well.

  That keeps the Moment of Opportunity an interrupt starts (an instant self cast, executed
  a moment later) from being cancelled by the next interrupting effect of the same
  execution: a unit inside two hit areas of a spell is hit twice (`select_targets/4`), so
  the Medic's Paralytic Surge stunned the second NPE Sim-Turret twice and the second stun
  dropped its Moment of Opportunity (bug report 54).
  """
  @spec interrupt_under_way(t(), non_neg_integer(), non_neg_integer() | nil) ::
          {t(), [action()], map()}
  def interrupt_under_way(%__MODULE__{} = caster, cast_result, guid \\ nil),
    do: interrupt_matching(caster, &(CastMethod.duration(&1) > 0), cast_result, guid)

  @doc """
  The pending casts whose Spell4 `match?` selects are interrupted as by `interrupt/3`; the others
  go on (SpellForceRemoveChanneled). Returns the casts stopped (`%{cast_id => cast}`) as well.
  """
  @spec interrupt_matching(t(), (map() -> boolean()), non_neg_integer(), non_neg_integer() | nil) ::
          {t(), [action()], map()}
  def interrupt_matching(%__MODULE__{pending: pending} = caster, match?, cast_result, guid \\ nil) do
    {stopped, kept} = Map.split_with(pending, fn {_id, cast} -> match?.(cast.spell4) end)

    {caster, actions} = interrupt_pending(%{caster | pending: stopped}, cast_result, guid)
    {%{caster | pending: Map.merge(caster.pending, kept)}, actions, stopped}
  end

  # A cancelled charge must not fire at key-up, on its timer, or from a held-key repeat.
  defp cancel_charges(caster, unit, now, cast_result, match?) do
    caster.thresholds
    |> Map.values()
    |> Enum.filter(&(&1.kind == :charge and match?.(&1)))
    |> Enum.reduce({caster, []}, fn open, {caster, actions} ->
      {caster, clear} = clear_threshold(caster, open, now, unit)
      remove_auras = window_auras(caster, open)
      {caster, end_root} = cancel_charge_root(caster, open.cast_id, cast_result, unit.guid)
      base = charge_base(open)
      drop = if is_integer(base), do: [{:drop_held_cast, base}], else: []
      {caster, actions ++ end_root ++ clear ++ remove_auras ++ drop}
    end)
  end

  # The root can already have executed while its charge window still holds it open.
  # End it now rather than schedule Finish, which the zone skips for a dead caster.
  defp cancel_charge_root(caster, cast_id, result, guid) do
    {root, finishing} = Map.pop(caster.finishing, cast_id)
    caster = %{caster | finishing: finishing}

    if root && not Map.has_key?(caster.pending, cast_id) do
      {caster, release} = release_child(caster, Map.get(root, :parent))
      {caster, ended_early(cast_id, result, guid) ++ release ++ field_unit_gone(root)}
    else
      {caster, []}
    end
  end

  @doc "Is anything being cast?"
  @spec casting?(t()) :: boolean()
  def casting?(%__MODULE__{pending: pending}), do: map_size(pending) > 0

  # NexusForever Spell.CheckCast (cooldown and global cooldown parts), plus the
  # caster's vital requirements (Spell4 casterInnateRequirement, which
  # NexusForever doesn't check). Vitals come before the global cooldown so a
  # cast that can't be afforded isn't queued.
  #
  # Also: ability charges (NexusForever CheckCast: SpellNoCharges) and the
  # innate costs (affordable when the cast starts; spent when it executes).
  defp check_cast(caster, spell4, request, unit, now, world) do
    requirements = Map.get(spell4, :caster_innate_requirements, [])
    casting = Store.get_spell4_casting(spell4.id)
    vital_override? = requirements not in [nil, []] and vital_prerequisite_override?(casting)

    with :ok <- check_caster_state(spell4, request, unit),
         false <- on_spell_cooldown?(caster, spell4, request, now),
         true <- Charges.available?(caster.charges, spell4) || :no_charges,
         :ok <- check_cast_vitals(requirements, casting, vital_override?, request, unit, world),
         :ok <- Vital.check_costs(unit, cast_costs(spell4, unit)),
         :ok <- check_bot_limit(spell4, request, unit),
         :ok <- check_cast_prerequisites(spell4, casting, vital_override?, request, unit, world) do
      check_global_cooldown(caster, spell4, request, now)
    else
      true -> {:error, @cast_result_spell_cooldown, spell4.id}
      :no_charges -> {:error, @cast_result_spell_no_charges, spell4.id}
      {:caster_state, result} -> {:error, result, spell4.id}
      {:prerequisite, result} -> {:error, result, spell4.id}
      {:error, vital} -> {:error, Vital.cast_result(vital, Map.get(unit, :class)), spell4.id}
    end
  end

  # Build 16042 tooltip 640563 and modification rows 526/527: the next
  # Crisis Wave within Barrier's five-second window is instant and costs
  # no Actuators. Focus still applies, including normal Focus modifiers.
  defp apply_barrier_bonus(%{base_spell_id: 25_579} = spell4, request, %{guid: guid} = unit) do
    stacks = Map.get(unit, :aura_caster_stacks, %{})

    if ability_cooldown?(request) and Map.get(stacks, {87_437, guid}, 0) > 0,
      do: Map.merge(spell4, %{cast_time: 0, barrier_bonus: true}),
      else: spell4
  end

  defp apply_barrier_bonus(spell4, _request, _unit), do: spell4

  defp cast_costs(%{barrier_bonus: true} = spell4, unit),
    do: Enum.reject(Vital.costs(spell4, unit), &(&1.vital == 18))

  defp cast_costs(spell4, unit), do: Vital.costs(spell4, unit)

  # Keep the source Spell4 for exact-rank effects and packets, but a player
  # cannot bypass its personal cooldown by switching to another rank.
  defp on_spell_cooldown?(caster, spell4, request, now) do
    active?(caster.cooldowns[spell4.id], now) or
      (ability_cooldown?(request) and
         (rank_on_cooldown?(caster.cooldowns, Map.get(spell4, :base_spell_id), now) or
            Enum.any?(Store.get_spell4_cooldown_ids(spell4.id), fn group ->
              case caster.shared_cooldowns[group] do
                {_source, until} -> active?(until, now)
                nil -> false
              end
            end)))
  end

  defp rank_on_cooldown?(cooldowns, base_id, now) when is_integer(base_id) and base_id > 0 do
    Enum.any?(cooldowns, fn {id, until} ->
      active?(until, now) and CooldownModifier.matches?(0, base_id, id)
    end)
  end

  defp rank_on_cooldown?(_cooldowns, _base_id, _now), do: false

  # A generated spell, a threshold follow-up or an item/activation keeps its
  # existing exact-spell rules, even if its data names an ability's group.
  defp ability_cooldown?(request) do
    user_initiated?(request) and Map.get(request, :parent_spell4_id, 0) in [0, nil] and
      is_nil(Map.get(request, :item_use)) and not activation?(request)
  end

  # The caster's state, for casts a player starts (including dash requests)
  # or a unit's activation:
  # first the states it must or must not be in (Spell4Conditions: a bit of
  # conditionMask is checked, the same bit of conditionValue says whether the
  # state must hold), then the crowd-control states that block the spell
  # (Spell4CCConditions, bit k of ccStateMask is CCState k), lowest first, the
  # order the client checks them in. Casts other spells start (proxies, procs)
  # are not checked. Falling, moving, vehicle, taxi, swimming, jumping and
  # sprinting are left to the client.
  defp check_caster_state(spell4, request, unit) do
    if user_initiated?(request) or activation?(request) or
         Map.get(request, :check_caster_state, false) do
      with :ok <- check_conditions(Map.get(spell4, :caster_conditions_id, 0), unit) do
        check_cc_conditions(Map.get(spell4, :caster_cc_conditions_id, 0), unit)
      end
    else
      :ok
    end
  end

  # Some bot ranks have different table prerequisites or none in older exports.
  # Apply the same roster limit as spawning without replacing those prerequisites.
  defp check_bot_limit(spell4, request, unit) do
    if user_initiated?(request) and Pets.bot_summon_blocked?(unit, spell4.id),
      do: {:prerequisite, @cast_result_prereq_caster_cast},
      else: :ok
  end

  # Build 16042 maps Spell4.propertyFlags bit 0x4 to the flag read by the
  # vital failure path (0x1403b1d20). Then the caster prerequisite can waive
  # a vital requirement, rather than being an additional requirement.
  defp vital_prerequisite_override?(casting),
    do: Bitwise.band(Map.get(casting, :propertyFlags) || 0, 0x4) != 0

  defp check_cast_vitals(requirements, casting, vital_override?, request, unit, world) do
    # Fresh casting rows for spells with vital requirements include the caster
    # prerequisite key even when zero. Old exports cannot supply the waiver.
    # Keep legacy vital checks for scripted and proc casts.
    mode =
      if user_initiated?(request) and Map.has_key?(casting, :prerequisiteIdCasterCast),
        do: :all,
        else: :legacy

    case Vital.check_requirements(unit, requirements, mode) do
      :ok ->
        :ok

      {:error, _vital} = error ->
        id = Map.get(casting, :prerequisiteIdCasterCast)

        if vital_override? and user_initiated?(request) and Prerequisite.handled?(id) and
             Prerequisite.met?(id, unit, cast_prerequisite_target(request, unit, world)),
           do: :ok,
           else: error
    end
  end

  # Each readiness prerequisite is shared by all nine ranks of its ability.
  # Keep the previous cast admission when the readiness source is disabled.
  @glance_readiness_prerequisites [20_897, 29_798]
  @target_type_self 0

  defp readiness_unavailable?(id) when id in @glance_readiness_prerequisites,
    do: not innate_passives_enabled?() or not glance_procs_enabled?()

  defp readiness_unavailable?(23_773), do: not innate_passives_enabled?()
  defp readiness_unavailable?(29_143), do: not SpecHooks.spellslinger_on_start_enabled?()
  defp readiness_unavailable?(_id), do: false

  defp innate_passives_enabled?,
    do: !!Application.get_env(:bezgelor_world, :innate_passives, true)

  defp glance_procs_enabled?, do: !!Application.get_env(:bezgelor_world, :glance_procs, true)

  # Check player presses before queueing or changing cast state, not the server's
  # triggered casts. As with effect target gates, leave undecoded conditions alone.
  defp check_cast_prerequisites(spell4, casting, vital_override?, request, unit, world) do
    if user_initiated?(request) do
      caster_id = Map.get(casting, :prerequisiteIdCasterCast)
      target_id = Map.get(casting, :prerequisiteIdTargetCast)
      check_caster? =
        not vital_override? and not readiness_unavailable?(caster_id) and
          Prerequisite.handled?(caster_id)
      check_target? = Prerequisite.handled?(target_id)

      if check_caster? or check_target? do
        unit = Pets.cast_prerequisite_unit(unit, caster_id, spell4.id)

        # A self-targeted spell can carry a different unit selected in the client.
        target =
          if Store.spell4_target_type(spell4) == @target_type_self,
            do: unit,
            else: cast_prerequisite_target(request, unit, world)

        cond do
          check_caster? and not Prerequisite.met?(caster_id, unit, target) ->
            {:prerequisite, @cast_result_prereq_caster_cast}

          check_target? and
              not cast_target_prerequisite_met?(target_id, spell4, request, target, unit, world) ->
            {:prerequisite, @cast_result_prereq_target_cast}

          true ->
            :ok
        end
      else
        :ok
      end
    else
      :ok
    end
  end

  # CCState (Unit.CodeEnumCCState) -> the CastResult the client has for a caster
  # in that state.
  @cc_caster_results %{
    # Stun, Sleep, Root, Disarm, Silence, Polymorph, Fear, Hold, Knockdown
    0 => 73,
    1 => 75,
    2 => 77,
    3 => 79,
    4 => 81,
    5 => 200,
    6 => 85,
    7 => 204,
    8 => 158,
    # Vulnerability, VulnerabilityWithAct, Disorient, Disable, Taunt, Detaunt
    9 => 159,
    10 => 159,
    11 => 208,
    12 => 212,
    13 => 216,
    14 => 220,
    # Blind, Knockback, Pushback, Pull, PositionSwitch, Tether, Snare
    15 => 224,
    16 => 228,
    17 => 232,
    18 => 236,
    19 => 240,
    20 => 244,
    21 => 248,
    # Interrupt, Daze, Subdue, Grounded, DisableCinematic, AbilityRestriction
    22 => 260,
    23 => 266,
    24 => 271,
    25 => 292,
    26 => 297,
    27 => 302
  }

  defp check_cc_conditions(id, unit) when is_integer(id) and id > 0 do
    with {:ok, row} <- Store.get_spell4_cc_conditions(id),
         mask when is_integer(mask) and mask > 0 <- Map.get(row, :ccStateMask, 0),
         [state | _] <- blocking_states(mask, Map.get(unit, :cc_states) || []) do
      {:caster_state, Map.get(@cc_caster_results, state, @cast_result_spell_cancelled)}
    else
      _ -> :ok
    end
  end

  defp check_cc_conditions(_id, _unit), do: :ok

  defp blocking_states(mask, held) do
    held |> Enum.filter(&(&1 < 32 and Bitwise.band(mask, Bitwise.bsl(1, &1)) != 0)) |> Enum.sort()
  end

  # {bit, unit field, CastResult when it must not hold, when it must}
  @caster_conditions [
    {0x01, :dead?, 57, 58},
    {0x02, :in_combat?, 59, 60},
    {0x10, :stealthed?, 65, 66}
  ]

  defp check_conditions(id, unit) when is_integer(id) and id > 0 do
    case Store.get_spell4_conditions(id) do
      {:ok, row} ->
        mask = Map.get(row, :conditionMask, 0) || 0
        value = Map.get(row, :conditionValue, 0) || 0

        Enum.find_value(@caster_conditions, :ok, fn {bit, field, must_not, must} ->
          held = caster_condition(unit, field)
          wanted = Bitwise.band(value, bit) != 0

          cond do
            Bitwise.band(mask, bit) == 0 -> nil
            held == wanted -> nil
            held -> {:caster_state, must_not}
            true -> {:caster_state, must}
          end
        end)

      :error ->
        :ok
    end
  end

  defp check_conditions(_id, _unit), do: :ok

  defp caster_condition(unit, :dead?), do: Map.get(unit, :alive?, true) == false
  defp caster_condition(unit, field), do: Map.get(unit, field) == true

  defp cast_prerequisite_target(%{target_id: guid}, %{guid: guid} = unit, _world), do: unit

  defp cast_prerequisite_target(%{target_id: guid}, _unit, %{unit: lookup})
       when is_integer(guid) and guid > 0 and is_function(lookup, 1),
       do: lookup.(guid)

  defp cast_prerequisite_target(_request, _unit, _world), do: nil

  # Self-or-ally spells apply their target effects to the caster if the
  # selected unit cannot receive them. A vanished explicit target is still
  # TargetUnknown at execution, not a self-cast.
  defp cast_target_prerequisite_met?(id, spell4, request, target, unit, world) do
    target =
      cond do
        not self_or_ally?(spell4) ->
          target

        is_nil(target) ->
          if Map.get(request, :target_id) in [0, nil], do: unit

        SupportEffects.healable?(target, unit) and
            primary_reach(spell4, unit, target, world) == :ok ->
          target

        true ->
          unit
      end

    not is_map(target) or Prerequisite.met?(id, target, unit)
  end

  # A player-started cast of an ability with charges uses one.
  defp use_charge(caster, spell4, request, now) do
    if user_initiated?(request) do
      {charges, actions} = Charges.use(caster.charges, spell4, now)
      {%{caster | charges: charges}, actions}
    else
      {caster, []}
    end
  end

  # A global cooldown block reports its channel (the cast is queued on it).
  # Unlike NexusForever, casts proxied by another spell aren't blocked: the
  # global cooldown belongs to the cast the player started (the Warrior
  # auto-attack, paced by its own channel, proxies Relentless Strikes, which is
  # paced by the abilities' channel).
  defp check_global_cooldown(caster, spell4, request, now) do
    channel = blocking_channel(spell4)

    if user_initiated?(request) and not ignores_global_cooldown?(request) and channel != nil and
         (active?(Map.get(caster.global_cooldowns, channel), now) or
            pacing_attack_pending?(caster, channel)),
       do: {:error, @cast_result_spell_global_cooldown, channel},
       else: :ok
  end

  # A default attack that paces by its builder (`paces_builder?/2`) and hasn't executed yet:
  # its builder's hold on the channel is about to start, so a second press handled before
  # that execution (two attack packets in one read) waits for it as well.
  defp pacing_attack_pending?(caster, channel) do
    Enum.any?(caster.pending, fn {_id, cast} -> Map.get(cast, :paces_channel) == channel end)
  end

  # GlobalCooldownEnum ("this isn't entirely correct, research
  # GlobalCooldownEnum", NexusForever, which only applies enum 0). Read from
  # the tables: 0 is the abilities' shared global cooldown; 2 is a channel of
  # its own, used by every class's auto-attack (spell4IdAttackPrimary00, e.g.
  # Sword Strike 55543 with a 1000 ms "global" cooldown: the unarmed punch
  # it replaces is literally "Punch - 1 Sec GCD", enum 0) and by quest items
  # and portals. Its own channel paces the auto-attack, which the client
  # resends about every 380 ms while the button is held, without blocking
  # abilities. Enums 1 and 3 aren't blocked (NexusForever).
  #
  # Enum 3 starts no global cooldown either, whatever its globalCooldownId: a spell of enum 3
  # neither waits for the abilities' global cooldown nor holds the next ability up. The client
  # does the same: the routine that starts its global cooldown for a cast (0x14046afc0) returns
  # at once for an enum above 1 (`cmp dword [info+0x24], 1; ja`), and only then reads the
  # globalCooldownId (info+0x28, from the Spell4 row's +0x15c and +0x128, 0x140568805). So
  # enums 0 and 1 start one and 2 and 3 do not. (NexusForever starts it for every enum and
  # checks it for enum 0 only, Spell.cs Cast and CheckCast.) Enum 3 is on every class innate
  # ability's activate spell (the Warrior's Stance: Onslaught 46867, SpellCoolDown 109 =
  # 1500 ms) and on 34 abilities the classes learn (SpellLevel), 32 of them with a row of
  # 250 to 1500 ms (Kick, Grapple, Power Link, Crush, Urgency, Preparation and the like).
  # Started on the abilities' channel, Onslaught's 1500 ms held up the abilities it had just
  # refreshed. Proxied casts are not user-initiated and start none whatever their enum.
  # Enum 1 (Bum Rush, Breaching Strikes, Spatial Shift) starts the abilities' channel, as in
  # the client.
  @gcd_abilities 0
  @gcd_own 2
  @gcd_none 3

  defp blocking_channel(%{global_cooldown_enum: @gcd_own}), do: @gcd_own
  defp blocking_channel(%{global_cooldown_enum: @gcd_abilities}), do: @gcd_abilities
  defp blocking_channel(_spell4), do: nil

  # The channel a cast's global cooldown starts on, or nil for none.
  defp starting_channel(%{global_cooldown_enum: @gcd_own}), do: @gcd_own
  defp starting_channel(%{global_cooldown_enum: @gcd_none}), do: nil
  defp starting_channel(_spell4), do: @gcd_abilities

  # A player's press of another ability ends the channel they are running (report 995; designed,
  # docs/design/designed-values.md): the channel is interrupted as by ClientSpellStopCast when
  # the new cast starts, so a refused press, or one still waiting behind a global cooldown,
  # leaves it. Only Channeled spells: a ChanneledField is a placed field the player does not
  # stand channeling (Voidspring, Restraint). Not for casts the player did not press (proxies,
  # procs), a held key's repeat, item uses, activations, or the casts with a global cooldown of
  # their own (the default attack, which the client resends while the button is held).
  defp end_channels(caster, spell4, request, unit) do
    ends? =
      Map.get(unit, :type) != :creature and user_initiated?(request) and not activation?(request) and
        is_nil(Map.get(request, :item_use)) and Map.get(request, :held_resend) != true and
        Map.get(spell4, :global_cooldown_enum) != @gcd_own

    if ends? do
      {caster, actions, _stopped} =
        interrupt_matching(
          caster,
          &(CastMethod.of(&1) == CastMethod.channeled()),
          @cast_result_spell_cancelled,
          Map.get(unit, :guid)
        )

      {caster, actions}
    else
      {caster, []}
    end
  end

  # The Esper's and the Engineer's default attacks (Psyblade Strike 960, Heavy Shot 40510:
  # the Class table's spell4IdAttackPrimary00) are the only class default attacks with no
  # global cooldown id (Spell4 globalCooldownId 0, GlobalCooldownEnum 2); every other
  # class's has one (Sword Strike 129, 1000 ms). Each attack only proxies the class's
  # builder on the action set, or a fallback hit at the target, and those proxies start no
  # global cooldown here (`check_global_cooldown/4`), so clicking fast cast one builder per
  # click (reports 247 and 258). Such an attack holds its own channel for as long as a
  # press of the builder's key would take to come round again: the builder's cast bar or
  # its global cooldown, the longer (`builder_hold/1`). Designed: the client's own pacing
  # of these attacks is not read; see docs/design/designed-values.md.
  defp paces_builder?(spell4, request) do
    user_initiated?(request) and not ignores_global_cooldown?(request) and
      Map.get(spell4, :global_cooldown_enum) == @gcd_own and
      Map.get(spell4, :global_cooldown_id, 0) in [0, nil] and
      class_default_attack?(spell4.id)
  end

  @stalker_armed_attack 55_198

  @class_attack_fields [
    :spell4IdAttackPrimary00,
    :spell4IdAttackPrimary01,
    :spell4IdAttackUnarmed00,
    :spell4IdAttackUnarmed01
  ]

  defp class_default_attack?(spell4_id) do
    Enum.any?(Store.list(:classes), fn class ->
      Enum.any?(@class_attack_fields, &(Map.get(class, &1) == spell4_id))
    end)
  end

  # How long a builder cast by a pacing default attack holds the attack's channel.
  defp builder_hold(spell4) do
    global_cooldown =
      case Store.get_spell_cooldown_time(Map.get(spell4, :global_cooldown_id, 0)) do
        ms when is_integer(ms) and ms > 0 -> ms
        _ -> 0
      end

    max(global_cooldown, CastMethod.duration(spell4))
  end

  defp start(caster, spell4, request, unit, now, cast_id) do
    spell4 = with_activate_cast_time(spell4, request)

    global_cooldown =
      case user_initiated?(request) && not ignores_global_cooldown?(request) &&
             Store.get_spell_cooldown_time(spell4.global_cooldown_id) do
        ms when is_integer(ms) and ms > 0 -> ms
        _ -> 0
      end

    csi? = CastMethod.of(spell4) == @client_side_interaction

    # A player's cast goes off (ServerSpellGo, on which the client plays the swing's weapon
    # trail and sound) without waiting for the effect delay; its effects still land when they
    # did when the Go waited (`go_shift`, `go_timing/3`). A creature's cast still waits, and so
    # does a spell the player's press did not start itself (`early_go?/2`).
    held = effect_delay(spell4)

    early =
      if early_go?(unit, request) and not csi? and early_go_spell?(spell4), do: held, else: 0

    schedule = CastMethod.schedule(spell4, spell4.cast_time + held - early)
    go_shift = if schedule.kind == :single, do: early, else: 0

    # NexusForever Spell.Cast: a non-player caster's telegraphs are placed when
    # the cast starts ("non-player entities will be stood still to cast") and
    # shown with ServerSpellStart, so players see where a boss ability will land
    # and can leave it; execution hits whoever is inside them then. Players'
    # telegraphs are placed at execution.
    start_telegraphs =
      if Map.get(unit, :type) == :creature,
        do:
          spell4
          |> telegraphs(
            placed_unit(unit, request),
            Map.get(request, :target_position) || point_of(request)
          )
          |> keep_drawn(Map.get(request, :drawn_telegraphs)),
        else: []

    ground = ground_position(spell4, request, unit)
    {request, field, own_field?} = field_unit(spell4, request, ground, unit)

    cast = %{
      spell4: spell4,
      client_cast_id: Map.get(request, :client_cast_id, 0),
      target_id: Map.get(request, :target_id, 0),
      # The point a ground-targeted cast is aimed at (`ground_position/3`), or nil.
      ground_position: ground,
      # Its invisible unit at the point (Spell.FieldUnit), and whether this cast placed it.
      field_unit: field,
      owns_field_unit: own_field?,
      root_spell4_id: Map.get(request, :root_spell4_id, 0),
      # false: set off by the server (a proxy, a periodic, a script), not pressed by the player.
      user_initiated: user_initiated?(request),
      # The spell the press named when this cast is its class-mechanic alternate (`with_pressed/3`).
      pressed_spell4_id: Map.get(request, :pressed_spell4_id),
      periodic_origin: Map.get(request, :periodic_origin, false),
      lethal_crit_group: lethal_crit_group(request, unit, now),
      ability_cooldown?: ability_cooldown?(request),
      # SpellParameters.TaxiNode (Rapid Transport), for the RapidTransport effect.
      taxi_node: Map.get(request, :taxi_node),
      # (a cast for its visuals alone, `visual_only: true`: a staged scene's; no effect row runs)
      visual_only: Map.get(request, :visual_only, false),
      started_at: now,
      # How much earlier than the effect delay a player's Go went out (`start/6`): what the
      # effects, the proxies and the Finish add back.
      go_shift: go_shift,
      # Executions (CastMethod.schedule/2) and the innate costs each pays.
      kind: schedule.kind,
      steps: schedule.steps,
      step: 0,
      costs: cast_costs(spell4, unit),
      telegraphs: if(start_telegraphs == [], do: nil, else: start_telegraphs),
      pre_move_origin: Map.get(request, :pre_move_origin),
      # ClientSideInteraction casts (castMethod 5): waiting for the client's answer
      # until `csi_deadline` (the client's start answer moves it).
      csi: if(csi?, do: :waiting),
      csi_deadline: if(csi?, do: now + @csi_open_limit_ms),
      # The unit a ClientActivateUnitCast named: the activation counts when this cast succeeds.
      activate_unit: Map.get(request, :activate_unit),
      # The cast that started the chain of casts this one proxies from (one credit per unit per chain).
      activate_root: Map.get(request, :activate_root),
      # An item use (BezgelorWorld.ItemUse): the item is used up when the cast executes.
      item_use: Map.get(request, :item_use),
      # The single cast that proxied this one (its ServerSpellFinish waits for this cast).
      parent_cast_id: Map.get(request, :parent_cast_id),
      # The unit the cast comes from when that is not the caster (`%{guid, position}`): the trap
      # that set it off (Zone.Traps). A Tether it lands is anchored there (Spell.Tether).
      origin_unit: Map.get(request, :origin_unit),
      # An unscripted creature's ability (Zone.CreatureAbilityRotation): a Tether it lands that names
      # an anchor unit has that unit placed by the zone and is anchored on it (Zone.TetherAnchors).
      place_tether_anchor: Map.get(request, :place_tether_anchor, false),
      # Where a Subdue it lands drops the player's weapon (`{x, y, z}`), when the cast says
      # (a script's); else the zone places it (Zone.SubdueHooks).
      subdue_at: Map.get(request, :subdue_at),
      # Units its telegraphs do not take (a script's: Gromka's Flame Waves spare a player they burned less than a
      # tick ago, so each wave burns each player at most once a tick however often it looks).
      spared: Map.get(request, :spared, []),
      # true: an Aura-method cast stays open (no ServerSpellFinish) for its spell's duration even when no unit holds
      # its aura, so the client keeps drawing its telegraphs (a script's, passed on to its proxies: Icebox Mk. 2's
      # Frost Blast Aura 76576, whose frost the script deals and which takes nobody itself; `schedule_finish/6`).
      keep_aura_open: Map.get(request, :keep_aura_open, false),
      # false: its Go plays no target visuals on the units it lands on (a script's marker cast at a player,
      # `target_infos/5`).
      target_visuals: Map.get(request, :target_visuals, true),
      # false: its Start and Go name no TelegraphPositions, so the client draws none of the rows it places only
      # there (telegraphDamageFlags 0x4000); the telegraphs still select its targets (a script's: a Bomb-O-Tron's
      # Explosion, which players run towards, not away from).
      draw_telegraphs: Map.get(request, :draw_telegraphs, true),
      # Its telegraphs measure only the ground they cover, not height (a script's: a Flame Wave, an unit that does
      # not follow the floor, burns whoever its script found on the ground under it, dips included).
      flat: Map.get(request, :flat, false),
      # Its last execution runs again every `repeat_ms` until the cast is dropped, in place of its
      # ServerSpellFinish (a script's: a still Fire Totem holds its Flamethrower, an endless spell whose damage
      # ticks every 0.5 s, on as one cast; cast again each tick, the client drew its cone afresh each time).
      repeat_ms: Map.get(request, :repeat_ms),
      # A point of a ProxyLinearAE line (`%{position, yaw}`): the cast's telegraphs are placed
      # there, facing along the line (`placed_unit/2`).
      proxy_point: Map.get(request, :proxy_point),
      # true: a repeat of the held cast that strikes nobody sends no ServerSpellGo (`go_packet/3`).
      quiet_repeats: Map.get(request, :quiet_repeats, false),
      # The most its lasting effects may last, in ms (nil: their durationTime): a buff put
      # back with the time it had left (BezgelorWorld.Zone.RentalMountHooks).
      aura_duration_ms: Map.get(request, :aura_duration_ms),
      restore_cooldown_auras: Map.get(request, :restore_cooldown_auras, %{}),
      # Set off by an execution that struck a hostile unit: its caster is in combat (`strikes?/5`).
      engaged: Map.get(request, :engaged, false),
      # A default attack paced by its builder (`paces_builder?/2`): the channel the builders
      # it proxies hold.
      paces_channel: if(paces_builder?(spell4, request), do: @gcd_own)
    }

    channel = starting_channel(spell4)

    global_cooldowns =
      if global_cooldown > 0 and channel != nil,
        do:
          Map.put(
            caster.global_cooldowns,
            channel,
            later(Map.get(caster.global_cooldowns, channel), now + global_cooldown)
          ),
        else: caster.global_cooldowns

    global_cooldowns =
      global_cooldowns
      |> hold_channel(cast.paces_channel, now + first_step_at(schedule))
      |> hold_channel(Map.get(request, :holds_channel), now + builder_hold(spell4))

    caster = %{
      caster
      | global_cooldowns: global_cooldowns,
        pending: Map.put(caster.pending, cast_id, cast)
    }

    start_packet =
      encode(%ServerSpellStart{
        server_unique_id: cast_id,
        spell4_id: spell4.id,
        root_spell4_id: Map.get(request, :root_spell4_id, 0),
        parent_spell4_id: Map.get(request, :parent_spell4_id, 0),
        caster_id: unit.guid,
        # NexusForever sends the caster as primary target for player casts; a
        # creature's attack names its victim (the client animates it at them).
        primary_target_id: primary_target(unit, request),
        field_position: ground || unit.position,
        yaw: yaw(unit),
        initial_positions: [start_initial_position(unit)],
        telegraph_positions:
          if(Map.get(request, :draw_telegraphs, true) == false,
            do: [],
            else: Enum.map(start_telegraphs, &telegraph_position(&1, unit))
          ),
        user_initiated_spell_cast: user_initiated?(request),
        use_creature_overrides: activation?(request)
      })

    # The armed Stalker default attack preserves stealth on its launcher.
    # For a Lethal opener, let the selected attack's stealth rule run when
    # that child starts. Do not mark the proxy's wire cast as a user press.
    started =
      if Map.get(unit, :stealthed?, false) do
        check_stealth =
          user_initiated?(request) or
            (is_integer(cast.lethal_crit_group) and
               Map.get(request, :parent_spell4_id) == @stalker_armed_attack)

        [{:cast_started, unit.guid, spell4.id, check_stealth}]
      else
        []
      end

    # A unit's activate spell from ClientActivateUnitCast: the client built its own object for
    # it as for a pressed ability (0x14039c430 casts through the press path 0x1403988d0, which
    # keeps the object pending, and sends that object's id), with the unit's overrides and the
    # unit as its primary target. ServerSpellConfirmCast binds and starts that object, so the
    # player plays the unit's activate animation. A ClientSideInteraction keeps
    # ServerSpellStart, which opens its window (`Zone.ClientSideInteractions`).
    request =
      if activation?(request) and Map.get(request, :client_cast_id, 0) > 0 and not csi?,
        do: Map.put(request, :confirm_cast, true),
        else: request

    start_request = Map.put(request, :field_position, ground || unit.position)

    # The field unit is created first: the client looks the primary target up as the start arrives.
    spawn = if own_field?, do: [{:spawn_field_unit, field}], else: []

    # A creature's telegraphed cast: it turns to the facing its telegraphs were placed with, and
    # holds it until the cast is done (`Zone.CreatureCombat.hold_facing/2`). The client draws a
    # caster-placed row (TelegraphDamage targetTypeFlags 0x1) on the caster each frame along its
    # current heading (0x140546e60 -> 0x14054b1b0 -> 0x1405b42d0), so the turn goes out first and
    # holds; without it the client drew it along whatever way it saw the creature face, while the
    # hit was tested along the yaw sent. A turret is not turned: the client aims it itself
    # (`Zone.CreatureCombat` `unturned/2`). A script's cast with `hold_facing: true` holds its facing so too, with no
    # telegraph: the Protogames Academy's Shield and Destroy, which Gromka turned after the players through (a tester
    # on the client, 2026-12-07). `hold_facing: {x, y, z}` turns it to look at that point first: Gromka faces the middle
    # of her room for each one, wherever her Teleport left her (a tester on the client, 2026-12-08).
    hold =
      case Map.get(request, :hold_facing) do
        {x, _, _} = at when is_number(x) ->
          [{:hold_facing, BezgelorCore.Telegraph.angle_to(unit.position, at)}]

        true ->
          [{:hold_facing, yaw(unit)}]

        _ ->
          if start_telegraphs != [], do: [{:hold_facing, yaw(unit)}], else: []
      end

    if start_telegraphs != [],
      do: log_telegraph_start(unit, cast_id, spell4, request, start_telegraphs)

    {caster,
     hold ++
       spawn ++
       start_packets(start_request, cast_id, unit, start_telegraphs, start_packet) ++
       started ++
       [{:schedule, if(csi?, do: @csi_open_limit_ms, else: hd(schedule.steps).at), cast_id}]}
  end

  # A ground cast placed by the player or by an explicit scripted request gets the spell's
  # positional unit at that point (Spell.FieldUnit) as its primary target. A proxy that already
  # carries the parent's field unit does not allocate another one.
  defp field_unit(_spell4, %{field_unit: %{guid: _} = field} = request, _ground, _unit),
    do: {request, field, false}

  defp field_unit(spell4, request, {_, _, _} = ground, unit) do
    with true <- user_initiated?(request) or Map.get(request, :place_field_unit, false),
         %{} = field <- FieldUnit.new(spell4, ground, unit) do
      {Map.merge(request, %{target_id: field.guid, field_unit: field}), field, true}
    else
      _ -> {request, nil, false}
    end
  end

  defp field_unit(_spell4, request, _ground, _unit), do: {request, nil, false}

  # Spell4TargetMechanics targetType 4: the player places the spell on the ground and the client
  # sends that point (ClientMoveToCast for an ability, ClientCastObjectiveAbility for a quest
  # ability). The client draws such a spell's target-placed telegraphs (TelegraphDamage
  # targetTypeFlags 0x2) at the cast's field position, ServerSpellStart's FieldPosition or
  # ServerSpellConfirmCast's Position (spell +0x160; 0x140541130 -> 0x140543630 in mode 1 keeps
  # +0x160 as the shape's position for targetType 4). See
  # docs/research/2026-10-21-ground-targeted-casts.md.
  @target_type_ground 4

  # A ground point beyond the spell's range by more than this is pulled back onto that circle
  # (designed: the client checks the range itself; this only bounds a point sent from afar).
  @ground_reach_margin 5.0

  # The point a cast is aimed at on the ground: a user-initiated cast's client-given point when its
  # spell is ground-targeted (pulled back within reach), the point a ground cast passed to the
  # casts it proxies at its caster, and the caster's own position for a field laid there
  # (`@fields_at_caster`). nil for every other cast (the caster's position stands).
  defp ground_position(spell4, %{ground_position: {_, _, _} = point} = request, unit) do
    cond do
      not user_initiated?(request) -> point
      Store.spell4_target_type(spell4) == @target_type_ground -> within_reach(point, unit, spell4)
      true -> nil
    end
  end

  # A field a player lays at their own feet, which stays there when they move: the Warrior's
  # Defense Grid (Spell4Base 35526, an Aura spell whose positional unit is 16623; its tooltip,
  # "Create a field at your location"). Other Aura spells with a positional unit (Nerve Induction)
  # are not shown to be placed fields, so they stay as they were.
  @fields_at_caster [35_526]

  defp ground_position(%{base_spell_id: base}, request, %{position: {_, _, _} = position})
       when base in @fields_at_caster do
    if user_initiated?(request), do: position, else: nil
  end

  defp ground_position(_spell4, _request, _unit), do: nil

  defp within_reach({x, y, z} = point, %{position: {cx, _cy, cz}}, spell4) do
    range = Map.get(spell4, :max_range) || 0.0
    reach = range + @ground_reach_margin
    distance = :math.sqrt((x - cx) ** 2 + (z - cz) ** 2)

    if range > 0 and distance > reach,
      do: {cx + (x - cx) * reach / distance, y / 1, cz + (z - cz) * reach / distance},
      else: point
  end

  defp within_reach(point, _unit, _spell4), do: point

  # The player's own client made a spell object when it sent the cast (#393): it gets
  # ServerSpellConfirmCast, which binds that object to the cast id and starts it, and
  # everyone else ServerSpellStart. Answering it with ServerSpellStart too (NexusForever)
  # gives the client a second object for the cast and leaves its own one in its pending
  # list for the session (WildStar64.exe 0x1405a4e60 / 0x14055de80 against 0x1405a51a0).
  defp start_packets(
         %{confirm_cast: true} = request,
         cast_id,
         unit,
         start_telegraphs,
         start_packet
       ) do
    confirm =
      encode(%ServerSpellConfirmCast{
        client_spell_cast_unique_id: request.client_cast_id,
        server_unique_id: cast_id,
        primary_target_id: primary_target(unit, request),
        position: Map.get(request, :field_position, unit.position),
        yaw: yaw(unit),
        initial_positions: [start_initial_position(unit)],
        telegraph_positions: Enum.map(start_telegraphs, &telegraph_position(&1, unit))
      })

    [
      {:to_caster, :server_spell_confirm_cast, confirm},
      {:to_others, :server_spell_start, start_packet}
    ]
  end

  defp start_packets(_request, _cast_id, _unit, _start_telegraphs, start_packet),
    do: [{:to_all, :server_spell_start, start_packet}]

  # A cast the player's client predicted, as the server casts it: from a ClientCastSpell
  # with a client cast id (the handler sets `confirm_cast`), user-initiated, and the very
  # spell pressed or its class mechanic's alternate (a Spell Surge press casts the surged
  # spell, but the client's object is still the one it made for the press). A threshold
  # tap, a ChargeRelease stage or a proxy is another spell than that one: those get
  # ServerSpellStart, as before. A ClientCastObjectiveAbility names its spell by id (`spell4_id`)
  # and its handler sets `confirm_cast` too: the client made the same object for that press
  # (0x14039b7a5 calls 0x1403988d0).
  defp confirm_cast?(request, pressed, spell4) do
    Map.get(request, :confirm_cast, false) == true and Map.get(request, :client_cast_id, 0) > 0 and
      user_initiated?(request) and
      (pressed.id == spell4.id or spell4.id == mechanic_alternate_id(pressed))
  end

  # Spell4.spell4IdMechanicAlternateSpell: the spell a class mechanic (Spell
  # Surge) turns a press into.
  defp mechanic_alternate_id(spell4) do
    case Map.get(Store.get_spell4_aura(spell4.id), :spell4IdMechanicAlternateSpell) do
      id when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  # Spell4Effects delayTime: the effects land that long after the cast goes off
  # (Kick 166 ms, Relentless Strikes' strike 266 ms), when the animation's blow
  # connects. NexusForever ignores it, so damage showed at the start of the
  # swing (2026-10-10 client test). Execution, and with it ServerSpellGo and
  # the effects, waits for the earliest effect's delay; effects with later
  # delays aren't staggered further.
  #
  # A player's ServerSpellGo no longer waits (`early_go?/2`): the client plays
  # the spell's Go visuals (the weapon trail, the swing sound) when the Go
  # arrives, so a Go held for the delay put them a quarter second behind the
  # swing animation the ServerSpellConfirmCast had already started. The cast
  # keeps the delay as `go_shift`: the hits land that much later (`go_timing/3`),
  # ServerSpellGo tells the client to hold their numbers back as long (EffectInfo
  # DelayTime, `target_infos/4`), and proxies and the Finish wait for it too, so
  # the damage comes exactly when it did.
  defp effect_delay(spell4) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.map(&(Map.get(&1, :delayTime) || 0))
    |> Enum.min(fn -> 0 end)
  end

  # Does this cast's ServerSpellGo go out at once rather than after the effect delay? Only a
  # player's own press (an ability the client animates from its ServerSpellConfirmCast, whose
  # delay is the swing's time to its blow: Kick 166 ms, Smackdown 433 ms). A spell a press, an
  # aura, a proc or the server sets off for the player (`user_initiated: false`: proxies, periodic
  # proxies, procs, designed links) has no swing of its own, and its delay is when it is due:
  # Core Decay 3 s, the Series C heals 5 s, Insight's suit power removal 5 s. Only its hits and
  # heals and its proxies were held back for the shift, so an early Go put every other row (a
  # vital change, an aura removed, crowd control) the whole delay early. Such a cast waits, as
  # before 1.1.1. `config :bezgelor_world, player_go_waits_for_effect_delay: true` makes a press
  # wait too.
  defp early_go?(%{type: :player}, request),
    do:
      user_initiated?(request) and
        Application.get_env(:bezgelor_world, :player_go_waits_for_effect_delay, false) != true

  defp early_go?(_unit, _request), do: false

  # A spell with a delayed Transference row (Nano Virus: 300 ms) keeps its Go at the delay: the
  # client is only known to hold back the results of `go_delayed_row?/1`'s types by their
  # DelayTime, so an early Go could show a Transference's damage and heal before the hit.
  defp early_go_spell?(spell4) do
    spell4.id
    |> Store.get_spell4_effects()
    |> Enum.all?(fn effect ->
      Map.get(effect, :effectType) != @effect_transference or
        (Map.get(effect, :delayTime) || 0) == 0
    end)
  end

  # A row's hit timing (`HitTiming.timing/3`, `move_delay/2`) after an early Go (`go_shift`): a
  # row already timed waits the shift longer, and an instant hit or heal the client holds back
  # by its DelayTime (`go_delayed_row?/1`) waits the shift; the rest land at the Go, as before.
  defp go_timing(timing, effect, params) do
    case Map.get(params, :go_shift, 0) do
      shift when is_integer(shift) and shift > 0 ->
        cond do
          timing != nil -> %{timing | animation_ms: timing.animation_ms + shift}
          go_delayed_row?(effect) -> %{missile: nil, animation_ms: shift}
          true -> nil
        end

      _ ->
        timing
    end
  end

  # A row whose result the client shows after its EffectInfo DelayTime (Spell.HitTiming): an
  # instant (not periodic) Damage, Heal, DistanceDependentDamage, DistributedDamage, HealShields
  # or DamageShields.
  defp go_delayed_row?(effect) do
    Map.get(effect, :effectType) in Missile.timed_types() and
      (Map.get(effect, :tickTime) || 0) == 0
  end

  # A ground cast's field unit (Spell.FieldUnit): the client sends its missiles there (0x140545760)
  # and takes the target-placed telegraphs' rotation from it.
  defp primary_target(_unit, %{field_unit: %{guid: guid}, target_id: guid}), do: guid

  defp primary_target(%{type: :creature}, %{target_id: target})
       when is_integer(target) and target > 0,
       do: target

  # A unit's activate spell names the unit: the client looks up the unit's overrides (its
  # activate cast time, text and visual group) by the primary target (0x14053d1f0).
  defp primary_target(_unit, %{activate_unit: unit_id}) when is_integer(unit_id) and unit_id > 0,
    do: unit_id

  # A cast the server makes at a unit other than the caster (a proxy row's spell cast at each unit
  # the proxy hit, a periodic proxy's tick on its holder) names that unit as its primary target. The
  # client sends a spell's missiles of `originUnitEnum` 0 and `targetFlags` 0x2 from the caster to
  # the primary target (0x140545760): with the caster named, Mending Probes' HoT (41334, missile
  # 5333, a revolver) flew from the Medic to the Medic on every ally's cast, so the probes only
  # circled the Medic. docs/research/2026-10-23-mending-probes.md.
  defp primary_target(%{guid: guid}, %{user_initiated: false, target_id: target})
       when is_integer(target) and target > 0 and target != guid,
       do: target

  defp primary_target(unit, _request), do: unit.guid

  # The class mechanic's alternate spell (Spell4.spell4IdMechanicAlternateSpell):
  # a Spellslinger under Spell Surge (a spell of spell group 615, its buff)
  # casts the surged version of an ability it presses (Quick Draw 43468 ->
  # 76002), whose innate cost is the 25 Spell Power (vital 19, Spell Surge).
  @spell_surge_group 615

  defp mechanic_alternate(spell4, unit, %{spell4_base_id: _} = request) do
    with true <- user_initiated?(request),
         alt when is_integer(alt) and alt > 0 <- mechanic_alternate_id(spell4),
         true <-
           Enum.any?(
             Map.get(unit, :auras, []),
             &(@spell_surge_group in Store.get_spell4_groups(&1))
           ),
         {:ok, surged} <- Store.get(:spells, alt) do
      {:ok, surged}
    else
      _ -> {:ok, spell4}
    end
  end

  defp mechanic_alternate(spell4, _unit, _request), do: {:ok, spell4}

  defp fetch_spell4(%{spell4_id: id}, _tier), do: Store.get(:spells, id)
  defp fetch_spell4(request, tier), do: Store.get_spell4_for_tier(request.spell4_base_id, tier)

  defp active?(until, now), do: is_integer(until) and until > now

  # A direct attack can break stealth as soon as it starts. Keep Lethal's
  # confirmed bonus with that attack, including its nonperiodic damage proxies.
  defp lethal_crit_group(%{periodic_origin: true}, _unit, _now), do: nil

  defp lethal_crit_group(%{user_initiated: false} = request, _unit, _now),
    do: Map.get(request, :lethal_crit_group)

  defp lethal_crit_group(
         _request,
         %{type: :player, stealthed?: true, forced_actions: auras},
         now
       ),
       do: ForcedAction.lethal_crit_group(auras, now)

  defp lethal_crit_group(_request, _unit, _now), do: nil

  defp user_initiated?(request), do: Map.get(request, :user_initiated, true)

  # The cast of a unit's activate spell (ClientActivateUnitCast, a ClientSideInteraction's
  # follow-up): ServerSpellStart sets "use creature overrides".
  defp activation?(request),
    do: is_integer(Map.get(request, :activate_unit)) and request.activate_unit > 0

  # The unit's Creature2 activateSpellCastTime replaces the spell's cast time, as in the
  # client (`Zone.ClientSideInteractions.activate_cast_time/3`).
  defp with_activate_cast_time(spell4, %{activate_cast_time: ms}) when is_integer(ms) and ms > 0,
    do: %{spell4 | cast_time: ms}

  defp with_activate_cast_time(spell4, _request), do: spell4

  # A creature's cast on itself with no telegraph and no point takes its AoE targets round the
  # creature (Blade-Wind's Shock 40599, proxied on himself by Static Field every 4 s: 360 degrees,
  # 50 m, 5 targets). Such a cast had no "telegraph" target at all; other casts keep theirs.
  # Only the spells in @round_caster_spells do this: the same rule for every creature spell of
  # this kind (629 of them in our creature data) waits for a survey of what it turns on.
  defp round_caster(%{ground_position: {_, _, _}} = cast, _unit), do: cast

  defp round_caster(%{spell4: %{id: id}} = cast, %{
         type: :creature,
         guid: guid,
         position: {_, _, _} = at
       })
       when id in @round_caster_spells do
    if Map.get(cast, :target_id) in [0, nil, guid],
      do: Map.put(cast, :ground_position, at),
      else: cast
  end

  defp round_caster(cast, _unit), do: cast

  # A player's ability that proxies its hit at the unit it took (Esper Crush 32812: the cone's closest foe,
  # then Proxy 42297, "the 4 closest foes within 4 m" of it; Engineer's Unstable Anomaly 34669 the same, 5 m)
  # casts a spell with no telegraph of its own and a Spell4AoeTargetConstraints circle (`maxRange`, 360
  # degrees): the circle is round that unit. Without the point such a cast hit only its primary target
  # (reports #1007). Returns the cast placed at the unit, or nil when this is not such a cast.
  # `config :bezgelor_world, :proxy_circle_at_target, false` leaves the old reading.
  defp circle_at_proxy_target(%{ground_position: {_, _, _}}, _unit, _world), do: nil

  # A Soldier's SWAT tool (the Burrow Buster Grenade 28564 of "SWAT: Fire in the Hole", mission 1028,
  # issue 992) is the player's own cast with the same shape: no telegraph, its damage aimed at the
  # telegraph targets, a constraints circle (10 m, 10 targets). It is thrown at the unit the player
  # has targeted, or lands at the Soldier's feet with none. `config :bezgelor_world,
  # :swat_tool_circle, false` leaves the old reading (the tool hits nothing).
  defp circle_at_proxy_target(
         %{user_initiated: true, spell4: %{id: spell4_id}} = cast,
         %{type: :player} = unit,
         world
       ) do
    with true <- Application.get_env(:bezgelor_world, :swat_tool_circle, true) == true,
         true <- BezgelorData.Paths.swat_tool_spell?(spell4_id),
         {_, _, _} = at <- swat_tool_point(cast, unit, world) do
      circle_of_constraints(cast, at)
    else
      _ -> nil
    end
  end

  defp circle_at_proxy_target(
         %{user_initiated: false, target_id: id} = cast,
         %{type: :player, guid: guid},
         world
       )
       when is_integer(id) and id != 0 and id != guid do
    with true <- Application.get_env(:bezgelor_world, :proxy_circle_at_target, true) == true,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id) do
      circle_of_constraints(cast, at)
    else
      _ -> nil
    end
  end

  defp circle_at_proxy_target(_cast, _unit, _world), do: nil

  # A SWAT tool closes what a mission asks it to close in one hit (the Burrow Buster Grenade and the
  # Canimid Burrows, "SWAT: Fire in the Hole"). A burrow has the health of a level 12 creature (about
  # 5000) and the grenade deals about 150, so the mission could not be finished; no source says how
  # retail closed it. Designed: the hit takes the unit's whole health. `config :bezgelor_world, :swat_tool_closes, false` leaves the plain damage.
  defp swat_closes(
         %{id: spell4_id},
         %{type: :creature, creature_id: creature_id, health: health},
         dealt
       )
       when is_integer(creature_id) and is_integer(health) and health > dealt do
    if Application.get_env(:bezgelor_world, :swat_tool_closes, true) == true and
         BezgelorData.Paths.swat_tool_spell?(spell4_id) and
         MapSet.member?(BezgelorData.Paths.soldier_kill_targets(), creature_id),
       do: health,
       else: dealt
  end

  defp swat_closes(_spell4, _victim, dealt), do: dealt

  # The cast placed at `at` when its AoE target constraints are a circle (`maxRange` above 0, 360
  # degrees or none), else nil.
  defp circle_of_constraints(cast, at) do
    case Store.spell4_aoe_target_constraints(cast.spell4.id) do
      %{maxRange: max, angle: angle}
      when is_number(max) and max > 0 and (is_nil(angle) or angle == 360) ->
        Map.put(cast, :ground_position, at)

      _ ->
        nil
    end
  end

  # Where a SWAT tool lands: at the unit the player targeted (not itself), or at the player.
  defp swat_tool_point(cast, unit, world) do
    with id when is_integer(id) and id != 0 <- Map.get(cast, :target_id),
         false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world, :unit),
         %{position: {_, _, _} = at} <- lookup.(id) do
      at
    else
      _ -> Map.get(unit, :position)
    end
  end

  # A ChargeRelease stage's cast: its press had the global cooldown.
  defp ignores_global_cooldown?(request), do: Map.get(request, :ignore_global_cooldown, false)

  defp root_spell4_id(%{root_spell4_id: root}, _spell4) when is_integer(root) and root > 0,
    do: root

  defp root_spell4_id(_cast, spell4), do: spell4.id

  # -- targets and effects (NexusForever SelectTargets / ExecuteEffects) --------

  defp spell4_id_of(%{spell4: %{id: id}}), do: id
  defp spell4_id_of(_cast), do: nil

  # Targets in selection order: %{flags, unit, effects: []}, and why the cast's primary target
  # was not hit (nil when it was, or there was none): `BezgelorWorld.Sight.reaches/4`.
  defp select_targets(cast, unit, telegraphs, world, phase) do
    {primary, missed} =
      case cast do
        # A ground cast's field unit stands where it was placed (Spell.FieldUnit).
        %{field_unit: %{guid: id} = field, target_id: id} ->
          {[target(@target_primary, FieldUnit.unit(field))], nil}

        _ ->
          with id when is_integer(id) and id != 0 <- cast.target_id,
               false <- id == unit.guid,
               lookup when is_function(lookup, 1) <- Map.get(world, :unit),
               %{} = target <- lookup.(id) do
            case primary_reach(cast.spell4, unit, target, world) do
              :ok -> {[target(@target_primary, target)], nil}
              why -> {[], why}
            end
          else
            _ -> {[], nil}
          end
      end

    # A spell often has several Spell4Telegraph rows: hit areas and decals for the client to draw.
    # Rows with TelegraphDamageFlags 0x40 are never drawn by the client; when an execution has any,
    # they are its hit areas and the rest are decals (Telekinetic Strike: one hidden row, two decals,
    # one hit). Without one, every row is a hit area, and rows of identical geometry are one target
    # (a stop-gap: two preview decals, a placement reticle and its decal). See
    # BezgelorWorld.Spell.TelegraphRows and docs/research/2026-10-13-telegraph-rows.md.
    # Lanes a Proxy child hits with its own hidden row are that child's, not the cast's (Gamma Rays).
    hit_areas =
      telegraphs
      |> TelegraphRows.without_proxy_lanes(spell4_id_of(cast), phase)
      |> TelegraphRows.hit_areas()

    telegraphed =
      for t <- hit_areas,
          candidate <-
            units_near(
              world,
              t.position,
              Telegraph.search_radius(t) + @search_margin,
              fn candidate ->
                candidate.guid != unit.guid and not FieldUnit.field_unit?(candidate) and
                  candidate.guid not in Map.get(cast, :spared, []) and
                  Telegraph.inside?(
                    t,
                    flat_position(cast, t, candidate.position),
                    Map.get(candidate, :hit_radius, 1.0)
                  )
              end
            ),
          do: {t, candidate.guid, target(@target_telegraph, candidate)}

    # A unit inside two different hit areas is selected twice, as in NexusForever.
    telegraphed =
      if TelegraphRows.merge_identical?(hit_areas),
        do:
          Enum.uniq_by(telegraphed, fn {t, guid, _target} ->
            {TelegraphRows.geometry_key(t), guid}
          end),
        else: telegraphed

    telegraphed = Enum.map(telegraphed, fn {_t, _guid, target} -> target end)

    # An area spell takes at most its AoE target count of the units in its hit areas (Mending
    # Probes: "yourself and 4 allies"), the ones it is for, by its selection rule (Spell.AoeTargets).
    taken =
      cast
      |> AoeTargets.limit(unit, Enum.map(telegraphed, & &1.unit), &can_damage?/2)
      |> MapSet.new(& &1.guid)

    telegraphed = Enum.filter(telegraphed, &MapSet.member?(taken, &1.unit.guid))

    # A cast placed at a point with no telegraph takes its "telegraph" targets by the spell's AoE
    # target constraints round the point (Spell.AoeTargets).
    # Not when the primary target was out of reach (`missed`): the foes round it are not hit either.
    circle = if telegraphs == [] and missed == nil, do: circle_at_proxy_target(cast, unit, world)

    telegraphed =
      cond do
        telegraphs != [] ->
          telegraphed

        # A player's proxied cast with no telegraph takes the units round the unit it was cast at, the
        # unit itself being its primary target (below).
        circle != nil ->
          for u <- AoeTargets.select(circle, unit, world, &can_damage?/2),
              u.guid != cast.target_id,
              do: target(@target_telegraph, u)

        true ->
          Enum.map(
            AoeTargets.select(round_caster(cast, unit), unit, world, &can_damage?/2),
            &target(@target_telegraph, &1)
          )
      end

    # A creature's spell with no telegraph at all whose effects aim at
    # "telegraph" targets (the Bruiser Bot's Crush: a channel proxying its hit,
    # targetFlags 4, no Spell4Telegraph row) hits its primary target: with no
    # shape there is nothing else it could mean. Designed (NexusForever would
    # hit nothing); players' spells keep the strict reading.
    primary =
      if telegraphs == [] and Map.get(unit, :type) == :creature,
        do: Enum.map(primary, &%{&1 | flags: Bitwise.bor(@target_primary, @target_telegraph)}),
        else: primary

    # The unit that circle is round is inside it: it is hit by the rows aimed at the telegraph too.
    primary =
      if circle != nil,
        do: Enum.map(primary, &%{&1 | flags: Bitwise.bor(&1.flags, @target_telegraph)}),
        else: primary

    # Spells for "yourself or an ally" (Spell4TargetMechanic 4: Mind Over Body,
    # Phantasmal Armor) land on the caster unless an ally is targeted.
    {caster_flags, primary} =
      if self_or_ally?(cast.spell4) and
           not Enum.any?(primary, &SupportEffects.healable?(&1.unit, unit)),
         do: {Bitwise.bor(@target_caster, @target_primary), []},
         else: {@target_caster, primary}

    # A cast that names its own caster as the primary target (a pad's boost cast
    # on the rider, a self-buff the client aimed at itself): the caster is also
    # the primary target, so effect rows aimed at the primary target (the pad
    # boosts' UnitPropertyModifier with targetFlags 2) land on it. Without the
    # flag those rows had no target and were dropped. The flag only selects
    # rows: the client names its own guid on nearly every press (a Discharge
    # at a mob too), so it must not reach the wire, where 0x4 plays the
    # spell's hit reactions on the caster (`target_info_flags/3`).
    caster_target =
      if Map.get(cast, :target_id) == unit.guid and
           Bitwise.band(caster_flags, @target_primary) == 0,
         do: Map.put(target(Bitwise.bor(caster_flags, @target_primary), unit), :self_named, true),
         else: target(caster_flags, unit)

    {[caster_target | primary] ++ telegraphed, missed}
  end

  # A hostile primary target between a player and a creature, either way, is hit only within
  # the spell's reach, in the player's view of the creature and in line of sight (BezgelorWorld.Sight):
  # a creature does not hit a player who can't see it, and a player's cast doesn't land on a
  # creature out of its range. Checked at each execution; a hit the client times (a missile, a
  # swing) checks the line again when it lands (`on_impact/6`). Other pairs (allies, pets,
  # players in a duel) are as before. `:ok`, or why not.
  defp primary_reach(spell4, unit, target, world) do
    with true <- player_creature_pair?(unit, target),
         why when why != :ok <-
           BezgelorWorld.Sight.reaches(unit, target, spell4, Map.get(world, :world_id)),
         true <- can_damage?(target, unit) do
      Logger.debug(
        "[Spell] #{unit.type} #{unit.guid} spell4 #{spell4.id}: primary target #{target.guid} not hit (#{inspect(why)})"
      )

      why
    else
      _ -> :ok
    end
  end

  # A player and a creature, either way round.
  defp player_creature_pair?(unit, target),
    do:
      {Map.get(unit, :type), Map.get(target, :type)} in [
        {:creature, :player},
        {:player, :creature}
      ]

  @doc """
  Is target `t` (`%{flags, unit}`) of a cast by `caster_unit` a targeted hit, one that lands only
  in line of sight (`BezgelorWorld.Sight`): the cast's primary target, a player and a creature
  hostile to each other? A telegraph's targets are not.
  """
  @spec targeted_hit?(map(), map()) :: boolean()
  def targeted_hit?(%{flags: flags, unit: target}, caster_unit),
    do:
      Bitwise.band(flags, @target_primary) != 0 and target.guid != caster_unit.guid and
        player_creature_pair?(caster_unit, target) and can_damage?(target, caster_unit)

  # A player whose targeted hit the terrain kept from its target is told so: Caster_Needs_LoS,
  # which the client shows as "Your target must be within line of sight". No client cast id:
  # the cast was confirmed already, and an id would drop the pending cast it names
  # (0x1405a5010). A creature's caster has no one to tell.
  defp out_of_sight(:no_line_of_sight, unit, spell4_id), do: line_of_sight_result(unit, spell4_id)
  defp out_of_sight(_why, _unit, _spell4_id), do: []

  defp line_of_sight_result(%{type: :player}, spell4_id),
    do: [cast_result(0, spell4_id, @cast_result_caster_needs_los)]

  defp line_of_sight_result(_unit, _spell4_id), do: []

  @target_mechanic_self_or_ally 4

  defp self_or_ally?(%{base_spell_id: base}) do
    case Store.get_spell4_base(base) do
      {:ok, entry} -> Map.get(entry, :spell4TargetMechanicId) == @target_mechanic_self_or_ally
      :error -> false
    end
  end

  defp self_or_ally?(_spell4), do: false

  defp target(flags, unit), do: %{flags: flags, unit: unit, effects: []}

  defp units_near(world, position, radius) do
    case Map.get(world, :units_near) do
      fun when is_function(fun, 2) -> fun.(position, radius)
      _ -> []
    end
  end

  # The units near `position` that `keep?` takes. `keep?` reads only a unit's guid, position, hit
  # radius and field-unit flag, so a world with `units_near_where` (the zone's) can answer it before
  # building each creature's whole unit; otherwise `units_near` filtered, the same units in order.
  defp units_near(world, position, radius, keep?) do
    case Map.get(world, :units_near_where) do
      fun when is_function(fun, 3) -> fun.(position, radius, keep?)
      _ -> world |> units_near(position, radius) |> Enum.filter(keep?)
    end
  end

  # A player's cast that selected no target for one of its damage or heal effects: the debug log
  # then says the spell4 id and how many targets each effect of that execution selected (0
  # included), which tells a cast that went off at nothing from one whose damage was dropped
  # later.
  defp log_zero_targets(spell4, unit, targets, phase, emm, {telegraphs, world}) do
    if Map.get(unit, :type) == :player and Logger.compare_levels(Logger.level(), :debug) != :gt do
      counts =
        spell4.id
        |> Store.get_spell4_effects()
        |> Enum.filter(&(CastMethod.in_phase?(&1, phase) and Vital.emm_applies?(&1, emm)))
        |> Enum.map(fn effect ->
          selected =
            Enum.count(targets, &(Bitwise.band(&1.flags, Map.get(effect, :targetFlags, 0)) != 0))

          {effect, selected}
        end)

      if Enum.any?(counts, fn {effect, selected} ->
           selected == 0 and Map.get(effect, :effectType) in [@effect_damage, @effect_heal]
         end) do
        per_effect =
          Enum.map_join(counts, ", ", fn {effect, selected} ->
            "#{Map.get(effect, :id, 0)}:#{Map.get(effect, :effectType, 0)}:#{selected}"
          end)

        Logger.debug(
          "[Spell] spell4 #{spell4.id} selected no target for a damage or heal effect " <>
            "(effect:id:type:targets #{per_effect}); #{aim_note(unit, telegraphs, world)}"
        )
      end
    end
  end

  # A `flat` cast measures a unit as if it stood at the telegraph's own height.
  defp flat_position(%{flat: true}, %{position: {_, y, _}}, {x, _, z}), do: {x, y, z}
  defp flat_position(_cast, _t, position), do: position

  # Where the caster stood and faced, and the nearest unit it could have hurt within
  # the search radius of the execution's shapes, with its distance and its angle off
  # the caster's facing (bez-vnq: a cone that missed because the server's yaw was stale).
  defp aim_note(unit, telegraphs, world) do
    {x, y, z} = unit.position
    yaw = yaw(unit)
    radius = Enum.reduce(telegraphs, 0.0, &max(&2, Telegraph.search_radius(&1))) + @search_margin

    nearest =
      nearest_unit(
        world,
        unit.position,
        radius,
        &(&1.guid != unit.guid and can_damage?(&1, unit))
      )

    where = "caster at (#{fmt(x)}, #{fmt(y)}, #{fmt(z)}) yaw #{fmt(yaw)}"

    case nearest do
      nil ->
        where <> ", no hostile unit within #{fmt(radius)} m"

      target ->
        off = Telegraph.angle_to(unit.position, target.position) - yaw
        degrees = :math.atan2(:math.sin(off), :math.cos(off)) * 180 / :math.pi()

        where <>
          ", nearest hostile #{target.guid} at #{fmt(Telegraph.distance(unit.position, target.position))} m, " <>
          "#{fmt(degrees)} deg off facing"
    end
  end

  # The nearest unit near `position` that `accept?` takes: a world with `nearest_where` (the zone's) finds it
  # without building every unit; otherwise the nearest of `units_near` filtered.
  defp nearest_unit(world, position, radius, accept?) do
    case Map.get(world, :nearest_where) do
      fun when is_function(fun, 3) ->
        fun.(position, radius, accept?)

      _ ->
        world
        |> units_near(position, radius)
        |> Enum.filter(accept?)
        |> Enum.min_by(&Telegraph.distance(position, &1.position), fn -> nil end)
    end
  end

  defp fmt(n), do: :erlang.float_to_binary(n / 1, decimals: 1)

  # Does a player's execution strike a hostile unit: a damage, transference or proxy row of its
  # phase reaching a selected unit the player can damage? The zone puts a player in combat on its
  # next creature tick (up to 250 ms) after a creature takes it on, so the execution that opened a
  # fight saw its caster out of combat, and so did the casts it set off: an Engineer's first Pulse
  # Blast at a new creature, and a Flak Cannon's first shot, built no Volatility ("Add N
  # Volatility", InCombat 903).
  # One that strikes nothing (a blast at the air) leaves the caster as the zone has it.
  @striking_effects [@effect_damage, 0x0C, @effect_transference, @effect_proxy]

  defp strikes?(%{type: :player, in_combat?: true}, _spell4, _targets, _phase, _emm), do: false

  defp strikes?(%{type: :player} = unit, spell4, targets, phase, emm) do
    rows =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.filter(fn row ->
        Map.get(row, :effectType) in @striking_effects and CastMethod.in_phase?(row, phase) and
          Vital.emm_applies?(row, emm)
      end)

    hostile =
      if rows == [], do: [], else: for(t <- targets, strikable?(t.unit, unit), do: t.flags)

    Enum.any?(rows, fn row ->
      Enum.any?(hostile, &(Bitwise.band(Map.get(row, :targetFlags, 0) || 0, &1) != 0))
    end)
  end

  defp strikes?(_unit, _spell4, _targets, _phase, _emm), do: false

  # A unit other than the caster that it can damage. A unit without the fields that tells (an
  # activation target the caller only gave a position) is not.
  defp strikable?(%{guid: guid}, %{guid: guid}), do: false

  defp strikable?(%{entity_type: _, alive?: _, health: _} = target, unit),
    do: can_damage?(target, unit)

  defp strikable?(_target, _unit), do: false

  # Run every effect row on its targets. Returns the targets with their effect
  # results, the actions (combat logs, damage) and the spells proxied to the caster.
  defp execute_effects(spell4, caster_unit, targets, world, params) do
    phase = Map.get(params, :phase, -1)
    emm = Map.get(params, :emm)

    if(params[:visual_only], do: [], else: Store.get_spell4_effects(spell4.id))
    # A multiphase execution runs its phase's effects; an EMM spend picks
    # among the effects by how much it spent.
    |> Enum.filter(&(CastMethod.in_phase?(&1, phase) and Vital.emm_applies?(&1, emm)))
    |> Enum.map(
      &(&1
        |> bound_periodic_damage(spell4)
        |> cap_duration(Map.get(params, :aura_duration_ms)))
    )
    |> Enum.reduce({targets, [], []}, &run_effect(&1, spell4, caster_unit, &2, world, params))
  end

  # A cast asked to last at most `ms` (`:aura_duration_ms`): its timed effects are cut to
  # that, so the aura and the ServerSpellGo TimeRemaining agree.
  defp cap_duration(effect, ms) when is_integer(ms) and ms > 0 do
    case Map.get(effect, :durationTime) do
      duration when is_integer(duration) and duration > ms -> Map.put(effect, :durationTime, ms)
      _ -> effect
    end
  end

  defp cap_duration(effect, _ms), do: effect

  # A field's periodic damage lasts the field (`AuraEffects.bounded/2`): the Damage and
  # Transference rows with a tickTime, no durationTime and flag 0x2 of a spell with a duration
  # (519 rows, 81 of player abilities, all of the Aura cast method: Telekinetic Storm 7 s,
  # Pyrokinetic Flame 6 s, Unsteady Miasma 3 s). Without a durationTime the row was taken for an
  # instant hit and struck once. Designed: a spell of endless duration (0xFFFFFFFF, 158 rows)
  # keeps its single hit rather than tick for good.
  @endless_duration 0xFFFF_FFFF

  defp bound_periodic_damage(effect, spell4) do
    if Map.get(effect, :effectType) in [@effect_damage, @effect_transference] and
         (Map.get(effect, :tickTime) || 0) > 0 and
         (Map.get(spell4, :duration) || 0) < @endless_duration,
       do: AuraEffects.bounded(effect, spell4),
       else: effect
  end

  # Damage, DistanceDependentDamage and Transference: what a damage immunity (SpellEffectImmunity
  # dataBits00 8, "Immune to Damage") is shown for.
  @damage_types [@effect_damage, 0x0C, @effect_transference]

  @doc """
  Run one Spell4Effects row of `spell4` on the selected `targets` (as
  `execute/5` does for each row): the effect dispatch, without a zone.
  `acc` is `{targets, actions, proxies}`: the targets (`%{flags, unit,
  effects}`, the flags saying which of the row's targetFlags each matches),
  the actions so far and the proxied casts so far; returns it updated. A row
  no handler takes returns `acc` unchanged (the semantic registry's
  generalisation test, `test/semantics/generalisation_test.exs`, runs every
  row through this).
  """
  @spec run_effect(map(), map(), map(), {list(), list(), list()}, world(), map()) ::
          {list(), list(), list()}
  def run_effect(
        effect,
        spell4,
        caster_unit,
        {targets, actions, proxies} = acc,
        world \\ %{},
        params \\ %{}
      ) do
    flags = Map.get(effect, :targetFlags, 0)
    type = Map.get(effect, :effectType, 0)

    # SpellEffectImmunity and SpellImmunity (Spell.AuraEffects): a target immune to the row's
    # effect type, or to its spell (`spell_immune?/3`), is left out of it (its flags cleared for
    # this row only); a damage row shows it immune.
    case for(
           {t, i} <- Enum.with_index(targets),
           Bitwise.band(t.flags, flags) != 0,
           immune?(t.unit, type, caster_unit) or spell_immune?(t.unit, spell4, caster_unit),
           do: i
         ) do
      [] ->
        dispatch_effect(effect, spell4, caster_unit, acc, world, params)

      immune ->
        masked =
          Enum.reduce(immune, targets, fn i, ts -> List.update_at(ts, i, &%{&1 | flags: 0}) end)

        logs =
          if type in @damage_types,
            do: for(i <- immune, do: immune_log(caster_unit, Enum.at(targets, i).unit, spell4)),
            else: []

        {after_targets, actions, proxies} =
          dispatch_effect(
            effect,
            spell4,
            caster_unit,
            {masked, actions ++ logs, proxies},
            world,
            params
          )

        restored =
          Enum.reduce(immune, after_targets, fn i, ts ->
            List.update_at(ts, i, &%{&1 | flags: Enum.at(targets, i).flags})
          end)

        {restored, actions, proxies}
    end
  end

  # Immune to the effect type: an aura of SpellEffectImmunity on the unit (`:effect_immunities`,
  # Spell.Unit), against effects from anyone but the unit itself (designed: a boss's
  # "Immune to CCStates" does not stop its own Moment of Opportunity).
  defp immune?(unit, type, caster_unit),
    do:
      unit.guid != caster_unit.guid and
        MapSet.member?(Map.get(unit, :effect_immunities) || MapSet.new(), type)

  @doc """
  Is `unit` immune to `spell4` (a SpellImmunity aura, `:spell_immunities`, `Spell.AuraEffects`)
  when `caster_unit` casts it? Selector 0 names the Spell4, 1 its Spell4Base, 2 a spell group
  it is in. Not against the unit's own spells.
  """
  @spec spell_immune?(map(), map(), map()) :: boolean()
  def spell_immune?(unit, spell4, caster_unit) do
    case Map.get(unit, :spell_immunities) do
      [_ | _] = immunities when unit.guid != caster_unit.guid ->
        Enum.any?(immunities, &spell_matches?(&1, spell4))

      _ ->
        false
    end
  end

  defp spell_matches?({0, id}, spell4), do: spell4.id == id
  defp spell_matches?({1, id}, spell4), do: Map.get(spell4, :base_spell_id) == id
  defp spell_matches?({2, group}, spell4), do: group in Store.get_spell4_groups(spell4.id)
  defp spell_matches?(_immunity, _spell4), do: false

  # CombatLogImmune: the client shows the hit as immune.
  defp immune_log(caster_unit, victim, spell4) do
    log =
      encode(%ServerCombatLog{
        entry:
          {:immune,
           %{
             cast_data: %{
               caster_id: caster_unit.guid,
               target_id: victim.guid,
               spell4_id: spell4.id,
               combat_result: @combat_result_avoid
             }
           }}
      })

    {:to_all, :server_combat_log, log}
  end

  defp lethal_stealth_crit?(%{lethal_crit_group: group} = params, spell4)
       when is_integer(group) do
    group in Store.get_spell4_groups(spell4.id) or
      group in Store.get_spell4_groups(Map.get(params, :root_spell4_id, spell4.id))
  end

  defp lethal_stealth_crit?(_params, _spell4), do: false

  defp dispatch_effect(effect, spell4, caster_unit, {targets, actions, proxies}, world, params) do
    random = Map.get(world, :random)
    # The cast its chain began with names a hit's spell for the procs (`source()`).
    calc_opts =
      [
        root_spell4_id: Map.get(params, :root_spell4_id, 0),
        periodic_origin: Map.get(params, :periodic_origin, false),
        lethal_stealth_crit: lethal_stealth_crit?(params, spell4)
      ] ++
        if(random, do: [random: random], else: [])

    support_effects = SupportEffects.types()
    flags = Map.get(effect, :targetFlags, 0)
    type = Map.get(effect, :effectType, 0)
    EffectCoverage.record(effect)

    cond do
      type == @effect_support_stuck ->
        free? = Map.get(effect, :dataBits00, 0) != 0

        stuck =
          for %{unit: %{type: :player, guid: guid}, flags: target_flags} <- targets,
              Bitwise.band(target_flags, flags) != 0,
              do: {:support_stuck, guid, free?}

        {targets, actions ++ stuck, proxies}

      type in [
        @effect_teleport,
        @effect_rapid_transport,
        @effect_housing_teleport,
        @effect_housing_escape
      ] ->
        effect_id = next_effect_id(world)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0,
            do: apply_travel_effect(type, effect, effect_id, t, index, params, acc),
            else: acc
        end)

      # A SummonVehicle the rule does not allow (summon_vehicle_ok?/1) is ignored, as before it was handled.
      type == @effect_summon_vehicle and not summon_vehicle_ok?(effect) ->
        {targets, actions, proxies}

      type in [
        @effect_summon_mount,
        @effect_summon_vehicle,
        @effect_unlock_mount,
        @effect_give_schematic
      ] ->
        effect_id = next_effect_id(world)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0,
            do: apply_mount_effect(type, effect, effect_id, t, index, spell4, acc),
            else: acc
        end)

      # Lasting effects (auras) and the effects that act on them
      # (Spell.AuraEffects): crowd control, property modifiers, fluff, HoTs,
      # periodic proxies, procs, interrupt armor, stealth, dispels.
      AuraEffects.handles?(effect) and type != @effect_modify_spell_cooldown and
          (AuraEffects.proc_caster_apply_at_event?(effect) or
             Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit)) ->
        effect_id = next_effect_id(world)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0,
            do:
              AuraEffects.apply(
                effect,
                effect_id,
                current_target(acc, index),
                index,
                spell4,
                caster_unit,
                acc
              ),
            else: acc
        end)

      # Activate (NexusForever has no handler): the player's spell succeeded on a
      # unit, so the unit was used: `{:unit_activated, player, unit}` credits its
      # quest, path and activity objectives (Zone.Instance.unit_activated/3). Only a
      # player's cast on a creature counts; a creature's cast with the row does not.
      # PetCastSpell (NexusForever has no handler): the player's pets of the summon spell
      # dataBits00 cast dataBits01 (the Engineer's "Artillery Bot - Player Cast - Barrage": the
      # Artillerybot of 42814 casts its target finder 49502). The zone finds the pets.
      type == @effect_pet_cast_spell ->
        pet_casts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              Map.get(effect, :dataBits00, 0) > 0 and Map.get(effect, :dataBits01, 0) > 0,
              do:
                {:pet_cast, t.unit.guid, Map.get(effect, :dataBits00),
                 Map.get(effect, :dataBits01)}

        {targets, actions ++ pet_casts, proxies}

      type == @effect_activate and Map.get(caster_unit, :type) == :player ->
        fire? = Map.get(effect, :id) == @incendiary_grenade_activate

        {targets, activations} =
          Enum.map_reduce(targets, [], fn t, activations ->
            if Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :creature do
              if fire? do
                # SpellGo omits units without effects. Report the grenade hit and keep the
                # shack in view through its attached visual, but credit the activation now.
                info = %{entry: effect, effect_unique_id: next_effect_id(world)}

                action =
                  {:unit_activated, caster_unit.guid, t.unit.guid, @incendiary_grenade_visual_ms}

                {%{t | effects: t.effects ++ [info]}, [action | activations]}
              else
                {t, [{:unit_activated, caster_unit.guid, t.unit.guid} | activations]}
              end
            else
              {t, activations}
            end
          end)

        {targets, actions ++ Enum.reverse(activations), proxies}

      # NPCForceAIMovement (NexusForever has no handler): the player's pets go to the cast's
      # ground point and hold it (Go To Location 41693, its only player spell; Zone.Pets).
      type == @effect_npc_force_ai_movement and Map.get(caster_unit, :type) == :player and
          is_tuple(params[:ground_position]) ->
        {targets, actions ++ [{:pets_go_to, caster_unit.guid, params[:ground_position]}], proxies}

      # SetBusy and DespawnUnit (NexusForever has no handler): the unit a creature spell lands on
      # is marked busy / leaves (Spell.UnitEffects has the evidence; Zone.Instance applies them).
      type in UnitEffects.types() ->
        {targets, actions ++ UnitEffects.actions(effect, targets), proxies}

      # SummonTrap (NexusForever has no handler): a trap unit where the row lands (Tether Mine at
      # its field unit) that casts its spell for the caster when a foe comes near (Spell.Traps).
      type == Traps.type() ->
        {targets, actions ++ Traps.actions(effect, targets, caster_unit, spell4), proxies}

      # SummonCreature (NexusForever has no handler): creatures put where the row lands, for the
      # caster, for the row's duration (Spell.Summons: Fear Fetish Mojo's Moodie Fear Fetish).
      type == Summons.type() ->
        {targets, actions ++ Summons.actions(effect, targets, caster_unit, spell4), proxies}

      # QuestAdvanceObjective (NexusForever has no handler): dataBits00 the Quest2 id,
      # dataBits01 the 0-based index of the objective in the quest, dataBits02 the amount, for
      # each player it hits (PlayerQuests.objective_advanced/4 has the evidence).
      type == @effect_quest_advance_objective and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        quest_id = Map.get(effect, :dataBits00, 0)
        index = Map.get(effect, :dataBits01, 0)
        amount = max(Map.get(effect, :dataBits02, 1), 1)

        advances =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and quest_id != 0 and
                Prerequisite.met?(Map.get(effect, :prerequisiteIdTargetApply, 0), t.unit),
              do: {:quest_advance_step, t.unit.guid, quest_id, index, amount}

        {targets, actions ++ advances, proxies}

      # Resurrect: `{:resurrect_request, target, caster, fraction, spell4_id}`
      # for each player it hits (BezgelorWorld.Zone.DeathHooks.rez_request/5).
      type == @effect_resurrect ->
        fraction =
          case <<Map.get(effect, :dataBits00, 0) || 0::unsigned-32>> do
            <<f::float-32>> when f > 0 and f <= 1 -> f
            _ -> 0.25
          end

        requests =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player and
                t.unit.guid != caster_unit.guid,
              do:
                {:resurrect_request, t.unit.guid, caster_unit.guid, fraction,
                 Map.get(spell4, :id, 0)}

        {targets, actions ++ requests, proxies}

      # AchievementAdvance: each player it hits advances achievement dataBits00 by
      # dataBits01 (at least one): `{:achievement_advance, target, id, amount}`.
      type == @effect_achievement_advance ->
        achievement_id = Map.get(effect, :dataBits00, 0)
        amount = max(Map.get(effect, :dataBits01, 1), 1)

        advances =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and achievement_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:achievement_advance, t.unit.guid, achievement_id, amount}

        {targets, actions ++ advances, proxies}

      # GiveItemToPlayer: each player it hits gets dataBits01 (at least one) of Item2
      # dataBits00 (the Soldier's Weapon Locker: 55643 gives the Atom Neutralizer Gun 37259):
      # `{:give_item, target, item_id, count}` (`Zone.Instance`).
      type == @effect_give_item_to_player ->
        item_id = Map.get(effect, :dataBits00, 0)
        count = max(Map.get(effect, :dataBits01, 1), 1)

        gifts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and item_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:give_item, t.unit.guid, item_id, count}

        {targets, actions ++ gifts, proxies}

      # AddSpell: each player it hits learns Spell4 dataBits00 (`{:learn_spell, target, id}`):
      # the Advanced and Expert Riding Licenses (60333, 60338) teach the Riding Skill passives
      # 75441 and 75442, which modify the MountSpeedMultiplier while the player rides
      # (`Zone.Mounts`).
      type == @effect_add_spell ->
        spell = Map.get(effect, :dataBits00, 0)

        learns =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and spell != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:learn_spell, t.unit.guid, spell}

        {targets, actions ++ learns, proxies}

      # Disembark: each player it hits leaves its mount (the Riding Licenses end with it, so the
      # next summon rides at the new speed).
      type == @effect_disembark ->
        dismounts =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              do: {:dismount, t.unit.guid}

        {targets, actions ++ dismounts, proxies}

      # PathXpModify: each player it hits gains dataBits00 experience on its active path
      # (`{:path_xp, target, amount}`): "Uncovering Discovery" 1, "Path XP Reward - Battlegrounds"
      # 10, "PTR Path Level Up" 30.
      type == @effect_path_xp_modify ->
        amount = Map.get(effect, :dataBits00, 0)

        gains =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and amount > 0 and
                Map.get(t.unit, :type) == :player,
              do: {:path_xp, t.unit.guid, amount}

        {targets, actions ++ gains, proxies}

      # TitleGrant (NexusForever HandleEffectTitleGrant): dataBits00 is the
      # CharacterTitle, granted to each player it hits.
      type == @effect_title_grant and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        title_id = Map.get(effect, :dataBits00, 0)

        grants =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and title_id != 0 and
                Map.get(t.unit, :type) == :player,
              do: {:title_grant, t.unit.guid, title_id}

        {targets, actions ++ grants, proxies}

      # Action set progress (BezgelorWorld.Zone.SpecHooks.grant/3), for each
      # player the effect hits.
      type in [
        @effect_unlock_action_bar,
        @effect_give_ability_points,
        @effect_unlock_inlaid_augment,
        @effect_give_augment_power
      ] and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        value = Map.get(effect, :dataBits00, 0)

        grant =
          case type do
            @effect_unlock_action_bar -> {:unlock_spec, value}
            @effect_give_ability_points -> {:tier_points, value}
            @effect_unlock_inlaid_augment -> {:unlock_amp, value}
            @effect_give_augment_power -> {:amp_power, value}
          end

        grants =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and Map.get(t.unit, :type) == :player,
              do: {:spec_grant, t.unit.guid, grant}

        {targets, actions ++ grants, proxies}

      # LearnDyeColor, UnlockPetFlair, UnlockVanityPet and SummonVanityPet
      # (NexusForever SpellEffectHandler): dataBits00 is the GenericUnlockEntry,
      # PetFlair, Spell4 (the pet's spell) or Creature2 respectively, applied to
      # each player the effect hits (`{:appearance_effect, guid, kind, id}`).
      is_map_key(@appearance_effects, type) ->
        kind = Map.fetch!(@appearance_effects, type)
        id = Map.get(effect, :dataBits00, 0)

        hits =
          for t <- targets,
              Bitwise.band(t.flags, flags) != 0 and id != 0 and Map.get(t.unit, :type) == :player,
              do: {:appearance_effect, t.unit.guid, kind, id}

        {targets, actions ++ hits, proxies}

      # Effects gated on the caster (e.g. the Warrior auto-attack's proxies)
      # only run when it meets their prerequisite.
      type in [
        @effect_vital_modifier,
        @effect_sap_vital,
        @effect_damage,
        @effect_proxy,
        @effect_proxy_linear_ae,
        @effect_transference,
        @effect_distributed_damage
      ] and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        effect_id = next_effect_id(world)
        timing = go_timing(HitTiming.timing(effect, spell4, caster_unit), effect, params)

        # DistributedDamage (Warrior Rive, Stalker Maelstrom; no handler before, so they did no
        # damage): the units the row hits share its damage evenly. Designed split.
        calc_opts =
          if type == @effect_distributed_damage do
            hit = Enum.count(targets, &(Bitwise.band(&1.flags, flags) != 0))
            Keyword.put(calc_opts, :share, 1 / max(hit, 1))
          else
            calc_opts
          end

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0 and target_apply?(effect, t, caster_unit) do
            opts =
              defer_hit_at_impact(
                calc_opts,
                timing,
                t,
                caster_unit,
                spell4.id,
                acc,
                params[:announce_cast_id]
              )

            on_impact(
              acc,
              apply_effect(type, effect, effect_id, t, index, spell4, caster_unit, opts, acc),
              timing,
              t,
              caster_unit,
              params
            )
          else
            acc
          end
        end)

      type in support_effects and
          Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterApply, 0), caster_unit) ->
        effect_id = next_effect_id(world)
        timing = HitTiming.timing(effect, spell4, caster_unit) || move_delay(effect, spell4)
        {timing, calc_opts} = shield_heal_timing(timing, effect, spell4, calc_opts)
        timing = go_timing(timing, effect, params)

        targets
        |> Enum.with_index()
        |> Enum.reduce({targets, actions, proxies}, fn {t, index}, acc ->
          if Bitwise.band(t.flags, flags) != 0 do
            opts =
              defer_health_heal_at_impact(
                calc_opts,
                type,
                timing,
                t,
                caster_unit,
                acc,
                params[:announce_cast_id]
              )

            result =
              on_impact(
                acc,
                SupportEffects.apply(
                  type,
                  effect,
                  effect_id,
                  current_target(acc, index),
                  index,
                  spell4,
                  caster_unit,
                  opts,
                  acc
                ),
                timing,
                t,
                caster_unit,
                params
              )

            if type == @effect_heal, do: track_healing(result, acc, t.unit.guid), else: result
          else
            acc
          end
        end)

      true ->
        {targets, actions, proxies}
    end
  end

  # A hit the client times by the spell's missile or the caster's animation (Spell.HitTiming)
  # lands when the missile arrives or the swing connects: what the row did to the unit (the health
  # it took or gained, its combat log, the threat) waits in `{:impact, ms, unit_guid, actions}`.
  # ServerSpellGo registers the target and effect at once. Deferred damage and healing leave
  # the result to the impact so the client cannot queue a stale number. `before` is the accumulator
  # the row started from. A targeted hit lands only if the
  # terrain does not cover the line when it lands (the zone checks, `BezgelorWorld.Sight`); if it
  # does, the player caster is told why instead (`out_of_sight/3`).
  # A ForcedMove row moves its unit at its own delayTime, not with the rows the execution waited
  # for (`effect_delay/1`): the move changes where the casts proxied before it put their
  # telegraphs. Gate (34355) stuns along its path (Proxy 30436 at 140 ms, a 4 by 19 m rectangle
  # ahead of the caster) and blinks 20 m forward at 200 ms; moved at 140 ms, the stun was placed
  # at the landing point and hit nothing the Spellslinger passed through (bez-h1e7: no Spellslinger
  # could interrupt the Sim-Turret in front of them). The move lands as a timed hit does
  # (`{:impact, ms, unit, actions}`), on a unit still there and alive.
  defp move_delay(effect, spell4) do
    with @effect_forced_move <- Map.get(effect, :effectType),
         ms when ms > 0 <- (Map.get(effect, :delayTime) || 0) - effect_delay(spell4) do
      %{missile: nil, animation_ms: ms}
    else
      _ -> nil
    end
  end

  # Shield Surge gives the capacity proxy an earlier row delay. Resolve the heal
  # at its own delay, with the target's shield state at impact rather than at Go.
  defp shield_heal_timing(timing, %{id: @shield_surge_heal_effect} = effect, spell4, opts) do
    delay = max((Map.get(effect, :delayTime) || 0) - effect_delay(spell4), 0)

    if delay > 0 do
      timing = timing || %{missile: nil, animation_ms: 0}

      {%{timing | animation_ms: timing.animation_ms + delay},
       Keyword.put(opts, :defer_shield_heal, true)}
    else
      {timing, opts}
    end
  end

  defp shield_heal_timing(timing, _effect, _spell4, opts), do: {timing, opts}

  defp shield_heal_impact?({:impact, _, _, [{:resolve_shield_heal, _, _}], _}), do: true
  defp shield_heal_impact?(_action), do: false

  # Timed player health heals keep their rolls, but the landing decides what is overheal.
  defp defer_health_heal_at_impact(
         opts,
         @effect_heal,
         %{} = timing,
         %{unit: %{type: :player}} = t,
         %{type: :player} = caster,
         {targets, _, _},
         cast_id
       ) do
    case impact_delay(timing, t, caster, targets) do
      0 ->
        opts

      ms when ms <= @max_finish_hold ->
        Keyword.merge(opts, defer_health_heal: true, announce_cast_id: cast_id)

      _ ->
        Keyword.put(opts, :defer_health_heal, true)
    end
  end

  defp defer_health_heal_at_impact(opts, _type, _timing, _t, _caster, _acc, _cast_id), do: opts

  # Keep the roll, but settle live defenses and personal marks on arrival.
  defp defer_hit_at_impact(opts, %{} = timing, t, caster, spell4_id, {targets, _, _}, cast_id) do
    if live_hit_state?(t.unit, caster, [spell4_id, opts[:root_spell4_id]]) do
      case impact_delay(timing, t, caster, targets) do
        0 ->
          opts

        ms when ms <= @max_finish_hold ->
          Keyword.merge(opts, defer_hit: true, announce_cast_id: cast_id)

        _ ->
          Keyword.put(opts, :defer_hit, true)
      end
    else
      opts
    end
  end

  defp defer_hit_at_impact(opts, _timing, _t, _caster, _spell4_id, _acc, _cast_id), do: opts

  defp live_hit_state?(%{type: :player, absorb_pools: _}, _caster, _spells), do: true

  # Harvest nodes use an exact health pulse. Preserve the existing path for
  # them and for NPC hits that cannot be affected by a personal mark.
  defp live_hit_state?(
         %{type: :creature, entity_type: entity_type, personal_damage_modifiers: _} = target,
         %{type: :player} = caster,
         spells
       )
       when entity_type != 5,
       do: PersonalSpellModifiers.live_npc_hit?(caster, target, spells)

  defp live_hit_state?(_target, _caster, _spells), do: false

  defp on_impact(_before, acc, nil, _t, _caster_unit, _params), do: acc

  defp on_impact(
         {_, before, _},
         {targets, actions, proxies} = acc,
         timing,
         t,
         caster_unit,
         params
       ) do
    landed = Enum.drop(actions, length(before))

    ms = impact_delay(timing, t, caster_unit, targets)

    blocked =
      if targeted_hit?(t, caster_unit),
        do: line_of_sight_result(caster_unit, Map.get(params, :root_spell4_id, 0))

    if landed == [] or ms == 0,
      do: acc,
      else: {targets, before ++ [{:impact, ms, t.unit.guid, landed, blocked}], proxies}
  end

  defp impact_delay(timing, t, caster, targets),
    do: HitTiming.impact_ms(timing, caster.position, impact_position(targets, t, caster))

  # Where the missile flies to: the unit hit, or the spell's primary target when the unit hit is
  # the caster (0x140543460).
  defp impact_position(targets, %{unit: %{guid: guid}}, %{guid: guid} = caster_unit) do
    case Enum.find(
           targets,
           &(&1.unit.guid != guid and Bitwise.band(&1.flags, @target_primary) != 0)
         ) do
      %{unit: unit} -> unit.position
      nil -> caster_unit.position
    end
  end

  defp impact_position(_targets, t, _caster_unit), do: t.unit.position

  # The target at `index` as the effects so far left it.
  defp current_target({targets, _actions, _proxies}, index), do: Enum.at(targets, index)

  # A Rapid Transport is paid for when it goes: its teleport names the TaxiNode (`taxi_node`),
  # whose fare (`BezgelorWorld.RapidTransport`) is taken as the trip is made.
  defp fare(@effect_rapid_transport, location, params),
    do: Map.put(location, :taxi_node, params[:taxi_node])

  defp fare(_type, location, _params), do: location

  # Teleport (dataBits00 = WorldLocation2, facing unchanged) and RapidTransport
  # (the cast's TaxiNode -> its WorldLocation2, facing as the entry) on a player
  # target: NexusForever SpellEffectHandler.HandleEffectTeleport /
  # HandleEffectRapidTransport call Player.TeleportTo; the zone has the
  # target's connection do it (`{:teleport, guid, location}`). NexusForever's
  # RapidTransport builds the facing quaternion from Facing0 twice (always yaw
  # 0 for these entries); the entry's real facing is used here.
  #
  # A creature a Teleport lands on is moved (`{:teleport_unit, guid, position}`; the zone moves it
  # as a ForcedMove does) only when its script asked for that spell (the unit's `teleport_to`,
  # Spell4 id => `:location`, the spell's WorldLocation, or a position of its own): Gromka's Teleport
  # (Bottom) 76206 and (Top) 76207 name the two ends of her room. Designed: other dungeons' data and
  # scripts name Teleport spells that have never moved a creature here, none of them tried, and a
  # WorldLocation may be in another world.
  defp apply_travel_effect(type, effect, effect_id, t, index, params, acc) do
    {targets, actions, proxies} = acc

    location =
      case type do
        # A Teleport without a WorldLocation is the Recall spell: to the bind
        # point (the zone resolves it, BezgelorWorld.Zone.ServiceHooks.recall/2).
        @effect_teleport ->
          case Map.get(effect, :dataBits00, 0) do
            0 ->
              {:ok, :recall}

            world_location ->
              with {:ok, location} <- Teleport.world_location(world_location),
                   do: {:ok, %{location | rotation: nil}}
          end

        # The residence: the zone resolves it (BezgelorWorld.Zone.HousingHooks.recall/2).
        @effect_housing_teleport ->
          {:ok, :house}

        @effect_housing_escape ->
          {:ok, :escape}

        @effect_rapid_transport ->
          with node_id when is_integer(node_id) <- params[:taxi_node],
               {:ok, node} <- Store.get_taxi_node(node_id),
               do: Teleport.world_location(node.worldLocation2Id)
      end

    case {Map.get(t.unit, :type), location} do
      {:player, {:ok, :recall}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:recall, t.unit.guid}], proxies}

      {:player, {:ok, :house}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:house_recall, t.unit.guid}], proxies}

      {:player, {:ok, :escape}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        {targets, actions ++ [{:housing_escape, t.unit.guid}], proxies}

      {:player, {:ok, location}} ->
        info = %{entry: effect, effect_unique_id: effect_id}
        targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
        travel = {:teleport, t.unit.guid, fare(type, location, params)}
        {targets, actions ++ [travel], proxies}

      {:creature, {:ok, %{position: position}}} when type == @effect_teleport ->
        case Map.fetch(Map.get(t.unit, :teleport_to) || %{}, Map.get(effect, :spellId)) do
          {:ok, asked} ->
            to = if asked == :location, do: position, else: asked
            info = %{entry: effect, effect_unique_id: effect_id}
            targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})
            {targets, actions ++ [{:teleport_unit, t.unit.guid, to}], proxies}

          :error ->
            acc
        end

      _ ->
        acc
    end
  end

  @doc """
  Does a SummonVehicle effect (SpellEffectType 0x06) summon its vehicle for the caster? Only when the
  `:summon_vehicle_effect` switch is on (SUMMON_VEHICLE_EFFECT, default on), the effect targets the
  caster itself (targetFlags bit 1: a row with targetFlags 2 would summon for whoever the spell hits,
  e.g. a Chua Cruiser for a player an NPC's spell lands on), and the UnitVehicle in dataBits01 has a
  pilot seat (numberPilots > 0) for the rider to board. The caster must be a player (checked where
  the effect is applied, `apply_mount_effect/7`).
  """
  @spec summon_vehicle_ok?(map()) :: boolean()
  def summon_vehicle_ok?(effect) do
    Application.get_env(:bezgelor_world, :summon_vehicle_effect, true) == true and
      Bitwise.band(Map.get(effect, :targetFlags, 0), 1) != 0 and
      case Store.get_unit_vehicle(Map.get(effect, :dataBits01, 0)) do
        {:ok, %{numberPilots: pilots}} when is_integer(pilots) and pilots > 0 -> true
        _ -> false
      end
  end

  # SummonMount (NexusForever HandleEffectSummonMount: dataBits00 Creature2,
  # dataBits01 UnitVehicle, dataBits04 the pilot's ItemDisplay) and UnlockMount
  # (HandleEffectUnlockMount: dataBits00 the mount's Spell4) on a player: the
  # zone summons the mount (`{:summon_mount, guid, effect}`) or adds the mount
  # spell to the player's spells (`{:unlock_mount, guid, spell4_id}`).
  defp apply_mount_effect(type, effect, effect_id, t, index, spell4, acc) do
    {targets, actions, proxies} = acc

    if Map.get(t.unit, :type) == :player do
      info = %{entry: effect, effect_unique_id: effect_id}
      targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

      action =
        case type do
          # SummonVehicle takes the same summon as SummonMount (Zone.Mounts.summon/3).
          type when type in [@effect_summon_mount, @effect_summon_vehicle] ->
            {:summon_mount, t.unit.guid,
             %{
               spell4_id: spell4.id,
               creature_id: Map.get(effect, :dataBits00, 0),
               vehicle_id: Map.get(effect, :dataBits01, 0),
               item_display_id: Map.get(effect, :dataBits04, 0)
             }}

          @effect_unlock_mount ->
            {:unlock_mount, t.unit.guid, Map.get(effect, :dataBits00, 0)}

          # A schematic item or recipe (BezgelorWorld.Zone.TradeskillHooks)
          @effect_give_schematic ->
            {:give_schematic, t.unit.guid, Map.get(effect, :dataBits00, 0)}
        end

      {targets, actions ++ [action], proxies}
    else
      acc
    end
  end

  # A damage, vital, transference or proxy row's prerequisite on its target (prerequisiteIdTargetApply),
  # checked with the caster as the other unit: Impale's and Stagger's positional rows (type 108)
  # land only from where they ask. A prerequisite with a condition type `Spell.Prerequisite` has no
  # rule for is not checked, so an unknown condition never stops a hit.
  defp target_apply?(effect, t, caster_unit) do
    id = Map.get(effect, :prerequisiteIdTargetApply, 0)
    id in [0, nil] or not Prerequisite.handled?(id) or Prerequisite.met?(id, t.unit, caster_unit)
  end

  # A Proxy row's target prerequisite (dataBits07), checked with the caster as the other unit.
  # One with a condition `Spell.Prerequisite` has no rule for (`handled?/1`) is not checked, so an
  # unknown condition never stops a proxy that started before. A periodic Proxy row runs through
  # `Spell.AuraEffects` and is not checked here.
  defp proxy_target_holds?(id, target, caster),
    do: id in [0, nil] or not Prerequisite.handled?(id) or Prerequisite.met?(id, target, caster)

  # Whirlwind's Empower and Tier 8 Unstable Anomaly's High Voltage follow the
  # damage row on the same target. A fully absorbed hit still has a damage result.
  @unstable_anomaly_high_voltage_proxy 228_832
  @landed_stack_proxy_rows [
    209_929,
    209_930,
    209_931,
    209_932,
    209_933,
    @unstable_anomaly_high_voltage_proxy
  ]
  defp proxy_target_eligible?(%{id: id}, %{effects: effects}, _caster)
       when id in @landed_stack_proxy_rows,
    do: Enum.any?(effects, &match?(%{entry: %{effectType: @effect_damage}, damage: %{}}, &1))

  # Ruin's bonus proxy runs between the normal and stealth DoT rows. Either DoT needs a
  # damageable target that is not immune, even if the target still appears in the telegraph.
  defp proxy_target_eligible?(%{id: 229_867}, %{unit: target}, caster),
    do: can_apply_periodic_damage?(target, caster) and not immune?(target, @effect_damage, caster)

  defp proxy_target_eligible?(_effect, _target, _caster), do: true

  # Soldier mission 1712: Plant Explosives proxies a ground hazard from the Fuel Tank,
  # not a player attack. The ordinary proxy moves the blast to the player and cannot hit them.
  defp apply_effect(
         @effect_proxy,
         %{id: 69_065, dataBits00: 34_729} = effect,
         effect_id,
         %{unit: %{creature_id: 31_125, guid: tank}} = target,
         index,
         %{id: 34_728},
         %{type: :player},
         _opts,
         {targets, actions, proxies}
       ) do
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{target | effects: target.effects ++ [info]})
    {targets, actions ++ [{:fuel_tank_blast, tank}], proxies}
  end

  # A proxy makes the caster cast another spell (NexusForever has the *target*
  # cast it; the tables disagree: spells proxied from telegraph targets put
  # their effects on the primary target or the caster, as Relentless Strikes'
  # hit does with its Kinetic Energy grant, Vital on the caster). On a target
  # other than the caster, that target is the proxied cast's primary target.
  #
  # dataBits04 caps the proxied casts per execution (1, or 0xFFFFFFFF for one
  # per target), dataBits06 is a caster prerequisite (all 470 non-zero
  # values are Prerequisite ids) and dataBits07 a prerequisite on the target,
  # checked with the caster as the other unit (all 257 non-zero values are
  # Prerequisite ids): Fissure's 180568 proxies the Devastator Probes detonation
  # only onto a target carrying a probe of this Medic (29942).
  defp apply_effect(@effect_proxy, effect, effect_id, t, index, spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    fired = Enum.count(proxies, &(&1.proxy_effect_id == effect_id))

    proxies =
      if fired < proxy_limit(effect) and
           proxy_target_eligible?(effect, t, caster_unit) and
           Prerequisite.met?(Map.get(effect, :dataBits06, 0), caster_unit) and
           proxy_target_holds?(Map.get(effect, :dataBits07, 0), t.unit, caster_unit) do
        target =
          cond do
            t.unit.guid != caster_unit.guid -> %{target_id: t.unit.guid}
            self_proxy?(effect, t, caster_unit, spell4) -> %{target_id: caster_unit.guid}
            true -> %{}
          end

        proxies ++
          [
            effect
            |> proxied_spell()
            |> Map.merge(target)
            |> Map.put(:proxy_effect_id, effect_id)
            |> Map.put(:proxy_delay_ms, proxy_delay(effect, spell4))
          ]
      else
        proxies
      end

    {targets, actions, proxies}
  end

  # ProxyLinearAE: the caster casts dataBits00 at each point of a line from the unit the row hit,
  # along the caster's facing turned by dataBits01 (Spell.LinearProxy), one point after another
  # (`spread_ms`, which every caster waits for). Each cast lands at its point (`ground_position`,
  # and `proxy_point` for its telegraphs placed at the caster). The row's own delayTime is waited
  # for as a Proxy's is (`proxy_delay/2`).
  defp apply_effect(
         @effect_proxy_linear_ae,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster_unit,
         _opts,
         acc
       ) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    proxies =
      case {LinearProxy.spell4_id(effect), Map.get(t.unit, :position)} do
        {id, {_, _, _} = origin} when id > 0 ->
          proxies ++
            for point <- LinearProxy.points(effect, origin, yaw(caster_unit)) do
              %{
                spell4_id: id,
                proxy_effect_id: effect_id,
                proxy_delay_ms: proxy_delay(effect, spell4),
                spread_ms: point.at_ms,
                ground_position: point.position,
                proxy_point: %{position: point.position, yaw: point.yaw}
              }
            end

        _ ->
          proxies
      end

    {targets, actions, proxies}
  end

  # VitalModifier: change the target's Vital dataBits00 by dataBits01 (signed).
  # The zone applies it (players only) and tells the client the new value.
  defp apply_effect(
         @effect_vital_modifier,
         effect,
         effect_id,
         t,
         index,
         _spell4,
         caster,
         _opts,
         acc
       ) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    action =
      {:modify_vital, t.unit.guid, Map.get(effect, :dataBits00, 0),
       Vital.signed(Map.get(effect, :dataBits01, 0)) * vital_modifier_stacks(effect, caster)}

    {targets, actions ++ [action], proxies}
  end

  # DistributedDamage: a Damage whose amount the units it hits share (`opts[:share]`, set in
  # dispatch_effect/6; DamageCalculator reads the row's dataBits00/01 as for Damage).
  defp apply_effect(
         @effect_distributed_damage,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster_unit,
         opts,
         acc
       ),
       do:
         apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc)

  # SapVital: the target's Vital dataBits00 changes by a share of its maximum, dataBits02 (a
  # float, percent). dataBits03 1 gives it, and a negative percent then takes it; 0 and 2 take it.
  # The zone applies it. dataBits01 and 04 are not read.
  defp apply_effect(@effect_sap_vital, effect, effect_id, t, index, _spell4, _caster, _opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    percent =
      case <<Map.get(effect, :dataBits02, 0) || 0::unsigned-32>> do
        <<f::float-32>> -> f
        _ -> 0.0
      end

    sign = if Map.get(effect, :dataBits03, 0) == 1, do: 1, else: -1
    percent = if sign == -1, do: abs(percent), else: percent
    vital = Map.get(effect, :dataBits00, 0)

    action =
      if percent != 0 and vital > 0,
        do: [{:sap_vital, t.unit.guid, vital, sign * percent / 100}],
        else: []

    {targets, actions ++ action, proxies}
  end

  # Damage over time (a tickTime and a duration): an aura on the target that
  # deals the effect's damage every tick for the duration (`periodic_tick/3`,
  # driven by the zone). The SpellGo entry shows it as a debuff.
  defp apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc)
       when is_map_key(effect, :tickTime) and
              :erlang.map_get(:tickTime, effect) > 0 and
              is_map_key(effect, :durationTime) and
              :erlang.map_get(:durationTime, effect) > 0 do
    {targets, actions, proxies} = acc

    if can_apply_periodic_damage?(t.unit, caster_unit) do
      info = %{entry: effect, effect_unique_id: effect_id, time_remaining: effect.durationTime}
      targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

      aura = %{
        effect_unique_id: effect_id,
        effect_id: effect.id,
        spell4_id: spell4.id,
        type: @effect_damage,
        cc_state: nil,
        caster_guid: caster_unit.guid,
        duration: effect.durationTime,
        periodic: %{
          effect: effect,
          spell4: spell4,
          caster: attacker(caster_unit),
          tick_ms: effect.tickTime,
          root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)
        }
      }

      {targets, actions ++ [{:apply_aura, t.unit.guid, aura}], proxies}
    else
      acc
    end
  end

  # Transference (5, the Stalker's Nano Virus): Damage that heals the caster
  # by the damage dealt times dataBits05 (a float, 1.0); periodic rows too (the
  # DoT's ticks heal, see periodic_tick/3). Designed: NexusForever has no
  # handler. The direct hit's combat log is the client's Transference entry; a tick's
  # is a Damage entry and a Heal entry.
  defp apply_effect(
         @effect_transference,
         effect,
         effect_id,
         t,
         index,
         spell4,
         caster_unit,
         opts,
         acc
       ) do
    {_targets, before, _proxies} = acc

    {targets, actions, proxies} =
      apply_effect(
        @effect_damage,
        effect,
        effect_id,
        t,
        index,
        spell4,
        caster_unit,
        opts,
        acc
      )

    dealt =
      actions
      |> Enum.drop(length(before))
      |> Enum.map(fn
        {:damage, _, n, _} -> n
        _ -> 0
      end)
      |> Enum.sum()

    # The hit's Transference entry carries the heal's line, so none of its own.
    {targets, actions ++ transfer_heal(caster_unit, effect, dealt, spell4, false), proxies}
  end

  defp apply_effect(@effect_damage, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    victim = current_unit(targets, t.unit)
    info = %{entry: effect, effect_unique_id: effect_id}

    {info, new_actions} =
      cond do
        can_damage?(victim, caster_unit) ->
          damage_target(victim, caster_unit, effect, spell4, info, opts)

        # An evading creature (leashed, running home) is immune: the client
        # shows it (CombatLogImmune) and nothing lands.
        Map.get(victim, :evading?, false) and victim.alive? ->
          log =
            encode(%ServerCombatLog{
              entry:
                {:immune,
                 %{
                   cast_data: %{
                     caster_id: caster_unit.guid,
                     target_id: victim.guid,
                     spell4_id: spell4.id,
                     combat_result: @combat_result_avoid
                   }
                 }}
            })

          {Map.put(info, :dropped, true), [{:to_all, :server_combat_log, log}]}

        true ->
          {info, []}
      end

    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    # A launch preview is not a landed hit and must not suppress later effect rows.
    targets =
      if opts[:defer_hit],
        do: targets,
        else: track_health(targets, victim.guid, Map.get(info, :damage))

    {targets, actions ++ new_actions, proxies}
  end

  # Rage's 250 ms child drains 5 Kinetic Energy for each current stack.
  # Per-caster counts count an application, not each of its three effect rows.
  defp vital_modifier_stacks(%{id: 210_352}, %{guid: guid} = caster),
    do: caster |> Map.get(:aura_caster_stacks, %{}) |> Map.get({79_757, guid}, 0)

  defp vital_modifier_stacks(_effect, _caster), do: 1

  # dataBits00 is the Spell4 to cast, or with dataBits08 = 1 a Spell4Base cast at
  # the caster's tier (the Warrior auto-attack proxies Relentless Strikes, base
  # 18309, this way; read as a Spell4 id, 18309 is an unrelated Brawler stun).
  # The proxy effect's own delayTime beyond the delay the whole execution already waited
  # (`effect_delay/1`): the proxied spell is cast that much later (`{:delayed_cast, ms, request}`)
  # by a player, and by a creature that opts in (`delay_proxies` in its script flags, #303);
  # other creatures cast it at once.
  defp proxy_delay(effect, spell4),
    do: max((Map.get(effect, :delayTime) || 0) - effect_delay(spell4), 0)

  # Players always wait: Leap's ForcedMove (43051) proxies its landing hit (43046, 700 ms) and
  # the landing has to happen where and when the jump ends, not at take-off. Creatures keep
  # the opt-in because the older encounter scripts sequence such chains themselves (#303).
  defp delays_proxies?(%{type: :player}), do: true
  defp delays_proxies?(unit), do: Map.get(unit, :delay_proxies, false)

  # Personal Defense Unit's caster-targeted proxy delivers mitigation whose effect rows
  # target the child's primary unit, not its caster. All of its ranks use this layout.
  defp self_proxy?(%{targetFlags: @target_caster}, _target, %{type: :player}, %{
         base_spell_id: 28_614
       }),
       do: true

  # A creature's explicitly self-targeted Primary proxy passes itself on as the target
  # (the tutorial turret's Moment of Opportunity 85472 proxies Turret Immune this way).
  defp self_proxy?(effect, t, caster_unit, _spell4) do
    flags = Map.get(effect, :targetFlags, 0) || 0

    Map.get(caster_unit, :type) == :creature and Map.get(t, :self_named, false) and
      Bitwise.band(flags, @target_primary) != 0 and Bitwise.band(flags, @target_caster) == 0 and
      Prerequisite.met?(Map.get(effect, :prerequisiteIdTargetApply, 0), caster_unit)
  end

  # A ground-targeted cast aimed at no unit: its Proxy rows aimed at the primary target cast their
  # spell once, at the point (`with_ground_position/3` passes it on): GOOP Cannon 36528's row 176863
  # casts 69964, whose 5 m circle lands there. Designed: retail put an invisible unit at the point
  # (Spell4Base creature2IdPositionalAoe, Creature2 "Invisible Unit for Field Spell Visuals") as the
  # cast's primary target; until that unit exists, the point stands in for it for Proxy rows only.
  defp ground_proxies(spell4, %{ground_position: {_, _, _}}, targets, unit, params) do
    if Enum.any?(targets, &(Bitwise.band(&1.flags, @target_primary) != 0)) do
      []
    else
      for effect <- Store.get_spell4_effects(spell4.id),
          Map.get(effect, :effectType) == @effect_proxy,
          Map.get(effect, :id) != @unstable_anomaly_high_voltage_proxy,
          CastMethod.in_phase?(effect, Map.get(params, :phase, -1)),
          Vital.emm_applies?(effect, Map.get(params, :emm)),
          flags = Map.get(effect, :targetFlags, 0) || 0,
          Bitwise.band(flags, @target_primary) != 0 and Bitwise.band(flags, @target_caster) == 0,
          Prerequisite.met?(Map.get(effect, :dataBits06, 0), unit),
          do: effect |> proxied_spell() |> Map.put(:proxy_delay_ms, proxy_delay(effect, spell4))
    end
  end

  defp ground_proxies(_spell4, _cast, _targets, _unit, _params), do: []

  # False Retreat's Return (Spell.DesignedLinks.marker_creature/2): the caster's own marker, the
  # nearest living unit of the creature the first press summoned that the caster owns, within the
  # Return's AoE range (Spell4AoeTargetConstraints maxRange, else its range), is its telegraph
  # target. nil marker for every other execution.
  defp with_marker(targets, spell4, cast, unit, world) do
    with id when is_integer(id) <-
           DesignedLinks.marker_creature(spell4, root_spell4_id(cast, spell4)),
         range = marker_range(spell4),
         %{} = marker <-
           world
           |> units_near(unit.position, range + @search_margin)
           |> Enum.filter(fn u ->
             Map.get(u, :creature_id) == id and Map.get(u, :owner_guid) == unit.guid and
               Map.get(u, :alive?, true) and
               Telegraph.distance(unit.position, u.position) <= range
           end)
           |> Enum.min_by(&Telegraph.distance(unit.position, &1.position), fn -> nil end) do
      targets =
        if Enum.any?(targets, &(&1.unit.guid == marker.guid)),
          do: targets,
          else: targets ++ [target(@target_telegraph, marker)]

      {targets, marker}
    else
      _ -> {targets, nil}
    end
  end

  defp marker_range(spell4) do
    case Store.spell4_aoe_target_constraints(spell4.id) do
      %{maxRange: max} when is_number(max) and max > 0 -> max / 1
      _ -> (Map.get(spell4, :max_range) || 0.0) / 1
    end
  end

  # The casts proxied at the marker carry its position as their point, so the Damage Proxy they
  # cast at the caster takes its foes round the marker (`with_ground_position/3`).
  defp at_marker(proxies, nil), do: proxies

  defp at_marker(proxies, %{guid: guid, position: position}) do
    Enum.map(proxies, fn
      %{target_id: ^guid} = proxied -> Map.put(proxied, :ground_position, position)
      proxied -> proxied
    end)
  end

  defp proxy_limit(effect) do
    case Map.get(effect, :dataBits04, 0) do
      n when is_integer(n) and n > 0 and n < 0xFFFF_FFFF -> n
      _ -> :infinity
    end
  end

  defp proxied_spell(effect) do
    case Map.get(effect, :dataBits08, 0) do
      1 -> %{spell4_base_id: Map.get(effect, :dataBits00, 0), tier: 1}
      _ -> %{spell4_id: Map.get(effect, :dataBits00, 0)}
    end
  end

  # NexusForever HandleEffectDamage: target.CanAttack(caster); between a player
  # and a creature, the player's view of the creature's faction (the client's
  # rule, Faction.units_hostile?/2). Players can't be attacked by players
  # (NexusForever Player.CanAttack is always false), except by their opponent
  # in an active duel (Zone.Duels.hostile?/2), whatever their factions.
  defp can_damage?(victim, caster_unit) do
    Unit.attackable?(victim) and victim.alive? and victim.health > 0 and
      not Map.get(victim, :evading?, false) and
      (BezgelorWorld.Zone.Duels.hostile?(victim, caster_unit) or
         BezgelorWorld.Pvp.Combat.hostile?(victim, caster_unit) or
         (not (Map.get(victim, :type) == :player and Map.get(caster_unit, :type) == :player) and
            Faction.units_hostile?(caster_unit, victim)))
  end

  defp can_apply_periodic_damage?(victim, caster_unit),
    do: can_damage?(victim, caster_unit) and not Map.get(victim, :invulnerable?, false)

  @doc "May `caster_unit`'s spells hurt `victim` (Spell.Unit snapshots)? (`Zone.Traps`.)"
  @spec damageable?(map(), map()) :: boolean()
  def damageable?(victim, caster_unit), do: can_damage?(victim, caster_unit)

  # A hit between players of a running battleground: PvP Power / Defense.
  defp pvp_scale(d, factor) when factor == 1.0, do: d

  defp pvp_scale(d, factor) do
    scale = &max(round(&1 * factor), 0)
    d = %{d | adjusted_damage: scale.(d.adjusted_damage)}

    case Map.get(d, :multi_hit) do
      %{raw_scaled_damage: m} = multi -> %{d | multi_hit: %{multi | raw_scaled_damage: scale.(m)}}
      _ -> d
    end
  end

  # A unit a script made `invulnerable` (a boss behind its shield) takes the hit but no damage: it is dropped here, so
  # no number shows (the zone refused it after the Go had shown one: a tester on the client, 2026-12-08). The spell's
  # other effects, an interrupt among them, still land.
  defp damage_target(%{invulnerable?: true}, _caster_unit, _effect, _spell4, info, _opts),
    do: {Map.put(info, :dropped, true), []}

  # A gathering node takes damage only from a player who may gather it (Zone.Harvest): a refused
  # hit lands nothing and shows no number, and the zone tells the player why.
  defp damage_target(victim, caster_unit, effect, spell4, info, opts) do
    case BezgelorWorld.Zone.Harvest.refusal(victim, caster_unit) do
      nil ->
        land_damage(
          victim,
          caster_unit,
          effect,
          spell4,
          info,
          tool_pulse(opts, victim, caster_unit, spell4)
        )

      reason ->
        {Map.put(info, :dropped, true), [{:node_refused, caster_unit.guid, victim.guid, reason}]}
    end
  end

  # A gathering tool's pulse on its node lands the client's own share of the node's health, times
  # the configured multiplier (Harvest.Tools).
  defp tool_pulse(opts, victim, caster_unit, spell4) do
    if BezgelorWorld.Harvest.Tools.node_pulse?(victim, caster_unit, spell4.id),
      do:
        Keyword.merge(opts,
          exact: true,
          share: BezgelorWorld.Harvest.Tools.configured_multiplier()
        ),
      else: opts
  end

  defp land_damage(victim, caster_unit, effect, spell4, info, opts) do
    # The hit's spell, for the procs that name the spells setting them off (Spell.Procs).
    source = %{spell4_id: spell4.id, root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)}
    opts = Keyword.put(opts, :spell4_id, spell4.id)
    opts = if opts[:defer_hit], do: Keyword.put(opts, :defer_shield, true), else: opts

    case DamageCalculator.calculate(attacker(caster_unit), victim, effect, opts) do
      :deflect ->
        log =
          encode(%ServerCombatLog{
            entry:
              {:deflect,
               %{
                 multi_hit: false,
                 cast_data: damage_cast_data(caster_unit, victim, spell4, @combat_result_avoid)
               }}
          })

        {Map.merge(info, %{dropped: true, deflected: true}),
         [{:to_all, :server_combat_log, log}, {:avoided, victim.guid, caster_unit.guid, source}]}

      {:hit, d} ->
        if opts[:defer_hit] do
          # Go creates the target and effect for the missile, but must not queue
          # a floating number based on defenses that can change before impact.
          {caster, effect, spell4} = damage_impact_snapshot(victim, caster_unit, effect, spell4)

          hit = %{
            roll: d,
            caster: caster,
            effect: effect,
            spell4: spell4,
            source: source,
            announce_cast_id: if(announce_damage_effect?(effect), do: opts[:announce_cast_id])
          }

          {Map.put(info, :hit_result, d.combat_result), [{:resolve_hit, victim.guid, hit}]}
        else
          pvp_factor = BezgelorWorld.Pvp.Combat.damage_factor(caster_unit, victim)
          d = pvp_scale(d, pvp_factor)

          {damage, _dealt, actions} =
            hit_actions(victim, caster_unit, effect, spell4, d, source, opts)

          {Map.put(info, :damage, damage), actions}
        end
    end
  end

  # A rolled hit on a creature needs launch state for Lifesteal, Transference,
  # threat and source attribution. The zone supplies live control auras and marks.
  defp damage_impact_snapshot(%{type: :creature}, caster, effect, spell4) do
    {
      Map.take(caster, [
        :guid,
        :type,
        :level,
        :health,
        :max_health,
        :properties,
        :threat_transfers,
        :threat_control,
        :personal_mods,
        :personal_damage_modifiers
      ]),
      Map.take(effect, [:id, :effectType, :threatMultiplier, :dataBits05]),
      %{id: spell4.id}
    }
  end

  defp damage_impact_snapshot(_victim, caster, effect, spell4) do
    # Drop prerequisite data from the player-impact timer's combat snapshot.
    {Map.drop(caster, [:quests, :achievements, :titles, :reputation, :abilities]), effect, spell4}
  end

  @doc false
  def resolve_hit(victim, hit, opts \\ []) do
    %{roll: d, caster: caster, effect: effect, spell4: spell4, source: source} = hit

    # Keep the roll and caster's PvP Offense from launch. Read the target's
    # PvP Defense at impact and scale the damage left after its current shield.
    pvp_factor = BezgelorWorld.Pvp.Combat.damage_factor(caster, victim)
    opts = Keyword.merge(opts, spell4_id: spell4.id, root_spell4_id: source.root_spell4_id)
    d = DamageCalculator.apply_hit_modifiers(d, caster, victim, opts)
    d = victim |> DamageCalculator.apply_shield(d) |> pvp_scale(pvp_factor)

    {_damage, dealt, actions} =
      hit_actions(victim, caster, effect, spell4, d, source,
        defer_hit: true,
        announce_cast_id: hit.announce_cast_id
      )

    if effect.effectType == @effect_transference,
      do: actions ++ transfer_heal(caster, effect, dealt, spell4, false),
      else: actions
  end

  @doc false
  def resolve_health_heal(target, heal, at) do
    {result, [primary_log | rest]} = SupportEffects.resolve_health_heal(target, heal, at)

    if heal.announce_cast_id do
      # Heal's client result handler produces both the primary floater and log.
      [announce_effect_result(heal.announce_cast_id, heal.effect.id, target.guid, result) | rest]
    else
      [primary_log | rest]
    end
  end

  defp damage_cast_data(caster, victim, spell4, result),
    do: %{caster_id: caster.guid, target_id: victim.guid, spell4_id: spell4.id, combat_result: result}

  defp hit_actions(victim, caster_unit, effect, spell4, d, source, opts) do
    cast_data = &damage_cast_data(caster_unit, victim, spell4, &1)
    {d, dealt} = DamageCalculator.land(victim, d)
    dealt = swat_closes(spell4, victim, dealt)
    absorbed = d.absorbed_amount
    # When the Multi-Hit is the killing blow, its own entry says so, not the main hit's.
    killed = d.killed_target and not (get_in(d, [:multi_hit, :killed_target]) || false)

    periodic? = Keyword.get(opts, :periodic, false)
    deferred? = Keyword.get(opts, :defer_hit, false)
    announce_cast_id = opts[:announce_cast_id]

    packets =
      cond do
        deferred? and announce_cast_id ->
          # The announce supplies the primary result. Multi-Hit has its own log and floater.
          result = d |> Map.delete(:multi_hit) |> Map.put(:killed_target, killed)
          [announce_effect_result(announce_cast_id, effect.id, victim.guid, result) | multi_log(d, cast_data)]

        not periodic? and Map.get(effect, :effectType) == @effect_transference ->
          [transference_log(effect, d, cast_data, caster_unit, dealt) | multi_log(d, cast_data)]

        periodic? or deferred? or Map.get(effect, :effectType) not in @client_hit_results ->
          log =
            encode(%ServerCombatLog{
              entry:
                {:damage,
                 %{
                   mitigated_damage: d.adjusted_damage,
                   raw_damage: d.raw_damage,
                   shield: d.shield_absorb_amount,
                   absorption: d.absorbed_amount,
                   overkill: d.overkill_amount,
                   glance: d.glance_amount,
                   target_vulnerable: Map.get(d, :target_vulnerable, false),
                   killed: killed,
                   periodic: periodic?,
                   damage_type: d.damage_type,
                   effect_type: @effect_damage,
                   cast_data: cast_data.(d.combat_result)
                 }}
            })

          [{:to_all, :server_combat_log, log} | multi_log(d, cast_data)]

        true ->
          # The client already logs the immediate hit and Multi-Hit from ServerSpellGo.
          []
      end

    multi_absorbed = get_in(d, [:multi_hit, :absorbed_amount]) || 0

    consumed =
      cond do
        multi_absorbed > 0 and absorbed == List.first(DamageCalculator.absorb_pools(victim)) ->
          [{:consume_absorb, victim.guid, [absorbed, multi_absorbed]}]

        absorbed + multi_absorbed > 0 ->
          [{:consume_absorb, victim.guid, absorbed + multi_absorbed}]

        true ->
          []
      end

    log_creature_hit(caster_unit, victim, d, dealt)

    # The shield took its part (DamageCalculator: ShieldMitigationMax).
    consumed =
      if d.shield_absorb_amount > 0,
        do: consumed ++ [{:consume_shield, victim.guid, d.shield_absorb_amount}],
        else: consumed

    damage_source =
      if dealt == 0 and not periodic? and
           match?(%{type: :player}, victim) and match?(%{type: :player}, caster_unit) and
           absorbed + multi_absorbed + d.shield_absorb_amount > 0,
         do: Map.put(source, :defense_only?, true),
         else: source

    {d, dealt,
     packets ++
       consumed ++
       [{:damage, victim.guid, dealt, damage_source}] ++
       threat(victim, caster_unit, effect, dealt) ++
       lifesteal_heal(caster_unit, dealt + d.shield_absorb_amount) ++
       crit_procs(d, caster_unit, victim, source) ++ multi_procs(d, caster_unit, victim, source) ++
       glance_procs(d, caster_unit, victim, source, periodic: periodic?) ++
       cc_breaks(victim, dealt)}
  end

  # The Transference entry of a direct hit: the damage and, for a player caster, the heal its hit gives
  # (`transfer_heal/5`), capped at the health the caster misses as it struck.
  defp transference_log(effect, d, cast_data, caster_unit, dealt) do
    amount = transfer_amount(caster_unit, effect, dealt)

    missing =
      max((Map.get(caster_unit, :max_health) || 0) - (Map.get(caster_unit, :health) || 0), 0)

    healed = min(amount, missing)

    heals =
      if healed > 0,
        do: [%{unit_id: caster_unit.guid, amount: healed, overheal: amount - healed, vital: 0}],
        else: []

    log =
      encode(%ServerCombatLog{
        entry:
          {:transference,
           %{
             mitigated_damage: d.adjusted_damage,
             raw_damage: d.raw_damage,
             shield: d.shield_absorb_amount,
             absorption: d.absorbed_amount,
             overkill: d.overkill_amount,
             target_vulnerable: Map.get(d, :target_vulnerable, false),
             damage_type: d.damage_type,
             heals: heals,
             cast_data: cast_data.(d.combat_result)
           }}
      })

    {:to_all, :server_combat_log, log}
  end

  # The Multi-Hit's own combat log entry (the client's CombatLogMultiHit, type 6): the extra
  # hit's landed amounts, as a plain hit.
  defp multi_log(%{multi_hit: %{adjusted_damage: amount} = multi} = d, cast_data) do
    log =
      encode(%ServerCombatLog{
        entry:
          {:multi_hit,
           %{
             mitigated_damage: amount,
             raw_damage: multi.raw_damage,
             absorption: multi.absorbed_amount,
             overkill: multi.overkill_amount,
             target_vulnerable: Map.get(d, :target_vulnerable, false),
             killed: multi.killed_target,
             damage_type: d.damage_type,
             effect_type: @effect_damage,
             cast_data: cast_data.(@combat_result_hit)
           }}
      })

    [{:to_all, :server_combat_log, log}]
  end

  defp multi_log(_d, _cast_data), do: []

  # A critical hit (combat result 1): the attacker's procs on a critical hit (Spell.Procs trigger 145).
  defp crit_procs(%{combat_result: 1}, caster_unit, victim, source),
    do: [{:dealt_crit, caster_unit.guid, victim.guid, source}]

  defp crit_procs(_d, _caster_unit, _victim, _source), do: []

  # A Multi-Hit: the attacker's procs on a Multi-Hit (trigger 251; Atomize becomes usable).
  defp multi_procs(%{multi_hit: %{}}, caster_unit, victim, source),
    do: [{:dealt_multi_hit, caster_unit.guid, victim.guid, source}]

  defp multi_procs(_d, _caster_unit, _victim, _source), do: []

  # An attack that glanced: the victim's procs on a glance (trigger 249; Feedback becomes
  # usable). A damage-over-time tick is no attack here.
  defp glance_procs(%{glance_amount: glanced}, caster_unit, victim, source, opts) when glanced > 0 do
    if Keyword.get(opts, :periodic, false) or not glance_procs_enabled?(),
      do: [],
      else: [{:glanced, victim.guid, caster_unit.guid, source}]
  end

  defp glance_procs(_d, _caster_unit, _victim, _source, _opts), do: []

  # Crowd control that a hit breaks: CCStates.defaultBreakProbability is 1.0 for Sleep (CCState 1) and 0
  # for the other 27 states, and the client's tooltips for Sleep say damage wakes (texts 14341, 77509, 192082).
  # So a hit, or a damage-over-time tick, that takes health off a sleeping unit (player or creature: both
  # snapshots carry `cc_states`) removes the Sleep effect, and only it: the cast's other lasting effects
  # stay. A hit an absorb takes whole deals 0 and wakes no one (designed). Script damage
  # (`Zone.Instance` `script_effect({:damage, ...})`) does not go through here and wakes no one either.
  @cc_sleep 1

  defp cc_breaks(victim, dealt) when dealt > 0 do
    if @cc_sleep in Map.get(victim, :cc_states, []),
      do: [
        {:remove_auras, victim.guid, {:cc_mask, Bitwise.bsl(1, @cc_sleep)}, :removed,
         [whole_application: false]}
      ],
      else: []
  end

  defp cc_breaks(_victim, _dealt), do: []

  # Lifesteal (`DamageCalculator.lifesteal/1`: RatingLifesteal 25 over BaseLifesteal 137, GameFormula
  # 1233): a player heals for its lifesteal share of what each hit took off the victim's health and
  # shield (an absorb's part and overkill don't count), direct hits and damage-over-time ticks alike.
  # Before, the stat was computed for the character sheet and never healed. Each such hit sends the
  # client's own LifeSteal entry (type 9, the CombatLogLifeSteal event: unit, health stolen,
  # absorption 0), with the whole share as its number, as retail did after every player hit (#473's
  # captures); the zone caps the heal itself at full health and gives a dead player nothing
  # (`Zone.Instance` heal_player). Designed: which part of a hit counts, and that creatures'
  # lifesteal is not applied.
  defp lifesteal_heal(%{type: :player, guid: guid} = caster, taken) when taken > 0 do
    case round(taken * DamageCalculator.lifesteal(attacker(caster))) do
      amount when amount > 0 ->
        log = encode(%ServerCombatLog{entry: {:life_steal, %{unit_id: guid, amount: amount}}})
        [{:to_all, :server_combat_log, log}, {:heal, guid, amount}]

      _ ->
        []
    end
  end

  defp lifesteal_heal(_caster, _taken), do: []

  # A creature's hit on a player, at debug: the numbers the combat log carries (dealt after the
  # absorb and shield, absorbed, shield-mitigated) and where the player was left, so a report of
  # "the mob isn't damaging me" can be read against what the server actually applied.
  defp log_creature_hit(caster_unit, victim, d, dealt) do
    if Map.get(caster_unit, :type) == :creature and Map.get(victim, :type) == :player do
      health = max((Map.get(victim, :health, 0) || 0) - dealt, 0)
      shield = max((Map.get(victim, :shield, 0) || 0) - Map.get(d, :shield_absorb_amount, 0), 0)
      absorb = max((Map.get(victim, :absorb, 0) || 0) - Map.get(d, :absorbed_amount, 0), 0)

      Logger.debug(
        "[Combat] creature #{caster_unit.guid} hit player #{victim.guid} for #{dealt} " <>
          "(absorbed #{Map.get(d, :absorbed_amount, 0)}, " <>
          "shield-mitigated #{Map.get(d, :shield_absorb_amount, 0)}, " <>
          "mitigated #{Map.get(d, :adjusted_damage, 0)}); " <>
          "player health #{health}/#{Map.get(victim, :max_health, 0)}, shield #{shield}, absorb #{absorb}"
      )
    end
  end

  # Threat from damage to a creature: the damage (Zone.Creatures.damage/5)
  # times the effect's threatMultiplier and the caster's ThreatMultiplier
  # property (132, the Warrior's Juggernaut stance x2.75); the difference goes
  # as `{:threat, creature, attacker, {:add, amount}}`. NexusForever counts
  # damage only.
  @property_threat_multiplier 132

  defp threat(%{type: :creature} = victim, caster, effect, dealt) when dealt > 0 do
    multiplier =
      (Map.get(effect, :threatMultiplier, 1.0) || 1.0) *
        (Map.get(Map.get(caster, :properties, %{}), @property_threat_multiplier, 1.0) || 1.0)

    total = dealt * multiplier
    # ThreatTransfer auras on the attacker send their share to their casters
    # (`Zone.HealThreat.split/3`), who go onto the list if they are not on it.
    {kept, given} = HealThreat.split(Map.get(caster, :threat_transfers, []), caster.guid, total)

    own =
      case round(kept) - dealt do
        0 -> []
        extra -> [{:threat, victim.guid, caster.guid, {:add, extra}}]
      end

    own ++ for {to, amount} <- given, do: {:threat, victim.guid, to, {:transfer, amount}}
  end

  defp threat(_victim, _caster, _effect, _dealt), do: []

  defp transfer_heal(caster, effect, dealt, spell4, log? \\ true),
    do: self_heal(caster, transfer_amount(caster, effect, dealt), spell4, log?)

  # What a Transference hit heals its player caster: the damage dealt times dataBits05 (a float, 1.0).
  defp transfer_amount(%{type: :player}, effect, dealt) when dealt > 0 do
    ratio =
      case <<Map.get(effect, :dataBits05, 0) || 0::unsigned-32>> do
        <<f::float-32>> when f > 0 -> f
        _ -> 1.0
      end

    round(dealt * ratio)
  end

  defp transfer_amount(_caster, _effect, _dealt), do: 0

  # A heal of the caster by its own hit (a Transference's drain): `{:heal, guid,
  # amount}` and, when it restores health, the CombatLogHeal a Heal sends
  # (Spell.SupportEffects.heal_target/6, its layout checked by the client oracle), which the
  # client shows as a heal number. Before, the health rose with no number, and players took
  # Nano Virus's drain for nothing (player reports,
  # 2026-12-02). The number is capped at the health the caster misses as it struck; the zone
  # caps the heal itself (`Zone.Instance` heal_player).
  defp self_heal(_caster, amount, _spell4, _log?) when amount <= 0, do: []

  defp self_heal(caster, amount, spell4, log?) do
    missing = max((Map.get(caster, :max_health) || 0) - (Map.get(caster, :health) || 0), 0)
    healed = min(amount, missing)

    log =
      if healed > 0 and log? do
        [
          {:to_all, :server_combat_log,
           encode(%ServerCombatLog{
             entry:
               {:heal,
                %{
                  amount: healed,
                  overheal: amount - healed,
                  effect_type: @effect_heal,
                  cast_data: %{
                    caster_id: caster.guid,
                    target_id: caster.guid,
                    spell4_id: Map.get(spell4, :id, 0),
                    combat_result: @combat_result_hit
                  }
                }}
           })}
        ]
      else
        []
      end

    log ++ [{:heal, caster.guid, amount}]
  end

  @doc """
  One tick of a periodic aura on `victim` (a unit map), from the caster as it
  was when the aura landed (`periodic.caster`):

    * damage over time (kind `:damage`, the default): the combat log (marked
      periodic) and `{:damage, guid, amount, source}`; with `caster_present: true`,
      a tick the client can attach to its cast goes as
      ServerSpellEffectResultAnnounce instead of the log (`announced?/2`).
      With `damage_allowed?: false`, the tick produces no actions.
    * heal over time (`:heal`, Mending Probes): the combat log and
      `{:heal, guid, amount}` (`SupportEffects.heal_target/6`);
    * periodic proxy (`:proxy`): `{:proxy_tick, caster_guid, request}`, the
      aura's caster casting `periodic.spell4_id` (at the holder when that is
      another unit), which the zone runs. Its descendants keep the periodic
      origin even when their own effects are instant.
  """
  @spec periodic_tick(map(), map(), keyword()) :: [action()]
  def periodic_tick(aura, victim, opts \\ [])

  def periodic_tick(%{periodic: %{kind: :proxy} = p} = aura, victim, _opts) do
    target = if victim.guid == aura.caster_guid, do: %{}, else: %{target_id: victim.guid}

    if Map.get(victim, :alive?, true) and periodic_proxy_enabled?(aura, victim),
      do: [
        {:proxy_tick, aura.caster_guid,
         Map.merge(
           %{spell4_id: p.spell4_id, user_initiated: false, periodic_origin: true},
           target
         )}
      ],
      else: []
  end

  def periodic_tick(%{periodic: %{kind: :vital, effect: effect}}, victim, _opts) do
    if Map.get(victim, :alive?, true),
      do: [
        {:modify_vital, victim.guid, Map.get(effect, :dataBits00, 0),
         Vital.signed(Map.get(effect, :dataBits01, 0))}
      ],
      else: []
  end

  def periodic_tick(%{periodic: %{kind: :heal_shield} = p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 do
      {_info, actions} =
        SupportEffects.heal_shield_target(
          p.effect,
          aura.effect_unique_id,
          victim,
          p.spell4,
          p.caster,
          opts
        )

      actions
    else
      []
    end
  end

  def periodic_tick(%{periodic: %{kind: :heal} = p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 do
      {_info, actions} =
        SupportEffects.heal_target(
          p.effect,
          aura.effect_unique_id,
          victim,
          p.spell4,
          p.caster,
          [periodic: true] ++ opts
        )

      actions
    else
      []
    end
  end

  def periodic_tick(%{periodic: p} = aura, victim, opts) do
    if victim.alive? and victim.health > 0 and Keyword.get(opts, :damage_allowed?, true) do
      {caster_present?, opts} = Keyword.pop(opts, :caster_present, false)
      info = %{entry: p.effect, effect_unique_id: aura.effect_unique_id}

      {info, actions} =
        damage_target(victim, p.caster, p.effect, p.spell4, info, [periodic: true] ++ opts)

      actions =
        if caster_present? and announced?(aura, p.effect),
          do: announce_tick(actions, aura, p.effect, victim, info),
          else: actions

      if Map.get(p.effect, :effectType) == @effect_transference do
        dealt =
          actions
          |> Enum.map(fn
            {:damage, _, n, _} -> n
            _ -> 0
          end)
          |> Enum.sum()

        actions ++ transfer_heal(p.caster, p.effect, dealt, p.spell4)
      else
        actions
      end
    else
      []
    end
  end

  # Can the client attach a tick's ServerSpellEffectResultAnnounce? It looks up the cast by id
  # (0x140561c30), the unit's target entry under it and the effect object with that effect id, and
  # drops the message silently when any is missing. So: an aura of a single cast (a channel's or
  # a multiphase cast's ServerSpellFinish goes at its last execution and drops every target
  # entry), an effect type the client builds a damage object for (0x140718120: Damage 8,
  # DistanceDependentDamage 12, DistributedDamage 33, 138; not Transference 5), and a caster still
  # in the zone (the zone says, `caster_present:`). Any other tick keeps its combat log entry.
  defp announced?(aura, effect) do
    Map.get(aura, :single_cast, false) and (Map.get(aura, :cast_id) || 0) > 0 and
      announce_damage_effect?(effect)
  end

  # A captured Blade tick must not build Rage once the cutoff holds or Blade
  # has already been removed. 37374 is the cutoff proc's prerequisite.
  defp periodic_proxy_enabled?(%{effect_id: 210_304, spell4_id: blade}, holder),
    do: blade in Map.get(holder, :auras, []) and not Prerequisite.met?(37_374, holder)

  # Rage's drain and Try and Hurt Me's stack builder are on their own caster.
  # Honor their verified tick gates without changing unrelated periodic proxies.
  @conditional_stack_proxy_rows [137_160, 210_337]
  defp periodic_proxy_enabled?(%{effect_id: id, periodic: %{effect: effect}}, holder)
       when id in @conditional_stack_proxy_rows,
       do: Prerequisite.met?(Map.get(effect, :dataBits06, 0), holder)

  defp periodic_proxy_enabled?(_aura, _holder), do: true

  defp announce_damage_effect?(effect),
    do: Map.get(effect, :effectType) in @client_hit_results and (Map.get(effect, :id) || 0) > 0

  # A damage tick shows as ServerSpellEffectResultAnnounce (the cast, the effect, the unit and the
  # result), in place of its damage combat log entry: the client makes the floating number and
  # the log line from it (0x1405d79f0). A tick that was avoided keeps its log.
  defp announce_tick(actions, aura, effect, victim, %{damage: d}) do
    {logs, rest} = Enum.split_with(actions, &match?({:to_all, :server_combat_log, _}, &1))

    if length(logs) == 1,
      do: [announce_effect_result(aura.cast_id, effect.id, victim.guid, d) | rest],
      else: actions
  end

  defp announce_tick(actions, _aura, _effect, _victim, _info), do: actions

  defp announce_effect_result(cast_id, effect_id, target, result) do
    announce =
      encode(%BezgelorProtocol.Packets.World.ServerSpellEffectResultAnnounce{
        server_unique_id: cast_id,
        spell4_effect_id: effect_id,
        target_id: target,
        results: [result]
      })

    {:to_all, :server_spell_effect_result_announce, announce}
  end

  defp attacker(unit) do
    Map.merge(
      %{level: 1, health: 0, max_health: 0, shield: 0, max_shield: 0, properties: %{}},
      unit
    )
  end

  # The latest health of a unit hit earlier in this execution.
  defp current_unit(targets, unit) do
    Enum.find_value(targets, unit, fn t ->
      if t.unit.guid == unit.guid and Map.has_key?(t.unit, :health_after), do: t.unit
    end)
    |> case do
      %{health_after: h} = u -> %{u | health: h}
      u -> u
    end
  end

  defp track_health(targets, _guid, nil), do: targets

  defp track_health(targets, guid, damage) do
    Enum.map(targets, fn t ->
      if t.unit.guid == guid do
        health = Map.get(t.unit, :health_after, t.unit.health)

        pools = DamageCalculator.absorb_pools(t.unit)
        {_, pools} = DamageCalculator.spend_absorb(pools, Map.get(damage, :absorbed_amount, 0))
        {_, pools} = DamageCalculator.spend_absorb(pools, get_in(damage, [:multi_hit, :absorbed_amount]) || 0)

        unit =
          t.unit
          |> Map.put(:health_after, max(health - damage.adjusted_damage, 0))
          |> Map.put(:absorb, List.first(pools, 0))
          |> Map.replace(:absorb_pools, pools)

        %{t | unit: unit}
      else
        t
      end
    end)
  end

  # The targets ServerSpellGo leaves out because every effect on them was dropped, when one of
  # those was deflected: 0x07FB names them for the cast with miss reason 0 (Dodge), which the
  # client hands to its miss display for each such target (Packets.World.ServerSpellMissed; the
  # "Deflect" floater it ends in is from The Genesis Prime's notes, unconfirmed). It follows the
  # Go, while the client still knows the cast. A target that keeps another effect (a stun that
  # was not deflected) stays in the Go and is not named.
  defp deflected(targets, cast_id) do
    misses =
      for t <- targets,
          t.effects != [],
          Enum.all?(t.effects, &Map.get(&1, :dropped, false)),
          Enum.any?(t.effects, &Map.get(&1, :deflected, false)),
          uniq: true,
          do: %{unit_id: t.unit.guid, reason: ServerSpellMissed.reason_dodge(), time_ms: 0}

    case misses do
      [] ->
        []

      misses ->
        packet = encode(%ServerSpellMissed{server_unique_id: cast_id, misses: misses})
        [{:to_all, ServerSpellMissed.opcode(), packet}]
    end
  end

  # Project only heals that land now, including the extra heal. Timed actions
  # are wrapped by on_impact/6 and use the zone's health when they arrive.
  defp track_healing({targets, actions, proxies} = result, {_, before, _}, guid) do
    healed =
      for {:heal, ^guid, amount} <- Enum.drop(actions, length(before)), reduce: 0 do
        total -> total + amount
      end

    if healed > 0 do
      targets =
        Enum.map(targets, fn
          %{unit: %{guid: ^guid} = unit} = target ->
            health = Map.get(unit, :health_after, unit.health)
            %{target | unit: Map.put(unit, :health_after, health + healed)}

          target ->
            target
        end)

      {targets, actions, proxies}
    else
      result
    end
  end

  # NexusForever SendSpellGo: targets with effects; targets whose every effect
  # was dropped (deflected) are left out; proxy effects aren't listed. After a
  # player's early Go (`go_shift`), a hit or heal the client times carries the
  # shift as its DelayTime, so the client shows the number when the server lands it.
  defp target_infos(targets, spell4, caster_guid, go_shift, visuals?) do
    self_target? = self_target?(spell4)

    targets
    |> Enum.filter(fn t ->
      t.effects != [] and Enum.any?(t.effects, &(not Map.get(&1, :dropped, false)))
    end)
    |> Enum.map(fn t ->
      sent = Enum.reject(t.effects, &(Map.get(&1, :dropped, false) or Map.get(&1, :proxy, false)))
      longest = sent |> Enum.map(&(Map.get(&1, :time_remaining) || 0)) |> Enum.max(fn -> 0 end)

      %{
        unit_id: t.unit.guid,
        target_flags:
          quiet(
            target_info_flags(t, caster_guid, self_target?),
            t.unit.guid != caster_guid and not visuals?
          ),
        instance_count: 1,
        combat_result: target_combat_result(t.effects),
        effects:
          Enum.map(sent, fn e ->
            %{
              spell4_effect_id: e.entry.id,
              effect_unique_id: e.effect_unique_id,
              delay_time: if(go_shift > 0 and go_delayed_row?(e.entry), do: go_shift, else: 0),
              time_remaining: time_remaining(e, longest),
              damage: Map.get(e, :damage)
            }
          end)
      }
    end)
  end

  @doc """
  A ServerSpellGo TargetInfo's TargetFlags: the unit's selection flags (caster 0x1,
  primary target 0x2, telegraph 0x4) with 0x4 set on every unit that is a target of the
  spell. The client plays a spell's target visuals (Spell4Visual targetTypeFlags 2: hit
  reactions such as Default_Wound_U2D, impact models) on a TargetInfo's unit only when its
  flags have 0x4 (WildStar64.exe 0x140541130, `(entry[5] & 4) != 0` in each target loop),
  and 16,218 of the spells with such visuals reach their target only as the primary target
  (no telegraph: the Yeti auto-attack 33251), so 0x4 can't mean "found by a telegraph" on the
  wire. The caster's own entry gets it only when it is the spell's target: a self-or-ally
  spell landing on the caster, or a spell whose every effect row aims at the caster (Absorption
  Shield, Tactical Retreat: target visuals and no other target). A spell that hits a unit and
  also gives the caster something (Brawler Rush, Relentless Strikes' Kinetic Energy) leaves the
  caster's entry at 0x1, so the hit reactions don't play on the caster. Designed (#394):
  NexusForever writes 1 for every entry, which the client never plays target visuals for.
  """
  @spec target_info_flags(map(), non_neg_integer(), boolean()) :: non_neg_integer()
  def target_info_flags(%{flags: role, unit: %{guid: guid}} = t, caster_guid, self_target?) do
    # A caster that is primary only because the press named it (`self_named`) isn't the
    # spell's target on the wire.
    role =
      if Map.get(t, :self_named, false),
        do: Bitwise.band(role, Bitwise.bnot(@target_primary)),
        else: role

    cond do
      guid != caster_guid ->
        Bitwise.bor(role, @target_telegraph)

      self_target? or Bitwise.band(role, @target_primary) != 0 ->
        Bitwise.bor(role, @target_primary + @target_telegraph)

      true ->
        role
    end
  end

  # Every effect row of the spell aims at the caster alone (targetFlags 0x1).
  defp self_target?(%{id: id}) do
    case Store.get_spell4_effects(id) do
      [] ->
        false

      rows ->
        Enum.all?(
          rows,
          &(Bitwise.band(Map.get(&1, :targetFlags, 0) || 0, Bitwise.bnot(@target_caster)) == 0)
        )
    end
  end

  defp self_target?(_spell4), do: false

  # A script's cast with `target_visuals: false`: 0x4 off another unit's entry, so its target visuals don't play there.
  defp quiet(flags, true), do: Bitwise.band(flags, Bitwise.bnot(@target_telegraph))
  defp quiet(flags, false), do: flags

  # A TargetInfo's CombatResult: Critical (1) when a hit on the unit was critical, else Hit.
  # The client plays a spell's critical target visuals (Default_Wound_Critical) for a critical
  # entry on the cast's primary target (0x14053e5a0 picks visual stage 4 for it; 0x140541130).
  defp target_combat_result(effects) do
    if Enum.any?(effects, fn e ->
         result = Map.get(e, :hit_result) || get_in(e, [:damage, :combat_result])
         result == @combat_result_critical and not Map.get(e, :dropped, false)
       end),
       do: @combat_result_critical,
       else: @combat_result_hit
  end

  # NexusForever GlobalSpellManager.NextEffectId: unique per server.
  defp next_effect_id(%{effect_id: fun}) when is_function(fun, 0), do: fun.()

  defp next_effect_id(_world),
    do: Bitwise.band(System.unique_integer([:positive, :monotonic]), 0xFFFFFFFF)

  # A cast's ServerUniqueId, unique across every caster on the server (players and
  # creatures alike), as NexusForever's GlobalSpellManager.NextCastingId. The client
  # keeps all spell objects in one map keyed by this id (0x140561c30) and drops none
  # until ServerSpellFinish; a ServerSpellStart whose id it already holds re-uses that
  # object (0x140561780 -> 0x14053fbf0) and replays the OLD spell's start visuals on
  # the OLD caster (0x14053dd00). Per-caster counters starting at 1 made a creature's
  # swing replay one of the player's earlier abilities on the player, which cut
  # Leap's landing (docs/research/2026-10-14-leap-landing-cut.md). Kept in 1..2^32-1
  # (the field is a uint32; 0 means "no cast" to the client).
  defp next_cast_id, do: rem(System.unique_integer([:positive, :monotonic]) - 1, 0xFFFFFFFF) + 1

  defp later(nil, time), do: time
  defp later(current, time), do: max(current, time)

  # Hold global cooldown `channel` until at least `until` (nothing for a nil channel).
  defp hold_channel(global_cooldowns, nil, _until), do: global_cooldowns

  defp hold_channel(global_cooldowns, channel, until),
    do: Map.put(global_cooldowns, channel, later(Map.get(global_cooldowns, channel), until))

  defp first_step_at(%{steps: [%{at: at} | _]}) when is_integer(at), do: at
  defp first_step_at(_schedule), do: 0

  defp cast_result(client_cast_id, spell4_id, result) do
    {:to_caster, :server_spell_cast_result,
     encode(%ServerSpellCastResult{
       client_spell_cast_unique_id: client_cast_id,
       spell4_id: spell4_id,
       cast_result: result
     })}
  end

  # NexusForever Spell.CancelCast: to the caster only, CasterUnitId left 0.
  # A player's cast that ends before its last execution has run, logged at debug with
  # why: a Discharge pressed while running died on the next movement packet and the
  # log only said it had started (bez-vzd). `who` is the player's guid or the caster's
  # unit (nothing is logged for a creature, or with nil).
  defp log_ended(nil, _cast_id, _cast, _why), do: :ok

  defp log_ended(%{} = unit, cast_id, cast, why),
    do: log_ended(player_guid(unit), cast_id, cast, why)

  defp log_ended(guid, cast_id, cast, why) do
    ran = Map.get(cast, :step, 0)
    steps = length(Map.get(cast, :steps, [nil]))

    Logger.debug(
      "[Cast] #{guid} cast #{cast_id} (spell4 #{cast.spell4.id}) ended after #{ran} of " <>
        "#{steps} execution(s): #{why}"
    )
  end

  defp player_guid(%{type: :player, guid: guid}), do: guid
  defp player_guid(_unit), do: nil

  # One line when a creature's telegraphed cast starts and one when it goes off, at info level, for
  # reading a playtest from the server log: where the telegraphs were placed and sent (position,
  # yaw: the yaw the creature is turned to, unless it is a turret, which is never turned), where
  # the target stood, and at the end where the target stood in each hit area's frame (`along` its
  # facing, `across` it, `up`) and whether it was inside.
  defp log_telegraph_start(unit, cast_id, spell4, request, telegraphs) do
    shapes =
      Enum.map_join(
        telegraphs,
        " ",
        &"#{&1.telegraph_damage.id}@#{tfmt(&1.position)}/yaw #{tfmt(&1.yaw)}"
      )

    Logger.info(
      "[Telegraph] start creature #{unit.guid} (#{Map.get(unit, :creature_id)}, entity type #{Map.get(unit, :entity_type)}) " <>
        "cast #{cast_id} spell4 #{spell4.id} at #{tfmt(unit.position)} yaw #{tfmt(yaw(unit))}" <>
        if(Map.get(unit, :entity_type) == 13,
          do: " (turret: not turned, aims itself)",
          else: " (turned)"
        ) <>
        " target #{Map.get(request, :target_id, 0)} at #{tfmt(Map.get(request, :target_position))}; telegraphs #{shapes}"
    )
  end

  defp log_telegraph_hit(unit, cast_id, cast, telegraphs, targets, world) do
    target_id = Map.get(cast, :target_id, 0)

    target =
      with id when is_integer(id) and id > 0 <- target_id,
           lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
           %{position: {_, _, _}} = t <- lookup.(id),
           do: t,
           else: (_ -> nil)

    frames =
      for t <- TelegraphRows.hit_areas(telegraphs), target != nil do
        {tx, ty, tz} = t.position
        {px, py, pz} = target.position
        {dx, dz} = {px - tx, pz - tz}
        # Forward is (-sin yaw, -cos yaw); across is perpendicular to it.
        along = -dx * :math.sin(t.yaw) - dz * :math.cos(t.yaw)
        across = -dx * :math.cos(t.yaw) + dz * :math.sin(t.yaw)
        inside = Telegraph.inside?(t, target.position, Map.get(target, :hit_radius, 1.0))

        "#{t.telegraph_damage.id}: along #{tfmt(along)} across #{tfmt(across)} up #{tfmt(py - ty)} inside #{inside}"
      end

    hit = Enum.uniq(for %{unit: %{guid: g}} <- targets, g != unit.guid, do: g)

    Logger.info(
      "[Telegraph] fire creature #{unit.guid} cast #{cast_id} spell4 #{cast.spell4.id} at #{tfmt(unit.position)}: " <>
        "targets #{inspect(hit)}; target #{target_id} at #{tfmt(target && target.position)} #{Enum.join(frames, "; ")}"
    )
  end

  defp tfmt(nil), do: "-"
  defp tfmt({x, y, z}), do: "(#{tfmt(x)}, #{tfmt(y)}, #{tfmt(z)})"
  defp tfmt(n) when is_float(n), do: :erlang.float_to_binary(n, decimals: 2)
  defp tfmt(n), do: to_string(n)

  defp interrupted(cast_id, result) do
    {:to_caster, :server_spell_interrupted1,
     encode(%ServerSpellInterrupted1{
       server_unique_id: cast_id,
       cast_result: result,
       cancel_cast: true
     })}
  end

  # A cast that ends before running to its end (cancelled by moving, interrupted, the caster
  # dead, an activation replaced, a failed client-side interaction, a cost it can't pay, its
  # target gone): the caster gets ServerSpellInterrupted1 as before, and everyone else who was
  # sent its ServerSpellStart (every pending cast was, `start_packets/5`) gets one too, naming
  # the caster. Before, only the caster was told, so the others' clients kept the spell object,
  # its cast animation and its particles until the caster left their view (bez-s052: a Medic
  # whose Discharge was cancelled by moving kept casting for everyone nearby). The others get
  # CastResult CasterMovement (0x22), as a dead creature's viewers do (`Zone.Instance`
  # `stop_dead_creature_casts/2`): the client's end of a spell (0x1405a5550 -> 0x14053e1b0)
  # ends every telegraph of the spell only for that result, and any result but 8 (Finish)
  # stops the cast's visuals. A creature's casts ignore the second packet (its zone path has
  # its own viewer packets).
  @cast_result_ended_for_viewers 0x22
  defp ended_early(cast_id, result, caster_guid) do
    [
      interrupted(cast_id, result),
      {:to_others, :server_spell_interrupted1,
       encode(%ServerSpellInterrupted1{
         server_unique_id: cast_id,
         cast_result: @cast_result_ended_for_viewers,
         caster_unit_id: caster_guid || 0,
         cancel_cast: true
       })}
    ]
  end

  defp initial_position(unit), do: %{unit_id: unit.guid, position: unit.position, yaw: yaw(unit)}

  # ServerSpellStart's and ServerSpellConfirmCast's InitialPosition for the caster. The client
  # draws a TelegraphDamage row with 0x1000 (and not 0x4000) at each InitialPosition whose
  # TargetFlags share a bit with the row's targetTypeFlags, fixed where that position was, and
  # draws the other caster rows (targetTypeFlags 0x1) on the caster, moving with them
  # (WildStar64.exe 0x140546e60; the positions are kept by unit at spell +0x350, 0x14053d890,
  # and a Go replaces them, 0x14053e5a0). A player's cast places its telegraphs when it executes,
  # so its start names the caster as the primary target (0x2) and not as caster (0x1): with 0x1
  # the Esper's Telekinetic Strike (Spell4 32893), whose drawn rows are 125 on the caster and 133
  # (0x1000) at the caster's position, left 133 where the cast began while 125 followed a moving
  # player (player report, 2026-12-05). The Go still sends 0x1 and 133 is drawn where the strike
  # went off. Creatures' casts are placed at their start and keep both bits.
  # `config :bezgelor_world, player_start_caster_position: true` sends both bits, as before.
  @initial_primary_target 0x2

  defp start_initial_position(unit) do
    if Map.get(unit, :type) == :player and
         Application.get_env(:bezgelor_world, :player_start_caster_position, false) != true,
       do: Map.put(initial_position(unit), :target_flags, @initial_primary_target),
       else: initial_position(unit)
  end

  # TelegraphDamage.targetTypeFlags 0x2: the shape is placed on the spell's
  # target, not its caster (designed reading of the client table: 1 on cones
  # and rings around a boss, 2 on the circles that land under a player -
  # Lightning Strike 38751/39596, Torrent 36042, Lightning Rod 39796). A
  # creature's cast with a known target position uses it, and a ground-targeted
  # cast its ground point (`ground_position/3`).
  @telegraph_at_target 0x2

  @doc """
  The spell's telegraphs placed for `unit` (position and yaw), as
  `BezgelorCore.Telegraph`s; those whose TelegraphDamage targets the spell's
  target (targetTypeFlags 0x2) at `target_position` when it is given (a
  creature's target, or the point a ground-targeted cast was placed at).
  """
  @spec telegraphs(map(), map()) :: [BezgelorCore.Telegraph.t()]
  def telegraphs(spell4, unit, target_position \\ nil) do
    # The caster's own hit radius comes off a cone's start and goes onto its radius
    # (NexusForever Telegraph.casterHitRadius): a unit against the caster's body is in the cone.
    opts = [caster_hit_radius: Map.get(unit, :hit_radius) || 0.0]

    spell4.id
    |> Store.get_spell4_telegraphs()
    |> Enum.map(fn td ->
      if target_position != nil and
           Bitwise.band(Map.get(td, :targetTypeFlags) || 0, @telegraph_at_target) != 0,
         do: BezgelorCore.Telegraph.new(td, target_position, yaw(unit), opts),
         else: BezgelorCore.Telegraph.new(td, unit.position, yaw(unit), opts)
    end)
  end

  # A proxy a creature casts at a unit its spell hit: where that unit stands
  # (for telegraphs placed on the target).
  defp with_target_position(%{target_id: id} = request, %{type: :creature} = unit, world)
       when is_integer(id) and id != 0 do
    with false <- id == unit.guid,
         lookup when is_function(lookup, 1) <- Map.get(world || %{}, :unit),
         %{position: {_, _, _} = position} <- lookup.(id) do
      Map.put(request, :target_position, position)
    else
      _ -> request
    end
  end

  defp with_target_position(request, _unit, _world), do: request

  # A ground cast's proxy at its caster or at no unit lands at the same point (its own
  # target-placed telegraphs are drawn and hit there); one at a unit is aimed at that unit.
  # A proxy at the cast's field unit (Spell.FieldUnit) lands at its point too, and names the unit as
  # its own primary target.
  defp with_ground_position(request, %{field_unit: %{guid: guid} = field}, _unit)
       when :erlang.map_get(:target_id, request) == guid,
       do: Map.merge(request, %{ground_position: field.position, field_unit: field})

  defp with_ground_position(request, %{ground_position: {_, _, _} = point}, unit) do
    if Map.get(request, :target_id, 0) in [0, unit.guid],
      do: Map.put_new(request, :ground_position, point),
      else: request
  end

  defp with_ground_position(request, _cast, _unit), do: request

  # A creature's warning on its target is often followed by a spell it proxies at execution that
  # carries the same TelegraphDamage and the damage (Girrok's Hurl Boulder 45260 -> 58752). That
  # spell must land where the warning was drawn, not where the target has stepped to since.
  defp with_drawn_telegraphs(request, %{telegraphs: [_ | _] = telegraphs}, %{type: :creature}) do
    case Enum.filter(telegraphs, &at_target?(&1.telegraph_damage)) do
      [] -> request
      drawn -> Map.put(request, :drawn_telegraphs, drawn)
    end
  end

  defp with_drawn_telegraphs(request, _cast, _unit), do: request

  # Of a cast's own telegraphs, those its parent already drew keep the parent's place and facing.
  defp keep_drawn(telegraphs, nil), do: telegraphs

  defp keep_drawn(telegraphs, drawn),
    do:
      Enum.map(telegraphs, fn t ->
        Enum.find(drawn, t, &(&1.telegraph_damage == t.telegraph_damage))
      end)

  defp at_target?(td),
    do: Bitwise.band(Map.get(td, :targetTypeFlags) || 0, @telegraph_at_target) != 0

  # The unit a cast comes from (a trap, Zone.Traps) is passed on to the casts it proxies.
  defp with_origin_unit(request, %{origin_unit: %{} = origin}),
    do: Map.put_new(request, :origin_unit, origin)

  defp with_origin_unit(request, _cast), do: request

  # A proxy scheduled *before* its parent spell's ForcedMove (Gate 34355's stun proxy 30436 at 140 ms
  # against the ForcedMove at 200 ms) hits along the path the dash crosses. The caster's client makes the
  # dash the moment Gate goes off and sends its new position, so the proxy's own execution would place its
  # telegraphs at the landing point: the proxy takes the caster's place and facing as the parent went off.
  # A proxy at or after the ForcedMove (Leap 43051's landing hit 43046 at 700 ms) is placed where the
  # caster then stands, as before.
  # The client's own move only counts from this far (metres); a smaller one is a caster still standing.
  @moved_at_least 0.5

  defp with_pre_move_origin(request, spell4, unit, proxy_delay_ms) when proxy_delay_ms > 0 do
    move_at =
      spell4.id
      |> Store.get_spell4_effects()
      |> Enum.find_value(fn effect ->
        if Map.get(effect, :effectType) == @effect_forced_move,
          do: Map.get(effect, :delayTime) || 0
      end)

    if is_integer(move_at) and proxy_delay_ms < move_at,
      do: Map.put(request, :pre_move_origin, %{position: unit.position, yaw: yaw(unit)}),
      else: request
  end

  defp with_pre_move_origin(request, _spell4, _unit, _proxy_delay_ms), do: request

  # The proxy's telegraphs placed where the caster stood and faced when the parent went off. The dash
  # rectangle (damageShapeEnum 7) is cut to the distance the caster has covered when the client has
  # already moved it, so a blink that stopped at a wall stuns nothing past the wall; a caster the
  # client has not moved yet (a slow link) keeps the whole path.
  defp pre_move_telegraphs(spell4, unit, %{position: origin, yaw: origin_yaw}, ground) do
    traveled = Telegraph.distance(origin, unit.position)

    placed =
      unit
      |> Map.merge(%{position: origin, rotation: {origin_yaw, 0.0, 0.0}})
      |> then(&telegraphs(spell4, &1, ground))

    if traveled > @moved_at_least,
      do: Enum.map(placed, &clamp_to_traveled(&1, traveled)),
      else: placed
  end

  defp clamp_to_traveled(%Telegraph{telegraph_damage: %{damageShapeEnum: 7} = td} = t, traveled) do
    z_offset = (Map.get(td, :zPositionOffset) || 0) / 1
    length = (Map.get(td, :param02) || 0) / 1
    %{t | telegraph_damage: Map.put(td, :param02, max(0.0, min(length, traveled - z_offset)))}
  end

  defp clamp_to_traveled(t, _traveled), do: t

  # A Subdue (CCState 24) keeps the point its cast chose for the dropped weapon (Zone.SubdueHooks).
  defp with_subdue_at(%{cc_state: 24} = aura, {_, _, _} = at), do: Map.put(aura, :subdue_at, at)
  defp with_subdue_at(aura, _at), do: aura
  # A cast at a point of a ProxyLinearAE line (`proxy_point`) places its telegraphs there, facing
  # along the line, as if cast from that point; any other cast places them at its caster.
  defp placed_unit(unit, %{proxy_point: %{position: {_, _, _} = position, yaw: yaw}}) do
    rotation =
      case Map.get(unit, :rotation) do
        {_, pitch, roll} -> {yaw, pitch, roll}
        _ -> {yaw, 0.0, 0.0}
      end

    Map.merge(unit, %{position: position, rotation: rotation})
  end

  defp placed_unit(unit, _cast_or_request), do: unit

  defp point_of(%{proxy_point: %{position: {_, _, _} = position}}), do: position
  defp point_of(_request), do: nil

  defp telegraph_position(%BezgelorCore.Telegraph{} = t, unit) do
    %{
      telegraph_id: t.telegraph_damage.id,
      attached_unit_id: unit.guid,
      position: t.position,
      yaw: t.yaw
    }
  end

  # ServerSpellGo's TelegraphPositions. A player's channeled cast lists none: the client already
  # draws the channel's telegraphs on the caster, moving with them, and a Go that named positions
  # left a second, fixed copy where the first pulse went off for the rest of the channel (player
  # report, 2026-12-01: one telegraph stood where the cast began while the one doing the damage,
  # placed at each pulse from where the player then was, followed them). Creatures', and players'
  # other casts, keep them. `config :bezgelor_world, player_channel_go_telegraphs: true` restores them.
  # A cast with `draw_telegraphs: false` lists none either.
  defp go_telegraph_positions(telegraphs, cast, unit) do
    cond do
      Map.get(cast, :draw_telegraphs, true) == false ->
        []

      Map.get(unit, :type) == :player and Map.get(cast, :kind) == :channel and
          Application.get_env(:bezgelor_world, :player_channel_go_telegraphs, false) != true ->
        []

      true ->
        Enum.map(telegraphs, &telegraph_position(&1, unit))
    end
  end

  # Yaw is the first rotation component (as the client sends it in SetRotation).
  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # A ServerSpellGo entry's TimeRemaining: the effect's own time; -1 for one that lasts until removed
  # (`AuraEffects.lasting?/1`). An instant effect (a RavelSignal, a hit) carries the longest time
  # of its target's entries, or -1 when none has one. The client times a buff by the unsigned
  # maximum of its entries, so a -1 beside a timed effect left the buff with no time (Kick's
  # Knockdown, Lightning Rod 39793); and an entry of 0 ends at once and takes its buff with it
  # (the Rod's RavelSignal 87988, seen in the client): docs/research/2026-12-06-buff-time.md.
  defp time_remaining(e, longest) do
    cond do
      Map.get(e, :time_remaining, -1) > 0 -> e.time_remaining
      BezgelorWorld.Spell.AuraEffects.lasting?(e.entry) -> -1
      longest > 0 -> longest
      true -> -1
    end
  end
end
