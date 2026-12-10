defmodule BezgelorWorld.Zone.PlayerAuras do
  @moduledoc """
  A player's auras as its zone instance keeps them (player info `:auras`, a
  `BezgelorWorld.Spell.Auras` container), as pure functions. Each returns the
  new player info, what to send (`{:to_all, opcode, binary}`, as
  `Zone.PlayerResources`, and `{:to_player, ...}` for the player alone: a Tether's
  ServerEntityCCTetherUnit) and a `changes` map the zone acts on:

    * `:properties` - properties a modifier aura changed (send the player
      its new values);
    * `:stealth` - `:entered` / `:left` (procs 217 / 218, creatures lose
      the player);
    * `:interrupt_armor` - the new total when it changed (Stat 21 went out);
    * `:reputation_overrides` - `{set, removed}` when a ReputationModify aura changed them: the
      overrides now in force that are new or changed (`%{faction => amount}`) and the factions
      that have none any more (`reputation_overrides/1`);
    * `:faction` - `{:set, faction}` or `:restored` when a FactionSet aura changed the player's
      faction (`faction/1`);
    * `:cc` - CC states that landed (interrupt the player's cast);
    * `:events` - the raw `Spell.Auras` events.

  Players have no base interrupt armor; theirs comes from ModifyInterruptArmor
  auras (`BezgelorWorld.Spell.InterruptArmor`).
  """

  require Logger

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{
    ServerEntityCCTetherUnit,
    ServerEntityStatUpdateInteger,
    ServerUnitStealth
  }
  alias BezgelorWorld.Spell.{AuraPackets, Auras, DiminishingReturns, InterruptArmor, Prerequisite}
  alias BezgelorWorld.Zone.PlayerResources
  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar

  @stat_interrupt_armor 21
  @diminishing_cc DiminishingReturns.ruled()

  @type outbound :: [{:to_all | :to_player, atom(), binary()}]

  @doc "An aura lands on the player."
  @spec apply(map(), non_neg_integer(), map(), integer(), non_neg_integer() | nil) ::
          {map(), outbound(), map()}
  def apply(info, guid, aura, now, stack_count \\ nil)

  def apply(info, guid, %{cc_state: cc} = aura, now, stack_count) when cc in @diminishing_cc do
    case DiminishingReturns.apply_aura(Map.get(info, :cc_dr, %{}), aura, now) do
      {:ok, aura, history} ->
        add(Map.put(info, :cc_dr, history), guid, aura, now, stack_count)

      {:immune, history} ->
        {opcode, data} =
          AuraPackets.cc_log(guid, aura.caster_guid, aura.spell4_id, cc,
            result: AuraPackets.cc_result(:diminishing_returns_trigger_cap)
          )

        {Map.put(info, :cc_dr, history), [{:to_all, opcode, data}], %{}}
    end
  end

  def apply(info, guid, aura, now, stack_count), do: add(info, guid, aura, now, stack_count)

  defp add(info, guid, aura, now, stack_count) do
    before = auras(info)
    {after_auras, events} = Auras.add(before, aura, now, stack_count)

    info =
      case List.keyfind(events, :added, 0) do
        {:added, %{absorb: _} = added} ->
          info
          |> rebind_recast_absorb(events, added)
          |> PlayerResources.retain_absorbs(after_auras)
          |> PlayerResources.add_absorb(added, now)

        _ ->
          info
      end

    finish(info, guid, before, after_auras, events)
  end

  @doc "Update an existing aura's stack count from zone state."
  @spec set_stack_count(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {map(), outbound(), map()}
  def set_stack_count(info, guid, spell4_id, count) do
    before = auras(info)
    {after_auras, events} = Auras.set_stack_count(before, spell4_id, count)
    finish(info, guid, before, after_auras, events)
  end

  @doc "Remove the auras `selector` picks (`Spell.Auras.selector/1`)."
  @spec remove(map(), non_neg_integer(), term(), atom(), keyword()) :: {map(), outbound(), map()}
  def remove(info, guid, selector, reason, opts \\ []) do
    before = auras(info)
    {after_auras, events} = Auras.remove(before, selector, reason, opts)

    if events != [],
      do: Logger.debug("[Auras] #{guid}: #{length(events)} aura(s) removed (#{reason})")

    finish(info, guid, before, after_auras, events)
  end

  @doc "Auras that ran out by `now`."
  @spec expire(map(), non_neg_integer(), integer()) :: {map(), outbound(), map()}
  def expire(info, guid, now) do
    before = auras(info)

    if map_size(before) == 0 do
      {info, [], %{}}
    else
      {after_auras, events} = Auras.expire(before, now)
      finish(info, guid, before, after_auras, events)
    end
  end

  @doc """
  Auras whose persistence prerequisites (`aura.persistence`) the player no
  longer meets (`unit` is its spell unit), removed with reason `:persistence`.
  The caster-persistence prerequisites are in the same list, and for a player's
  aura on itself the caster is the player: a Power Charge stack (gate 903, in
  combat) goes when the player leaves combat.
  """
  @spec check_persistence(map(), non_neg_integer(), map()) :: {map(), outbound(), map()}
  def check_persistence(info, guid, unit) do
    failing = fn a -> Enum.any?(Map.get(a, :persistence, []), &(not persistence_met?(a, &1, unit))) end

    if Enum.any?(Map.values(auras(info)), &(Map.get(&1, :persistence, []) != [])),
      do: remove(info, guid, failing, :persistence),
      else: {info, [], %{}}
  end

  # The Rage decay helper persists while this Warrior still has its own stacks.
  defp persistence_met?(%{effect_id: 217_944, caster_guid: guid}, id, %{guid: guid} = unit),
    do: Prerequisite.met?(id, unit, unit)

  defp persistence_met?(_aura, id, unit), do: Prerequisite.met?(id, unit)

  @doc "Periodic auras due a tick: `{info, due}`."
  @spec advance_ticks(map(), integer()) :: {map(), [map()]}
  def advance_ticks(info, now) do
    case auras(info) do
      auras when map_size(auras) == 0 ->
        {info, []}

      auras ->
        {auras, due} = Auras.advance_ticks(auras, now)
        {Map.put(info, :auras, auras), due}
    end
  end

  @doc """
  An interrupting CC hit the player: an aura's interrupt armor point goes
  (`:blocked`), or there was none (`:applies`).
  """
  @spec interrupt_armor_hit(map(), non_neg_integer()) :: {:blocked | :applies, map(), outbound()}
  def interrupt_armor_hit(info, guid) do
    case InterruptArmor.hit(0, auras(info)) do
      {:blocked, _base, auras} ->
        info = Map.put(info, :auras, auras)
        {:blocked, info, [armor_stat(guid, Auras.interrupt_armor(auras))]}

      {:applies, _base, _auras} ->
        {:applies, info, []}
    end
  end

  @doc "The player's current interrupt armor."
  @spec interrupt_armor(map()) :: non_neg_integer()
  def interrupt_armor(info), do: Auras.interrupt_armor(auras(info))

  @doc "Is the player stealthed?"
  @spec stealthed?(map()) :: boolean()
  def stealthed?(info), do: Auras.stealthed?(auras(info))

  @doc "Does an AggroImmune aura keep creatures from starting a fight with the player?"
  @spec aggro_immune?(map()) :: boolean()
  def aggro_immune?(info), do: Auras.aggro_immune?(auras(info))

  @doc """
  Fire the player's procs for `trigger` (`Spell.Procs`, `opts` passed on): `{info, outbound,
  changes, casts}`.
  """
  @spec fire_procs(map(), non_neg_integer(), atom(), non_neg_integer() | nil, integer(), keyword()) ::
          {map(), outbound(), map(), [{non_neg_integer(), map()}]}
  def fire_procs(info, guid, trigger, other, now, opts \\ []) do
    before = auras(info)

    case BezgelorWorld.Spell.Procs.fire(before, trigger, guid, other, now, opts) do
      {_auras, [], []} ->
        {info, [], %{}, []}

      {after_auras, events, casts} ->
        {info, out, changes} = finish(info, guid, before, after_auras, events)
        {info, out, changes, casts}
    end
  end

  defp auras(info), do: Map.get(info, :auras) || %{}

  # A weaker recast keeps its existing remainder and deadline under the new id.
  defp rebind_recast_absorb(
         info,
         events,
         %{spell4_id: spell, caster_guid: caster, effect_id: row} = added
       ) do
    previous =
      Enum.find_value(events, fn
        {:removed,
         %{spell4_id: ^spell, caster_guid: ^caster, effect_id: ^row, effect_unique_id: id},
         :replaced} ->
          id

        _ ->
          nil
      end)

    if previous,
      do: PlayerResources.rebind_absorb(info, previous, added.effect_unique_id),
      else: info
  end

  defp finish(info, guid, before, after_auras, events) do
    info = info |> PlayerResources.retain_absorbs(after_auras) |> Map.put(:auras, after_auras)
    packets = for {opcode, bin} <- AuraPackets.for_events(guid, events, after_auras), do: {:to_all, opcode, bin}
    # A Tether: the player's own client holds it to the anchor (Spell.Tether).
    packets = packets ++ for({:added, %{tether: %{anchor_id: anchor}}} <- events, do: tether_unit(anchor))
    # An ActionBarSet: the holder's client shows the bar while the aura lasts.
    packets = packets ++ for(event <- events, bar = action_bar_event(info, guid, event), do: bar)
    changes = changes(before, after_auras, events)

    armor =
      case changes do
        %{interrupt_armor: value} -> [armor_stat(guid, value)]
        _ -> []
      end

    # The client sets a unit's stealth state only from this message (or the create flag): without it
    # the stealth aura is just a buff, and its own Stealth prerequisite (Analyze Weakness) fails.
    stealth =
      case changes do
        %{stealth: change} -> [stealth_packet(guid, change == :entered)]
        _ -> []
      end

    {info, packets ++ stealth ++ armor, changes}
  end

  @doc """
  The Faction2 a FactionSet aura gives the player (the newest such aura's), or nil: the player is
  of its character's faction.
  """
  @spec faction(map()) :: non_neg_integer() | nil
  def faction(info), do: info |> auras() |> faction_of()

  @doc """
  The reputation a player's ReputationModify auras stand in for, `%{faction => amount}` (the newest
  aura of a faction wins): its client reads them first (ServerReputationOverrideAdd), and so does
  the zone (`with_overrides/2`).
  """
  @spec reputation_overrides(map()) :: %{non_neg_integer() => float()}
  def reputation_overrides(info), do: info |> auras() |> overrides_of()

  @doc "A player's reputation (`Faction2 id -> amount`) as its ReputationModify auras make it."
  @spec with_overrides(map(), map()) :: map()
  def with_overrides(reputation, info), do: Map.merge(reputation || %{}, reputation_overrides(info))

  defp overrides_of(auras) do
    auras
    |> Map.values()
    |> Enum.filter(&match?({_, _}, Map.get(&1, :reputation_override)))
    |> Enum.sort_by(&Map.get(&1, :effect_unique_id, 0))
    |> Map.new(& &1.reputation_override)
  end

  defp faction_of(auras) do
    auras
    |> Map.values()
    |> Enum.filter(&is_integer(Map.get(&1, :faction_set)))
    |> Enum.max_by(&Map.get(&1, :effect_unique_id, 0), fn -> nil end)
    |> case do
      nil -> nil
      aura -> aura.faction_set
    end
  end

  @doc "ServerUnitStealth (0x08F5) for a unit, to everyone who sees it."
  @spec stealth_packet(non_neg_integer(), boolean()) :: {:to_all, atom(), binary()}
  def stealth_packet(guid, stealthed?) do
    {:ok, writer} =
      ServerUnitStealth.write(
        %ServerUnitStealth{unit_id: guid, stealthed: stealthed?},
        PacketWriter.new()
      )

    {:to_all, :server_unit_stealth, PacketWriter.to_binary(writer)}
  end

  @doc "What `events` changed (see the module doc)."
  @spec changes(map(), map(), [Auras.event()]) :: map()
  def changes(before, after_auras, events) do
    touched = for {kind, a, _} <- events, kind == :removed, do: a
    touched = touched ++ for({:added, a} <- events, do: a)

    # One stack update describes the whole application, including other rows
    # with property changes that did not have their own event.
    changed_stacks =
      for {:stacks, %{cast_key: key, spell4_id: spell, effect_unique_id: id}, count} <- events,
          match?(%{stacks: old} when old != count, before[id]),
          into: MapSet.new(),
          do: {key, spell}

    touched =
      if MapSet.size(changed_stacks) > 0,
        do: touched ++ Enum.filter(Map.values(after_auras), &MapSet.member?(changed_stacks, {&1.cast_key, &1.spell4_id})),
        else: touched

    properties = for %{modifier: %{property: p}} <- touched, uniq: true, do: p

    stealth =
      case {Auras.stealthed?(before), Auras.stealthed?(after_auras)} do
        {false, true} -> :entered
        {true, false} -> :left
        _ -> nil
      end

    armor_before = Auras.interrupt_armor(before)
    armor_after = Auras.interrupt_armor(after_auras)

    faction =
      case {faction_of(before), faction_of(after_auras)} do
        {same, same} -> nil
        {_, nil} -> :restored
        {_, set} -> {:set, set}
      end

    {old_overrides, new_overrides} = {overrides_of(before), overrides_of(after_auras)}

    overrides =
      if old_overrides == new_overrides,
        do: nil,
        else:
          {Map.reject(new_overrides, fn {f, v} -> Map.get(old_overrides, f) == v end),
           Map.keys(old_overrides) -- Map.keys(new_overrides)}

    %{events: events, properties: properties}
    |> put_if(stealth != nil, :stealth, stealth)
    |> put_if(overrides != nil, :reputation_overrides, overrides)
    |> put_if(faction != nil, :faction, faction)
    |> put_if(armor_before != armor_after, :interrupt_armor, armor_after)
    |> put_if(true, :cc, for({:added, %{cc_state: cc}} when is_integer(cc) <- events, do: cc))
  end

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, false, _key, _value), do: map

  @doc "Stat 21 (InterruptArmour) for a unit, to everyone."
  def armor_stat(guid, value) do
    {:ok, writer} =
      ServerEntityStatUpdateInteger.write(
        %ServerEntityStatUpdateInteger{unit_id: guid, stat: @stat_interrupt_armor, value: value},
        PacketWriter.new()
      )

    {:to_all, :server_entity_stat_update_integer, PacketWriter.to_binary(writer)}
  end

  @doc "The ActionBarShortcutSet an ActionBarSet aura shows in ShortcutSet slot `slot`, or nil."
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(info, slot) do
    Enum.find_value(Map.values(auras(info || %{})), fn
      %{action_bar: %{shortcut_set: ^slot, set_id: id}} -> id
      _ -> nil
    end)
  end

  defp action_bar_event(_info, guid, {:added, %{action_bar: bar}}),
    do: action_bar(guid, bar.shortcut_set, bar.set_id)

  # The slot goes back to a bar another source still shows there (another aura's, the bots',
  # which names the bot), else it is hidden.
  defp action_bar_event(info, guid, {:removed, %{action_bar: %{shortcut_set: slot}}, _}) do
    alias BezgelorWorld.Zone.Pets

    case {shown_bar(info, slot), Pets.bar_unit(info, slot)} do
      {nil, bot} when bot != nil -> action_bar(bot, slot, Pets.shown_bar(info, slot))
      {set, _} -> action_bar(guid, slot, set || 0)
    end
  end

  defp action_bar_event(_info, _guid, _event), do: nil

  @doc """
  ServerShowActionBar (0x016C) to the player: show ActionBarShortcutSet `set_id` in
  `shortcut_set` (ActionSetLib.CodeEnumShortcutSet) for the unit `guid`, or hide that bar
  with set 0, which names no unit.
  """
  @spec action_bar(non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:to_player, atom(), binary()}
  def action_bar(guid, shortcut_set, set_id) do
    {:ok, writer} =
      ServerShowActionBar.write(
        %ServerShowActionBar{
          shortcut_set: shortcut_set,
          shortcut_set_id: set_id,
          unit_id: if(set_id == 0, do: 0, else: guid)
        },
        PacketWriter.new()
      )

    {:to_player, ServerShowActionBar.opcode(), PacketWriter.to_binary(writer)}
  end

  @doc "ServerEntityCCTetherUnit to the tethered player: the unit its Tether is measured from."
  @spec tether_unit(non_neg_integer()) :: {:to_player, atom(), binary()}
  def tether_unit(anchor) do
    {:ok, writer} =
      ServerEntityCCTetherUnit.write(
        %ServerEntityCCTetherUnit{unit_id: anchor},
        PacketWriter.new()
      )

    {:to_player, ServerEntityCCTetherUnit.opcode(), PacketWriter.to_binary(writer)}
  end
end
