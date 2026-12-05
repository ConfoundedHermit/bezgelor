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
    * `:absorb_gone` - an absorb shield's aura went (clear the pool);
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
  alias BezgelorWorld.Spell.{AuraPackets, Auras, InterruptArmor, Prerequisite}

  @stat_interrupt_armor 21

  @type outbound :: [{:to_all | :to_player, atom(), binary()}]

  @doc "An aura lands on the player."
  @spec apply(map(), non_neg_integer(), map(), integer(), non_neg_integer() | nil) ::
          {map(), outbound(), map()}
  def apply(info, guid, aura, now, stack_count \\ nil) do
    before = auras(info)
    {after_auras, events} = Auras.add(before, aura, now, stack_count)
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
    failing = fn a -> Enum.any?(Map.get(a, :persistence, []), &(not Prerequisite.met?(&1, unit))) end

    if Enum.any?(Map.values(auras(info)), &(Map.get(&1, :persistence, []) != [])),
      do: remove(info, guid, failing, :persistence),
      else: {info, [], %{}}
  end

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

  defp finish(info, guid, before, after_auras, events) do
    info = Map.put(info, :auras, after_auras)
    packets = for {opcode, bin} <- AuraPackets.for_events(guid, events, after_auras), do: {:to_all, opcode, bin}
    # A Tether: the player's own client holds it to the anchor (Spell.Tether).
    packets = packets ++ for({:added, %{tether: %{anchor_id: anchor}}} <- events, do: tether_unit(anchor))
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

    properties = for %{modifier: %{property: p}} <- touched, uniq: true, do: p

    stealth =
      case {Auras.stealthed?(before), Auras.stealthed?(after_auras)} do
        {false, true} -> :entered
        {true, false} -> :left
        _ -> nil
      end

    armor_before = Auras.interrupt_armor(before)
    armor_after = Auras.interrupt_armor(after_auras)

    %{events: events, properties: properties}
    |> put_if(stealth != nil, :stealth, stealth)
    |> put_if(armor_before != armor_after, :interrupt_armor, armor_after)
    # (A re-cast shield replaces the old aura but keeps its new pool.)
    |> put_if(
      Enum.any?(events, &match?({:removed, %{absorb: true}, reason} when reason != :replaced, &1)),
      :absorb_gone,
      true
    )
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
