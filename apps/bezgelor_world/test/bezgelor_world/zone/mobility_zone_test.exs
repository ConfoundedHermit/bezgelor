defmodule BezgelorWorld.Zone.MobilityZoneTest do
  @moduledoc """
  Sprint and dash in a zone instance (`BezgelorWorld.Zone.Mobility`): the
  Endurance and Dash a player enters with, a dash spending a charge that
  refills, the combat sprint draining Endurance, the free sprint out of
  combat. Every packet sent to the player is checked against the client's
  parser (when the oracle is available).
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, MapEntry, PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.{DashHandler, KnockdownBreakHandler}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityPropertiesUpdate}
  alias BezgelorWorld.{CreatureManager, CreatureViewers}
  alias BezgelorWorld.Spell.{Auras, Vital}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @guid EntityId.player(91)
  @pos {1000.0, 10.0, 1000.0}
  @character %{id: 91, name: "Tester", race: 1, sex: 0, class: 1, level: 14, faction_id: 167}
  @snowstalker 11_441

  @stat_endurance 2
  @stat_dash 9
  @move_speed 100

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            verdict = if ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok
            send(test, {:sent, opcode, data, verdict})

          {:dash_granted} ->
            send(test, :dash_granted)

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, character \\ @character) do
    player = %Entity{
      guid: @guid,
      type: :player,
      name: "Tester",
      level: 14,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, character, conn)
  end

  # Packets until (and including) the first one `match?` accepts, each checked by the client.
  defp collect_until(match?, timeout \\ 8_000) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        if match?.({op, data}), do: [{op, data}], else: [{op, data} | collect_until(match?, timeout)]
    after
      timeout -> flunk("the expected packet didn't come within #{timeout} ms")
    end
  end

  defp collect_for(ms) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_for(ms)]
    after
      ms -> []
    end
  end

  # ServerEntityStatUpdateFloat: unit 32 bits, stat 5 bits, value float32.
  defp stat({:server_entity_stat_update_float, <<unit::little-32, rest::binary>>}) do
    bits = :binary.decode_unsigned(rest, :little)
    <<value::float-32>> = <<bits >>> 5 &&& 0xFFFF_FFFF::32>>
    {unit, bits &&& 31, value}
  end

  defp stat(_packet), do: nil

  defp stat_is?(packet, stat, test) do
    case stat(packet) do
      {@guid, ^stat, value} -> test.(value)
      _ -> false
    end
  end

  # The player's MoveSpeedMultiplier (ServerEntityPropertiesUpdate with only property 100).
  defp move_speed({:server_entity_properties_update, <<@guid::little-32, 1, @move_speed, _base::little-float-32, value::little-float-32>>}),
    do: value

  defp move_speed(_packet), do: nil

  # A ServerEntityPropertiesUpdate with every property: `%{property => {base, value}}`.
  defp all_properties({:server_entity_properties_update, <<@guid::little-32, count, entries::binary>>}) when count > 1 do
    for <<property, base::little-float-32, value::little-float-32 <- entries>>, into: %{}, do: {property, {base, value}}
  end

  defp all_properties(_packet), do: nil

  # ServerUnitEnteredCombat for the player: unit 32 bits, then the in-combat bit.
  defp entered_combat?({:server_unit_entered_combat, <<@guid::little-32, flag, _::binary>>}), do: (flag &&& 1) == 1
  defp entered_combat?(_packet), do: false

  defp state(zone, key), do: get_in(Instance.spell_state(zone, @guid), [key])

  defp has_aura?(zone, spell4_id), do: Enum.any?(state(zone, :auras), &(&1.spell4_id == spell4_id))

  defp vital(zone, vital), do: state(zone, :vitals)[vital]

  # Compare each spend with the prior published value, including any refill
  # packets that interleaved with the inputs while the oracle was parsing.
  defp collect_dash_spend(previous) do
    sent = collect_until(&stat_is?(&1, @stat_dash, fn value -> value < previous end))
    amounts = for packet <- sent, {@guid, @stat_dash, value} <- [stat(packet)], do: value
    [current, before_spend | _] = Enum.reverse([previous | amounts])
    assert_in_delta before_spend - current, 100.0, 0.001
    assert Keyword.has_key?(sent, :server_spell_start)
    current
  end

  test "the player enters with full Endurance (500) and Dash (200)", %{zone: zone} do
    # Its own ServerEntityCreate carries them (MapEntry.entity_spawn).
    spawn = MapEntry.entity_spawn(@character, %{position: @pos, rotation: {0.0, 0.0, 0.0}}, [])
    assert %{endurance: 500.0, dash: 200.0} = spawn
    create = ServerEntityCreate.from_character(@character, spawn)
    assert {@stat_endurance, 1, 500.0} in create.stats
    assert {@stat_dash, 1, 200.0} in create.stats
    {:ok, writer} = ServerEntityCreate.write(create, PacketWriter.new())
    if ClientOracle.available?(), do: assert(ClientOracle.accepts?(:server_entity_create, PacketWriter.to_binary(writer)) == :ok)

    # And the zone's stat updates.
    enter(zone, connection())
    sent = collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))
    assert Enum.any?(sent, &stat_is?(&1, @stat_endurance, fn v -> v == 500.0 end))
    assert vital(zone, 5) == 500.0 and vital(zone, 16) == 200.0
  end

  test "a dash spends 100 Dash: two dashes, then refused, then it refills", %{zone: zone} do
    enter(zone, connection())
    collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))

    Instance.mobility(zone, @guid, {:dash, 1})
    assert collect_dash_spend(200.0) == 100.0

    Instance.mobility(zone, @guid, {:dash, 3})
    remaining = collect_dash_spend(100.0)

    # No charge left: the cast is refused (CastResult CasterVitalCostResource7).
    Instance.mobility(zone, @guid, {:dash, 2})
    collect_until(&match?({:server_spell_cast_result, _}, &1))

    # 4.5% of 200 per second: the meter climbs again.
    collect_until(&stat_is?(&1, @stat_dash, fn value -> value > remaining end), 4_000)
    assert vital(zone, 16) > remaining
  end

  test "a ClientDash grants no movement allowance by itself (only the zone's start does)" do
    dash = PacketWriter.new() |> PacketWriter.write_bits(1, 3) |> PacketWriter.to_binary()
    state = %{session_data: %{world_id: 1, entity_guid: 2, move_check: %{budget: 0.0, at: 0, speed: 10.0}}}
    assert {:ok, ^state} = BezgelorProtocol.Handler.DashHandler.handle(dash, state)
  end

  test "a dash is granted to its connection only when its cast starts", %{zone: zone} do
    enter(zone, connection())
    collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))

    Instance.mobility(zone, @guid, {:dash, 1})
    assert collect_dash_spend(200.0) == 100.0
    assert_receive :dash_granted, 1_000

    Instance.mobility(zone, @guid, {:dash, 3})
    collect_dash_spend(100.0)
    assert_receive :dash_granted, 1_000

    # Out of Dash: the cast is refused, and the refused dash grants no movement.
    Instance.mobility(zone, @guid, {:dash, 2})
    collect_until(&match?({:server_spell_cast_result, _}, &1))
    refute_receive :dash_granted, 300
  end

  test "a normal dash respects its Stun block without spending Dash", %{zone: zone} do
    enter(zone, connection())
    set_mobility_cc(zone, [{0, 30_436}])

    press_direction(zone, DashHandler)

    assert_mobility_refused(25_295, 73)
    assert vital(zone, Vital.dash()) == 200.0
  end

  test "Root blocks the knockdown dive without spending Dash or ending Knockdown", %{zone: zone} do
    enter(zone, connection())
    set_mobility_cc(zone, [{2, 1}, {8, 58_591}])

    press_direction(zone, KnockdownBreakHandler)

    assert_mobility_refused(28_772, 77)
    assert vital(zone, Vital.dash()) == 200.0
    assert has_aura?(zone, 58_591)
  end

  test "the knockdown dive still spends Dash and ends Knockdown when it can cast", %{zone: zone} do
    enter(zone, connection())
    set_mobility_cc(zone, [{8, 58_591}])

    press_direction(zone, KnockdownBreakHandler)

    sent = collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 100.0 end))

    unless Keyword.has_key?(sent, :server_entity_cc_state_remove),
      do: collect_until(&match?({:server_entity_cc_state_remove, _}, &1))

    assert_receive :dash_granted, 1_000
    refute has_aura?(zone, 58_591)
  end

  test "a knockdown dive without enough Dash does not end Knockdown", %{zone: zone} do
    enter(zone, connection())
    set_mobility_cc(zone, [{8, 58_591}], 50.0)

    press_direction(zone, KnockdownBreakHandler)

    assert_mobility_refused(28_772, Vital.cast_result(Vital.dash(), @character.class))
    assert has_aura?(zone, 58_591)
  end

  defp set_mobility_cc({world_id, instance_id}, states, dash \\ 200.0) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      # Make each aura active, with the knockdown lockout already elapsed.
      applied_at = System.monotonic_time(:millisecond) - 1_000

      update_in(state.player_info[@guid], fn info ->
        auras =
          Enum.reduce(states, Map.get(info, :auras, %{}), fn {cc, spell}, auras ->
            aura = %{
              effect_unique_id: 1_000_000 + cc,
              spell4_id: spell,
              caster_guid: @guid,
              duration: 10_000,
              cc_state: cc
            }

            {auras, _} = Auras.add(auras, aura, applied_at)
            auras
          end)

        info
        |> Map.put(:auras, auras)
        |> put_in([:vitals, Vital.dash()], dash)
      end)
    end)
  end

  defp press_direction({world_id, instance_id}, handler) do
    payload = PacketWriter.new() |> PacketWriter.write_bits(1, 3) |> PacketWriter.to_binary()
    state = %{session_data: %{world_id: world_id, instance_id: instance_id, entity_guid: @guid}}
    assert {:ok, ^state} = handler.handle(payload, state)
  end

  defp assert_mobility_refused(spell, result) do
    sent = collect_until(fn {op, _} -> op in [:server_spell_start, :server_spell_cast_result] end)
    assert {:server_spell_cast_result, payload} = List.last(sent)
    assert {:ok, 0, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, ^spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, ^result, _} = PacketReader.read_bits(reader, 9)
    refute_receive :dash_granted
  end

  test "out of combat: Sprint mode sprints for free; the sprint key in Run mode too", %{zone: zone} do
    enter(zone, connection())
    collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))

    # Sprint mode: Sprint - Tier 2, +50% move speed, no cost.
    Instance.mobility(zone, @guid, {:move_speed, 2})
    collect_until(&(move_speed(&1) == 1.5))
    assert has_aura?(zone, 80_529)

    # Run mode: back to running.
    Instance.mobility(zone, @guid, {:move_speed, 1})
    collect_until(&(move_speed(&1) == 1.0))
    refute has_aura?(zone, 80_529)

    # The sprint key, then letting go of it (the client cancels the sprint cast).
    Instance.mobility(zone, @guid, {:sprint, true})
    collect_until(&(move_speed(&1) == 1.5))
    [%{cast_id: cast_id}] = Enum.filter(state(zone, :auras), &(&1.spell4_id == 80_529)) |> Enum.take(1)
    Instance.stop_cast(zone, @guid, cast_id)
    collect_until(&(move_speed(&1) == 1.0))
    refute has_aura?(zone, 80_529)
    assert vital(zone, 5) == 500.0
  end

  test "an equipment change keeps the sprint's move speed in the full property update", %{zone: zone} do
    enter(zone, connection())
    collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))

    Instance.mobility(zone, @guid, {:move_speed, 2})
    collect_until(&(move_speed(&1) == 1.5))

    Instance.refresh_equipment(zone, @guid)
    [update] = collect_until(&(all_properties(&1) != nil)) |> Enum.take(-1)
    assert {1.0, 1.5} = all_properties(update)[@move_speed]
    assert has_aura?(zone, 80_529)
  end

  test "in combat the sprint key costs 25 Endurance every 250 ms and stops its regeneration",
       %{zone: zone, world_id: world_id} do
    conn = connection()
    # A creature that attacks the player puts it in combat.
    {:ok, creature} = CreatureManager.spawn_creature(1, {1008.0, 10.0, 1000.0}, world_id)

    :ok =
      Instance.update_creature(zone, creature, fn c ->
        # Its level is the player's: a much lower creature wouldn't attack.
        %{c | entity: %{c.entity | creature_id: @snowstalker, level: 14}, ai: AI.new({1008.0, 10.0, 1000.0}, wander_enabled: false)}
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0})
      end)

    CreatureViewers.add(creature, conn)
    # A Dominion player: faction 171 is hostile to it (as in CreatureCombatTest).
    enter(zone, conn, %{@character | faction_id: 166})
    collect_until(&entered_combat?/1, 10_000)

    Instance.mobility(zone, @guid, {:sprint, true})
    collect_until(&(move_speed(&1) == 1.5))
    assert has_aura?(zone, 1316)

    # 25 at the cast and 25 every 250 ms.
    collect_until(&stat_is?(&1, @stat_endurance, fn v -> v <= 400.0 end), 4_000)

    Instance.mobility(zone, @guid, {:sprint, false})
    collect_until(&(move_speed(&1) == 1.0))
    refute has_aura?(zone, 1316)
    low = vital(zone, 5)
    assert low < 500.0

    # Regeneration resumes (2.25% of 500 per second).
    collect_until(&stat_is?(&1, @stat_endurance, fn v -> v > low end), 4_000)
    CreatureViewers.remove(creature, conn)
  end

  test "sprint and dash are refused while dead", %{zone: zone} do
    enter(zone, connection())
    collect_until(&stat_is?(&1, @stat_dash, fn v -> v == 200.0 end))
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), 1), fn s ->
      put_in(s.entities[@guid].health, 0)
    end)

    Instance.mobility(zone, @guid, {:dash, 1})
    Instance.mobility(zone, @guid, {:sprint, true})
    refute Enum.any?(collect_for(600), &(elem(&1, 0) == :server_spell_start))
    assert vital(zone, 16) == 200.0
  end

  test "ServerEntityPropertiesUpdate for the move speed reaches the client intact" do
    packet = %ServerEntityPropertiesUpdate{unit_id: @guid, properties: [{@move_speed, 1.0, 1.5}]}
    {:ok, writer} = ServerEntityPropertiesUpdate.write(packet, PacketWriter.new())
    assert move_speed({:server_entity_properties_update, PacketWriter.to_binary(writer)}) == 1.5
  end
end
