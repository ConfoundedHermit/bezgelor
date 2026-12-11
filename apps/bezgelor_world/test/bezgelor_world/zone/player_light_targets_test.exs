defmodule BezgelorWorld.Zone.PlayerLightTargetsTest do
  @moduledoc """
  The zone's `units_near_where` tests a nearby player's light unit (`Unit.light_from_player/1`) and builds the
  whole player unit only for the players it keeps, as it does for creatures. The targets must be the ones the
  search over whole units found: the same units, in the same order, for players and creatures, friendly and
  hostile, from telegraphs that hit and telegraphs that miss.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.CallCount

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorWorld.Spell.{Caster, FieldUnit, Unit}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  # Warrior Kick (Spell4Base 38017): a 7-unit cone in front of the caster, with a Damage effect.
  @kick 38017
  @centre {100.0, 0.0, 100.0}

  # Players round the centre: {guid, faction, distance, angle}. Exile (166) and Dominion (167).
  @players [
    {0x2000_0001, 166, 0.0, 0.0},
    {0x2000_0002, 167, 2.5, 0.3},
    {0x2000_0003, 166, 4.0, 1.9},
    {0x2000_0004, 167, 5.5, 3.4},
    {0x2000_0005, 167, 3.0, 4.6},
    {0x2000_0006, 166, 6.5, 5.5},
    {0x2000_0007, 167, 12.0, 2.2},
    {0x2000_0008, 166, 1.5, 2.8}
  ]

  defp around({x, y, z}, distance, angle),
    do: {x + distance * :math.cos(angle), y, z + distance * :math.sin(angle)}

  # A running zone's state with the players in it, taken out of the process, with creatures round the centre:
  # hostile (171), friendly to each side (166, 167), a corpse and a ground cast's field unit.
  defp zone_state do
    world_id = 967_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    for {{guid, faction, distance, angle}, i} <- Enum.with_index(@players) do
      entity = %Entity{
        guid: guid,
        type: :player,
        name: "Tester#{i}",
        level: 20,
        position: around(@centre, distance, angle),
        rotation: {0.0, 0.0, 0.0},
        health: 900,
        max_health: 900
      }

      character = %BezgelorDb.Schema.Character{
        id: 4700 + i,
        name: "Tester#{i}",
        class: rem(i, 6) + 1,
        race: 1,
        level: 20,
        total_xp: 40_000,
        faction_id: faction
      }

      connection = spawn_link(fn -> Process.sleep(:infinity) end)
      :ok = Instance.enter({world_id, 1}, entity, character, connection)
    end

    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)

    :rand.seed(:exsss, {7, 11, 13})

    cs =
      Enum.reduce(1..40, Creatures.new(1), fn i, cs ->
        p = around(@centre, :rand.uniform() * 11.0, :rand.uniform() * 2 * :math.pi())
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, p)
        faction = Enum.at([171, 166, 167], rem(i, 3))

        Creatures.update(cs, guid, fn c ->
          c = %{c | entity: %{c.entity | faction: faction}}

          c =
            Map.update(
              c,
              :spawn_def,
              nil,
              &(&1 && Map.merge(&1, %{faction1: faction, faction2: faction}))
            )

          case rem(i, 10) do
            0 -> Map.put(c, :spawn_def, %{field_unit: %{spell4_id: 1}})
            1 -> %{c | ai: %{c.ai | state: :dead}}
            _ -> c
          end
        end)
      end)

    %{state | zone_creatures: cs}
  end

  # The search as it was: every unit near, whole, then filtered (what `Spell.Caster` falls back to without
  # `units_near_where`, and what the zone's `units_near_where` did for players).
  defp whole_world(world), do: Map.delete(world, :units_near_where)

  # The world with its `units_near_where` (or `units_near`) answers recorded, in call order.
  defp recording(world, key) do
    Map.update!(world, key, fn fun ->
      case key do
        :units_near_where ->
          fn p, r, keep? ->
            units = fun.(p, r, keep?)
            send(self(), {:searched, Enum.map(units, & &1.guid)})
            units
          end

        :units_near ->
          fn p, r ->
            units = fun.(p, r)
            send(self(), {:near, units})
            units
          end
      end
    end)
  end

  defp drain(tag, acc \\ []) do
    receive do
      {^tag, x} -> drain(tag, [x | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  setup do
    {:ok, state: zone_state()}
  end

  test "the light player unit's fields are the whole unit's", %{state: state} do
    world = Instance.spell_world(state)

    for {guid, _, _, _} <- @players do
      whole = world.unit.(guid)
      light = Unit.light_from_player(Map.fetch!(state.entities, guid))
      assert whole.type == :player
      assert light == Map.take(whole, [:guid, :position, :hit_radius, :field_unit?])
      assert FieldUnit.field_unit?(light) == FieldUnit.field_unit?(whole)
    end
  end

  test "units_near_where is units_near filtered: same units, same order, players included", %{
    state: state
  } do
    world = Instance.spell_world(state)
    guids = Enum.map(@players, &elem(&1, 0))
    :rand.seed(:exsss, {1, 2, 3})

    kept =
      for _ <- 1..400 do
        at = around(@centre, :rand.uniform() * 8.0, :rand.uniform() * 2 * :math.pi())
        radius = :rand.uniform() * 15.0
        r = :rand.uniform() * radius
        skip = Enum.random(guids)

        # Reads only what a telegraph's test reads: guid, position, hit radius, field-unit flag.
        keep? = fn u ->
          u.guid != skip and not FieldUnit.field_unit?(u) and
            AI.distance(u.position, at) <= r + Map.get(u, :hit_radius, 1.0) * 0.5
        end

        expected = world.units_near.(at, radius) |> Enum.filter(keep?)
        assert world.units_near_where.(at, radius, keep?) == expected
        Enum.count(expected, &(&1.guid in guids))
      end

    # Searches that kept no player, one, and several.
    assert 0 in kept and 1 in kept and Enum.any?(kept, &(&1 > 1))
  end

  test "Warrior Kick selects the same targets with and without the light player search", %{
    state: state
  } do
    world =
      state
      |> Instance.spell_world()
      |> Map.merge(%{random: fn _low, _high -> 9_999 end, effect_id: fn -> 1 end})

    players = Map.new(@players, fn {guid, _, _, _} = p -> {guid, p} end)

    results =
      for {guid, _, _, _} <- @players, step <- 0..23 do
        yaw = step * :math.pi() / 12
        whole = world.unit.(guid)
        caster_unit = %{whole | rotation: {yaw, 0.0, 0.0}}

        {caster, [_, {:schedule, _delay, id} | _]} =
          Caster.cast(Caster.new(), %{spell4_base_id: @kick}, caster_unit, 0)

        new = Caster.execute(caster, id, caster_unit, 0, recording(world, :units_near_where))
        searched = drain(:searched)

        old =
          Caster.execute(caster, id, caster_unit, 0, recording(whole_world(world), :units_near))

        near = drain(:near)

        # The whole outcome (targets, damage, actions) is the same.
        assert new == old, "caster #{guid} yaw #{yaw}"
        assert searched != [] and length(searched) == length(near)

        # And so is every telegraph's selection: the old search's units, filtered by the hit test.
        {guid, List.flatten(searched),
         Enum.flat_map(near, fn units -> Enum.map(units, & &1.guid) end)}
      end

    hit = for {_c, s, _} <- results, do: s
    # Telegraphs that hit nothing, that hit players of each faction, and that hit creatures.
    assert Enum.any?(hit, &(&1 == []))

    assert Enum.any?(hit, fn s ->
             Enum.any?(s, &(elem(Map.get(players, &1, {0, 0}), 1) == 166))
           end)

    assert Enum.any?(hit, fn s ->
             Enum.any?(s, &(elem(Map.get(players, &1, {0, 0}), 1) == 167))
           end)

    assert Enum.any?(hit, fn s -> Enum.any?(s, &(not Map.has_key?(players, &1))) end)
  end

  test "only the players a telegraph keeps are built whole", %{state: state} do
    world = Instance.spell_world(state)
    at = @centre
    keep? = fn u -> Telegraph.distance(u.position, at) <= 3.0 end

    {kept, built} =
      calls({Unit, :from_player, 6}, fn -> world.units_near_where.(at, 15.0, keep?) end)

    kept_players = Enum.count(kept, &(&1.type == :player))
    assert kept_players > 0 and kept_players < length(@players)
    assert built == kept_players
  end
end
