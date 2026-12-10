defmodule BezgelorWorld.Spell.Auras do
  @moduledoc """
  A unit's auras (lasting spell effects) as pure functions: the one aura
  container players (zone player info `:auras`) and creatures (`Zone.Creatures`
  state `:auras`) share. Each function returns the new container and the
  events the zone turns into packets and side effects
  (`BezgelorWorld.Spell.AuraPackets`, `Zone.Instance`, `Zone.Creatures`).

  An aura is one Spell4Effects row on one unit, keyed by its effect unique id:

      %{effect_unique_id, effect_id, spell4_id, type, cast_id, caster_guid,
        duration, expires_at (nil: until removed), stacks, cc_state, modifier,
        periodic, proc, interrupt_armor, stealth, ...}

  The effects of one cast on one unit form an **application** (same
  `cast_id` and caster). Stacking works on applications:

    * Spell4.spell4StackGroupId names a Spell4StackGroup (stackCap,
      stackTypeEnum). Group 2 (cap 0, type 4: 26,699 spells) and the other
      type 4/5 groups don't group spells: a spell re-applied by the same
      caster refreshes its earlier application (replaces it).
    * Other groups: the applications on a unit of spells in the group are
      counted per caster (stackTypeEnum 0 and 2) or across casters (1 and 3);
      upgraded Bolster also counts per caster, as its cast gate does, and
      keeps its applications on separate timers. Other spells replace an
      earlier application of the same spell and, with a cap above 1, carry
      one more stack (up to the cap; the client shows the count,
      ServerSpellBuffsUpdate). A cast competing for a slot in a full group
      replaces the application with the lowest Spell4.stackPriority (oldest
      first). When every application outranks it, the new one is refused.

  The stackTypeEnum meanings are designed (no client or NexusForever source
  names them): type 1 is what debuffs from different players use (Analyze
  Weakness' debuff, Mending Probes' HoT, Medic Power Charge cap 2), type 0
  what self buffs use (Volatile Injection, Phantasmal Armor, Stagger). See
  docs/design/designed-values.md "Spells: auras and effects".
  """

  alias BezgelorData.Store

  @type aura :: map()
  @type t :: %{non_neg_integer() => aura()}

  @typedoc """
  What changed: an aura `{:added, aura}`, `{:removed, aura, reason}` (reason
  `:expired`, `:replaced`, `:dispelled`, `:removed`, `:cancelled`,
  `:consumed`, `:persistence`, `:death`), `{:stacks, aura, count}` (the stack
  count of the application `aura` belongs to) or `{:refused, aura}`.
  """
  @type event ::
          {:added, aura()}
          | {:removed, aura(), atom()}
          | {:stacks, aura(), pos_integer()}
          | {:refused, aura()}

  @ungrouped_types [4, 5]
  @default_group 2
  # Ranked Bolster's type-60 cast prerequisite limits only this caster's stacks.
  @bolster_stack_group 2_410
  @rage_drain_effect 210_337

  @doc "An empty container."
  @spec new() :: t()
  def new, do: %{}

  @doc """
  Add `aura` (from `Spell.Caster` `{:apply_aura, target, aura}`) at `now`,
  applying the stacking rules. Sets `expires_at` (nil for a duration of 0,
  "until removed") and the first periodic tick.
  A supplied `stack_count` replaces the normal increment for counters
  maintained by the zone. Zero removes the old and newly reported buff.
  """
  @spec add(t(), aura(), integer(), non_neg_integer() | nil) :: {t(), [event()]}
  def add(auras, aura, now, stack_count \\ nil) do
    aura =
      aura
      |> Map.put(:stacks, stack_count || Map.get(aura, :stacks, 1))
      |> Map.put(:cast_key, {aura.caster_guid, Map.get(aura, :cast_id, 0)})
      |> Map.put(:applied_at, now)
      |> Map.put(:expires_at, expires_at(aura, now))
      |> first_tick(now)

    cond do
      stack_count == 0 ->
        {auras, events} = remove(auras, {:spell4, aura.spell4_id}, :removed)
        {auras, events ++ [{:removed, aura, :removed}]}

      true ->
        case application(auras, aura) do
          [] -> add_application(auras, aura, stack_count)
          rows -> add_to_application(auras, aura, rows)
        end
    end
  end

  defp add_to_application(auras, aura, rows) do
    stacks = rows |> Enum.map(& &1.stacks) |> Enum.max()
    aura = %{aura | stacks: stacks}

    {auras, aura} =
      case Enum.find(rows, &Map.has_key?(&1, :renewal_ticks)) do
        nil ->
          {auras, aura}

        lead ->
          {aura, waiting} = take_waiting_tick(aura, lead.renewal_ticks)
          {Map.put(auras, lead.effect_unique_id, put_waiting_ticks(lead, waiting)), aura}
      end

    {Map.put(auras, aura.effect_unique_id, aura), [{:added, aura}]}
  end

  defp add_application(auras, aura, stack_count) do
    rule = rule(aura.spell4_id)

    # A new cast must not inherit or compete with stacks that have already
    # expired, even if the zone has not run its next expiry sweep.
    {expired, candidates} =
      auras |> scope(aura, rule) |> Enum.split_with(&(rule.cap > 1 and expired?(&1, aura.applied_at)))

    # The zone ticks before expiring an aura. Retain any periodic action due
    # by its deadline for that sweep, without letting it compete for a slot.
    expired = Enum.reject(expired, &pending_tick?/1)
    {auras, expired_events} = drop(auras, expired, :expired)
    {auras, events} = add_application(auras, aura, stack_count, rule, candidates)
    {auras, expired_events ++ events}
  end

  defp add_application(auras, aura, stack_count, rule, candidates) do
    # Every ranked Bolster cast takes its own slot, with its own tick and
    # expiry timers. Only the effects of that cast share the application.
    {same, others} =
      if rule.group == @bolster_stack_group,
        do: {[], candidates},
        else: Enum.split_with(candidates, &(&1.spell4_id == aura.spell4_id))

    added = [{:added, aura}] ++ stack_event(aura, stack_count)

    cond do
      same != [] ->
        stacks =
          stack_count ||
            if rule.cap > 1,
              do: min((same |> Enum.map(& &1.stacks) |> Enum.max()) + 1, rule.cap),
              else: 1

        {auras, removed} = drop(auras, same, :replaced)
        waiting = waiting_ticks(same, aura.caster_guid)
        {aura, waiting} = take_waiting_tick(%{aura | stacks: stacks}, waiting)
        aura = put_waiting_ticks(aura, waiting)

        events = removed ++ [{:added, aura}] ++ stack_event(aura, stacks)
        {Map.put(auras, aura.effect_unique_id, aura), events}

      rule.grouped and length(applications(others)) >= max(rule.cap, 1) ->
        victim =
          others
          |> applications()
          |> Enum.min_by(fn app -> {priority(hd(app)), oldest(app)} end)

        if priority(hd(victim)) <= rule.priority do
          {auras, removed} = drop(auras, victim, :replaced)
          {Map.put(auras, aura.effect_unique_id, aura), removed ++ added}
        else
          {auras, [{:refused, aura}]}
        end

      true ->
        {Map.put(auras, aura.effect_unique_id, aura), added}
    end
  end

  # Keep only ticks the old caster could still deliver. A shared stack group
  # may replace another caster's application, but that is not a renewal.
  defp waiting_ticks(replaced, caster_guid) do
    keep? = Application.get_env(:bezgelor_world, :refresh_keeps_tick, true)

    Enum.reduce(replaced, %{}, fn
      %{
        caster_guid: ^caster_guid,
        effect_id: effect,
        periodic: %{tick_ms: tick},
        next_tick_at: at,
        expires_at: expires_at
      },
      waiting
      when is_integer(at) and (is_nil(expires_at) or at <= expires_at) ->
        # Rage's 250 ms stack drain keeps its cadence even with the general switch off.
        if keep? or effect == @rage_drain_effect,
          do: Map.update(waiting, {effect, tick}, at, &min(&1, at)),
          else: waiting

      _, waiting ->
        waiting
    end)
  end

  defp take_waiting_tick(%{periodic: %{tick_ms: tick}, next_tick_at: fresh} = aura, waiting) do
    case Map.pop(waiting, {aura.effect_id, tick}) do
      {nil, waiting} -> {aura, waiting}
      {at, waiting} -> {%{aura | next_tick_at: min(fresh, at)}, waiting}
    end
  end

  defp take_waiting_tick(aura, waiting), do: {aura, waiting}

  # The first row replaces the whole application. Carry unused deadlines on
  # that row so subsequent rows of this cast can renew their own matching ticks.
  defp put_waiting_ticks(aura, waiting) when map_size(waiting) == 0,
    do: Map.delete(aura, :renewal_ticks)

  defp put_waiting_ticks(aura, waiting), do: Map.put(aura, :renewal_ticks, waiting)

  defp pending_tick?(%{periodic: %{tick_ms: _}, next_tick_at: next, expires_at: deadline})
       when is_integer(next) and is_integer(deadline) and next <= deadline,
       do: true

  defp pending_tick?(_aura), do: false

  defp stack_event(aura, stacks) when is_integer(stacks) and stacks > 1,
    do: [{:stacks, aura, stacks}]

  defp stack_event(_aura, _stacks), do: []

  @doc "Update an existing zone-controlled aura's stack count without recasting it."
  @spec set_stack_count(t(), non_neg_integer(), non_neg_integer()) :: {t(), [event()]}
  def set_stack_count(auras, spell4_id, 0), do: remove(auras, {:spell4, spell4_id}, :removed)

  def set_stack_count(auras, spell4_id, count) when count > 0 do
    Enum.reduce(auras, {auras, []}, fn
      {id, %{spell4_id: ^spell4_id, stacks: old_count} = aura}, {current, events}
      when old_count != count ->
        aura = %{aura | stacks: count}
        {Map.put(current, id, aura), [{:stacks, aura, count} | events]}

      _aura, acc ->
        acc
    end)
  end

  # The applications the new one competes with: grouped spells by stack group
  # (per caster when not shared), ungrouped ones by spell and caster.
  defp scope(auras, aura, rule) do
    Enum.filter(Map.values(auras), fn a ->
      a.cast_key != aura.cast_key and
        if rule.grouped do
          rule(a.spell4_id).group == rule.group and (rule.shared or a.caster_guid == aura.caster_guid)
        else
          a.spell4_id == aura.spell4_id and a.caster_guid == aura.caster_guid
        end
    end)
  end

  @doc """
  A spell's stacking rule: `%{group, cap, type, priority, grouped, shared}`
  (Spell4.spell4StackGroupId / stackPriority, Spell4StackGroup).
  """
  @spec rule(non_neg_integer()) :: map()
  def rule(spell4_id) do
    row = Store.get_spell4_aura(spell4_id)
    group = Map.get(row, :spell4StackGroupId, @default_group)

    {cap, type} =
      case Store.get_spell4_stack_group(group) do
        {:ok, g} -> {Map.get(g, :stackCap, 0) || 0, Map.get(g, :stackTypeEnum, 4) || 4}
        :error -> {0, 4}
      end

    %{
      group: group,
      cap: cap,
      type: type,
      priority: Map.get(row, :stackPriority, 100),
      grouped: group != @default_group and type not in @ungrouped_types,
      shared: type in [1, 3] and group != @bolster_stack_group
    }
  end

  defp priority(aura), do: rule(aura.spell4_id).priority
  defp oldest(app), do: app |> Enum.map(&(&1[:applied_at] || 0)) |> Enum.min()

  defp application(auras, aura),
    do: Enum.filter(Map.values(auras), &(&1.cast_key == aura.cast_key and &1.spell4_id == aura.spell4_id))

  defp applications(list), do: list |> Enum.group_by(&{&1.cast_key, &1.spell4_id}) |> Map.values()

  defp drop(auras, victims, reason) do
    {Map.drop(auras, Enum.map(victims, & &1.effect_unique_id)), Enum.map(victims, &{:removed, &1, reason})}
  end

  @doc """
  Remove the auras `fun` selects (SpellForceRemove, dispel, cancel, death).
  With `whole_application: true` (default) every aura of an application one
  selected aura belongs to goes too, so the client's buff (one per cast)
  goes away cleanly.

  `stacks: n` subtracts that many stacks per selected application, removing
  the application only if no stacks remain. `one_stack: true` is shorthand for one.
  """
  @spec remove(t(), (aura() -> boolean()) | term(), atom(), keyword()) :: {t(), [event()]}
  def remove(auras, fun, reason, opts \\ []) do
    selected = auras |> Map.values() |> Enum.filter(selector(fun))

    selected =
      if Keyword.get(opts, :whole_application, true) do
        keys = MapSet.new(selected, &{&1.cast_key, &1.spell4_id})
        auras |> Map.values() |> Enum.filter(&MapSet.member?(keys, {&1.cast_key, &1.spell4_id}))
      else
        selected
      end

    selected =
      case Keyword.get(opts, :limit) do
        n when is_integer(n) ->
          selected |> applications() |> Enum.take(n) |> List.flatten()

        _ ->
          selected
      end

    stacks = Keyword.get(opts, :stacks, if(opts[:one_stack], do: 1))

    case stacks do
      n when is_integer(n) and n > 0 -> remove_stacks(auras, selected, n, reason)
      _ -> drop(auras, selected, reason)
    end
  end

  defp remove_stacks(auras, selected, count, reason) do
    Enum.reduce(applications(selected), {auras, []}, fn [first | _] = app, {auras, events} ->
      remaining = Enum.max_by(app, & &1.stacks).stacks - count

      if remaining > 0 do
        auras = Enum.reduce(app, auras, &Map.put(&2, &1.effect_unique_id, %{&1 | stacks: remaining}))
        {auras, events ++ [{:stacks, %{first | stacks: remaining}, remaining}]}
      else
        {auras, removed} = drop(auras, app, reason)
        {auras, events ++ removed}
      end
    end)
  end

  @doc """
  The stack count of each Spell4 in the container, applications summed:
  `%{spell4_id => stacks}` (SpellStack prerequisites, `Spell.Prerequisite`
  type 59, read Power Charge's stacks off the holder). Several effect rows
  of a single application contribute one count.
  """
  @spec stack_counts(t()) :: %{non_neg_integer() => non_neg_integer()}
  def stack_counts(auras) do
    auras
    |> caster_stacks()
    |> Enum.reduce(%{}, fn {{spell4_id, _caster}, count}, counts ->
      Map.update(counts, spell4_id, count, &(&1 + count))
    end)
  end

  @doc """
  Each aura's Spell4 and its caster: `[{spell4_id, caster_guid}]` (the Spell130 prerequisite,
  `Spell.Prerequisite` type 130, asks whether a unit carries a spell its caster put on it).
  """
  @spec casters(t()) :: [{non_neg_integer(), non_neg_integer() | nil}]
  def casters(auras), do: for(aura <- Map.values(auras), do: {aura.spell4_id, Map.get(aura, :caster_guid)})

  @doc """
  The PersonalDmgHealMod auras on a unit, with their owner and expiry.
  Each scales damage or healing between the unit and the aura's caster.
  """
  @spec personal_mods(t()) :: [map()]
  def personal_mods(auras) do
    for aura <- Map.values(auras),
        %{} = mod <- [Map.get(aura, :personal_mod)],
        do: Map.merge(mod, %{caster: Map.get(aura, :caster_guid), expires_at: Map.get(aura, :expires_at)})
  end

  @doc """
  The stacks of each aura Spell4 by caster: `%{{spell4_id, caster_guid} => stacks}` (the
  prerequisite type 60 counts only the stacks the other unit put on, `Spell.Prerequisite`).
  An application can have several effects that all carry the same stack count.
  """
  @spec caster_stacks(t()) :: %{{non_neg_integer(), non_neg_integer() | nil} => non_neg_integer()}
  def caster_stacks(auras) do
    auras
    |> Map.values()
    |> applications()
    |> Enum.reduce(%{}, fn [aura | _] = application, acc ->
      stacks = application |> Enum.map(&Map.get(&1, :stacks, 1)) |> Enum.max()
      Map.update(acc, {aura.spell4_id, Map.get(aura, :caster_guid)}, stacks, &(&1 + stacks))
    end)
  end

  @doc """
  A predicate for `remove/4` from an effect's selector:

    * `{:spell4, id}`, `{:spell4_base, id}`, `{:spell_group, id}`
      (SpellForceRemove modes 2, 3 and 1),
    * `{:spell_class, class}` (SpellDispel: Spell4Base.spellClass),
    * `{:cc_mask, mask}` (CCStateBreak: the CC states whose bit is set),
    * `:stealth`, `:all`, `{:cast_id, id}`, `{:effect_unique_id, id}`.
  """
  @spec selector((aura() -> boolean()) | term()) :: (aura() -> boolean())
  def selector(fun) when is_function(fun, 1), do: fun
  def selector({:spell4, id}), do: &(&1.spell4_id == id)
  def selector({:spell4_base, id}), do: &(base_spell(&1.spell4_id) == id)
  def selector({:spell_group, id}), do: &(id in Store.get_spell4_groups(&1.spell4_id))
  def selector({:spell_class, class}), do: &(spell_class(&1.spell4_id) == class)

  def selector({:cc_mask, mask}),
    do: &(is_integer(&1[:cc_state]) and Bitwise.band(mask, Bitwise.bsl(1, &1.cc_state)) != 0)

  def selector(:stealth), do: &Map.get(&1, :stealth, false)
  def selector(:all), do: fn _ -> true end
  def selector({:cast_id, id}), do: &(Map.get(&1, :cast_id) == id)
  def selector({:effect_unique_id, id}), do: &(&1.effect_unique_id == id)
  def selector(_other), do: fn _ -> false end

  @doc "A Spell4's Spell4Base id (nil when unknown)."
  def base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4.base_spell_id
      :error -> nil
    end
  end

  # Spell4Base.spellClass: 36 BuffDispellable, 37 BuffNonDispellable, 38
  # DebuffDispellable, 39 DebuffNonDispellable, 14 BuffNonDispelRightClickOk
  # (the client's Spell.CodeEnumSpellClass; values from NexusForever SpellClass).
  @doc "A Spell4's Spell4Base.spellClass (dispel category), or nil."
  def spell_class(spell4_id) do
    with base when is_integer(base) <- base_spell(spell4_id),
         {:ok, entry} <- Store.get_spell4_base(base) do
      Map.get(entry, :spellClass)
    else
      _ -> nil
    end
  end

  @doc """
  May the holder cancel this aura itself (ClientCancelEffect, a right-click
  on the buff)? Buffs of class BuffDispellable (36) and
  BuffNonDispelRightClickOk (14), as the class names say.
  """
  @spec cancellable?(aura()) :: boolean()
  def cancellable?(aura), do: spell_class(aura.spell4_id) in [14, 36]

  @doc "Drop the auras that ran out by `now`."
  @spec expire(t(), integer()) :: {t(), [event()]}
  def expire(auras, now), do: remove(auras, &expired?(&1, now), :expired, whole_application: false)

  @doc "Has `aura` run out by `now`? (Never, for one without an end.)"
  @spec expired?(aura(), integer()) :: boolean()
  def expired?(%{expires_at: nil}, _now), do: false
  def expired?(%{expires_at: at}, now) when is_integer(at), do: at <= now
  def expired?(_aura, _now), do: false

  @doc """
  The periodic auras due a tick by `now` (HoTs, DoTs, periodic proxies), with
  their next tick scheduled: `{auras, due}`.
  """
  @spec advance_ticks(t(), integer()) :: {t(), [aura()]}
  def advance_ticks(auras, now) do
    Enum.reduce(auras, {auras, []}, fn
      {id, %{next_tick_at: at, periodic: %{tick_ms: tick}} = a}, {auras, due}
      when is_integer(at) and at <= now ->
        if is_nil(a.expires_at) or at <= a.expires_at,
          do: {Map.put(auras, id, %{a | next_tick_at: at + tick}), [a | due]},
          else: {auras, due}

      _, acc ->
        acc
    end)
    |> then(fn {auras, due} -> {auras, Enum.reverse(due)} end)
  end

  @doc "Schedule a periodic aura's first tick (one tick after it lands)."
  @spec first_tick(aura(), integer()) :: aura()
  def first_tick(%{periodic: %{tick_ms: tick}} = aura, now) when is_integer(tick) and tick > 0,
    do: Map.put(aura, :next_tick_at, now + tick)

  def first_tick(aura, _now), do: aura

  defp expires_at(aura, now) do
    case Map.get(aura, :duration, 0) do
      d when is_integer(d) and d > 0 -> now + d
      _ -> nil
    end
  end

  @doc "Spell4 ids of the auras (for UnderSpell prerequisites), without duplicates."
  @spec spell_ids(t()) :: [non_neg_integer()]
  def spell_ids(auras), do: auras |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.uniq()

  @doc "Is the unit stealthed (a Stealth aura)?"
  @spec stealthed?(t()) :: boolean()
  def stealthed?(auras), do: Enum.any?(Map.values(auras), &Map.get(&1, :stealth, false))

  @doc "Do the auras keep creatures from starting a fight with their holder (AggroImmune)?"
  @spec aggro_immune?(t()) :: boolean()
  def aggro_immune?(auras), do: Enum.any?(Map.values(auras), &Map.get(&1, :aggro_immune, false))

  @doc "Interrupt armor the auras give (ModifyInterruptArmor), what's left of it."
  @spec interrupt_armor(t()) :: non_neg_integer()
  def interrupt_armor(auras),
    do: auras |> Map.values() |> Enum.map(&(Map.get(&1, :interrupt_armor) || 0)) |> Enum.sum()

  @doc """
  Spend one point of aura interrupt armor (the oldest aura that has some):
  `{:ok, auras}`, or `:none` when the auras give none.
  """
  @spec spend_interrupt_armor(t()) :: {:ok, t()} | :none
  def spend_interrupt_armor(auras) do
    case auras |> Map.values() |> Enum.filter(&((Map.get(&1, :interrupt_armor) || 0) > 0)) do
      [] ->
        :none

      holders ->
        a = Enum.min_by(holders, &(&1[:applied_at] || 0))
        {:ok, Map.put(auras, a.effect_unique_id, %{a | interrupt_armor: a.interrupt_armor - 1})}
    end
  end

  @doc "SpellEffectTypes the unit is immune to (SpellEffectImmunity auras, `Spell.AuraEffects`)."
  @spec effect_immunities(t()) :: MapSet.t(non_neg_integer())
  def effect_immunities(auras),
    do: for(%{effect_immunity: type} <- Map.values(auras), is_integer(type), into: MapSet.new(), do: type)

  @doc "Spells the unit is immune to, as `{selector, id}` (SpellImmunity auras, `Spell.AuraEffects`)."
  @spec spell_immunities(t()) :: [{non_neg_integer(), non_neg_integer()}]
  def spell_immunities(auras),
    do: for(%{spell_immunity: {_, id} = s} <- Map.values(auras), id != 0, uniq: true, do: s)

  @doc "The lasting cooldown modifiers a unit holds (ModifySpellCooldown auras, `Spell.AuraEffects`)."
  @spec cooldown_mods(t()) :: [tuple()]
  def cooldown_mods(auras) do
    case for(%{cooldown_mod: _} = aura <- Map.values(auras), do: aura) do
      [] -> []
      mods -> mods |> Enum.sort_by(& &1.effect_unique_id) |> Enum.map(& &1.cooldown_mod)
    end
  end

  @doc "Crowd-control states from CCStateSet auras, ignoring expired auras when given a time."
  @spec cc_states(t()) :: [non_neg_integer()]
  @spec cc_states(t(), integer() | nil) :: [non_neg_integer()]
  def cc_states(auras, now \\ nil) do
    for {_key, %{cc_state: state} = aura} <- auras,
        is_integer(state),
        is_nil(now) or not expired?(aura, now),
        uniq: true,
        do: state
  end

  @doc "Where a unit's threat goes (ThreatTransfer auras): `[{caster_guid, share}]`."
  def threat_transfers(auras),
    do: for(%{threat_transfer: share, caster_guid: to} <- Map.values(auras), share > 0, do: {to, share})

  @doc "Scoped damage and healing modifiers, with their owner and expiry."
  def personal_damage_modifiers(auras),
    do: for({_id, %{personal_modifier: _} = aura} <- auras, do: aura)

  @doc "The auras whose DelayDeath (`delay_death`) is held."
  def delay_deaths(auras), do: for(%{delay_death: %{}} = aura <- Map.values(auras), do: aura)

  @doc "Proc auras listening for `trigger`."
  @spec procs(t(), non_neg_integer()) :: [aura()]
  def procs(auras, trigger),
    do: for(%{proc: %{trigger: ^trigger}} = a <- Map.values(auras), do: a)

  # A proc's dataBits04 of 0xFFFFFFFF: no window, so no limit (`Spell.Procs`).
  @no_window 0xFFFF_FFFF

  @doc """
  A proc fired at `now`: it counts in its window (dataBits04 ms from the first
  firing of the window, `Spell.Procs`). A proc is never used up.
  """
  @spec proc_fired(t(), aura(), integer()) :: {t(), [event()]}
  def proc_fired(auras, %{effect_unique_id: id, proc: proc} = aura, now) do
    proc =
      if window_open?(proc, now),
        do: Map.put(proc, :fired, Map.get(proc, :fired, 0) + 1),
        else: proc |> Map.put(:window_at, now) |> Map.put(:fired, 1)

    {Map.put(auras, id, %{aura | proc: proc}), []}
  end

  @doc """
  Can a proc aura fire at `now`? Up to its dataBits05 times (at least once)
  in each window of dataBits04 ms; with no window (0 or 0xFFFFFFFF), always.
  """
  @spec proc_ready?(aura(), integer()) :: boolean()
  def proc_ready?(%{proc: proc}, now),
    do: not window_open?(proc, now) or Map.get(proc, :fired, 0) < max(Map.get(proc, :times) || 1, 1)

  def proc_ready?(_aura, _now), do: false

  defp window_open?(proc, now) do
    case {Map.get(proc, :window_at), Map.get(proc, :cooldown_ms) || 0} do
      {nil, _} -> false
      {_at, ms} when ms <= 0 or ms >= @no_window -> false
      {at, ms} -> now < at + ms
    end
  end
end
