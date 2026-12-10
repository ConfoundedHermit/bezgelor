defmodule BezgelorWorld.Spell.Procs do
  @moduledoc """
  Proc auras (Spell4Effects type 14, `BezgelorWorld.Spell.AuraEffects`): when
  their trigger happens to the unit holding them, the aura's caster casts the
  proc's spell. Pure; the zone reports the triggers and runs the casts.

  A Proc row: dataBits00 the trigger, 01 the Spell4 cast, 02 the chance (a
  float, 1.0 = always), 03 the target, 04 a window (ms) and 05 how many times
  the proc may fire in it, 06 a condition on the proc's target, 07 and 08 the
  spells that set it off (below), 09 a condition on the holder.

  ## How often (dataBits04, dataBits05)

  The client's tooltips print the two together: "This can only occur
  $(eff=91364.data05rawint) times every $(eff=91364.data04ms)s" (Victory),
  "Can occur $(eff=129693.data05rawInt) times every
  $(eff=129693.data04timeMS)s"; 334 more print dataBits04 alone as "Can only
  occur every Ns", on rows whose dataBits05 is mostly 1. So a proc fires at
  most dataBits05 times (at least once) in a window of dataBits04 ms that
  opens at its first firing, and it is never used up: no row has a dataBits05
  of 0, and the 1,363 lasting rows with 1 include the class passives and AMPs,
  whose tooltips say "Landing a hit grants ..." with no end. dataBits04
  0xFFFFFFFF (1,139 rows) is no window and no limit: "Whenever you kill an
  enemy, you gain ..." (7625), Sprint's Daze on damage (1316).

  ## Conditions (dataBits06, dataBits09)

  Both are Prerequisite rows (`Spell.Prerequisite`): dataBits06 is tested on
  the proc's target (dataBits03 below), dataBits09 on the holder, each with
  the event's other unit as the other side. The AMP tooltips sort them: on the
  target "against a foe below 20% health" (Bloodlust, 44179 health < 20),
  "Snared Foes" (No Remorse, 14859), "Taking damage from a player" (Debilitative
  Armor, 1050, its target the attacker), "beyond 15m" (True Sight, 36893); on
  the holder "Dropping below 30% health" (Cornered, 24618), "While above 70%
  health" (Figment, 30052), "while Sprinting" (Strike Me Once..., 24723:
  under Sprint 1316), "while in Nano Skin: Evasive" (Empowered Attack Mastery,
  24545). A condition whose type the server has no rule for is not met
  (`Prerequisite.met?/2`), so such a proc does not fire.

  No client or NexusForever source names the triggers (the client never sees
  them; NexusForever has no proc code), so the ones the level 1-15 kits use
  are read from how the tables use them (2,637 + 851 rows):

  | Trigger | Meaning | Evidence |
  |---|---|---|
  | 0 | the holder died | Analyze Weakness' debuff resets its cooldown "if the target dies" (60738 -> 60139) |
  | 12 | the holder dealt damage | Psychic Frenzy's "Focus Add" (36163 -> +1 Psi per hit), Eradication ExoSuit's damage proc |
  | 16 | the holder took damage | "On Get Damaged Any ..." rows; Stealth On cancels stealth (38784 -> 72838); Healing Salve heals |
  | 20 | the holder landed a heal (on itself or another unit; a tick of a heal over time too) | the item specials named "On Heal Other ..." (8798-8845, their spells cast at the healed unit, target 4); the AMPs' tooltips: "When healing, you have a chance to summon a Companion" (Companion), "Landing a direct heal grants Savior to the target" (Savior, target 12), "Landing a heal grants ..." (Scalpel! Forceps!), "Your heals have a chance to grant a Defense" (Hard to Hit); "direct" ones name group 248 (Emission, Triage, Runic Healing; not Mending Probes' heal over time) |
  | 44 | the holder left combat | "On Exit Combat: Stealth - Cooldown" (63366) |
  | 51 | the holder avoided (deflected) an attack | Nano Skin: Evasive's "Deflect Addition" (87860) |
  | 145 | the holder landed a critical hit or heal | the item specials that act "on critical" (Probing Strike, Pyropulse, Staggering, Vampirism; their tooltips count critical heals); the Warrior's "On Start" 46707 gives Breaching Strikes' Fluff 54378, which its cast needs. Direct hits and heals, with a separate periodic listener for The Power! (row 208461, Telekinetic Storm group 607) |
  | 249 | an attack on the holder glanced (target 12: the attacker) | the tooltips: Feedback and Atomic Spear are "Usable after Glancing an attack" (369389, 231502; lit by the On Start rows), Plasma Wall's "Glancing an attack deals ... damage to the attacker" (311216). Direct hits only. `config :bezgelor_world, :glance_procs, false` fires none |
  | 217 / 218 | the holder entered / left stealth | Nano Skin stances' "Stealth Buff" / "Remove Stealth Buff" |
  | 11 / 214 | the holder moved / stood still again (fired for the Esper's Tactician only, `Spell.EsperProcs`) | Tactician (57745): trigger 11 force-removes its buff "while standing still" (text 500957), trigger 214 casts the "Standing still for 1s" proxy again (text 500944); "Remove if moving" rows (31317) carry trigger 11 |

  Target (dataBits03, designed): 4 and 12 are the other unit of the event (the
  enemy damaged: Psychic Frenzy's spell is "Single Target Enemy", Eradication's
  damage proc hits it; 12 on AMPs: Cheap Shot's and Bloodlust's damage on the
  foe hit, Debilitative Armor's "apply an Expose to your attacker" on a hit
  taken); anything else is the holder (Healing Salve's heal on the damaged
  ally, Stealth's cancel on the Stalker, the AMPs' buffs on 9, 1 and 2).

  ## The spells that set a proc off (dataBits07, dataBits08)

  A proc may name the spells whose hit sets it off: dataBits07 a selector and
  dataBits08 an id, read as ModifySpellCooldown reads its dataBits00 and 01
  (`Spell.CooldownModifier.matches?/3`, from the client's code): 0 a Spell4Base,
  1 a Spell4, 2 a spell group (Spell4GroupList). Of the 3,498 Proc rows, 1,350
  name a group, 90 a Spell4 and 39 a Spell4Base; the rest (selector 0, id 0)
  take any spell. The reading fits the names: the 39 ids of selector 0 are
  Spell4Base rows (Arcane Missiles, Mending Probes, Collider), the ids of
  selector 1 Spell4 rows ("Gate - Action Bar"), and the groups match the AMP
  tooltips: Trigger Fingers' "Landing a hit with Quick Draw or Rapid Fire" names
  group 558 (Rapid Fire's and Quick Draw's damage spells), Frost Snap's "your
  Flash Freeze or Chill" group 451, Laceration's "Your sword attacks" group 300
  (Relentless Strikes and the Warrior's other builders), Crippling Blows' "a
  Consumer" group 327, The Humanity's "a Finisher" group 236. Group 333 (4,881
  spells: the class abilities' and creatures' direct attacks, not the procs' own
  damage spells) is the "direct hit" of Cheap Shot and Bloodlust; a tooltip says
  so outright: "When you take direct damage" (129693, group 333).

  The spell of a hit is the Spell4 whose effect landed and the cast that started
  its chain (`:root_spell4_id`, the ability a proxy came from); either matching
  is enough. An event that names no spell (death, stealth, combat's end) sets
  off only procs that name none.

  ## Procs do not set off procs (designed)

  A hit from a spell one of the attacker's own procs cast (the proc's spell, or
  a spell it proxies) sets off no procs, the attacker's or the victim's. No
  source says how the retail server bounded proc chains; without a bound, a
  damage proc that names no spells (Entrapment's 79864) or whose group holds
  its own damage (Precision's 70985, group 463) would set itself off at once,
  and two damage procs could set each other off. The other 11 damage procs AMPs
  carry on triggers 12 and 145 name spells that leave their own damage out.
  """

  alias BezgelorWorld.Spell.{Auras, CooldownModifier}

  @death 0
  @dealt_damage 12
  @took_damage 16
  @dealt_heal 20
  @left_combat 44
  @avoided 51
  @vital_changed 87
  @dealt_crit 145
  @dealt_multi_hit 251
  @glanced 249
  @dealt_multi_heal 253
  @entered_stealth 217
  @left_stealth 218
  @spell_landed 27
  @spell_cast 10
  @crit_landed 49
  @resource_gained 95
  @moved 11
  @stopped 214

  # Esper events (Spell.EsperProcs) are limited to the named proc spells.
  # The paid Actuator event reuses trigger 10 but has its own exact-row gate.
  @only_spells %{
    @spell_landed => [51_963, 56_992],
    @spell_cast => [41_594],
    @crit_landed => [41_579, 61_006],
    @resource_gained => [57_786],
    @moved => [57_745],
    @stopped => [57_745]
  }

  @targets_other [4, 12]
  @medic_start 52_081

  # Exactly the nine ranked Analyze Weakness mark listeners from Spell4Effects.
  # Other trigger-0 rows retain their existing behavior on creature death.
  @player_death_rows 231_582..231_590

  # These always-present passives expose only selected rows (Zone.SpecHooks).
  # The Medic's Dual Shock and Stalker's Decimate rows are gated separately by effect.
  @only_triggers %{
    58_450 => [@dealt_multi_hit, @glanced],
    @medic_start => [@dealt_multi_hit],
    69_704 => [@dealt_crit]
  }

  # Only the verified On Start rows listen. Other sources use their generic Glance rows.
  @glance_start_spells [46_707, 58_450]
  @glance_start_rows [119_202, 178_862, 204_049]

  # The Power! has separate critical listeners for groups 333 and 607.
  # Only its Telekinetic Storm row listens to critical periodic ticks.
  @storm_crit_proc_row 208_461

  # Dual Shock readiness and the Medic's Armor Coating AMP use the direct Multi-Heal event.
  @multi_heal_rows [141_665, 141_551]

  # Only verified automatic shutoffs listen for this event.
  @vital_changed_rows [210_339, 210_455, 210_642]

  # Whirlwind's Empower tooltip excludes Whirlwind itself from the direct
  # hits that consume it. The cast and its ordinary damage proxy have
  # separate bases, and that proxy also belongs to direct-hit group 333.
  @proc_excluded_source_bases %{210_797 => [19_778, 37_163]}

  @doc "Trigger ids by name."
  def triggers,
    do: %{
      death: @death,
      dealt_damage: @dealt_damage,
      dealt_defense_damage: @dealt_damage,
      took_damage: @took_damage,
      dealt_heal: @dealt_heal,
      left_combat: @left_combat,
      avoided: @avoided,
      vital_changed: @vital_changed,
      dealt_crit: @dealt_crit,
      dealt_periodic_crit: @dealt_crit,
      dealt_multi_hit: @dealt_multi_hit,
      glanced: @glanced,
      dealt_multi_heal: @dealt_multi_heal,
      entered_stealth: @entered_stealth,
      left_stealth: @left_stealth,
      spell_landed: @spell_landed,
      spell_cast: @spell_cast,
      actuators_spent: @spell_cast,
      crit_landed: @crit_landed,
      resource_gained: @resource_gained,
      moved: @moved,
      stopped: @stopped
    }

  @doc "Does the unit have a verified vital-change listener?"
  @spec watches_vital_changes?(Auras.t()) :: boolean()
  def watches_vital_changes?(auras),
    do: Enum.any?(auras, fn {_id, aura} -> enabled?(aura, @vital_changed) end)

  @doc """
  `trigger` (an atom of `triggers/0`) happened to the unit `holder` (guid)
  holding `auras`; `other` is the event's other unit (the unit damaged or the
  attacker), or nil. Returns `{auras, events, casts}`, `casts` being
  `{caster_guid, request}` for the zone to run (`Spell.Caster.cast/4`, not
  user-initiated).

  `opts[:source]` is the spell of the event (`%{spell4_id, root_spell4_id}`,
  a hit's), or nil: a proc that names spells fires only for one of them.
  `opts[:met?]` (`fn prerequisite, unit_guid, other_guid -> boolean`) tests
  the procs' conditions; without it they hold.

  For player death, pass `opts[:player_death_caster_alive?]` as a predicate on
  the mark owner's GUID. This permits only active Analyze Weakness death rows
  from a living owner other than the dying player.
  """
  @spec fire(Auras.t(), atom(), non_neg_integer(), non_neg_integer() | nil, integer(), keyword()) ::
          {Auras.t(), [Auras.event()], [{non_neg_integer(), map()}]}
  def fire(auras, trigger, holder, other, now, opts \\ []) do
    random = Keyword.get(opts, :random, &:rand.uniform/0)
    source = Keyword.get(opts, :source)
    met? = Keyword.get(opts, :met?, fn _prerequisite, _unit, _other -> true end)
    id = Map.fetch!(triggers(), trigger)

    auras
    |> Auras.procs(id)
    |> filter_player_death(id, holder, now, Keyword.get(opts, :player_death_caster_alive?))
    |> Enum.filter(
      &(trigger != :dealt_periodic_crit or Map.get(&1, :effect_id) == @storm_crit_proc_row)
    )
    |> Enum.filter(&event_allowed?(trigger, id, &1))
    |> Enum.filter(&(Auras.proc_ready?(&1, now) and source_matches?(trigger, &1.proc, source)))
    |> Enum.reject(&source_excluded?(&1, source))
    |> Enum.filter(&conditions_met?(&1, holder, other, met?))
    |> Enum.reduce({auras, [], []}, fn aura, {auras, events, casts} ->
      %{proc: proc} = aura

      if proc.spell4_id > 0 and random.() <= proc.chance do
        {auras, fired_events} = Auras.proc_fired(auras, aura, now)
        target = proc_target(aura, holder, other)

        request =
          %{spell4_id: proc.spell4_id, user_initiated: false}
          |> Map.merge(if target && target != aura.caster_guid, do: %{target_id: target}, else: %{})

        {auras, events ++ fired_events, casts ++ [{aura.caster_guid, request}]}
      else
        {auras, events, casts}
      end
    end)
  end

  @doc """
  Does the proc fire for an event of `source` (`fire/6`)? One that names no
  spells does; one that names spells only for a source whose spell or root
  spell is among them.
  """
  @spec set_off?(map(), map() | nil) :: boolean()
  def set_off?(proc, source) do
    case Map.get(proc, :filter) do
      nil -> true
      {selector, id} -> Enum.any?(source_spells(source), &CooldownModifier.matches?(selector, id, &1))
    end
  end

  @doc """
  Was the event's spell (`source`) cast by one of the procs in `auras` (the
  proc's spell or one it proxies, which has it as its root)? Such a hit sets
  off no procs (the moduledoc).
  """
  @spec from_proc?(Auras.t(), map() | nil) :: boolean()
  def from_proc?(auras, source) do
    case source_spells(source) do
      [] -> false
      spells -> Enum.any?(Map.values(auras), &(Map.get(Map.get(&1, :proc) || %{}, :spell4_id) in spells))
    end
  end

  defp source_spells(%{} = source),
    do: Enum.uniq(for key <- [:spell4_id, :root_spell4_id], id = Map.get(source, key), is_integer(id) and id > 0, do: id)

  defp source_spells(_source), do: []

  # Fissure's one-use helper only listens when the holder actually spends Actuators.
  defp event_allowed?(:actuators_spent, @spell_cast, %{spell4_id: 70_598, effect_id: 179_560}),
    do: true

  defp event_allowed?(:actuators_spent, _trigger, _aura), do: false

  # A hit absorbed by a player's defenses can refund Tier 8 Gamma Rays. It does
  # not opt other damage procs into an event that dealt no health damage.
  defp event_allowed?(:dealt_defense_damage, @dealt_damage, aura), do: gamma_rays_refund?(aura)

  defp event_allowed?(_event, trigger, aura) do
    enabled?(aura, trigger) and
      case Map.fetch(@only_spells, trigger) do
        {:ok, spells} -> Map.get(aura, :spell4_id) in spells
        :error -> true
      end
  end

  # The debit is the source check for this exact Fissure row. Group 82 contains
  # free proxies and omits paid higher Gamma Rays ranks and Flash.
  defp source_matches?(:actuators_spent, _proc, _source), do: true
  defp source_matches?(_event, proc, source), do: set_off?(proc, source)

  defp filter_player_death(listeners, @death, holder, now, caster_alive?)
       when is_function(caster_alive?, 1) do
    Enum.filter(listeners, fn aura ->
      aura.effect_id in @player_death_rows and aura.caster_guid != holder and
        not Auras.expired?(aura, now) and caster_alive?.(aura.caster_guid)
    end)
  end

  defp filter_player_death(listeners, _trigger, _holder, _now, _caster_alive?), do: listeners

  defp source_excluded?(aura, source) do
    case Map.get(@proc_excluded_source_bases, Map.get(aura, :effect_id)) do
      nil ->
        false

      bases ->
        Enum.any?(source_spells(source), fn id ->
          Enum.any?(bases, &CooldownModifier.matches?(0, &1, id))
        end)
    end
  end

  defp enabled?(%{spell4_id: spell4_id, effect_id: effect_id}, @glanced)
       when spell4_id in @glance_start_spells,
       do: effect_id in @glance_start_rows

  defp enabled?(%{spell4_id: 70_634} = aura, id),
    do: id == @avoided and Map.get(aura, :effect_id) == 179_699

  defp enabled?(aura, @dealt_multi_heal),
    do: Map.get(aura, :effect_id) in @multi_heal_rows

  defp enabled?(%{spell4_id: @medic_start} = aura, @dealt_damage), do: gamma_rays_refund?(aura)

  defp enabled?(aura, @vital_changed), do: Map.get(aura, :effect_id) in @vital_changed_rows
  defp enabled?(aura, id), do: id in Map.get(@only_triggers, Map.get(aura, :spell4_id), [id])

  # Group 622 on the refund row contains only Tier 8 Gamma Rays and its two lines.
  defp gamma_rays_refund?(%{spell4_id: @medic_start, effect_id: 212_574}), do: true
  defp gamma_rays_refund?(_aura), do: false

  # dataBits06 on the proc's target, dataBits09 on the holder (the moduledoc); 0 is none.
  defp conditions_met?(%{proc: proc} = aura, holder, other, met?) do
    target = proc_target(aura, holder, other)
    target_other = if target == holder, do: other, else: holder

    condition_met?(Map.get(proc, :target_condition, 0), target, target_other, met?) and
      condition_met?(Map.get(proc, :holder_condition, 0), holder, other, met?)
  end

  defp condition_met?(id, _unit, _other, _met?) when id in [0, nil], do: true
  defp condition_met?(_id, nil, _other, _met?), do: false
  defp condition_met?(id, unit, other, met?), do: met?.(id, unit, other)

  @doc "The unit a proc's spell is cast at: the event's other unit for targets 4 and 12, else the holder."
  @spec proc_target(map(), non_neg_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def proc_target(%{proc: %{target: t}}, _holder, other) when t in @targets_other and is_integer(other), do: other
  def proc_target(_aura, holder, _other), do: holder
end
