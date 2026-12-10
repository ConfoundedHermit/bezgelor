defmodule BezgelorWorld.Spell.SupportEffects do
  @moduledoc """
  Instant effects the other classes' starting abilities need, run by
  `BezgelorWorld.Spell.Caster` on each selected target. NexusForever has no
  handlers for these (beyond packet models), so each is designed from the
  client tables:

    * Heal (10): `DamageCalculator.heal/4` on a friendly, living player (the
      caster, or another player it can't attack; creatures aren't healed),
      capped at the missing health. The primary heal result travels in ServerSpellGo
      or an impact announce. The zone applies `{:heal, guid, amount}`.
      Mind Over Body, Reverie, Vitality Burst, Runic Healing, Crisis Wave, Emission.
      Periodic rows (tickTime > 0, Mending Probes' HoT) are left to the aura
      framework.
    * Absorption (29): an absorb shield of the same formula (no crit, no
      dataBits) plus dataBits01 as a flat float amount. The aura carries the
      grant and its duration. Damage spends the player's `:absorb` pool first.
      Phantasmal Armor, Runes of Protection, Spectral Form. Showing it as a
      buff (ServerSpellBuffsAdd) belongs to the aura framework.
    * ForcedMove (3) on the caster: moves it dataBits02 metres (a float, 20 for
      Gate) along its facing, as `{:forced_move, guid, position}`; the zone moves
      it and tells everyone (ServerEntityCommand SetPosition). A trampoline's kind 11 row is
      listed for a player instead, for the client's jump: when a non-player unit casts it that is
      not hostile to the player or whose spell does no damage, one row per cast (`lifts_player?/4`).
    * ProxyRandomExclusive (96): casts one of up to five spells (dataBits00,
      02, 04, ...), each with a weight (01, 03, 05, ...): the Spellslinger's
      auto-attack picks Pistol Shot 1 or 2 at 50/50.
    * ModifySpellCooldown (73) on the caster: `{:modify_cooldown, selector, id,
      mode, value}` for the caster to apply (dataBits00 the selector, 01 the id it
      selects by, 02 the mode, 03 a float; `Spell.CooldownModifier` says what each
      means): Charged Shot C1 clears its cooldown, Impale takes 1.5 s off Punish's.
    * Fluff (17): nothing, but listed in ServerSpellGo like NexusForever's
      empty Fluff handler (the client plays its visuals).
    * RavelSignal (81): nothing, listed in ServerSpellGo for the client. The client has a
      "Ravel" runtime of its own (a profile report string, `Spell4.ravelInstanceId`,
      `SoundZoneKit.ravelInstanceId`) and the row is a signal into it: `dataBits00` a
      mode (1 for 62% of the 5,262 rows, then 4, 5, 2, 3), `dataBits01` the signal
      (3,503 distinct values), `dataBits02` and up rarely set. Evidence that the
      server has nothing to do: NexusForever has no handler; `dataBits01` does not name
      a quest objective (the spells whose objective it is, 9 rows checked, name another
      quest's objectives) or a creature; the rows sit on spells whose credit comes from
      other rows (a Departures Terminal's Activate, Q3222's cast at its map marker, a
      quest ability's own SpellSuccess), so dropping the signal loses a visual, not
      progress. 61 quest items and about 40 quests carry one; none of the server's credit
      routes reads it.
    * ChangeDisplayName (82): nothing, listed in ServerSpellGo for its target; the client renames
      the unit. WildStar64.exe 1.7.8.16042: the reader of a target's effect entries (0x140718120)
      has a case of its own for type 82 (0x14071852e), whose 0x1405d9db0 looks up the row's
      `dataBits00` text (0x14034bdd0), finds the unit the effect is on, keeps its name (+0x150 of
      the effect) and sets the text as its name (0x14045b030). "Freeing Scanbot" (Spell4 31094,
      row 57386): the Trapped Scanbot becomes "Scanbot" (213169).
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerCombatLog
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.{AuraEffects, CooldownModifier, DamageCalculator, PersonalSpellModifiers}
  alias BezgelorWorld.Zone.HealThreat

  @effect_forced_move 0x03
  # A ForcedMove shorter than this is a hop the client makes itself (`forced_move_action/7`).
  @hop 5.0
  # The damage types of Spell.Caster (@damage_types, @effect_transference, @effect_distributed_damage):
  # Damage, DistanceDependentDamage, Transference and DistributedDamage. A kind 11 row from a hostile
  # creature is listed only when its spell does none of these (`damaging_spell?/2`).
  @damage_types [0x08, 0x0C, 0x05, 0x21]
  @effect_proxy 0x1A
  @effect_heal 0x0A
  @effect_fluff 0x11
  @effect_absorption 0x1D
  @effect_modify_spell_cooldown 0x49
  @effect_proxy_random_exclusive 0x60
  @effect_heal_shields 0x76
  @effect_modify_ability_charges 0x5A
  @effect_ravel_signal 0x51
  @effect_change_display_name 0x52

  # Spells whose RavelSignal row is not listed in ServerSpellGo (see apply/9 below).
  @ravel_signal_left_out [44_214]

  # The hoverboard jump pads' spells (`Zone.SpeedPads`): ForcedMove kind 11 on the rider, listed for
  # its client to perform even with `:trampoline_jumps_for_all` off.
  @pad_jumps [82_554, 82_606, 82_607, 82_711, 82_854, 88_619]

  @combat_result_hit 2

  @doc "Effect types handled here."
  def types,
    do: [
      @effect_forced_move,
      @effect_heal,
      @effect_fluff,
      @effect_absorption,
      @effect_modify_spell_cooldown,
      @effect_proxy_random_exclusive,
      @effect_heal_shields,
      @effect_modify_ability_charges,
      @effect_ravel_signal,
      @effect_change_display_name
    ]

  @doc "Effect types the server only lists in ServerSpellGo (the client acts on them)."
  def client_only_types, do: [@effect_ravel_signal, @effect_change_display_name]

  @doc """
  Heal `target` by `effect` from `caster` (an instant Heal or one HoT tick):
  NexusForever's formula, capped at the missing health. Returns the
  ServerSpellGo effect info and the actions (CombatLogHeal, `{:heal, guid,
  amount}`, and `{:dealt_heal, caster, target, source}` for the caster's procs on a
  heal landed, `Spell.Procs` trigger 20, even when the target was at full health).
  Direct player health heals can also report a separate Multi-Heal and proc event.
  A timed heal keeps its rolls but settles both amounts against the target on impact,
  including the owner-specific healing modifiers active then.
  """
  @spec heal_target(map(), non_neg_integer(), map(), map(), map(), keyword()) :: {map(), list()}
  def heal_target(effect, effect_id, target, spell4, caster_unit, opts) do
    d = DamageCalculator.heal(caster_unit, target, effect, opts)
    # PvP Power adds to healing between members of a battleground team (Pvp.Combat).
    d =
      case BezgelorWorld.Pvp.Combat.heal_factor(caster_unit, target) do
        factor when factor == 1.0 -> d
        factor -> %{d | adjusted_damage: round(d.adjusted_damage * factor)}
      end

    heal = %{
      effect: effect,
      spell4: spell4,
      caster: caster_unit,
      roll: d,
      announce_cast_id: opts[:announce_cast_id],
      multi_heal_severity: roll_multi_heal_severity(caster_unit, target, d.adjusted_damage, opts),
      source: %{spell4_id: spell4.id, root_spell4_id: Keyword.get(opts, :root_spell4_id, 0)}
    }

    info = %{entry: effect, effect_unique_id: effect_id}

    if opts[:defer_health_heal] do
      {Map.put(info, :hit_result, d.combat_result), [{:resolve_health_heal, target.guid, heal}]}
    else
      at = opts[:now] || System.monotonic_time(:millisecond)
      {result, actions} = land_health_heal(target, heal, at, Keyword.get(opts, :periodic, false))
      {Map.put(info, :damage, result), actions}
    end
  end

  @doc false
  @spec resolve_health_heal(map(), map(), integer()) :: {map(), [tuple()]}
  def resolve_health_heal(target, heal, at), do: land_health_heal(target, heal, at, true)

  defp land_health_heal(target, heal, at, primary_log?) do
    %{effect: effect, spell4: spell4, caster: caster_unit, roll: d, source: source} = heal
    missing = max(Map.get(target, :max_health, 0) - Map.get(target, :health, 0), 0)
    factor = PersonalSpellModifiers.heal_factor(caster_unit, target, at)
    amount = if factor == 1.0, do: d.adjusted_damage, else: trunc(d.adjusted_damage * factor)
    healed = min(amount, missing)
    overheal = amount - healed
    result = Map.merge(d, %{adjusted_damage: healed, overkill_amount: overheal})

    primary = cast_data(caster_unit, target, spell4, d.combat_result)

    actions =
      health_heal_actions(:heal, effect, caster_unit, target, primary, healed, overheal, primary_log?)

    landed = [{:dealt_heal, caster_unit.guid, target.guid, source}]

    {extra_actions, extra_procs} =
      case max(round(amount * (heal.multi_heal_severity || 0.0)), 0) do
        0 ->
          {[], []}

        amount ->
          restored = min(amount, missing - healed)
          extra = cast_data(caster_unit, target, spell4, @combat_result_hit)

          extra_actions =
            health_heal_actions(
              :multi_heal,
              effect,
              caster_unit,
              target,
              extra,
              restored,
              amount - restored
            )

          # Like the primary heal, a positive extra heal lands even if it all overheals.
          {extra_actions, [{:dealt_multi_heal, caster_unit.guid, target.guid, source}]}
      end

    {result,
     actions ++
       extra_actions ++ crit_procs(d, caster_unit, target, source) ++ landed ++ extra_procs}
  end

  defp roll_multi_heal_severity(%{type: :player} = caster, %{type: :player}, amount, opts) do
    if Keyword.get(opts, :multi_heal, false),
      do: DamageCalculator.roll_multi_heal_severity(caster, amount, opts)
  end

  defp roll_multi_heal_severity(_caster, _target, _amount, _opts), do: nil

  defp health_heal_actions(kind, effect, caster, target, cast, healed, overheal, log? \\ true) do
    # The client logs the immediate primary heal from ServerSpellGo. Deferred
    # heals may replace this log with an impact announce in Spell.Caster.
    logs =
      if log? do
        log =
          encode(%ServerCombatLog{
            entry:
              {kind,
               %{amount: healed, overheal: overheal, effect_type: @effect_heal, cast_data: cast}}
          })

        [{:to_all, :server_combat_log, log}]
      else
        []
      end

    heal = if healed > 0, do: [{:heal, target.guid, healed}], else: []
    logs ++ heal ++ HealThreat.action(caster, target, effect, healed, :heal)
  end

  @doc """
  Restore `target`'s shield by `effect` (a HealShields effect or tick).
  A deferred heal still includes the effect in ServerSpellGo, but resolves
  restoration, the combat log and threat from the target at impact.
  """
  @spec heal_shield_target(map(), non_neg_integer(), map(), map(), map(), keyword()) ::
          {map(), list()}
  def heal_shield_target(effect, effect_id, target, spell4, caster_unit, opts) do
    actions =
      case Keyword.pop(opts, :defer_shield_heal, false) do
        {true, opts} -> [{:resolve_shield_heal, target.guid, {effect, spell4, caster_unit, opts}}]
        {false, opts} -> shield_heal_actions(effect, target, spell4, caster_unit, opts)
      end

    {%{entry: effect, effect_unique_id: effect_id}, actions}
  end

  @doc "Resolve a shield heal and its log and threat against the given target state."
  @spec shield_heal_actions(map(), map(), map(), map(), keyword()) :: [tuple()]
  def shield_heal_actions(effect, target, spell4, caster_unit, opts) do
    d = DamageCalculator.heal(caster_unit, target, effect, Keyword.put(opts, :crit, false))
    missing = max(Map.get(target, :max_shield, 0) - Map.get(target, :shield, 0), 0)
    restored = min(d.adjusted_damage, missing)

    log =
      encode(%ServerCombatLog{
        entry:
          {:heal,
           %{
             amount: restored,
             overheal: d.adjusted_damage - restored,
             effect_type: @effect_heal_shields,
             cast_data: cast_data(caster_unit, target, spell4, @combat_result_hit)
           }}
      })

    [{:to_all, :server_combat_log, log}] ++
      if(restored > 0, do: [{:heal_shield, target.guid, restored}], else: []) ++
      HealThreat.action(caster_unit, target, effect, restored, :heal)
  end

  @doc """
  Run effect `type` on target `t` (at `index` in `targets`). `acc` is
  `{targets, actions, proxies}` as in `Caster`; returns the updated accumulator.
  """
  def apply(type, effect, effect_id, t, index, spell4, caster_unit, opts, acc)

  def apply(@effect_heal, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    target =
      case t.unit do
        %{health_after: health} = unit -> %{unit | health: health}
        unit -> unit
      end

    # Heals over time (tickTime: Mending Probes) belong to the aura framework.
    periodic? = (Map.get(effect, :tickTime, 0) || 0) > 0

    if not periodic? and healable?(target, caster_unit) do
      heal_opts = Keyword.put(opts, :multi_heal, not Keyword.get(opts, :periodic_origin, false))
      {info, new_actions} = heal_target(effect, effect_id, target, spell4, caster_unit, heal_opts)

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ new_actions,
       proxies}
    else
      acc
    end
  end

  def apply(@effect_absorption, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    target = t.unit

    if resource_healable?(target, caster_unit) do
      d = DamageCalculator.heal(caster_unit, target, effect, Keyword.put(opts, :crit, false))
      # The formula's part (the client's formula reads no dataBits for
      # Absorption) plus the flat dataBits01 amount (DamageCalculator.absorb_flat/1).
      amount = d.adjusted_damage + DamageCalculator.absorb_flat(effect)
      duration = Map.get(effect, :durationTime, 0) || 0

      # The zone grants the pool only when the player-cast aura lands.
      info = %{entry: effect, effect_unique_id: effect_id, time_remaining: if(duration > 0, do: duration, else: -1)}
      grant = if Map.get(caster_unit, :type) == :player, do: %{absorb: amount}, else: %{}
      aura = BezgelorWorld.Spell.AuraEffects.aura(effect, effect_id, spell4, caster_unit, grant)

      log =
        encode(%ServerCombatLog{
          entry:
            {:absorption,
             %{amount: amount, cast_data: cast_data(caster_unit, target, spell4, @combat_result_hit)}}
        })

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
       actions ++
         [
           {:to_all, :server_combat_log, log},
           {:apply_aura, target.guid, aura}
         ] ++ HealThreat.action(caster_unit, target, effect, amount, :absorb), proxies}
    else
      acc
    end
  end

  # A trampoline's launch (ForcedMove kind 11, the arc in dataBits06): the row is only listed in
  # ServerSpellGo, which the player's own client turns into the jump
  # (docs/research/2026-10-13-leap-landing.md). The server moves nothing: the rider's own movement
  # says where it goes. With `:trampoline_jumps_for_all` (TRAMPOLINE_JUMPS_FOR_ALL, default on) a
  # player is listed when the caster is a non-player, non-pet unit of the world, and either it is not
  # hostile to the player (`Faction.units_hostile?/2`, the rule combat uses) or its spell does no damage
  # (`damaging_spell?/2`: no Damage-type row in it or in a spell it proxies). A hostile boss's damaging
  # knock-up is not listed; a harmless one is listed for everyone. A player's own rows (class self-buffs
  # and proxies) are dropped, and the hoverboard pads' own spells (`@pad_jumps`, cast on the rider by its
  # pad) stay listed. A cast lists one kind 11 row for a player, the first in effect order, so a spell
  # with several (71951 has six) cannot stack its jumps. Off, only the hoverboard pads' own spells, cast
  # on the rider, are listed (the list `@pad_jumps`), as before.
  def apply(@effect_forced_move, effect, effect_id, t, index, spell4, caster_unit, _opts, acc) do
    if lifts_player?(effect, t, spell4, caster_unit) do
      {targets, actions, proxies} = acc
      info = %{entry: effect, effect_unique_id: effect_id}

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions, proxies}
    else
      forced_move_action(effect, effect_id, t, index, spell4, caster_unit, acc)
    end
  end

  # HealShields (118): the target's shield goes up by NexusForever's heal
  # formula (no crit), to its maximum (`Zone.PlayerResources.heal_shield/3`).
  # Emergency Reserves, Energize. Periodic rows are Spell.AuraEffects'.
  def apply(@effect_heal_shields, effect, effect_id, t, index, spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc

    if healable?(t.unit, caster_unit) and Map.get(t.unit, :type) == :player do
      {info, new_actions} = heal_shield_target(effect, effect_id, t.unit, spell4, caster_unit, opts)

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ new_actions,
       proxies}
    else
      acc
    end
  end

  # ModifyAbilityCharges (90) on the caster: dataBits00 a Spell4Base,
  # dataBits01 the charges to add (the Warrior's Onslaught refills three
  # abilities' charges): `{:modify_charges, spell4_base_id, delta}`.
  def apply(@effect_modify_ability_charges, effect, effect_id, t, index, _spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc

    if t.unit.guid == caster_unit.guid do
      info = %{entry: effect, effect_unique_id: effect_id}
      action = charge_modifier(effect)
      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ [action], proxies}
    else
      acc
    end
  end

  # A RavelSignal row is left out of the ServerSpellGo of the spells in @ravel_signal_left_out: the
  # Spell4 44214 cast of the portal beside the Celestion arrival (objective_teleports.json, 37049)
  # is followed by a world change, and its signal is the one difference from the working portal
  # (33983) that the client crash of 2026-12-01 is suspected of. Designed, not client-tested.
  def apply(@effect_ravel_signal, _effect, _effect_id, _t, _index, %{id: id}, _caster_unit, _opts, acc)
      when id in @ravel_signal_left_out,
      do: acc

  def apply(type, effect, effect_id, t, index, _spell4, _caster_unit, _opts, acc)
      when type in [@effect_fluff, @effect_ravel_signal, @effect_change_display_name] do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id}
    {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions, proxies}
  end

  def apply(@effect_modify_spell_cooldown, effect, effect_id, t, index, spell4, caster_unit, _opts, acc) do
    {targets, actions, proxies} = acc

    if t.unit.guid == caster_unit.guid or Map.get(t.unit, :type) in [:player, :creature] do
      info = %{entry: effect, effect_unique_id: effect_id}
      modifier = CooldownModifier.from_effect(effect)

      changes =
        if t.unit.guid == caster_unit.guid do
          # Identify a restored aura so travel cannot shorten a running timer twice.
          case AuraEffects.cooldown_aura(effect, effect_id, t, spell4, caster_unit, modifier) do
            nil -> [modifier]
            aura -> [{:apply_aura, t.unit.guid, aura}, {:lasting_cooldown_modifier, {spell4.id, effect.id}, modifier}]
          end
        else
          # Affinity and the Engineer's bots change the target's running timers.
          {:modify_cooldown, selector, id, mode, value} = modifier
          [{:modify_cooldown_of, t.unit.guid, selector, id, mode, value}]
        end

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}), actions ++ changes, proxies}
    else
      acc
    end
  end

  def apply(@effect_proxy_random_exclusive, effect, effect_id, t, index, _spell4, caster_unit, opts, acc) do
    {targets, actions, proxies} = acc
    info = %{entry: effect, effect_unique_id: effect_id, proxy: true}
    targets = List.replace_at(targets, index, %{t | effects: t.effects ++ [info]})

    choices =
      for i <- [0, 2, 4, 6, 8],
          spell = Map.get(effect, :"dataBits0#{i}", 0) || 0,
          spell > 0,
          do: {spell, Map.get(effect, :"dataBits0#{i + 1}", 0) || 0}

    case pick(choices, Keyword.get(opts, :random)) do
      nil ->
        {targets, actions, proxies}

      spell4_id ->
        target = if t.unit.guid == caster_unit.guid, do: %{}, else: %{target_id: t.unit.guid}
        proxy = Map.merge(%{spell4_id: spell4_id, proxy_effect_id: effect_id}, target)
        {targets, actions, proxies ++ [proxy]}
    end
  end

  # Is a kind 11 (trampoline) row listed for the player it lands on.
  defp lifts_player?(
         %{dataBits00: 11} = effect,
         %{unit: %{type: :player} = unit} = t,
         spell4,
         caster_unit
       ) do
    cond do
      already_lifted?(t, effect) -> false
      # The hoverboard pads' own spells, cast on the rider by its pad (Zone.SpeedPads), are always listed.
      unit.guid == caster_unit.guid and Map.get(spell4, :id) in @pad_jumps -> true
      trampoline_jumps_for_all?() -> world_caster?(caster_unit, unit, Map.get(spell4, :id))
      true -> false
    end
  end

  defp lifts_player?(_effect, _t, _spell4, _caster_unit), do: false

  # A cast lists one kind 11 row per player: a later row of the same spell is not listed again.
  defp already_lifted?(t, effect) do
    spell_id = Map.get(effect, :spellId)
    Enum.any?(t.effects, &match?(%{entry: %{dataBits00: 11, spellId: ^spell_id}}, &1))
  end

  # The caster is a unit of the world (not a player, nor a player's pet), and either not hostile to the
  # player or casting a spell that does no damage.
  defp world_caster?(caster_unit, unit, spell_id) do
    Map.get(caster_unit, :type) != :player and is_nil(Map.get(caster_unit, :owner_guid)) and
      (not Faction.units_hostile?(caster_unit, unit) or not damaging_spell?(spell_id))
  end

  # Does the spell hurt anything: a damage-type row in it, or in a spell it proxies (Cataclysm's damage
  # is in its proxied spell 72612). A Proxy row naming a Spell4Base (dataBits08 = 1) cannot be followed,
  # so counts as damage.
  defp damaging_spell?(spell_id, seen \\ []) do
    if spell_id in seen,
      do: false,
      else:
        Enum.any?(
          BezgelorData.Store.get_spell4_effects(spell_id),
          &damage_row?(&1, spell_id, [spell_id | seen])
        )
  end

  defp damage_row?(%{effectType: type}, _spell_id, _seen) when type in @damage_types, do: true

  defp damage_row?(%{effectType: @effect_proxy} = effect, spell_id, seen) do
    child = Map.get(effect, :dataBits00, 0)

    cond do
      Map.get(effect, :dataBits08, 0) == 1 -> true
      child > 0 and child != spell_id -> damaging_spell?(child, seen)
      true -> false
    end
  end

  defp damage_row?(_effect, _spell_id, _seen), do: false

  defp trampoline_jumps_for_all?,
    do: Application.get_env(:bezgelor_world, :trampoline_jumps_for_all, true) == true

  # A player held by its own spell (the XAS cannon's Disable) is flown by the zone when the row is due
  # (`{:carry_unit, guid, launch, flight}`, in the impact the Caster times at the row's delayTime): its client does not make the jump of a held
  # unit (the old instant move of the server's copy, which the client ignored, is gone). The distance is
  # dataBits01 (the client's field, 0x1405d6c10), the time dataBits03 and the arc dataBits06.
  # A hop (under 5 m: the cannon's 1 m row 108601) is left to the client's own jump.
  defp forced_move_action(effect, effect_id, t, index, spell4, caster_unit, acc)
       when is_map_key(effect, :delayTime) do
    mode = Map.get(effect, :dataBits00, 0)
    delay = Map.get(effect, :delayTime) || 0
    distance = bits_to_float(Map.get(effect, :dataBits01, 0))

    # (the kinds of `@move_forward`, defined further down)
    if delay > 0 and mode in [0, 1, 3] and distance >= @hop and t.unit.guid == caster_unit.guid and
         Map.get(caster_unit, :type) == :player and
         BezgelorWorld.Spell.AuraEffects.holds_caster_at?(Map.get(spell4, :id), delay) do
      {targets, actions, proxies} = acc
      info = %{entry: effect, effect_unique_id: effect_id}

      flight = %{
        ms: Map.get(effect, :dataBits03, 0),
        height: bits_to_float(Map.get(effect, :dataBits06, 0))
      }

      {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
       actions ++
         [{:carry_unit, t.unit.guid, launch(caster_unit, primary_target(targets, caster_unit), distance), flight}],
       proxies}
    else
      instant_forced_move(effect, effect_id, t, index, caster_unit, acc)
    end
  end

  defp forced_move_action(effect, effect_id, t, index, _spell4, caster_unit, acc),
    do: instant_forced_move(effect, effect_id, t, index, caster_unit, acc)

  # Fired the way the launcher faces (the activated unit: the cannon), not the way the player faces
  # (client test 2026-12-10); the player's own facing when no unit was used. The zone picks the
  # landing (`Spell.LaunchLanding`).
  defp launch(caster_unit, unit, distance) do
    facing = if unit, do: unit, else: caster_unit

    %{
      from: caster_unit.position,
      yaw: yaw(facing),
      distance: distance,
      unit: unit && Map.get(unit, :creature_id)
    }
  end

  defp instant_forced_move(effect, effect_id, t, index, caster_unit, acc) do
    {targets, actions, proxies} = acc

    bits =
      case Map.get(effect, :dataBits02, 0) do
        0 -> Map.get(effect, :dataBits01, 0)
        bits -> bits
      end

    distance = bits_to_float(bits)
    mode = Map.get(effect, :dataBits00, 0)

    # Other units are only pushed or pulled when hostile to the caster.
    destination =
      cond do
        t.unit.guid == caster_unit.guid ->
          self_move(mode, caster_unit, distance, primary_target(targets, caster_unit))

        Map.get(t.unit, :type) == :creature and Map.get(t.unit, :alive?, true) and
            Faction.units_hostile?(caster_unit, t.unit) ->
          target_move(mode, t.unit, caster_unit, distance)

        true ->
          nil
      end

    case destination do
      nil ->
        acc

      destination ->
        info = %{entry: effect, effect_unique_id: effect_id}

        {List.replace_at(targets, index, %{t | effects: t.effects ++ [info]}),
         actions ++ [{:forced_move, t.unit.guid, destination}], proxies}
    end
  end

  # A weighted pick among {spell4_id, weight}; equal chances when no weights.
  # A critical heal (combat result 1): the healer's procs on a critical (Spell.Procs trigger 145),
  # as for a critical hit (`Spell.Caster`).
  defp crit_procs(%{combat_result: 1}, caster_unit, target, source),
    do: [{:dealt_crit, caster_unit.guid, target.guid, source}]

  defp crit_procs(_d, _caster_unit, _target, _source), do: []

  defp pick([], _random), do: nil

  defp pick(choices, random) do
    total = choices |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    random = random || fn low, high -> low + :rand.uniform(high - low) - 1 end

    if total <= 0 do
      choices |> Enum.at(random.(0, length(choices))) |> elem(0)
    else
      roll = random.(0, total)

      Enum.reduce_while(choices, roll, fn {spell, weight}, left ->
        if left < weight, do: {:halt, {:picked, spell}}, else: {:cont, left - weight}
      end)
      |> case do
        {:picked, spell} -> spell
        _ -> choices |> List.last() |> elem(0)
      end
    end
  end

  @doc """
  Can `caster` heal `target`? Duel and team restrictions apply, but players
  may otherwise heal each other regardless of faction. Friendly creatures
  such as the Combat Training Room's M.A.C. can receive health heals.
  """
  @spec healable?(map(), map()) :: boolean()
  def healable?(target, caster) do
    # Not a duel opponent, and a duellist only by itself (Zone.Duels).
    not BezgelorWorld.Zone.Duels.hostile?(target, caster) and
      not BezgelorWorld.Zone.Duels.interferes?(target, caster) and
      not BezgelorWorld.Pvp.Combat.opposed?(target, caster) and
      Map.get(target, :alive?, true) and (Map.get(target, :health, 1) || 0) > 0 and
      (target.guid == caster.guid or
         (Map.get(target, :type) in [:player, :creature] and
            not Faction.can_attack?(Map.get(target, :faction, 166), Map.get(caster, :faction, 166))) or
         (Map.get(target, :type) == :player and Map.get(caster, :type) == :player))
  end

  @doc "Check periodic shield and absorb eligibility without adding player resources to creatures."
  @spec resource_healable?(map(), map()) :: boolean()
  def resource_healable?(target, caster) do
    # Creatures have no absorb pool or restorable shield. Preserve existing
    # creature-cast encounter auras, which do not grant creature resources.
    (Map.get(caster, :type) != :player or Map.get(target, :type) == :player) and
      healable?(target, caster)
  end

  # ForcedMove dataBits00 is the kind of move (designed reading of how the
  # tables use it; dataBits01/02 the distance, 03 the time, 06 the arc height):
  #   0, 1, 3 - along the caster's facing (Gate 0 blinks 20 m, Leap 3 and
  #             Projected Spirit 3 jump, Restrictor 1)
  #   4, 12   - away: the caster backwards (Tactical Retreat, Fade Out, Urgent
  #             Withdrawal), any other target away from the caster (the 1,767
  #             "damage and knockback" rows)
  #   9, 10   - to the target: the caster to its primary target (Pounce,
  #             False Retreat's return), a target pulled to the caster
  #   8, 13   - a target pulled to the caster; the caster itself to its primary
  #             target (8 on the caster: Rip Blink to Target, Shadow Step,
  #             Burrowed Ambush, the creatures' lunging Bite and Strike)
  # Others (5 knock-up, 11 trampoline, 2 warp) move nothing horizontally.
  @move_forward [0, 1, 3]
  @move_away [4, 12]
  @move_to [9, 10]
  @move_pull [8, 13]
  @stop_short 1.5
  @no_move 0.01

  # A move forward of a hair's breadth moves nothing: the row turns its unit in place (Gromka's
  # Fire Totems' Spin Left / Spin Right, 76211 / 76212, 0.000001 m; the housing Proto Hazards'
  # 0.001 m), and a move to where it stands would cut the turn short.
  defp self_move(mode, _caster, distance, _target) when mode in @move_forward and abs(distance) < @no_move,
    do: nil

  defp self_move(mode, caster, distance, _target) when mode in @move_forward,
    do: forward(caster.position, yaw(caster), distance)

  defp self_move(mode, caster, distance, _target) when mode in @move_away,
    do: forward(caster.position, yaw(caster), -distance)

  defp self_move(mode, caster, _distance, %{position: to}) when mode in @move_to or mode in @move_pull,
    do: toward(caster.position, to, @stop_short)

  defp self_move(_mode, _caster, _distance, _target), do: nil

  defp target_move(mode, target, caster, distance) when mode in @move_away do
    {x, y, z} = target.position
    {cx, _cy, cz} = caster.position
    {dx, dz} = {x - cx, z - cz}
    len = :math.sqrt(dx * dx + dz * dz)

    if len < 0.01,
      do: forward(target.position, yaw(caster), distance),
      else: {x + dx / len * distance, y, z + dz / len * distance}
  end

  defp target_move(mode, target, caster, _distance) when mode in @move_to or mode in @move_pull,
    do: toward(target.position, caster.position, @stop_short)

  defp target_move(_mode, _target, _caster, _distance), do: nil

  # A point `stop` short of `to`, coming from `from` (height of `to`).
  defp toward({fx, _fy, fz}, {tx, ty, tz}, stop) do
    {dx, dz} = {tx - fx, tz - fz}
    len = :math.sqrt(dx * dx + dz * dz)

    if len <= stop,
      do: {fx, ty, fz},
      else: {tx - dx / len * stop, ty, tz - dz / len * stop}
  end

  defp primary_target(targets, caster) do
    Enum.find_value(targets, fn t ->
      if Bitwise.band(t.flags, 0x02) != 0 and t.unit.guid != caster.guid, do: t.unit
    end)
  end

  # Forward is (-sin yaw, -cos yaw) in x/z, as telegraphs are placed
  # (BezgelorCore.Telegraph.rotate_point of a +z offset).
  defp forward({x, y, z}, yaw, distance),
    do: {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0

  defp cast_data(caster, target, spell4, result),
    do: %{caster_id: caster.guid, target_id: target.guid, spell4_id: spell4.id, combat_result: result}

  @doc false
  def bits_to_float(bits) when is_integer(bits) do
    case <<bits::unsigned-32>> do
      <<value::float-32>> -> value
      _ -> 0.0
    end
  end

  def bits_to_float(_), do: 0.0

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  @doc false
  def charge_modifier(%{effectType: @effect_modify_ability_charges} = effect) do
    {:modify_charges, Map.get(effect, :dataBits00, 0),
     BezgelorWorld.Spell.Vital.signed(Map.get(effect, :dataBits01, 0))}
  end

  def charge_modifier(_effect), do: nil
end
