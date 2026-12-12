defmodule BezgelorWorld.Path.FuelTankTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @tank 31_125
  @plant 34_728
  @hazard 34_729
  @mission 1712
  @health 10_000

  defmodule Fixtures do
    use BezgelorWorld.Script, name: "FuelTankFixtures"

    @impl true
    def on_load(_ctx) do
      [
        {:spawn, 31_050, {2.0, 0.0, 2.0}, %{entity_type: 10}},
        {:spawn, 31_125, {0.0, 0.0, 0.0}, %{entity_type: 10, faction: 219, level: 6}}
      ]
    end
  end

  test "an armed Fuel Tank detonates once, hurts players inside its circle, and is spent" do
    id = System.unique_integer([:positive]) + 1_558_000
    rival_id = id + 2

    on_exit(fn ->
      MemoryStore.reset(id)
      MemoryStore.reset(rival_id)
    end)

    zone = start_zone(scripts: [{:map, :all, Fixtures, nil}])
    conn = connection()

    inside =
      enter(zone, conn,
        id: id,
        character: [active_path: 0, world_zone_id: 1584, level: 6],
        position: {3.0, 0.0, 0.0},
        health: @health,
        luck: false
      )

    outside =
      enter(zone, connection(),
        id: id + 1,
        position: {9.5, 0.0, 0.0},
        health: @health,
        luck: false
      )

    rival =
      enter(zone, connection(),
        id: rival_id,
        character: [active_path: 0, world_zone_id: 1584, level: 6],
        position: {0.0, 0.0, 3.0},
        health: @health,
        luck: false
      )

    [%{entity: %{guid: beacon}}] = creatures_of(zone, 31_050, {2.0, 0.0, 2.0}, 1.0)
    Instance.activate_unit(zone, inside, beacon, :plain)
    Instance.activate_unit(zone, rival, beacon, :plain)

    assert eventually(
             fn ->
               Enum.all?([id, rival_id], fn soldier ->
                 match?(%{state_flags: 1, objective_flags: 0}, progress(soldier))
               end)
             end,
             2_000
           )

    [%{entity: %{guid: tank}}] = creatures_of(zone, @tank, {0.0, 0.0, 0.0}, 1.0)

    :ok =
      Instance.update_creature(zone, tank, fn creature ->
        put_in(creature.spawn_def.respawn_time_ms, 300_000)
      end)

    BezgelorWorld.CreatureViewers.add(tank, conn)
    inside_before = health(zone, inside)
    outside_before = health(zone, outside)
    # Both arming attempts are accepted before the first one's cast completes.
    Instance.activate_unit(zone, inside, tank, :cast, 7)
    Instance.activate_unit(zone, rival, tank, :cast, 9)
    await_confirmation(9)

    start = await_spell_start(@hazard, 5_000)
    {cast_id, @hazard, caster} = spell_start(start)
    field_at_tank = creatures_of(zone, 16_623, {0.0, 0.0, 0.0}, 0.5) != []

    # Re-press after the player's arming cooldown, while the hazard is still active.
    assert eventually(
             fn -> not Map.has_key?(Instance.spell_state(zone, inside).cooldowns, @plant) end,
             2_500
           )

    Instance.activate_unit(zone, inside, tank, :cast, 8)
    # Read health as the blast lands, before out-of-combat regeneration can hide it.
    inside_hit = eventually(fn -> health(zone, inside) < inside_before end, 2_500)
    outside_hit = health(zone, outside) < outside_before
    assert %{objective_flags: 1, completed: false} = progress(id)
    packets = collect_packets(4_000)

    observed = %{
      caster: caster,
      field_at_tank: field_at_tank,
      go: Enum.any?(packets, &match?({:server_spell_go, <<^cast_id::little-32, _::binary>>}, &1)),
      inside_hit: inside_hit,
      outside_hit: outside_hit,
      rival_credit: progress(rival_id).objective_flags,
      spent: match?(%{despawned: true}, Instance.get_creature(zone, tank)),
      respawn_scheduled:
        match?(%{respawn_timer: ref} when is_reference(ref), Instance.get_creature(zone, tank)),
      hazard_repeated:
        Enum.any?(packets, fn
          {:server_spell_start, payload} ->
            match?({other, @hazard, _} when other != cast_id, spell_start(payload))

          _ ->
            false
        end)
    }

    assert observed == %{
             caster: tank,
             field_at_tank: true,
             go: true,
             inside_hit: true,
             outside_hit: false,
             rival_credit: 0,
             spent: true,
             respawn_scheduled: true,
             hazard_repeated: false
           }

    assert %{objective_flags: 1, completed: false} = progress(id)
  end

  defp await_confirmation(client_cast_id) do
    case await_packet(:server_spell_confirm_cast) do
      <<^client_cast_id::little-32, _::binary>> -> :ok
      _ -> await_confirmation(client_cast_id)
    end
  end

  defp progress(id), do: MemoryStore.dump(id).missions[@mission]

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp spell_start(payload) do
    {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(payload))
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {cast_id, spell, caster}
  end
end
